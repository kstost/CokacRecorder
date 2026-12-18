import AppKit
import QuartzCore

/// Calls back once for every frame a screen shows, in step with it: 120 times a second on
/// a ProMotion display, 60 on most others. Motion driven by it moves exactly once per
/// frame shown, so it is smoother than with a timer, which drifts against the screen and
/// now and then skips a frame or moves twice in one.
///
/// The callback gets the seconds from the last frame to this one, as the screen shows
/// them. Pause it when nothing moves; it starts again without counting the pause.
///
/// `preferredRate` is asked of the system: without it a ProMotion display may step down
/// and run the link unevenly (the zoom was seen updating at about 48 Hz with every
/// fourth or fifth frame repeated).
@MainActor
final class ScreenFrameClock {
    private let onFrame: @MainActor (CFTimeInterval) -> Void
    private let target = FrameTarget()
    private var link: CADisplayLink?
    private var last: CFTimeInterval?

    init(screen: NSScreen, preferredRate: Float = 60, onFrame: @escaping @MainActor (CFTimeInterval) -> Void) {
        self.onFrame = onFrame
        target.clock = self
        let link = screen.displayLink(target: target, selector: #selector(FrameTarget.frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, preferredRate), maximum: max(120, preferredRate), preferred: preferredRate)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    var isRunning: Bool {
        get { link.map { !$0.isPaused } ?? false }
        set {
            guard let link, link.isPaused == newValue else { return }
            last = nil
            link.isPaused = !newValue
        }
    }

    func invalidate() {
        link?.invalidate()
        link = nil
    }

    fileprivate func frame(at time: CFTimeInterval, duration: CFTimeInterval) {
        let dt = last.map { time - $0 } ?? duration
        last = time
        onFrame(dt)
    }
}

/// The display link's target (it must be an NSObject); the link keeps it, and it lets the
/// link go once the clock is gone.
private final class FrameTarget: NSObject {
    weak var clock: ScreenFrameClock?

    @objc func frame(_ link: CADisplayLink) {
        let time = link.targetTimestamp
        let duration = link.targetTimestamp - link.timestamp
        MainActor.assumeIsolated {
            if let clock {
                clock.frame(at: time, duration: duration)
            } else {
                link.invalidate()
            }
        }
    }
}
