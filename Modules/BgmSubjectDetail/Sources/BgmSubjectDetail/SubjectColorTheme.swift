// BgmSubjectDetail
// Dominant cover color analysis and adaptive light/dark theme palette generation.

import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit
#endif

/// Platform-agnostic sRGB color representation in normalized `0...1` channels.
struct SubjectRGBAColor: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0.0), 1.0)
        self.green = min(max(green, 0.0), 1.0)
        self.blue = min(max(blue, 0.0), 1.0)
        self.alpha = min(max(alpha, 0.0), 1.0)
    }
}

/// Adaptive theme derived from a subject's cover image.
struct SubjectThemePalette: Equatable, Sendable {
    /// When `true`, the cover is dark-dominant and the detail page locks to dark mode.
    let locksToDarkMode: Bool
    let lightBackground: SubjectRGBAColor
    let darkBackground: SubjectRGBAColor
    let lightAccent: SubjectRGBAColor
    let darkAccent: SubjectRGBAColor
    let lightButtonBackground: SubjectRGBAColor
    let lightButtonForeground: SubjectRGBAColor
    let darkButtonBackground: SubjectRGBAColor
    let darkButtonForeground: SubjectRGBAColor
}

/// Extracts dominant cover colors and builds accessible light/dark palettes.
enum SubjectCoverColorAnalyzer {
    private static let bucketCountPerChannel = 10
    private static let totalBuckets = bucketCountPerChannel * bucketCountPerChannel * bucketCountPerChannel

    private struct HistogramBucket {
        var weightSum: Double = 0
        var redSum: Double = 0
        var greenSum: Double = 0
        var blueSum: Double = 0
        var chromaticScore: Double = 0
        var chromaticWeightSum: Double = 0
        var chromaticRedSum: Double = 0
        var chromaticGreenSum: Double = 0
        var chromaticBlueSum: Double = 0
    }

