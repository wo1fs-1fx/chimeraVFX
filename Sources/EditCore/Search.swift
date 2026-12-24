import Foundation

/// The words of a search. "make it look like foggy vhs" asks for two things: vhs, and foggy or what that word comes from.
public struct SearchWords: Sendable {
    /// All of them together, to find what is called by several words.
    let whole: String
    let areSeveral: Bool
    /// "Zoom in" is no Zoom Blur.
    let goesIn: Bool
    let parts: [(word: String, stem: String?)]

    public init(_ query: String) {
        // (Nobody types more than that into a search. A page that was pasted would keep it busy.)
        let plain = SearchWords.plain(String(query.prefix(200))), words = SearchWords.telling(plain), long = words.filter { $0.count > 1 || $0.first!.isNumber }
        // (The x of "x-ray" is in many words.)
        parts = (long.isEmpty ? words : long).map { ($0, SearchWords.other($0)) }
        whole = SearchWords.whole(words.map(SearchWords.american))
        areSeveral = words.count > 1
        goesIn = plain.hasSuffix(" in")
    }

    public var isEmpty: Bool { parts.isEmpty }
    public var count: Int { parts.count }
    public var list: [String] { parts.map(\.word) }

    private static let filler: Set<String> = [
        "a", "add", "an", "and", "as", "clip", "clips", "effect", "effects", "filter", "filters", "footage", "for", "from", "i", "in", "it", "like", "look", "looks", "make",
        "me", "my", "of", "on", "or", "please", "some", "something", "style", "that", "the", "this", "to", "video", "videos", "want", "with",
    ]

    /// Small letters, and one space between words: "8-bit" is "8 bit". (An é is one character, however it was typed.)
    static func plain(_ s: String) -> String { ascii(s) ?? s.precomposedStringWithCanonicalMapping.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }

    /// The same for what has only the letters of English in it, as nearly all of the library: without looking up every letter in Unicode's tables.
    private static func ascii(_ s: String) -> String? {
        var s = s
        return s.withUTF8 { all -> String? in
            guard all.allSatisfy({ $0 < 128 }) else { return nil }
            return String(unsafeUninitializedCapacity: all.count) { out in
                var n = 0, gap = false
                for b in all {
                    let small: UInt8
                    switch b {
                    case 65...90: small = b | 32
                    case 97...122, 48...57: small = b
                    default: gap = true; continue
                    }
                    if gap, n > 0 { out[n] = 32; n += 1 }
                    gap = false
                    out[n] = small; n += 1
                }
                return n
            }
        }
    }

    /// The words without those that say nothing. When there are no others, they count.
    private static func telling(_ plain: String) -> [String] {
        let all = plain.split(separator: " ").map(String.init), some = all.filter { !filler.contains($0) }
        return some.isEmpty ? all : some
    }

    /// The same without spaces: "fish eye" and "fisheye", "black and white" and "Black & White", "lower third" and "Lower Thirds" are one.
    static func whole(_ plain: String) -> String { whole(telling(plain)) }
    private static func whole(_ words: [String]) -> String { let s = words.joined(); return s.count > 3 && s.hasSuffix("s") ? String(s.dropLast()) : s }

    /// How else a word may stand there: without its ending, or the American way. nil: only as it was typed.
    public static func other(_ w: String) -> String? {
        let here = american(w)
        return stem(here) ?? (here == w ? nil : here)
    }

    /// The library is written the American way.
    private static func american(_ w: String) -> String {
        for (a, b) in [("colour", "color"), ("grey", "gray"), ("centre", "center"), ("favour", "favor"), ("theatre", "theater"), ("posteris", "posteriz"), ("solaris", "solariz"), ("pixelis", "pixeliz"),
                       ("stabilis", "stabiliz"), ("equalis", "equaliz")] {
            if w.contains(a) { return w.replacingOccurrences(of: a, with: b) }
            // (While it is typed: "colou". "gre" may become "green".)
            if w.count > 3, a.hasPrefix(w), !b.hasPrefix(w) { return b }
        }
        return w
    }

