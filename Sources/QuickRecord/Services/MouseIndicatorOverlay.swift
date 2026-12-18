import AppKit
import CoreGraphics
import OSLog
import QuickRecordCore

private let log = Logger(subsystem: "com.cokac.CokacRecorder", category: "InputOverlay")

/// Draws input over the recorded display while recording, so it shows up in the video:
/// - the pointer's gestures (`IndicatorView`): presses with a springy circle and ripples,
///   drags with a comet-like trail, drops with a burst and an arrowhead, and scrolling and
///   the trackpad's gestures with a badge, each with its word (Click / Drag / Drop /
///   Scroll ↓ / Zoom In …) and each step in its own colour;
/// - keys (when turned on in settings): every key pressed, in a row at the place chosen
///   in settings (bottom centre by default), led by a keyboard symbol so the row is not
///   taken for a caption. The last key's cap stays pressed in while keys are down, so a
///   long press reads differently from a tap, and the row fades only once all are up.
///
/// Driven by input events only. Mouse events come from a global monitor, which needs no
/// permission. Keys come from a listen-only event tap, which needs Input Monitoring;
/// without it the keys are skipped and recording goes on. macOS does not pass keys typed
/// into password fields (secure input) to event taps, so those never show.
/// The overlay window ignores the mouse and never becomes key, so it changes nothing for
/// the app being used — except while the pen keys (Settings › Shortcut › Draw on screen,
/// ⌃⌥⌘ by default) are held: then it takes the mouse, a drag draws a line
/// (`PenCanvasView`) and the app underneath gets no click or drag. The keys are read by
/// polling the modifier state, which needs no permission. The panel is non-activating,
/// so drawing does not take focus from the app being used. It is recorded because ScreenRecordingService excludes
/// CokacRecorder's other windows one by one instead of the whole app.
@MainActor
final class MouseIndicatorOverlay {
    private let coordinator: RecordingCoordinator
    private let settings: SettingsStore
    private var window: NSWindow?
    private var indicator: IndicatorView?
    private var mouseMonitor: Any?
    private var keyTap: CFMachPort?
    private var keyTapSource: CFRunLoopSource?
    private var activeDisplayID: UInt32?
    private var canvas: PenCanvasView?
    private var penPoll: Timer?
    private var penTool: DrawTool?
    /// ⌘Z removes the last drawing, held only while something drawn is on screen so
    /// that otherwise ⌘Z still reaches the app being used.
    private let undoHotkey = HotkeyService(id: 90)
    /// Settings › Draw on screen › Undo; ⌘Z by default.
    private var undoCombo = PenSettings.defaultUndo
    /// The tools' keys, read when drawing starts.
    private var penTools = DrawToolKeys()
    private var penLaser = false
    /// Where the overlay's screen starts in global coordinates.
    private var screenOrigin: NSPoint = .zero
    /// Scrolling, swiping or zooming changes what is under the drawings: they go.
    private var scrollMonitor: Any?
    private var clearObservers: [(NotificationCenter, NSObjectProtocol)] = []
    /// The whole screen zoomed around the pointer (`DrawTool.zoom`, ⌃⌥ + wheel).
    private var zoom: ScreenZoom?

