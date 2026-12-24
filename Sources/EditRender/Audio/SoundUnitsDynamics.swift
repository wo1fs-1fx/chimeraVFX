import Accelerate
import EditCore
import Foundation

// Sound effects that work on how loud a sound is.

/// Turns a sound up and down by its own level, in steps of 32 samples (0.7 ms). It knows 5 ms ahead what is coming.
final class Dynamics {
    static let delay = SoundUnit.size, step = 32
    /// Seconds a step takes.
    static let time = Double(step) / Mixer.rate
    private static let steps = SoundUnit.size / step

    private let past = Past(delay)
    /// The power of the louder side in the block before last, the last one and the new one.
    private var powers = [Float](repeating: 0, count: 3 * steps)
    private var last: Float?

    /// `gain` gets the level around each step (in dB, a full sine is 0) and gives the change in dB.
    func run(_ l: Samples, _ r: Samples, _ gain: (Double) -> Double) {
        let n = Dynamics.step, steps = Dynamics.steps
        past.add(l, r)
        powers.removeFirst(steps)
        for i in 0..<steps { powers.append(max(Dynamics.power(l + i * n, n), Dynamics.power(r + i * n, n))) }
        l.copy(past.l - Dynamics.delay, SoundUnit.size)
        r.copy(past.r - Dynamics.delay, SoundUnit.size)
        for i in 0..<steps {
            // 11 ms around it.
            let sum = powers[(i + 1)...(i + 2 * steps)].reduce(0, +)
            let g = Float(SoundUnit.gain(gain(Dynamics.decibels(sum / Float(2 * steps)))))
            SoundUnit.scale(l + i * n, r + i * n, Double(last ?? g), Double(g), n)
            last = g
        }
    }

    static func power(_ x: UnsafePointer<Float>, _ n: Int) -> Float {
        var p: Float = 0
        vDSP_measqv(x, 1, &p, vDSP_Length(n))
        return p
    }
    /// The level of a power: a sine at full scale has 0 dB.
    static func decibels(_ power: Float) -> Double { 10 * log10(Double(power) * 2 + 1e-12) }

    /// How much of the way a value goes in one step when it takes `seconds` to get close.
    static func pace(_ seconds: Double) -> Double { seconds <= 0 ? 1 : 1 - exp(-time / seconds) }

    /// The change in dB a compressor makes at a level. It sets in gradually around the threshold.
    static func squeeze(_ level: Double, threshold: Double, ratio: Double, knee: Double = 8) -> Double {
        let over = level - threshold, slope = 1 / max(1, ratio) - 1
        if over <= -knee / 2 { return 0 }
        return over >= knee / 2 ? slope * over : slope * (over + knee / 2) * (over + knee / 2) / (2 * knee)
    }
}

final class CompressorUnit: SoundUnit {
    private let dynamics = Dynamics()
    private var now = 0.0

    override var delay: Int { Dynamics.delay }
    override func memory(_ p: ParamValues) -> Double { 0.03 + (p["attack"] + p["release"]) * 6 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let p = m.to, amount = p["amount"] / 100, isManual = p.bool("manual")
        let threshold = isManual ? p["threshold"] : -8 - 26 * amount, ratio = isManual ? p["ratio"] : 1 + 5 * amount
        let attack = Dynamics.pace(p["attack"]), release = Dynamics.pace(p["release"])
        // What usual peaks lose is given back.
        let up = -Dynamics.squeeze(-10, threshold: threshold, ratio: ratio)
        dynamics.run(l, r) { level in
            let goal = Dynamics.squeeze(level, threshold: threshold, ratio: ratio)
            now += (goal - now) * (goal < now ? attack : release)
            return now + up
        }
        SoundUnit.scale(l, r, SoundUnit.gain(m.from["gain"]), SoundUnit.gain(m.to["gain"]))
        return true
    }
}

final class GateUnit: SoundUnit {
    private let dynamics = Dynamics()
    private var isOpen = false, rest = 0.0, now: Double?

