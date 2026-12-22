import Foundation

/// What was left out or put right while a file was read, so that the app and the commands can say it. For it to be filled in, give it to
/// the decoder: `decoder.userInfo[ReadingNotes.key] = notes`.
public final class ReadingNotes: @unchecked Sendable {
    public static let key = CodingUserInfoKey(rawValue: "chimeraVFX.notes")!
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
            return at(c, (detail ?? c.debugDescription).trimmingCharacters(in: CharacterSet(charactersIn: ".")))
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

    /// Settings by their ids, made right for what they are for ("50%" for a number). One that is written without a value starts from its default.
    func props(_ k: K, _ spec: (String) -> ParamSpec?) -> [String: Prop] {
        var out: [String: Prop] = [:]
        for (id, e) in opt([String: Entry<PropInFile>].self, k) ?? [:] {
            guard let x = e.value else { continue }
            var p = x.prop
            if let s = spec(id) {
                if !x.hasValue, p.keys.isEmpty { p.value = s.def }
                p.value = s.fitting(p.value)
                for i in p.keys.indices { p.keys[i].v = s.fitting(p.keys[i].v) }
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
            p.ahead = f.opt(Double.self, .ahead) ?? 0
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
    func fitting(_ v: Value) -> Value {
        switch (kind, v) {
        case (.number, .number), (.angle, .number), (.point, .point), (.color, .color), (.toggle, .bool), (.outline, .outline),
             (.choice, .text), (.text, .text), (.font, .text), (.lut, .text), (.media, .text), (.look, .text): return v
        default: return coerce(v) ?? v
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
        var used = Set(media.map(\.id) + comps.flatMap { [$0.id] + $0.ids }), n = max(0, counter), taken: Set<ID> = []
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

    private mutating func openCircle(_ next: (Clip) -> ID?, _ they: String, _ it: String, _ notes: ReadingNotes?, cut: (inout Clip) -> Void) {
        let ways = Dictionary(clips.compactMap { k in next(k).map { (k.id, $0) } }, uniquingKeysWith: { a, _ in a })
        var gone: Set<ID> = []
        for i in clips.indices {
            let id = clips[i].id
            guard let first = ways[id] else { continue }
            var x: ID? = first, seen: Set<ID> = []
            while let y = x, y != id, !gone.contains(y), seen.insert(y).inserted { x = ways[y] }
            guard x == id else { continue }
            gone.insert(id)
            cut(&clips[i])
            notes?.add([], first == id ? "“\(id)” \(it) itself; it doesn't any more" : "“\(id)” and “\(first)” \(they) each other; “\(id)” doesn't any more")
        }
    }

    /// Empties clips that play a composition they are in themselves, however deep: that would never end.
    private static func openLoops(_ comps: inout [Comp], main: Int, _ notes: ReadingNotes?) {
        var done: Set<ID> = []
        func visit(_ i: Int, _ way: [ID]) {
            for j in comps[i].clips.indices {
                guard let id = comps[i].clips[j].comp, let k = comps.firstIndex(where: { $0.id == id }) else { continue }
                if way.contains(id) {
                    comps[i].clips[j].comp = nil
                    notes?.add([], "“\(comps[i].clips[j].id)” plays the composition it is in (“\(id)”), so it is empty now")
                } else if !done.contains(id) { visit(k, way + [id]) }
            }
            done.insert(comps[i].id)
        }
        // From the main one down, so that the clip that leads back up is the one that goes.
        for i in [main] + Array(comps.indices) where !done.contains(comps[i].id) { visit(i, [comps[i].id]) }
    }
}
