import Foundation

/// In After Effects + - * / work on lists: value + [0, 10] moves a position. JavaScript would glue the two together as text. So the signs
/// are replaced by functions that know lists: "value + [0, 10]" is run as "__plus(value, [0, 10])". Everything else stays as it was
/// written. nil when there is nothing to replace, or when the code is too unusual to follow; then it runs as it is.
struct ListMath {
    static func rewrite(_ code: String) -> String? {
        guard code.contains(where: { "+-*/".contains($0) }), var m = ListMath(code) else { return nil }
        guard let out = try? m.rest(), m.at == m.list.count, m.found else { return nil }
        return out + m.tail
    }

    private enum Kind { case number, text, word, sign }
    private struct Token {
        let kind: Kind
        let text: String
        /// Blanks and comments before it.
        var space: String
        var isOnNewLine: Bool { space.contains(where: \.isNewline) }
    }
    private struct Lost: Error {}

    private var list: [Token] = [], at = 0, found = false, tail = "", depth = 0

    /// Words that no value can begin with (what comes after them can), and ones with a bracket that isn't a value.
    private static let steps: Set<String> = ["return", "case", "throw", "else", "do", "in", "of", "instanceof", "var", "let", "const", "default", "break", "continue", "function", "try", "finally"]
    private static let heads: Set<String> = ["if", "while", "for", "switch", "catch", "with"]
    private static let prefixes: Set<String> = ["+", "-", "!", "~", "++", "--", "typeof", "void", "delete", "new"]
    /// Signs that go on with an expression.
    private static let joints: Set<String> = ["=", "=>", "?", ":", "==", "!=", "===", "!==", "<", ">", "<=", ">=", "&&", "||", "??", "&", "|", "^", "<<", ">>", ">>>", "in", "instanceof"]
    private static let changes: [String: String] = ["+=": "__plus", "-=": "__minus", "*=": "__times", "/=": "__over"]
    private static let strange: Set<String> = ["class", "async", "await", "yield", "import", "export"]
    private static let signs = [">>>=", "...", "===", "!==", "**=", "<<=", ">>=", ">>>", "&&=", "||=", "??=", "=>", "==", "!=", "<=", ">=", "&&", "||", "??", "?.", "++", "--", "+=", "-=", "*=", "/=", "%=",
                                "&=", "|=", "^=", "<<", ">>", "**"].map(Array.init)

    // MARK: Words

    private init?(_ code: String) {
        let c = Array(code)
        var i = 0, space = ""
        func isWord(_ x: Character) -> Bool { x.isLetter || x.isNumber || x == "_" || x == "$" }
        while i < c.count {
            let from = i, ch = c[i], next = i + 1 < c.count ? c[i + 1] : " "
            var kind = Kind.sign
            if ch.isWhitespace { space.append(ch); i += 1; continue }
            if ch == "/" && next == "/" { while i < c.count, !c[i].isNewline { i += 1 }; space += String(c[from..<i]); continue }
            if ch == "/" && next == "*" {
                i += 2
                while i + 1 < c.count, !(c[i] == "*" && c[i + 1] == "/") { i += 1 }
                i = min(c.count, i + 2)
                space += String(c[from..<i])
                continue
            }
            if ch.isNumber || (ch == "." && next.isNumber) {
                kind = .number
                let hex = ch == "0" && "xXbBoO".contains(next)
                while i < c.count, isWord(c[i]) || c[i] == "." || (!hex && "+-".contains(c[i]) && "eE".contains(c[i - 1])) { i += 1 }
            } else if isWord(ch) {
                kind = .word
                while i < c.count, isWord(c[i]) { i += 1 }
            } else if "\"'`".contains(ch) {
                kind = .text
                i += 1
                while i < c.count, c[i] != ch {
                    // Values inside a text would need the same again.
                    if ch == "`", c[i] == "$", i + 1 < c.count, c[i + 1] == "{" { return nil }
                    i += c[i] == "\\" ? 2 : 1
                }
                i += 1
            } else if ch == "/", list.last.map({ $0.kind == .sign ? ![")", "]", "}"].contains($0.text) : ($0.kind == .word && (ListMath.steps.contains($0.text) || ListMath.prefixes.contains($0.text))) }) ?? true {
                // A pattern: /[a-z]+/g
                kind = .text
                i += 1
                var set = false
                while i < c.count, set || c[i] != "/" { if c[i] == "[" { set = true } else if c[i] == "]" { set = false }; i += c[i] == "\\" ? 2 : 1 }
                i += 1
                while i < c.count, c[i].isLetter { i += 1 }
            } else {
                let long = ListMath.signs.first { s in i + s.count <= c.count && s.elementsEqual(c[i..<(i + s.count)]) } ?? [ch]
                // a?.5:1 is a choice, not a?.b
                i += long == ["?", "."] && i + 2 < c.count && c[i + 2].isNumber ? 1 : long.count
            }
            guard i <= c.count else { return nil }
            let t = String(c[from..<i])
            if kind == .word, ListMath.strange.contains(t) { return nil }
            list.append(Token(kind: kind, text: t, space: space))
            space = ""
        }
        tail = space
    }

