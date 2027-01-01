#if canImport(UIKit)
import CoreImage
import UIKit

/// Processed low-resolution ambient strips derived from a live video frame.
struct PlaybackAmbientSample {
    let topBarImage: UIImage
    let bottomGlowImage: UIImage
}

/// Converts video snapshots into blurred, edge-mirrored strips off the main thread
/// so the dark frosted title bar and bottom stage-light overlay update smoothly.
final class PlaybackAmbientProcessor {
    private let processingQueue = DispatchQueue(
        label: "m20.bgm.downloader.playback.ambient",
        qos: .userInitiated
    )
    private let lock = NSLock()
    private var isProcessing = false
    private var generation: UInt64 = 0
    private lazy var ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false,
    ])

    func reset() {
        lock.lock()
        generation &+= 1
        lock.unlock()
    }

    func process(frame: UIImage, completion: @escaping @MainActor (PlaybackAmbientSample) -> Void) {
        guard let cgImage = frame.cgImage else { return }

        lock.lock()
        if isProcessing {
            lock.unlock()
            return
        }
        isProcessing = true
        let expectedGeneration = generation
        lock.unlock()

        processingQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.isProcessing = false
                self.lock.unlock()
            }

            guard let sample = self.makeSample(from: cgImage) else { return }

            self.lock.lock()
            let isCurrent = self.generation == expectedGeneration
            self.lock.unlock()
            guard isCurrent else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let stillCurrent = self.generation == expectedGeneration
                self.lock.unlock()
                guard stillCurrent else { return }
                completion(sample)
            }
        }
    }

    private func makeSample(from cgImage: CGImage) -> PlaybackAmbientSample? {
        let source = CIImage(cgImage: cgImage)
        let extent = source.extent
        guard extent.width >= 4, extent.height >= 4 else { return nil }

        // Core Image uses a bottom-left origin: upper 42% is y in [0.58 * H, H].
        let topCrop = CGRect(
            x: extent.minX,
            y: extent.minY + extent.height * 0.58,
            width: extent.width,
            height: extent.height * 0.42
        )
        // Lower 45% is y in [0, 0.45 * H].
        let bottomCrop = CGRect(
            x: extent.minX,
            y: extent.minY,
            width: extent.width,
            height: extent.height * 0.45
        )
        let outputSize = CGSize(width: 64, height: 24)

        guard let topBarImage = renderStrip(
            from: source,
            cropRect: topCrop,
            outputSize: outputSize,
            flipVertically: true,
            blurRadius: 6.0,
            saturation: 1.25,
            brightness: 0.0,
            contrast: 1.05
        ),
        let bottomGlowImage = renderStrip(
            from: source,
            cropRect: bottomCrop,
            outputSize: outputSize,
            flipVertically: true,
            blurRadius: 10.0,
            saturation: 1.35,
            brightness: 0.04,
            contrast: 1.08
        ) else {
            return nil
        }

        return PlaybackAmbientSample(topBarImage: topBarImage, bottomGlowImage: bottomGlowImage)
    }

    private func renderStrip(
        from source: CIImage,
        cropRect: CGRect,
        outputSize: CGSize,
        flipVertically: Bool,
        blurRadius: Double,
        saturation: Double,
        brightness: Double,
        contrast: Double
    ) -> UIImage? {
        guard cropRect.width >= 1, cropRect.height >= 1 else { return nil }
        let targetRect = CGRect(origin: .zero, size: outputSize)

        var image = source
            .cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))
            .transformed(by: CGAffineTransform(
                scaleX: outputSize.width / cropRect.width,
                y: outputSize.height / cropRect.height
            ))

        if flipVertically {
            // Mirror across the horizontal axis so the video's top/bottom edge meets the adjacent bar seamlessly.
            image = image.transformed(by: CGAffineTransform(
                a: 1, b: 0, c: 0, d: -1, tx: 0, ty: outputSize.height
            ))
        }

        let filtered = image
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: saturation,
                kCIInputBrightnessKey: brightness,
                kCIInputContrastKey: contrast,
            ])
            .cropped(to: targetRect)

        guard let rendered = ciContext.createCGImage(filtered, from: targetRect) else {
            return nil
        }
        return UIImage(cgImage: rendered)
    }
}

/// Renders a soft backlit curtain glow sampled from the bottom edge of the playing video,
/// illuminating the upper section below the player without affecting scrolling or interaction.
final class PlaybackAmbientLightView: UIView {
    private let glowImageView = UIImageView()
    private let verticalMaskLayer = CAGradientLayer()
    private let topSheenLayer = CAGradientLayer()
    private let activeGlowAlpha: CGFloat = 0.48

    override init(frame: CGRect = .zero) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear

        glowImageView.contentMode = .scaleToFill
        glowImageView.alpha = 0
        glowImageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glowImageView)
        NSLayoutConstraint.activate([
            glowImageView.topAnchor.constraint(equalTo: topAnchor),
            glowImageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glowImageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glowImageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        verticalMaskLayer.colors = [
            UIColor(white: 1, alpha: 0.92).cgColor,
            UIColor(white: 1, alpha: 0.72).cgColor,
            UIColor(white: 1, alpha: 0.34).cgColor,
            UIColor(white: 1, alpha: 0.10).cgColor,
            UIColor(white: 1, alpha: 0.0).cgColor,
        ]
        verticalMaskLayer.locations = [0.0, 0.20, 0.50, 0.80, 1.0]
        verticalMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        verticalMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        glowImageView.layer.mask = verticalMaskLayer

        topSheenLayer.colors = [
            UIColor.white.withAlphaComponent(0.06).cgColor,
            UIColor.clear.cgColor,
        ]
        topSheenLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        topSheenLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        topSheenLayer.opacity = 0
        layer.addSublayer(topSheenLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        verticalMaskLayer.frame = glowImageView.bounds
        topSheenLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, 56))
        CATransaction.commit()
    }

    func updateAmbientImage(_ image: UIImage?) {
        if let image {
            if glowImageView.alpha < 0.01 {
                glowImageView.image = image
                UIView.animate(
                    withDuration: 0.45,
                    delay: 0,
                    options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.glowImageView.alpha = self.activeGlowAlpha
                }
                animateSheenOpacity(to: 1.0, duration: 0.45)
            } else {
                UIView.transition(
                    with: glowImageView,
                    duration: 0.35,
                    options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.glowImageView.image = image
                }
                glowImageView.alpha = activeGlowAlpha
                animateSheenOpacity(to: 1.0, duration: 0.35)
            }
        } else {
            animateSheenOpacity(to: 0.0, duration: 0.35)
            UIView.animate(
                withDuration: 0.35,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                self.glowImageView.alpha = 0
            } completion: { [weak self] _ in
                guard let self, self.glowImageView.alpha == 0 else { return }
                self.glowImageView.image = nil
            }
        }
    }

    private func animateSheenOpacity(to target: Float, duration: CFTimeInterval) {
        let current = topSheenLayer.presentation()?.opacity ?? topSheenLayer.opacity
        guard abs(current - target) > 0.01 else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = current
        animation.toValue = target
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        topSheenLayer.opacity = target
        topSheenLayer.add(animation, forKey: "opacity")
    }
}
#endif
