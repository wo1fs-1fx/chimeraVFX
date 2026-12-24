import CoreGraphics
@testable import EditAgent
import EditCore
import EditEffects
import EditRender
import Foundation
import simd
import Testing

/// Titles and effects stick to something that moves in a video.
@Suite struct TrackTests {
    /// A thing in many colors, 60 × 50 pixels, that goes three pixels a picture to the right from (160, 180); after two seconds comes another shot without it.
    private static let film: URL = {
        let u = Bench.home.appendingPathComponent("moving.mov")
        @Sendable func boxes(_ g: CGContext, _ seed: UInt64, _ r: CGRect, _ n: Int, _ size: Double) {
            var s = seed
            func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 40) / Double(1 << 24) }
            for _ in 0..<n {
                g.setFillColor(CGColor(srgbRed: next(), green: next(), blue: next(), alpha: 1))
                let w = size * (0.4 + next()), h = size * (0.4 + next())
                g.fill(CGRect(x: r.minX + next() * (r.width - w), y: r.minY + next() * (r.height - h), width: w, height: h))
            }
        }
        do {
            try Material.movie(u, width: 640, height: 360, seconds: 3, sound: false, paint: { g, i in
                let all = CGRect(x: 0, y: 0, width: 640, height: 360)
                g.setFillColor(CGColor(gray: i < 60 ? 0.3 : 0.8, alpha: 1)); g.fill(all)
                boxes(g, i < 60 ? 5 : 99, all, 50, 60)
                guard i < 60 else { return }
                let r = CGRect(x: 130 + 3 * Double(i), y: 155, width: 60, height: 50)
                g.setFillColor(CGColor(gray: 0.95, alpha: 1)); g.fill(r)
                boxes(g, 21, r, 24, 13)
            })
        } catch { Issue.record("the film could not be made: \(error)") }
        return u
    }()

    /// The film as c2, and a text c3 over it from 0.5 to 1.5 s.
    private func bench(_ more: JSON = [:]) throws -> Bench {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Self.film.path), "at": 0])
        if more.object?.isEmpty == false { b.ok(["op": "set", "clip": "c2", "set": more]) }
        b.ok(["op": "add_text", "text": "This one", "at": 0.5, "duration": 1, "position": "0, -100", "size": 40])
        return b
    }
    /// The box around it at a moment of the film, in percent of the frame.
    private func box(_ t: Double) -> JSON { .string("\((130 + 90 * t) / 6.4), \(155 / 3.6), \((190 + 90 * t) / 6.4), \(205 / 3.6)") }
    private func place(_ id: ID, _ b: Bench, _ t: Double) throws -> Vec2 {
        let k = try b.clip(id), v = Geometry.world(k, Evaluator(project: b.p, comp: b.c), time: t) * SIMD4(0, 0, 0, 1)
        return Vec2(v.x, v.y)
    }

    @Test func aTitleSticksToWhatMovesWithoutAJump() throws {
        let b = try bench(), before = try place("c3", b, 1), r = b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1, "attach": "c3"])
        let id = try #require(r.data["null"]?.text), null = try b.clip(id)
        #expect(null.kind == .null && null.name == "Spot in moving" && null.start == 0.5 && null.duration == 1 && null.lane == 2, "\(null.name), \(null.start), \(null.duration), \(null.lane)")
        let after = try place("c3", b, 1)
        #expect(try b.clip("c3").parent == id && (after - before).length < 0.05)
        // It goes as fast as the thing, with hardly any keyframes.
        for t in [0.5, 0.8, 1.2, 1.4] { let q = try place("c3", b, t) - before; #expect(abs(q.x - 90 * (t - 1)) < 1 && abs(q.y) < 1, "\(t): \(q)") }
        #expect((1...4).contains(null.prop("position").keys.count) && null.props["scale"] == nil && null.props["rotation"] == nil)
        #expect(r.message.contains(id) && r.message.contains("“This one” hangs on it") && r.data["lost_after"]?.isNull ?? true, "\(r.message)")

        // One step.
        b.ok(["op": "undo"])
        let undone = try b.clip("c3")
        #expect(undone.parent == nil && b.c.clip(id) == nil)
    }

    @Test func aTitleCanBePutBesideItAndAllOfItGoes() throws {
        let b = try bench()
        b.ok(["op": "track", "point": "39.0625%, 50%", "at": 1, "attach": "c3", "place": "above", "scale": true, "rotation": "yes"])
        let null = try #require(b.c.clips.first { $0.kind == .null }), text = try b.clip("c3"), at = try #require(Sizing.box(text, b.p, b.c, at: 1))
        // The point was all that was said: the text stands over it, in its middle.
        #expect(abs((at.min.x + at.max.x) / 2 + 70) < 1.5 && at.max.y < -15 && at.max.y > -40, "\(at)")
        #expect(abs(Evaluator(project: b.p, comp: b.c).value(null, "scale", at: 0.2).point.x - 100) < 2)

        // A title of several clips goes as one.
        let made = b.ok(["op": "add_title", "title": "clean line", "texts": ["Ada Lovelace", "Mathematician"], "at": 0.5, "duration": 1]), id = try #require(made.data["clip"]?.text ?? made.data["clips"]?.array?.first?.text)
        let r = b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1, "attach": .string(id)]), n = try #require(r.data["null"]?.text), all = Titles.parts(id, b.c)
        #expect(!all.isEmpty && Set(all.filter { k in !all.contains { $0.id == k.parent } }.map(\.parent)) == [n], "\(all.map { ($0.id, $0.parent ?? "–") })")
    }

    @Test func itSaysWhereItWasLostAndGoesOn() throws {
        let b = try bench(), r = b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1])
        #expect(abs((r.data["lost_after"]?.double ?? 0) - 59 / 30) < 0.01 && r.data["why"]?.text == "cut" && r.message.contains("another shot begins"), "\(r.message) \(r.data.string())")
        let id = try #require(r.data["null"]?.text), was = try b.clip(id)
        #expect(was.start == 0 && was.duration == 3)

        // From a moment on again: what was there before stays.
        let more = b.ok(["op": "track", "clip": "c2", "null": .string(id), "box": box(1.5), "at": 1.5]), now = try b.clip(id)
        #expect(more.message.contains("goes on with it") && now.prop("position").keys.first == was.prop("position").keys.first && b.c.clips.filter { $0.kind == .null }.count == 1, "\(more.message)")
        for t in [0.3, 1, 1.4, 1.8] { let q = try place(id, b, t); #expect(abs(q.x - (90 * t - 160)) < 1.2 && abs(q.y) < 1, "\(t): \(q)") }
    }

    @Test func slowerLargerAndTurnedItIsStillThere() throws {
        let b = try bench(["speed": 0.5, "scale": 120, "rotation": 90])
        // At half speed the picture of 0.5 s shows at 1 s: 45 pixels on, 115 from the middle to the left. Turned, left is up.
        let r = b.ok(["op": "track", "clip": "c2", "point": "0, -138", "at": 1, "to": 3]), id = try #require(r.data["null"]?.text)
        // (Each picture shows for two frames.)
        for t in [0.2, 1.5, 2.5] { let q = try place(id, b, t), y = 1.2 * (3 * (t * 15).rounded(.down) - 160); #expect(abs(q.x) < 1 && abs(q.y - y) < 1, "\(t): \(q)") }
    }

    @Test func aCenterOfAnEffectAndAMaskGoAlong() throws {
        let b = try bench()
        b.ok(["op": "add_effect", "clip": "c2", "effect": "bulge"])
        let r = b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1, "effect": "bulge", "to": 1.5]), film = try b.clip("c2"), p = try #require(film.effects.first?.params["center"])
        #expect(b.c.clips.allSatisfy { $0.kind != .null } && p.isAnimated && r.message.contains("bulge.center of c2 goes along"), "\(r.message)")
        #expect((p.keyed(at: 1, path: false).point - Vec2(39.06, 50)).length < 0.3 && (p.keyed(at: 0, path: false).point - Vec2(25, 50)).length < 0.3, "\(p)")

        // From a moment on it goes on, and what was there before stays.
        b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1, "from": 1, "to": 1.5, "effect": "bulge.center"])
        let q = try #require(try b.clip("c2").effects.first?.params["center"])
        #expect(q.keys.first?.t == p.keys.first?.t && (q.keyed(at: 0.5, path: false).point - p.keyed(at: 0.5, path: false).point).length < 0.3, "\(q)")

        b.ok(["op": "add_mask", "clip": "c2", "shape": "ellipse", "center": "39%, 50%", "size": "20%, 20%"])
        b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1, "effect": "mask", "to": 1.5])
        #expect(try b.clip("c2").masks.first?.props["center"]?.isAnimated ?? false)
        b.ok(["op": "add_effect", "clip": "c2", "effect": "grain"])
        b.no(["op": "track", "clip": "c2", "box": box(1), "at": 1, "effect": "grain"], "no center", "mask")
        // What is locked can be followed, but its effects stay as they are.
        b.ok(["op": "set", "clip": "c2", "locked": true])
        let shut = try b.clip("c2")
        b.no(["op": "track", "clip": "c2", "box": box(1), "at": 1, "effect": "mask", "to": 1.3], "locked")
        b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1, "attach": "c3", "to": 1.3])
        #expect(try b.clip("c2") == shut && b.clip("c3").parent != nil)
    }

    /// Somebody who sees only single pictures can tell from the answer whether it was the right thing.
    @Test func theAnswerSaysWhereItMustBe() throws {
        let b = try bench(), r = b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1, "to": 1.9])
        let words = r.message.components(separatedBy: "with “at” ").last ?? "", halves = words.components(separatedBy: "its middle should be at"), numbers = CharacterSet(charactersIn: "0123456789.-").inverted
        func all(_ s: String) -> [Double] { s.components(separatedBy: numbers).compactMap(Double.init) }
        let times = all(halves[0]), there = all(halves.last ?? "")
        try #require(times.count == 3 && there.count == 6, "\(r.message)")
        for (i, t) in times.enumerated() { #expect(abs(there[2 * i] - (160 + 90 * t) / 6.4) < 1 && abs(there[2 * i + 1] - 50) < 1, "\(r.message)") }
        #expect(times[0] < 0.4 && times[2] > 1.5 && r.warnings.isEmpty, "\(r.warnings)")
        b.ok(["op": "undo"])

        // What goes along with it to the right doesn't stay in the picture.
        b.ok(["op": "set", "clip": "c3", "set": ["position": "300, -100"]])
        let leaves = b.ok(["op": "track", "clip": "c2", "box": box(1), "at": 1, "attach": "c3"])
        #expect(leaves.warnings.contains { $0.contains("“This one” is outside the frame for about") }, "\(leaves.warnings)")
        b.ok(["op": "undo"])

        // Beside it nothing moves.
        let still = b.ok(["op": "track", "clip": "c2", "box": "70, 20, 82, 40", "at": 1, "to": 1.9])
        #expect(still.warnings.contains { $0.contains("hardly moves") }, "\(still.message) \(still.warnings)")
        b.ok(["op": "undo"])

        // Inside a nested clip: which video it is, and that what goes along belongs there.
        let group = try #require(b.ok(["op": "nest", "clips": "c2"]).data["clip"]?.text)
        b.no(["op": "track", "clip": .string(group), "box": box(1), "at": 1], "nested composition", "c2 “moving”", "in there, too")
    }

    @Test func whatIsMissingIsSaid() throws {
        let b = try bench()
        b.no(["op": "track", "clip": "c2", "box": box(1)], "“at” is missing", "render_frame")
        // Left and right swapped, or a width in their place: both are understood, and said.
        for (given, read) in [("58, 20, 46, 45", "46, 20, 58, 45"), ("30, 20, 20, 25", "30, 20, 50, 45")] {
            let r = b.ok(["op": "track", "clip": "c2", "box": .string(given), "at": 1, "to": 1.1, "from": 0.9])
            #expect(r.data["box"]?.text == read && r.warnings.contains { $0.contains("left, top, right, bottom") }, "\(given): \(r.data["box"]?.text ?? ""), \(r.warnings)")
            b.ok(["op": "undo"])
        }
        b.no(["op": "track", "clip": "c2", "at": 1], "left, top, right and bottom")
        b.no(["op": "track", "clip": "c2", "at": 1, "follow": "the ball"], "face", "box")
        b.no(["op": "track", "clip": "c2", "at": 1, "follow": "face"], "No face")
        // A box without its moment is worth nothing to somebody who said what to look for.
        #expect(b.no(["op": "track", "clip": "c2", "follow": "face", "box": box(1)], "No face").warnings.contains { $0.contains("“box” was left out") })
        b.no(["op": "track", "clip": "c2", "at": 1, "box": box(1), "effect": "mask"], "has no mask", "add_mask {")
        b.no(["op": "track", "clip": "c2", "at": 1, "box": box(1), "effect": "censor"], "no effect “censor”", "add_effect {")
        // What is attached goes along all the same.
        let r = b.ok(["op": "track", "clip": "c2", "at": 1, "box": box(1), "from": 0.8, "to": 1.2, "attach": "c3", "effect": "mask"])
        #expect(try r.warnings.contains { $0.contains("“effect” was left out") } && b.clip("c3").parent != nil)
        b.ok(["op": "undo"])
        b.no(["op": "track", "clip": "c3", "at": 1, "box": box(1)], "attach")
        b.no(["op": "track", "clip": "c2", "at": 1, "box": "10, 20"], "left, top, right and bottom")
        b.no(["op": "track", "clip": "c2", "at": 9, "box": box(1)], "on screen from")
        // Parts of 1, pixels and a width with a height are understood, and nothing is changed by what fails.
        for (box, at) in [("0.34375, 0.430, 0.4375, 0.5694", 1), ("220, 155, 280, 205", 1), ("34.375, 43, 9.375, 13.9", 1)] as [(String, Double)] {
            let r = b.ok(["op": "track", "clip": "c2", "at": .number(at), "box": .string(box), "from": 0.8, "to": 1.2]), first = try #require(r.data["null"]?.text)
            let q = try place(first, b, 1)
            #expect(abs(q.x + 70) < 1.5, "\(box): \(q)")
            b.ok(["op": "undo"])
        }
        #expect(b.c.clips.count == 2)
    }

    /// "follow the skater" is this command, whatever it was asked for as. The names of the library stay what they are.
    @Test func followingByAnotherName() throws {
        for s in ["follow the skater", "tracks her face", "motion tracking", "object tracking", "stick to the dog", "Track"] { #expect(Track.isMeant(s), "\(s)") }
        for s in ["tracking in", "bad tracking", "vhs tracking lines", "Follow Button", "stick", "attach", "audio track", "slow push in"] { #expect(!Track.isMeant(s), "\(s)") }
        #expect(Track.subject("the two skaters") == "person" && Track.subject("his eyes") == "face" && Track.subject("the ball") == nil && Track.subject("a manual") == nil)
        let b = try bench(), on: JSON = ["op": "add_text", "text": "Kim", "at": 0.5, "duration": 1]
        // A new title is made all the same, and what is left to do is said in one call.
        let r = b.ok(.object((on.object ?? [:]).merging(["motion": "follow the skater"]) { a, _ in a }))
        #expect(r.warnings.contains { $0.contains("track {\"follow\": \"person\", \"attach\": \"\(r.clip)\"}") } && b.p.mainComp.clips.count == 3, "\(r.all)")
        #expect(b.ok(["op": "set", "clip": "c3", "set": ["follow": "the skater", "opacity": 50]]).warnings.contains { $0.contains("track {") } && b.p.mainComp.clip("c3")?.props["opacity"]?.value == .number(50))
        // On what is there it is done, as far as that goes: nobody is in this film.
        for j in [["op": "apply_motion", "clip": "c3", "motion": "follow the skater"], ["op": "add_effect", "clip": "c3", "effect": "track person"], ["op": "set", "clip": "c3", "set": ["track": "person"]], ["op": "follow", "attach": "c3", "follow": "skater"]] as [JSON] { b.no(j, "No person or main thing was found in c2 “moving”") }
        b.no(["op": "add_effect", "clip": "c2", "effect": "motion tracking"], "Say what to follow")
        // A clip of that name is one to follow.
        b.ok(["op": "set", "clip": "c2", "name": "Skater"])
        b.ok(["op": "set", "clip": "c3", "set": ["follow": "skater"]])
        #expect(b.p.mainComp.clip("c3")?.parent == "c2")
        #expect(b.ok(["op": "list_effects", "query": "follow a person"]).message.hasPrefix("To make a title, a sticker or an effect follow what moves in a video: track, with the video in “clip”, \"follow\": \"person\"") && !b.ok(["op": "list_effects", "query": "vhs tracking"]).message.contains("a sticker"))
    }

    /// Without a clip it is the video under what goes along, not the first one of all.
    @Test func theVideoBelowIsMeant() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Self.film.path)]])
        let film = try #require(b.p.mainComp.clips.last), t = b.ok(["op": "add_text", "text": "Kim", "at": .number(film.start + 0.5), "duration": 1])
        b.no(["op": "track", "attach": .string(t.clip), "follow": "person"], "in \(film.id) “moving”")
    }
}
