import Foundation

/// What was left out or put right while a file was read, so that the app and the commands can say it. For it to be filled in, give it to
/// the decoder: `decoder.userInfo[ReadingNotes.key] = notes`.
public final class ReadingNotes: @unchecked Sendable {
    public static let key = CodingUserInfoKey(rawValue: "chimeraEDIT.notes")!
    public internal(set) var lines: [String] = []
    public init() {}

    func add(_ path: [CodingKey], _ what: String) { lines.append(path.isEmpty ? what : "\(ReadingNotes.path(path)): \(what)") }
    func leftOut(_ e: Error) { lines.append(ReadingNotes.explain(e) + ", so it was left out") }

    static func path(_ p: [CodingKey]) -> String { p.map { k in k.intValue.map(String.init) ?? k.stringValue }.joined(separator: " › ") }

    /// What a decoding error means and where it is: "comps › 0 › clips › 3: “start” is missing".
    public static func explain(_ error: Error) -> String {
        func at(_ c: DecodingError.Context, _ what: String) -> String { c.codingPath.isEmpty ? what : "\(path(c.codingPath)): \(what)" }
        switch error {
        case DecodingError.keyNotFound(let k, let c): return at(c, "“\(k.stringValue)” is missing")
        case DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c): return at(c, "it isn't what it should be")
        case DecodingError.dataCorrupted(let c):
            let detail = (c.underlyingError as NSError?)?.userInfo["NSDebugDescription"] as? String
            let said = (detail ?? c.debugDescription).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            // A word that this version doesn't know: "Cannot initialize FitMode from invalid String value zoom".
            if said.hasPrefix("Cannot initialize"), let v = said.range(of: " value ") { return at(c, "“\(said[v.upperBound...])” means nothing here") }
            return at(c, said)
        default: return error.localizedDescription
        }
    }
}

extension Decoder { var notes: ReadingNotes? { userInfo[ReadingNotes.key] as? ReadingNotes } }

/// An object of a file, read so that one mistake costs no more than itself: what is missing or can't be read is nil, or left out of its
/// list, and noted.
struct Fields<K: CodingKey & CaseIterable> {
    let c: KeyedDecodingContainer<K>
    let notes: ReadingNotes?

    private struct Name: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue s: String) { stringValue = s }
        init?(intValue: Int) { nil }
    }

    init(_ d: Decoder) throws {
        c = try d.container(keyedBy: K.self)
        notes = d.notes
        guard let notes, let all = try? d.container(keyedBy: Name.self).allKeys, all.count > c.allKeys.count else { return }
        for k in all.map(\.stringValue).sorted() where K(stringValue: k) == nil { notes.add(d.codingPath, "“\(k)” means nothing here, so it was left out") }
    }

    /// What has to be there. Throws when it isn't.
    func need<T: Decodable>(_ type: T.Type, _ k: K) throws -> T { try c.decode(type, forKey: k) }

    func opt<T: Decodable>(_ type: T.Type, _ k: K) -> T? {
        do { return try c.decodeIfPresent(type, forKey: k) } catch { notes?.leftOut(error); return nil }
    }

    func list<T: Decodable>(_ type: T.Type, _ k: K) -> [T] { (opt([Entry<T>].self, k) ?? []).compactMap(\.value) }

    /// Settings by their ids, made right for what they are for ("50%" for a number). One that is written without a value starts from its default,
    /// as does one that says something else altogether. A keyframe like that is left out: a curve only runs between values of one kind.
    func props(_ k: K, _ spec: (String) -> ParamSpec?) -> [String: Prop] {
        var out: [String: Prop] = [:]
        for (id, e) in opt([String: Entry<PropInFile>].self, k) ?? [:] {
            guard let x = e.value else { continue }
            var p = x.prop
            if let s = spec(id) {
                func odd(_ v: Value, _ so: String) { notes?.add(c.codingPath + [k, Name(stringValue: id)], "“\(v.text.prefix(40))” means nothing here, so \(so)") }
                p.keys = p.keys.compactMap { key in
                    guard let v = s.fitting(key.v) else { odd(key.v, "the keyframe at \(key.t.short) s was left out"); return nil }
                    var key = key
                    key.v = v
                    return key
                }
                if !x.hasValue { p.value = p.keys.first?.v ?? s.def } else if let v = s.fitting(p.value) { p.value = v } else { odd(p.value, "it is \(s.describe(s.def))"); p.value = s.def }
            }
            out[id] = p
        }
        return out
    }
}

/// One entry of a list. That it can't be read doesn't take the others with it.
private struct Entry<T: Decodable>: Decodable {
    let value: T?
    init(from d: Decoder) throws {
        do { value = try d.singleValueContainer().decode(T.self) } catch { d.notes?.leftOut(error); value = nil }
    }
}