    init(coordinator: RecordingCoordinator, settings: SettingsStore) {
        self.coordinator = coordinator
        self.settings = settings
        coordinator.addObserver { [weak self] in self?.update() }
        // A setting changed during a recording applies to that recording at once.
        NotificationCenter.default.addObserver(forName: SettingsModel.settingsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stop()     // nothing to stop when not recording
                self.update()   // starts again only while recording, with the new settings
            }
        }
    }

    /// Window numbers of overlay windows, which the recording must keep.
    static var overlayWindowNumbers = Set<Int>()

    private var showsMouse: Bool { settings.settings.showsCursor && settings.settings.showsMouseClicks }
    private var showsKeys: Bool { settings.settings.showsKeystrokes }
    private var usesPen: Bool { settings.settings.penEnabled }

    private func update() {
        if case .recording(let info) = coordinator.phase, showsMouse || showsKeys || usesPen {
            if activeDisplayID != info.displayID { start(displayID: info.displayID) }
        } else if activeDisplayID != nil {
            stop()
        }
    }

    private func start(displayID: UInt32) {
        stop()
        guard let screen = NSScreen.screens.first(where: { DisplaySelectionService.displayID(of: $0) == displayID }) else {
            log.error("No screen for display \(displayID, privacy: .public)")
            return
        }
        // A non-activating panel: while drawing it takes the mouse without becoming the
        // active app, so the app being used keeps focus.
        let window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isFloatingPanel = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.setFrame(screen.frame, display: false)
        let view = IndicatorView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.setScale(screen.backingScaleFactor)
        view.keyPosition = settings.settings.keystrokePosition
        view.keyFontSize = CGFloat(settings.settings.keystrokeFontSize)
        window.contentView = view
        window.orderFrontRegardless()
        Self.overlayWindowNumbers.insert(window.windowNumber)
        self.window = window
        self.indicator = view
        activeDisplayID = displayID

        if showsMouse { startMouse(origin: screen.frame.origin, view: view) }
        if showsKeys { startKeys() }
        if usesPen { startPen(in: view) }
        log.notice("Input overlay on for display \(displayID, privacy: .public) (mouse \(self.showsMouse, privacy: .public), keys \(self.keyTap != nil, privacy: .public))")
    }

    private func startMouse(origin: NSPoint, view: IndicatorView) {
        // Every pointer gesture, not only presses (the user's decision, 2026-12-17):
        // scrolling and the trackpad's pinch, rotate, smart zoom, swipe and force click.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseDragged, .rightMouseUp,
            .otherMouseDown, .otherMouseDragged, .otherMouseUp,
            .scrollWheel, .magnify, .rotate, .smartMagnify, .swipe, .pressure,
        ]) { [weak view] event in
            guard let input = PointerInput(event) else { return }
            let global = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                view?.handle(input, at: CGPoint(x: global.x - origin.x, y: global.y - origin.y))
            }
        }
    }

    private func startKeys() {
        guard CGPreflightListenEventAccess() else {
            log.error("Keys not shown: Input Monitoring is not granted")
            return
        }
        // keyUp, so a release shows at once; flagsChanged, so ⌘ ⌃ ⌥ show the moment they
        // go down, before any other key.
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
            | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: keyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log.error("Keys not shown: the event tap could not be created")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        keyTap = tap
        keyTapSource = source
    }

    private func startPen(in view: NSView) {
        let s = settings.settings
        let canvas = PenCanvasView(frame: view.bounds)
        canvas.autoresizingMask = [.width, .height]
        canvas.colors = Dictionary(uniqueKeysWithValues: DrawTool.allCases.map { tool in
            let c = s.drawTools.color(of: tool)
            return (tool, NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1))
        })
        canvas.lineWidth = CGFloat(s.penLineWidth)
        canvas.clearDelay = TimeInterval(s.penClearDelay)
        canvas.numbering = s.penNumbering
        canvas.backingScale = window?.backingScaleFactor ?? 2
        view.addSubview(canvas)
        self.canvas = canvas
        penTools = s.drawTools
        penLaser = s.penLaser
        undoCombo = s.penUndoHotkey
        screenOrigin = window?.frame.origin ?? .zero
        canvas.onStrokeEnded = { [weak self] in self?.pollPen() }
        canvas.onStrokesChanged = { [weak self] count in self?.updateUndoHotkey(hasStrokes: count > 0) }
        undoHotkey.onPress = { [weak canvas] in canvas?.undoLast() }
        if s.drawTools[.zoom].enabled, let screen = window?.screen, let displayID = activeDisplayID {
            let zoom = ScreenZoom(screen: screen, displayID: displayID, below: window)
            // Recorded like the other overlays, so the video zooms with the screen.
            zoom.onWindow = { number, shown in
                if shown { Self.overlayWindowNumbers.insert(number) } else { Self.overlayWindowNumbers.remove(number) }
            }
            // A new zoom level moves everything under the drawings: they go.
            zoom.onChange = { [weak canvas] in canvas?.clearQuickly() }
            canvas.onZoom = { [weak zoom] input in zoom?.handle(input) }
            self.zoom = zoom
        }
        // 60 times a second: a cheap read of the modifier state, so drawing turns on as
        // soon as the keys go down, before the first press; it also moves the laser.
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPen() }
        }
        RunLoop.main.add(timer, forMode: .common)
        penPoll = timer

        // Events that go to other apps only: while a tool's keys are held the overlay
        // takes the wheel itself, and the drawings stay.
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .swipe, .magnify, .smartMagnify]) { [weak canvas] event in
            let moved = event.type != .scrollWheel || event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0
            guard moved else { return }
            MainActor.assumeIsolated { canvas?.clearQuickly() }
        }
        // Another app, another Space or a display change: what was marked is gone. Zoom
        // stays when another app comes forward (a click while zoomed can do that) and goes
        // back to normal on another Space or a display change.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            let resetsZoom = name == NSWorkspace.activeSpaceDidChangeNotification
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak canvas, weak self] _ in
                MainActor.assumeIsolated {
                    canvas?.clearQuickly()
                    if resetsZoom { self?.zoom?.reset() }
                }
            }
            clearObservers.append((workspace, token))
        }
        let token = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak canvas, weak self] _ in
            MainActor.assumeIsolated {
                canvas?.clearQuickly()
                self?.zoom?.reset()
            }
        }
        clearObservers.append((NotificationCenter.default, token))
    }

    private func updateUndoHotkey(hasStrokes: Bool) {
        if hasStrokes {
            guard undoHotkey.current == nil else { return }
            do { try undoHotkey.register(undoCombo) } catch { log.error("Undo shortcut not available: \(error.localizedDescription, privacy: .public)") }
        } else if undoHotkey.current != nil {
            undoHotkey.unregister()
        }
    }

    private func pollPen() {
        guard let canvas else { return }
        if canvas.isDrawing {
            // The button came up somewhere the overlay didn't hear (Mission Control, a
            // notification): finish, or the overlay would keep the mouse.
            guard NSEvent.pressedMouseButtons == 0 else { return }
            canvas.finishWithoutEvent()
        }
        let held = Self.modifiers(of: CGEventSource.flagsState(.combinedSessionState))
        let tool = penTools.tool(forHeld: held)
        if tool != penTool {
            penTool = tool
            window?.ignoresMouseEvents = tool == nil
            canvas.setTool(tool)
            zoom?.setPanning(tool == .zoom)
        }
        if penLaser {
            let global = NSEvent.mouseLocation
            canvas.laserTick(at: tool == .pen ? CGPoint(x: global.x - screenOrigin.x, y: global.y - screenOrigin.y) : nil)
        }
    }

    /// Modifiers alone that lead to a drawing tool are not shown as keys, so the video
    /// doesn't read "⌘" while a rectangle is drawn. Shortcuts with a key (⌘C) still show.
    private func hidesForDrawing(_ modifiers: UInt32) -> Bool {
        guard canvas != nil, modifiers != 0 else { return false }
        return DrawTool.allCases.contains { penTools[$0].enabled && modifiers & ~penTools[$0].modifiers == 0 }
    }

    /// The system turns a tap off when it is slow or on user input; turn it back on.
    fileprivate func reenableKeyTap() {
        if let keyTap { CGEvent.tapEnable(tap: keyTap, enable: true) }
    }

    fileprivate func keyPressed(keyCode: UInt32, flags: CGEventFlags, characters: String?) {
        held.press(keyCode)
        heldChanged()
        // Undo of a drawing is part of drawing: not shown.
        if undoHotkey.current != nil, keyCode == undoCombo.keyCode, Self.modifiers(of: flags) == undoCombo.modifiers & KeyCombo.Modifier.all {
            return
        }
        indicator?.showKey(KeystrokeFormatter.token(keyCode: keyCode, modifiers: Self.modifiers(of: flags), characters: characters))
    }

    fileprivate func keyReleased(keyCode: UInt32) {
        held.release(keyCode)
        heldChanged()
    }

    /// Keys and modifiers down right now.
    private var held = HeldKeys()
    /// While keys are held, checks now and then that they still are (`HeldKeys.keep`).
    private var heldCheck: Timer?

    /// Tells the row whether keys are held, before any new cap is drawn, so the cap is
    /// drawn pressed in from the start.
    private func heldChanged() {
        indicator?.setKeysHeld(held.isHolding)
        if held.isHolding, heldCheck == nil {
            heldCheck = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkHeldKeys() }
            }
        } else if !held.isHolding {
            heldCheck?.invalidate()
            heldCheck = nil
        }
    }

    private func checkHeldKeys() {
        held.keep { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) }
        held.setModifiers(Self.modifiers(of: CGEventSource.flagsState(.combinedSessionState)))
        heldChanged()
    }

    /// A modifier went down or up: the cap follows the modifiers held
    /// (`KeystrokeStrip.modifiersChanged`): "⌃", "⌃⌥", and "⌃" again when ⌥ comes up.
    fileprivate func modifiersChanged(flags: CGEventFlags) {
        let now = Self.modifiers(of: flags)
        let pressed = held.setModifiers(now)
        heldChanged()
        if hidesForDrawing(now) {
            indicator?.modifiersChanged(to: 0, pressed: false)
            return
        }
        indicator?.modifiersChanged(to: now, pressed: pressed)
    }

    private static func modifiers(of flags: CGEventFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.maskCommand) { modifiers |= KeyCombo.Modifier.command }
        if flags.contains(.maskShift) { modifiers |= KeyCombo.Modifier.shift }
        if flags.contains(.maskAlternate) { modifiers |= KeyCombo.Modifier.option }
        if flags.contains(.maskControl) { modifiers |= KeyCombo.Modifier.control }
        return modifiers
    }

    private func stop() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        if let keyTap {
            CGEvent.tapEnable(tap: keyTap, enable: false)
            CFMachPortInvalidate(keyTap)
        }
        if let keyTapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), keyTapSource, .commonModes) }
        keyTap = nil
        keyTapSource = nil
        held.clear()
        penPoll?.invalidate()
        penPoll = nil
        penTool = nil
        zoom?.stop()
        zoom = nil
        canvas?.clearNow()
        canvas = nil
        undoHotkey.unregister()
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        for (center, token) in clearObservers { center.removeObserver(token) }
        clearObservers.removeAll()
        heldCheck?.invalidate()
        heldCheck = nil
        if let window {
            Self.overlayWindowNumbers.remove(window.windowNumber)
            window.orderOut(nil)
        }
        window = nil
        indicator = nil
        activeDisplayID = nil
    }
}

/// Listen-only: always passes the event on unchanged. Runs on the main run loop.
private func keyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let overlay = Unmanaged<MouseIndicatorOverlay>.fromOpaque(userInfo).takeUnretainedValue()
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        MainActor.assumeIsolated { overlay.reenableKeyTap() }
    case .keyDown:
        // A held key repeats; show the press once.
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            let characters = NSEvent(cgEvent: event)?.characters
            MainActor.assumeIsolated {
                overlay.keyPressed(keyCode: keyCode, flags: flags, characters: characters)
            }
        }
    case .keyUp:
        let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
        MainActor.assumeIsolated { overlay.keyReleased(keyCode: keyCode) }
    case .flagsChanged:
        let flags = event.flags
        MainActor.assumeIsolated { overlay.modifiersChanged(flags: flags) }
    default:
        break
    }
    return Unmanaged.passUnretained(event)
}

/// What the overlay passes on from one pointer event: only plain values, read for the
/// event's own type (NSEvent raises for a field its type does not have).
enum PointerInput {
    case down(buttonNumber: Int, clickCount: Int)
    case dragged
    case up
    case scroll(deltaX: Double, deltaY: Double)
    case magnify(Double)
    case rotate(degrees: Double)
    case smartMagnify
    case swipe
    case pressure(stage: Int)

    init?(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            self = .down(buttonNumber: event.buttonNumber, clickCount: event.clickCount)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            self = .dragged
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            self = .up
        case .scrollWheel:
            self = .scroll(deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY))
        case .magnify:
            self = .magnify(Double(event.magnification))
        case .rotate:
            self = .rotate(degrees: Double(event.rotation))
        case .smartMagnify:
            self = .smartMagnify
        case .swipe:
            self = .swipe
        case .pressure:
            self = .pressure(stage: event.stage)
        default:
            return nil
        }
    }
}

/// A word next to the cursor ("Click", "Drag", "Scroll ↓"): white outline, black pill
/// with a border in the step's colour, white bold text. It pops in when it appears or its
/// word changes, and glides after the cursor during a drag.
@MainActor
private final class PillLabel {
    let group = CALayer()
    private let outline = CALayer()
    private let pill = CALayer()
    private let text = CATextLayer()
    private let font = NSFont.systemFont(ofSize: 15, weight: .bold)
    private var title = ""

    var layers: [CALayer] { [group, outline, pill, text] }