    override var delay: Int { Dynamics.delay }
    override func memory(_ p: ParamValues) -> Double { 0.05 + p["hold"] + p["release"] * 6 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let p = m.to, threshold = p["threshold"], floor = -p["reduction"], hold = p["hold"]
        let attack = Dynamics.pace(p["attack"] / 2), release = Dynamics.pace(p["release"] / 2)
        dynamics.run(l, r) { level in
            // It closes a little below where it opens, so that it doesn't flutter.
            if level > threshold { isOpen = true; rest = hold }
            else if isOpen, level < threshold - 4 { rest -= Dynamics.time; if rest <= 0 { isOpen = false } }
            let goal = isOpen ? 0 : floor, old = now ?? goal
            let new = old + (goal - old) * (goal > old ? attack : release)
            now = new
            return new
        }
        return true
    }
}

final class VoiceUnit: SoundUnit {
    private let filters = Filters(5), sharp = Filters(2), dynamics = Dynamics(), hiss = Stereo(SoundUnit.size)
    /// The level of the last second or so, and what the compressor and the de-esser change, in dB.
    private var slow = VoiceUnit.goal, fast = 0.0, soft = 0.0
    /// What brings the whole recording to the right loudness, in dB.
    private(set) var lift = 0.0
    private static let goal = -14.0

    override var delay: Int { Dynamics.delay }
    override func memory(_ p: ParamValues) -> Double { 3 }

    override func meet(_ voice: Voice, _ p: ParamValues, in plan: SoundPlan, _ pool: SourcePool, waits: Bool) { lift = VoiceUnit.lift(voice, in: plan, pool, waits: waits) }
    static func lift(_ voice: Voice, in plan: SoundPlan, _ pool: SourcePool, waits: Bool) -> Double {
        pool.speech(voice, in: plan, waits: waits).map { (goal - $0).clamped(-12, 32) } ?? 0
    }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size
        filters.set(m) { p in
            let c = p["clarity"] / 100
            return Biquad.qs[2, default: []].map { .highPass(75, q: $0) } + [.peak(280, -5 * c, octaves: 1.3), .peak(3600, 6 * c, octaves: 1.6), .highShelf(9000, 4 * c)]
        }
        filters.run(l, r)

        // In an S nearly all of the sound is high: take part of the highs away while it lasts.
        hiss.l.copy(l, n); hiss.r.copy(r, n)
        sharp.set(Biquad.qs[2, default: []].map { .highPass(5200, q: $0) })
        sharp.run(hiss.l, hiss.r)
        let high = Dynamics.power(hiss.l, n) + Dynamics.power(hiss.r, n), all = Dynamics.power(l, n) + Dynamics.power(r, n)
        let share = Double(high / (all + 1e-9)), isLoud = Dynamics.decibels(high / 2) + lift > -44
        let sharpness = isLoud ? ((share - 0.25) / 0.35).clamped(0, 1) : 0, wanted = -14 * m.to["deEss"] / 100 * sharpness, before = soft
        soft += (wanted - soft) * (wanted < soft ? 0.8 : 0.25)
        for (x, y) in [(hiss.l, l), (hiss.r, r)] { SoundUnit.add(x, to: y, SoundUnit.gain(before) - 1, SoundUnit.gain(soft) - 1) }

        let leveling = m.to["leveling"] / 100, pace = Dynamics.pace(0.5), attack = Dynamics.pace(0.005), release = Dynamics.pace(0.12), goal = VoiceUnit.goal, lift = lift
        dynamics.run(l, r) { level in
            let level = level + lift
            // Between words it goes back to doing nothing, so that it doesn't bring up the room.
            slow += ((level > goal - 26 ? level : goal) - slow) * pace
            let ride = ((goal - slow) * leveling).clamped(-12, 14)
            let less = Dynamics.squeeze(level + ride, threshold: goal, ratio: 1 + 3 * leveling)
            fast += (less - fast) * (less < fast ? attack : release)
            // What that takes from the words is given back.
            return lift + ride + fast + 4 * leveling
        }
        SoundUnit.scale(l, r, SoundUnit.gain(m.from["gain"]), SoundUnit.gain(m.to["gain"]))
        return true
    }
}

// MARK: Ducking

public enum Voices {
    /// The words that make something a voice.
    private static let words: Set<String> = ["voice", "voiceover", "vo", "narration", "narrator", "dialog", "dialogue", "speech", "interview", "talk", "talking", "podcast", "mic", "speaker"]

