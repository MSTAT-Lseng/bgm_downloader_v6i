// BgmDownload
// Ephemeral HTTP downloader supporting direct video files and HLS (m3u8) streams with AES-128 decryption.

import BgmCore
import CommonCrypto
import Foundation

struct VideoDownloadProgress: Sendable {
    let phase: DownloadActivePhase
    let progress: Double
    let downloadedBytes: Int64
    let totalBytes: Int64?
}

struct VideoDownloadOutput: Sendable {
    let fileURL: URL
    let fileExtension: String
    let fileSize: Int64
}

final class VideoStreamDownloader: Sendable {
    private static let maxSegmentConcurrency = 2
    private static let maxSegmentRetries = 2
    private static let maxMasterRedirects = 5

    func download(
        stream: DownloadResolvedStream,
        destinationDirectory: URL,
        tempDirectory: URL,
        baseFileName: String,
        onProgress: @escaping @Sendable (VideoDownloadProgress) -> Void
    ) async throws -> VideoDownloadOutput {
        guard let scheme = stream.url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw DownloadError.invalidStreamURL(stream.url.absoluteString)
        }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let sessionDelegate = StreamingSessionDelegate()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 0
        let session = URLSession(configuration: configuration, delegate: sessionDelegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let initialRequest = makeRequest(for: stream.url, stream: stream)
        let partURL = tempDirectory.appendingPathComponent("\(baseFileName).part", isDirectory: false)
        try? fm.removeItem(at: partURL)

        let probeResult = try await streamInitialResource(
            session: session,
            delegate: sessionDelegate,
            request: initialRequest,
            destinationPartURL: partURL,
            onProgress: onProgress
        )

        if probeResult.isHLSPlaylist {
            defer { try? fm.removeItem(at: partURL) }
            let playlistData = try Data(contentsOf: partURL)
            let playlistText = String(data: playlistData, encoding: .utf8)
                ?? String(data: playlistData, encoding: .isoLatin1)
                ?? ""
            return try await downloadHLS(
                initialText: playlistText,
                baseURL: probeResult.finalURL,
                stream: stream,
                session: session,
                destinationDirectory: destinationDirectory,
                tempDirectory: tempDirectory,
                baseFileName: baseFileName,
                onProgress: onProgress
            )
        }

        // Direct video file already streamed to `partURL`.
        if probeResult.expectedLength > 0 && probeResult.bytesWritten != probeResult.expectedLength {
            try? fm.removeItem(at: partURL)
            throw DownloadError.incompleteDownload(
                received: probeResult.bytesWritten,
                expected: probeResult.expectedLength
            )
        }
        guard probeResult.bytesWritten > 0 else {
            try? fm.removeItem(at: partURL)
            throw DownloadError.emptyResponse
        }

        let ext = Self.inferFileExtension(
            responseURL: probeResult.finalURL,
            mimeType: probeResult.mimeType,
            suggestedFilename: probeResult.suggestedFilename
        )
        let finalURL = destinationDirectory.appendingPathComponent("\(baseFileName).\(ext)", isDirectory: false)
        try? fm.removeItem(at: finalURL)
        try fm.moveItem(at: partURL, to: finalURL)
        onProgress(
            VideoDownloadProgress(
                phase: .downloading,
                progress: 1.0,
                downloadedBytes: probeResult.bytesWritten,
                totalBytes: probeResult.bytesWritten
            )
        )
        return VideoDownloadOutput(fileURL: finalURL, fileExtension: ext, fileSize: probeResult.bytesWritten)
    }

    // MARK: - Initial Probe / Direct Stream

    fileprivate struct InitialProbeResult {
        let finalURL: URL
        let mimeType: String?
        let suggestedFilename: String?
        let expectedLength: Int64
        let bytesWritten: Int64
        let isHLSPlaylist: Bool
    }

