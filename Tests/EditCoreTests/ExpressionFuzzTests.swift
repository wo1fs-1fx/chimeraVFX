@testable import EditCore
import Foundation
import Testing

/// Random expressions, the same ones every time. `RV_FUZZ=50` tries fifty times as many.
@Suite struct ExpressionFuzzTests {
    static let more = Int(ProcessInfo.processInfo.environment["RV_FUZZ"] ?? "") ?? 1

    struct Dice: RandomNumberGenerator {
        var s: UInt64
        init(_ s: Int) { self.s = UInt64(s) &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s &* 0x2545_F491_4F6C_DD1D }
        mutating func pick<T>(_ list: [T]) -> T { list[Int(next() % UInt64(list.count))] }
        mutating func upTo(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func chance(_ p: Double) -> Bool { Double(next() % 10_000) < p * 10_000 }
    }

    /// Writes JavaScript that calculates with numbers, with most of what the language has.
    struct Writer {
        var dice: Dice
        var names: [String] = ["value", "time"]

        /// Blanks, line ends and comments where the language doesn't mind them.
        mutating func gap() -> String { dice.pick(["", "", " ", " ", " ", "\n", " /* a - b */ ", " // it's + fine\n", "\t"]) }

        mutating func value(_ depth: Int) -> String {
            if depth <= 0 || dice.chance(0.25) { return dice.pick([dice.pick(names), dice.pick(names), "3", "0.5", "7", ".25", "1e1", "0x1F", "2.", "11"]) }
            let d = depth - 1
            func a(_ w: inout Writer) -> String { w.value(d) }
            switch dice.upTo(26) {
            case 0...5: return a(&self) + gap() + dice.pick(["+", "-", "*", "/"]) + " " + gap() + a(&self)
            case 6: return "(" + gap() + a(&self) + gap() + ")"
            case 7: return "(" + a(&self) + ") - -" + dice.pick(names)
            case 8: return "-(" + a(&self) + ")"
            case 9: return "(" + a(&self) + " > " + a(&self) + " ? " + a(&self) + gap() + ":" + gap() + a(&self) + ")"
            case 10: return "Math." + dice.pick(["max", "min"]) + "(" + a(&self) + "," + gap() + a(&self) + ")"
            case 11: return "(x => x" + gap() + "* 2 - " + a(&self) + ")(" + a(&self) + ")"
            case 12: return "(function (x, y) { return" + dice.pick([" ", " -"]) + "x" + gap() + "- y / 2 })(" + a(&self) + ", " + a(&self) + ")"
            case 13: return "({a: " + a(&self) + ", 'b-c': " + a(&self) + "})" + dice.pick([".a", "['b-c']"])
            case 14: return "[" + a(&self) + ", " + a(&self) + "]" + dice.pick(["[0]", "[1]", "[3 - 2]", ".length", ".map(x => x + 1)[0]", ".reduce(function (a, b) { return a - b })"])
            case 15: return "('a-b+c/d' + " + dice.pick(names) + ").length"
            case 16: return "Number('12-a/3'.replace(/[a-z/]+/g, '').split('-')[1])" + dice.pick([" / 2", " + 1", ""])
            case 17: return "(" + a(&self) + ") ** 2" + dice.pick(["", " / 3"])
            case 18: return "(" + a(&self) + ") % 7"
            case 19: return "(typeof " + dice.pick(names) + " === 'number' ? " + a(&self) + " : 1 - 2)"
            case 20: return "(" + a(&self) + dice.pick([" | 0", " & 255", " ^ 3", " >> 1", " << 2"]) + ")"
            case 21: return "`it's - ${'x'}`.length".replacingOccurrences(of: "${'x'}", with: dice.pick(["x", "+ 'y' -"]))
            case 22: return "new Date(" + String(dice.upTo(900)) + ").getTime() / 100"
            case 23: return "+" + dice.pick(names) + " - (0, " + a(&self) + ")"
            case 24: return "!" + dice.pick(names) + " + " + a(&self)
            default: return "Math.abs(" + a(&self) + ")" + gap() + "- " + a(&self)
            }
        }

        mutating func line(_ depth: Int) -> String {
            let old = names.filter { $0 != "value" && $0 != "time" }, end = dice.pick([";", ";", ";\n", "\n", " // so - so\n"])
            guard depth > 0, let n = old.isEmpty ? nil : dice.pick(old) else { return declared() + end }
            switch dice.upTo(16) {
            case 0, 1: return declared() + end
            case 2...5: return "\(n)\(gap())\(dice.pick(["+=", "-=", "*=", "/=", "="]))\(gap())" + value(2) + end
            case 6: return n + dice.pick(["++", "--"]) + end
            case 7: return "if (\(value(1)) > \(value(1)))" + gap() + "{ " + line(depth - 1) + "}" + dice.pick([" else { \(n) -= 1 }", " else \(n) = -\(n);", ""]) + "\n"
            case 8: return "for (var i\(names.count) = 0; i\(names.count) < 3; i\(names.count)++) { " + line(depth - 1) + "}\n"
            case 9: return "if (\(n) > 2) \(n) = \(n) - 2" + end
            case 10: return "\(n) = \(n) > 1 ? \(n) - 1 : -\(n)" + end
            case 11: return "switch (\(n) > 0) { case true: \(n) += 2; break; default: \(n) = 1 - \(n) }\n"
            case 12: return "do { \(n) = Math.abs(\(n)) / 2 } while (\(n) > 5)\n"
            case 13: return "\(n) += 1, \(n) *= 2" + end
            case 14: return "var o = {a: \(n), b: [1, 2]}; o.a += 2; o.b[1] -= \(n); \(n) = o.a - o.b[1];\n"
            default: return "\(n) -= function (x) { return x - 1 }(\(n))" + end
            }
        }
        mutating func declared() -> String {
            let v = value(2), n = "a\(names.count)"
            names.append(n)
            return dice.pick(["var ", "let ", ""]) + "\(n)\(gap())= " + v
        }
        mutating func program() -> String {
            var s = ""
            for _ in 0..<dice.upTo(5) { s += line(2) }
            return s + value(3)
        }
    }