    /// Whether somebody speaks in a clip, going by its effects and by names, and by what was heard in its file.
    public static func isVoice(_ k: Clip, _ c: Comp, _ p: Project, depth: Int = 0) -> Bool {
        func says(_ name: String?) -> Bool { name?.lowercased().split { !$0.isLetter }.contains { words.contains(String($0)) } ?? false }
        if let isolates = k.effects.last(where: { $0.enabled && $0.type == "voiceIsolation" }) { return isolates.params["keep"]?.value != .text("rest") }
        let file = p.item(k.media)
        // A name somebody gave says more than the one a file came with: a listen can prove that wrong, as with a song called “Talk”.
        if k.effects.contains(where: { $0.type == "voiceBoost" }) || says(c.lane(k.lane).name) || k.name != file?.name && says(k.name) { return true }
        if let inside = p.comp(k.comp) { return depth < 12 && inside.clips.contains { p.isHeard($0, in: inside) && isVoice($0, inside, p, depth: depth + 1) } }
        return file?.spoken ?? says(file?.name)
    }

    /// Whether nobody has listened to a clip yet, so that somebody may be speaking in it. A group is as what is heard in it.
    static func isUnheard(_ k: Clip, _ p: Project, depth: Int = 0) -> Bool {
        guard let inside = p.comp(k.comp) else { return p.item(k.media)?.spoken == nil }
        return depth < 12 && inside.clips.contains { p.isHeard($0, in: inside) && isUnheard($0, p, depth: depth + 1) }
    }

    /// Who a sound gets quieter for when it makes room for `by`: "voice", a lane, or the name of a clip.
    public static func over(_ k: Clip, by: String = "voice", _ c: Comp, _ p: Project) -> [Clip] {
        let plan = SoundPlan(p, c)
        // (Clips that were only cut in two are one here.)
        guard let v = plan.voices.first(where: { $0.clip.id == k.id }) ?? plan.voices.first(where: { $0.clip.media == k.media && $0.clip.lane == k.lane }) else { return [] }
        return DuckingUnit.sources(by, for: v, in: plan).map(\.clip)
    }
}

/// How loud a clip is, for others that make room for it. Worked out in pieces and kept.
final class Envelope {
    static let step = SoundUnit.size
    /// Steps in a piece.
    private static let piece = 128
    /// Effects that change when there is something to hear: a faint voice that is lifted, a loud room that is gone. (Echoes and the like don't
    /// matter, and what makes room itself could go round in circles.)
    private static let telling: Set<String> = ["voiceIsolation", "voiceBoost", "noiseGate", "compressor", "equalizer", "lowCut"]

    private let voice: Voice, make: (Voice) -> (VoicePlayer?, faint: Double)
    /// What plays it, and how many decibels fainter than usual the recording is: it counts as if it were not.
    private lazy var source = make(voice)
    private let lock = NSLock()
    private var pieces: [Int: [Float]] = [:]
    private let sound = Stereo(step * piece)

    init(_ voice: Voice, _ make: @escaping (Voice) -> (VoicePlayer?, faint: Double)) {
        var v = voice
        v.clip.effects.removeAll { !Envelope.telling.contains($0.type) }
        self.voice = v; self.make = make
    }

    /// The level in dB of the steps from number `first` on. False when some of it isn't decoded yet.
    func levels(_ first: Int, _ count: Int, wait: Bool) -> ([Float], Bool) {
        lock.lock(); defer { lock.unlock() }
        var out: [Float] = [], isWhole = true
        out.reserveCapacity(count)
        var i = first
        while i < first + count {
            let k = i.floored(by: Envelope.piece), from = i - k * Envelope.piece, n = min(Envelope.piece - from, first + count - i)
            let (row, whole) = levels(piece: k, wait)
            out += row[from..<(from + n)]
            isWhole = isWhole && whole
            i += n
        }
        return (out, isWhole)
    }

    private func levels(piece k: Int, _ wait: Bool) -> ([Float], Bool) {
        if let p = pieces[k] { return (p, true) }
        let step = Envelope.step, size = step * Envelope.piece, at = k * size
        var row = [Float](repeating: -120, count: Envelope.piece), whole = true
        if at < voice.last, at + size > voice.first, let player = source.0 {
            sound.clear()
            for i in stride(from: 0, to: size, by: MixSession.size) {
                player.render(at + i, wait: wait)
                if !player.add(at + i, sound.l + i, sound.r + i) { whole = false }
            }
            for i in row.indices { row[i] = Float(Dynamics.decibels(max(Dynamics.power(sound.l + i * step, step), Dynamics.power(sound.r + i * step, step))) + source.faint) }
        }
        if whole {
            if pieces.count > 200 { pieces.removeAll() }
            pieces[k] = row
        }
        return (row, whole)
    }
}