    private func streamInitialResource(
        session: URLSession,
        delegate: StreamingSessionDelegate,
        request: URLRequest,
        destinationPartURL: URL,
        onProgress: @escaping @Sendable (VideoDownloadProgress) -> Void
    ) async throws -> InitialProbeResult {
        let taskHolder = ActiveTaskHolder()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let dataTask = session.dataTask(with: request)
                taskHolder.set(dataTask)
                delegate.register(
                    taskID: dataTask.taskIdentifier,
                    partURL: destinationPartURL,
                    onProgress: { bytesWritten, expected in
                        let ratio = expected > 0 ? min(1.0, max(0.0, Double(bytesWritten) / Double(expected))) : 0
                        onProgress(
                            VideoDownloadProgress(
                                phase: .downloading,
                                progress: ratio,
                                downloadedBytes: bytesWritten,
                                totalBytes: expected > 0 ? expected : nil
                            )
                        )
                    },
                    onComplete: { result in
                        continuation.resume(with: result)
                    }
                )
                dataTask.resume()
            }
        } onCancel: {
            taskHolder.cancel()
        }
    }

    // MARK: - HLS Pipeline

    private func downloadHLS(
        initialText: String,
        baseURL: URL,
        stream: DownloadResolvedStream,
        session: URLSession,
        destinationDirectory: URL,
        tempDirectory: URL,
        baseFileName: String,
        onProgress: @escaping @Sendable (VideoDownloadProgress) -> Void
    ) async throws -> VideoDownloadOutput {
        let (segments, initMap) = try await resolveMediaPlaylist(
            initialText: initialText,
            baseURL: baseURL,
            stream: stream,
            session: session,
            depth: 0
        )

        let fm = FileManager.default
        let segmentsDir = tempDirectory.appendingPathComponent("segments-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: segmentsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: segmentsDir) }

        // Download optional #EXT-X-MAP init segment first.
        var initSegmentURL: URL?
        if let initMap {
            let initData = try await fetchDataWithRetry(
                url: initMap.uri,
                byteRange: initMap.byteRange,
                stream: stream,
                session: session
            )
            let localInit = segmentsDir.appendingPathComponent("init.mp4", isDirectory: false)
            try initData.write(to: localInit, options: .atomic)
            initSegmentURL = localInit
        }

        // Cache fetched AES-128 keys to avoid redundant requests.
        let keyCache = HLSKeyCache()
        let tracker = HLSDownloadTracker(totalSegments: segments.count)
        let segmentResults = HLSSegmentResults(count: segments.count)

        try await withThrowingTaskGroup(of: Void.self) { group in
            var nextIndex = 0
            let initialBatch = min(Self.maxSegmentConcurrency, segments.count)

            func scheduleNext() {
                guard nextIndex < segments.count else { return }
                let idx = nextIndex
                let segment = segments[idx]
                nextIndex += 1
                group.addTask {
                    try Task.checkCancellation()
                    var rawData = try await self.fetchDataWithRetry(
                        url: segment.uri,
                        byteRange: segment.byteRange,
                        stream: stream,
                        session: session
                    )
                    if let key = segment.key, key.method == .aes128, let keyURL = key.uri {
                        let keyBytes = try await self.fetchKey(
                            url: keyURL,
                            cache: keyCache,
                            stream: stream,
                            session: session
                        )
                        let iv = key.resolvedIV(for: segment.sequenceNumber)
                        rawData = try Self.decryptAES128CBC(data: rawData, key: keyBytes, iv: iv)
                    }
                    let fileURL = segmentsDir.appendingPathComponent(String(format: "seg-%06d.bin", idx), isDirectory: false)
                    try rawData.write(to: fileURL, options: .atomic)
                    segmentResults.set(
                        HLSMuxSegmentInput(fileURL: fileURL, hasDiscontinuity: segment.hasDiscontinuity),
                        at: idx
                    )
                    let snapshot = tracker.recordCompleted(bytes: Int64(rawData.count))
                    onProgress(
                        VideoDownloadProgress(
                            phase: .downloading,
                            progress: snapshot.ratio * 0.92,
                            downloadedBytes: snapshot.bytes,
                            totalBytes: nil
                        )
                    )
                }
            }

            for _ in 0..<initialBatch {
                scheduleNext()
            }
            while try await group.next() != nil {
                scheduleNext()
            }
        }

        try Task.checkCancellation()
        let muxInputs = segmentResults.allInputs()
        let completedBytes = tracker.totalBytes()
        onProgress(
            VideoDownloadProgress(
                phase: .remuxing,
                progress: 0.92,
                downloadedBytes: completedBytes,
                totalBytes: completedBytes
            )
        )

        let muxResult = try await HLSTSMuxer.remux(
            initSegmentURL: initSegmentURL,
            segments: muxInputs,
            outputDirectory: destinationDirectory,
            baseName: baseFileName,
            onProgress: { muxFraction in
                let combined = 0.92 + (min(1.0, max(0.0, muxFraction)) * 0.08)
                onProgress(
                    VideoDownloadProgress(
                        phase: .remuxing,
                        progress: combined,
                        downloadedBytes: completedBytes,
                        totalBytes: completedBytes
                    )
                )
            }
        )

        let outputURL: URL
        let ext: String
        switch muxResult {
        case .mp4(let url):
            outputURL = url
            ext = "mp4"
        case .tsFallback(let url):
            outputURL = url
            ext = "ts"
        }

        let attrs = try fm.attributesOfItem(atPath: outputURL.path)
        let finalSize = (attrs[.size] as? NSNumber)?.int64Value ?? completedBytes
        return VideoDownloadOutput(fileURL: outputURL, fileExtension: ext, fileSize: finalSize)
    }

    private func resolveMediaPlaylist(
        initialText: String,
        baseURL: URL,
        stream: DownloadResolvedStream,
        session: URLSession,
        depth: Int
    ) async throws -> ([HLSSegment], HLSInitMap?) {
        guard depth < Self.maxMasterRedirects else {
            throw DownloadError.invalidPlaylist("主播放列表重定向层级过深")
        }
        let parsed = try HLSPlaylistParser.parse(text: initialText, baseURL: baseURL)
        switch parsed {
        case .media(let segments, let initMap):
            return (segments, initMap)
        case .master(let variants):
            guard let best = variants.max(by: { $0.bandwidth < $1.bandwidth }) else {
                throw DownloadError.invalidPlaylist("主播放列表未包含可用清晰度地址")
            }
            let (variantData, finalURL) = try await fetchRawData(
                url: best.uri,
                byteRange: nil,
                stream: stream,
                session: session
            )
            let variantText = String(data: variantData, encoding: .utf8)
                ?? String(data: variantData, encoding: .isoLatin1)
                ?? ""
            return try await resolveMediaPlaylist(
                initialText: variantText,
                baseURL: finalURL,
                stream: stream,
                session: session,
                depth: depth + 1
            )
        }
    }

    private func fetchKey(
        url: URL,
        cache: HLSKeyCache,
        stream: DownloadResolvedStream,
        session: URLSession
    ) async throws -> Data {
        if let cached = cache.get(url) {
            return cached
        }
        do {
            let keyData = try await fetchDataWithRetry(url: url, byteRange: nil, stream: stream, session: session)
            guard keyData.count == 16 else {
                throw DownloadError.keyFetchFailed("密钥长度无效（\(keyData.count) 字节）")
            }
            cache.set(keyData, for: url)
            return keyData
        } catch let error as DownloadError {
            throw DownloadError.keyFetchFailed(error.localizedDescription)
        }
    }

    private func fetchDataWithRetry(
        url: URL,
        byteRange: HLSByteRange?,
        stream: DownloadResolvedStream,
        session: URLSession
    ) async throws -> Data {
        var lastError: Error?
        for attempt in 0...Self.maxSegmentRetries {
            try Task.checkCancellation()
            do {
                let (data, _) = try await fetchRawData(url: url, byteRange: byteRange, stream: stream, session: session)
                return data
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if attempt < Self.maxSegmentRetries {
                    let delay = UInt64(300_000_000 * (attempt + 1))
                    try await Task.sleep(nanoseconds: delay)
                }
            }
        }
        throw lastError ?? DownloadError.networkFailure("分片下载失败")
    }

    private func fetchRawData(
        url: URL,
        byteRange: HLSByteRange?,
        stream: DownloadResolvedStream,
        session: URLSession
    ) async throws -> (Data, URL) {
        var request = makeRequest(for: url, stream: stream)
        if let byteRange {
            let start = byteRange.offset ?? 0
            let end = start + byteRange.length - 1
            request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw DownloadError.networkFailure("无效的服务器响应")
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw DownloadError.httpStatus(httpResponse.statusCode)
        }
        guard !data.isEmpty else {
            throw DownloadError.emptyResponse
        }
        if Self.looksLikeHTMLResponse(contentType: httpResponse.value(forHTTPHeaderField: "Content-Type"), leadingData: data) {
            throw DownloadError.invalidHTMLResponse
        }
        return (data, httpResponse.url ?? url)
    }

    // MARK: - Request & Crypto Helpers

    private func makeRequest(for originalURL: URL, stream: DownloadResolvedStream) -> URLRequest {
        let rewrittenURL = URLRewriteCenter.rewrite(originalURL)
        var request = URLRequest(url: rewrittenURL)
        request.httpMethod = "GET"

        var hasCookieHeader = false
        for (key, value) in stream.headers {
            request.setValue(value, forHTTPHeaderField: key)
            if key.caseInsensitiveCompare("Cookie") == .orderedSame {
                hasCookieHeader = true
            }
        }
        if !hasCookieHeader, let cookieHeader = stream.cookieProvider?(originalURL), !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        return request
    }

    private static func decryptAES128CBC(data: Data, key: Data, iv: Data) throws -> Data {
        guard key.count == kCCKeySizeAES128, iv.count == kCCBlockSizeAES128 else {
            throw DownloadError.decryptionFailed("密钥或 IV 长度无效")
        }
        let outputCapacity = data.count + kCCBlockSizeAES128
        var output = Data(count: outputCapacity)
        var bytesDecrypted = 0

        let status = output.withUnsafeMutableBytes { outBuf in
            data.withUnsafeBytes { inBuf in
                key.withUnsafeBytes { keyBuf in
                    iv.withUnsafeBytes { ivBuf in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBuf.baseAddress,
                            key.count,
                            ivBuf.baseAddress,
                            inBuf.baseAddress,
                            data.count,
                            outBuf.baseAddress,
                            outputCapacity,
                            &bytesDecrypted
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else {
            throw DownloadError.decryptionFailed("AES-128 解密错误（\(status)）")
        }
        output.count = bytesDecrypted
        return output
    }

    private static func looksLikeHTMLResponse(contentType: String?, leadingData: Data) -> Bool {
        if let contentType, contentType.lowercased().contains("text/html") {
            return true
        }
        let prefixCount = min(leadingData.count, 128)
        guard prefixCount > 0,
              let text = String(data: leadingData.prefix(prefixCount), encoding: .utf8)
                ?? String(data: leadingData.prefix(prefixCount), encoding: .isoLatin1) else {
            return false
        }
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered.hasPrefix("<!doctype html") || lowered.hasPrefix("<html")
    }

    private static func inferFileExtension(
        responseURL: URL,
        mimeType: String?,
        suggestedFilename: String?
    ) -> String {
        let supported: Set<String> = ["mp4", "mov", "mkv", "flv", "webm", "ts", "m4v"]
        if let ext = suggestedFilename.map({ URL(fileURLWithPath: $0).pathExtension.lowercased() }),
           supported.contains(ext) {
            return ext
        }
        let urlExt = responseURL.pathExtension.lowercased()
        if supported.contains(urlExt) {
            return urlExt
        }
        if let mime = mimeType?.lowercased() {
            if mime.contains("quicktime") { return "mov" }
            if mime.contains("webm") { return "webm" }
            if mime.contains("matroska") { return "mkv" }
            if mime.contains("x-flv") { return "flv" }
            if mime.contains("mp2t") { return "ts" }
        }
        return "mp4"
    }
}

// MARK: - Concurrency Helpers

private final class ActiveTaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false

    func set(_ task: URLSessionTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel {
            task.cancel()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = task
        lock.unlock()
        active?.cancel()
    }
}

private final class HLSKeyCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL: Data] = [:]

    func get(_ url: URL) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[url]
    }

    func set(_ data: Data, for url: URL) {
        lock.lock()
        storage[url] = data
        lock.unlock()
    }
}

private final class HLSDownloadTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let totalSegments: Int
    private var completedSegments = 0
    private var bytes: Int64 = 0

    init(totalSegments: Int) {
        self.totalSegments = max(1, totalSegments)
    }

    func recordCompleted(bytes added: Int64) -> (ratio: Double, bytes: Int64) {
        lock.lock()
        defer { lock.unlock() }
        completedSegments += 1
        bytes += added
        return (Double(completedSegments) / Double(totalSegments), bytes)
    }

    func totalBytes() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }
}

