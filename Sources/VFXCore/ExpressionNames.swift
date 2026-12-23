import Foundation

// Expressions know clips, their effects and other compositions by their names. Names change and things move, and what reads them goes on reading them.

extension Effect {
    /// Its own name, or that of the library.
    public var title: String { name ?? EffectRegistry.shared[type]?.name ?? type }
}

extension Clip {
    /// What its effects are called, each by a name that means only that one: from the second of the same name on it has a number.
    public var effectNames: [ID: String] {
        var names: [ID: String] = [:], taken: Set<String> = []
        for own in [true, false] {
            for e in effects where (e.name != nil) == own {
                let n = Self.free(e.title, taken)
                names[e.id] = n
                taken.insert(Self.word(n))
            }
        }
        return names
    }
    public func called(_ e: Effect) -> String { effectNames[e.id] ?? e.title }

    /// The effect that is meant: by its id, by what it is called, or by a word that leads to it in the library, such as "Slider Control 2". One with
    /// a name of its own is only meant by that.
    public func effect(called s: String) -> ID? {
        if effects.contains(where: { $0.id == s }) { return s }
        let names = effectNames, whole = Self.word(s)
        if let e = effects.first(where: { names[$0.id].map(Self.word) == whole }) { return e.id }
        let (stem, n) = Self.counted(s), k = Easing.key(stem)
        let same = effects.filter { e in EffectRegistry.shared[e.type].map { d in Easing.key(d.id) == k || d.tags.contains { Easing.key($0) == k } } ?? false }
        if let e = same.first(where: { e in EffectRegistry.shared[e.type].map { names[e.id] == (n > 1 ? "\($0.name) \(n)" : $0.name) } ?? false }) { return e.id }
        let plain = same.filter { $0.name == nil }
        return n <= plain.count ? plain[n - 1].id : nil
    }

    /// Its effects go on being called what they were, whatever was added, taken away or moved around them. New ones get names that are free.
    public mutating func keepNames(of old: Clip) {
        let was = old.effectNames
        var want: [ID: String] = [:], taken: Set<String> = []
        for e in effects { if let n = was[e.id], old.effects.contains(where: { $0.id == e.id && $0.name == e.name }) { want[e.id] = n; taken.insert(Self.word(n)) } }
        for e in effects where want[e.id] == nil { let n = Self.free(e.title, taken); want[e.id] = n; taken.insert(Self.word(n)) }
        // Only what isn't so by itself is written down.
        for _ in effects {
            let now = effectNames
            guard let i = effects.firstIndex(where: { now[$0.id] != want[$0.id] }) else { return }
            effects[i].name = want[effects[i].id]
        }
    }

    private static func word(_ s: String) -> String { let k = Easing.key(s); return k.isEmpty ? s : k }
    /// "Controls 2" is the second of "Controls".
    private static func counted(_ s: String) -> (stem: String, n: Int) {
        guard let gap = s.lastIndex(of: " "), let n = Int(s[s.index(after: gap)...]), n > 0 else { return (s, 1) }
        return (String(s[..<gap]), n)
    }
    private static func free(_ name: String, _ taken: Set<String>) -> String {
        guard taken.contains(word(name)) else { return name }
        let stem = counted(name).stem
        return (2...).lazy.map { "\(stem) \($0)" }.first { !taken.contains(word($0)) } ?? name
    }

    fileprivate var hasExpressions: Bool {
        func has(_ l: [String: Prop]) -> Bool { l.contains { $0.value.expression != nil } }
        return has(props) || effects.contains { has($0.params) } || masks.contains { has($0.props) }
    }
}