    init() {
        outline.backgroundColor = NSColor.white.cgColor
        outline.cornerRadius = 10
        pill.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        pill.cornerRadius = 8
        pill.borderWidth = 2
        text.font = font
        text.fontSize = font.pointSize
        text.foregroundColor = NSColor.white.cgColor
        text.alignmentMode = .center
        pill.addSublayer(text)
        group.addSublayer(outline)
        group.addSublayer(pill)
        group.opacity = 0
    }

    private var isVisible: Bool { (group.presentation()?.opacity ?? group.opacity) > 0.01 }

    /// Shows `title` above and to the right of `point`, flipped inward at the right and top
    /// edges of `bounds`. With `follow`, it glides there instead of jumping.
    func show(_ title: String, color: NSColor, near point: CGPoint, offset: CGFloat, in bounds: CGRect, follow: Bool) {
        let wasVisible = isVisible
        let changed = title != self.title || !wasVisible
        self.title = title
        let textSize = NSAttributedString(string: title, attributes: [.font: font]).size()
        let padding = NSSize(width: 10, height: 5)
        let line: CGFloat = 2
        let pillSize = NSSize(width: ceil(textSize.width) + padding.width * 2, height: ceil(textSize.height) + padding.height * 2)
        let size = NSSize(width: pillSize.width + line * 2, height: pillSize.height + line * 2)
        var origin = CGPoint(x: point.x + offset, y: point.y + offset)
        if origin.x + size.width > bounds.maxX { origin.x = point.x - offset - size.width }
        if origin.y + size.height > bounds.maxY { origin.y = point.y - offset - size.height }
        let center = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        group.removeAnimation(forKey: "fade")
        group.bounds = CGRect(origin: .zero, size: size)
        outline.frame = group.bounds
        pill.frame = CGRect(x: line, y: line, width: pillSize.width, height: pillSize.height)
        text.frame = CGRect(x: padding.width, y: padding.height, width: ceil(textSize.width), height: ceil(textSize.height))
        text.string = title
        pill.borderColor = color.cgColor
        group.opacity = 1
        if !(follow && wasVisible) { group.position = center }
        CATransaction.commit()

        if follow && wasVisible {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            group.position = center
            CATransaction.commit()
        }
        if changed {
            IndicatorView.spring(group, keyPath: "transform.scale", from: wasVisible ? 1.18 : 0.55, to: 1)
        }
    }

    func fadeOut(duration: CFTimeInterval) {
        IndicatorView.fadeOut(group, duration: duration)
    }

    /// Stays for `hold`, then fades: started again by every event of a continuing gesture.
    func holdThenFade(hold: CFTimeInterval, fade: CFTimeInterval) {
        IndicatorView.holdThenFade(group, hold: hold, fade: fade)
    }
}

/// Layer-backed drawing of the pointer's gestures and of the keys.
///
/// Every mark is drawn in stacked strokes — black outside, white inside, the step
/// colour in the middle — so it shows against any background: on a light screen the
/// black edge stands out, on a dark one the white edge does. A soft shadow adds depth.
/// The middle colour tells the step apart (`Step`): Click yellow, Drag blue, Drop green,
/// and purple for gestures that press nothing (scroll, zoom, rotate, swipe).
///
/// Mouse (the user's decision, 2026-12-17: livelier, and every gesture):
/// - a press springs the circle in and a release bounces it back; a double or triple
///   click sends out two or three ripples;
/// - a drag leaves a comet: a smooth tapered tail, wide at the cursor, over a fainter
///   line of the whole path, with a dot where it started;
/// - a drop bursts a green ring and puts an arrowhead at the end of the path;
/// - the word pops in and glides after the cursor;
/// - scroll, pinch, rotate, smart zoom and swipe show a badge under the cursor with
///   their own word; a force click changes the word and ripples again.
@MainActor
private final class IndicatorView: NSView {
    /// Strokes from bottom to top: (colour role, line width).
    private enum Ink { case black, white, step }

    /// Each step of a press in its own colour (the user's decision, 2026-12-15), on the
    /// circle, the ring, the word's border and the trail. Which button was pressed shows
    /// in the word instead ("Right Click").
    private enum Step {
        case click, drag, drop, gesture
        var color: NSColor {
            switch self {
            case .click: return .systemYellow
            case .drag: return .systemBlue
            case .drop: return .systemGreen
            case .gesture: return .systemPurple
            }
        }
    }
    private static let ringStrokes: [(Ink, CGFloat)] = [(.black, 8), (.white, 5), (.step, 2.5)]
    private static let historyStrokes: [(Ink, CGFloat)] = [(.black, 6), (.white, 4), (.step, 2)]
    private static let rippleStrokes: [(Ink, CGFloat)] = [(.black, 5), (.white, 3), (.step, 1.5)]
    /// Filled shapes (comet, start dot, arrowhead): black edge, white edge, colour inside;
    /// the width is how far each edge reaches past the shape.
    private static let shapeStrokes: [(Ink, CGFloat)] = [(.black, 3.5), (.white, 2), (.step, 0)]

    private let radius: CGFloat = 18
    private var scale: CGFloat = 2

    // Press
    private let pressGroup = CALayer()
    private let pressFill = CAShapeLayer()
    private var pressRings: [CAShapeLayer] = []
    private var isDown = false
    private var didDrag = false
    /// The force-click stage reached during this press (`PointerInput.pressure`).
    private var pressStage = 0
    /// The scale the circle rests at while the button is down.
    private static let heldScale: CGFloat = 0.82

    // Drag
    private let trailGroup = CALayer()
    /// The whole path, fainter, under the comet: half opacity (the user's decision,
    /// 2026-12-15), set on the group so its strokes fade as one line.
    private let historyGroup = CALayer()
    private var historyLines: [CAShapeLayer] = []
    private var history = CGMutablePath()
    /// The drag's positions, at least `pointSpacing` apart.
    private var dragPoints: [CGPoint] = []
    private static let pointSpacing: CGFloat = 3
    /// How many of the latest positions the comet's tail spans.
    private static let cometPoints = 36
    private static let cometHeadWidth: CGFloat = 13
    private static let cometTailWidth: CGFloat = 1
    private var cometShapes: [CAShapeLayer] = []
    private var startDot: [CAShapeLayer] = []
    private var arrowShapes: [CAShapeLayer] = []

    // Gestures that press nothing
    private let gestureGroup = CALayer()
    private let gestureFill = CAShapeLayer()
    private var gestureRings: [CAShapeLayer] = []
    private let gestureSymbol = CALayer()
    private var gestureSymbolName: String?
    /// Rotation shown by the badge's arrow, summed over the current rotate gesture.
    private var gestureAngle: CGFloat = 0
    private var lastGesture: (kind: String, at: CFTimeInterval)?

    private let label = PillLabel()
    private let gestureLabel = PillLabel()

    /// The row of keys at the bottom centre.
    private let keyRow = CALayer()
    private var strip = KeystrokeStrip()
    /// Whether any key is down (`HeldKeys.isHolding`), as the overlay last said.
    private var keysHeld = false
    /// The cap of the last key, the one that looks pressed in while keys are held.
    private var lastKeyCap: CALayer?
    /// The caps' spacing, padding and corners were drawn for 22 pt text and scale with it.
    private static let baseKeyFontSize: CGFloat = 22
    var keyFontSize: CGFloat = 22
    private var keyFont: NSFont { NSFont.monospacedSystemFont(ofSize: keyFontSize, weight: .bold) }
    var keyPosition: KeystrokePosition = .bottomCenter
    /// How long the row stays after the last key before it fades (seconds): a display
    /// duration so the keys can be read in the video, not part of any decision.
    private static let keyHold: CFTimeInterval = 1.5
    private static let keyFade: CFTimeInterval = 0.5