    /// What a word begins like without its ending: "foggy" and "fogs" as "fog", "flickering" as "flicker", "noisy" as "nois", which "noise" begins with, too.
    /// (In "speed" and "bleed" there is no ending.)
    private static func stem(_ w: String) -> String? {
        guard !w.hasSuffix("eed"), let end = ["ing", "ed", "y", "s"].first(where: { w.hasSuffix($0) && w.count > $0.count + 2 }) else { return nil }
        var s = w.dropLast(end.count)
        // (The y of "gray" and "x-ray" belongs to the word.)
        if end == "y", let l = s.last, "aeou".contains(l) { return nil }
        if s.count > 3, let l = s.last, s.dropLast().last == l, !"aeiouls".contains(l) { s.removeLast() }
        return String(s)
    }
}

/// How well something fits a search. Sorted, what fits best comes first.
public struct SearchFit: Comparable, Sendable {
    /// How many of the words are in it, and how much it is what they say.
    public let found: Int, score: Int
    /// 3: they are its name. 2: they are in its name, or are that of its group. 1: it is called that, too, or its name has a word that begins like
    /// that. 0: not all of them, or only in what is told about it.
    public let sure: Int
    /// Tells apart what fits equally well: what is typical for the word comes before what only has it in its name, and the first tags say
    /// best what something is.
    let late: Int

    public static func < (a: SearchFit, b: SearchFit) -> Bool { (b.score, a.late) < (a.score, b.late) }
}

/// What can be found of anything that has a name: effects, titles, movements, looks, files. App and agents search by this.
public struct SearchText: Sendable {
    private let name: String, id: String, tags: [String], about: String, group: String, more: String
    private let wholeName: String, wholeTags: Set<String>, wholeGroups: Set<String>
    /// All of it in one piece. Most things don't have a word in them at all: those need no closer look.
    private let all: ContiguousArray<UInt8>

    /// `groups` are the names of what it belongs to.
    public init(_ name: String, id: String = "", tags: [String] = [], about: String = "", groups: [String] = [], more: [String] = []) {
        self.name = SearchWords.plain(name)
        self.id = id.lowercased()
        self.tags = tags.map(SearchWords.plain)
        self.about = SearchWords.plain(about)
        group = SearchWords.plain(groups.joined(separator: " "))
        self.more = SearchWords.plain(more.joined(separator: " "))
        wholeName = SearchWords.whole(self.name)
        wholeTags = Set(self.tags.map(SearchWords.whole))
        wholeGroups = Set(groups.map { SearchWords.whole(SearchWords.plain($0)) })
        all = ContiguousArray(([self.name, self.id, self.about, group, self.more] + self.tags + wholeGroups).joined(separator: "\n").utf8)
    }

    public init(_ d: EffectDef) {
        self.init(d.name, id: d.id, tags: d.tags, about: d.about, groups: [d.category.name, d.category.rawValue], more: d.params.map(\.name) + d.presets.map(\.name))
    }

    public init(_ m: MotionPreset) { self.init(m.name, id: m.id, tags: m.tags, about: m.about, groups: [m.group.name]) }
    public init(_ t: TitlePreset) { self.init(t.name, id: t.id, tags: t.tags, about: t.about, groups: [t.group.name]) }
    public init(_ s: EffectStack) { self.init(s.name, id: s.id, tags: s.tags, about: s.about, groups: ["stacks"]) }

    /// What of a list fits, the best first. What fits equally well stays in the list's order.
    public static func ranked<T>(_ list: [(item: T, text: SearchText)], _ q: SearchWords) -> [(item: T, fit: SearchFit)] {
        let hits = list.enumerated().map { (place: $0.offset, item: $0.element.item, fit: $0.element.text.fit(q)) }.filter { $0.fit.found > 0 }
        return hits.sorted { $0.fit < $1.fit || !($1.fit < $0.fit) && $0.place < $1.place }.map { ($0.item, $0.fit) }
    }

