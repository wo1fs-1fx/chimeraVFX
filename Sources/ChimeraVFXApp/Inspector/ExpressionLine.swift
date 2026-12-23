import AppKit
import SwiftUI
import VFXCore

/// The expression of a setting: code that works its value out, with what it gives right now beside it, or below when the code needs the room.
struct ExpressionLine: View {
    let desk: Desk
    let columns: Columns
    let spec: ParamSpec
    let r: Reading
    @State private var draft: String?
    @State private var typing = false
    /// The pointer is on the button with the useful ones.
    @State private var choosing = false
    @State private var handle = TextBox.Handle()
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let code = draft ?? r.code ?? "", outcome = desk.outcome(of: code, r.ref, spec)
        let result = (try? outcome?.get()).map { "= " + spec.brief($0) }, beside = result.map { fits(code, $0) } ?? true
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 0) {
                TextBox(text: code, prompt: spec.sampleCode, code: true, inset: NSSize(width: 7, height: 4), handle: handle, focus: { typing = $0 }) { s, done in
                    draft = done ? nil : s
                    guard done else { return }
                    // Left empty, it goes away. Not under a click on its own button, though.
                    if s.isEmpty, !choosing { desk.expressions.remove(r.ref) }
                    if s != r.code ?? "" { desk.model.setExpression(r.ref, s) }
                }
                if let result, beside { answer(result).fixedSize().padding(.top, 4).padding(.trailing, 5) }
                MenuButton("function", "Useful expressions", size: 20, glyph: 11) {
                    desk.recipes(r.ref, spec) + (r.code == nil ? [] : [.line, .act("Turn into Keyframes", enabled: r.problem == nil) { desk.expressions.remove(r.ref); desk.model.bake(r.ref) }])
                }.onHover { choosing = $0 }.padding(.top, 1)
            }
            .environment(\.controlName, "Expression of \(spec.name)")
            .padding(.trailing, 2)
            .well(typing, radius: 5)
            .opacity(enabled ? 1 : 0.55)
            if let result, !beside { answer(result) }
            if case .failure(let e) = outcome {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 8.5))
                    Text(e.text.typeset).font(Theme.font(10.5, 480).ui).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.bad.ui).textSelection(.enabled)
            } else if typing {
                Text("Return uses it, Escape gives up, ⌥Return starts a new line").font(Theme.font(10, 450).ui).foregroundStyle(Theme.text3.ui)
            }
        }
        .frame(width: columns.full, alignment: .leading)
        .padding(.leading, Columns.start).padding(.top, 1).padding(.bottom, 5)
        .onAppear { if r.code == nil { DispatchQueue.main.async { handle.focus() } } }
    }

    private func answer(_ s: String) -> some View {
        Text(s).font(Theme.digits(10.5, .medium).ui).foregroundStyle(Theme.accentBright.ui).lineLimit(1).help("What it gives at the playhead")
    }
    private func fits(_ code: String, _ result: String) -> Bool {
        func width(_ s: String, _ f: NSFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
        return code.utf8.count < 200 && width(code, TextBox.mono) + width(result, Theme.digits(10.5, .medium)) < columns.full - 40
    }
}

extension ParamSpec {
    /// By how much a movement that is noticed, and not wild, changes it.
    var stir: Int { let wide = (slider ?? range).map { $0.upperBound - $0.lowerBound } ?? 100; return [1, 2, 5, 10, 20, 30, 50].last { Double($0) <= max(1, wide / 6) } ?? 1 }
    /// What an expression for it can look like.
    var sampleCode: String {
        switch kind {
        case .number, .angle, .point: return "wiggle(2, \(stir))"
        case .text: return "Math.round(time * 10)"
        default: return "value"
        }
    }

    /// A value in few letters, for beside an expression.
    func brief(_ v: Value) -> String {
        func n(_ d: Double) -> String { Calc.text(d, digits: digits) }
        switch kind {
        case .point: return "\(n(v.point.x)), \(n(v.point.y))"
        case .number, .angle: return n(v.number) + (unit.rawValue.first?.isLetter ?? false ? " " : "") + unit.rawValue
        case .text: return "“\(v.text.prefix(12))”"
        default: return describe(v)
        }
    }
}

extension Desk {
    struct Trouble: Error { let text: String }

