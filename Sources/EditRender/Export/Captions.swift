import EditCore
import Foundation

/// Captions with their times, read from and written to SubRip (.srt) and WebVTT (.vtt) files.
public struct Captions: Sendable, Hashable, Codable {
    public struct Word: Sendable, Hashable, Codable {
        public var start: Double
        public var end: Double
        public var text: String
        public init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
    }

    public struct Cue: Sendable, Hashable, Codable {
        /// Seconds.
        public var start: Double
        public var end: Double
        /// Lines are separated by \n.
        public var text: String
        /// When each word is said, if known.
        public var words: [Word]
        public init(start: Double, end: Double, text: String, words: [Word] = []) { self.start = start; self.end = end; self.text = text; self.words = words }
    }

    public var cues: [Cue]
    public init(_ cues: [Cue]) { self.cues = cues }

    // MARK: Reading

    public init(contentsOf url: URL) throws {
        try self.init(Captions.text(Places.read(url, most: 10_000_000)), name: url.lastPathComponent)
    }

    /// Old subtitle files come in all kinds of encodings.
    static func text(_ d: Data) -> String {
        for (mark, e) in [([0xEF, 0xBB, 0xBF], .utf8), ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian)] as [([UInt8], String.Encoding)] where d.starts(with: mark) {
            return String(data: d.dropFirst(mark.count), encoding: e) ?? ""
        }
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .isoLatin1) ?? ""
    }

    /// Reads either format. Forgiving: numbers may be missing or wrong, times may lack hours or use a point or a comma, cues may be
    /// out of order, and text may contain empty lines.
    public init(_ text: String, name: String = "The text") throws {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        let isVTT = lines.first { !Captions.isBlank($0) }?.trimmingCharacters(in: Captions.white).hasPrefix("WEBVTT") ?? false
        var found: [(start: Double, end: Double, lines: [String])] = []
        var number = 0, skipping = false
        for (i, line) in lines.enumerated() {
            if let t = Captions.times(line) {
                // The line above is the cue's number or name when it stands alone, or when it counts on.
                if i > 0, !found.isEmpty, let l = found[found.count - 1].lines.last, !Captions.isBlank(l) {
                    let alone = i == 1 || Captions.isBlank(lines[i - 2]), n = Int(l.trimmingCharacters(in: Captions.white))
                    if (alone && (isVTT || n != nil)) || (n != nil && n == number + 1) { found[found.count - 1].lines.removeLast() }
                    if let n { number = n }
                }
                skipping = false
                found.append((t.0, t.1, []))
            } else if isVTT, i == 0 || Captions.isBlank(lines[i - 1]), ["NOTE", "STYLE", "REGION"].contains(String(line.prefix { !$0.isWhitespace })) {
                skipping = true
            } else if skipping {
                if Captions.isBlank(line) { skipping = false }
            } else if !found.isEmpty {
                found[found.count - 1].lines.append(line)
            }
        }
        var out: [Cue] = []
        for f in found {
            let raw = f.lines.map { $0.trimmingCharacters(in: Captions.white) }.filter { !$0.isEmpty }.joined(separator: "\n")
            var c = Captions.plain(raw, from: f.start, to: f.end)
            // Backwards or empty times: long enough to read it.
            if c.end <= c.start { c.end = c.start + max(1, Double(c.text.count) / 15) }
            if !c.text.isEmpty { out.append(c) }
        }
        guard !out.isEmpty else { throw CommandError("\(name) has no captions in it. An .srt or .vtt file has lines like “00:00:01,000 --> 00:00:03,500” with the text below them.") }
        guard !Captions.isFlightLog(out.prefix(12).map(\.text).joined(separator: "\n")) else { throw CommandError("\(name) is what a drone wrote about its flight, not subtitles.") }
        cues = out.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
    }

    /// Drones put an .srt beside each video, with height, place and exposure for every frame: thousands of captions nobody wants.
    static func isFlightLog(_ text: String) -> Bool { text.range(of: #"\b(FrameCnt|SrtCnt) ?:|\bGPS ?\([-\d. ,]+\)|\brel_alt ?:|\[iso ?: ?\d"#, options: [.regularExpression, .caseInsensitive]) != nil }
    public static func isFlightLog(_ file: URL) -> Bool {
        guard let f = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? f.close() }
        return isFlightLog(text((try? f.read(upToCount: 4096)) ?? Data()))
    }

    private static let white = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}\u{200B}"))
    private static func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: white).isEmpty }

    /// "00:01:02,500 --> 00:01:04.000 align:start"
    private static func times(_ line: String) -> (Double, Double)? {
        guard let r = line.range(of: #"\s*-{1,2}>\s*"#, options: .regularExpression) else { return nil }
        guard let a = seconds(String(line[..<r.lowerBound])), let b = seconds(String(line[r.upperBound...].prefix { !$0.isWhitespace })) else { return nil }
        return (a, b)
    }

    /// Hours (which may be missing), minutes, seconds and a fraction after a comma or a point.
    private static func seconds(_ s: String) -> Double? {
        let parts = s.trimmingCharacters(in: white).replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0.first?.isNumber == true }) else { return nil }
        let v = parts.compactMap { Double($0) }
        guard v.count == parts.count, v.allSatisfy({ $0 >= 0 && $0.isFinite }) else { return nil }
        return v.reduce(0) { $0 * 60 + $1 }
    }

    /// Text without its markup. Times inside it say when each word comes.
    private static func plain(_ raw: String, from: Double, to: Double) -> Cue {
        var out = "", words: [Word] = [], tag: String?, begin = from
        var timed = false, mark = 0
        func close(_ t: Double) {
            let w = entities(String(out.dropFirst(mark))).trimmingCharacters(in: white)
            if !w.isEmpty { words.append(Word(start: begin, end: max(begin, t), text: w)) }
            begin = t
            mark = out.count
        }
        let clean = raw.replacingOccurrences(of: #"\{\\[^}]*\}"#, with: "", options: .regularExpression).replacingOccurrences(of: "\\N", with: "\n")
        for (i, ch) in clean.enumerated() {
            if let t = tag {
                if ch == ">" {
                    if let s = seconds(t) { close(s); timed = true }
                    tag = nil
                } else { tag = t + String(ch) }
            } else if ch == "<", let next = clean.dropFirst(i + 1).first, next.isLetter || next.isNumber || next == "/" { tag = "" } else { out.append(ch) }
        }
        // A bracket that never closes was no markup.
        if let t = tag { out += "<" + t }
        close(to)
        let text = entities(out).components(separatedBy: "\n").map { $0.trimmingCharacters(in: white) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return Cue(start: from, end: to, text: text, words: timed ? words : [])
    }

    private static func entities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var t = s
        for (k, v) in [("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&lrm;", ""), ("&rlm;", ""), ("&amp;", "&")] { t = t.replacingOccurrences(of: k, with: v) }
        return t
    }

    // MARK: Writing

    public var srt: String {
        cues.enumerated().map { "\($0 + 1)\n\(Captions.stamp($1.start, ",")) --> \(Captions.stamp($1.end, ","))\n\(Captions.safe($1.text))\n" }.joined(separator: "\n")
    }

    /// With the times of the words inside, when they are known.
    public var vtt: String {
        func escaped(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        return "WEBVTT\n\n" + cues.map { c in
            var body = escaped(Captions.safe(c.text))
            if c.words.count > 1, c.words.map(\.text).joined(separator: " ") == c.text.replacingOccurrences(of: "\n", with: " ") {
                // The line breaks of the text, with a time before every word but the first.
                var left = c.words.dropFirst().makeIterator()
                body = c.text.components(separatedBy: "\n").enumerated().map { i, l in
                    l.components(separatedBy: " ").enumerated().map { k, w in (i > 0 || k > 0 ? left.next().map { "<\(Captions.stamp($0.start, "."))>" } ?? "" : "") + escaped(w) }.joined(separator: " ")
                }.joined(separator: "\n")
            }
            return "\(Captions.stamp(c.start, ".")) --> \(Captions.stamp(c.end, "."))\n\(body)\n"
        }.joined(separator: "\n")
    }

    /// Writes the format its ending says, and says where it is: without `over` what is there stays, and this gets the next free name.
    @discardableResult public func write(to url: URL, over: Bool = true) throws -> URL {
        let text: String
        switch url.pathExtension.lowercased() {
        case "srt": text = srt
        case "vtt": text = vtt
        default: throw CommandError("Captions are saved as .srt or .vtt, not “\(url.lastPathComponent)”.")
        }
        do {
            if over { try Files.write(Data(text.utf8), to: url, lasting: false); return url }
            var u = url
            while true { do { try Data(text.utf8).write(to: u, options: .withoutOverwriting); return u } catch CocoaError.fileWriteFileExists { u = Exporter.freeName(url) } }
        } catch let e as CommandError { throw e } catch { throw CommandError("Can't write \(url.path): \(error.localizedDescription)") }
    }

    /// Neither empty lines nor arrows, which would end a cue early.
    private static func safe(_ s: String) -> String { s.components(separatedBy: .newlines).filter { !isBlank($0) }.joined(separator: "\n").replacingOccurrences(of: "-->", with: "→") }

    private static func stamp(_ t: Double, _ point: String) -> String {
        let ms = Int((max(0, t.isFinite ? t : 0) * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, point, ms % 1000)
    }

    // MARK: From words

    /// Puts spoken words together to captions people can read: at most two lines, split at pauses and at the ends of sentences.
    public init(words: [Word], line: Int = 38, longest: Double = 6, pause: Double = 0.6) {
        var out: [Cue] = [], group: [Word] = []
        func flush() {
            guard let a = group.first, let b = group.last else { return }
            out.append(Cue(start: a.start, end: b.end, text: Captions.wrapped(group.map(\.text), line), words: group))
            group = []
        }
        for w in words.sorted(by: { $0.start < $1.start }) where !w.text.isEmpty {
            if let a = group.first, let b = group.last {
                let length = group.reduce(0) { $0 + $1.text.count + 1 } + w.text.count
                let ends = b.text.last.map { ".!?…".contains($0) } ?? false
                if w.start - b.end > pause || length > line * 2 || w.end - a.start > longest || (ends && length > line / 2) { flush() }
            }
            group.append(w)
        }
        flush()
        // A caption stays a moment longer, so it doesn't flicker away, but not into the next one.
        for i in out.indices { out[i].end = min(max(out[i].end + 0.15, out[i].start + 0.8), i + 1 < out.count ? max(out[i].end, out[i + 1].start) : .infinity) }
        cues = out
    }

    /// One line, or two of about the same length.
    private static func wrapped(_ words: [String], _ line: Int) -> String {
        let all = words.joined(separator: " ")
        guard all.count > line else { return all }
        let best = (1..<max(2, words.count)).min { a, b in
            func uneven(_ k: Int) -> Int { abs(words[..<k].joined(separator: " ").count - words[k...].joined(separator: " ").count) }
            return uneven(a) < uneven(b)
        } ?? 1
        return words.count < 2 ? all : words[..<best].joined(separator: " ") + "\n" + words[best...].joined(separator: " ")
    }
}