    /// Analyzes tightly packed RGBA8 pixels and returns an adaptive theme palette.
    static func analyze(rgbaBytes: [UInt8], width: Int, height: Int) -> SubjectThemePalette? {
        guard width > 0, height > 0 else { return nil }
        let expectedByteCount = width * height * 4
        guard rgbaBytes.count >= expectedByteCount else { return nil }

        var buckets = Array(repeating: HistogramBucket(), count: totalBuckets)
        var validPixelCount = 0
        var chromaticPixelCount = 0
        var lumaSum = 0.0
        var darkPixelCount = 0
        let lowerHalfStartY = height / 2

        for y in 0..<height {
            let rowWeight = y >= lowerHalfStartY ? 1.25 : 1.0
            let rowOffset = y * width * 4
            for x in 0..<width {
                let offset = rowOffset + x * 4
                let alpha = rgbaBytes[offset + 3]
                guard alpha >= 128 else { continue }

                let r = Double(rgbaBytes[offset]) / 255.0
                let g = Double(rgbaBytes[offset + 1]) / 255.0
                let b = Double(rgbaBytes[offset + 2]) / 255.0

                let luma = 0.299 * r + 0.587 * g + 0.114 * b
                lumaSum += luma
                if luma < 0.42 {
                    darkPixelCount += 1
                }
                validPixelCount += 1

                let ri = min(Int(r * Double(bucketCountPerChannel)), bucketCountPerChannel - 1)
                let gi = min(Int(g * Double(bucketCountPerChannel)), bucketCountPerChannel - 1)
                let bi = min(Int(b * Double(bucketCountPerChannel)), bucketCountPerChannel - 1)
                let bucketIndex = (ri * bucketCountPerChannel + gi) * bucketCountPerChannel + bi

                buckets[bucketIndex].weightSum += rowWeight
                buckets[bucketIndex].redSum += r * rowWeight
                buckets[bucketIndex].greenSum += g * rowWeight
                buckets[bucketIndex].blueSum += b * rowWeight

                let (_, s, v) = rgbToHSB(r: r, g: g, b: b)
                let isChromatic = s >= 0.16 && v >= 0.12 && !(v > 0.94 && s < 0.10)
                if isChromatic {
                    chromaticPixelCount += 1
                    let score = rowWeight * (0.45 + 1.15 * s) * (0.55 + 0.45 * (1.0 - abs(v - 0.52)))
                    buckets[bucketIndex].chromaticScore += score
                    buckets[bucketIndex].chromaticWeightSum += rowWeight
                    buckets[bucketIndex].chromaticRedSum += r * rowWeight
                    buckets[bucketIndex].chromaticGreenSum += g * rowWeight
                    buckets[bucketIndex].chromaticBlueSum += b * rowWeight
                }
            }
        }

        guard validPixelCount > 0 else { return nil }

        let averageLuma = lumaSum / Double(validPixelCount)
        let darkFraction = Double(darkPixelCount) / Double(validPixelCount)
        let locksToDarkMode = averageLuma < 0.44 || (averageLuma < 0.48 && darkFraction >= 0.60)
        let chromaticFraction = Double(chromaticPixelCount) / Double(validPixelCount)

        let dominantRGB: (r: Double, g: Double, b: Double)
        if chromaticFraction >= 0.12,
           let best = buckets.max(by: { $0.chromaticScore < $1.chromaticScore }),
           best.chromaticWeightSum > 0
        {
            dominantRGB = (
                r: best.chromaticRedSum / best.chromaticWeightSum,
                g: best.chromaticGreenSum / best.chromaticWeightSum,
                b: best.chromaticBlueSum / best.chromaticWeightSum
            )
        } else if let best = buckets.max(by: { $0.weightSum < $1.weightSum }),
                  best.weightSum > 0
        {
            dominantRGB = (
                r: best.redSum / best.weightSum,
                g: best.greenSum / best.weightSum,
                b: best.blueSum / best.weightSum
            )
        } else {
            return nil
        }

        let (h, s, v) = rgbToHSB(r: dominantRGB.r, g: dominantRGB.g, b: dominantRGB.b)
        let isAchromatic = s < 0.08

        let darkBackground = makeDarkBackground(hue: h, saturation: s, brightness: v, isAchromatic: isAchromatic)
        let lightBackground = makeLightBackground(hue: h, saturation: s, isAchromatic: isAchromatic)
        let darkAccent = makeDarkAccent(
            hue: h,
            saturation: s,
            isAchromatic: isAchromatic,
            background: darkBackground
        )
        let lightAccent = makeLightAccent(
            hue: h,
            saturation: s,
            isAchromatic: isAchromatic,
            background: lightBackground
        )
        let darkButton = makeDarkButtonColors(
            hue: h,
            saturation: s,
            isAchromatic: isAchromatic,
            pageBackground: darkBackground
        )
        let lightButton = makeLightButtonColors(
            hue: h,
            saturation: s,
            brightness: v,
            isAchromatic: isAchromatic
        )

        return SubjectThemePalette(
            locksToDarkMode: locksToDarkMode,
            lightBackground: lightBackground,
            darkBackground: darkBackground,
            lightAccent: lightAccent,
            darkAccent: darkAccent,
            lightButtonBackground: lightButton.background,
            lightButtonForeground: lightButton.foreground,
            darkButtonBackground: darkButton.background,
            darkButtonForeground: darkButton.foreground
        )
    }