    /// Shows the expression of a setting that was asked for elsewhere, with the part it is in.
    func open(expression r: PropRef) {
        model.panels.expression = nil
        switch r.owner {
        case .clip: if let k = clip?.kind { fold((Part.of(k).first { $0.settings(k).contains { $0.id == r.id } } ?? .time).rawValue, true) }
        case .effect(let e): fold(Part.effects.rawValue, true); folded.remove(e)
        case .mask(let m): fold(Part.masks.rawValue, true); pick(mask: m)
        case .transitionIn, .transitionOut: break
        }
        expressions.insert(r)
    }

    /// What an expression gives at the playhead, or what is wrong with it. nil while there is none.
    func outcome(of code: String, _ r: PropRef, _ s: ParamSpec) -> Result<Value, Trouble>? {
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let k = clip, let project = model.project else { return nil }
        var p = k.prop(r)
        p.expression = code
        // What follows it sees what is being typed, too: a circle shows before it is used.
        var tried = project
        if k.stored(r)?.expression != code { tried.edit(model.comp.id) { c in if let i = c.index(k.id) { c.clips[i].store(r, p) } } }
        // One of its own, so that a half-typed expression leaves no errors behind.
        let sound = model.mixer, e = Evaluator(project: tried, comp: tried.comp(model.comp.id) ?? model.comp, sound: { sound.loudness(project, comp: $0, at: $1) }), key = k.key(r)
        let v = e.value(p, s, clip: k, at: model.localTime(k), key: key)
        if let m = e.errors[key] { return .failure(Trouble(text: Trouble.words(m))) }
        return .success(v)
    }

    /// Expressions people use most, ready to choose. Each one starts from the value that is there.
    func recipes(_ r: PropRef, _ s: ParamSpec) -> [Menus.Item] {
        guard let k = clip else { return [] }
        let keys = k.prop(r).keys.count, size = s.stir
        let pair = s.kind == .point, number = s.kind == .number || s.kind == .angle
        func use(_ title: String, _ code: String, enabled: Bool = true) -> Menus.Item { .act(title, enabled: enabled) { [model] in self.expressions.insert(r); model.setExpression(r, code) } }
        guard pair || number else { return (s.kind == .text ? counters(k.prop(r).value.text, use) : [use("Keep the Value", "value")]) + controls(s) { use($0, $1) } }
        let more = keys > 1, last = "key(numKeys).time"
        // What a movement adds: to a number as it is, to a place in one direction.
        let place = pair && !s.isLinked
        func across(_ x: String) -> String { place ? "value + [\(x), 0]" : "value + \(x)" }
        func up(_ x: String) -> String { place ? "value - [0, \(x)]" : "value + \(x)" }
        let chance = "random(-\(size), \(size))"
        var out: [Menus.Item] = r == PropRef(k.id, "reveal") ? [.act("One Word on Every Beat", enabled: AppModel.words(k) > 1) { [model] in model.wordsOnBeats(k.id) }, .line] : []
        if r == PropRef(k.id, "rotation") { out += [.act("Turn Along Its Path", enabled: k.props["position"]?.isAnimated ?? false) { [model] in self.expressions.insert(r); model.setExpression(r, AppModel.alongPath) }, .line] }
        out.append(.title("Moving by Itself"))
        out.append(use("Wiggle", "wiggle(2, \(size))"))
        out.append(use("Swing", across("Math.sin(time * 4) * \(size)")))
        out.append(use("Steady Motion", across("time * \(size)")))
        out.append(use("Another Value Every Half Second", "seedRandom(Math.floor(time * 2), true);\nvalue + \(place ? "[\(chance), \(chance)]" : chance)"))
        out.append(.title("After the Last Keyframe"))
        out.append(use("Loop", "loopOut(\"cycle\")", enabled: more))
        out.append(use("Loop Back and Forth", "loopOut(\"pingpong\")", enabled: more))
        out.append(use("Loop and Keep Adding", "loopOut(\"offset\")", enabled: more))
        out.append(use("Carry On at the Same Speed", "loopOut(\"continue\")", enabled: more))
        // The speed it arrives with becomes a wobble that dies away.
        out.append(use("Bounce", "var t = time - \(last);\nt > 0 ? value + velocityAtTime(\(last) - 0.01) * Math.sin(t * 18) * Math.exp(-t * 5) / 18 : value", enabled: more))
        out.append(.title("With the Sound"))
        out.append(use("Follow the Loudness", up("audio() * \(size * 2)")))
        out.append(use("Jump on Every Beat Marker", up("beat() * \(size)")))
        out += controls(s) { use($0, $1) }
        guard r.owner == .clip else { return out }
        let others = model.comp.clips.filter { $0.id != k.id && $0.spec(r.id) != nil }.sorted { ($0.lane, $0.start) > ($1.lane, $1.start) }, called = codeNames()
        out.append(.title("With Another Clip"))
        out.append(.more("Follow the \(s.name) of", others.prefix(40).map { o in use(o.name.isEmpty ? o.id : o.name, "thisComp.layer(\"\(called(o))\").\(r.id)") }))
        return out
    }

