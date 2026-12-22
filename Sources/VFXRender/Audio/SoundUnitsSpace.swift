import Accelerate
import Foundation
import VFXCore

// Sound effects that put a sound somewhere: rooms, echoes, copies, a path around the head.

/// A room. Sixteen delay lines of different lengths feed each other through a matrix that keeps the energy, so that echoes get
/// denser and denser; how much each line gives back sets how long it rings, a filter in each makes the highs die away sooner.
/// Half of the lines waver a little, which keeps the tail from ringing like metal.
final class Room {
    struct Shape: Equatable {
        /// 0…1, seconds, 0…1, seconds.
        var size: Double, decay: Double, brightness: Double, distance: Double
    }

    private static let lines = 16, block = 128
    /// Samples each line is long in the largest room.
    private static let lengths = [1801, 1973, 2129, 2341, 2539, 2777, 3001, 3271, 3547, 3853, 4201, 4561, 4957, 5399, 5861, 6379].map(Double.init)
    /// The first reflections: milliseconds in the largest room, for left and right.
    private static let early: [[Double]] = [[13, 23, 31, 47, 61, 79], [17, 27, 37, 43, 67, 83]]
    /// The matrix: rows of plus and minus ones, turned so that no line feeds itself most.
    private static let matrix: [Float] = (0..<lines).flatMap { i in
        (0..<lines).map { j in ((i ^ 5) & j).nonzeroBitCount % 2 == 0 ? 0.25 : -0.25 }
    }
    /// How the lines are heard on the left and on the right, and how the input gets into them.
    private static let ears: [Float] = [0b0110_1001_1100_0011, 0b1010_0101_0101_1001].flatMap { (bits: Int) in (0..<lines).map { bits >> $0 & 1 == 1 ? 1 : -1 } }

    private let input = Past(Int(0.7 * Mixer.rate)), rows = (0..<8).map { _ in Past(6800) }
    private let smear: [[AllPass]] = [[229, 173, 611, 447], [241, 181, 593, 461]].map { side in side.enumerated().map { AllPass($1, $0 < 2 ? 0.7 : 0.6) } }
    private let damp = Filters(1, channels: lines), tone = Filters(2)
    private let now = Samples.allocate(capacity: lines * block), next = Samples.allocate(capacity: lines * block)
    private let fresh = Stereo(SoundUnit.size), spare = Stereo(SoundUnit.size)
    private var level = 0.0, shape: Shape?
    deinit { now.deallocate(); next.deallocate() }

    private static func length(_ i: Int, _ s: Shape) -> Double { lengths[i] * (0.18 + 0.82 * s.size) }
    /// What is left of a sound after some samples when 60 dB are gone after `decay` seconds.
    private static func rest(_ samples: Double, _ decay: Double) -> Double { pow(10, -3 * samples / (max(0.05, decay) * Mixer.rate)) }

    /// Fills `out` with the room's answer to a block. The answer to steady noise is as loud as the noise.
    func run(_ l: Samples, _ r: Samples, to out: Stereo, _ from: Shape, _ to: Shape, _ m: SoundUnit.Moment) {
        let n = SoundUnit.size
        input.add(l, r)
        func round(_ x: Double) -> Double { from == to ? x.rounded() : x }
        for (x, y) in [(input.l, fresh.l), (input.r, fresh.r)] { readBack(x, round(from.distance * Mixer.rate), round(to.distance * Mixer.rate), y) }

        // The first reflections, alternating sides and signs.
        out.clear()
        for side in 0..<2 {
            for (k, ms) in Room.early[side].enumerated() {
                let a = round((from.distance + ms / 1000 * (0.12 + 0.88 * from.size)) * Mixer.rate), b = round((to.distance + ms / 1000 * (0.12 + 0.88 * to.size)) * Mixer.rate)
                readBack(k % 3 == 1 ? (side == 0 ? input.r : input.l) : (side == 0 ? input.l : input.r), a, b, spare.l)
                (side == 0 ? out.l : out.r).add(spare.l, n, gain: (k % 2 == 0 ? 0.42 : -0.42) * powf(0.84, Float(k)))
            }
        }

        for a in smear[0] { a.run(fresh.l, n) }
        for a in smear[1] { a.run(fresh.r, n) }
        if shape == nil { settle(from) }
        if shape != to { settle(to) }
        for at in stride(from: 0, to: n, by: Room.block) { step(at, from, to, m, out) }
        tone.run(out.l, out.r)
    }