    /// Computes WCAG 2.1 relative luminance for an sRGB color.
    static func relativeLuminance(_ color: SubjectRGBAColor) -> Double {
        let r = linearizeChannel(color.red)
        let g = linearizeChannel(color.green)
        let b = linearizeChannel(color.blue)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Computes WCAG 2.1 contrast ratio between two sRGB colors.
    static func contrastRatio(_ a: SubjectRGBAColor, _ b: SubjectRGBAColor) -> Double {
        let l1 = relativeLuminance(a)
        let l2 = relativeLuminance(b)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    // MARK: - Palette Derivation

    private static func makeDarkBackground(
        hue: Double,
        saturation: Double,
        brightness: Double,
        isAchromatic: Bool
    ) -> SubjectRGBAColor {
        var color: SubjectRGBAColor
        if isAchromatic {
            color = SubjectRGBAColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
        } else {
            let darkS = min(max(saturation * 0.72, 0.22), 0.52)
            let darkV = min(max(brightness * 0.30, 0.13), 0.21)
            let (r, g, b) = hsbToRGB(h: hue, s: darkS, v: darkV)
            color = SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)
        }

        // Enforce low relative luminance so white text achieves >= 9.9:1 contrast.
        var iterations = 0
        while relativeLuminance(color) > 0.048, iterations < 16 {
            color = SubjectRGBAColor(
                red: color.red * 0.88,
                green: color.green * 0.88,
                blue: color.blue * 0.88,
                alpha: 1.0
            )
            iterations += 1
        }
        return color
    }

    private static func makeLightBackground(
        hue: Double,
        saturation: Double,
        isAchromatic: Bool
    ) -> SubjectRGBAColor {
        var color: SubjectRGBAColor
        if isAchromatic {
            color = SubjectRGBAColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
        } else {
            let lightS = min(max(saturation * 0.22, 0.07), 0.15)
            let (r, g, b) = hsbToRGB(h: hue, s: lightS, v: 0.96)
            color = SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)
        }

        // Enforce high relative luminance so dark text achieves >= 14:1 contrast.
        var iterations = 0
        while relativeLuminance(color) < 0.80, iterations < 16 {
            color = blend(color, toward: SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0), factor: 0.18)
            iterations += 1
        }
        return color
    }

    private static func makeDarkAccent(
        hue: Double,
        saturation: Double,
        isAchromatic: Bool,
        background: SubjectRGBAColor
    ) -> SubjectRGBAColor {
        var color: SubjectRGBAColor
        if isAchromatic {
            color = SubjectRGBAColor(red: 0.62, green: 0.78, blue: 1.0, alpha: 1.0)
        } else {
            let accentS = min(max(saturation * 0.65, 0.35), 0.62)
            let (r, g, b) = hsbToRGB(h: hue, s: accentS, v: 0.95)
            color = SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)
        }

        var iterations = 0
        while contrastRatio(color, background) < 5.5, iterations < 20 {
            color = blend(color, toward: SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0), factor: 0.12)
            iterations += 1
        }
        return color
    }

    private static func makeLightAccent(
        hue: Double,
        saturation: Double,
        isAchromatic: Bool,
        background: SubjectRGBAColor
    ) -> SubjectRGBAColor {
        if isAchromatic {
            var color = SubjectRGBAColor(red: 0.08, green: 0.44, blue: 0.86, alpha: 1.0)
            var iterations = 0
            while contrastRatio(color, background) < 4.8, iterations < 20 {
                color = SubjectRGBAColor(
                    red: color.red * 0.90,
                    green: color.green * 0.90,
                    blue: color.blue * 0.90,
                    alpha: 1.0
                )
                iterations += 1
            }
            return color
        }

        let accentS = min(max(saturation * 0.85, 0.55), 0.85)
        var accentV = 0.48
        var color: SubjectRGBAColor
        var iterations = 0
        repeat {
            let (r, g, b) = hsbToRGB(h: hue, s: accentS, v: accentV)
            color = SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)
            if contrastRatio(color, background) >= 4.8 {
                break
            }
            accentV = max(accentV - 0.04, 0.08)
            iterations += 1
        } while iterations < 20
        return color
    }

    private static func chooseHighContrastForeground(
        for background: SubjectRGBAColor
    ) -> (color: SubjectRGBAColor, contrast: Double) {
        let white = SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        let darkInk = SubjectRGBAColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
        let whiteContrast = contrastRatio(white, background)
        let darkContrast = contrastRatio(darkInk, background)
        if whiteContrast >= darkContrast {
            return (color: white, contrast: whiteContrast)
        }
        return (color: darkInk, contrast: darkContrast)
    }

    private static func makeDarkButtonColors(
        hue: Double,
        saturation: Double,
        isAchromatic: Bool,
        pageBackground: SubjectRGBAColor
    ) -> (background: SubjectRGBAColor, foreground: SubjectRGBAColor) {
        if isAchromatic {
            let bg = SubjectRGBAColor(red: 0.92, green: 0.92, blue: 0.95, alpha: 1.0)
            let fg = SubjectRGBAColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
            return (background: bg, foreground: fg)
        }

        let buttonS = min(max(saturation * 0.80, 0.45), 0.78)
        var buttonV = 0.62
        var background: SubjectRGBAColor = {
            let (r, g, b) = hsbToRGB(h: hue, s: buttonS, v: buttonV)
            return SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)
        }()

        while contrastRatio(background, pageBackground) < 2.4, buttonV < 0.90 {
            buttonV = min(buttonV + 0.04, 0.90)
            let (r, g, b) = hsbToRGB(h: hue, s: buttonS, v: buttonV)
            background = SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)
        }

        var choice = chooseHighContrastForeground(for: background)
        var iterations = 0
        while choice.contrast < 5.2, iterations < 16 {
            let white = SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
            if choice.color == white, buttonV > 0.20 {
                let candidateV = max(buttonV - 0.04, 0.20)
                let (r, g, b) = hsbToRGB(h: hue, s: buttonS, v: candidateV)
                let candidate = SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)
                if contrastRatio(candidate, pageBackground) >= 2.2 {
                    buttonV = candidateV
                    background = candidate
                } else {
                    buttonV = min(buttonV + 0.04, 0.94)
                    let (br, bg, bb) = hsbToRGB(h: hue, s: buttonS, v: buttonV)
                    background = SubjectRGBAColor(red: br, green: bg, blue: bb, alpha: 1.0)
                }
            } else {
                buttonV = min(buttonV + 0.04, 0.94)
                let (r, g, b) = hsbToRGB(h: hue, s: buttonS, v: buttonV)
                background = SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)
            }
            choice = chooseHighContrastForeground(for: background)
            iterations += 1
        }
        return (background: background, foreground: choice.color)
    }

    private static func makeLightButtonColors(
        hue: Double,
        saturation: Double,
        brightness: Double,
        isAchromatic: Bool
    ) -> (background: SubjectRGBAColor, foreground: SubjectRGBAColor) {
        let white = SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        if isAchromatic {
            let background = SubjectRGBAColor(red: 0.42, green: 0.44, blue: 0.48, alpha: 1.0)
            return (background: background, foreground: white)
        }

        let buttonS = min(max(saturation * 0.72, 0.45), 0.68)
        let buttonV = min(max(brightness * 0.92, 0.64), 0.82)
        let (r, g, b) = hsbToRGB(h: hue, s: buttonS, v: buttonV)
        var background = SubjectRGBAColor(red: r, green: g, blue: b, alpha: 1.0)

        var iterations = 0
        while relativeLuminance(background) < 0.16, iterations < 16 {
            background = blend(background, toward: white, factor: 0.10)
            iterations += 1
        }

        iterations = 0
        while relativeLuminance(background) > 0.23, iterations < 20 {
            background = SubjectRGBAColor(
                red: background.red * 0.92,
                green: background.green * 0.92,
                blue: background.blue * 0.92,
                alpha: 1.0
            )
            iterations += 1
        }

        return (background: background, foreground: white)
    }

    // MARK: - Color Space Helpers

    private static func linearizeChannel(_ value: Double) -> Double {
        let clamped = min(max(value, 0.0), 1.0)
        if clamped <= 0.03928 {
            return clamped / 12.92
        }
        return pow((clamped + 0.055) / 1.055, 2.4)
    }

    private static func blend(
        _ color: SubjectRGBAColor,
        toward target: SubjectRGBAColor,
        factor: Double
    ) -> SubjectRGBAColor {
        let t = min(max(factor, 0.0), 1.0)
        return SubjectRGBAColor(
            red: color.red + (target.red - color.red) * t,
            green: color.green + (target.green - color.green) * t,
            blue: color.blue + (target.blue - color.blue) * t,
            alpha: color.alpha + (target.alpha - color.alpha) * t
        )
    }

    private static func rgbToHSB(r: Double, g: Double, b: Double) -> (h: Double, s: Double, v: Double) {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC

        let v = maxC
        let s = maxC > 0 ? delta / maxC : 0
        var h = 0.0

        if delta > 0 {
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
                if h < 0 { h += 6.0 }
            } else if maxC == g {
                h = ((b - r) / delta) + 2.0
            } else {
                h = ((r - g) / delta) + 4.0
            }
            h /= 6.0
        }
        return (h: h, s: s, v: v)
    }

    private static func hsbToRGB(h: Double, s: Double, v: Double) -> (r: Double, g: Double, b: Double) {
        let clampedS = min(max(s, 0.0), 1.0)
        let clampedV = min(max(v, 0.0), 1.0)
        let wrappedH = (h.truncatingRemainder(dividingBy: 1.0) + 1.0).truncatingRemainder(dividingBy: 1.0)

        let c = clampedV * clampedS
        let sector = wrappedH * 6.0
        let x = c * (1.0 - abs(sector.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = clampedV - c

        let rgbPrime: (Double, Double, Double)
        switch sector {
        case 0..<1: rgbPrime = (c, x, 0)
        case 1..<2: rgbPrime = (x, c, 0)
        case 2..<3: rgbPrime = (0, c, x)
        case 3..<4: rgbPrime = (0, x, c)
        case 4..<5: rgbPrime = (x, 0, c)
        default: rgbPrime = (c, 0, x)
        }
        return (r: rgbPrime.0 + m, g: rgbPrime.1 + m, b: rgbPrime.2 + m)
    }

    // MARK: - UIKit Bridge & Cache

    #if canImport(UIKit)
    private static let sampleSize = 48
    private static let cacheLock = NSLock()
    private static var paletteCache: [URL: SubjectThemePalette] = [:]

    static func cachedPalette(for url: URL) -> SubjectThemePalette? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return paletteCache[url]
    }

    /// Downsamples `cgImage` to a `48 × 48` sRGB bitmap off-main and extracts its adaptive theme.
    static func analyze(cgImage: CGImage, cacheKey: URL? = nil) -> SubjectThemePalette? {
        if let cacheKey, let cached = cachedPalette(for: cacheKey) {
            return cached
        }

        let width = sampleSize
        let height = sampleSize
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var bytes = [UInt8](repeating: 0, count: height * bytesPerRow)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let rendered: Bool = bytes.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  )
            else {
                return false
            }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered, let palette = analyze(rgbaBytes: bytes, width: width, height: height) else {
            return nil
        }

        if let cacheKey {
            cacheLock.lock()
            paletteCache[cacheKey] = palette
            cacheLock.unlock()
        }
        return palette
    }
    #endif
}

