import VFXCore

/// Movements by the words people, style sheets and other editors have for them: "bounceIn", "fadeInUp", "slide in from left", "slow zoom out",
/// "word by word", "fade in and out".
enum MotionWords {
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
    private static let slow: Set<String> = ["slow", "slowly", "gradual", "gradually", "gentle", "gently", "subtle", "steady", "camera", "continuous", "long"]
    private static let away: Set<String> = ["out", "exit", "leave", "off", "away", "disappear", "vanish", "hide", "close"]
    private static let filler: Set<String> = ["in", "on", "from", "to", "the", "by", "with", "and", "a", "an", "of", "it", "into", "simple", "smooth", "smoothly", "soft", "softly", "quick", "quickly", "fast", "small", "big", "text", "title",
                                              "clip", "animation", "animated", "animate", "effect", "motion", "movement", "entrance", "intro", "outro", "start", "end", "screen", "side", "frame", "style", "preset"]

    /// Whether somebody says that nothing should move.
    static func isNone(_ s: String) -> Bool { ["", "none", "no", "nothing", "static", "still", "off", "false"].contains(Easing.key(s)) }

    /// The names of the movements that are meant; two for "fade in and out", none when there is a word that says something else.
    static func meant(_ s: String) -> [String] {
        // "ease in" at the end of a name is about its speed.
        let w = Op.words(s).filter { !["ease", "easing"].contains($0) }, set = Set(w)
        guard !w.isEmpty else { return [] }
        if let n = others[w.joined()] { return [n] }
        let known = w.compactMap { x in ways.first { $0.words.contains(x) } }, extra = w.compactMap { others[$0] }
        guard set.allSatisfy({ x in filler.contains(x) || slow.contains(x) || away.contains(x) || sides[x] != nil || others[x] != nil || x == "pan" || ways.contains { $0.words.contains(x) } }) else { return [] }
        let leaving = !set.isDisjoint(with: away), side = w.compactMap { sides[$0] }.first
        if set.contains("pan") { return ["Pan " + (side.map { ["Top": "Up", "Bottom": "Down"][$0] ?? $0 } ?? "Right")] }
        // A word at a time says more than how each of them comes.
        guard let way = known.first(where: { $0.arrive.hasPrefix("Words") || $0.arrive.hasPrefix("Letters") || $0.arrive.hasPrefix("Lines") }) ?? known.first else { return extra.first.map { [$0 == "Slow Push In" && leaving ? "Slow Pull Out" : $0] } ?? [] }
        if set.contains("in"), set.contains("out") { return [way.arrive, way.leave] }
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
