import EditCore
import Foundation

/// How clips arrive. Everything ends exactly where the clip rests.
enum MotionIn {
    static let all: [Move] = calm + slides + pops + space + looks + [draw] + letters

    private static let calm: [Move] = [
        Move("fadeIn", "Fade In", .enter, 0.5, "Appears softly. The quiet choice that always works.", tags: ["appear", "dissolve", "soft"], kinds: Move.pictures.union([.adjustment]))
            .keys { _ in [.opacity([(0, 0, .fade), (1, 1, .end)])] },
        Move("riseIn", "Rise", .enter, 0.8, "Comes up a little from below while it fades in. The standard for clean titles.", tags: ["fade up", "slide up", "elegant"])
            .keys { s in [.move([(0, 0, 90 * s.u, .arrive), (1, 0, 0, .end)]), .appear(by: 0.5)] },
        Move("dropIn", "Drop", .enter, 0.85, "Comes down from above and gives a little as it lands.", tags: ["fall", "from above", "land"])
            .keys { s in [.move([(0, 0, -130 * s.u, .attack), (0.5, 0, s.fills ? 0 : 9 * s.u, .swing), (1, 0, 0, .end)]), .appear(by: 0.35)] },
    ]

    private static let slides: [Move] = [
        slide("slideFromLeft", "Slide from Left", -1, 0, "the left"), slide("slideFromRight", "Slide from Right", 1, 0, "the right"),
        slide("slideFromTop", "Slide from Top", 0, -1, "above"), slide("slideFromBottom", "Slide from Bottom", 0, 1, "below"),
        Move("whipIn", "Whip In", .enter, 0.6, "Shoots in from the left with motion blur, leans into the stop and settles.", tags: ["fast", "swish", "energetic", "smear"])
            .keys { s in
                let far = s.away(-1, 0), k = s.spring
                return [.move([(0, far.x, far.y, .attack), (0.5, 38 * k * s.u, 0, .swing), (0.76, -9 * k * s.u, 0, .swing), (1, 0, 0, .end)], fixed: true),
                        .skew([(0, 14, .turn), (0.55, -9 * k, .swing), (0.78, 3 * k, .swing), (1, 0, .end)])]
            }.set { $0.blur = true; $0.hide = [(0, .swing), (0.5, .swing), (0.77, .swing), (1, .end)] },
    ]

    private static func slide(_ id: String, _ name: String, _ x: Double, _ y: Double, _ word: String) -> Move {
        Move(id, name, .enter, 0.9, "Glides into the frame from \(word) and takes its time to stop.", tags: ["fly in", "push in", "enter"])
            .keys { s in let far = s.away(x, y); return [.move([(0, far.x, far.y, .settle), (1, 0, 0, .end)], fixed: true)] }
            .set { $0.blur = true }
    }

    private static let pops: [Move] = [
        Move("softPop", "Soft Pop", .enter, 0.6, "Grows the last bit with a hint of a spring. Friendly, for anything.", tags: ["scale", "gentle", "app"])
            .keys { _ in [.scale([(0, 0.84, .attack), (0.46, 1.028, .swing), (1, 1, .end)]), .appear(by: 0.35)] },
        Move("popIn", "Pop", .enter, 0.6, "Jumps up from nothing, a little too big, then settles.", tags: ["bouncy", "scale", "sticker", "social"])
            .keys { s in [.scale([(0, 0, .attack), (0.4, 1.14, .swing), (0.69, s.fills ? 1 : 0.968, .swing), (1, 1, .end)]), .appear(by: 0.12)] }.set { $0.blur = true },
        Move("elasticIn", "Elastic", .enter, 1.2, "Springs up and wobbles to rest like rubber.", tags: ["spring", "boing", "jelly", "playful"])
            .keys { s in [.scale([(0, 0, .attack), (0.21, 1.24, .swing), (0.38, s.fills ? 1 : 0.89, .swing), (0.55, 1.06, .swing), (0.74, s.fills ? 1 : 0.974, .swing), (1, 1, .end)]), .appear(by: 0.08)] }.set { $0.blur = true },
        Move("stretchIn", "Stretch In", .enter, 0.7, "Shoots up tall and thin from its lower edge, squashes and settles.", tags: ["squash", "cartoon", "rubber"])
            .keys { s in let k = s.spring; return s.planted([(0, 0.55, 1.75, .attack), (0.4, 1 + 0.09 * k, 1 - 0.1 * k, .swing), (0.68, 1 - 0.024 * k, 1 + 0.028 * k, .swing), (1, 1, 1, .end)]) + [.appear(by: 0.18)] }
            .set { $0.blur = true; $0.grows = true },
        Move("bounceDrop", "Bounce Drop", .enter, 1.15, "Falls from above the frame and bounces three times, lower each time.", tags: ["ball", "gravity", "playful", "fall"])
            .keys { s in
                // Real gravity: each bounce keeps 45 % of the speed, so it is 20 % as high and lasts 45 % as long as the one before.
                let far = s.away(0, -1), a = far * 0.2025, b = far * 0.041, c = far * 0.0083, low = s.down(0.05), low2 = s.down(0.02)
                return [.move([(0, far.x, far.y, .fall), (0.402, low.x, low.y, .rise), (0.583, a.x, a.y, .fall), (0.764, low2.x, low2.y, .rise), (0.845, b.x, b.y, .fall),
                               (0.927, 0, 0, .rise), (0.963, c.x, c.y, .fall), (1, 0, 0, .end)], fixed: true),
                        // Squashed for a moment each time it touches the ground.
                        .stretch([(0, 1, 1, .even), (0.33, 0.985, 1.02, .fall), (0.402, 1.045, 0.95, .rise), (0.5, 1, 1, .even), (0.71, 1, 1, .fall), (0.764, 1.018, 0.98, .rise), (0.82, 1, 1, .end)])]
            }.set { $0.blur = true },
    ]

