import CoreImage
import ScreenCaptureKit
import SwiftUI

/// Live copy of the screen behind the notch window's glass band (our own windows excluded), for the captured glass.
/// Needs Screen Recording permission. Only changed frames are rendered and published.
final class Backdrop: NSObject, ObservableObject, SCStreamOutput, @unchecked Sendable {
    struct Region: Equatable {
        let displayID: CGDirectDisplayID
        let rect: CGRect
        let scale: CGFloat
    }

    static let shared = Backdrop()
    @Published private var frame: (frost: Double, image: CGImage)?
    var image: CGImage? { frame?.image }

    func image(for frost: Double) -> CGImage? {
        frame?.frost == frost ? frame?.image : nil
    }

    @MainActor private var region: Region?
    @MainActor private var revision = 0
    @MainActor private var installedRevision: Int?
    @MainActor private var stream: SCStream?
    @MainActor private var capturing = false
    @MainActor private var idle = false
    @MainActor private var updating = false

    private let queue = DispatchQueue(label: "backdrop")
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])
    // Kept on the sample queue so changing Settings can re-render a paused capture.
    private var outputStream: ObjectIdentifier?
    private var outputRevision = 0
    private var pointHeight: CGFloat = 1
    private var capture: CIImage?
    private var frost = GlassMode.liquidGlass.rawValue
    private var nextFrostedFrame = DispatchTime(uptimeNanoseconds: 0)
    private var pendingRender: DispatchWorkItem?
    private var lastSum: UInt64 = 0, lastLook = Date.distantPast

    /// Screen Recording was just switched on: start the capture that failed at launch, without a relaunch.
    @MainActor func retry() { updateCapture() }

    @MainActor func configure(_ region: Region?) {
        guard self.region != region else { return }
        self.region = region
        revision += 1
        let revision = self.revision
        frame = nil
        queue.async {
            self.outputStream = nil
            self.outputRevision = revision
            self.pointHeight = max(1, region?.rect.height ?? 1)
            self.capture = nil
            self.pendingRender?.cancel()
            self.pendingRender = nil
            self.lastSum = 0
            self.lastLook = .distantPast
        }
        updateCapture()
    }

    /// Keep the last frame while idle and serialize stream changes with display reconfigurations.
    @MainActor func setIdle(_ idle: Bool) {
        self.idle = idle
        updateCapture()
    }

    @MainActor private func updateCapture() {
        guard !updating else { return }
        updating = true
        Task {
            defer { updating = false }
            while true {
                if installedRevision != revision {
                    if capturing, let stream { try? await stream.stopCapture() }
                    stream = nil
                    capturing = false
                    installedRevision = nil
                    guard let region, !idle else { return }
                    let targetRevision = revision
                    do {
                        guard let replacement = try await makeStream(for: region) else {
                            if revision != targetRevision { continue }
                            return
                        }
                        guard revision == targetRevision else { continue }
                        stream = replacement
                        installedRevision = targetRevision
                        let identity = ObjectIdentifier(replacement)
                        queue.async { self.outputStream = identity }
                    } catch {
                        if revision != targetRevision { continue }
                        NSLog("Backdrop: capture failed: \(error)")
                        return
                    }
                }
                guard let stream, capturing == idle else { return }
                let shouldCapture = !idle
                do {
                    if shouldCapture { try await stream.startCapture() }
                    else { try await stream.stopCapture() }
                    capturing = shouldCapture
                } catch {
                    if installedRevision != revision { continue }
                    NSLog("Backdrop: capture failed: \(error)")
                    return
                }
            }
        }
    }

    @MainActor private func makeStream(for region: Region) async throws -> SCStream? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else { return nil }
        // Exclude our own windows by window: an accessory app may not match by app.
        let mine = content.windows.filter { $0.owningApplication?.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingWindows: mine)
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = region.rect
        cfg.width = max(1, Int((region.rect.width * region.scale).rounded()))
        cfg.height = max(1, Int((region.rect.height * region.scale).rounded()))
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.showsCursor = false
        cfg.queueDepth = 3
        let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        return stream
    }

    func setFrost(_ frost: Double) {
        queue.async {
            guard self.frost != frost else { return }
            self.frost = frost
            self.pendingRender?.cancel()
            self.pendingRender = nil
            self.publishCapture()
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        // Skip frames where nothing behind the glass changed (most of the time, it is the menu bar).
        guard outputStream == ObjectIdentifier(stream), type == .screen, let pb = sb.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        // Our own window's redraws mark this area dirty even though the window is excluded, so a frame can arrive
        // with identical pixels; publishing it would redraw us and loop. Skip it unless the pixels changed.
        if DrawClock.paused {   // paused: look at most twice a second
            guard Date().timeIntervalSince(lastLook) > 0.5 else { return }
            lastLook = Date()
        }
        guard let (checksum, hasColor) = Self.signature(pb), checksum != lastSum else { return }
        lastSum = checksum
        capture = hasColor ? CIImage(cvPixelBuffer: pb) : nil
        scheduleCaptureRender()
    }

    private func scheduleCaptureRender() {
        // Coalesce moving backgrounds while frosted. The wave and lyric timelines still draw independently.
        guard pendingRender == nil else { return }
        guard frost > 0, DispatchTime.now() < nextFrostedFrame else {
            publishCapture()
            return
        }
        let render = DispatchWorkItem { [weak self] in
            self?.pendingRender = nil
            self?.publishCapture()
        }
        pendingRender = render
        queue.asyncAfter(deadline: nextFrostedFrame, execute: render)
    }

    private func publishCapture() {
        nextFrostedFrame = .now() + .milliseconds(67)
        let frost = self.frost
        let revision = outputRevision
        let image = capture.flatMap { Self.render($0, frost: frost, pointHeight: pointHeight) }
        DispatchQueue.main.async {
            guard self.revision == revision else { return }
            self.frame = image.map { (frost, $0) }
        }
    }

    static func render(_ source: CIImage, frost: Double, pointHeight: CGFloat) -> CGImage? {
        guard frost > 0 else { return imageContext.createCGImage(source, from: source.extent) }
        let sigma = 7 * frost * source.extent.height / pointHeight
        // A strong blur removes fine detail. Rendering fewer pixels also reduces texture uploads.
        let scale = min(1, max(0.25, 2 / sigma))
        let reduced = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = reduced.clampedToExtent().applyingGaussianBlur(sigma: sigma * scale)
        return imageContext.createCGImage(blurred, from: reduced.extent.integral)
    }

    /// Ignore row padding and alpha when checking whether the capture contains visible pixels.
    private static func signature(_ pb: CVPixelBuffer) -> (UInt64, Bool)? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let width = CVPixelBufferGetWidth(pb), stride = CVPixelBufferGetBytesPerRow(pb)
        var hash: UInt64 = 1469598103934665603
        var rgb: UInt32 = 0
        for y in 0..<CVPixelBufferGetHeight(pb) {
            let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                let pixel = row[x] & 0x00ffffff
                rgb |= pixel
                hash = (hash ^ UInt64(pixel)) &* 1099511628211
            }
        }
        return (hash, rgb != 0)
    }
}
