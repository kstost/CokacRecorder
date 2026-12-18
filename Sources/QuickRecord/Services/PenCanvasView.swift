import AppKit
import QuickRecordCore

/// What is drawn while a tool's keys are held (`DrawTool`). Lines get a white halo and a
/// soft shadow so they read on light and dark screens; the highlighter is a see-through
/// marker; spotlights darken everything outside their boxes (as many as drawn). Shapes
/// bounce a little when let go, a drag too short to mean anything is dropped, and arrows
/// close to level, upright or diagonal snap to it. Drawings stay while keys are held,
/// wipe away oldest first `clearDelay` seconds after release, go at once on scrolling or
/// switching apps (`clearQuickly`), and the undo shortcut removes them newest first.
/// With the pen's keys held and no button down, a laser dot trails the pointer.
@MainActor
final class PenCanvasView: NSView {
    /// Changing these during a recording applies to new drawings and to the laser;
    /// what is already drawn keeps its look.
    var colors: [DrawTool: NSColor] = [:] {
        didSet { if laserTrail.superlayer != nil { styleLaser() } }
    }
    var lineWidth: CGFloat = 5 {
        didSet { if laserTrail.superlayer != nil { styleLaser() } }
    }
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
        styleLaser()
        layer.addSublayer(laserTrail)
        layer.addSublayer(laserDot)
    }

    /// The laser in the pen's colour and width.
    private func styleLaser() {
        let c = color(.pen)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
        CATransaction.commit()
    }

    func clearLaser() {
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