#if canImport(UIKit)
extension SubjectRGBAColor {
    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

extension SubjectThemePalette {
    var preferredUserInterfaceStyle: UIUserInterfaceStyle {
        locksToDarkMode ? .dark : .unspecified
    }

    var backgroundColor: UIColor {
        let dark = darkBackground.uiColor
        if locksToDarkMode {
            return dark
        }
        let light = lightBackground.uiColor
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var accentColor: UIColor {
        let dark = darkAccent.uiColor
        if locksToDarkMode {
            return dark
        }
        let light = lightAccent.uiColor
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var watchButtonBackgroundColor: UIColor {
        let dark = darkButtonBackground.uiColor
        if locksToDarkMode {
            return dark
        }
        let light = lightButtonBackground.uiColor
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var watchButtonForegroundColor: UIColor {
        let dark = darkButtonForeground.uiColor
        if locksToDarkMode {
            return dark
        }
        let light = lightButtonForeground.uiColor
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var primaryTextColor: UIColor {
        let dark = UIColor(white: 0.96, alpha: 1.0)
        if locksToDarkMode { return dark }
        let light = UIColor(white: 0.08, alpha: 1.0)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var secondaryTextColor: UIColor {
        let dark = UIColor(white: 1.0, alpha: 0.70)
        if locksToDarkMode { return dark }
        let light = UIColor(white: 0.08, alpha: 0.64)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var tertiaryTextColor: UIColor {
        let dark = UIColor(white: 1.0, alpha: 0.48)
        if locksToDarkMode { return dark }
        let light = UIColor(white: 0.08, alpha: 0.42)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var metadataPillBackgroundColor: UIColor {
        let dark = UIColor(white: 1.0, alpha: 0.14)
        if locksToDarkMode { return dark }
        let light = UIColor(white: 0.0, alpha: 0.07)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var metadataPillBorderColor: UIColor {
        let dark = UIColor(white: 1.0, alpha: 0.20)
        if locksToDarkMode { return dark }
        let light = UIColor(white: 0.0, alpha: 0.11)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var ratingStarColor: UIColor {
        let dark = UIColor(red: 1.0, green: 0.84, blue: 0.25, alpha: 1.0)
        if locksToDarkMode { return dark }
        let light = UIColor(red: 0.84, green: 0.56, blue: 0.0, alpha: 1.0)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var glassFallbackFillColor: UIColor {
        let dark = UIColor(white: 1.0, alpha: 0.10)
        if locksToDarkMode { return dark }
        let light = UIColor(white: 1.0, alpha: 0.45)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    var glassFallbackBorderColor: UIColor {
        let dark = UIColor(white: 1.0, alpha: 0.24)
        if locksToDarkMode { return dark }
        let light = UIColor(white: 0.0, alpha: 0.14)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }
}
#endif
