import AppKit
import CoreMedia
import OSLog
import QuickRecordCore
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
/// around the pointer: the point under the pointer stays where it is while the level
/// glides to each new value. The view then stays still, so underlines and arrows can be
/// drawn on it; it moves only while the zoom keys are held and the pointer moves, gliding
/// toward where the pointer goes and easing into the screen's edges. Every motion is a
/// spring (`ZoomCamera`) stepped once per frame the screen shows (`ScreenFrameClock`),
/// and the zoom starts only once the first picture is up, so it never jumps. Zoomed,
/// letting go of the zoom keys and pressing them again recenters: what the pointer is
/// on glides to the middle of the display (as near as the edges allow) and the pointer
/// is carried along with it, while the mouse still moves it freely on top; pressing
/// them again during the glide turns it, without a stop, toward what the pointer is on
/// then. While zoomed the window takes clicks:
/// what is under a click on screen is not what the picture shows there, so a click goes
/// back to normal size instead of reaching the app (the window covers the menu bar too,
/// and this keeps it from ever being stuck behind the picture). The window is recorded
/// like the other overlays, so the video zooms with the screen. At normal size the window
/// goes away and capture stops; if capture can't start, zoom gives up the same way.
@MainActor
final class ScreenZoom {
    private let screen: NSScreen
    private let displayID: CGDirectDisplayID
    /// The overlay the zoom sits under, so drawings stay on top.
    private weak var above: NSWindow?
    private var window: NSWindow?
    private let picture = CALayer()
    private var stream: SCStream?
    private var sink: ZoomFrameSink?
    private var starting = false
    /// Steps the motion once per frame shown; paused while nothing moves.
    private var clock: ScreenFrameClock?
    /// Where the view looks and how it moves there.
    private var camera: ZoomCamera
    /// The first picture is up: until then the window is unseen and the zoom waits, so
    /// it starts from 1× on screen instead of jumping in part-way.
    private var hasPicture = false
    /// The zoom keys are held: moving the pointer moves the view.
    private var panning = false
    /// Where the pointer was at the end of the last frame, after any move of ours: the
    /// difference to where it is now is the user's own move.
    private var pointer: CGPoint?
    private var movedThisPan = false
    private var panSince: CFTimeInterval = 0
    /// The zoom keys went down again while zoomed: recenter once they have settled,
    /// unless the wheel turns or the user moves the mouse first (a zoom or a pan was
    /// meant): how far they moved it since the keys went down.
    private var recenterPending = false
    private var movedSincePress: CGFloat = 0
    /// While recentering, the screen point going to the middle and where it showed last
    /// frame: the pointer is carried by as much as it moves.
    private var riding: CGPoint?
    private var ridingShown: CGPoint = .zero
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
        camera = ZoomCamera(size: screen.frame.size)
    }

    var isZoomed: Bool { camera.isZoomed }

    func handle(_ input: ZoomInput) {
        let changed: Bool
        switch input {
        case let .scroll(delta, precise):
            changed = camera.zoom(scroll: Double(delta), precise: precise)
        case let .pinch(magnification):
            changed = camera.zoom(by: 1 + Double(magnification))
        case .reset:
            guard !panning || CACurrentMediaTime() - panSince >= Self.settle else { return }
            changed = camera.zoomToNormal()
        }
        recenterPending = false // zooming, not recentering
        guard changed else { return }
        onChange?()
        if camera.targetLevel > 1 { show() }
        run()
    }

    /// The zoom keys went down or up.
    func setPanning(_ on: Bool) {
        guard on != panning else { return }
        panning = on
        panSince = CACurrentMediaTime()
        // Fresh: the clock may have been paused, and a stale place would read as a move.
        pointer = localMouse()
        movedThisPan = false
        recenterPending = on && camera.isZoomed
        movedSincePress = 0
        // Zoomed and still: the clock is paused; the pointer may move the view now.
        if on, camera.isZoomed { run() }
    }

    /// Back to normal size, eased.
    func reset() {
        guard isZoomed else { return }
        handle(.reset)
    }

    func stop() {
        endRide()
        recenterPending = false
        clock?.invalidate()
        clock = nil
        stopCapture()
        closeWindow()
        camera = ZoomCamera(size: screen.frame.size)
    }

    private func closeWindow() {
        if let window {
            onWindow?(window.windowNumber, false)
            // Gone in one frame: the picture is the screen as it is (1×), so nothing
            // changes on screen. (With the system's close animation the whole screen went
            // soft for a few frames: the window fades out blurring.)
            window.alphaValue = 0
            window.orderOut(nil)
        }
        window = nil
        hasPicture = false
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
            // No appear or close animation: it covers the whole screen, and the system's
            // fades blur it.
            panel.animationBehavior = .none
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
        Task { @MainActor [self] in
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
        if !hasPicture {
            // At 1× still (the zoom waited for this), so the picture lies exactly over
            // the screen it shows: it comes in unseen, and the zoom starts from here.
            hasPicture = true
            apply()
            window.alphaValue = 1
        }
    }

    // MARK: Motion

    /// Moves on every frame from now until nothing moves.
    private func run() {
        if let clock {
            clock.isRunning = true
        } else {
            // As fast as the screen goes (120 Hz on ProMotion), and evenly: the whole
            // screen moves.
            clock = ScreenFrameClock(screen: screen, preferredRate: 120) { [weak self] dt in self?.frame(dt) }
        }
    }

    private func frame(_ dt: CFTimeInterval) {
        if dt > 0.045 {
            // A frame came late: the motion stood still on screen that long. To tell a
            // busy main thread from a busy system: `log stream --predicate
            // 'subsystem == "com.cokac.CokacRecorder" AND category == "ScreenZoom"'`.
            log.notice("Zoom frame late: \(Int(dt * 1000), privacy: .public) ms since the last (level \(String(format: "%.2f", self.camera.level), privacy: .public))")
        }
        let mouse = localMouse()
        // The user's own move since the last frame (ours are in `pointer` already).
        let moved = pointer.map { CGPoint(x: mouse.x - $0.x, y: mouse.y - $0.y) } ?? .zero
        pointer = mouse
        if window != nil, !hasPicture {
            // Waiting for the first picture: hold still.
            return
        }
        let settled = CACurrentMediaTime() - panSince >= Self.settle
        if recenterPending {
            movedSincePress += hypot(moved.x, moved.y)
            if movedSincePress > 3 { recenterPending = false } // panning, not recentering
        }
        if recenterPending, panning, settled {
            // Pressed again and held alone (not on the way to the pen's keys): recenter on
            // what the pointer is on. During a glide this turns it: the spring keeps its
            // speed and bends toward the new target, without a stop.
            recenterPending = false
            if camera.isZoomed {
                let thing = camera.recenter(on: mouse)
                if camera.isAtRest {
                    riding = nil
                } else {
                    onChange?()
                    riding = thing
                    ridingShown = camera.displayPoint(ofScreen: thing)
                }
            }
        }
        // Keys held and the pointer moved: the view glides the way the pointer goes. Not
        // during a recentering glide: the mouse moves the pointer freely then.
        if riding == nil, panning, settled, camera.isZoomed, moved != .zero {
            if !movedThisPan {
                movedThisPan = true
                onChange?()
            }
            camera.pan(pointerMoved: moved)
        }
        camera.step(dt: dt, pointer: mouse)
        if let thing = riding {
            // Carry the pointer by as much as what it was on moved, on top of the user's
            // own moves: it goes with the glide and still follows the mouse.
            let shown = camera.displayPoint(ofScreen: thing)
            let carry = CGPoint(x: shown.x - ridingShown.x, y: shown.y - ridingShown.y)
            ridingShown = shown
            if carry != .zero {
                let f = screen.frame
                let to = CGPoint(x: min(max(mouse.x + carry.x, 0), f.width - 1),
                                 y: min(max(mouse.y + carry.y, 0), f.height - 1))
                putPointer(at: to)
                pointer = to
            }
            if camera.isAtRest { riding = nil }
        }
        apply()
        guard camera.isAtRest else { return }
        if !camera.isZoomed {
            // Back to normal: nothing to show, nothing to capture.
            clock?.isRunning = false
            stopCapture()
            closeWindow()
        } else if !panning {
            // Zoomed and still: nothing to do until the next input.
            clock?.isRunning = false
        }
    }

    /// The recentering glide no longer carries the pointer.
    private func endRide() {
        riding = nil
    }

    /// Moves the pointer to display point `d` (no permission needed for this).
    private func putPointer(at d: CGPoint) {
        let f = screen.frame
        // Global display coordinates for Quartz: origin at the main display's top left.
        let top = CGDisplayBounds(CGMainDisplayID()).height
        CGWarpMouseCursorPosition(CGPoint(x: f.minX + d.x, y: top - (f.minY + d.y)))
        // Otherwise the mouse stalls for a moment after each move.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// The pointer in the display's own coordinates, kept on the display. Read from
    /// Quartz, which has our own moves of it at once.
    private func localMouse() -> CGPoint {
        let m: CGPoint
        if let q = CGEvent(source: nil)?.location {
            m = CGPoint(x: q.x, y: CGDisplayBounds(CGMainDisplayID()).height - q.y)
        } else {
            m = NSEvent.mouseLocation
        }
        let f = screen.frame
        return CGPoint(x: min(max(m.x - f.minX, 0), f.width), y: min(max(m.y - f.minY, 0), f.height))
    }

    private func apply() {
        guard let view = window?.contentView else { return }
        let level = CGFloat(camera.level)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.bounds = CGRect(origin: .zero, size: view.bounds.size)
        picture.position = camera.offset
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
