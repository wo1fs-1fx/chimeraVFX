@testable import EditCore
import Foundation
import Testing

/// Keyframes that glide through: spread in time so that the movement passes them at an even speed.
@Suite struct RoveTests {
    /// Along two sides of a frame and on: ways of 100, 300 and 400 pixels, with the keyframes at any times.
    private func chain(_ side: Keyframe.Side = .linear, _ ease: [Ease] = []) -> Prop {
        let places = [Vec2(0, 0), Vec2(100, 0), Vec2(100, 300), Vec2(500, 300)]
        return Prop(.point(.zero), keys: zip([0, 1, 1.5, 4], places).map { Keyframe($0, .point($1), into: side, out: side, intoEase: ease, outEase: ease) })
    }
    /// How far along the way it is at a time.
    private func along(_ p: Prop, _ t: Double) -> Double {
        guard let i = p.segment(at: t) else { return (0..<p.keys.count - 1).reduce(0) { $0 + p.travel($1, path: true)[0] } }
        return (0..<i).reduce(0) { $0 + p.travel($1, path: true)[0] } + p.curve(i, 0, path: true).value(at: t)
    }
    private func isSame(_ a: Keyframe, _ b: Keyframe) -> Bool {
        guard abs(a.t - b.t) < 1e-6 else { return false }
        for (x, y) in zip(a.outEase + a.intoEase, b.outEase + b.intoEase) { if abs(x.speed - y.speed) > 0.01 || abs(x.influence - y.influence) > 0.001 { return false } }
        return true
    }
    private func times(_ p: Prop) -> [Double] { p.keys.map { ($0.t * 10000).rounded() / 10000 } }

    @Test func evenSpeed() {
        var p = chain()
        #expect(p.rove([1, 2]) == 2)
        #expect(times(p) == [0, 0.5, 2, 4] && p.keys.map(\.v) == chain().keys.map(\.v))
        for t in stride(from: 0.05, to: 4, by: 0.1) { #expect(abs(p.speed(at: t, path: true)[0] - 200) < 1e-9) }
        // Only the ones that are meant, and the ends never.
        p = chain()
        #expect(p.rove([1]) == 1 && times(p) == [0, 0.375, 1.5, 4])
        p = chain()
        #expect(p.rove([0, 3]) == 0 && p == chain())
    }

    /// With the ease of the keyframes at both ends it is one single move.
    @Test func oneMove() {
        var p = chain(.bezier, [.easy])
        let one = Prop(.number(0), keys: [Keyframe(0, 0, out: .bezier, outEase: [.easy]), Keyframe(4, 800, into: .bezier, intoEase: [.easy])])
        #expect(p.rove(1...2) == 2)
        // An eighth of the way of a smooth start and stop: 3x² - 2x³ = 1/8 at x = 0.22106. Half the way is at half the time.
        #expect(abs(p.keys[1].t - 0.88424) < 1e-4 && abs(p.keys[2].t - 2) < 1e-6)
        for t in stride(from: 0, through: 4, by: 0.05) { #expect(abs(along(p, t) - one.keyed(at: t, path: false).number) < 0.01, "at \(t)") }
        // Once more changes nothing, and a point that is moved gets another time in the same move.
        let before = p
        p.rove(1...2)
        for (a, b) in zip(before.keys, p.keys) { #expect(isSame(a, b)) }
        p.setValue(1, .point(Vec2(100, -100)), path: true)
        p.rove(1...2)
        let far: Double = 100 * 2.0.squareRoot() + 400 + 400
        for t in stride(from: 0, through: 4, by: 0.05) {
            let share: Double = one.keyed(at: t, path: false).number / 800
            #expect(abs(along(p, t) - share * far) < 0.01, "moved, at \(t)")
        }
    }

    /// Whatever the keyframes are like: the ones at the ends and what lies outside stay, no place changes, the times stay in order, and at every
    /// keyframe in between the movement arrives as fast as it leaves.
    @Test func anyPath() {
        var seed: UInt64 = 7
        func roll(_ a: Double, _ b: Double) -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return a + (b - a) * Double(seed >> 33) / Double(1 << 31) }
        let sides: [Keyframe.Side] = [.linear, .bezier, .auto, .hold]
        for n in 0..<400 {
            let count = 4 + Int(roll(0, 5))
            var t = 0.0
            func ease() -> [Ease] { [Ease(speed: roll(0, 400), influence: roll(5, 90))] }
            var keys: [Keyframe] = []
            for _ in 0..<count {
                t += roll(0.1, 2)
                var k = Keyframe(t, .point(Vec2(roll(-900, 900), roll(-500, 500))), into: sides[Int(roll(0, 3))], out: sides[Int(roll(0, 4))], intoEase: ease(), outEase: ease())
                if roll(0, 1) < 0.1 { k.curve = "bounce" }
                if roll(0, 1) < 0.4 { k.pathIn = Vec2(roll(-200, 200), roll(-200, 200)); k.pathOut = Vec2(roll(-200, 200), roll(-200, 200)) }
                keys.append(k)
            }
            let old = Prop(.point(.zero), keys: keys), a = 1, b = count - 1
            var p = old
            #expect(p.rove(a + 1..<b) == b - a - 1)
            #expect(p.keys.map(\.v) == old.keys.map(\.v) && p.keys[a].t == old.keys[a].t && p.keys[b].t == old.keys[b].t, "\(n)")
            #expect(zip(p.keys, p.keys.dropFirst()).allSatisfy { $0.t < $1.t }, "\(n)")
            for i in a + 1..<b {
                let l = p.curve(i - 1, 0, path: true), r = p.curve(i, 0, path: true)
                let into: Double = (l.v1 - l.h1.v) / (l.t1 - l.h1.t), out: Double = (r.h0.v - r.v0) / (r.h0.t - r.t0)
                #expect(abs(into - out) < 0.01 * max(1, abs(into)), "\(n): arrives at \(i) with \(into), leaves with \(out)")
            }
            // Before the first one that stays nothing changes.
            for x in stride(from: old.keys[0].t, to: old.keys[a].t, by: 0.07) {
                let now = p.keyed(at: x, path: true).point, was = old.keyed(at: x, path: true).point
                #expect((now - was).length < 0.01, "\(n) at \(x)")
            }
            // And again it stays as it is.
            var again = p
            again.rove(a + 1..<b)
            let near: Double = 0.002 * max(1, old.keys[b].t - old.keys[a].t)
            #expect(zip(again.keys, p.keys).allSatisfy { abs($0.t - $1.t) < near }, "\(n): \(times(p)) and then \(times(again))")
        }
    }

    /// Two keyframes at one place can't come at one time, and what doesn't move has nothing to spread.
    @Test func standingStill() {
        let some: [(Double, Double)] = [(0, 0), (1, 100), (2, 100), (3, 200)]
        var p = Prop(.point(.zero), keys: some.map { Keyframe($0.0, .point(Vec2($0.1, 0))) })
        #expect(p.rove(1...2) == 2)
        #expect(zip(p.keys, p.keys.dropFirst()).allSatisfy { $1.t - $0.t > 0.0009 } && abs(p.keys[1].t - 1.5) < 0.01)
        var still = Prop(.point(.zero), keys: [0, 1, 2].map { Keyframe($0, .point(Vec2(5, 5))) })
        let was = still
        #expect(still.rove([1]) == 0 && still == was)
    }
}