extension Timeline {
    /// `layer("Card")` with what it is asked of, `comp("Main").layer("Card")`, and the effect of it that is read: `.effect("Controls")`. Or an effect of
    /// the clip itself. Or something a composition has as a whole, and the markers of it that a clip calls its own.
    private static let references = try! NSRegularExpression(pattern: #"(?:\bthisComp\s*\.\s*|\bcomp\(\s*(["'`])((?:\\.|[^\\])*?)\1\s*\)\s*\.\s*)?\blayer\(\s*(["'`])((?:\\.|[^\\])*?)\3"#
        + #"(?:\s*\)\s*\.\s*effect\(\s*(["'`])((?:\\.|[^\\])*?)\5)?|(?<![\w$.])(?<!\.\s)(?:thisLayer\s*\.\s*)?effect\(\s*(["'`])((?:\\.|[^\\])*?)\7"#
        + #"|(?:\bthisComp|\bcomp\(\s*(["'`])((?:\\.|[^\\])*?)\9\s*\))\s*\.\s*(?=(?:marker|duration|time)\b)"#
        + #"|(?<![\w$.])(?<!\.\s)((?:thisLayer\s*\.\s*)?marker\s*\.\s*)(?=(?:key|nearestKey|numKeys)\b)"#)
    /// An effect of a clip that a word stands for: `parent.effect("Controls")`, and `c.effect("Controls")` after `var c = thisComp.layer("Card")`.
    private static let held = try! NSRegularExpression(pattern: #"(?<![\w$.])([\w$]+)\s*\.\s*effect\(\s*(["'`])((?:\\.|[^\\])*?)\2"#)

    /// When a clip, an effect or a composition is called something else, by hand or because its words changed, when another one takes its name, and when
    /// clips go into another composition or come out of one: the expressions that read it are changed so that they still do. All of them, or those
    /// of the clips in `only`.
    public static func namesFollow(from old: Project, to p: inout Project, only: Set<ID>? = nil) {
        guard !hasSameNames(old, p) else { return }
        let was = Names(old)
        for i in p.comps.indices {
            for j in p.comps[i].clips.indices {
                guard let o = was.clip(p.comps[i].clips[j].id, near: p.comps[i].id), !isSame(o.effects, p.comps[i].clips[j].effects) else { continue }
                p.comps[i].clips[j].keepNames(of: o)
            }
        }
        guard p.comps.contains(where: { $0.clips.contains(where: \.hasExpressions) }) else { return }
        let now = Names(p)
        for i in now.p.comps.indices {
            for j in now.p.comps[i].clips.indices where now.p.comps[i].clips[j].hasExpressions {
                // (What is new was written, or copied, for how things are now.)
                let id = now.p.comps[i].clips[j].id
                guard only?.contains(id) ?? true, let from = was.place(id, near: now.p.comps[i].id) else { continue }
                p.comps[i].clips[j].eachProp { _, q in q.expression = q.expression.map { followHeld(follow($0, was, from, now, (i, j), q.ahead), was, now, (i, j)) } }
            }
        }
    }

    /// Whether these clips have to keep their times when they get a composition of their own: what one composition reads of another is what that has at
    /// the same time. (An expression's `time` counts from where its clip begins.)
    public static func needClock(_ ids: Set<ID>, in comp: ID, _ p: Project) -> Bool {
        guard let home = p.comps.firstIndex(where: { $0.id == comp }), p.comps.contains(where: { $0.clips.contains(where: \.hasExpressions) }) else { return false }
        let all = Names(p)
        for i in p.comps.indices {
            for var k in p.comps[i].clips where k.hasExpressions {
                let inside = i == home && ids.contains(k.id)
                var found = false
                k.eachProp { _, q in
                    guard !found, let code = q.expression else { return }
                    found = matches(code).contains { m in
                        guard let n = part(4, m, code) else { return inside && part(8, m, code) == nil }
                        guard let c = part(2, m, code).map({ all.comp($0) }) ?? i, let t = all.clip(n, in: c) else { return false }
                        return (c == home && ids.contains(t.id)) != inside
                    }
                }
                if found { return true }
            }
        }
        return false
    }

    private static func matches(_ code: String) -> [NSTextCheckingResult] {
        ["layer(", "effect(", "omp", "marker"].contains(where: code.contains) ? references.matches(in: code, range: NSRange(location: 0, length: (code as NSString).length)) : []
    }
    /// A name with its quotes, as expressions have it. nil for one that can't stand there: they refuse __, and a text in quotes has one line.
    public static func quoted(_ name: String, _ mark: String = "\"") -> String? {
        guard !name.isEmpty, !name.contains("__"), name.rangeOfCharacter(from: .newlines) == nil else { return nil }
        let safe = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: mark, with: "\\" + mark)
        // (Between these, ${ } would be worked out.)
        return mark + (mark == "`" ? safe.replacingOccurrences(of: "$", with: "\\$") : safe) + mark
    }

    /// Copies have ids of their own, and so have the effects on them. What one of them reads of itself or of another one by its id, it reads of the
    /// copy then. (What it reads by a name is still the first one of that name.)
    public static func readCopies(_ new: inout [Clip], of old: [Clip]) {
        guard new.contains(where: \.hasExpressions) else { return }
        // (Apart, because a clip can be called “e1”.)
        var clips: [ID: ID] = [:], effects: [ID: ID] = [:]
        for (o, n) in zip(old, new) { if o.id != n.id { clips[o.id] = n.id }; for (a, b) in zip(o.effects, n.effects) { effects[a.id] = b.id } }
        for i in new.indices where new[i].hasExpressions {
            new[i].eachProp { _, q in
                guard let code = q.expression else { return }
                let out = NSMutableString(string: code)
                for m in matches(code).reversed() where part(2, m, code) == nil {
                    // (An effect of a clip that is meant by its name stays that of the first one, too.)
                    if let layer = part(4, m, code), clips[layer] == nil { continue }
                    for (n, ids) in [(8, effects), (6, effects), (4, clips)] { if let id = part(n, m, code).flatMap({ ids[$0] }) { out.replaceCharacters(in: m.range(at: n), with: id) } }
                }
                q.expression = out as String
            }
        }
    }

    /// What stands between the quotes.
    private static func part(_ n: Int, _ m: NSTextCheckingResult, _ code: String) -> String? {
        let r = m.range(at: n)
        return r.location == NSNotFound ? nil : (code as NSString).substring(with: r).replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression)
    }