    /// What clips are called in expressions: by their names where that is clear, else by their ids.
    private func codeNames() -> (Clip) -> String {
        let all = Dictionary(grouping: model.comp.clips, by: \.name)
        return { !$0.name.isEmpty && !$0.name.contains("\"") && all[$0.name]?.count == 1 ? $0.name : $0.id }
    }

    /// The settings of effects that are only there for expressions, as far as they fit.
    private func controls(_ s: ParamSpec, _ use: (String, String) -> Menus.Item) -> [Menus.Item] {
        let called = codeNames()
        var out: [Menus.Item] = []
        for c in model.comp.clips {
            let own = c.id == clip?.id, held = c.effects.filter { EffectRegistry.shared[$0.type]?.onlyHolds ?? false }
            for (i, e) in held.enumerated() {
                guard let d = EffectRegistry.shared[e.type] else { continue }
                let name = d.name + (i > 0 ? " \(i + 1)" : "")
                for p in d.params where p.kind == s.kind || [p.kind, s.kind].allSatisfy({ $0 == .number || $0 == .angle }) {
                    out.append(use((own ? "" : (c.name.isEmpty ? c.id : c.name) + ": ") + name + ", " + p.name, (own ? "" : "thisComp.layer(\"\(called(c))\").") + "effect(\"\(name)\")(\"\(p.name)\")"))
                }
            }
        }
        return out.isEmpty ? [] : [.title("From Controls")] + out.prefix(40)
    }

    /// Numbers that run, in a text: up to the first number it has, with the words around it left as they are.
    private func counters(_ text: String, _ use: (String, String, Bool) -> Menus.Item) -> [Menus.Item] {
        let found = text.range(of: "[0-9][0-9,]*(\\.[0-9]+)?", options: .regularExpression), word = found.map { String(text[$0]) } ?? "100"
        func quoted(_ s: Substring) -> String { (try? JSONEncoder().encode(String(s))).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\"" }
        let goal = word.replacingOccurrences(of: ",", with: ""), digits = goal.split(separator: ".").dropFirst().first?.count ?? 0
        func run(_ a: String, _ b: String) -> String {
            let n = "ease(time, 0, 2, \(a), \(b))", s = digits > 0 ? "\(n).toFixed(\(digits))" : "Math.round(\(n))" + (word.contains(",") ? ".toLocaleString(\"en-US\")" : "")
            guard let f = found else { return s }
            return [text[..<f.lowerBound], nil, text[f.upperBound...]].compactMap { p in p.map { $0.isEmpty ? "" : quoted($0) } ?? s }.filter { !$0.isEmpty }.joined(separator: " + ")
        }
        return [.title("Numbers That Run"), use("Count Up to \(word)", run("0", goal), true), use("Count Down from \(word)", run(goal, "0"), true),
                use("Minutes and Seconds", "var s = Math.floor(time);\nMath.floor(s / 60) + \":\" + String(s % 60).padStart(2, \"0\")", true)]
    }
}

