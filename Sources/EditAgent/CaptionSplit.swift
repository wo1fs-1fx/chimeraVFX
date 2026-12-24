import EditCore
import EditRender
import Foundation

extension Captions.Cue {
    /// Shows a few words at a time. Each group comes when its words are said, where that is known; otherwise it gets time by its number of letters.
    func split(words n: Int) -> [Captions.Cue] {
        let all = text.split(whereSeparator: { " \n".contains($0) }).map(String.init)
        guard n > 0, all.count > n else { return [self] }
        // Even groups look better than a single word left over.
        let count = Int((Double(all.count) / Double(n)).rounded(.up)), size = Double(all.count) / Double(count)
        func edge(_ i: Int) -> Int { Int((Double(i) * size).rounded()) }
        let groups = (0..<count).map { edge($0)..<edge($0 + 1) }.filter { !$0.isEmpty }
        if words.count == all.count {
            return groups.enumerated().map { i, g in
                // Until the next group comes, so that nothing flickers between them.
                let next = i + 1 < groups.count ? words[groups[i + 1].lowerBound].start : end
                return Captions.Cue(start: words[g.lowerBound].start, end: max(words[g.upperBound - 1].end, next), text: all[g].joined(separator: " "), words: Array(words[g]))
            }
        }
        let texts = groups.map { all[$0].joined(separator: " ") }, letters = texts.map { Double($0.count + 2) }, sum = letters.reduce(0, +)
        var t = start
        return zip(texts, letters).map { s, l in
            let d = (end - start) * l / sum
            defer { t += d }
            return Captions.Cue(start: t, end: t + d, text: s)
        }
    }
}