    private static func follow(_ code: String, _ was: Names, _ from: Names.Place, _ now: Names, _ to: Names.Place, _ ahead: Double) -> String {
        let out = NSMutableString(string: code)
        for m in matches(code).reversed() {
            /// Puts another name into the quotes, or an id where that name can't be used.
            func write(_ name: String?, _ id: ID, _ n: Int) {
                let mark = (code as NSString).substring(with: m.range(at: n - 1)), r = m.range(at: n)
                out.replaceCharacters(in: NSRange(location: r.location - 1, length: r.length + 2), with: name.flatMap { quoted($0, mark) } ?? mark + id + mark)
            }
            func name(_ comp: Int) -> String {
                let c = now.p.comps[comp]
                return "comp(\((now.comp(c.name) == comp ? quoted(c.name) : nil) ?? "\"\(c.id)\""))."
            }
            // The markers of the composition it was in, and how long that is. (The time is the same everywhere.)
            if part(4, m, code) == nil, part(8, m, code) == nil {
                let next = (code as NSString).substring(from: NSMaxRange(m.range)), own = part(11, m, code) != nil
                guard !next.hasPrefix("time"), let c = part(10, m, code).map({ was.comp($0) }) ?? from.comp, let here = now.p.comps.firstIndex(where: { $0.id == was.p.comps[c].id }), part(10, m, code).map({ now.comp($0) }) ?? to.comp != here else { continue }
                if own {
                    // (Its own are those from where it begins on: with one before that, the numbers would be other ones. Where it had none, it asks here.)
                    let a = was.p.comps[from.comp].clips[from.clip].start, all = was.p.comps[c].markers.filter { $0.kind != .beat }, before = all.filter { $0.t <= a - ahead - .sameTime }
                    let key = next.range(of: #"^key\(\s*(["'`])(?:\\.|[^\\])*?\1"#, options: .regularExpression).map { Easing.key(String(next[$0].dropFirst(4))) }
                    guard a == now.p.comps[to.comp].clips[to.clip].start, before.count < all.count, before.allSatisfy({ m in key.map { $0 != Easing.key(m.name) } ?? false }), code.range(of: #"\bmarker\s*=(?!=)"#, options: .regularExpression) == nil else { continue }
                }
                out.replaceCharacters(in: m.range, with: (here == to.comp ? "thisComp." : name(here)) + (own ? "marker." : ""))
                continue
            }
            /// The clip it is about, before and now.
            var there = from, here = to
            let layer = part(4, m, code), place = part(2, m, code)
            if let layer {
                guard let c = place.map({ was.comp($0) }) ?? from.comp, let k = was.clip(layer, in: c), let a = was.place(k.id, near: was.p.comps[c].id), let b = now.place(k.id, near: was.p.comps[c].id) else { continue }
                there = a; here = b
            }
            let k = now.p.comps[here.comp].clips[here.clip]
            // (From the back to the front, so that what comes before stays where it is.)
            let n = part(6, m, code) == nil ? 8 : 6
            if let e = part(n, m, code), let id = was.p.comps[there.comp].clips[there.clip].effect(called: e), k.effects.contains(where: { $0.id == id }), k.effect(called: e) != id { write(k.effectNames[id].flatMap { k.effect(called: $0) == id ? $0 : nil }, id, n) }
            guard let layer else { continue }
            let asks = place.map { now.comp($0) } ?? to.comp
            if now.clip(layer, in: here.comp)?.id != k.id { write(now.clip(k.name, in: here.comp)?.id == k.id ? k.name : nil, k.id, 4) }
            if asks != here.comp { out.replaceCharacters(in: NSRange(location: m.range.location, length: m.range(at: 3).location - m.range.location), with: (here.comp == to.comp ? "thisComp." : name(here.comp)) + "layer(") }
        }
        return out as String
    }