    private func settle(_ s: Shape) {
        shape = s
        let high = s.decay * (0.1 + 0.75 * s.brightness), corner = 2200 + 5000 * s.brightness
        var kept = 0.0
        damp.set([(0..<Room.lines).map { i in
            let length = Room.length(i, s), g = Room.rest(length, s.decay)
            kept += g * g / Double(Room.lines)
            var b = Biquad.tilt(corner, gain: Room.rest(length, high) / g)
            b.b0 *= g
            b.b1 *= g
            return b
        }])
        level = ((1 - kept) / Double(Room.lines)).squareRoot()
        tone.set([.highPass(45), .tilt(3000 + 9000 * s.brightness, gain: 0.15 + 0.75 * s.brightness)])
    }

    private func step(_ at: Int, _ from: Shape, _ to: Shape, _ m: SoundUnit.Moment, _ out: Stereo) {
        let n = Room.block, lines = Room.lines, a = Double(at) / Double(SoundUnit.size), b = a + Double(n) / Double(SoundUnit.size)
        for row in rows { row.step(n) }
        for i in 0..<lines {
            let x = Room.length(i, from), y = Room.length(i, to), line = i % 2 == 0 ? rows[i / 2].l : rows[i / 2].r
            var start = x + (y - x) * a, end = x + (y - x) * b
            if i % 2 == 0 {
                let f = 0.31 + 0.083 * Double(i), t = m.turns(at: f), depth = 7 * min(1, x / 1200)
                start += depth * sin(2 * .pi * (t.0 + (t.1 - t.0) * a + Double(i) * 0.137))
                end += depth * sin(2 * .pi * (t.0 + (t.1 - t.0) * b + Double(i) * 0.137))
            } else if from == to { start = start.rounded(); end = start }
            readBack(line, start, end, now + i * n, n)
        }
        damp.run((0..<lines).map { now + $0 * n }, n)
        // What is heard, and what goes round again.
        vDSP_mmul(Room.matrix, 1, now, 1, next, 1, vDSP_Length(lines), vDSP_Length(n), vDSP_Length(lines))
        for i in 0..<lines {
            let gain = Float(level)
            out.l.advanced(by: at).add(now + i * n, n, gain: Room.ears[i] * gain)
            out.r.advanced(by: at).add(now + i * n, n, gain: Room.ears[lines + i] * gain)
            let line = i % 2 == 0 ? rows[i / 2].l : rows[i / 2].r
            line.copy(next + i * n, n)
            line.add((i % 2 == 0 ? fresh.l : fresh.r) + at, n, gain: i % 4 < 2 ? 1 : -1)
        }
    }
}

final class ReverbUnit: SoundUnit {
    private let room = Room(), wet = Stereo(SoundUnit.size)

    override func memory(_ p: ParamValues) -> Double { min(15, p["decay"] * 1.1 + p["distance"] + 0.1) }
    override func tail(_ p: ParamValues) -> Double { p.bool("ringOut") && p["amount"] > 0 ? p["decay"] + p["distance"] : 0 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        func shape(_ p: ParamValues) -> Room.Shape { .init(size: p["size"] / 100, decay: p["decay"], brightness: p["brightness"] / 100, distance: p["distance"]) }
        room.run(l, r, to: wet, shape(m.from), shape(m.to), m)
        let n = SoundUnit.size
        // Less width: what differs between the sides gets quieter.
        let a = m.from["width"] / 100, b = m.to["width"] / 100
        if a != 1 || b != 1 {
            var half: Float = 0.5
            vDSP_vaddsub(wet.r, 1, wet.l, 1, wet.l, 1, wet.r, 1, vDSP_Length(n))
            vDSP_vsmul(wet.l, 1, &half, wet.l, 1, vDSP_Length(n))
            var g = Float(a / 2), d = Float((b - a) / 2 / Double(n))
            vDSP_vrampmul(wet.r, 1, &g, &d, wet.r, 1, vDSP_Length(n))
            vDSP_vaddsub(wet.r, 1, wet.l, 1, wet.l, 1, wet.r, 1, vDSP_Length(n))
        }
        let from = m.from["amount"] / 200 * .pi, to = m.to["amount"] / 200 * .pi
        SoundUnit.scale(l, r, cos(from), cos(to))
        SoundUnit.add(wet.l, to: l, sin(from), sin(to))
        SoundUnit.add(wet.r, to: r, sin(from), sin(to))
        return true
    }
}