    // (What turns around one of its edges can't hide what is behind it by growing. If it fills the frame it only swings to the side where it does.)
    private static let space: [Move] = [
        Move("zoomIn", "Zoom In", .enter, 1.0, "Flies in from far away, out of the middle of the frame.", tags: ["depth", "3d", "distance", "from the back"])
            .keys { s in [.depth([(0, -2.6 * Pose.camera(s.comp), .settle), (1, 0, .end)]), .appear(by: 0.4)] }.set { $0.blur = true },
        Move("zoomOut", "Zoom Out", .enter, 0.9, "Starts close to the camera and falls back into place.", tags: ["land", "scale down", "big to small", "stamp"])
            .keys { _ in [.scale([(0, 1.5, .settle), (1, 1, .end)]), .appear(by: 0.32)] }.set { $0.blur = true },
        Move("spinIn", "Spin In", .enter, 0.9, "Turns in from a small spot and lands with a slight overturn.", tags: ["rotate", "whirl", "twist"])
            .keys { s in [.turn([(0, -200, .attack), (0.62, 7 * s.spring, .swing), (1, 0, .end)]), .scale([(0, 0.2, .attack), (0.62, 1.03, .swing), (1, 1, .end)]), .appear(by: 0.25)] }.set { $0.blur = true; $0.grows = true },
        Move("swingIn", "Swing In", .enter, 1.2, "Swings open like a door, in 3D, and swings itself out.", tags: ["3d", "door", "hinge", "rotate"])
            .keys { s in [.swing([(0, -98, .rise), (0.46, s.fills ? 0 : 16, .swing), (0.7, -6, .swing), (0.87, s.fills ? 0 : 2, .swing), (1, 0, .end)]), .appear(by: 0.1)] + s.hinged(-1, 0, arriving: true) }.set { $0.blur = true },
        Move("flipIn", "Flip In", .enter, 0.9, "Flips upright in 3D around its middle, like a turning card.", tags: ["3d", "card", "rotate"])
            .keys { s in let k = s.spring; return [.tilt([(0, 98, .rise), (0.52, -15 * k, .swing), (0.78, 5 * k, .swing), (1, 0, .end)]), .appear(by: 0.12)] }
            .set { $0.blur = true; $0.hide = [(0, .swing), (0.52, .swing), (0.78, .swing), (1, .end)] },
        Move("unfold", "Unfold", .enter, 1.0, "Folds down from its upper edge, in 3D, like a sheet of paper.", tags: ["3d", "paper", "open", "hinge"])
            .keys { s in [.tilt([(0, -96, .rise), (0.54, s.fills ? 10 : 13, .swing), (0.79, s.fills ? 0 : -4, .swing), (1, 0, .end)]), .appear(by: 0.08)] + s.hinged(0, -1, arriving: true) }.set { $0.blur = true },
    ]

