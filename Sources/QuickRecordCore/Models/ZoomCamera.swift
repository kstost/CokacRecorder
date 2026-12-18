import Foundation

/// Where the zoomed view of the screen looks and how it moves there (`DrawTool.zoom`).
///
/// Every motion is a critically damped spring: it starts gently (no jump in speed when a
/// wheel notch or a pinch arrives mid-move, since the speed carries over), never
/// overshoots a target that stays put, and settles softly. The level moves in log space,
/// so 1×→2× takes as long as 2×→4× and every step of the wheel feels the same. Each step
/// is solved exactly, so the path is the same at 60 Hz and at 120 Hz (ProMotion).
///
/// - Zooming keeps the point under the pointer where it is, as long as the view it is
///   going to stays on the screen. When it wouldn't (zooming out near an edge, or back
///   to 1× with the pointer anywhere but the middle), the point kept still is instead
///   the one that takes the view straight from where it is to where it will be: what is
///   on screen moves in straight lines, the reverse of zooming in, instead of bending
///   as the edges push it back.
/// - Panning moves a target the view glides after, and the target stops at the screen's
///   edges (as they will be once the zoom settles), so the view eases into an edge
///   instead of hitting it, and a push to the edge during a zoom still reaches it.
/// - Recentering (`recenter(on:)`) glides what is at a display point to the middle
///   (as near as the edges allow) on two springs in a row: the target eases toward the
///   goal and the view eases after the target. Speed and acceleration both change
///   smoothly, so recentering again mid-glide bends the motion round to the new goal
///   instead of kicking it the other way.
/// - The view never shows past the screen's edges (no black band).
/// - Going back to 1× ends in a set time, exactly at 1×. A spring only creeps up on its
///   target, and a picture scaled by 1.002 is resampled all over: the whole screen would
///   look still but soft for half a second before the real one came back. So the last
///   few percent are a short curve that takes over the spring's speed (no kink) and
///   lands at 1× with none.
///
/// Coordinates are the display's own points, origin at the bottom left (AppKit).
public struct ZoomCamera: Equatable, Sendable {
    public static let maxLevel = 5.0
    /// The least zoom besides 1×. A view just above 1× is resampled all over and looks
    /// soft for nothing, and a trackpad's small steps can leave the target there (1.006×,
    /// say): zooming out below this goes to 1×, zooming in from 1× goes at least here.
    public static let minimumZoom = 1.05
    /// Spring rates (1/s): about 0.4 s to settle a zoom, 0.3 s a pan.
    public static let zoomRate = 11.0
    public static let panRate = 14.0
    /// Recentering covers more ground in one go: both springs at this rate settle in
    /// about 0.7 s, starting and ending softly.
    public static let recenterRate = 13.0
    /// A glide called off eases to a stop this briskly (about 0.15 s).
    public static let stopRate = 30.0
    /// A wheel notch zooms by this much; a trackpad's small steps add up smoothly.
    public static let wheelStep = 1.25
    /// Longest frame taken whole: after a stall the motion goes on instead of jumping.
    public static let longestStep = 1.0 / 30.0
    /// Closer than this (points on screen) and slower than `restSpeed` (points a second)
    /// is the same as there: nobody can see the rest of the way.
    static let restDistance = 0.05
    static let restSpeed = 1.0
    /// Going back to 1×, the last stretch from this level is the landing curve, which
    /// takes at most `landingTime` seconds.
    public static let landingFrom = 1.04
    public static let landingTime = 0.2

    /// The last stretch to 1×: a cubic from where the level was, at the speed it had,
    /// to 1× at rest.
    private struct Landing: Equatable, Sendable {
        let from: Double
        let speed: Double
        let duration: Double
        var elapsed = 0.0
    }
    private var landing: Landing?