final class EchoUnit: SoundUnit {
    private let line = Past(Int(3 * Mixer.rate) + 2 * SoundUnit.size), filters = Filters(2)
    private let wet = Stereo(SoundUnit.size), other = Stereo(SoundUnit.size)

    private func length(_ p: ParamValues) -> Double {
        let back = max(0.001, p["feedback"] / 100)
        return p["time"] * (1 + 60 / max(0.1, -20 * log10(back)))
    }
    override func memory(_ p: ParamValues) -> Double { min(15, length(p)) }
    override func tail(_ p: ParamValues) -> Double { p.bool("ringOut") && p["amount"] > 0 ? length(p) : 0 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size, a = m.from["time"] * Mixer.rate, b = m.to["time"] * Mixer.rate
        line.step()
        if m.isFixed || a == b {
            readBack(line.l, a.rounded(), a.rounded(), wet.l)
            readBack(line.r, a.rounded(), a.rounded(), wet.r)
        } else if abs(b - a) < 128 {
            // Slides like a tape echo, with the pitch.
            readBack(line.l, a, b, wet.l)
            readBack(line.r, a, b, wet.r)
        } else {
            for (x, y, z) in [(line.l, wet.l, other.l), (line.r, wet.r, other.r)] {
                readBack(x, a.rounded(), a.rounded(), y)
                readBack(x, b.rounded(), b.rounded(), z)
            }
            SoundUnit.scale(wet.l, wet.r, 1, 0)
            SoundUnit.add(other.l, to: wet.l, 0, 1)
            SoundUnit.add(other.r, to: wet.r, 0, 1)
        }
        // What comes round again: a little darker, and without the lows that would pile up.
        other.l.copy(wet.l, n); other.r.copy(wet.r, n)
        filters.set(m) { p in [.highPass(35), .tilt(5500 - 4000 * p["darker"] / 100, gain: 1 - 0.95 * p["darker"] / 100)] }
        filters.run(other.l, other.r)
        SoundUnit.scale(other.l, other.r, m.from["feedback"] / 100, m.to["feedback"] / 100)
        if m.to.bool("pingPong") {
            // Everything starts on the left and changes sides each time.
            line.l.copy(other.r, n)
            line.l.add(l, n, gain: 0.7)
            line.l.add(r, n, gain: 0.7)
            line.r.copy(other.l, n)
        } else {
            line.l.copy(other.l, n); line.l.add(l, n)
            line.r.copy(other.r, n); line.r.add(r, n)
        }
        SoundUnit.add(wet.l, to: l, m.from["amount"] / 100, m.to["amount"] / 100)
        SoundUnit.add(wet.r, to: r, m.from["amount"] / 100, m.to["amount"] / 100)
        return true
    }
}

final class ChorusUnit: SoundUnit {
    /// Milliseconds back, speed and starting point of each copy.
    private static let copies: [[(Double, Double, Double)]] = [[(11, 1, 0), (16, 1.13, 0.33), (22, 0.87, 0.67)], [(13, 1.07, 0.25), (18, 0.93, 0.58), (20, 1.19, 0.92)]]
    private let line = Past(2048), filters = Filters(1), wet = Stereo(SoundUnit.size)
    private let at = Samples.allocate(capacity: SoundUnit.size), row = Samples.allocate(capacity: SoundUnit.size)
    deinit { at.deallocate(); row.deallocate() }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size, count = vDSP_Length(n)
        var number = Int32(n)
        line.add(l, r)
        wet.clear()
        let (from, to) = m.turns("rate"), speed = max(0.01, m.to["rate"])
        // The pitch strays by up to 2.5 %, but no copy moves more than 5 ms.
        let reach = min(0.005, 0.025 / (2 * .pi * speed)) * m.to["depth"] / 100 * Mixer.rate
        for (side, x, y) in [(0, line.l, wet.l), (1, line.r, wet.r)] {
            for (ms, k, turn) in ChorusUnit.copies[side] {
                let back = Int(ms / 1000 * Mixer.rate) + 300, a = from * k + turn
                var phase = Float((a - a.rounded(.down)) * 2 * .pi), step = Float((to - from) * k * 2 * .pi / Double(n))
                vDSP_vramp(&phase, &step, at, 1, count)
                vvsinf(at, at, &number)
                // Sample i of the line, counted from `back` samples ago, lies at i + 300 + the swing.
                var depth = Float(reach), start: Float = 300, one: Float = 1
                vDSP_vsmul(at, 1, &depth, at, 1, count)
                vDSP_vramp(&start, &one, row, 1, count)
                vDSP_vadd(at, 1, row, 1, at, 1, count)
                vDSP_vqint(x - back, at, 1, row, 1, count, vDSP_Length(n + 600))
                y.add(row, n, gain: 0.58)
            }
        }
        filters.set([.highPass(140)])
        filters.run(wet.l, wet.r)
        let a = m.from["amount"] / 100, b = m.to["amount"] / 100, w = m.to["width"] / 100
        SoundUnit.scale(l, r, 1 - 0.35 * a, 1 - 0.35 * b)
        for (x, near, far) in [(l, wet.l, wet.r), (r, wet.r, wet.l)] {
            SoundUnit.add(near, to: x, a * (1 + w) / 2, b * (1 + w) / 2)
            SoundUnit.add(far, to: x, a * (1 - w) / 2, b * (1 - w) / 2)
        }
        return true
    }
}