    private var circlePath: CGPath {
        CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()

        historyLines = Self.historyStrokes.map { Self.strokeLayer(width: $0.1) }
        historyLines.forEach { historyGroup.addSublayer($0) }
        historyGroup.opacity = 0.5
        trailGroup.addSublayer(historyGroup)
        cometShapes = Self.filledShapes(in: trailGroup)
        startDot = Self.filledShapes(in: trailGroup)
        arrowShapes = Self.filledShapes(in: trailGroup)

        pressFill.path = circlePath
        pressFill.strokeColor = nil
        pressGroup.addSublayer(pressFill)
        pressRings = Self.ringStrokes.map { Self.strokeLayer(width: $0.1) }
        pressRings.forEach { $0.path = circlePath; pressGroup.addSublayer($0) }

        gestureFill.path = circlePath
        gestureFill.strokeColor = nil
        gestureFill.fillColor = Step.gesture.color.withAlphaComponent(0.45).cgColor
        gestureGroup.addSublayer(gestureFill)
        gestureRings = Self.ringStrokes.map { Self.strokeLayer(width: $0.1) }
        for (ring, stroke) in zip(gestureRings, Self.ringStrokes) {
            ring.path = circlePath
            ring.strokeColor = Self.cgColor(stroke.0, step: Step.gesture.color)
            gestureGroup.addSublayer(ring)
        }
        let symbolSize = radius * 1.15
        gestureSymbol.bounds = CGRect(x: 0, y: 0, width: symbolSize, height: symbolSize)
        gestureSymbol.position = .zero
        gestureSymbol.contentsGravity = .resizeAspect
        gestureGroup.addSublayer(gestureSymbol)

        keyRow.opacity = 0
        keyRow.anchorPoint = .zero
        for group in [trailGroup, pressGroup, gestureGroup, label.group, gestureLabel.group, keyRow] {
            group.opacity = 0
            group.shadowColor = NSColor.black.cgColor
            group.shadowOpacity = 0.45
            group.shadowRadius = 3
            group.shadowOffset = .zero
            layer?.addSublayer(group)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static func strokeLayer(width: CGFloat) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.fillColor = nil
        shape.lineWidth = width
        shape.lineCap = .round
        shape.lineJoin = .round
        return shape
    }

    /// The layers of one filled shape in `shapeStrokes`, added to `parent`.
    private static func filledShapes(in parent: CALayer) -> [CAShapeLayer] {
        shapeStrokes.map { stroke in
            let shape = strokeLayer(width: stroke.1 * 2)
            if stroke.1 == 0 { shape.strokeColor = nil }
            parent.addSublayer(shape)
            return shape
        }
    }

    /// Gives a filled shape its path and colour: the edges in black and white, the inside
    /// in `color`.
    private static func setFilled(_ shapes: [CAShapeLayer], path: CGPath?, color: NSColor) {
        for (shape, stroke) in zip(shapes, shapeStrokes) {
            shape.path = path
            let ink = cgColor(stroke.0, step: color)
            shape.fillColor = ink
            if stroke.1 > 0 { shape.strokeColor = ink }
        }
    }

    private static func cgColor(_ ink: Ink, step: NSColor) -> CGColor {
        switch ink {
        case .black: return NSColor.black.cgColor
        case .white: return NSColor.white.cgColor
        case .step: return step.cgColor
        }
    }

    /// Shape and text layers rasterize at their contentsScale: match the display so lines stay sharp.
    func setScale(_ scale: CGFloat) {
        self.scale = scale
        var all: [CALayer] = [trailGroup, historyGroup, pressGroup, pressFill, gestureGroup, gestureFill, gestureSymbol, keyRow]
        if let layer { all.append(layer) }
        all += pressRings as [CALayer]
        all += gestureRings as [CALayer]
        all += historyLines as [CALayer]
        all += (cometShapes + startDot + arrowShapes) as [CALayer]
        all += label.layers + gestureLabel.layers
        all.forEach { $0.contentsScale = scale }
    }

    // MARK: Animation helpers

    /// A springy move of `keyPath` from `from` to `to`; the model value is set to `to`.
    static func spring(_ target: CALayer, keyPath: String, from: CGFloat, to: CGFloat, damping: CGFloat = 11) {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.fromValue = from
        spring.toValue = to
        spring.mass = 1
        spring.stiffness = 320
        spring.damping = damping
        spring.initialVelocity = 0
        spring.duration = spring.settlingDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        target.setValue(to, forKeyPath: keyPath)
        CATransaction.commit()
        target.add(spring, forKey: keyPath)
    }

    static func fadeOut(_ target: CALayer, duration: CFTimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        // From where it is, so a half-faded layer does not flash to full first.
        fade.fromValue = target.presentation()?.opacity ?? target.opacity
        fade.toValue = 0
        fade.duration = duration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        target.opacity = 0
        CATransaction.commit()
        target.add(fade, forKey: "fade")
    }

    static func holdThenFade(_ target: CALayer, hold: CFTimeInterval, fade: CFTimeInterval) {
        let visible = CAKeyframeAnimation(keyPath: "opacity")
        visible.values = [1, 1, 0]
        visible.keyTimes = [0, NSNumber(value: hold / (hold + fade)), 1]
        visible.duration = hold + fade
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        target.opacity = 0
        CATransaction.commit()
        target.add(visible, forKey: "fade")
    }

    // MARK: Keys

    func showKey(_ token: KeystrokeToken) {
        changeKeyRow { $0.add(token); return true }
    }

    func modifiersChanged(to modifiers: UInt32, pressed: Bool) {
        changeKeyRow { $0.modifiersChanged(to: modifiers, pressed: pressed) }
    }

    /// Keys are down: the row stays and its last cap looks pressed in. When the last
    /// key comes up the cap springs back at once and the row starts its fade.
    func setKeysHeld(_ held: Bool) {
        guard held != keysHeld else { return }
        keysHeld = held
        // A row already gone stays gone: the next key starts a new one.
        guard keyRowVisible else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let lastKeyCap { setPressedLook(lastKeyCap, pressed: held) }
        keyRow.removeAllAnimations()
        if held { keyRow.opacity = 1 } else { fadeKeyRow() }
        CATransaction.commit()
    }

    private var keyRowVisible: Bool { (keyRow.presentation()?.opacity ?? keyRow.opacity) > 0 }

    /// - Parameter change: changes the row; returns whether it needs drawing again.
    private func changeKeyRow(_ change: (inout KeystrokeStrip) -> Bool) {
        // After the row has faded out, the next key starts a new row.
        if !keyRowVisible { strip.clear() }
        guard change(&strip) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutKeyRow()
        keyRow.removeAllAnimations()
        if keysHeld { keyRow.opacity = 1 } else { fadeKeyRow() }
        CATransaction.commit()
    }

    /// Shows the row, then fades it after `keyHold`. Inside a transaction.
    private func fadeKeyRow() {
        keyRow.opacity = 0
        let visible = CAKeyframeAnimation(keyPath: "opacity")
        let total = Self.keyHold + Self.keyFade
        visible.values = [1, 1, 0]
        visible.keyTimes = [0, NSNumber(value: Self.keyHold / total), 1]
        visible.duration = total
        keyRow.add(visible, forKey: "show")
    }

    /// The row: a keyboard cap first, so the row reads as keys pressed and not as a
    /// caption, then one cap per token, in the same white-outline / black-pill style as
    /// the mouse label. The cap the last key changed looks pressed in while keys are held.
    private func layoutKeyRow() {
        keyRow.sublayers?.forEach { $0.removeFromSuperlayer() }
        let font = keyFont
        let k = keyFontSize / Self.baseKeyFontSize
        let gap: CGFloat = 8 * k
        // Every cap is as tall as a line of text, so the icon cap matches the others.
        let lineHeight = ceil(NSAttributedString(string: "Ag", attributes: [.font: font]).size().height)
        var x: CGFloat = 0
        var height: CGFloat = 0
        var lastCap: CALayer?

        func place(_ cap: CALayer) {
            cap.frame.origin = CGPoint(x: x, y: 0)
            keyRow.addSublayer(cap)
            x += cap.frame.width + gap
            height = max(height, cap.frame.height)
            lastCap = cap
        }

        let iconCap = keyboardCap(lineHeight: lineHeight, k: k)
        // Never wider than the display between the side margins: older keys give way.
        let room = bounds.width - KeystrokePosition.sideMargin * 2
        strip.fit(maxWidth: room) { tokens in
            tokens.reduce(iconCap.frame.width) { $0 + gap + capWidth(contentWidth: titleWidth($1, font: font), k: k) }
        }
        place(iconCap)
        for token in strip.tokens {
            let title = Self.title(of: token)
            let textSize = NSSize(width: titleWidth(token, font: font), height: lineHeight)
            let label = CATextLayer()
            label.string = title
            label.font = font
            label.fontSize = font.pointSize
            label.foregroundColor = NSColor.white.cgColor
            label.alignmentMode = .center
            let bordered: Bool
            if case .key = token { bordered = true } else { bordered = false }
            place(makeCap(around: label, contentSize: textSize, bordered: bordered, k: k))
        }
        let width = max(0, x - gap)
        keyRow.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        keyRow.position = keyPosition.rowOrigin(rowSize: keyRow.bounds.size, in: bounds)
        // The keyboard cap is never pressed: only a key's own cap.
        lastKeyCap = strip.tokens.isEmpty ? nil : lastCap
        if let lastKeyCap { setPressedLook(lastKeyCap, pressed: keysHeld) }
    }

    private static func title(of token: KeystrokeToken) -> String {
        switch token {
        case .text(let typed): return typed.replacingOccurrences(of: " ", with: "␣")
        case .key(let name): return name
        }
    }

    private func titleWidth(_ token: KeystrokeToken, font: NSFont) -> CGFloat {
        ceil(NSAttributedString(string: Self.title(of: token), attributes: [.font: font]).size().width)
    }

    private static func capOutline(k: CGFloat) -> CGFloat { max(1, 2 * k) }
    private static func capPadding(k: CGFloat) -> NSSize { NSSize(width: 12 * k, height: 6 * k) }

    /// The width `makeCap` gives a cap around content this wide.
    private func capWidth(contentWidth: CGFloat, k: CGFloat) -> CGFloat {
        contentWidth + Self.capPadding(k: k).width * 2 + Self.capOutline(k: k) * 2
    }

    /// A cap holding `content`: white outline, black pill, an orange border for keys.
    private func makeCap(around content: CALayer, contentSize: NSSize, bordered: Bool, k: CGFloat) -> CALayer {
        let outline = Self.capOutline(k: k)
        let padding = Self.capPadding(k: k)
        let pill = NSSize(width: contentSize.width + padding.width * 2, height: contentSize.height + padding.height * 2)
        let cap = CALayer()
        cap.frame = CGRect(x: 0, y: 0, width: pill.width + outline * 2, height: pill.height + outline * 2)
        cap.backgroundColor = NSColor.white.cgColor
        cap.cornerRadius = 10 * k
        let inner = CALayer()
        inner.frame = CGRect(x: outline, y: outline, width: pill.width, height: pill.height)
        inner.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        inner.cornerRadius = 8 * k
        if bordered {
            inner.borderColor = NSColor.systemOrange.cgColor
            inner.borderWidth = max(1, 2 * k)
        }
        content.frame = CGRect(x: padding.width, y: padding.height, width: contentSize.width, height: contentSize.height)
        for l in [cap, inner, content] { l.contentsScale = scale }
        inner.addSublayer(content)
        cap.addSublayer(inner)
        return cap
    }

    /// The first cap: a white keyboard symbol, sized to the text.
    private func keyboardCap(lineHeight: CGFloat, k: CGFloat) -> CALayer {
        let icon = CALayer()
        let config = NSImage.SymbolConfiguration(pointSize: keyFontSize, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        icon.contents = image
        icon.contentsGravity = .resizeAspect
        let aspect = image.map { $0.size.width / max($0.size.height, 1) } ?? 1.5
        let size = NSSize(width: ceil(lineHeight * 0.8 * aspect), height: lineHeight)
        return makeCap(around: icon, contentSize: size, bordered: false, k: k)
    }

    /// A held key's cap: pressed in and filled orange, so a long press reads differently
    /// from a tap. No animation either way: it follows the key down and up at once.
    /// Inside a transaction with actions disabled.
    private func setPressedLook(_ cap: CALayer, pressed: Bool) {
        // Scale about the cap's centre: move the anchor without moving the cap.
        if cap.anchorPoint != CGPoint(x: 0.5, y: 0.5) {
            let frame = cap.frame
            cap.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            cap.frame = frame
        }
        cap.transform = pressed ? CATransform3DMakeScale(0.9, 0.9, 1) : CATransform3DIdentity
        cap.sublayers?.first?.backgroundColor = pressed
            ? NSColor.systemOrange.withAlphaComponent(0.9).cgColor
            : NSColor.black.withAlphaComponent(0.85).cgColor
    }

    // MARK: Mouse

    func handle(_ input: PointerInput, at point: CGPoint) {
        switch input {
        case .down(let buttonNumber, let clickCount):
            press(at: point, title: PointerLabels.press(buttonNumber: buttonNumber, clickCount: clickCount), clicks: clickCount)
        case .dragged:
            drag(to: point)
        case .up:
            release(at: point)
        case .scroll(let dx, let dy):
            scroll(deltaX: dx, deltaY: dy, at: point)
        case .magnify(let amount):
            gesture(PointerLabels.zoom(magnification: amount),
                    symbol: amount >= 0 ? "plus.magnifyingglass" : "minus.magnifyingglass", at: point)
            pulse(amount >= 0 ? 1.18 : 0.84)
        case .rotate(let degrees):
            rotate(degrees: degrees, at: point)
        case .smartMagnify:
            gesture(PointerLabels.smartZoom, symbol: "plus.magnifyingglass", at: point)
            pulse(1.25)
        case .swipe:
            gesture(PointerLabels.swipe, symbol: "arrow.left.arrow.right", at: point)
            pulse(1.18)
        case .pressure(let stage):
            forceClick(stage: stage, at: point)
        }
    }

    /// The circle under the cursor and the word's border take the step's colour.
    private func paint(_ step: Step) {
        let color = step.color
        pressFill.fillColor = color.withAlphaComponent(0.35).cgColor
        for (ring, stroke) in zip(pressRings, Self.ringStrokes) {
            ring.strokeColor = Self.cgColor(stroke.0, step: color)
        }
    }

    private func press(at point: CGPoint, title: String, clicks: Int) {
        isDown = true
        didDrag = false
        pressStage = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for group in [pressGroup, trailGroup] { group.removeAllAnimations() }
        paint(.click)
        pressGroup.position = point
        pressGroup.opacity = 1

        // A new trail: nothing drawn until the pointer moves.
        dragPoints = [point]
        history = CGMutablePath()
        history.move(to: point)
        historyLines.forEach { $0.path = nil }
        for (line, stroke) in zip(historyLines, Self.historyStrokes) {
            line.strokeColor = Self.cgColor(stroke.0, step: Step.drag.color)
        }
        Self.setFilled(cometShapes, path: nil, color: Step.drag.color)
        Self.setFilled(startDot, path: nil, color: Step.drag.color)
        Self.setFilled(arrowShapes, path: nil, color: Step.drop.color)
        trailGroup.opacity = 1
        CATransaction.commit()

        // Springs in from a little larger and rests smaller while the button is down.
        Self.spring(pressGroup, keyPath: "transform.scale", from: 1.3, to: Self.heldScale)
        label.show(title, color: Step.click.color, near: point, offset: radius + 8, in: bounds, follow: false)
        // One ripple per click of a double or triple click, so the count can be seen.
        for i in 0..<min(max(clicks, 1), 3) {
            ripple(at: point, color: Step.click.color, delay: 0.09 * CFTimeInterval(i))
        }
    }

    private func drag(to point: CGPoint) {
        guard isDown else { return }
        let firstMove = !didDrag
        didDrag = true
        addDragPoint(point)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pressGroup.position = point
        if firstMove {
            paint(.drag)
            let start = dragPoints[0]
            let dot = CGPath(ellipseIn: CGRect(x: start.x - 5, y: start.y - 5, width: 10, height: 10), transform: nil)
            Self.setFilled(startDot, path: dot, color: Step.drag.color)
        }
        drawTrail(to: point, color: Step.drag.color)
        CATransaction.commit()
        label.show("Drag", color: Step.drag.color, near: point, offset: radius + 8, in: bounds, follow: true)
    }

    private func release(at point: CGPoint) {
        guard isDown else { return }
        isDown = false
        if didDrag {
            addDragPoint(point)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            paint(.drop)
            drawTrail(to: point, color: Step.drop.color)
            Self.setFilled(arrowShapes, path: arrowhead(at: point), color: Step.drop.color)
            CATransaction.commit()
            ripple(at: point, color: Step.drop.color, delay: 0, to: 3)
            label.show("Drop", color: Step.drop.color, near: point, offset: radius + 8, in: bounds, follow: false)
        }
        // Bounces back past its size as it fades: the visual end of the gesture. The word
        // fades more slowly so "Click" and "Drop" can be read in the video, and the trail
        // after a drop stays long enough to see where things went.
        Self.spring(pressGroup, keyPath: "transform.scale", from: Self.heldScale, to: 1, damping: 8)
        Self.fadeOut(pressGroup, duration: 0.4)
        Self.fadeOut(trailGroup, duration: didDrag ? 0.9 : 0.35)
        label.fadeOut(duration: 0.8)
    }

    /// Adds a position to the drag, if it is far enough from the last one, and extends
    /// the smooth path of the whole drag: a quadratic curve through the midpoints, so it
    /// grows by one piece per position instead of being rebuilt.
    private func addDragPoint(_ point: CGPoint) {
        guard let last = dragPoints.last, TrailGeometry.distance(point, last) >= Self.pointSpacing else { return }
        dragPoints.append(point)
        let mid = CGPoint(x: (last.x + point.x) / 2, y: (last.y + point.y) / 2)
        if dragPoints.count == 2 {
            history.addLine(to: mid)
        } else {
            history.addQuadCurve(to: mid, control: last)
        }
    }

    /// The faint line of the whole drag up to the cursor, and the comet over its latest
    /// stretch. Inside a transaction.
    private func drawTrail(to point: CGPoint, color: NSColor) {
        let shown = history.mutableCopy() ?? CGMutablePath()
        shown.addLine(to: point)
        historyLines.forEach { $0.path = shown }

        var recent = Array(dragPoints.suffix(Self.cometPoints))
        if let last = recent.last, last != point { recent.append(point) }
        let curve = TrailGeometry.smoothed(recent, samples: 3)
        let outline = TrailGeometry.taperedOutline(curve, tailWidth: Self.cometTailWidth, headWidth: Self.cometHeadWidth)
        var comet: CGMutablePath?
        if let first = outline.first {
            let path = CGMutablePath()
            path.move(to: first)
            outline.dropFirst().forEach { path.addLine(to: $0) }
            path.closeSubpath()
            comet = path
        }
        Self.setFilled(cometShapes, path: comet, color: color)
    }

    /// A small arrowhead at the end of the drag, pointing the way it last moved.
    private func arrowhead(at point: CGPoint) -> CGPath? {
        guard let d = TrailGeometry.endDirection(dragPoints + [point], lookBack: 14) else { return nil }
        let normal = CGPoint(x: -d.y, y: d.x)
        let length: CGFloat = 16, half: CGFloat = 9
        // The tip sits just past the circle, so the circle does not hide it.
        let tip = CGPoint(x: point.x + d.x * (radius + length), y: point.y + d.y * (radius + length))
        let base = CGPoint(x: point.x + d.x * radius, y: point.y + d.y * radius)
        let path = CGMutablePath()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: base.x + normal.x * half, y: base.y + normal.y * half))
        path.addLine(to: CGPoint(x: base.x - normal.x * half, y: base.y - normal.y * half))
        path.closeSubpath()
        return path
    }

