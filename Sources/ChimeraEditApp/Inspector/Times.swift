import EditCore
import Foundation

/// Times in the panel: minutes, seconds and frames, "0:03:06". Typed, they may also be seconds ("3.5"), frames ("90f"), or a change ("+10f").
enum Times {
    static func show(_ t: Double, _ r: FrameRate) -> String {
        let n = Int((abs(t) * r.value).rounded()), base = max(1, Int(r.value.rounded()))
        let h = n / base / 3600, m = n / base / 60 % 60, s = n / base % 60, f = n % base
        let tail = String(format: "%02d:%02d", s, f)
        return (t < 0 && n > 0 ? "-" : "") + (h > 0 ? String(format: "%d:%02d:", h, m) : "\(m):") + tail
    }

    /// Reads what `show` writes, and what people type instead. The last number after a colon is frames, unless it has a point: "1:23.5" is a minute and 23.5 seconds.
    static func read(_ text: String, now: Double, _ r: FrameRate) -> Double? {
        var s = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: ".")
        if let sign = s.first, sign == "+" || sign == "-", s.count > 1 {
            s.removeFirst()
            if s.hasPrefix("=") { s.removeFirst() }
            return read(s, now: 0, r).map { now + (sign == "+" ? $0 : -$0) }
        }
        guard s.contains(":"), !s.contains(".") else { return TimeText.read(.string(s), rate: r, length: now) }
        let p = s.split(separator: ":", omittingEmptySubsequences: false).map { $0.isEmpty ? 0 : Double($0) }
        guard p.count <= 4, !p.contains(where: { $0 == nil }) else { return nil }
        var v = p.compactMap { $0 }
        let frames = v.removeLast()
        return v.reduce(0) { $0 * 60 + $1 } + frames / r.value
    }

    /// How wide a field is for times up to this one: "9:59:29", "59:59:29", "1:59:59:29".
    static func width(_ longest: Double) -> CGFloat { longest < 600 ? Columns.value : longest < 3600 ? 70 : 82 }

    static func words(_ r: FrameRate) -> NumberField.Words { .init(show: { show($0, r) }, read: { read($0, now: $1, r) }) }
}