/// Takes a sound around the head: each ear hears it a little sooner or later and with more or less of its highs, depending on where it is.
final class OrbitUnit: SoundUnit {
    private let line = Past(512), filters = Filters(2, channels: 4), room = Room()
    private let paths = (0..<4).map { _ in Samples.allocate(capacity: SoundUnit.size) }, wet = Stereo(SoundUnit.size)
    deinit { for p in paths { p.deallocate() } }

    override func memory(_ p: ParamValues) -> Double { p["room"] > 0 ? 1 : 0.05 }
    override func tail(_ p: ParamValues) -> Double { p["room"] > 0 ? 0.8 : 0 }

    /// How one ear hears a sound from a direction: samples late, gain, gain of the highs, dB of the top when it is behind.
    private func ear(_ angle: Double, right: Bool, _ strength: Double) -> (late: Double, gain: Double, high: Double, back: Double) {
        let side = sin(angle) * (right ? 1 : -1), away = acos(side.clamped(-1, 1))
        let late = 12.24 * (1 + (away < .pi / 2 ? -side : away - .pi / 2))
        let high = 1.05 + 0.95 * cos(away / (150.0 / 180 * .pi) * .pi)
        return (2 + late * strength, 1 + 0.3 * side * strength, 1 + (high - 1) * strength, -7 * max(0, -cos(angle)) * strength)
    }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size, (from, to) = m.turns("speed")
        line.add(l, r)
        func place(_ p: ParamValues, _ turns: Double) -> [(late: Double, gain: Double, high: Double, back: Double)] {
            let angle = p["position"] / 180 * .pi + turns / 60 * 2 * .pi, k = p["distance"] / 100
            // The left side comes from a little left of the place, the right side from a little right.
            return [(-0.5, false), (-0.5, true), (0.5, false), (0.5, true)].map { ear(angle + $0.0, right: $0.1, k) }
        }
        let a = place(m.from, from), b = place(m.to, to)
        func rows(_ p: [(late: Double, gain: Double, high: Double, back: Double)]) -> [[Biquad]] { [p.map { .tilt(1248, gain: $0.high) }, p.map { .highShelf(5500, $0.back) }] }
        filters.set(rows(a))
        filters.set(rows(b))
        for i in 0..<4 { readBack(i < 2 ? line.l : line.r, a[i].late, b[i].late, paths[i]) }
        filters.run(paths, n)

        let share = m.from["room"] / 100, shareEnd = m.to["room"] / 100
        if share > 0 || shareEnd > 0 {
            let shape = Room.Shape(size: 0.25, decay: 0.9, brightness: 0.45, distance: 0.008)
            room.run(l, r, to: wet, shape, shape, m)
        } else { wet.clear() }
        // With hardly any strength it goes over into the sound as it was.
        let k = min(1, m.from["distance"] / 15), e = min(1, m.to["distance"] / 15)
        SoundUnit.scale(l, r, 1 - k, 1 - e)
        for (i, x) in [(0, l), (1, r), (2, l), (3, r)] { SoundUnit.add(paths[i], to: x, 0.6 * k * a[i].gain, 0.6 * e * b[i].gain) }
        SoundUnit.add(wet.l, to: l, 0.55 * share, 0.55 * shareEnd)
        SoundUnit.add(wet.r, to: r, 0.55 * share, 0.55 * shareEnd)
        return true
    }
}