    /// A force click (pressure stage 2) during a press: the word says so and it ripples.
    private func forceClick(stage: Int, at point: CGPoint) {
        defer { pressStage = stage }
        guard isDown, !didDrag, stage >= 2, pressStage < 2 else { return }
        label.show(PointerLabels.forceClick, color: Step.click.color, near: point, offset: radius + 8, in: bounds, follow: false)
        ripple(at: point, color: Step.click.color, delay: 0)
        ripple(at: point, color: Step.click.color, delay: 0.08)
    }

    // MARK: Gestures that press nothing

    private func scroll(deltaX: Double, deltaY: Double, at point: CGPoint) {
        guard let direction = ScrollDirection(deltaX: deltaX, deltaY: deltaY) else { return }
        gesture(direction.label, symbol: direction.symbolName, at: point)
        // A short push of the arrow the way the content moves, once at a time.
        guard gestureSymbol.animation(forKey: "nudge") == nil else { return }
        let nudge = CABasicAnimation(keyPath: "transform.translation")
        nudge.fromValue = NSValue(size: .zero)
        nudge.toValue = NSValue(size: NSSize(width: direction.unit.x * 5, height: direction.unit.y * 5))
        nudge.duration = 0.12
        nudge.autoreverses = true
        gestureSymbol.add(nudge, forKey: "nudge")
    }