    private static let looks: [Move] = [
        Move("blurIn", "Blur In", .enter, 0.9, "Comes into focus while it fades in.", tags: ["focus", "dreamy", "soft", "defocus"])
            .keys { _ in [.scale([(0, 1.07, .fade), (1, 1, .end)]), .effect("gaussianBlur", "radius", [(0, 60, .fade), (0.9, 0, .end)]), .appear(by: 0.45)] },
        Move("glitchIn", "Glitch In", .enter, 0.5, "Flickers and jumps around before it holds still, like a bad signal.", tags: ["digital", "error", "stutter", "tech"])
            .keys { s in
                let u = s.u
                return [.move([(0, -72 * u, 6 * u, .step), (0.14, 46 * u, -10 * u, .step), (0.27, -20 * u, 0, .step), (0.4, 96 * u, 4 * u, .step), (0.54, -8 * u, -6 * u, .step), (0.67, 28 * u, 0, .step), (0.8, -5 * u, 2 * u, .step), (1, 0, 0, .end)]),
                        .stretch([(0, 1.7, 0.35, .step), (0.14, 1, 1, .step), (0.4, 1.3, 0.85, .step), (0.54, 1, 1.12, .step), (0.67, 1, 1, .end)]),
                        .opacity([(0, 0, .step), (0.07, 1, .step), (0.2, 0, .step), (0.27, 0.8, .step), (0.47, 0.15, .step), (0.54, 1, .end)])]
            },
    ]

    private static let draw = Move("drawOn", "Draw On", .enter, 1.0, "The outline draws itself; a filled shape fills up at the end.", tags: ["trim", "line", "write on", "drawing", "handwriting", "stroke"], kinds: [.shape])
        .keys { s in [.share("trimEnd", [(0, 0, .turn), (1, 1, .end)])] + s.outlined(arriving: true) }

    private static let letters: [Move] = [
        text("typewriter", "Typewriter", 1.2, "Types itself letter by letter, with a cursor.", tags: ["typing", "terminal", "code", "machine"]) { _, _ in
            ["revealEase": "hold", "revealSoft": 0, "cursor": "|"]
        }.set { $0.pace = { max(0.4, Double(Letter.count($0)) / 16) } },
        text("lettersRise", "Letters Rise", 1.1, "Letters come up one after another. Lively and clean.", tags: ["characters", "stagger", "wave"]) { s, n in
            ["animOffset": .point(Vec2(0, Letter.size(s) * 0.55)), "revealEase": "snappy", "revealSoft": Letter.overlap(n.letters, 0.6, s)]
        }.set { $0.pace = { (0.6 + 0.032 * Double(Letter.count($0))).clamped(0.7, 2.4) } },
        text("wordsPop", "Words Pop", 1.0, "Words pop up one by one, the way social captions do.", tags: ["captions", "social", "bouncy", "stagger"]) { s, n in
            ["animBy": "word", "animScale": 55, "animOffset": .point(Vec2(0, Letter.size(s) * 0.14)), "revealEase": "overshoot", "revealSoft": Letter.overlap(n.words, 0.42, s)]
        }.set { $0.pace = { (0.4 + 0.14 * Double(Letter.words($0))).clamped(0.5, 4) } },
        text("wordsFocus", "Words Focus", 1.4, "Words fade in out of a blur, softly overlapping. For calm, serious lines.", tags: ["blur", "elegant", "keynote", "fade"]) { s, n in
            ["animBy": "word", "animOffset": .point(Vec2(0, Letter.size(s) * 0.2)), "animBlur": .number((Letter.size(s) * 0.3).clamped(8, 120)), "revealEase": "easeOut", "revealSoft": Letter.overlap(n.words, 0.8, s)]
        }.set { $0.pace = { (0.8 + 0.1 * Double(Letter.words($0))).clamped(0.9, 4) } },
        text("linesSlide", "Lines Slide", 1.1, "Whole lines slide in from the left, each a moment after the one above.", tags: ["rows", "list", "stagger"]) { s, n in
            ["animBy": "line", "animOffset": .point(Vec2(-150 * s.u, 0)), "revealEase": "snappy", "revealSoft": Letter.overlap(n.lines, 0.8, s)]
        }.set { $0.pace = { (0.75 + 0.14 * Double(Letter.lines($0))).clamped(0.8, 3) } },
        text("lettersCascade", "Letters Cascade", 1.4, "Letters tumble down from above and spring into line.", tags: ["fall", "rain", "playful", "characters"]) { s, n in
            ["animOffset": .point(Vec2(0, -Letter.size(s) * 0.95)), "animRotation": -26, "revealEase": "overshoot", "revealSoft": Letter.overlap(n.letters, 0.6, s)]
        }.set { $0.pace = { (0.7 + 0.04 * Double(Letter.count($0))).clamped(0.9, 3) } },
        text("trackingClose", "Tracking Close", 1.8, "Wide letter spacing closes slowly while the text fades in. Film titles do this.", tags: ["cinematic", "spacing", "elegant", "kerning"]) { s, _ in
            ["animBy": "all", "animTracking": 32, "animBlur": .number((Letter.size(s) * 0.06).clamped(2, 30)), "revealEase": "glide", "revealSoft": 100]
        },
    ]

