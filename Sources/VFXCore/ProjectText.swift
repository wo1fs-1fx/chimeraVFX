import Foundation

public struct CommandError: Error, CustomStringConvertible, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

public enum ISO {
    nonisolated(unsafe) private static let f: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    public static func string(_ d: Date) -> String { f.string(from: d) }
    public static func date(_ s: String) -> Date? { f.date(from: s) }
}

/// Times as people and agents write them.
public enum TimeText {
    /// "0:03.20": minutes, seconds, hundredths.
    public static func clock(_ t: Double) -> String {
        let neg = t < -0.004
        let c = (abs(t) * 100).whole
        let h = c / 360_000, m = c / 6000 % 60, s = c / 100 % 60, r = c % 100
        let tail = String(format: "%02d.%02d", s, r)
        return (neg ? "-" : "") + (h > 0 ? "\(h):\(String(format: "%02d", m)):" : "\(m):") + tail
    }

    /// "3.2 s", "0.17 s": plain seconds in hundredths, as agents get them.
    public static func plain(_ t: Double) -> String { "\(number(t)) s" }
    /// The same without its unit. (“-0” is 0.)
    public static func number(_ t: Double) -> String { let h = (t * 100).rounded(); return (h == 0 ? 0 : h / 100).short }

    /// "00:00:03:06": hours, minutes, seconds, frames.
    public static func timecode(_ t: Double, _ rate: FrameRate) -> String {
        let n = max(0, rate.frame(at: t)), base = rate.value.whole
        return String(format: "%02d:%02d:%02d:%02d", n / base / 3600, n / base / 60 % 60, n / base % 60, n % base)
    }

    /// Reads seconds from 3.5, "3.5", "3.5s", "350ms", "90f" (frames), "1:23.5", "00:01:23:12" (timecode), "50%" (of `length`), "start", "end".
    /// Nothing here lasts ten days: more than that, "infinity" and "nan" are mistakes.
    public static func read(_ j: JSON, rate: FrameRate, length: Double) -> Double? {
        seconds(j, rate: rate, length: length).flatMap { abs($0) <= 864_000 ? $0 : nil }
    }

    private static func seconds(_ j: JSON, rate: FrameRate, length: Double) -> Double? {
        if case .number(let d) = j { return d }
        guard let raw = j.text?.trimmingCharacters(in: .whitespaces).lowercased(), !raw.isEmpty else { return nil }
        if ["start", "begin", "beginning"].contains(raw) { return 0 }
        if ["end", "finish", "last"].contains(raw) { return length }
        if raw == "middle" || raw == "half" || raw == "center" { return length / 2 }
        if let d = Double(raw) { return d }
        if raw.hasSuffix("%"), let d = Double(raw.dropLast().trimmingCharacters(in: .whitespaces)) { return length * d / 100 }
        if raw.contains(":") {
            // (00:00:02,500 as in files with subtitles.)
            let p = raw.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) ?? Double($0.replacingOccurrences(of: ",", with: ".")) }
            guard p.allSatisfy({ $0 != nil }) else { return nil }
            let v = p.map { $0! }
            switch v.count {
            case 2: return v[0] * 60 + v[1]
            case 3: return v[0] * 3600 + v[1] * 60 + v[2]
            case 4: return v[0] * 3600 + v[1] * 60 + v[2] + v[3] / rate.value
            default: return nil
            }
        }
        for (suffix, k) in [("ms", 0.001), ("frames", 1 / rate.value), ("frame", 1 / rate.value), ("fr", 1 / rate.value), ("f", 1 / rate.value),
                            ("seconds", 1.0), ("second", 1.0), ("secs", 1.0), ("sec", 1.0), ("s", 1.0), ("minutes", 60.0), ("minute", 60.0), ("min", 60.0), ("m", 60.0)] where raw.hasSuffix(suffix) {
            if let d = Double(raw.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)) { return d * k }
        }
        return nil
    }
}

public enum Slug {
    /// "My Clip #2" → "my-clip-2"
    public static func make(_ s: String, maxLength: Int = 40) -> String {
        var out = ""
        for ch in s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US")).lowercased() {
            if ch.isASCII, ch.isLetter || ch.isNumber { out.append(ch) } else if !out.isEmpty, out.last != "-" { out.append("-") }
        }
        while out.hasSuffix("-") { out.removeLast() }
        out = String(out.prefix(maxLength))
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "project" : out
    }

    /// Edit distance, for "did you mean". (A whole page of text isn't a name with a mistake in it, and comparing it takes minutes.)
    public static func distance(_ a: String, _ b: String) -> Int {
        guard max(a.utf8.count, b.utf8.count) < 500 else { return max(a.count, b.count) }
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var last = row[0]
            row[0] = i
            for j in 1...y.count {
                let up = row[j]
                row[j] = min(up + 1, row[j - 1] + 1, last + (x[i - 1] == y[j - 1] ? 0 : 1))
                last = up
            }
        }
        return row[y.count]
    }

    /// The name that was probably meant: one with a slip or two in it, or a part of one. Short words have to be nearly right, and
    /// another number is not a slip: who asks for c9 doesn't mean c2.
    public static func near(_ s: String, _ names: [String]) -> String? {
        let k = Easing.key(s), numbers = k.filter(\.isNumber)
        // (Nobody misspells a name that is as long as a page.)
        guard k.count > 1, k.count < 200 else { return nil }
        let allowed = k.count < 4 ? k.count - 2 : max(2, k.count / 3)
        var best: (name: String, off: Int)?
        for n in names {
            let x = Easing.key(n)
            if !numbers.isEmpty, x.filter(\.isNumber) != numbers, x.contains(where: \.isNumber) { continue }
            let off = distance(x, k)
            if off <= allowed, off < best?.off ?? .max { best = (n, off) }
        }
        if let best { return best.name }
        guard k.count > 2 else { return nil }
        return names.filter { Easing.key($0).contains(k) }.min { $0.count < $1.count } ?? names.filter { $0.count > 2 && k.contains(Easing.key($0)) }.max { $0.count < $1.count }
    }

    /// The closest of several names, when one is close enough to suggest.
    public static func nearest(_ s: String, in names: [String]) -> String? {
        let k = s.lowercased()
        let best = names.map { ($0, distance($0.lowercased(), k)) }.min { $0.1 < $1.1 }
        guard let b = best, b.1 <= max(2, k.count / 2) else { return names.first { !k.isEmpty && ($0.lowercased().contains(k) || k.contains($0.lowercased())) } }
        return b.0
    }
}