    public let size: CGSize
    /// ln(level), now and where it is going, and how fast it moves.
    public private(set) var logLevel = 0.0
    public private(set) var logTarget = 0.0
    private var logVelocity = 0.0
    /// The screen point shown at the middle of the display, now and where it is going.
    public private(set) var center: CGPoint
    public private(set) var centerTarget: CGPoint
    private var centerVelocity = CGPoint.zero
    /// The spring the view glides on now: a pan's, or a recentering's until it settles
    /// or the pointer pans.
    private var glideRate = ZoomCamera.panRate
    /// While recentering, where the view is going in the end; the target eases there at
    /// this speed (the first of the two springs).
    public private(set) var goal: CGPoint?
    private var targetVelocity = CGPoint.zero

    public init(size: CGSize) {
        self.size = size
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        centerTarget = center
    }

    public var level: Double { exp(logLevel) }
    public var targetLevel: Double { exp(logTarget) }

    /// Zoomed in, or on the way in or out.
    public var isZoomed: Bool { logLevel > 0 || logTarget > 0 }

    /// Nothing moving.
    public var isAtRest: Bool {
        logLevel == logTarget && logVelocity == 0 && landing == nil && center == centerTarget && centerVelocity == .zero
            && goal == nil && targetVelocity == .zero
    }

    /// Where the picture of the screen goes: screen point p shows at offset + level·p.
    public var offset: CGPoint {
        let l = level
        return CGPoint(x: size.width / 2 - l * center.x, y: size.height / 2 - l * center.y)
    }

    /// Where screen point `p` shows on the display.
    public func displayPoint(ofScreen p: CGPoint) -> CGPoint {
        let o = offset, l = level
        return CGPoint(x: o.x + l * p.x, y: o.y + l * p.y)
    }

    /// The screen point shown at display point `d`.
    public func screenPoint(atDisplay d: CGPoint) -> CGPoint {
        let l = level
        return CGPoint(x: center.x + (d.x - size.width / 2) / l, y: center.y + (d.y - size.height / 2) / l)
    }

    // MARK: Input

    /// Zooms in (> 1) or out (< 1) by `factor`, between 1× and `maxLevel`. Whether the
    /// target changed.
    @discardableResult
    public mutating func zoom(by factor: Double) -> Bool {
        guard factor > 0, factor.isFinite else { return false }
        var next = min(max(logTarget + log(factor), 0), log(Self.maxLevel))
        if next > 0, next < log(Self.minimumZoom) {
            next = factor < 1 ? 0 : log(Self.minimumZoom)
        }
        guard abs(next - logTarget) > 1e-6 else { return false }
        logTarget = next
        if next != 0 { landing = nil } // zooming again: the spring goes on from here
        return true
    }

    /// The wheel or two fingers, up zooming in. `precise` (a trackpad or Magic Mouse)
    /// sends many small steps; a wheel sends notches of about 1.
    @discardableResult
    public mutating func zoom(scroll delta: Double, precise: Bool) -> Bool {
        zoom(by: precise ? exp(delta * 0.012) : pow(Self.wheelStep, min(max(delta, -3), 3)))
    }

    /// Back to 1×, eased like any other zoom.
    @discardableResult
    public mutating func zoomToNormal() -> Bool {
        guard logTarget != 0 else { return false }
        logTarget = 0
        return true
    }

    /// The pointer moved by `delta` with the zoom keys held: the view glides that way, as
    /// far as a view that follows the pointer would (more when zoomed in further).
    public mutating func pan(pointerMoved delta: CGPoint) {
        glideRate = Self.panRate
        goal = nil
        targetVelocity = .zero
        let l = level
        let gain = (l - 1) / l
        centerTarget.x += gain * delta.x
        centerTarget.y += gain * delta.y
        centerTarget = clamped(centerTarget, level: targetLevel)
    }