    private static func text(_ id: String, _ name: String, _ d: Double, _ about: String, tags: [String], _ settings: @escaping @Sendable (Stage, Letter.Counts) -> [String: Value]) -> Move {
        Move(id, name, .enter, d, about, tags: tags + ["text", "letters"], kinds: [.text])
            .keys { _ in [.share("reveal", [(0, 0, .even), (1, 1, .end)])] }
            .set { $0.letters = { s in settings(s, Letter.Counts(s.clip)) } }
    }
}

/// Counting and measuring for text movements.
enum Letter {
    struct Counts {
        let letters: Int, words: Int, lines: Int
        init(_ c: Clip) { letters = Letter.count(c); words = Letter.words(c); lines = Letter.lines(c) }
    }
    static func text(_ c: Clip) -> String { c.prop("text").value.text }
    static func count(_ c: Clip) -> Int { max(1, text(c).count) }
    static func words(_ c: Clip) -> Int { max(1, words(in: text(c)).count) }
    static func lines(_ c: Clip) -> Int {
        let size = c.prop("size").value.number, wrap = c.prop("wrap").value.number
        return max(1, wrap > 0 && size > 0 ? Ruler(text(c), Face(c)).lines(wrap / size * 100).count : text(c).components(separatedBy: "\n").count)
    }
    static func size(_ s: Stage) -> Double { s.clip.prop("size").value.number }

    /// The words of a text, and whether something separates each from the one before. Chinese, Japanese and Thai are written
    /// without spaces: there the system's dictionary knows where words begin, as in the renderer.
    static func words(in text: String) -> [(word: String, spaced: Bool)] {
        text.split(whereSeparator: \.isWhitespace).flatMap { part -> [(word: String, spaced: Bool)] in
            let w = String(part), ns = w as NSString
            guard w.unicodeScalars.contains(where: unspaced), let t = CFStringTokenizerCreate(nil, w as CFString, CFRange(location: 0, length: ns.length), kCFStringTokenizerUnitWord, nil) else { return [(w, true)] }
            var cuts = [0]
            while CFStringTokenizerAdvanceToNextToken(t) != [] {
                let r = CFStringTokenizerGetCurrentTokenRange(t)
                guard r.location != kCFNotFound, r.location < ns.length else { break }
                let first = ns.substring(with: ns.rangeOfComposedCharacterSequence(at: r.location)).unicodeScalars.first
                if let f = first, r.location > 0, !CharacterSet.punctuationCharacters.contains(f), !CharacterSet.symbols.contains(f) { cuts.append(r.location) }
            }
            return cuts.indices.map { i in (ns.substring(with: NSRange(location: cuts[i], length: (i + 1 < cuts.count ? cuts[i + 1] : ns.length) - cuts[i])), i == 0) }
        }
    }
    static func unspaced(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3000...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x323AF: return true
        default: return false
        }
    }

    /// The overlap that gives each of `n` pieces about this many seconds of the whole time. At 0 they take turns; at 100 each takes 92 % of it.
    static func overlap(_ n: Int, _ own: Double, _ s: Stage) -> Value { overlap(n, own, of: s.duration) }
    static func overlap(_ n: Int, _ own: Double, of whole: Double) -> Value {
        let one = 1 / Double(max(1, n)), share = own / max(whole, 0.01)
        return .number(n < 2 ? 100 : ((share - one) / (0.92 - one) * 100).rounded().clamped(0, 100))
    }
}