final class DuckingUnit: SoundUnit {
    private var others: [Envelope] = []
    private var waits = false
    /// How much a sound counts that lies this many steps before or after now.
    private var weights: [Float] = [], timing: [Double] = []
    private var last: Double?

    override func meet(_ voice: Voice, _ p: ParamValues, in plan: SoundPlan, _ pool: SourcePool, waits: Bool) {
        self.waits = waits
        others = DuckingUnit.sources(p.text("by"), for: voice, in: plan).map { pool.envelope($0, in: plan, waits: waits) }
    }

    /// The clips a clip makes room for.
    static func sources(_ by: String, for voice: Voice, in plan: SoundPlan) -> [Voice] {
        let one = named(by, for: voice, in: plan)
        guard one.isEmpty, by.contains(",") else { return one }
        return by.split(separator: ",").flatMap { named(String($0), for: voice, in: plan) }
    }

    private static func named(_ by: String, for voice: Voice, in plan: SoundPlan) -> [Voice] {
        let all = plan.voices.filter { $0.clip.id != voice.clip.id }
        let word = by.trimmingCharacters(in: .whitespaces).lowercased()
        func names(_ v: Voice) -> [String] { [v.clip.name, plan.comp.lane(v.clip.lane).name ?? "", plan.project.item(v.clip.media)?.name ?? "", v.clip.id].map { $0.lowercased() } }
        if word.isEmpty || word == "voice" || word == "voices" {
            let spoken = all.filter { Voices.isVoice($0.clip, plan.comp, plan.project) }
            // Nobody knows which one it is: whatever else can be heard, but not other music that makes room itself.
            return spoken.isEmpty ? all.filter { v in v.clip.lane != voice.clip.lane && Voices.isUnheard(v.clip, plan.project) && !v.clip.effects.contains { $0.type == "ducking" } } : spoken
        }
        if let lane = Int(word.replacingOccurrences(of: "lane", with: "").trimmingCharacters(in: .whitespaces)) { return all.filter { $0.clip.lane == lane } }
        let same = all.filter { names($0).contains(word) }
        return same.isEmpty ? all.filter { names($0).contains { $0.contains(word) } } : same
    }

    override func memory(_ p: ParamValues) -> Double { 0 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        guard !others.isEmpty else { return true }
        var whole = true
        let from = last ?? depth(m.time, m.from, &whole), to = depth(m.time + SoundUnit.size, m.to, &whole)
        last = to
        SoundUnit.scale(l, r, SoundUnit.gain(-from), SoundUnit.gain(-to))
        return whole
    }

    /// How many decibels it is turned down at a moment.
    private func depth(_ at: Int, _ p: ParamValues, _ whole: inout Bool) -> Double {
        let step = Double(Envelope.step) / Mixer.rate, down = p["down"], hold = p["hold"], up = p["up"]
        // It begins to go down before the other sound comes, and comes up again some time after it.
        let before = Int((hold + up) / step) + 1, after = Int(down / step) + 1
        if timing != [down, hold, up] {
            timing = [down, hold, up]
            weights = (-before...after).map { (i: Int) -> Float in
                let t = Double(i) * step, off: Double = t > 0 ? t / down : (-t - hold) / up
                return Float(min(1, max(0, 1 - off)))
            }
        }
        let first = at.floored(by: Envelope.step) - before, n = vDSP_Length(weights.count)
        // Counts half when it is just as loud as the sensitivity says.
        var most: Float = 0, slope: Float = 1.0 / 6, offset = Float(0.5 - p["sensitivity"] / 6), low: Float = 0, high: Float = 1
        for o in others {
            let (row, isWhole) = o.levels(first, weights.count, wait: waits)
            whole = whole && isWhole
            var x = row, top: Float = 0
            vDSP_vsmsa(row, 1, &slope, &offset, &x, 1, n)
            vDSP_vclip(x, 1, &low, &high, &x, 1, n)
            vDSP_vmul(x, 1, weights, 1, &x, 1, n)
            vDSP_maxv(x, 1, &top, n)
            most = max(most, top)
        }
        let d = Double(most)
        return d * d * (3 - 2 * d) * p["amount"]
    }
}
