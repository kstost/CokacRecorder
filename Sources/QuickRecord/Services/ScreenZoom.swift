import AppKit
import CoreMedia
import OSLog
import ScreenCaptureKit

private let log = Logger(subsystem: "com.cokac.CokacRecorder", category: "ScreenZoom")

/// What the zoom keys do with the mouse (`DrawTool.zoom`, ⌃⌥ by default).
enum ZoomInput {
    /// The wheel or two fingers: up zooms in. `precise` is a trackpad or Magic Mouse.
    case scroll(CGFloat, precise: Bool)
    /// A pinch on the trackpad: apart zooms in.
    case pinch(CGFloat)
    /// A click: back to normal size.
    case reset
}

/// Zooms the whole screen around the pointer while recording: the screen itself, not
/// only the video.
///
/// A borderless window over the display shows a live picture of the display
/// (ScreenCaptureKit, without the pointer and without CokacRecorder's overlays), scaled up
/// around the pointer: the point under the pointer stays where it is while the level eases
/// to each new value. The view then stays still, so underlines and arrows can be drawn on
/// it; it moves only while the zoom keys are held and the
/// pointer moves, toward where the pointer goes. While zoomed the window takes clicks:
/// what is under a click on screen is not what the picture shows there, so a click goes
/// back to normal size instead of reaching the app (the window covers the menu bar too,
/// and this keeps it from ever being stuck behind the picture). The window is recorded
/// like the other overlays, so the video zooms with the screen. At normal size the window
/// goes away and capture stops; if capture can't start, zoom gives up the same way.
@MainActor
final class ScreenZoom {
    static let maxLevel: CGFloat = 5

    private let screen: NSScreen
    private let displayID: CGDirectDisplayID
    /// The overlay the zoom sits under, so drawings stay on top.
    private weak var above: NSWindow?
    private var window: NSWindow?
    private let picture = CALayer()
    private var stream: SCStream?
    private var sink: ZoomFrameSink?
    private var starting = false
    private var timer: Timer?
    private(set) var level: CGFloat = 1
    private var target: CGFloat = 1
    /// Where the picture's corner is: a point x of the screen shows at offset + level·x.
    private var offset: CGPoint = .zero
    /// The zoom keys are held: moving the pointer moves the view.
    private var panning = false
    private var lastMouse: CGPoint?
    private var movedThisPan = false
    private var panSince: CFTimeInterval = 0
    /// ⌃⌥ is also the way to ⌃⌥⌘ (the pen): the keys must stay alone this long before
    /// the pointer moves the view or a click resets, so passing through them does nothing.
    private static let settle: CFTimeInterval = 0.2

    /// The zoom window's number appeared (to record it) or went away (nil).
    var onWindow: ((Int, Bool) -> Void)?
    /// The level is about to change: what was drawn no longer matches the screen.
    var onChange: (() -> Void)?

    init(screen: NSScreen, displayID: CGDirectDisplayID, below overlay: NSWindow?) {
        self.screen = screen
        self.displayID = displayID
        self.above = overlay
    }

    var isZoomed: Bool { level > 1.001 || target > 1.001 }

    func handle(_ input: ZoomInput) {
        var next = target
        switch input {
        case let .scroll(delta, precise):
            // A wheel notch is about 1; a trackpad sends many small steps.
            next *= precise ? exp(delta * 0.012) : pow(1.25, max(-3, min(3, delta)))
        case let .pinch(magnification):
            next *= 1 + magnification
        case .reset:
            guard !panning || CACurrentMediaTime() - panSince >= Self.settle else { return }
            next = 1
        }
        next = min(max(next, 1), Self.maxLevel)
        guard abs(next - target) > 0.0001 else { return }
        onChange?()
        target = next
        if target > 1 { show() }
        startTicking()
    }

    /// The zoom keys went down or up.
    func setPanning(_ on: Bool) {
        guard on != panning else { return }
        panning = on
        panSince = CACurrentMediaTime()
        lastMouse = on ? localMouse() : nil
        movedThisPan = false
    }

    /// Back to normal size, eased.
    func reset() {
        guard isZoomed else { return }
        handle(.reset)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        stopCapture()
        if let window {
            onWindow?(window.windowNumber, false)
            window.orderOut(nil)
        }
        window = nil
        level = 1
        target = 1
        offset = .zero
    }

    // MARK: Window and capture

    private func show() {
        if window == nil {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.hidesOnDeactivate = false
            panel.isOpaque = true
            panel.backgroundColor = .black
            panel.hasShadow = false
            // Takes the clicks while zoomed, so none lands somewhere other than shown.
            panel.ignoresMouseEvents = false
            panel.becomesKeyOnlyIfNeeded = true
            // One level under the drawing overlay, so a click on the zoom (which brings a
            // window to the front of its level) can never put it over the drawings.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0 // shown with the first picture
            panel.setFrame(screen.frame, display: false)
            let view = ZoomView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onClick = { [weak self] in self?.reset() }
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.black.cgColor
            picture.anchorPoint = .zero
            picture.frame = view.bounds
            picture.contentsGravity = .resize
            picture.actions = ["contents": NSNull(), "transform": NSNull(), "position": NSNull(), "anchorPoint": NSNull(), "bounds": NSNull()]
            view.layer?.addSublayer(picture)
            panel.contentView = view
            if let above { panel.order(.below, relativeTo: above.windowNumber) } else { panel.orderFrontRegardless() }
            window = panel
            onWindow?(panel.windowNumber, true)
        }
        if stream == nil, !starting { startCapture() }
    }