    // MARK: Following the code

    private var next: Token? { at < list.count ? list[at] : nil }
    private func isNext(_ s: String) -> Bool { next.map { $0.kind != .text && $0.text == s } ?? false }
    private mutating func take() -> String { at += 1; return list[at - 1].space + list[at - 1].text }

    /// All up to the bracket that closes this part, or to the end.
    private mutating func rest() throws -> String {
        var out = ""
        while let t = next, !(t.kind == .sign && [")", "]", "}"].contains(t.text)) {
            if t.kind == .word, ListMath.heads.contains(t.text) {
                out += take()
                if isNext("(") { out += try inside(")") }
            } else if t.kind == .sign, t.text == "{" { out += try inside("}") } else if starts(t) { out += try change() } else { out += take() }
        }
        return out
    }

    private mutating func inside(_ end: String) throws -> String {
        depth += 1; defer { depth -= 1 }
        guard depth < 120 else { throw Lost() }
        var out = take()
        out += try rest()
        guard isNext(end) else { throw Lost() }
        out += take()
        return out
    }

    private func starts(_ t: Token) -> Bool {
        switch t.kind {
        case .number, .text: return true
        case .word: return !ListMath.steps.contains(t.text)
        case .sign: return ["(", "["].contains(t.text) || ListMath.prefixes.contains(t.text)
        }
    }

    /// A sum, or a name that is changed by one: a += b becomes a = __plus(a, b).
    private mutating func change() throws -> String {
        let from = at, left = try sum()
        guard at == from + 1, list[from].kind == .word, let t = next, let f = ListMath.changes[t.text] else { return left }
        at += 1
        let right = try whole()
        found = true
        return "\(left)\(t.space) = \(f)(\(list[from].text),\(right))"
    }

    /// Up to the next comma, semicolon or bracket, or to where a new line begins something new.
    private mutating func whole() throws -> String {
        var out = try change()
        while let t = next, t.kind != .text, ListMath.joints.contains(t.text) {
            out += take()
            if isNext("{") { out += try inside("}") } else { out += try change() }
        }
        return out
    }

    private mutating func sum() throws -> String { try row(["+": "__plus", "-": "__minus"]) { try $0.product() } }
    private mutating func product() throws -> String { try row(["*": "__times", "/": "__over", "%": "__rest"]) { try $0.operand() } }

    private mutating func row(_ signs: [String: String], _ part: (inout ListMath) throws -> String) throws -> String {
        guard at < list.count else { throw Lost() }
        let lead = list[at].space
        list[at].space = ""
        var out = try part(&self), changed = false
        while let t = next, t.kind == .sign, let f = signs[t.text] {
            at += 1
            let right = try part(&self)
            // A blank first: the word before it may be right in front.
            out = " \(f)(\(out)\(t.space),\(right))"
            changed = true
        }
        if changed { found = true }
        return lead + out
    }

    /// One value with everything that belongs to it: -a.b(c)[d]
    private mutating func operand() throws -> String {
        // (Each level takes room on the stack, and there is no end to the brackets and signs somebody can write.)
        depth += 1; defer { depth -= 1 }
        guard depth < 120, let t = next, starts(t) else { throw Lost() }
        if ListMath.prefixes.contains(t.text), t.kind != .text {
            let sign = take(), of = next, x = try operand()
            guard t.text == "-", of?.kind != .number else { return sign + x }
            found = true
            return "\(t.space) __times(\(x), -1)"
        }
        var out = t.kind == .sign ? try inside(t.text == "(" ? ")" : "]") : take()
        while let n = next, n.kind != .number, n.kind != .word {
            if n.kind == .text { guard n.text.hasPrefix("`") else { break }; out += take() }
            else if n.text == "." || n.text == "?." { out += take(); if next?.kind == .word { out += take() } else if n.text == "." { throw Lost() } }
            else if n.text == "(" || n.text == "[" { out += try inside(n.text == "(" ? ")" : "]") }
            else if n.text == "++" || n.text == "--", !n.isOnNewLine { out += take(); break } // a bracket after it begins something new
            else { break }
        }
        if isNext("**") { out += take(); out += try operand() }
        return out
    }
}
