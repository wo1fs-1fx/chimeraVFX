import EditCore
import Foundation

/// Movements by the words people, style sheets and other editors have for them: "bounceIn", "fadeInUp", "slide in from left", "slow zoom out",
/// "word by word", "fade in and out".
enum MotionWords {
    /// What means one certain movement as a whole.
    private static let phrases = """
        Fade In: in, intro, fade on, soft in
        Fade Out: out, outro, fade away, vanish
        Rise: rise in, reveal
        Drop: fall in
        Slide from Left: slide, slide in, swipe, swipe in, glide in, move in
        Slide to Left: slide out, swipe out, glide out, move out
        Whip In: whoosh, swoosh, swish, light speed in
        Whip Out: whoosh out, swoosh out, light speed out
        Soft Pop: scale, scale in, scale up, grow, grow in, back in
        Soft Shrink: scale out, scale down, back out, shrink out
        Pop: bounce in, pop up, spring up
        Pop Out: bounce out
        Elastic: spring in, springy
        Zoom Out: stomp, slam, slam in
        Spin In: rotate in, roll in, twirl in
        Spin Out: rotate out, roll out, twirl out
        Spin 360: rotate 360, full spin, full turn
        Flip In: flip in x, flip in y, card flip
        Flip Out: flip out x, flip out y
        Unfold: open up
        Blur In: focus in, come into focus
        Blur Out: focus out, defocus
        Typewriter: type, type on, type in, letter by letter
        Delete Text: type off, backspace
        Words Pop: word by word, karaoke
        Draw On: write on, draw, draw in
        Draw Off: draw out
        Shake: shake x, shake y, jitter, vibrate, vibration, rattle, tremble, rumble
        Wiggle: head shake, shake head
        Rubber Band: jello, jelly
        Pulse: glow pulse, throb, pulsate
        Punch Zoom: punch in, zoom punch, kick, impact
        Jump: hop
        Look Here: attention, attention seeker
        Slow Push In: push, slow zoom, slow zoom in, zoom in slowly, slowly zoom in, camera zoom, camera zoom in, dolly in, dolly zoom, camera push in
        Slow Pull Out: slow zoom out, zoom out slowly, slowly zoom out, camera zoom out, dolly out, pull back, camera pull out
        Pan Right: pan, camera pan
        Handheld: shaky cam, shaky camera
        Drift: drifting, slow drift
        Float: floating, levitate, hovering, bobbing
        Sway: swaying, pendulum
        Breathe: breathing
        Spin: spinning, rotating, keep spinning, spin forever
        Beat Pulse: beat, pulse to the beat, bounce to the beat, audio pulse
        Blink: blinking
        Marquee: crawl, news ticker
        """
    private static let byPhrase = Words.read(phrases)