/// A property as it is written: just its value, or {"value", "keys", "expression", "split", "ahead", "seed"}.
struct PropInFile: Decodable {
    let prop: Prop
    let hasValue: Bool

    init(from d: Decoder) throws {
        if let o = try? d.container(keyedBy: Prop.CodingKeys.self), o.contains(.keys) || o.contains(.value) || o.contains(.expression) {
            let f = try Fields<Prop.CodingKeys>(d), v = f.opt(Value.self, .value), keys = f.list(Keyframe.self, .keys)
            hasValue = v != nil
            var p = Prop(v ?? keys.min { $0.t < $1.t }?.v ?? .number(0), keys: keys, expression: f.opt(String.self, .expression), split: f.opt(Bool.self, .split) ?? false)
            p.ahead = f.opt(Double.self, .ahead)?.asTime ?? 0
            p.seed = f.opt(String.self, .seed)
            prop = p
        } else {
            prop = Prop(try d.singleValueContainer().decode(Value.self))
            hasValue = true
        }
    }
}

extension ParamSpec {
    /// The same value, or what it means here when it is of another kind: text for a number, a number for a point, a title that looks like a color.
    /// nil when it means nothing here.
    func fitting(_ v: Value) -> Value? {
        switch (kind, v) {
        case (.number, .number), (.angle, .number), (.point, .point), (.color, .color), (.toggle, .bool), (.outline, .outline),
             (.choice, .text), (.text, .text), (.font, .text), (.lut, .text), (.media, .text), (.look, .text): return v
        default: return coerce(v)
        }
    }
}

extension Comp {
    /// Everything in it that has an id of its own.
    fileprivate var ids: [ID] {
        var out = markers.map(\.id)
        for k in clips { out.append(k.id); out += k.effects.map(\.id); out += k.masks.map(\.id) }
        return out
    }

    /// What can only be put right once everything is read: every id is there once, references lead somewhere, and no composition plays
    /// itself. Returns the counter for new ids.
    static func putRight(_ comps: inout [Comp], media: inout [MediaItem], main: Int, counter: Int, notes: ReadingNotes?) -> Int {
        // (A counter near the largest number there is would run over.)
        var used = Set(media.map(\.id) + comps.flatMap { [$0.id] + $0.ids }), n = (0...1_000_000_000).contains(counter) ? counter : 0, taken: Set<ID> = []
        /// The id itself, or a new one when it is missing or another thing has it.
        func own(_ id: ID, _ prefix: String, _ what: String) -> ID {
            if !id.isEmpty, taken.insert(id).inserted { return id }
            repeat { n += 1 } while !used.insert("\(prefix)\(n)").inserted
            taken.insert("\(prefix)\(n)")
            if !id.isEmpty { notes?.add([], "the id “\(id)” is there twice; the second \(what) with it is now “\(prefix)\(n)”") }
            return "\(prefix)\(n)"
        }
        for i in media.indices { media[i].id = own(media[i].id, "m", "file") }
        taken = []
        for i in comps.indices { comps[i].id = own(comps[i].id, "comp", "composition") }
        taken = []
        for i in comps.indices { comps[i].renumber(own, notes) }
        openLoops(&comps, main: main, notes)
        // What a clip plays and isn't there stays named, so that it can be put back.
        let all = comps.flatMap(\.clips), files = Set(media.map(\.id)), names = Set(comps.map(\.id))
        for (what, missing) in [("file", Dictionary(grouping: all.filter { $0.media.map { !files.contains($0) } ?? false }) { $0.media ?? "" }), ("composition", Dictionary(grouping: all.filter { $0.comp.map { !names.contains($0) } ?? false }) { $0.comp ?? "" })] {
            for (id, clips) in missing.sorted(by: { $0.key < $1.key }) { notes?.add([], "the \(what) “\(id)” isn't there, so \(clips.prefix(5).map(\.id).joined(separator: ", "))\(clips.count > 5 ? " and \(clips.count - 5) more" : "") can't show it") }
        }
        return n
    }