extension Desk.Trouble {
    private static let known = ["time", "value", "numKeys", "index", "inPoint", "outPoint", "thisComp", "thisLayer", "thisProperty", "transform", "wiggle", "loopOut", "loopIn", "valueAtTime", "velocityAtTime", "speedAtTime", "key", "nearestKey", "linear",
                                "ease", "easeIn", "easeOut", "clamp", "random", "seedRandom", "noise", "audio", "sinceBeat", "beat", "beats", "add", "sub", "mul", "div", "length", "timeToFrames", "framesToTime",
                                "degreesToRadians", "radiansToDegrees", "mix", "Math", "posterizeTime", "pathAngle", "position", "anchorPoint", "scale", "rotation", "opacity", "text", "timeRemap", "name", "active", "velocity", "speed", "effect", "parent", "hasParent", "marker", "comp",
                                "toComp", "fromComp", "toWorld", "fromWorld", "lookAt", "loopOutDuration", "loopInDuration", "smooth", "temporalWiggle", "gaussRandom", "audioLevel", "normalize", "dot", "cross", "rgbToHsl", "hslToRgb", "hexToRgb", "timeToTimecode", "timeToCurrentFormat"]
    private static let math = ["sin", "cos", "tan", "asin", "acos", "atan", "atan2", "abs", "floor", "ceil", "round", "min", "max", "pow", "sqrt", "exp", "log", "sign", "PI"]

    /// The word that was probably meant.
    private static func nearest(_ w: String) -> String? {
        let low = w.lowercased(), most = max(1, w.count / 3)
        var best: (word: String, far: Int)?
        for k in known {
            let d = Slug.distance(k.lowercased(), low)
            if d <= most, d < best?.far ?? .max { best = (k, d) }
        }
        return best?.word
    }

    /// JavaScript's complaints in plain words.
    static func words(_ m: String) -> String {
        func quoted(after s: String) -> String? { m.range(of: s).map { m[$0.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " .'\"")) } }
        if let w = quoted(after: "find variable:") {
            if let m = math.first(where: { $0.lowercased() == w.lowercased() }) { return "“\(w)” is written “Math.\(m)” here" }
            let guess = nearest(w).map { ". Did you mean “\($0)”?" } ?? ""
            return "“\(w)” isn’t a word expressions know\(guess)"
        }
        if m.contains("Unexpected end") || m.contains("Unexpected EOF") { return "It isn’t finished: a bracket, a quote or a value is missing at the end" }
        if m.contains("SyntaxError") {
            let near = quoted(after: "Unexpected token").map { " near “\($0)”" } ?? (quoted(after: "Unexpected identifier").map { " near “\($0)”" } ?? "")
            return "It can’t be read: something is missing or too much\(near)"
        }
        if m.contains("is not a function") {
            let w = m.replacingOccurrences(of: "TypeError: ", with: "").split(separator: " ").first.map(String.init) ?? "That"
            return "“\(w)” can’t be used with brackets like a function"
        }
        if let code = quoted(after: "is not an object (evaluating") { return "In “\(code.trimmingCharacters(in: CharacterSet(charactersIn: "')")))”, what stands before the last dot doesn’t exist" }
        if m.contains("gave no value") { return "It gives no value. The last line has to be the result" }
        if m.contains("isn't a number") { return "The result isn’t a number (a division by zero, perhaps)" }
        if m.contains("empty list") { return "It gives an empty list" }
        let rest = m.replacingOccurrences(of: "TypeError: ", with: "").replacingOccurrences(of: "RangeError: ", with: "")
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }
}

/// The same short descriptions as `Menus` takes, for SwiftUI's right-click menus.
struct MenuItems: View {
    /// Asked only when the menu opens.
    let items: () -> [Menus.Item]
    init(_ i: @escaping () -> [Menus.Item]) { items = i }
    var body: some View {
        let items = items()
        ForEach(items.indices, id: \.self) { i in
            let it = items[i]
            // (Not a Section: next to another one it has two lines.)
            if it.line { Divider() } else if it.label { if i > 0, !items[i - 1].line { Divider() }; Text(it.title) } else if let inside = it.inside { Menu(it.title) { MenuItems { inside } }.disabled(!it.enabled) } else if it.on { Toggle(it.title, isOn: .constant(true)).disabled(!it.enabled) } else { Button(it.title) { it.run?() }.disabled(!it.enabled) }
        }
    }
}

extension Desk {
    static let valueType = NSPasteboard.PasteboardType("engineering.chimera.vfx.value")