    private func rotate(degrees: Double, at point: CGPoint) {
        gesture(PointerLabels.rotate(degrees: degrees), symbol: "arrow.counterclockwise", at: point)
        gestureAngle += CGFloat(degrees) * .pi / 180
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gestureSymbol.transform = CATransform3DMakeRotation(gestureAngle, 0, 0, 1)
        CATransaction.commit()
    }

    /// The badge under the cursor and its word, kept while the gesture goes on and faded
    /// a moment after its last event.
    private func gesture(_ title: String, symbol: String, at point: CGPoint) {
        let now = CACurrentMediaTime()
        let kind = title.split(separator: " ").first.map(String.init) ?? title
        let continuing = lastGesture.map { $0.kind == kind && now - $0.at < 0.6 } ?? false
        lastGesture = (kind, now)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gestureGroup.removeAnimation(forKey: "fade")
        gestureGroup.position = point
        gestureGroup.opacity = 1
        if !continuing {
            gestureAngle = 0
            gestureSymbol.transform = CATransform3DIdentity
        }
        if symbol != gestureSymbolName {
            gestureSymbolName = symbol
            let config = NSImage.SymbolConfiguration(pointSize: radius, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            gestureSymbol.contents = (NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "hand.draw", accessibilityDescription: nil))?
                .withSymbolConfiguration(config)
        }
        CATransaction.commit()
        if !continuing {
            Self.spring(gestureGroup, keyPath: "transform.scale", from: 0.6, to: 1)
        }
        Self.holdThenFade(gestureGroup, hold: 0.5, fade: 0.35)
        gestureLabel.show(title, color: Step.gesture.color, near: point, offset: radius + 8, in: bounds, follow: continuing)
        gestureLabel.holdThenFade(hold: 0.6, fade: 0.4)
    }

    /// The badge swells (zoom in) or shrinks (zoom out) for a moment, once at a time.
    private func pulse(_ factor: CGFloat) {
        guard gestureFill.animation(forKey: "pulse") == nil else { return }
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1
        pulse.toValue = factor
        pulse.duration = 0.14
        pulse.autoreverses = true
        for layer in [gestureFill] + gestureRings { layer.add(pulse, forKey: "pulse") }
    }

    /// A ring that expands from `point`, in the same stacked strokes, after `delay`.
    private func ripple(at point: CGPoint, color: NSColor, delay: CFTimeInterval, to size: CGFloat = 2.4) {
        let ring = CALayer()
        ring.position = point
        ring.opacity = 0
        ring.contentsScale = scale
        for stroke in Self.rippleStrokes {
            let shape = Self.strokeLayer(width: stroke.1)
            shape.path = circlePath
            shape.strokeColor = Self.cgColor(stroke.0, step: color)
            shape.contentsScale = scale
            ring.addSublayer(shape)
        }
        layer?.addSublayer(ring)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = size
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.95
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.5
        // Until it starts the ring stays at its model opacity, 0: unseen.
        group.beginTime = CACurrentMediaTime() + delay
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "ripple")
        CATransaction.commit()
    }
}

/// What is drawn while a tool's keys are held (`DrawTool`). Lines get a white halo and a
/// soft shadow so they read on light and dark screens; the highlighter is a see-through
/// marker; spotlights darken everything outside their boxes (as many as drawn). Shapes
/// bounce a little when let go, a drag too short to mean anything is dropped, and arrows
/// close to level, upright or diagonal snap to it. Drawings stay while keys are held,
/// wipe away oldest first `clearDelay` seconds after release, go at once on scrolling or
/// switching apps (`clearQuickly`), and the undo shortcut removes them newest first.
/// With the pen's keys held and no button down, a laser dot trails the pointer.
@MainActor
private final class PenCanvasView: NSView {
    var colors: [DrawTool: NSColor] = [:]
    var lineWidth: CGFloat = 5
    var clearDelay: TimeInterval = 3
    var numbering = false
    var backingScale: CGFloat = 2

    var onStrokeEnded: (() -> Void)?
    /// With the zoom keys held: the wheel, a pinch or a click (`ScreenZoom`).
    var onZoom: ((ZoomInput) -> Void)?
    /// The number of drawings on screen, after each change.
    var onStrokesChanged: ((Int) -> Void)?

    /// One drawing's layers, bottom to top.
    private final class Drawing {
        let tool: DrawTool
        let group = CALayer()
        let tint = CAShapeLayer()
        let halo = CAShapeLayer()
        let haloHead = CAShapeLayer()
        let line = CAShapeLayer()
        let head = CAShapeLayer()
        var badge: CALayer?
        /// A spotlight's box.
        var spot: CGPath?
        init(tool: DrawTool) { self.tool = tool }
    }

    private var current: Drawing?
    private var points: [CGPoint] = []
    private var start: CGPoint = .zero
    private var lastPoint: CGPoint = .zero
    private var drawings: [Drawing] = []
    private var clearTimer: Timer?
    private var tool: DrawTool?