    /// Whoever means something by its old id keeps meaning the first that had it here.
    private mutating func renumber(_ own: (ID, String, String) -> ID, _ notes: ReadingNotes?) {
        var names: [ID: ID] = [:]
        for i in clips.indices {
            var k = clips[i], inside: [ID: ID] = [:]
            k.id = own(k.id, "c", "clip")
            if names[clips[i].id] == nil { names[clips[i].id] = k.id }
            for j in k.masks.indices {
                let old = k.masks[j].id
                k.masks[j].id = own(old, "k", "mask")
                if inside[old] == nil { inside[old] = k.masks[j].id }
            }
            for j in k.effects.indices {
                k.effects[j].id = own(k.effects[j].id, "e", "effect")
                guard let m = k.effects[j].mask else { continue }
                k.effects[j].mask = inside[m]
                if inside[m] == nil { notes?.add([], "“\(k.effects[j].type)” on “\(k.id)” is meant for the mask “\(m)”, which isn't there") }
            }
            clips[i] = k
        }
        for i in clips.indices {
            if let x = clips[i].parent {
                clips[i].parent = names[x]
                if names[x] == nil { notes?.add([], "the parent of “\(clips[i].id)”, “\(x)”, isn't there") }
            }
            if let x = clips[i].matte?.clip {
                if let y = names[x] { clips[i].matte?.clip = y } else { clips[i].matte = nil; notes?.add([], "the matte of “\(clips[i].id)”, “\(x)”, isn't there") }
            }
        }
        // In a circle nobody leads, and of clips that show through each other none can be seen.
        openCircle(\.parent, "follow", "follows", notes) { $0.parent = nil }
        openCircle(\.matte?.clip, "show through", "shows through", notes) { $0.matte = nil }
        for i in markers.indices { markers[i].id = own(markers[i].id, markers[i].kind == .beat ? "b" : "m", "marker") }
    }

    /// How many clips may follow one after the other, and how many compositions play one inside the other. Nobody makes more, and a file that
    /// says so would keep every picture busy for ever.
    private static let longest = 200, deepest = 50

    private mutating func openCircle(_ next: (Clip) -> ID?, _ they: String, _ it: String, _ notes: ReadingNotes?, cut: (inout Clip) -> Void) {
        let place = Dictionary(clips.indices.map { (clips[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
        var ways = clips.map { next($0).flatMap { place[$0] } }
        // How many are ahead of each. -1: not looked at yet, -2: we came by on this way.
        var ahead = clips.map { _ in -1 }
        for i in clips.indices where ways[i] != nil && ahead[i] == -1 {
            var way: [Int] = [], x: Int? = i
            while let y = x, ahead[y] == -1 { ahead[y] = -2; way.append(y); x = ways[y] }
            if let y = x, ahead[y] == -2, let from = way.firstIndex(of: y), let one = way[from...].min(), let other = ways[one] {
                let id = clips[one].id
                cut(&clips[one])
                notes?.add([], other == one ? "“\(id)” \(it) itself; it doesn't any more" : "“\(id)” and “\(clips[other].id)” \(they) each other; “\(id)” doesn't any more")
                ways[one] = nil
                // Now it is the first of the row: what came before it in the circle comes behind.
                let n = way.firstIndex(of: one)!
                way = Array(way[..<from] + way[(n + 1)...] + way[from...n])
            }
            for y in way.reversed() {
                let n = ways[y].map { ahead[$0] + 1 } ?? 0
                if n > Comp.longest {
                    cut(&clips[y])
                    ways[y] = nil
                    notes?.add([], "“\(clips[y].id)” \(it) a row of more than \(Comp.longest) clips; it doesn't any more")
                }
                ahead[y] = ways[y] == nil ? 0 : n
            }
        }
    }

    /// Empties clips that play a composition they are in themselves, however deep: that would never end.
    private static func openLoops(_ comps: inout [Comp], main: Int, _ notes: ReadingNotes?) {
        let place = Dictionary(comps.indices.map { (comps[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
        // How many levels are inside each. -1: not looked at yet, -2: we are in it.
        var levels = comps.map { _ in -1 }
        func empty(_ i: Int, _ j: Int, _ why: String) {
            comps[i].clips[j].comp = nil
            notes?.add([], "“\(comps[i].clips[j].id)” \(why), so it is empty now")
        }
        // From the main one down, so that the clip that leads back up is the one that goes. (Not by a function that calls itself: a file with
        // thousands of levels would end the program.)
        for i in [main] + Array(comps.indices) where levels[i] == -1 {
            var way = [(comp: i, clip: 0)]
            levels[i] = -2
            while let (at, j) = way.last {
                if j < comps[at].clips.count {
                    way[way.count - 1].clip += 1
                    guard let id = comps[at].clips[j].comp, let k = place[id] else { continue }
                    if levels[k] == -2 { empty(at, j, "plays the composition it is in (“\(id)”)") } else if levels[k] == -1 { levels[k] = -2; way.append((k, 0)) }
                    continue
                }
                func inside(_ c: Clip) -> Int { c.comp.flatMap { place[$0] }.map { levels[$0] + 1 } ?? 0 }
                for j in comps[at].clips.indices where inside(comps[at].clips[j]) > deepest { empty(at, j, "plays compositions more than \(deepest) levels deep") }
                levels[at] = comps[at].clips.map(inside).max() ?? 0
                way.removeLast()
            }
        }
    }
}