    /// What a word stands for when a clip arrives and when it leaves.
    private static let ways: [(words: Set<String>, arrive: String, leave: String)] = [
        (["fade", "dissolve", "appear", "disappear", "vanish"], "Fade In", "Fade Out"),
        (["slide", "fly", "move", "enter", "exit", "swipe", "swoop", "glide"], "Slide from Left", "Slide to Left"),
        (["rise", "ascend"], "Rise", "Rise Out"),
        (["drop", "fall", "descend"], "Drop", "Drop Out"),
        (["bounce", "bouncing"], "Bounce Drop", "Pop Out"),
        (["pop", "overshoot", "back"], "Pop", "Pop Out"),
        (["elastic", "spring", "springy", "boing", "jelly"], "Elastic", "Stretch Out"),
        (["zoom", "scale", "grow", "enlarge", "expand"], "Zoom In", "Zoom Away"),
        (["shrink", "minimize"], "Zoom Out", "Soft Shrink"),
        (["spin", "rotate", "rotation", "roll", "twirl", "whirl"], "Spin In", "Spin Out"),
        (["flip"], "Flip In", "Flip Out"), (["swing"], "Swing In", "Swing Out"), (["stretch"], "Stretch In", "Stretch Out"), (["fold", "unfold"], "Unfold", "Fold Up"),
        (["blur", "focus", "defocus"], "Blur In", "Blur Out"), (["glitch", "glitchy"], "Glitch In", "Glitch Out"), (["whip", "whoosh", "swish"], "Whip In", "Whip Out"),
        (["type", "typing", "typed", "typewriter"], "Typewriter", "Delete Text"),
        (["letter", "letters", "character", "characters", "char", "chars"], "Letters Rise", "Letters Sink"),
        (["word", "words"], "Words Pop", "Words Pop Out"), (["line", "lines"], "Lines Slide", "Lines Slide Out"), (["tracking"], "Tracking Close", "Tracking Open"),
        (["draw", "write", "stroke"], "Draw On", "Draw Off"),
    ]
    /// Words that name a movement in the middle of a clip, or one that goes on over all of it.
    private static let others: [String: String] = [
        "push": "Slow Push In", "dolly": "Slow Push In", "creep": "Slow Push In", "pull": "Slow Pull Out", "kenburns": "Ken Burns", "shake": "Shake", "jitter": "Shake", "vibrate": "Shake", "tremble": "Shake",
        "rattle": "Shake", "earthquake": "Shake", "punch": "Punch Zoom", "throb": "Pulse", "pulsate": "Pulse", "pulsing": "Pulse", "beat": "Beat Pulse", "breathing": "Breathe", "flicker": "Blink", "blinking": "Blink", "strobe": "Blink",
        "hover": "Float", "levitate": "Float", "floating": "Float", "swaying": "Sway", "spinning": "Spin", "rotating": "Spin", "tada": "Look Here", "headshake": "Wiggle",
    ]
    private static let sides: [String: String] = ["left": "Left", "right": "Right", "up": "Top", "down": "Bottom", "top": "Top", "bottom": "Bottom", "above": "Top", "below": "Bottom"]
    private static let slow: Set<String> = ["slow", "slowly", "gradual", "gradually", "gentle", "gently", "subtle", "slight", "slightly", "steady", "camera", "continuous", "long"]
    private static let away: Set<String> = ["out", "exit", "leave", "off", "away", "disappear", "vanish", "hide", "close"]
    private static let filler: Set<String> = ["in", "on", "from", "to", "the", "by", "with", "and", "then", "a", "an", "of", "it", "into", "simple", "smooth", "smoothly", "soft", "softly", "quick", "quickly", "fast", "small", "big", "text", "title",
                                              "clip", "animation", "animated", "animate", "effect", "motion", "movement", "entrance", "intro", "outro", "start", "end", "screen", "side", "frame", "style", "preset"]

    private static let known = ways.reduce(into: Set(others.keys)) { $0.formUnion($1.words) }

    /// The words of a name, each as it is known here: "slides in", "flies in", "fading", "popped".
    private static func words(_ s: [String]) -> [String] {
        s.map { w in
            func cut(_ n: Int, _ more: String = "") -> String { w.dropLast(n) + more }
            let forms = w.hasSuffix("ies") ? [cut(3, "y")] : w.hasSuffix("s") ? [cut(1)] : w.hasSuffix("ing") ? [cut(3), cut(3, "e"), cut(4)] : w.hasSuffix("ed") ? [cut(2), cut(1), cut(3)] : []
            return known.contains(w) ? w : forms.first(where: known.contains) ?? w
        }
    }

    /// The words that name a movement, without those that only say how it should be: "gentle float", "shake it hard", "handheld camera".
    static func core(_ s: String) -> String {
        words(Op.words(s)).filter { !filler.contains($0) && !slow.contains($0) && !["hard", "strong", "strongly", "heavy", "heavily", "light", "lightly", "little", "nice", "nicely"].contains($0) }.joined(separator: " ")
    }

    /// "fade", "Fade effect": without a word about which of the two.
    static func isBareFade(_ s: String) -> Bool { let w = words(Op.words(s)).filter { !["effect", "animation", "motion", "a", "the", "smooth", "soft"].contains($0) }; return w == ["fade"] }

    private static let length = #"(?i)\s*\(?\b((for|over|in|within|lasting|during)\s+)?\d+(\.\d+)?\s*(s|sec|secs|seconds?|ms|milliseconds?)\b\)?"#

