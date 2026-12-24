@testable import ChimeraEditApp
import EditCore
import EditRender
import Foundation
import Testing

/// Editing curves by their points: what isn't dragged stays where it is.
struct OutlineTests {
    private struct Dice {
        var g: SystemSeed
        init(_ n: Int) { g = SystemSeed(state: UInt64(n + 1) &* 0x9E37_79B9_7F4A_7C15 | 1) }
        mutating func roll(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b, using: &g) }
        mutating func point(_ a: Double, _ b: Double) -> Vec2 { Vec2(roll(a, b), roll(a, b)) }
    }
    private struct SystemSeed: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
    }

    private func outline(_ d: inout Dice, closed: Bool) -> Outline {
        Outline((0..<Int(d.roll(3, 7))).map { i in
            let corner = i % 3 == 0
            return PathPoint(d.point(0, 100), into: corner ? .zero : d.point(-25, 25), out: corner ? .zero : d.point(-25, 25))
        }, closed: closed)
    }
    /// How far a point is from a line of points.
    private func far(_ p: Vec2, _ line: [Vec2], closed: Bool) -> Double {
        let v = ViewPoint(p.x, p.y), q = line.map { ViewPoint($0.x, $0.y) }
        return q.indices.dropLast(closed ? 0 : 1).map { v.distance(q[$0], q[($0 + 1) % q.count]) }.min() ?? .infinity
    }

    @Test func aNewPointLeavesTheOutline() {
        for n in 0..<80 {
            var d = Dice(n)
            let closed = n % 2 == 0, o = outline(&d, closed: closed), i = Int(d.roll(0, Double(o.pieces.count) - 0.01)), u = d.roll(0.05, 0.95), at = o.bend(i).at(u)
            var m = o
            m.insert(on: i, at: u)
            #expect(m.points.count == o.points.count + 1)
            #expect((m.points[i + 1].p - at).length < 1e-9, "case \(n)")
            let old = o.line(120)
            for p in m.line(12) { #expect(far(p, old, closed: closed) < 0.02, "case \(n)") }
        }
    }

    /// A drawn shape gets a new frame around what was drawn. The drawing itself must not move, also when it is turned and has a parent.
    @Test func aNewFrameLeavesTheDrawing() throws {
        for n in 0..<120 {
            var d = Dice(n)
            var parent = Clip(id: "p", kind: .null, name: "Parent", lane: 1, start: 0, duration: 5), k = Clip(id: "k", kind: .shape, name: "Drawing", lane: 2, start: 0, duration: 5)
            for id in ["position", "scale", "rotation"] {
                parent.props[id] = id == "rotation" ? Prop(.number(d.roll(-90, 90))) : Prop(.point(id == "scale" ? d.point(50, 150) : d.point(-100, 100)))
                k.props[id] = id == "rotation" ? Prop(.number(d.roll(-90, 90))) : Prop(.point(id == "scale" ? d.point(50, 150) : d.point(-200, 200)))
            }
            if n % 2 == 0 { k.props["anchor"] = Prop(.point(d.point(-80, 80))) }
            if n % 3 == 0 { k.props["rotationY"] = Prop(.number(d.roll(-35, 35))) }
            if n % 4 != 0 { k.parent = "p" }
            let drawn = outline(&d, closed: n % 5 != 0)
            k.props["shape"] = Prop(.text("path")); k.props["shapeSize"] = Prop(.point(d.point(200, 700))); k.props["path"] = Prop(.outline(drawn))
            var p = Project(id: "test", name: "Test")
            p.mainComp.clips = [parent, k]
            func rig() throws -> Rig {
                let k = try #require(p.mainComp.clip("k"))
                return try #require(Rig(k, Evaluator(project: p, comp: p.mainComp), time: 1))
            }
            let r = try rig(), before = drawn.points.map { r.picture.seen(r.point(percent: $0.p)) }
            p.mainComp.refit(r)
            let after = try rig(), o = try #require(p.mainComp.clip("k")).prop("path").value.outline, box = try #require(o.box)
            for (i, q) in o.points.enumerated() { let f = try #require(after.picture.seen(after.point(percent: q.p))), was = try #require(before[i]); #expect((f - was).length < 0.5, "case \(n), point \(i)") }
            // And the frame fits.
            #expect(abs(box.low.x) < 1e-6 && abs(box.low.y) < 1e-6 && abs(box.high.x - 100) < 1e-6 && abs(box.high.y - 100) < 1e-6, "case \(n)")
        }
    }

    @Test func aNewKeyframeLeavesThePath() {
        for n in 0..<80 {
            var d = Dice(n)
            var p = Prop(.point(.zero), keys: (0..<4).map { i in Keyframe(Double(i), .point(d.point(-500, 500)), into: .bezier, out: .bezier) })
            for i in 0..<4 where (n + i) % 3 != 0 { if i > 0 { p.keys[i].pathIn = d.point(-200, 200) }; if i < 3 { p.keys[i].pathOut = d.point(-200, 200) } }
            let i = n % 3, t = Double(i) + d.roll(0.1, 0.9), old = (0...600).map { p.keyed(at: Double($0) / 600 * 3, path: true).point }, at = p.keyed(at: t, path: true).point
            p.insert(at: t, in: i)
            #expect(p.keys.count == 5)
            #expect((p.keyed(at: t, path: true).point - at).length < 0.5, "case \(n)")
            for s in 0...50 { #expect(far(p.keyed(at: Double(s) * 0.06, path: true).point, old, closed: false) < 0.5, "case \(n)") }
        }
    }

    @Test func masksGoWhereTheirCornerIsDragged() {
        for n in 0..<60 {
            var d = Dice(n)
            let f = StageForm(center: d.point(-300, 300), half: d.point(40, 300), angle: d.roll(-180, 180), round: 20, ellipse: n % 2 == 0), q = d.point(-200, 200)
            #expect((f.into(f.out(q)) - q).length < 1e-9)
            // The line that shows the soft edge runs at its distance all around.
            guard !f.ellipse else { continue }
            let soft = f.line(grown: 30), edge = f.line()
            for p in soft { let gap = far(p, edge, closed: true); #expect(gap > 29 && gap < 31, "case \(n)") }
        }
    }
}

/// What the menu on the picture does.
struct ArrangeTests {
    private func rig(_ n: Int, _ props: [String: Value]) throws -> (Project, Rig) {
        var p = Project(id: "test", name: "Test", width: n % 2 == 0 ? 1920 : 1080, height: n % 2 == 0 ? 1080 : 1920), k = Clip(id: "k", kind: .solid, name: "Clip", lane: 1, start: 0, duration: 5)
        for (id, v) in props { k.props[id] = Prop(v) }
        p.mainComp.clips = [k]
        return (p, try #require(Rig(k, Evaluator(project: p, comp: p.mainComp), time: 1)))
    }

    @Test func fittingAndFilling() throws {
        for n in 0..<24 {
            let tilt = n % 3 == 0 ? Double(n) : 0
            let (p, r) = try rig(n, ["position": .point(Vec2(120, -340)), "scale": .point(Vec2(37, 52)), "rotation": .number(Double(n) * 11), "anchor": .point(Vec2(90, -30)), "rotationY": .number(tilt)])
            let size = p.mainComp.size
            for whole in [true, false] {
                let b = try #require(r.filling(size, whole: whole)?.corners.flatMap { StageBox($0) }), k = (b.size.x / size.x, b.size.y / size.y)
                #expect(b.middle.length < 0.5, "case \(n)")
                #expect(abs((whole ? max(k.0, k.1) : min(k.0, k.1)) - 1) < 0.001, "case \(n)")
            }
            let c = try #require(r.centered(y: false)?.corners.flatMap { StageBox($0) }), was = try #require(r.corners.flatMap { StageBox($0) })
            #expect(abs(c.middle.x) < 0.5 && (tilt != 0 || abs(c.middle.y - was.middle.y) < 0.5), "case \(n)")
            let t = try #require(r.turned(90)), m = (r.low + r.high) * 0.5, a = try #require(t.picture.seen(m)), z = try #require(r.picture.seen(m))
            #expect((a - z).length < 0.5 && abs(t.rotation - r.rotation - 90) < 1e-9, "case \(n)")
        }
    }
}

/// Times as people type them.
struct ClockTests {
    @Test func reading() {
        let r = FrameRate(30)
        func read(_ s: String, _ c: ViewerState.Clock = .timecode, now: Double = 2) -> Double? { StageClock.read(s, c, r, now: now, length: 100).map { ($0 * 30).rounded() } }
        let cases: [(String, ViewerState.Clock, Double?)] = [
            ("1:04:10", .timecode, Double((64 * 30) + 10)), ("0:5", .timecode, 5), ("1:00:00:00", .timecode, 3600 * 30), ("00;00;02;15", .timecode, 75),
            ("90", .timecode, 90), ("512", .timecode, 162), ("10000", .timecode, 1800), ("90", .frames, 90), ("4", .seconds, 120), ("512", .frames, 512),
            ("5.5s", .timecode, 165), ("5,5 s", .timecode, 165), ("+12", .timecode, 72), ("-1:00", .timecode, 30), ("-500", .timecode, 0), ("+0.5s", .timecode, 75), ("+1", .seconds, 90),
            ("", .timecode, nil), ("soon", .timecode, nil), ("1:2:3:4:5", .timecode, nil), ("999999999999999", .timecode, nil),
        ]
        for (text, clock, want) in cases { #expect(read(text, clock) == want, "“\(text)” as \(clock)") }
        // What is shown can be typed again.
        for f in [0, 1, 29, 30, 1799, 5400, 107_999] { for c in [ViewerState.Clock.timecode, .frames] { #expect(StageClock.read(StageClock.show(r.time(ofFrame: f), c, r), c, r, now: 0, length: 1e5).map { r.nearestFrame($0) } == f) } }
    }
}