    private let laserTrail = CAShapeLayer()
    private let laserDot = CAShapeLayer()
    private var laserPoints: [(point: CGPoint, time: CFTimeInterval)] = []
    private static let laserLife: CFTimeInterval = 0.45

    var isDrawing: Bool { current != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func color(_ tool: DrawTool) -> NSColor { colors[tool] ?? .systemRed }

    func setTool(_ tool: DrawTool?) {
        self.tool = tool
        if tool != nil {
            clearTimer?.invalidate()
            clearTimer = nil
            restoreOpacity()
        } else {
            scheduleClear()
        }
    }

    // ⌃ turns a click into a right click, so every button draws.
    override func mouseDown(with event: NSEvent) { press(event) }
    override func mouseDragged(with event: NSEvent) { extendStroke(to: point(event)) }
    override func mouseUp(with event: NSEvent) { finishStroke(at: point(event)) }
    override func rightMouseDown(with event: NSEvent) { press(event) }
    override func rightMouseDragged(with event: NSEvent) { extendStroke(to: point(event)) }
    override func rightMouseUp(with event: NSEvent) { finishStroke(at: point(event)) }
    override func otherMouseDown(with event: NSEvent) { press(event) }
    override func otherMouseDragged(with event: NSEvent) { extendStroke(to: point(event)) }
    override func otherMouseUp(with event: NSEvent) { finishStroke(at: point(event)) }
    // Swallowed while drawing, like clicks; with the zoom keys it zooms.
    override func scrollWheel(with event: NSEvent) {
        guard tool == .zoom else { return }
        // Up zooms in, whichever way the user's scrolling runs.
        let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
        guard delta != 0 else { return }
        onZoom?(.scroll(delta, precise: event.hasPreciseScrollingDeltas))
    }

    override func magnify(with event: NSEvent) {
        guard tool == .zoom else { return }
        onZoom?(.pinch(event.magnification))
    }

    private func press(_ event: NSEvent) {
        if tool == .zoom {
            onZoom?(.reset)
            return
        }
        beginStroke(at: point(event))
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    // MARK: Styles

    private func width(for tool: DrawTool) -> CGFloat {
        switch tool {
        case .underline: return lineWidth * 1.3
        case .highlighter: return max(16, lineWidth * 3.6)
        case .spotlight: return 2
        default: return lineWidth
        }
    }

    private func haloWidth(for tool: DrawTool) -> CGFloat {
        let w = width(for: tool)
        return w + max(3, w * 0.7)
    }

    /// Plain lines get the halo; the marker and the spotlight are see-through and get none.
    private func hasHalo(_ tool: DrawTool) -> Bool { tool != .highlighter && tool != .spotlight }

    private func makeDrawing(_ tool: DrawTool) -> Drawing {
        let d = Drawing(tool: tool)
        let c = color(tool)
        d.group.frame = bounds
        if hasHalo(tool) {
            d.group.shadowColor = NSColor.black.cgColor
            d.group.shadowOpacity = 0.35
            d.group.shadowRadius = 3
            d.group.shadowOffset = CGSize(width: 0, height: -1)
        }
        for shape in [d.tint, d.halo, d.haloHead, d.line, d.head] {
            shape.frame = bounds
            shape.lineCap = .round
            shape.lineJoin = .round
            shape.fillColor = nil
            d.group.addSublayer(shape)
        }
        let w = width(for: tool)
        d.line.lineWidth = w
        switch tool {
        case .highlighter:
            d.line.strokeColor = c.withAlphaComponent(0.4).cgColor
            d.line.lineCap = .butt
        case .spotlight:
            d.tint.fillColor = NSColor.black.withAlphaComponent(0.5).cgColor
            d.tint.fillRule = .evenOdd
            d.line.strokeColor = NSColor.white.withAlphaComponent(0.85).cgColor
        default:
            d.tint.fillColor = c.withAlphaComponent(0.12).cgColor
            d.halo.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
            d.halo.lineWidth = haloWidth(for: tool)
            d.haloHead.fillColor = NSColor.white.withAlphaComponent(0.95).cgColor
            d.haloHead.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
            d.haloHead.lineWidth = haloWidth(for: tool) - w
            d.line.strokeColor = c.cgColor
            d.head.fillColor = c.cgColor
        }
        return d
    }

    // MARK: Drawing

    private func beginStroke(at p: CGPoint) {
        guard let tool, tool.draws, let layer else { return }
        finishStroke(at: lastPoint, notify: false)
        clearLaser()
        start = p
        lastPoint = p
        points = [p]
        let d = makeDrawing(tool)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.addSublayer(d.group)
        CATransaction.commit()
        current = d
        drawings.append(d)
        update(to: p)
        onStrokesChanged?(drawings.count)
    }

    private func extendStroke(to p: CGPoint) {
        guard current != nil else { return }
        lastPoint = p
        update(to: p)
    }

    private static func box(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func update(to p: CGPoint) {
        guard let d = current else { return }
        var line: CGPath
        var head: CGPath?
        var tint: CGPath?
        switch d.tool {
        case .pen:
            if let last = points.last, hypot(p.x - last.x, p.y - last.y) >= 1.5 { points.append(p) }
            line = Self.smoothPath(points)
        case .underline, .highlighter:
            let path = CGMutablePath()
            path.move(to: start)
            path.addLine(to: CGPoint(x: p.x, y: start.y))
            line = path
        case .rectangle:
            let rect = Self.box(start, p)
            let corner = min(10, rect.width / 2, rect.height / 2)
            line = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
            tint = line
        case .ellipse:
            line = CGPath(ellipseIn: Self.box(start, p), transform: nil)
            tint = line
        case .arrow:
            (line, head) = Self.arrow(from: start, to: PenGeometry.snappedArrowEnd(from: start, to: p), width: width(for: .arrow))
        case .spotlight:
            let rect = Self.box(start, p)
            let corner = min(12, rect.width / 2, rect.height / 2)
            line = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
            d.spot = line
        case .zoom:
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        d.line.path = line
        d.halo.path = hasHalo(d.tool) ? line : nil
        d.head.path = head
        d.haloHead.path = head
        d.tint.path = tint
        CATransaction.commit()
        if d.tool == .spotlight { refreshSpotlightDim() }
    }

    /// Spotlights add up: one shade over the screen with a
    /// hole for every box, carried by the newest spotlight, so overlapping boxes stay
    /// clear and the shade is no darker for having several.
    private func refreshSpotlightDim() {
        let spots = drawings.filter { $0.tool == .spotlight && $0.spot != nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for d in spots { d.tint.path = nil }
        if let carrier = spots.last {
            var holes = spots[0].spot!
            for d in spots.dropFirst() { holes = holes.union(d.spot!) }
            carrier.tint.path = CGPath(rect: bounds, transform: nil).subtracting(holes)
        }
        CATransaction.commit()
    }

    /// Curves through the midpoints of the points, so a shaky hand still draws smoothly.
    private static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            path.addLine(to: points.last ?? first)
            return path
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(x: (points[i].x + points[i + 1].x) / 2, y: (points[i].y + points[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: points[i])
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    /// A shaft ending inside a solid head whose tip is at `b`; the head grows with the
    /// width and never takes more than half the arrow.
    private static func arrow(from a: CGPoint, to b: CGPoint, width: CGFloat) -> (CGPath, CGPath?) {
        let shaft = CGMutablePath()
        shaft.move(to: a)
        let dx = b.x - a.x, dy = b.y - a.y
        let length = hypot(dx, dy)
        guard length > 4 else {
            shaft.addLine(to: b)
            return (shaft, nil)
        }
        let ux = dx / length, uy = dy / length
        let headLength = min(max(24, width * 5), length * 0.5)
        let halfBase = headLength * 0.6
        let base = CGPoint(x: b.x - ux * headLength, y: b.y - uy * headLength)
        // The shaft stops inside the head so its round end doesn't poke past the tip.
        shaft.addLine(to: CGPoint(x: b.x - ux * headLength * 0.6, y: b.y - uy * headLength * 0.6))
        let head = CGMutablePath()
        head.move(to: b)
        head.addLine(to: CGPoint(x: base.x - uy * halfBase, y: base.y + ux * halfBase))
        // A slight notch at the back makes the head read as an arrow, not a triangle.
        head.addLine(to: CGPoint(x: b.x - ux * headLength * 0.78, y: b.y - uy * headLength * 0.78))
        head.addLine(to: CGPoint(x: base.x + uy * halfBase, y: base.y - ux * halfBase))
        head.closeSubpath()
        return (shaft, head)
    }

    private func finishStroke(at p: CGPoint, notify: Bool = true) {
        guard let d = current else { return }
        update(to: p)
        current = nil
        let size = d.tool == .pen ? PenGeometry.extent(points) : hypot(p.x - start.x, p.y - start.y)
        points = []
        if size < PenGeometry.minimumDrag {
            // A click, or a slip: nothing worth keeping.
            remove(d, animated: false)
        } else {
            if numbering, d.tool != .spotlight { addBadge(to: d) }
            if d.tool != .spotlight { pop(d) }
        }
        guard notify else { return }
        onStrokeEnded?()
        // The keys may be up already: start the clock now.
        if tool == nil { scheduleClear() }
    }

    /// The button came up where the overlay couldn't hear it.
    func finishWithoutEvent() {
        finishStroke(at: lastPoint)
    }

    /// ①②③: the number of numbered drawings on screen, at the drawing's start.
    private func addBadge(to d: Drawing) {
        let n = drawings.filter { $0.badge != nil }.count + 1
        let anchor: CGPoint
        switch d.tool {
        case .rectangle, .ellipse:
            let r = d.line.path?.boundingBoxOfPath ?? .zero
            anchor = CGPoint(x: r.minX, y: r.maxY)
        default:
            anchor = start
        }
        let size: CGFloat = 26
        let center = CGPoint(x: min(max(anchor.x - 14, size), bounds.width - size), y: min(max(anchor.y + 14, size), bounds.height - size))
        let badge = CALayer()
        badge.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        badge.position = center
        badge.cornerRadius = size / 2
        badge.backgroundColor = color(d.tool).withAlphaComponent(1).cgColor
        badge.borderColor = NSColor.white.cgColor
        badge.borderWidth = 2.5
        let text = CATextLayer()
        let font = NSFont.systemFont(ofSize: 14, weight: .heavy)
        text.font = font
        text.fontSize = font.pointSize
        text.string = "\(n)"
        text.alignmentMode = .center
        text.foregroundColor = (d.tool == .highlighter ? NSColor.black : NSColor.white).cgColor
        text.contentsScale = backingScale
        let h = ceil(font.ascender - font.descender)
        text.frame = CGRect(x: 0, y: (size - h) / 2, width: size, height: h)
        badge.addSublayer(text)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        d.group.addSublayer(badge)
        CATransaction.commit()
        d.badge = badge
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 0.3
        spring.toValue = 1
        spring.damping = 11
        spring.stiffness = 260
        spring.duration = spring.settlingDuration
        badge.add(spring, forKey: "in")
    }

    /// A small bounce when a shape is let go.
    private func pop(_ d: Drawing) {
        guard d.tool != .pen, let box = d.line.path?.boundingBoxOfPath, !box.isNull else { return }
        let center = CGPoint(x: box.midX, y: box.midY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        d.group.anchorPoint = CGPoint(x: center.x / max(bounds.width, 1), y: center.y / max(bounds.height, 1))
        d.group.frame = bounds
        CATransaction.commit()
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 1.06
        spring.toValue = 1
        spring.damping = 12
        spring.stiffness = 300
        spring.duration = spring.settlingDuration
        d.group.add(spring, forKey: "pop")
    }

    // MARK: Laser

    /// Called 60 times a second; `point` while the pen's keys are held with no button.
    func laserTick(at point: CGPoint?) {
        guard let layer, !isDrawing else { return }
        let now = CACurrentMediaTime()
        if let point {
            if laserTrail.superlayer == nil { setUpLaser(in: layer) }
            if let last = laserPoints.last?.point, hypot(point.x - last.x, point.y - last.y) < 0.5 {
                laserPoints[laserPoints.count - 1].time = now
            } else {
                laserPoints.append((point, now))
            }
        }
        laserPoints.removeAll { now - $0.time > Self.laserLife }
        guard laserTrail.superlayer != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        laserTrail.path = laserPoints.count > 1 ? Self.smoothPath(laserPoints.map(\.point)) : nil
        if let point {
            let r = max(5, lineWidth * 1.1)
            laserDot.path = CGPath(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2), transform: nil)
            laserDot.opacity = 1
        } else {
            laserDot.opacity = 0
        }
        CATransaction.commit()
    }

    private func setUpLaser(in layer: CALayer) {
        let c = color(.pen)
        for l in [laserTrail, laserDot] {
            l.frame = bounds
            l.shadowColor = c.cgColor
            l.shadowOpacity = 0.9
            l.shadowRadius = 8
            l.shadowOffset = .zero
            l.zPosition = 10
        }
        laserTrail.fillColor = nil
        laserTrail.strokeColor = c.withAlphaComponent(0.55).cgColor
        laserTrail.lineWidth = max(3, lineWidth * 0.8)
        laserTrail.lineCap = .round
        laserTrail.lineJoin = .round
        laserDot.fillColor = c.cgColor
        laserDot.strokeColor = NSColor.white.cgColor
        laserDot.lineWidth = 2
        layer.addSublayer(laserTrail)
        layer.addSublayer(laserDot)
    }

    private func clearLaser() {
        laserPoints.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        laserTrail.path = nil
        laserDot.opacity = 0
        CATransaction.commit()
    }

    // MARK: Clearing

    private func scheduleClear() {
        clearTimer?.invalidate()
        guard !drawings.isEmpty else { return }
        clearTimer = Timer.scheduledTimer(withTimeInterval: clearDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.wipeAll() }
        }
    }

    private func restoreOpacity() {
        for d in drawings {
            d.group.removeAnimation(forKey: "opacity")
            d.group.opacity = 1
        }
    }

    private func remove(_ d: Drawing, animated: Bool) {
        drawings.removeAll { $0 === d }
        if current === d { current = nil }
        if d.tool == .spotlight {
            // The others' shade takes over at once, so it never shows twice as dark.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            d.tint.path = nil
            CATransaction.commit()
            refreshSpotlightDim()
        }
        if animated {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.15)
            CATransaction.setCompletionBlock { d.group.removeFromSuperlayer() }
            d.group.opacity = 0
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            d.group.removeFromSuperlayer()
            CATransaction.commit()
        }
        if drawings.isEmpty { clearTimer?.invalidate(); clearTimer = nil }
        onStrokesChanged?(drawings.count)
    }

    /// Removes the newest drawing (undo shortcut), one per press, with a quick fade.
    func undoLast() {
        guard let last = drawings.last else { return }
        remove(last, animated: true)
    }

    /// After the delay: each line wipes away along its path, oldest first, so the eye ends
    /// on the last thing marked.
    private func wipeAll() {
        clearTimer = nil
        let fading = drawings
        drawings.removeAll()
        onStrokesChanged?(0)
        let step = min(0.08, 0.5 / Double(max(fading.count, 1)))
        let now = CACurrentMediaTime()
        for (i, d) in fading.enumerated() {
            let begin = now + Double(i) * step
            if d.tool != .spotlight {
                for l in [d.line, d.halo] {
                    let wipe = CABasicAnimation(keyPath: "strokeStart")
                    wipe.fromValue = 0
                    wipe.toValue = 1
                    wipe.beginTime = begin
                    wipe.duration = 0.35
                    wipe.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    wipe.fillMode = .forwards
                    wipe.isRemovedOnCompletion = false
                    l.add(wipe, forKey: "wipe")
                }
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.beginTime = begin + 0.12
            fade.duration = 0.3
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            d.group.add(fade, forKey: "wipeFade")
            let removeAfter = (begin + 0.45) - now
            DispatchQueue.main.asyncAfter(deadline: .now() + removeAfter) { d.group.removeFromSuperlayer() }
        }
    }

    /// Scrolling, another app or Space: what was marked has moved, so everything goes now.
    func clearQuickly() {
        guard !drawings.isEmpty, !isDrawing else { return }
        clearTimer?.invalidate()
        clearTimer = nil
        let fading = drawings
        drawings.removeAll()
        onStrokesChanged?(0)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        CATransaction.setCompletionBlock { for d in fading { d.group.removeFromSuperlayer() } }
        for d in fading { d.group.opacity = 0 }
        CATransaction.commit()
    }

    func clearNow() {
        clearTimer?.invalidate()
        clearTimer = nil
        for d in drawings { d.group.removeFromSuperlayer() }
        drawings.removeAll()
        current = nil
        points = []
        clearLaser()
        onStrokesChanged?(0)
    }
}