    /// Movements with how long each takes: "fade in 1s, fade out 2s", "slide in over 0.5 seconds and fade out for 1s".
    static func timed(_ s: String) -> [(name: String, long: Double?)] {
        s.components(separatedBy: CharacterSet(charactersIn: ",;")).flatMap { part -> [String] in
            // (“Fade in and out 1s” is one length for both.)
            let twice = part.range(of: length + ".*?" + length.dropFirst(4), options: .regularExpression) != nil
            return twice ? part.replacingOccurrences(of: #"(?i)\s+(and|then|&)\s+"#, with: ",", options: .regularExpression).components(separatedBy: ",") : [part]
        }.map(alone)
    }

    private static let begin = #"(?i)\s*\(?\b(at|after)\s+(\d+:)?\d+(\.\d+)?(\s*(s|sec|secs|seconds?))?\)?(?=\s*$|\s+(and|then|for|over|with|lasting)\b)"#

    /// “Pulse at 2s”: when it begins.
    static func moment(_ s: String) -> (name: String, at: JSON?) {
        guard let r = s.range(of: begin, options: .regularExpression), let n = s[r].range(of: #"[\d:.]*\d"#, options: .regularExpression), case let name = s.replacingCharacters(in: r, with: "").trimmingCharacters(in: .whitespaces), !name.isEmpty else { return (s, nil) }
        return (name, Double(s[r][n]).map(JSON.number) ?? .string(String(s[r][n])))
    }

    /// One movement without how long it takes.
    private static func alone(_ s: String) -> (name: String, long: Double?) {
        // (When it begins is no length.)
        if let r = s.range(of: begin, options: .regularExpression) { let x = alone(s.replacingCharacters(in: r, with: "")); return (x.name + s[r], x.long) }
        guard let r = s.range(of: length, options: .regularExpression), let n = s[r].range(of: #"\d+(\.\d+)?"#, options: .regularExpression), let x = Double(s[r][n]), x > 0 else { return (s.trimmingCharacters(in: .whitespaces), nil) }
        // (The “in” of “fade in 1 s” belongs to the fade, that of “spin 360 in 2 s” to the time.)
        let before = s[..<r.lowerBound], last = words(Op.words(String(before))).last ?? ""
        let isIn = s[r].range(of: #"(?i)\bin\s"#, options: .regularExpression) != nil && ways.contains { $0.words.contains(last) }
        let name = (before + (isIn ? " in" : "") + s[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? (s, nil) : (name, s[r].range(of: "(?i)m(illi)?s", options: .regularExpression) == nil ? x : x / 1000)
    }

    /// Whether somebody says that nothing should move.
    static func isNone(_ s: String) -> Bool { ["", "none", "no", "nothing", "static", "still", "off", "false"].contains(Easing.key(s)) }

    /// The movement that a phrase or a direction stands for without any doubt.
    static func sure(_ s: String) -> String? {
        let k = Easing.key(s), bare = ["animation", "effect", "motion"].filter { k.hasSuffix($0) && k.count > $0.count }.map { String(k.dropLast($0.count)) }
        return ([k] + bare).compactMap { byPhrase[$0] }.first ?? travel(s)
    }

    /// "slideInLeft", "fly out to the top", "fade in up": what comes from somewhere or goes somewhere, in the words of other tools.
    private static func travel(_ name: String) -> String? {
        let (rest, found) = Way.take(words(Way.words(name))), quiet: Set<String> = ["the", "text", "title", "clip", "camera", "animation", "motion", "effect", "smooth", "smoothly", "slow", "slowly", "fast", "quick", "quickly", "gently", "big", "speed"]
        let verbs = rest.filter { !quiet.contains($0) }
        guard let way = found, let v = way.going, verbs.count < 2, v.x == 0 || v.y == 0 else { return nil }
        let out = way.opens == false, from = v.x < 0 ? "Right" : v.x > 0 ? "Left" : v.y < 0 ? "Bottom" : "Top", to = v.x < 0 ? "Left" : v.x > 0 ? "Right" : v.y < 0 ? "Top" : "Bottom"
        let verb = verbs.first ?? "slide"
        if v.x == 0, ["fade", "rise", "float", "drop", "fall", "appear"].contains(verb) { return v.y < 0 ? (out ? "Rise Out" : "Rise") : out ? "Drop Out" : "Drop" }
        if verb == "bounce", v.y > 0, !out { return "Bounce Drop" }
        switch verb {
        case "pan": return "Pan \(v.y < 0 ? "Up" : v.y > 0 ? "Down" : to)"
        case "zoom": return way.opens == nil ? nil : out ? "Zoom Away" : "Zoom In"
        case "spin", "rotate", "roll", "twirl": return way.opens == nil ? nil : out ? "Spin Out" : "Spin In"
        case "flip": return way.opens == nil ? nil : out ? "Flip Out" : "Flip In"
        case "slide", "fly", "move", "swipe", "sweep", "glide", "push", "come", "go", "shift", "whip", "light", "fade", "bounce", "back":
            if way.opens == nil, way.lead == nil { return way.goes && v.x == 0 ? "Slide from \(from)" : nil }
            return out || (way.opens == nil && way.lead == .to) ? "Slide to \(to)" : "Slide from \(from)"
        default: return nil
        }
    }

    /// "slide left" can be coming in from there or going there.
    static func unclear(_ name: String) -> (from: String, to: String)? {
        let (rest, way) = Way.take(Way.words(name))
        guard let w = way, let v = w.side, w.lead == nil, w.opens == nil, travel(name) == nil, rest.count < 2, rest.first.map({ ["slide", "fly", "move", "swipe", "sweep", "glide", "push", "whip", "bounce", "fade"].contains($0) }) ?? true, v.x == 0 || v.y == 0 else { return nil }
        let side = v.x < 0 ? "Left" : v.x > 0 ? "Right" : v.y < 0 ? "Top" : "Bottom"
        return ("Slide from \(side)", "Slide to \(side)")
    }

    /// What the phrases lead to, for a test that all of it exists.
    static var all: [(word: String, name: String)] { byPhrase.map { ($0.key, $0.value) } }

    /// “Slide in from the right and fade out” are two ways, each with its own words. Nothing in it for “fade in and out”, which is one for both ends.
    private static func apart(_ w: [String]) -> [String]? {
        func isWay(_ x: String) -> Bool { ways.contains { $0.words.contains(x) } }
        func isLink(_ x: String) -> Bool { x == "and" || x == "then" }
        func leaves(_ x: ArraySlice<String>) -> Bool { !away.isDisjoint(with: x) }
        let i = w.firstIndex(of: "in"), o = w.firstIndex(of: "out"), between = i.flatMap { i in o.map { w[(min(i, $0) + 1)..<max(i, $0)] } }
        if between?.allSatisfy(isLink) ?? false { return [] }
        let link = w.indices.last { isLink(w[$0]) && w[..<$0].contains(where: isWay) && w[$0...].contains(where: isWay) && leaves(w[..<$0]) != leaves(w[$0...]) }
        guard let cut = link ?? between.map({ $0.contains(where: isWay) ? $0.lastIndex(where: isLink) ?? $0.lastIndex(where: isWay) ?? $0.endIndex : $0.endIndex }) else { return nil }
        let first = w[..<cut].filter { !isLink($0) }, second = w[cut...].filter { !isLink($0) }
        // (“In from the left and out to the right” moves the same way at both ends.)
        let both = [first, second.contains(where: isWay) ? second : [first.last(where: isWay)].compactMap { $0 } + second].compactMap { meant($0.joined(separator: " ")).first }
        return both.count == 2 ? both : between == nil ? nil : []
    }

    /// The names of the movements that are meant; two for "fade in and out", none when there is a word that says something else.
    static func meant(_ s: String) -> [String] {
        if let n = sure(s) { return [n] }
        // "ease in" at the end of a name is about its speed.
        let w = words(Op.words(s)).filter { !["ease", "easing"].contains($0) }, set = Set(w)
        guard !w.isEmpty else { return [] }
        if let n = others[w.joined()] { return [n] }
        let known = w.compactMap { x in ways.first { $0.words.contains(x) } }, extra = w.compactMap { others[$0] }
        guard set.allSatisfy({ x in filler.contains(x) || slow.contains(x) || away.contains(x) || sides[x] != nil || others[x] != nil || x == "pan" || ways.contains { $0.words.contains(x) } }) else { return [] }
        let leaving = !set.isDisjoint(with: away), side = w.compactMap { sides[$0] }.first
        // (A whip pan is a transition.)
        if set.contains("pan"), set.contains("whip") { return [] }
        if set.contains("pan") { return ["Pan " + (side.map { ["Top": "Up", "Bottom": "Down"][$0] ?? $0 } ?? "Right")] }
        // A word at a time says more than how each of them comes.
        guard let way = known.first(where: { $0.arrive.hasPrefix("Words") || $0.arrive.hasPrefix("Letters") || $0.arrive.hasPrefix("Lines") }) ?? known.first else { return extra.first.map { [$0 == "Slow Push In" && leaving ? "Slow Pull Out" : $0] } ?? [] }
        if let two = apart(w) { return two.isEmpty ? [way.arrive, way.leave] : two }
        if way.arrive == "Zoom In", !set.isDisjoint(with: slow) { return [leaving ? "Slow Pull Out" : "Slow Push In"] }
        guard let side else { return [leaving ? way.leave : way.arrive] }
        switch way.arrive {
        // "fadeInUp" comes from below, "slide in from top" from above; on the way out it goes there.
        case "Slide from Left":
            let from = set.contains("from") || set.contains("top") || set.contains("bottom") ? side : ["Top": "Bottom", "Bottom": "Top"][side] ?? side
            return [leaving ? "Slide to \(side)" : "Slide from \(from)"]
        case "Fade In": return [leaving ? ["Top": "Rise Out", "Bottom": "Drop Out"][side] ?? "Slide to \(side)" : ["Top": "Rise", "Bottom": "Drop"][side] ?? "Slide from \(side)"]
        default: return [leaving ? way.leave : way.arrive]
        }
    }
}