    func menu(_ r: Reading, _ s: ParamSpec) -> [Menus.Item] {
        let ref = r.ref, here = r.mark == .here
        var out: [Menus.Item] = [.act("Reset", enabled: r.changed) { self.model.reset([ref], "Reset \(s.name)") }, .line,
                                 .act("Copy Value") { self.copyValue(r.value, s) }, .act("Paste Value", enabled: pasted(s) != nil) { if let v = self.pasted(s) { self.set(ref, v) } }]
        if r.mark != .fixed {
            out += [.line, .act(here ? "Remove Keyframe" : "Add Keyframe") { self.model.toggleKey(ref) }]
            if model.canPasteKeys(on: ref) { out.append(.act("Paste Keyframes") { self.model.pasteKeys(on: ref) }) }
            if here || r.mark == .elsewhere {
                out += [.act("Remove All Keyframes") { self.model.toggleAnimation(ref) }, .act("Select Its Keyframes") { self.selectKeys(ref) }, .act("Show in Curve Editor") { self.showCurves([ref]) }]
                // As in After Effects: x and y each with an ease of their own, instead of one along the path.
                if s.isPosition, let k = clip, others.isEmpty { let split = k.prop(ref).split; out.append(.act(split ? "Join X and Y" : "Separate X and Y") { self.model.separate(ref, !split) }) }
            }
            if others.isEmpty, model.canFollow(ref, s) { out += [.line, .act("Follow Something in the Video…") { self.model.openFollowing(ref, s) }] }
            if r.code == nil { out += [.line, .more("Expression", [.act("Write One") { self.toggleExpression(ref) }] + recipes(ref, s))] } else {
                out += [.line, .act(expressions.contains(ref) ? "Hide Expression" : "Edit Expression") { self.toggleExpression(ref) }]
                out += [.act("Turn into Keyframes", enabled: r.problem == nil) { self.expressions.remove(ref); self.model.bake(ref) }, .act("Remove Expression") { self.expressions.remove(ref); self.model.setExpression(ref, nil) }]
            }
        }
        return out + [.line, .act("Copy for Agents") { self.copyForAgents(r, s) }]
    }

    private func copyValue(_ v: Value, _ s: ParamSpec) {
        let b = AppModel.clipboard
        b.clearContents()
        b.setString(s.describe(v), forType: .string)
        if let d = try? JSONEncoder().encode([v]) { b.setData(d, forType: Desk.valueType) }
    }

    /// The value on the clipboard, made right for a setting: ours, or text somebody typed elsewhere.
    private func pasted(_ s: ParamSpec) -> Value? {
        let b = AppModel.clipboard
        if let d = b.data(forType: Desk.valueType), let v = try? JSONDecoder().decode([Value].self, from: d).first { return s.coerce(v) }
        return b.string(forType: .string).flatMap { s.coerce(.text($0)) }
    }

    func selectKeys(_ r: PropRef) {
        guard let k = clip else { return }
        model.timeline.opened.insert(k.id)
        model.keys = Set(k.prop(r).keys.map { KeyRef(r, $0.t) })
    }

    func showCurves(_ list: Set<PropRef>) {
        model.timeline.curves = list
        model.panels.showCurves = true
    }

    /// One line that tells an agent exactly which setting is meant: names for people, ids for commands.
    private func copyForAgents(_ r: Reading, _ s: ParamSpec) {
        guard let k = clip, let p = model.project else { return }
        var t = "In chimeraVFX project \"\(p.id)\""
        if model.compID != p.main { t += ", composition \"\(model.compID)\"" }
        t += ": clip \"\(k.id)\""
        if !k.name.isEmpty { t += " (\(k.name))" }
        switch r.ref.owner {
        case .clip: break
        case .effect(let e): t += ", effect \"\(e)\" (\(k.effect(e).flatMap { EffectRegistry.shared[$0.type]?.name } ?? "unknown"))"
        case .mask(let m): t += ", mask \"\(m)\" (\(k.mask(m)?.name ?? "Mask"))"
        case .transitionIn: t += ", its transition at the start"
        case .transitionOut: t += ", its transition at the end"
        }
        t += ", setting \"\(s.id)\" (\(s.name)) is \(s.describe(r.value))"
        if let c = r.code { t += " by the expression: \(c)" }
        let keys = k.prop(r.ref).keys
        if !keys.isEmpty {
            t += "; keyframes " + keys.prefix(12).map { "\($0.t.short) s: \(s.describe($0.v))" }.joined(separator: ", ") + (keys.count > 12 ? " and \(keys.count - 12) more" : "")
        }
        let b = AppModel.clipboard
        b.clearContents()
        b.setString(t, forType: .string)
        model.say("Copied. Paste it to an agent and say what to change.")
    }
}
