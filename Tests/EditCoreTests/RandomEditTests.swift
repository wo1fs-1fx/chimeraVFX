@testable import EditCore
import Foundation
import Testing

/// Many edits in a row on timelines nobody would think of, the same ones every time: whatever is done, the timeline stays one.
/// `RV_FUZZ=50` tries fifty times as many, from RV_FIRST=2000 on, `RV_SEED=678` only that one.
@Suite struct RandomEditTests {
    private static func env(_ n: String) -> Int? { ProcessInfo.processInfo.environment[n].flatMap { Int($0) } }
    private let first = env("RV_SEED") ?? env("RV_FIRST") ?? 1, many = env("RV_SEED") == nil ? 400 * (env("RV_FUZZ") ?? 1) : 1

    private struct Dice {
        var seed: UInt64
        mutating func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(max(1, n))) }
        mutating func maybe(_ n: Int) -> Bool { roll(n) == 0 }
        mutating func pick<T>(_ list: [T]) -> T { list[roll(list.count)] }
    }

    private func project(_ d: inout Dice) -> Project {
        var p = Project(id: "p", name: "Test")
        p.media = [MediaItem(id: "m1", name: "Take", kind: .video, path: "/x.mov", duration: 9, width: 1920, height: 1080, fps: 30, hasAudio: true),
                   MediaItem(id: "m2", name: "Song", kind: .audio, path: "/y.m4a", duration: 40, hasAudio: true)]
        var c = p.comps[0]
        c.fps = d.pick([30, 29.97, 24, 25, 59.94])
        c.magnetic = !d.maybe(5)
        func film(_ id: ID, _ lane: Int, _ start: Int, _ long: Int, _ d: inout Dice) -> Clip {
            var k = Clip(id: id, kind: .video, name: id, lane: lane, start: c.rate.time(ofFrame: start), duration: c.rate.time(ofFrame: long))
            k.media = "m1"
            k.speed = d.pick([1, 1, 1, 0.5, 2])
            k.sourceIn = Double(d.roll(Int(max(1, (9 - k.duration * k.speed) * 10)))) / 10
            return k
        }
        var at = 0, n = 0
        func id() -> ID { n += 1; return "c\(n)" }
        for _ in 0..<(3 + d.roll(6)) {
            let long = 3 + d.roll(80)
            if d.maybe(6) { c.clips.append(Timeline.gap(id(), c.rate.time(ofFrame: at), c.rate.time(ofFrame: long))); at += long; continue }
            var k = film(id(), 0, at, long, &d)
            if d.maybe(3) { k.transitionIn = Transition(type: "crossfade", duration: Double(1 + d.roll(30)) / 20, align: d.pick([.start, .center, .end])) }
            if d.maybe(4) {
                k.link = "l\(n)"
                var s = Clip(id: id(), kind: .audio, name: "sound", lane: -1, start: k.start, duration: k.duration)
                s.media = "m1"; s.sourceIn = k.sourceIn; s.speed = k.speed; s.link = k.link
                c.clips.append(s)
            }
            c.clips.append(k)
            at += long
        }
        for _ in 0..<(1 + d.roll(6)) {
            var k = d.maybe(3) ? film(id(), 1 + d.roll(3), d.roll(at), 3 + d.roll(60), &d) : Clip(id: id(), kind: d.pick([.text, .solid, .shape]), lane: 1 + d.roll(3), start: c.rate.time(ofFrame: d.roll(at)), duration: c.rate.time(ofFrame: 3 + d.roll(60)))
            if d.maybe(4), let m = c.clips.last(where: { $0.lane > 0 }) { k.matte = Matte(clip: m.id); k.start = m.start; k.duration = m.duration }
            if d.maybe(4), let m = c.clips.last { k.parent = m.id }
            c.clips.append(k)
        }
        if d.maybe(2) { var k = Clip(id: id(), kind: .audio, name: "song", lane: -2, start: 0, duration: c.rate.time(ofFrame: at)); k.media = "m2"; c.clips.append(k) }
        Timeline.pack(&c)
        Timeline.untangle(&c)
        p.comps[0] = c
        return p
    }

    /// One edit, and what it was.
    private func edit(_ p: inout Project, _ d: inout Dice) -> String {
        let c = p.comps[0], ids = c.clips.map(\.id)
        guard !ids.isEmpty else { return "nothing" }
        let some = Set((0..<(1 + d.roll(3))).map { _ in d.pick(ids) }), one = d.pick(ids), t = c.rate.time(ofFrame: d.roll(c.rate.nearestFrame(c.duration) + 20)), by = Double(d.roll(200) - 100) / 17, start = d.maybe(2)
        switch d.roll(21) {
        case 0, 1, 2: let l = d.roll(5) - 2, trade = d.maybe(3); Timeline.move(some, by: by, lanes: l, trading: trade, comp: "main", in: &p); return "move \(some.sorted()) \(by) \(l) \(trade)"
        case 3: Timeline.move(some, nextTo: one, after: start, comp: "main", in: &p); return "move \(some.sorted()) nextTo \(one) \(start)"
        case 4, 5: let r = d.maybe(3); Timeline.trim(one, atStart: start, to: t, ripple: r, comp: "main", in: &p); return "trim \(one) \(start) \(t) \(r)"
        case 6: Timeline.trim(some, atStart: start, to: t, comp: "main", in: &p); return "trim \(some.sorted()) \(start) \(t)"
        case 7:
            guard let k = c.clip(one), let n = Timeline.neighbor(k, after: true, in: c) else { return "nothing" }
            Timeline.roll(one, n.id, to: t, comp: "main", in: &p); return "roll \(one) \(n.id) \(t)"
        case 8: Timeline.slide([one], by: by, comp: "main", in: &p); return "slide \(one) \(by)"
        case 9: Timeline.slip(some, by: by, comp: "main", in: &p); return "slip \(some.sorted()) \(by)"
        case 10: Timeline.blade(some, at: t, comp: "main", in: &p); return "blade \(some.sorted()) \(t)"
        case 11: let r = d.maybe(2); Timeline.remove(some, ripple: r, comp: "main", in: &p); return "remove \(some.sorted()) \(r)"
        case 12: Timeline.lift(some, comp: "main", in: &p); return "lift \(some.sorted())"
        case 13: let b = t + abs(by) / 2, whole = d.maybe(2) ? some : []; Timeline.cutOut(t, b, whole: whole, comp: "main", in: &p); return "cutOut \(t) \(b) \(whole.sorted())"
        case 14: let s = d.pick([0.25, 0.5, 1.5, 3, -1]), l = d.maybe(2); Timeline.setSpeed(some, s, keepLength: l, comp: "main", in: &p); return "speed \(some.sorted()) \(s) \(l)"
        case 15: Timeline.setLength(one, max(0.01, abs(by)), comp: "main", in: &p); return "length \(one) \(abs(by))"
        case 16: let r = Timeline.freeze(one, at: t, for: 1, comp: "main", in: &p); return "freeze \(one) \(t) \(r == nil ? "not" : "")"
        case 17: let new = Timeline.detachAudio(c.clips.filter { some.contains($0.id) && $0.kind == .video }, comp: "main", in: &p); return "detach \(some.sorted()) \(new)"
        case 18: Timeline.swap(one, to: p.media[0], from: 1, comp: "main", in: &p); return "swap \(one)"
        case 19: let cut = Timeline.endWithPicture(comp: "main", in: &p); return "end with the picture \(cut)"
        default:
            var k = Clip(id: p.newID("c"), kind: .video, name: "new", lane: d.roll(3), start: t, duration: c.rate.time(ofFrame: 1 + d.roll(60)))
            k.media = "m1"
            let how = d.pick(Timeline.Placement.allCases)
            p.edit("main") { _ = Timeline.place(k, how, in: &$0) }
            return "place \(k.id) \(how) \(k.lane) \(t) \(k.duration)"
        }
    }

    /// What is wrong with it.
    private func faults(_ p: Project) -> [String] {
        let c = p.comps[0], e = 1e-4
        var out: [String] = []
        if Set(c.clips.map(\.id)).count != c.clips.count { out.append("two clips have the same id") }
        for l in Set(c.clips.map(\.lane)).sorted() {
            let row = Timeline.lane(l, of: c)
            for (a, b) in zip(row, row.dropFirst()) where b.start < a.end - e { out.append("\(b.id) lies over \(a.id) on lane \(l): \(a.start)–\(a.end), \(b.start)–\(b.end)") }
            if l == 0, c.magnetic {
                if let f = row.first, f.start > e { out.append("the main lane starts at \(f.start)") }
                for (a, b) in zip(row, row.dropFirst()) where b.start > a.end + e { out.append("a hole between \(a.id) and \(b.id): \(a.end)–\(b.start)") }
            }
        }
        for k in c.clips {
            if k.start < -e { out.append("\(k.id) starts at \(k.start)") }
            if k.duration < c.frame - e { out.append("\(k.id) is \(k.duration) long") }
            if abs(k.start - c.snapToFrame(k.start)) > e || abs(k.end - c.snapToFrame(k.end)) > e { out.append("\(k.id) isn't on whole frames: \(k.start)–\(k.end)") }
            if k.kind == .audio, k.lane >= 0 { out.append("the sound \(k.id) is on lane \(k.lane)") }
            if let m = k.matte?.clip, c.clip(m) == nil { out.append("\(k.id) shows through \(m), which is gone") }
            if let m = k.parent, c.clip(m) == nil { out.append("\(k.id) follows \(m), which is gone") }
            if k.media == "m1" {
                let h = Timeline.handles(k, in: p)
                if h.before < -0.05 || h.after < -0.05 { out.append("\(k.id) shows more than its file has: \(h)") }
            }
        }
        return out
    }

    @Test func theTimelineStaysOne() {
        for seed in first..<(first + many) {
            var d = Dice(seed: UInt64(seed) &* 7919), p = project(&d), done: [String] = []
            let first = faults(p)
            guard first.isEmpty else { Issue.record("seed \(seed) starts with \(first)"); continue }
            for _ in 0..<25 {
                let was = p
                done.append(edit(&p, &d))
                let f = faults(p)
                guard f.isEmpty else {
                    Issue.record("seed \(seed), after \(done.count) edits, \(done.last ?? ""): \(f.prefix(3))\nbefore: \(was.comps[0].clips.map { "\($0.id) \($0.kind) l\($0.lane) \($0.start)–\($0.end) s\($0.speed) in\($0.sourceIn)" })")
                    break
                }
            }
        }
    }
}