    /// Glides what is at display point `d` to the middle of the display, as near as the
    /// screen's edges allow. Returns that screen point, so whatever rides along (the
    /// pointer) can follow it to where it ends up.
    @discardableResult
    public mutating func recenter(on d: CGPoint) -> CGPoint {
        let p = screenPoint(atDisplay: d)
        // A new goal only: the target and the view keep their speeds and bend toward it.
        goal = clamped(p, level: max(level, targetLevel))
        glideRate = Self.recenterRate
        return p
    }

    /// A recentering that wasn't meant after all (the zoom keys turned into the pen's
    /// right after): the view eases to a stop near where it is, instead of going on.
    public mutating func stopGlide() {
        guard goal != nil else { return }
        // One spring from here, aimed where its own speed would carry it: it slows down
        // the whole way and never comes back.
        goal = nil
        targetVelocity = .zero
        glideRate = Self.stopRate
        centerTarget = clamped(CGPoint(x: center.x + centerVelocity.x / glideRate,
                                       y: center.y + centerVelocity.y / glideRate),
                               level: max(level, targetLevel))
    }

    // MARK: Motion

    /// Moves everything on by `dt` seconds, zooming around `pointer`.
    public mutating func step(dt: Double, pointer: CGPoint) {
        guard dt > 0 else { return }
        let dt = min(dt, Self.longestStep)

        // Level: one display point stays put (`anchor`), and the pan target moves with
        // the view so the zoom doesn't read as a pan.
        let before = level
        let still = anchor(pointer: pointer)
        if landing == nil, logTarget == 0, logLevel > 0, logLevel <= log(Self.landingFrom), logVelocity <= 0 {
            // Short enough not to overshoot: the cubic stays on its way while its start
            // speed is at most three times the average.
            let fits = logVelocity < 0 ? 3 * logLevel / -logVelocity : Self.landingTime
            landing = Landing(from: logLevel, speed: logVelocity, duration: max(min(Self.landingTime, fits), 1e-3))
        }
        if var l = landing {
            l.elapsed = min(l.elapsed + dt, l.duration)
            let u = l.elapsed / l.duration
            // Hermite: from (from, speed) to (0, 0).
            let h00 = 2 * u * u * u - 3 * u * u + 1, h10 = u * u * u - 2 * u * u + u
            let d00 = 6 * u * u - 6 * u, d10 = 3 * u * u - 4 * u + 1
            logLevel = h00 * l.from + h10 * l.duration * l.speed
            logVelocity = d00 * l.from / l.duration + d10 * l.speed
            if l.elapsed >= l.duration {
                logLevel = 0
                logVelocity = 0
                landing = nil
            } else {
                landing = l
            }
        } else {
            Self.spring(&logLevel, &logVelocity, to: logTarget, rate: Self.zoomRate, dt: dt)
            // A change of ln(level) by d moves the screen's far edge by about d·side.
            let side = Double(max(size.width, size.height))
            if abs(logLevel - logTarget) * side < Self.restDistance, abs(logVelocity) * side < Self.restSpeed {
                logLevel = logTarget
                logVelocity = 0
            }
        }
        let after = level
        if after != before {
            let k = 1 / before - 1 / after
            let shift = CGPoint(x: (still.x - size.width / 2) * k, y: (still.y - size.height / 2) * k)
            center.x += shift.x
            center.y += shift.y
            centerTarget.x += shift.x
            centerTarget.y += shift.y
            goal?.x += shift.x
            goal?.y += shift.y
        }
        // On the screen as it is now or as it will be, whichever lets it go further: a push
        // to the edge during a zoom in still reaches the edge, and a zoom out isn't pulled
        // in before it gets there.
        let room = max(after, targetLevel)
        if let g = goal {
            // Recentering: the target eases toward the goal (first spring).
            let end = clamped(g, level: room)
            goal = end
            var tx = Double(centerTarget.x), tvx = Double(targetVelocity.x)
            var ty = Double(centerTarget.y), tvy = Double(targetVelocity.y)
            Self.spring(&tx, &tvx, to: Double(end.x), rate: Self.recenterRate, dt: dt)
            Self.spring(&ty, &tvy, to: Double(end.y), rate: Self.recenterRate, dt: dt)
            centerTarget = CGPoint(x: tx, y: ty)
            targetVelocity = CGPoint(x: tvx, y: tvy)
            if hypot(centerTarget.x - end.x, centerTarget.y - end.y) * after < Self.restDistance,
               hypot(targetVelocity.x, targetVelocity.y) * after < Self.restSpeed {
                centerTarget = end
                targetVelocity = .zero
                goal = nil
            }
        }
        let held = clamped(centerTarget, level: room)
        if held.x != centerTarget.x { targetVelocity.x = 0 }
        if held.y != centerTarget.y { targetVelocity.y = 0 }
        centerTarget = held

        // Position: glide after the target.
        var x = Double(center.x), vx = Double(centerVelocity.x)
        var y = Double(center.y), vy = Double(centerVelocity.y)
        Self.spring(&x, &vx, to: Double(centerTarget.x), rate: glideRate, dt: dt)
        Self.spring(&y, &vy, to: Double(centerTarget.y), rate: glideRate, dt: dt)
        center = CGPoint(x: x, y: y)
        centerVelocity = CGPoint(x: vx, y: vy)

        // Never past an edge of the view as it is now (the target may be past it while
        // zooming in: the view then rides the edge out); along that side it stops there.
        let inside = clamped(center, level: after)
        if inside.x != center.x { centerVelocity.x = 0 }
        if inside.y != center.y { centerVelocity.y = 0 }
        center = inside
        // Seen at `after`, a screen point of difference is `after` points on the display.
        if hypot(center.x - centerTarget.x, center.y - centerTarget.y) * after < Self.restDistance,
           hypot(centerVelocity.x, centerVelocity.y) * after < Self.restSpeed {
            center = centerTarget
            centerVelocity = .zero
            if goal == nil { glideRate = Self.panRate }
        }
    }