    /// The name counts most, then what people call it, then the description.
    public func fit(_ q: SearchWords) -> SearchFit {
        var found = 0, score = 0, late = 0, grouped = 0, sure = q.goesIn && !words(name, "in") ? 1 : 2
        for w in q.parts {
            let typed = weight(w.word), other = w.stem.map(weight) ?? 0, s = max(typed, other - 1), best = max(typed, other)
            sure = min(sure, best > 8 ? 2 : (best > 6 ? 1 : 0))
            guard s > 0 else { continue }
            let like = [w.word] + (w.stem.map { [$0] } ?? [])
            found += 1; score += s
            if like.contains(where: wholeGroups.contains) { grouped += 1; continue }
            let named = like.contains { begins(name, $0) }
            late += named ? (like.contains { begins(group, $0) } ? 0 : 1) : (tags.firstIndex { t in like.contains { begins(t, $0) } } ?? tags.count) + 2
        }
        // The more of the words the better, and best when all of them together are the name, a group or a tag.
        score += 3 * max(0, found - 1)
        // (That something is a motion isn't enough for "slow motion".)
        if grouped == found, found < q.count { score = min(score, 7) }
        let whole = wholeName == q.whole ? 16 : (wholeGroups.contains(q.whole) ? 14 : (wholeTags.contains(q.whole) ? 10 : 0))
        if whole > 0, found == 0 || q.areSeveral { found = q.parts.count; score += whole }
        return SearchFit(found: found, score: score, sure: whole == 16 ? 3 : max(sure, whole > 10 ? 2 : (whole > 0 ? 1 : 0)), late: late)
    }

    private static let endings: Set<String> = ["s", "es", "e", "y", "ed", "er", "ing", "ate", "ize"]

    private func weight(_ w: String) -> Int {
        var w = w
        guard w.withUTF8({ word in all.withUnsafeBytes { memmem($0.baseAddress, $0.count, word.baseAddress, word.count) != nil } }) else { return 0 }
        if name == w || id == w { return 12 }
        // The same word in another form: "Pixelate" for "pixel", "Trails" for "trail".
        if name.hasPrefix(w), SearchText.endings.contains(String(name.dropFirst(w.count))) { return 10 }
        if words(name, w) { return 9 }
        // The name of a group means all that is in it.
        if wholeGroups.contains(w) { return 9 }
        if tags.contains(w) { return 8 }
        if begins(name, w) { return 7 }
        if name.contains(w) || id.contains(w) { return 6 }
        if tags.contains(where: { $0.hasPrefix(w) }) { return 5 }
        if tags.contains(where: { $0.contains(" " + w) }) { return 4 }
        if begins(group, w) { return 3 }
        if begins(about, w) { return 2 }
        return begins(more, w) ? 1 : 0
    }

    /// It is one of the words in it.
    private func words(_ s: String, _ w: String) -> Bool { (" " + s + " ").contains(" " + w + " ") }
    /// One of the words in it begins like this.
    private func begins(_ s: String, _ w: String) -> Bool { s.hasPrefix(w) || s.contains(" " + w) }
}

public extension EffectDef {
    /// Falling, burning or glowing things on nothing, to lie over a picture.
    var isOverlay: Bool { kind == .generator && tags.contains("overlay") }

    /// The preset that is called what somebody looks for: "chipmunk" brings Pitch with “Chipmunk”, "soft glow" Glow with “Soft”.
    /// nil when the words only say what the effect is.
    func preset(for words: SearchWords) -> EffectPreset? {
        func split(_ s: String) -> [String] { SearchWords.plain(s).split(separator: " ").map(String.init) }
        // (All that lies over a picture falls or floats: “falling snow” is no “Falling Ash”.)
        let all = words.list, own = split(name) + (isOverlay ? ["falling", "flying", "floating"] : []), left = all.filter { !own.contains($0) }
        guard !left.isEmpty else { return nil }
        let named = presets.map { (preset: $0, words: split($0.name)) }
        return named.first { SearchWords.whole($0.preset.name.lowercased()) == words.whole }?.preset
            ?? named.first { $0.words.allSatisfy(all.contains) }?.preset
            ?? named.first { p in left.allSatisfy { w in p.words.contains { $0 == w || w.count > 2 && $0.hasPrefix(w) } } }?.preset
    }
}