    private func ask(_ code: String, _ spec: ParamSpec, _ v: Value, at t: Double = 1.25) -> (Value, String?) {
        let c = Clip(id: "c", kind: .solid, name: "C", duration: 9), e = Evaluator(project: Project(id: "p", name: "P"), comp: Comp(id: "main", name: "Main"))
        return (e.value(Prop(v, expression: code), spec, clip: c, at: t, key: "k"), e.errors["k"])
    }

    /// Where + - * / are replaced by functions that know lists, numbers still come out as JavaScript calculates them.
    @Test func numbersStayNumbers() {
        var w = Writer(dice: Dice(1)), worked = 0
        for _ in 0..<(400 * ExpressionFuzzTests.more) {
            w.names = ["value", "time"]
            let code = w.program(), plain = "JSON.stringify([eval(" + String(data: try! JSONEncoder().encode([code]), encoding: .utf8)!.dropFirst().dropLast() + ")])"
            let changed = ListMath.rewrite(code) ?? code, other = "JSON.stringify([eval(" + String(data: try! JSONEncoder().encode([changed]), encoding: .utf8)!.dropFirst().dropLast() + ")])"
            let a = ask(plain, ClipProps.text[0], "")
            if a.1?.contains("SyntaxError") ?? false { continue } // then it runs as it was written, to say so
            // (Written so, because expressions of people can't use our own names.)
            let b = ask(other.replacingOccurrences(of: "__", with: "\\u005f_"), ClipProps.text[0], "")
            #expect(a.0 == b.0, "\(code)\nbecame\n\(changed)\n\(a) \(b)")
            if a.0 != b.0 { return }
            if a.1 == nil { worked += 1 }
        }
        #expect(worked > 250 * ExpressionFuzzTests.more, "only \(worked) are proper code")
    }

    /// A calculation with lists, and what it has to give.
    private func lists(_ d: inout Dice, _ depth: Int) -> (code: String, value: [Double]) {
        func number(_ d: inout Dice) -> (String, Double) {
            let n = Double(d.upTo(40)) / 4 + 0.25
            switch d.upTo(4) {
            case 0: let l = lists(&d, depth - 2), i = d.upTo(2); return ("(\(l.code))[\(i)]", l.value[i])
            case 1: return ("time", 1.25)
            case 2: return ("(\(n) - value[1])", n - 20)
            default: return ("\(n)", n)
            }
        }
        guard depth > 0 else { return d.pick([("value", [10, 20]), ("[3, -4]", [3, -4]), ("thisComp.layer('B').position", [7, 0.5]), ("[time, 2]", [1.25, 2]), ("velocityAtTime(0)", [0, 0])]) }
        let a = lists(&d, depth - 1), s = d.pick(["", " ", "\n"])
        switch d.upTo(8) {
        case 0, 1: let b = lists(&d, depth - 1); return ("\(a.code)\(s)+\(s)\(b.code)", [a.value[0] + b.value[0], a.value[1] + b.value[1]])
        case 2, 3: let b = lists(&d, depth - 1); return ("\(a.code)\(s)- (\(b.code))", [a.value[0] - b.value[0], a.value[1] - b.value[1]])
        case 4: let k = number(&d); return ("(\(a.code))\(s)*\(s)\(k.0)", a.value.map { $0 * k.1 })
        case 5: let k = number(&d); return ("\(k.0)\(s)* (\(a.code))", a.value.map { $0 * k.1 })
        case 6: let k = number(&d); return k.1 == 0 ? a : ("(\(a.code))\(s)/ \(k.0)", a.value.map { $0 / k.1 })
        default: return ("-(\(a.code))", a.value.map { -$0 })
        }
    }

    /// + - * / on lists give what After Effects gives, as far as a position goes.
    @Test func listsCalculate() {
        var d = Dice(2), p = Project(id: "p", name: "P")
        var a = Clip(id: "a", kind: .solid, name: "A", duration: 9), b = Clip(id: "b", kind: .solid, name: "B", duration: 9)
        b.props["position"] = Prop(.point(Vec2(7, 0.5)))
        for _ in 0..<(400 * ExpressionFuzzTests.more) {
            let x = lists(&d, 1 + d.upTo(4)), code = d.pick([x.code, "var p = \(x.code); p", "p = [0, 0]; p += \(x.code); p", "var p = [1, 1]\np -= \(x.code);\n-p + [1, 1]", "(function (q) { return q })(\(x.code))"])
            a.props["position"] = Prop(.point(Vec2(10, 20)), expression: code)
            p.comps[0].clips = [a, b]
            let e = Evaluator(project: p, comp: p.mainComp), v = e.value(a, "position", at: 1.25).point, size = max(1, abs(x.value[0]), abs(x.value[1]))
            let far = a.spec("position")?.range ?? -1e5...1e5, want = x.value.map { $0.clamped(far.lowerBound, far.upperBound) }
            #expect(e.errors.isEmpty && abs(v.x - want[0]) < 1e-9 * size && abs(v.y - want[1]) < 1e-9 * size, "\(code) gave \(v), not \(want) \(e.errors)")
        }
    }
}
