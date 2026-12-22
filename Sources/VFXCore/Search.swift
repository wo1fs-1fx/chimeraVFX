import Foundation

/// The words of a search. "make it look like foggy vhs" asks for two things: vhs, and foggy or what that word comes from.
public struct SearchWords: Sendable {
    /// All of them together, to find what is called by several words.
    let whole: String
    let areSeveral: Bool
    let parts: [(word: String, stem: String?)]

    public init(_ query: String) {
        let words = SearchWords.telling(SearchWords.plain(query)), long = words.filter { $0.count > 1 || $0.first!.isNumber }
        // (The x of "x-ray" is in many words.)
        parts = (long.isEmpty ? words : long).map { ($0, SearchWords.stem($0)) }
        whole = SearchWords.whole(words)
        areSeveral = words.count > 1
    }

    public var isEmpty: Bool { parts.isEmpty }
    public var list: [String] { parts.map(\.word) }

    private static let filler: Set<String> = [
        "a", "add", "an", "and", "as", "clip", "clips", "effect", "effects", "filter", "filters", "footage", "for", "from", "i", "in", "it", "like", "look", "looks", "make",
        "me", "my", "of", "on", "or", "please", "some", "something", "style", "that", "the", "this", "to", "video", "videos", "want", "with",
    ]

    /// Small letters, and one space between words: "8-bit" is "8 bit".
    static func plain(_ s: String) -> String { s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }

    /// The words without those that say nothing. When there are no others, they count.
    private static func telling(_ plain: String) -> [String] {
        let all = plain.split(separator: " ").map(String.init), some = all.filter { !filler.contains($0) }
        return some.isEmpty ? all : some
    }

    /// The same without spaces: "fish eye" and "fisheye", "black and white" and "Black & White", "lower third" and "Lower Thirds" are one.
    static func whole(_ plain: String) -> String { whole(telling(plain)) }
    private static func whole(_ words: [String]) -> String { let s = words.joined(); return s.count > 3 && s.hasSuffix("s") ? String(s.dropLast()) : s }

    /// What a word begins like without its ending: "foggy" and "fogs" as "fog", "flickering" as "flicker", "noisy" as "nois", which "noise" begins with, too.
    /// (In "speed" and "bleed" there is no ending.)
    public static func stem(_ w: String) -> String? {
        guard !w.hasSuffix("eed"), let end = ["ing", "ed", "y", "s"].first(where: { w.hasSuffix($0) && w.count > $0.count + 2 }) else { return nil }
        var s = w.dropLast(end.count)
        if s.count > 3, let l = s.last, s.dropLast().last == l, !"aeiouls".contains(l) { s.removeLast() }
        return String(s)
    }
}

/// What can be found of anything that has a name: effects, titles, movements, looks, files. App and agents search by this.
public struct SearchText: Sendable {
    private let name: String, id: String, tags: [String], about: String, group: String, more: String
    private let wholeName: String, wholeTags: Set<String>, wholeGroups: Set<String>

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
    }

    public init(_ d: EffectDef) {
        self.init(d.name, id: d.id, tags: d.tags, about: d.about, groups: [d.category.name, d.category.rawValue], more: d.params.map(\.name) + d.presets.map(\.name))
    }

    /// How many of the words are in it, and how well it fits: the name counts most, then what people call it, then the description.
    /// `late` tells apart what fits equally well: the name and the first tags say best what it is.
    public func fit(_ q: SearchWords) -> (found: Int, score: Int, late: Int) {
        var found = 0, score = 0, late = 0
        for w in q.parts {
            let s = max(weight(w.word), w.stem.map { weight($0) - 1 } ?? 0)
            guard s > 0 else { continue }
            let like = [w.word] + (w.stem.map { [$0] } ?? [])
            found += 1; score += s
            late += like.contains { begins(name, $0) } ? 0 : (tags.firstIndex { t in like.contains { begins(t, $0) } } ?? tags.count) + 1
        }
        // The more of the words the better, and best when all of them together are the name, a group or a tag.
        score += 3 * max(0, found - 1)
        let whole = wholeName == q.whole ? 16 : (wholeGroups.contains(q.whole) ? 14 : (wholeTags.contains(q.whole) ? 10 : 0))
        if whole > 0, found == 0 || q.areSeveral { found = q.parts.count; score += whole }
        return (found, score, late)
    }

    private func weight(_ w: String) -> Int {
        if name == w || id == w { return 12 }
        if words(name, w) { return 9 }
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
