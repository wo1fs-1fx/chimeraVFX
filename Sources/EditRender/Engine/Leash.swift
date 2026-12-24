import EditCore
import Foundation
import Metal

/// Shaders that the app doesn't come with: agents write them, and people get them from others. The graphics processor also draws the rest
/// of the screen, so none of them may keep it busy for long, and none may look into files.
public enum Leash {
    /// How often a loop may go round.
    public static let most = 4096
    /// The settings all have to fit into the 4 KB that go to the graphics processor with every step.
    static let settings = 60

    /// Goes in front of such a shader: its loops count their rounds, and end when it gets too many.
    static func loops(_ most: Int) -> String {
        """

        #define for(...) for (uint edit_n = 0, edit_once = 1; edit_once; edit_once = 0) for (__VA_ARGS__) if (++edit_n > \(most)) break; else
        #define while(...) for (uint edit_n = 0; edit_n < \(most) && (__VA_ARGS__); edit_n++)
        """
    }

    /// Why a shader can't be used, whatever the compiler thinks of it.
    static func refusal(_ shader: String) -> String? {
        let text = shader.replacingOccurrences(of: "\\\\\\r?\\n", with: "", options: .regularExpression).replacingOccurrences(of: "(?s)/\\*.*?\\*/|//[^\\n]*", with: " ", options: .regularExpression)
        for line in text.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let mark = ["#", "%:", "??="].first(where: t.hasPrefix) else { continue }
            let words = t.dropFirst(mark.count).split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)
            guard let w = words.first else { continue }
            // The compiler opens every file it is told to include, and shows its lines in what it complains about.
            guard ["define", "undef", "if", "ifdef", "ifndef", "elif", "else", "endif"].contains(w) else { return "#\(w) can't be used in a shader. Everything it may need is there already." }
            if words.count > 1, w.hasSuffix("def") || w == "define", ["for", "while", "do"].contains(words[1]) { return "“\(words[1])” can't be given another meaning." }
        }
        if text.range(of: "\\bdo\\b", options: .regularExpression) != nil { return "do { … } while (…) can't be used in a shader: write for (…) { … } or while (…) { … }." }
        return circle(text).map { "“\($0)” calls itself. Shaders can't do that: use a loop." }
    }

    /// A function that calls itself, also by way of others: the compiler makes a loop without an end from it. (Where several have the same
    /// name, one of them may well call another.)
    private static func circle(_ text: String) -> String? {
        let s = text as NSString, head = try! NSRegularExpression(pattern: "\\b([A-Za-z_]\\w*)\\s*\\((?:[^(){};]|\\([^(){};]*\\))*\\)\\s*\\{"), call = try! NSRegularExpression(pattern: "\\b([A-Za-z_]\\w*)\\s*\\(")
        var calls: [String: Set<String>] = [:], several: Set<String> = ["if", "for", "while", "switch"]
        for m in head.matches(in: text, range: NSRange(location: 0, length: s.length)) {
            let name = s.substring(with: m.range(at: 1)), from = m.range.upperBound
            guard !["if", "for", "while", "switch"].contains(name) else { continue }
            if calls[name] != nil { several.insert(name) }
            var i = from, depth = 1
            while i < s.length, depth > 0 { let c = s.character(at: i); depth += c == 123 ? 1 : (c == 125 ? -1 : 0); i += 1 }
            calls[name, default: []].formUnion(call.matches(in: text, range: NSRange(location: from, length: i - from)).map { s.substring(with: $0.range(at: 1)) })
        }
        var done: Set<String> = [], open: Set<String> = []
        func visit(_ f: String) -> String? {
            if open.contains(f) { return f }
            guard let next = calls[f], !several.contains(f), done.insert(f).inserted else { return nil }
            open.insert(f); defer { open.remove(f) }
            for n in next.sorted() { if let c = visit(n) { return c } }
            return nil
        }
        for f in calls.keys.sorted() { if let c = visit(f) { return c } }
        return nil
    }
}

extension GPU {
    /// Tries an effect from outside before anybody uses it: first on a tiny picture with loops that end early, then with longer loops and on larger
    /// pictures, each only when the one before was quick. What would stop the whole screen is found out while it is still small: macOS starts the
    /// graphics processor anew when something keeps it for about 100 ms, and then all programs lose what it was drawing for them.
    /// Returns how long one picture in HD takes, in milliseconds.
    public func trial(_ def: EffectDef) throws -> Double {
        let preview = EffectPreview(), tooLong = CommandError("The shader takes too long: a second or more for one picture in HD, and nothing else on the screen moves meanwhile. Fewer and shorter loops help. (A loop ends by itself after \(Leash.most) rounds.)")
        preview.measures = true
        func time(_ w: Int, _ h: Int, _ most: Double) throws -> Double {
            let target = RenderEngine.target(device, w, h)
            var best = Double.infinity
            // The graphics processor has other work as well: the shortest of a few counts.
            for _ in 0..<4 where best > most / 4 {
                // What stops the graphics processor with a picture this small is this shader, whoever gets the blame.
                do { try preview.draw(def, into: target, at: 1, progress: 0.4) } catch { throw isOff(def) || error is LostFrame.GaveUp ? tooLong : error }
                best = min(best, preview.cost)
                if best > most * 8 { break }
            }
            guard best <= most else { throw tooLong }
            return best
        }
        if def.shader.range(of: "\\b(for|while)\\b", options: .regularExpression) != nil {
            // Loops in loops multiply, also those that a #define hides: nobody can tell from the text how much longer a few more rounds take. But what
            // these took says how deep they can be at most, because no round is shorter than a nanosecond.
            var rounds = 2
            while true {
                var ms = 0.0
                try trying(def, rounds: rounds) { ms = max(0.02, try time(8, 8, 4)) }
                if rounds == 1024 { break }
                let deep = log(ms * 1e6) / log(Double(rounds))
                rounds = min(1024, max(rounds + 1, Int(Double(rounds) * pow(20 / ms, 1 / deep))))
            }
        }
        for side in [8, 16, 32, 64, 128] { _ = try time(side, side, 12) }
        return try time(480, 270, 50) * 16
    }
}
