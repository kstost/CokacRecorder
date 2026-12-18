import XCTest
@testable import QuickRecordCore

final class ZoomCameraTests: XCTestCase {
    private let size = CGSize(width: 1512, height: 982)
    private var middle: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    /// Runs `seconds` at `hz` frames a second with the pointer at `pointer`; the level at
    /// each frame.
    @discardableResult
    private func run(_ c: inout ZoomCamera, seconds: Double, hz: Double = 60, pointer: CGPoint? = nil) -> [Double] {
        var levels: [Double] = []
        for _ in 0..<Int((seconds * hz).rounded()) {
            c.step(dt: 1 / hz, pointer: pointer ?? middle)
            levels.append(c.level)
        }
        return levels
    }

    private func assertOnScreen(_ c: ZoomCamera, file: StaticString = #filePath, line: UInt = #line) {
        let o = c.offset, l = c.level
        XCTAssertLessThanOrEqual(o.x, 1e-6, "black band on the left", file: file, line: line)
        XCTAssertLessThanOrEqual(o.y, 1e-6, "black band at the bottom", file: file, line: line)
        XCTAssertGreaterThanOrEqual(o.x + l * size.width, size.width - 1e-6, "black band on the right", file: file, line: line)
        XCTAssertGreaterThanOrEqual(o.y + l * size.height, size.height - 1e-6, "black band at the top", file: file, line: line)
    }

    func testStartsAtRestAtNormalSize() {
        let c = ZoomCamera(size: size)
        XCTAssertEqual(c.level, 1)
        XCTAssertFalse(c.isZoomed)
        XCTAssertTrue(c.isAtRest)
        XCTAssertEqual(c.offset, .zero)
    }

    func testZoomStartsGentlyAndSettlesWithoutOvershoot() {
        var c = ZoomCamera(size: size)
        XCTAssertTrue(c.zoom(by: 2))
        let levels = run(&c, seconds: 1.2)
        // Gentle start: the second frame moves more than the first.
        XCTAssertLessThan(levels[0] - 1, levels[1] - levels[0])
        // Never past 2×, and always on the way there.
        XCTAssertTrue(zip(levels, levels.dropFirst()).allSatisfy { $0 <= $1 + 1e-12 })
        XCTAssertLessThanOrEqual(levels.max()!, 2 + 1e-9)
        // About 0.4 s to be nearly there, and at rest after.
        XCTAssertGreaterThan(levels[Int(0.4 * 60)], 1.9)
        XCTAssertEqual(c.level, 2, accuracy: 1e-9)
        XCTAssertTrue(c.isAtRest)
    }

    func testNoJerkWhenAnotherNotchArrivesMidZoom() {
        var c = ZoomCamera(size: size)
        c.zoom(scroll: 1, precise: false)
        var levels = run(&c, seconds: 0.1)
        c.zoom(scroll: 1, precise: false)
        levels += run(&c, seconds: 0.1)
        // Frame-to-frame speed (in log level) never changes by more than a little: the
        // speed carries over instead of jumping when the target moves.
        let speeds = zip(levels, levels.dropFirst()).map { log($1) - log($0) }
        let jumps = zip(speeds, speeds.dropFirst()).map { abs($1 - $0) }
        XCTAssertLessThan(jumps.max()!, 0.012)
    }

    func testSamePathAtSixtyAndOneTwentyHertz() {
        var a = ZoomCamera(size: size), b = ZoomCamera(size: size)
        let pointer = CGPoint(x: 600, y: 500)
        a.zoom(by: 3); b.zoom(by: 3)
        run(&a, seconds: 0.25, hz: 60, pointer: pointer)
        run(&b, seconds: 0.25, hz: 120, pointer: pointer)
        XCTAssertEqual(a.level, b.level, accuracy: 1e-9)
        XCTAssertEqual(a.center.x, b.center.x, accuracy: 1e-6)
        XCTAssertEqual(a.center.y, b.center.y, accuracy: 1e-6)
    }

