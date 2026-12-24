import AppKit

/// Runs something with every refresh of the display until it says it is done.
@MainActor
final class Ticker: NSObject {
    private var link: CADisplayLink?
    private var timer: Timer?
    private var work: (@MainActor (Double) -> Bool)?
    private var last = 0.0

    var isRunning: Bool { work != nil }

    /// `step` gets the seconds since the last time and returns whether to go on.
    func start(in view: NSView, _ step: @escaping @MainActor (Double) -> Bool) {
        work = step
        guard link == nil, timer == nil else { return }
        last = CACurrentMediaTime()
        // A window that isn't on a display (the test driver's) gets no refreshes.
        if !Saved.testing, view.window?.screen != nil {
            let l = view.displayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1 / 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    func stop() {
        work = nil
        link?.invalidate(); link = nil
        timer?.invalidate(); timer = nil
    }

    @objc private func tick() {
        let now = CACurrentMediaTime(), d = now - last
        last = now
        if !(work?(min(d, 0.1)) ?? false) { stop() }
    }
}