    /// The display point to keep still while the level goes on toward its target: the
    /// pointer, unless the view that would leave at the target runs off the screen. Then
    /// the point that maps the view as it is onto the view it will be (that one, kept on
    /// the screen): a zoom about it takes every point on screen in a straight line, and
    /// every view on the way stays on the screen, since its edges move straight too.
    func anchor(pointer: CGPoint) -> CGPoint {
        let l = level, lt = targetLevel
        guard abs(lt - l) > 1e-9 else { return pointer }
        let mid = CGPoint(x: size.width / 2, y: size.height / 2)
        // The view at the target with the screen point under the pointer kept there.
        let under = CGPoint(x: center.x + (pointer.x - mid.x) / l, y: center.y + (pointer.y - mid.y) / l)
        let wanted = CGPoint(x: under.x - (pointer.x - mid.x) / lt, y: under.y - (pointer.y - mid.y) / lt)
        let end = clamped(wanted, level: lt)
        guard end != wanted else { return pointer }
        // The screen point at the same display place in both views, and where it shows.
        let fixed = CGPoint(x: (lt * end.x - l * center.x) / (lt - l), y: (lt * end.y - l * center.y) / (lt - l))
        return CGPoint(x: l * (fixed.x - center.x) + mid.x, y: l * (fixed.y - center.y) + mid.y)
    }

    /// The middle of a view at `level` that stays on the screen.
    private func clamped(_ p: CGPoint, level: Double) -> CGPoint {
        let halfW = size.width / (2 * level), halfH = size.height / (2 * level)
        return CGPoint(x: min(max(p.x, halfW), size.width - halfW),
                       y: min(max(p.y, halfH), size.height - halfH))
    }

    /// One step of a critically damped spring, solved exactly.
    static func spring(_ x: inout Double, _ v: inout Double, to target: Double, rate w: Double, dt: Double) {
        let y = x - target
        let k = v + w * y
        let e = exp(-w * dt)
        x = target + (y + k * dt) * e
        v = (v - w * k * dt) * e
    }
}