    func testPointUnderThePointerStaysPut() {
        var c = ZoomCamera(size: size)
        let pointer = CGPoint(x: 700, y: 520)
        let under = c.screenPoint(atDisplay: pointer)
        c.zoom(by: 4)
        for _ in 0..<60 {
            c.step(dt: 1 / 60, pointer: pointer)
            let now = c.screenPoint(atDisplay: pointer)
            XCTAssertEqual(now.x, under.x, accuracy: 1e-6)
            XCTAssertEqual(now.y, under.y, accuracy: 1e-6)
        }
    }

    func testPanGlidesAndEasesIntoTheEdge() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 2)
        run(&c, seconds: 1)
        // A long push right: the view glides there and slows into the edge.
        c.pan(pointerMoved: CGPoint(x: 5000, y: 0))
        var xs: [Double] = [Double(c.center.x)]
        for _ in 0..<90 {
            c.step(dt: 1 / 60, pointer: middle)
            xs.append(Double(c.center.x))
            assertOnScreen(c)
        }
        let edge = Double(size.width) - Double(size.width) / 4
        XCTAssertEqual(xs.last!, edge, accuracy: 1e-6)
        let steps = zip(xs, xs.dropFirst()).map { $1 - $0 }
        XCTAssertTrue(steps.allSatisfy { $0 >= -1e-9 }, "never comes back")
        XCTAssertLessThan(steps[0], steps[1], "starts gently")
        XCTAssertLessThan(steps[40], steps[10], "slows down near the edge")
        XCTAssertTrue(c.isAtRest)
    }

    func testPushToTheEdgeDuringAZoomReachesTheFinalEdge() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 4)
        run(&c, seconds: 0.05) // barely started: the edge is still close to the middle
        c.pan(pointerMoved: CGPoint(x: 0, y: 5000))
        run(&c, seconds: 1.5)
        XCTAssertEqual(c.level, 4, accuracy: 1e-3)
        XCTAssertEqual(c.center.y, size.height - size.height / 8, accuracy: 0.05)
        XCTAssertTrue(c.isAtRest)
        assertOnScreen(c)
    }

    func testNeverShowsPastTheEdges() {
        var c = ZoomCamera(size: size)
        var seed: UInt64 = 42
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        for i in 0..<600 {
            if i % 7 == 0 { c.zoom(scroll: random() * 6 - 2.5, precise: false) }
            if i % 3 == 0 { c.pan(pointerMoved: CGPoint(x: random() * 400 - 200, y: random() * 400 - 200)) }
            if i % 97 == 0 { c.zoomToNormal() }
            let pointer = CGPoint(x: random() * size.width, y: random() * size.height)
            c.step(dt: 1 / 60 + random() / 50, pointer: pointer)
            assertOnScreen(c)
            XCTAssertGreaterThanOrEqual(c.level, 1 - 1e-12)
            XCTAssertLessThanOrEqual(c.level, ZoomCamera.maxLevel + 1e-9)
        }
    }

    func testBackToNormalEndsExactlyAtRest() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 5)
        run(&c, seconds: 1, pointer: CGPoint(x: 100, y: 100))
        c.pan(pointerMoved: CGPoint(x: 300, y: -200))
        run(&c, seconds: 0.2)
        XCTAssertTrue(c.zoomToNormal())
        let levels = run(&c, seconds: 1.5, pointer: CGPoint(x: 1400, y: 900))
        XCTAssertTrue(zip(levels, levels.dropFirst()).allSatisfy { $0 >= $1 - 1e-12 })
        XCTAssertEqual(c.level, 1)
        XCTAssertFalse(c.isZoomed)
        XCTAssertTrue(c.isAtRest)
        XCTAssertEqual(c.offset.x, 0, accuracy: 1e-9)
        XCTAssertEqual(c.offset.y, 0, accuracy: 1e-9)
    }

    func testLimitsAndInputMapping() {
        var c = ZoomCamera(size: size)
        XCTAssertFalse(c.zoom(by: 0.5), "already at 1×")
        XCTAssertFalse(c.zoomToNormal())
        XCTAssertTrue(c.zoom(scroll: 1, precise: false))
        XCTAssertEqual(c.targetLevel, ZoomCamera.wheelStep, accuracy: 1e-9)
        c.zoom(by: 100)
        XCTAssertEqual(c.targetLevel, ZoomCamera.maxLevel, accuracy: 1e-9)
        XCTAssertFalse(c.zoom(by: 2), "already at the most")
        XCTAssertFalse(c.zoom(by: .nan))
    }

    func testStallDoesNotJump() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 4)
        c.step(dt: 2, pointer: middle) // the app was busy for two seconds
        XCTAssertLessThan(c.level, 1.5, "goes on from where it was instead of jumping to the end")
    }

    /// Going back to 1× from `level`: the levels, frame by frame, until at rest.
    private func exitLevels(from level: Double, hz: Double = 60) -> (levels: [Double], camera: ZoomCamera) {
        var c = ZoomCamera(size: size)
        c.zoom(by: level)
        run(&c, seconds: 1.5, hz: hz)
        XCTAssertTrue(c.zoomToNormal())
        var levels: [Double] = []
        while !(c.isAtRest && !c.isZoomed), levels.count < Int(5 * hz) {
            c.step(dt: 1 / hz, pointer: CGPoint(x: 300, y: 700))
            levels.append(c.level)
        }
        return (levels, c)
    }

    func testBackToNormalDoesNotLingerJustAboveOneTimes() {
        for (from, hz) in [(2.0, 60.0), (5.0, 60.0), (1.3, 60.0), (2.0, 120.0)] {
            let (levels, c) = exitLevels(from: from, hz: hz)
            // Just above 1× the whole picture is resampled and looks soft: pass through.
            let soft = Double(levels.filter { $0 > 1 && $0 < 1.01 }.count) / hz
            XCTAssertLessThan(soft, 0.12, "from \(from)× at \(hz) Hz")
            XCTAssertLessThan(Double(levels.count) / hz, 0.75, "whole way back from \(from)×")
            XCTAssertEqual(levels.last, 1)
            XCTAssertEqual(c.offset, .zero)
            // Always on the way down, never under 1×.
            XCTAssertTrue(zip(levels, levels.dropFirst()).allSatisfy { $0 >= $1 - 1e-12 })
            XCTAssertGreaterThanOrEqual(levels.min()!, 1)
        }
    }

    func testLandingTakesOverWithoutAKink() {
        let (levels, _) = exitLevels(from: 3)
        let speeds = zip(levels, levels.dropFirst()).map { log($0) - log($1) }
        // From the spring's last stretch through the hand-over (at `landingFrom`) to 1×,
        // the speed changes by only a little from frame to frame.
        let near = speeds.indices.filter { levels[$0 + 1] < 1.1 }
        let jumps = zip(near, near.dropFirst()).map { abs(speeds[$1] - speeds[$0]) }
        XCTAssertLessThan(jumps.max()!, 0.002)
        XCTAssertLessThan(speeds[speeds.count - 2], speeds.max()! / 10, "slows right down into 1×")
    }

    func testLandingFromTheLeastZoom() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 1.01) // goes to the least zoom
        run(&c, seconds: 2)
        XCTAssertEqual(c.level, ZoomCamera.minimumZoom, accuracy: 1e-4)
        c.zoomToNormal()
        let levels = run(&c, seconds: 0.4)
        XCTAssertLessThan(levels[1] - 1, levels[0] - 1, "on the way")
        XCTAssertLessThan(ZoomCamera.minimumZoom - levels[0], levels[0] - levels[1], "starts gently")
        XCTAssertTrue(zip(levels, levels.dropFirst()).allSatisfy { $0 >= $1 - 1e-12 })
        XCTAssertEqual(c.level, 1)
        XCTAssertTrue(c.isAtRest)
    }

    func testZoomingInDuringTheLandingCarriesOn() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 2)
        run(&c, seconds: 1.5)
        c.zoomToNormal()
        var levels = run(&c, seconds: 0.5) // into the landing
        XCTAssertLessThan(levels.last!, ZoomCamera.landingFrom)
        c.zoom(by: 2)
        levels += run(&c, seconds: 1)
        let speeds = zip(levels, levels.dropFirst()).map { log($1) - log($0) }
        let jumps = zip(speeds, speeds.dropFirst()).map { abs($1 - $0) }
        XCTAssertLessThan(jumps.max()!, 0.02)
        XCTAssertEqual(c.level, 2, accuracy: 1e-3)
    }

    func testTrackpadStepsNeverLeaveTheViewJustAboveOne() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 2)
        run(&c, seconds: 1)
        // Many small steps out, like a trackpad, stopping wherever they stop.
        for _ in 0..<57 { c.zoom(scroll: -1, precise: true); c.step(dt: 1 / 60, pointer: middle) }
        XCTAssertTrue(c.targetLevel == 1 || c.targetLevel >= ZoomCamera.minimumZoom, "target \(c.targetLevel)")
        for _ in 0..<10 { c.zoom(scroll: -1, precise: true) }
        XCTAssertEqual(c.targetLevel, 1)
        run(&c, seconds: 1)
        XCTAssertEqual(c.level, 1)
        XCTAssertTrue(c.isAtRest)
        // A small first step in goes to the least zoom, not to 1.01×.
        XCTAssertTrue(c.zoom(scroll: 1, precise: true))
        XCTAssertEqual(c.targetLevel, ZoomCamera.minimumZoom, accuracy: 1e-9)
    }

    /// How far a path strays from the straight line between its ends, as a share of the
    /// line's length.
    private func bend(_ path: [CGPoint]) -> Double {
        guard let a = path.first, let b = path.last else { return 0 }
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y), length = hypot(dx, dy)
        guard length > 2 else { return 0 }
        return path.map { abs(Double($0.x - a.x) * dy - Double($0.y - a.y) * dx) / length }.max()! / length
    }

    private func onDisplay(_ c: ZoomCamera, _ p: CGPoint) -> CGPoint {
        CGPoint(x: c.offset.x + c.level * p.x, y: c.offset.y + c.level * p.y)
    }

    func testZoomingOutNearAnEdgeMovesInStraightLines() {
        let probes = [CGPoint(x: 300, y: 300), CGPoint(x: 756, y: 491), CGPoint(x: 1200, y: 700), CGPoint(x: 400, y: 800)]
        for (zoomAt, outAt, byWheel) in [(CGPoint(x: 150, y: 491), CGPoint(x: 150, y: 491), false),
                                         (CGPoint(x: 200, y: 800), CGPoint(x: 1300, y: 150), false),
                                         (CGPoint(x: 150, y: 600), CGPoint(x: 150, y: 600), true),
                                         (CGPoint(x: 100, y: 900), CGPoint(x: 100, y: 900), true)] {
            var c = ZoomCamera(size: size)
            c.zoom(by: 3)
            run(&c, seconds: 2, pointer: zoomAt)
            var paths = probes.map { [onDisplay(c, $0)] }
            func frames(_ n: Int) {
                for _ in 0..<n {
                    c.step(dt: 1 / 60, pointer: outAt)
                    assertOnScreen(c)
                    for i in probes.indices { paths[i].append(onDisplay(c, probes[i])) }
                }
            }
            if byWheel {
                // Notches that each wait until the last has settled.
                while c.zoom(scroll: -1, precise: false) { frames(60) }
            } else {
                c.zoomToNormal()
            }
            frames(90)
            XCTAssertEqual(c.level, 1)
            for (i, path) in paths.enumerated() {
                XCTAssertLessThan(bend(path), 0.002, "point \(probes[i]) zooming out at \(outAt)")
            }
        }
    }

    func testZoomingInStillKeepsThePointUnderThePointer() {
        // Near an edge too: the view at the target fits, so the pointer is the anchor.
        var c = ZoomCamera(size: size)
        let pointer = CGPoint(x: 30, y: 950)
        XCTAssertEqual(c.anchor(pointer: pointer), pointer)
        c.zoom(by: 2)
        XCTAssertEqual(c.anchor(pointer: pointer), pointer)
    }

    func testRecenterGlidesThePointedThingToTheMiddle() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 3)
        run(&c, seconds: 1.5)
        let pointer = CGPoint(x: 1100, y: 300)
        let thing = c.recenter(on: pointer)
        XCTAssertEqual(c.screenPoint(atDisplay: pointer).x, thing.x, accuracy: 1e-9)
        var shown: [CGPoint] = []
        for _ in 0..<90 {
            c.step(dt: 1 / 60, pointer: c.displayPoint(ofScreen: thing)) // the pointer rides along
            shown.append(c.displayPoint(ofScreen: thing))
            assertOnScreen(c)
        }
        XCTAssertEqual(shown.last!.x, middle.x, accuracy: 0.05)
        XCTAssertEqual(shown.last!.y, middle.y, accuracy: 0.05)
        XCTAssertEqual(c.level, 3, accuracy: 1e-6, "recentering doesn't zoom")
        XCTAssertLessThan(bend(shown), 0.002, "straight to the middle")
        // Gentle start and end, and slower than a pan.
        let steps = zip(shown, shown.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        XCTAssertLessThan(steps[0], steps[2])
        XCTAssertGreaterThan(steps.firstIndex(of: steps.max()!)!, 3)
        XCTAssertLessThan(steps[50], steps.max()! / 10)
        XCTAssertTrue(c.isAtRest)
    }

    func testRecenterStopsAtTheEdges() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 2)
        run(&c, seconds: 1.5, pointer: CGPoint(x: 0, y: 0)) // zoomed into the bottom-left corner
        let thing = c.recenter(on: CGPoint(x: 40, y: 30)) // something right by that corner
        run(&c, seconds: 1.5)
        let shown = c.displayPoint(ofScreen: thing)
        XCTAssertEqual(c.center.x, size.width / 4, accuracy: 0.05)
        XCTAssertEqual(c.center.y, size.height / 4, accuracy: 0.05)
        XCTAssertLessThan(shown.x, middle.x, "as near as the edge allows")
        assertOnScreen(c)
    }

    func testPanningTakesOverFromARecenter() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 3)
        run(&c, seconds: 1.5)
        c.recenter(on: CGPoint(x: 1300, y: 800))
        run(&c, seconds: 0.1)
        c.pan(pointerMoved: CGPoint(x: -100, y: 0))
        run(&c, seconds: 1.5)
        XCTAssertTrue(c.isAtRest)
        assertOnScreen(c)
    }

    func testRecenteringAgainMidGlideTurnsWithoutAStop() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 3)
        run(&c, seconds: 1.5)
        c.recenter(on: CGPoint(x: 1300, y: 850)) // up and right
        var centers: [CGPoint] = [c.center]
        for _ in 0..<15 { c.step(dt: 1 / 60, pointer: middle); centers.append(c.center) }
        c.recenter(on: CGPoint(x: 150, y: 120)) // now down and left
        for _ in 0..<90 { c.step(dt: 1 / 60, pointer: middle); centers.append(c.center) }
        let v = zip(centers, centers.dropFirst()).map { CGPoint(x: $1.x - $0.x, y: $1.y - $0.y) }
        // Never stops dead at the turn: the speed carries on and bends round.
        XCTAssertGreaterThan(hypot(v[15].x, v[15].y), hypot(v[14].x, v[14].y) * 0.8)
        // No sudden change of velocity anywhere, the turn included.
        let kicks = zip(v, v.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let fastest = v.map { hypot($0.x, $0.y) }.max()!
        XCTAssertLessThan(kicks.max()!, fastest * 0.25)
        XCTAssertTrue(c.isAtRest)
        assertOnScreen(c)
    }

    func testAGlideCalledOffRightAwayBarelyMoves() {
        var c = ZoomCamera(size: size)
        c.zoom(by: 3)
        run(&c, seconds: 1.5)
        let start = c.center
        let thing = c.recenter(on: CGPoint(x: 1400, y: 900))
        let whole = hypot(thing.x - start.x, thing.y - start.y)
        run(&c, seconds: 0.05, hz: 120) // the pen's ⌘ comes a moment after ⌃⌥
        c.stopGlide()
        var centers = [c.center]
        for _ in 0..<240 { c.step(dt: 1 / 120, pointer: middle); centers.append(c.center) }
        XCTAssertLessThan(hypot(c.center.x - start.x, c.center.y - start.y), whole * 0.03, "barely moved")
        XCTAssertTrue(c.isAtRest)
        // Eases to a stop: no jump on the way.
        let steps = zip(centers, centers.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        XCTAssertLessThan(steps.max()!, whole * 0.005)
        // Slows down the whole way: never back toward where it started.
        let along = centers.map { Double(($0.x - start.x) * (thing.x - start.x) + ($0.y - start.y) * (thing.y - start.y)) }
        XCTAssertTrue(zip(along, along.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 })
    }
}
