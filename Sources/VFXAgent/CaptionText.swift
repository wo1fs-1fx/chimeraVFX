import Foundation
import VFXCore

/// Lines with times, from subtitle files (SRT, VTT) or lists.
struct CaptionText: Equatable {
    var start: Double
    var end: Double
    var text: String

    /// Reads SRT and WebVTT: with or without numbers, hours, styling and byte order marks.
    static func parse(_ s: String) -> [CaptionText] {
        let clean = s.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = clean.components(separatedBy: "\n")
        var out: [CaptionText] = [], now: CaptionText?, words: [String] = []
        func close() {
            if var c = now {
                // The number of the next caption can follow without an empty line.
                c.text = plain(words.joined(separator: "\n"))
                if !c.text.isEmpty, c.end > c.start { out.append(c) }
            }
            now = nil
            words = []
        }
        for (i, line) in lines.enumerated() {
            if let (a, b) = times(line) {
                if now != nil, let last = words.last, Int(last.trimmingCharacters(in: .whitespaces)) != nil, i > 0, lines[i - 1] == last { words.removeLast() }
                close()
                now = CaptionText(start: a, end: b, text: "")
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty { close() } else if now != nil { words.append(line.trimmingCharacters(in: .whitespaces)) }
        }
        close()
        return out.sorted { $0.start < $1.start }
    }

    /// "00:00:01,000 --> 00:00:03,500 align:start"
    private static func times(_ line: String) -> (Double, Double)? {
        let p = line.components(separatedBy: "-->")
        guard p.count == 2, let a = clock(p[0]), let b = clock(p[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? "") else { return nil }
        return (a, b)
    }

    private static func clock(_ s: String) -> Double? {
        let p = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        let numbers = p.compactMap { $0 }
        guard (1...3).contains(p.count), numbers.count == p.count else { return nil }
        return numbers.reduce(0.0) { (sum: Double, n: Double) in sum * 60 + n }
    }

    /// Without <i>, {\an8} and the codes of web pages.
    static func plain(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"<[^>\n]{0,80}>|\{\\[^}\n]{0,80}\}"#, with: "", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("\\N", "\n")] { t = t.replacingOccurrences(of: a, with: b) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Shows a few words at a time; each group gets time by its number of letters.
    func split(words n: Int) -> [CaptionText] {
        let all = text.split(whereSeparator: { " \n".contains($0) }).map(String.init)
        guard n > 0, all.count > n else { return [self] }
        // Even groups look better than a single word left over.
        let count = Int((Double(all.count) / Double(n)).rounded(.up)), size = Double(all.count) / Double(count)
        func edge(_ i: Int) -> Int { Int((Double(i) * size).rounded()) }
        let groups = (0..<count).map { i in all[edge(i)..<edge(i + 1)].joined(separator: " ") }.filter { !$0.isEmpty }
        let letters = groups.map { Double($0.count + 2) }, sum = letters.reduce(0, +)
        var t = start
        return zip(groups, letters).map { g, l in
            let d = (end - start) * l / sum
            defer { t += d }
            return CaptionText(start: t, end: t + d, text: g)
        }
    }
}
