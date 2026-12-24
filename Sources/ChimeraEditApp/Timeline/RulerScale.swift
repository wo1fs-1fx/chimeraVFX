import AppKit
import EditCore

/// Which frames get a mark and which a label, for a zoom. Everything counts in frames, so marks sit exactly on them.
struct RulerScale {
    /// Frames between labels, longer marks, and the shortest ones.
    let label: Int, long: Int, short: Int
    let rate: FrameRate
    let base: Int

    init(_ rate: FrameRate, per: Double) {
        self.rate = rate
        let second = max(1, Int(rate.value.rounded())), px = per / rate.value
        base = second
        var steps = (1...second).filter { second % $0 == 0 }
        steps += [2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 14400].map { $0 * second }
        let l = steps.first { Double($0) * px >= 74 } ?? steps[steps.count - 1]
        let s = steps.first { l % $0 == 0 && Double($0) * px >= 6 } ?? l
        label = l
        short = s
        long = steps.first { l % $0 == 0 && $0 % s == 0 && $0 > s && Double($0) * px >= 24 } ?? l
    }

    /// "0:05", "1:02:05", or "12f" between whole seconds.
    func text(_ n: Int) -> String {
        guard n % base == 0 else { return "\(n % base)f" }
        let s = n / base
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Times in tags and tooltips, down to the frame.
extension Comp {
    /// "0:04:12": minutes, seconds, frames.
    func clock(_ t: Double) -> String {
        let n = max(0, rate.nearestFrame(t)), base = max(1, Int(rate.value.rounded())), s = n / base
        return s >= 3600 ? String(format: "%d:%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60, n % base) : String(format: "%d:%02d:%02d", s / 60, s % 60, n % base)
    }

    /// "+00:12": seconds and frames, with a sign.
    func change(_ t: Double) -> String {
        let n = rate.nearestFrame(abs(t)), base = max(1, Int(rate.value.rounded())), s = n / base
        let sign = n == 0 ? "±" : (t < 0 ? "\u{2212}" : "+")
        return s >= 60 ? String(format: "%@%d:%02d:%02d", sign, s / 60, s % 60, n % base) : String(format: "%@%02d:%02d", sign, s, n % base)
    }
}
