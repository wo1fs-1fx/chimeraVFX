import CoreText
import Foundation

/// Keeps the words of a line apart. The font that comes with the app has little room between them, and where letters lean away from each other its
/// kerning takes half of that away: "THANK YOU" would read as one word.
public enum WordSpace {
    /// - Parameters:
    ///   - gap: what every space gets on top of its own width.
    ///   - tracking: what every letter gets.
    ///   - holds: kerning takes no more than a seventh of a space away. Fonts that aren't ours are left alone.
    public static func open(_ line: NSMutableAttributedString, by gap: Double, tracking: Double = 0, holds: Bool) {
        let units = Array(line.string.utf16), kern = NSAttributedString.Key(kCTKernAttributeName as String), spaces = units.indices.filter { units[$0] == 0x20 || units[$0] == 0xA0 }
        guard !spaces.isEmpty else { return }
        func give(_ i: Int, _ x: Double) { line.addAttribute(kern, value: x, range: NSRange(location: i, length: 1)) }
        if gap != tracking { for i in spaces { give(i, gap) } }
        guard holds else { return }
        // How far each letter goes, and how far it would without kerning.
        var goes = [Double](repeating: 0, count: units.count), own = goes
        for run in CTLineGetGlyphRuns(CTLineCreateWithAttributedString(line)) as? [CTRun] ?? [] {
            let n = CTRunGetGlyphCount(run)
            guard n > 0, let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { continue }
            var ids = [CGGlyph](repeating: 0, count: n), steps = [CGSize](repeating: .zero, count: n), bare = steps, at = [CFIndex](repeating: 0, count: n)
            CTRunGetGlyphs(run, CFRange(), &ids)
            CTRunGetAdvances(run, CFRange(), &steps)
            CTRunGetStringIndices(run, CFRange(), &at)
            CTFontGetAdvancesForGlyphs(font as! CTFont, .horizontal, ids, &bare, n)
            for i in 0..<n where units.indices.contains(at[i]) { goes[at[i]] += Double(steps[i].width); own[at[i]] += Double(bare[i].width) }
        }
        for i in spaces {
            let before = i > 0 ? own[i - 1] + tracking - goes[i - 1] : 0, lost = max(0, before) + own[i] + gap - goes[i], most = 0.15 * own[i]
            if lost > most + 0.001, lost < own[i] * 1.5 { give(i, gap + lost - most) }
        }
    }
}