    private func startCapture() {
        starting = true
        let zoomNumber = window?.windowNumber
        let scale = screen.backingScaleFactor
        let size = screen.frame.size
        let displayID = displayID
        Task { @MainActor in
            var started = false
            defer {
                self.starting = false
                if !started { self.captureDidNotStart(for: zoomNumber) }
            }
            do {
                // The zoom window and the overlays must not be in their own picture. Wait
                // until the new window is listed, or it would show itself, ever smaller.
                var content: SCShareableContent?
                for _ in 0..<20 {
                    let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    if zoomNumber == nil || c.windows.contains(where: { Int($0.windowID) == zoomNumber }) { content = c; break }
                    try await Task.sleep(nanoseconds: 30_000_000)
                }
                guard let content, self.window != nil, self.window?.windowNumber == zoomNumber else { return }
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return }
                let ownPID = ProcessInfo.processInfo.processIdentifier
                let overlayLevel = Int(CGWindowLevelForKey(.screenSaverWindow)) - 1
                let excluded = content.windows.filter { $0.owningApplication?.processID == ownPID && $0.windowLayer >= overlayLevel }
                let filter = SCContentFilter(display: display, excludingWindows: excluded)
                let configuration = SCStreamConfiguration()
                configuration.width = Int(size.width * scale)
                configuration.height = Int(size.height * scale)
                configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                configuration.showsCursor = false
                configuration.pixelFormat = kCVPixelFormatType_32BGRA
                configuration.queueDepth = 5
                let sink = ZoomFrameSink { [weak self] surface in
                    MainActor.assumeIsolated { self?.showPicture(surface) }
                }
                let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
                try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
                try await stream.startCapture()
                // Gone, or replaced by a window this picture doesn't leave out.
                guard self.window != nil, self.window?.windowNumber == zoomNumber else {
                    try? await stream.stopCapture()
                    return
                }
                self.stream = stream
                self.sink = sink
                started = true
            } catch {
                log.error("Zoom capture failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Capture didn't start. For this window, give up: an unseen window (alpha 0 until the
    /// first picture) must not stay over the screen taking clicks. If the window was
    /// replaced meanwhile, start again for the new one.
    private func captureDidNotStart(for zoomNumber: Int?) {
        guard let window, stream == nil else { return }
        if window.windowNumber == zoomNumber {
            log.error("Zoom gave up: no picture of the display")
            stop()
        } else if !starting {
            startCapture()
        }
    }

    private func stopCapture() {
        if let stream {
            Task { try? await stream.stopCapture() }
        }
        stream = nil
        sink = nil
    }

    private func showPicture(_ surface: IOSurface) {
        guard let window else { return }
        picture.contents = surface
        if window.alphaValue < 1 {
            window.alphaValue = 1
            apply()
        }
    }

    // MARK: Easing

    private func startTicking() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let mouse = localMouse()
        // Ease toward the target: quick at first, gentle at the end (about 0.3 s), keeping
        // the point under the pointer where it is.
        if level != target {
            let step = (target - level) * 0.18
            let next = abs(target - level) < 0.002 ? target : level + step
            offset = CGPoint(x: mouse.x - next * (mouse.x - offset.x) / level,
                             y: mouse.y - next * (mouse.y - offset.y) / level)
            level = next
        }
        // Keys held and the pointer moved: the view goes the way the pointer goes, as far
        // as it would at the pointer's place in the old follow-the-pointer zoom.
        let settled = CACurrentMediaTime() - panSince >= Self.settle
        if panning, settled, let last = lastMouse, last != mouse {
            if !movedThisPan {
                movedThisPan = true
                onChange?()
            }
            offset.x += (1 - level) * (mouse.x - last.x)
            offset.y += (1 - level) * (mouse.y - last.y)
        }
        lastMouse = panning ? mouse : nil
        clampOffset()
        apply()
        if level == 1, target == 1 {
            // Back to normal: nothing to show, nothing to capture.
            timer?.invalidate()
            timer = nil
            stopCapture()
            if let window {
                onWindow?(window.windowNumber, false)
                window.orderOut(nil)
            }
            window = nil
        }
    }

    /// The pointer in the display's own coordinates, kept on the display.
    private func localMouse() -> CGPoint {
        let m = NSEvent.mouseLocation
        let f = screen.frame
        return CGPoint(x: min(max(m.x - f.minX, 0), f.width), y: min(max(m.y - f.minY, 0), f.height))
    }

    /// The picture always covers the whole display: no black edge.
    private func clampOffset() {
        let size = screen.frame.size
        offset.x = min(max(offset.x, size.width * (1 - level)), 0)
        offset.y = min(max(offset.y, size.height * (1 - level)), 0)
    }

    private func apply() {
        guard let view = window?.contentView else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.bounds = CGRect(origin: .zero, size: view.bounds.size)
        picture.position = offset
        picture.transform = CATransform3DMakeScale(level, level, 1)
        CATransaction.commit()
    }
}

/// Takes clicks so the app underneath gets none while zoomed; a click goes back to
/// normal size.
private final class ZoomView: NSView {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onClick?() }
    override func otherMouseDown(with event: NSEvent) { onClick?() }
}

/// Hands each new frame's surface to the main thread. Frames that repeat the last one
/// (idle, no change on screen) carry no picture and are skipped.
private final class ZoomFrameSink: NSObject, SCStreamOutput {
    let queue = DispatchQueue(label: "com.cokac.CokacRecorder.zoom", qos: .userInteractive)
    private let onFrame: (IOSurface) -> Void

    init(onFrame: @escaping (IOSurface) -> Void) {
        self.onFrame = onFrame
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let raw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: raw), status != .complete {
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() else { return }
        let onFrame = onFrame
        DispatchQueue.main.async { onFrame(surface) }
    }
}