private final class HLSSegmentResults: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [HLSMuxSegmentInput?]

    init(count: Int) {
        self.storage = Array(repeating: nil, count: count)
    }

    func set(_ input: HLSMuxSegmentInput, at index: Int) {
        lock.lock()
        storage[index] = input
        lock.unlock()
    }

    func allInputs() -> [HLSMuxSegmentInput] {
        lock.lock()
        defer { lock.unlock() }
        return storage.compactMap { $0 }
    }
}

// MARK: - Streaming Data Delegate

private final class StreamingSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class Entry {
        let partURL: URL
        var fileHandle: FileHandle?
        var leadingData = Data()
        var didValidateLeading = false
        var bytesWritten: Int64 = 0
        var expectedLength: Int64 = -1
        var finalURL: URL?
        var mimeType: String?
        var suggestedFilename: String?
        let onProgress: @Sendable (Int64, Int64) -> Void
        let onComplete: (Result<VideoStreamDownloader.InitialProbeResult, Error>) -> Void

        init(
            partURL: URL,
            onProgress: @escaping @Sendable (Int64, Int64) -> Void,
            onComplete: @escaping (Result<VideoStreamDownloader.InitialProbeResult, Error>) -> Void
        ) {
            self.partURL = partURL
            self.onProgress = onProgress
            self.onComplete = onComplete
        }
    }

    private let lock = NSLock()
    private var entries: [Int: Entry] = [:]

    func register(
        taskID: Int,
        partURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onComplete: @escaping (Result<VideoStreamDownloader.InitialProbeResult, Error>) -> Void
    ) {
        lock.lock()
        entries[taskID] = Entry(partURL: partURL, onProgress: onProgress, onComplete: onComplete)
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            finish(taskID: dataTask.taskIdentifier, result: .failure(DownloadError.networkFailure("无效的服务器响应")))
            completionHandler(.cancel)
            return
        }
        guard (200...299).contains(http.statusCode) else {
            finish(taskID: dataTask.taskIdentifier, result: .failure(DownloadError.httpStatus(http.statusCode)))
            completionHandler(.cancel)
            return
        }

        let mime = http.mimeType?.lowercased()
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/html") || mime == "text/html" {
            finish(taskID: dataTask.taskIdentifier, result: .failure(DownloadError.invalidHTMLResponse))
            completionHandler(.cancel)
            return
        }

        lock.lock()
        guard let entry = entries[dataTask.taskIdentifier] else {
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        entry.finalURL = http.url ?? dataTask.originalRequest?.url
        entry.mimeType = http.mimeType
        entry.suggestedFilename = http.suggestedFilename
        entry.expectedLength = http.expectedContentLength

        let fm = FileManager.default
        try? fm.removeItem(at: entry.partURL)
        if fm.createFile(atPath: entry.partURL.path, contents: nil),
           let handle = try? FileHandle(forWritingTo: entry.partURL) {
            entry.fileHandle = handle
            lock.unlock()
            completionHandler(.allow)
        } else {
            lock.unlock()
            finish(taskID: dataTask.taskIdentifier, result: .failure(DownloadError.fileOperationFailed("无法创建临时下载文件")))
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard let entry = entries[dataTask.taskIdentifier] else {
            lock.unlock()
            return
        }
        if !entry.didValidateLeading {
            entry.leadingData.append(data.prefix(256 - entry.leadingData.count))
            if entry.leadingData.count >= 64 {
                entry.didValidateLeading = true
                if isHTML(entry.leadingData) && !HLSPlaylistParser.isPlaylist(data: entry.leadingData) {
                    lock.unlock()
                    dataTask.cancel()
                    finish(taskID: dataTask.taskIdentifier, result: .failure(DownloadError.invalidHTMLResponse))
                    return
                }
            }
        }
        entry.fileHandle?.write(data)
        entry.bytesWritten += Int64(data.count)
        let bytes = entry.bytesWritten
        let expected = entry.expectedLength
        let progress = entry.onProgress
        lock.unlock()
        progress(bytes, expected)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                finish(taskID: task.taskIdentifier, result: .failure(CancellationError()))
            } else {
                finish(taskID: task.taskIdentifier, result: .failure(DownloadError.networkFailure(error.localizedDescription)))
            }
            return
        }

        lock.lock()
        guard let entry = entries.removeValue(forKey: task.taskIdentifier) else {
            lock.unlock()
            return
        }
        try? entry.fileHandle?.close()
        let leading = entry.leadingData
        let isHLS = HLSPlaylistParser.isPlaylist(data: leading)
        let htmlCheck = !entry.didValidateLeading && isHTML(leading) && !isHLS
        let finalURL = entry.finalURL ?? task.originalRequest?.url ?? URL(string: "about:blank")!
        let result = VideoStreamDownloader.InitialProbeResult(
            finalURL: finalURL,
            mimeType: entry.mimeType,
            suggestedFilename: entry.suggestedFilename,
            expectedLength: entry.expectedLength,
            bytesWritten: entry.bytesWritten,
            isHLSPlaylist: isHLS
        )
        lock.unlock()

        if htmlCheck {
            try? FileManager.default.removeItem(at: entry.partURL)
            entry.onComplete(.failure(DownloadError.invalidHTMLResponse))
        } else {
            entry.onComplete(.success(result))
        }
    }

    private func finish(taskID: Int, result: Result<VideoStreamDownloader.InitialProbeResult, Error>) {
        lock.lock()
        guard let entry = entries.removeValue(forKey: taskID) else {
            lock.unlock()
            return
        }
        try? entry.fileHandle?.close()
        lock.unlock()
        if case .failure = result {
            try? FileManager.default.removeItem(at: entry.partURL)
        }
        entry.onComplete(result)
    }

    private func isHTML(_ data: Data) -> Bool {
        guard !data.isEmpty,
              let text = String(data: data.prefix(128), encoding: .utf8)
                ?? String(data: data.prefix(128), encoding: .isoLatin1) else {
            return false
        }
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered.hasPrefix("<!doctype html") || lowered.hasPrefix("<html")
    }
}