    /// The same for effects of a clip that a word stands for, when the expression says once which one that is. Clips are called what they are now.
    private static func followHeld(_ code: String, _ was: Names, _ now: Names, _ at: Names.Place) -> String {
        guard code.contains("effect(") else { return code }
        let out = NSMutableString(string: code), whole = NSRange(location: 0, length: out.length), comp = now.p.comps[at.comp]
        for m in held.matches(in: code, range: whole).reversed() {
            guard let word = part(1, m, code), word != "thisLayer", let e = part(3, m, code) else { continue }
            var clip = word == "parent" ? comp.clips[at.clip].parent.flatMap { now.clip($0, near: comp.id) } : nil
            if clip == nil {
                func all(_ s: String) -> [NSTextCheckingResult] { (try? NSRegularExpression(pattern: #"(?<![\w$.])"# + NSRegularExpression.escapedPattern(for: word) + s))?.matches(in: code, range: whole) ?? [] }
                let set = all(#"\s*=\s*(?:thisComp\s*\.\s*|comp\(\s*(["'`])((?:\\.|[^\\])*?)\1\s*\)\s*\.\s*)?layer\(\s*(["'`])((?:\\.|[^\\])*?)\3\s*\)\s*(?:[;,\n]|$)"#)
                guard set.count == 1, all(#"\s*=(?!=)"#).count == 1, let c = part(2, set[0], code).map({ now.comp($0) }) ?? at.comp else { continue }
                clip = part(4, set[0], code).flatMap { now.clip($0, in: c) }
            }
            guard let k = clip, let id = was.clip(k.id, near: comp.id)?.effect(called: e), k.effects.contains(where: { $0.id == id }), k.effect(called: e) != id else { continue }
            let mark = (code as NSString).substring(with: m.range(at: 2)), r = m.range(at: 3)
            out.replaceCharacters(in: NSRange(location: r.location - 1, length: r.length + 2), with: k.effectNames[id].flatMap { k.effect(called: $0) == id ? quoted($0, mark) : nil } ?? mark + id + mark)
        }
        return out as String
    }

    /// Nothing that expressions go by is another one: this is asked with every step of a drag.
    private static func hasSameNames(_ a: Project, _ b: Project) -> Bool {
        guard a.comps.count == b.comps.count else { return false }
        return a.comps.indices.allSatisfy { i in
            guard a.comps[i].id == b.comps[i].id, a.comps[i].name == b.comps[i].name, a.comps[i].clips.count == b.comps[i].clips.count else { return false }
            return a.comps[i].clips.indices.allSatisfy { j in
                a.comps[i].clips[j].id == b.comps[i].clips[j].id && a.comps[i].clips[j].name == b.comps[i].clips[j].name && isSame(a.comps[i].clips[j].effects, b.comps[i].clips[j].effects)
            }
        }
    }
    private static func isSame(_ a: [Effect], _ b: [Effect]) -> Bool {
        a.count == b.count && a.indices.allSatisfy { a[$0].id == b[$0].id && a[$0].name == b[$0].name && a[$0].type == b[$0].type }
    }

    /// Finds clips as expressions do.
    private struct Names {
        typealias Place = (comp: Int, clip: Int)
        let p: Project
        /// Where the clips are. (The copies in a copied composition can have the same ids.)
        private var places: [ID: [Place]] = [:]
        /// In each composition the first clip of every name.
        private var names: [[String: Int]] = []

        init(_ p: Project) {
            self.p = p
            for i in p.comps.indices {
                var first: [String: Int] = [:]
                for j in p.comps[i].clips.indices {
                    places[p.comps[i].clips[j].id, default: []].append((i, j))
                    if first[p.comps[i].clips[j].name] == nil { first[p.comps[i].clips[j].name] = j }
                }
                names.append(first)
            }
        }

        /// In this composition, or wherever else it is.
        func place(_ id: ID, near comp: ID) -> Place? { places[id].flatMap { l in l.first { p.comps[$0.comp].id == comp } ?? l.first } }
        func clip(_ id: ID, near comp: ID) -> Clip? { place(id, near: comp).map { p.comps[$0.comp].clips[$0.clip] } }
        func comp(_ s: String) -> Int? {
            p.comps.firstIndex { $0.id == s } ?? p.comps.firstIndex { $0.name == s } ?? p.comps.firstIndex { Easing.key($0.name) == Easing.key(s) }
        }
        /// Ids come first, and of two with one name it is the first.
        func clip(_ s: String, in comp: Int) -> Clip? {
            (places[s]?.first { $0.comp == comp }?.clip ?? names[comp][s]).map { p.comps[comp].clips[$0] }
        }
    }
}
