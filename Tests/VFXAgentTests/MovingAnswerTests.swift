import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// What commands say about movements: advice that does what it says and takes nothing else away, times of a clip, of a group and of the video, and words
/// that mean another movement than the one of that name.
@Lane2 struct MovingAnswerTests {
    private func film() throws -> (Bench, ID) {
        let b = try Bench.trip()
        return (b, b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip)
    }
    private func keys(_ b: Bench, _ id: ID, _ name: String) throws -> [Double] { try b.clip(id).prop(name).keys.map { ($0.v.components?.first ?? -1).rounded() } }
    /// The calls that stand in a note, in their order.
    private func calls(_ note: String) throws -> [JSON] {
        let all = try NSRegularExpression(pattern: #"([a-z_]+) (\{.*?\})(?=[.,]|$)"#).matches(in: note, range: NSRange(note.startIndex..., in: note))
        return all.compactMap { m in
            guard let n = Range(m.range(at: 1), in: note), let a = Range(m.range(at: 2), in: note), var o = (try? JSON.parse(String(note[a])))?.object else { return nil }
            o["op"] = .string(String(note[n]))
            return .object(o)
        }
    }

    // MARK: Advice

    /// The clip got lost with a transition, a stop or another speed that it was to have. Now it is there, and what does the rest is offered for just this one.
    @Test func aNewClipStaysWithWhatIsLeftToDo() throws {
        let (b, _) = try film(), beach = JSON.string(Material.beach.path)
        func does(_ r: CommandResult, _ op: String, _ of: [ID]) throws {
            let todo = try r.warnings.flatMap(calls).filter { $0["op"]?.text == op }, was = try of.map(b.clip)
            #expect(todo.map { $0["clip"]?.text } == [of.joined(separator: ", ")], "\(r.all)")
            for c in todo { b.ok(c) }
            #expect(try zip(of, was).allSatisfy { try b.clip($0) != $1 }, "\(r.all)")
        }
        for (name, word, op) in [("transition", "wipe left", "add_transition"), ("effect", "crossfade", "add_transition"), ("motion", "whip pan", "add_transition"), ("effect", "freeze", "freeze_frame"), ("effect", "slow", "set"), ("effect", "flip", "set")] {
            let r = b.ok(.object(["op": "add_clip", "media": beach, name: .string(word)]))
            try does(r, op, [r.clip])
        }
        let two = b.ok(["op": "add_clip", "media": [beach, .string(Material.street.path)], "transition": ["type": "crossfade", "duration": 0.4]]), new = two.data["clips"]?.strings ?? []
        try does(two, "add_transition", new)
        #expect(try new.count == 2 && new.allSatisfy { try b.clip($0).transitionIn?.duration == 0.4 }, "\(two.all)")
        // A movement is done at once, whatever it was called.
        #expect(try b.clip(b.ok(["op": "add_clip", "media": beach, "effect": "slow motion"]).clip).speed == 0.5)
        #expect(b.ok(["op": "add_clip", "media": beach, "effect": "zoom in"]).all.contains("It arrives with Zoom In"))
        // The same words sent again are the same as long as nothing is new, with the transition or without.
        let hi: JSON = ["op": "add_text", "text": "Hi", "at": 1, "duration": 2, "transition": "wipe"], first = b.ok(hi), again = b.ok(hi)
        #expect(again.message.hasPrefix("Nothing was added: ") && again.warnings == first.warnings, "\(again.all)")
        try does(again, "add_transition", [first.clip])
        #expect(b.ok(hi).message.hasPrefix("Nothing was added: ") && b.ok(hi).warnings.isEmpty)
        // A title without words is all of its shapes.
        let bar = b.ok(["op": "add_title", "title": "Progress Bar", "at": 0, "duration": 3, "motion": "glow"])
        try does(bar, "add_effect", bar.data["clips"]?.strings ?? [])
        b.no(["op": "add_clip", "media": beach, "effect": "rain"], "add_generator")
    }

    /// "Undo, then …" after add_title took the title away that had just been added.
    @Test func adviceKeepsWhatWasAdded() throws {
        let (b, _) = try film(), r = b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "motion": "zoom in"]), note = try #require(r.warnings.first { $0.contains("slow zoom") })
        #expect(!note.contains("undo") && r.message.contains("arrives with Zoom In"), "\(note)")
        let list = try calls(note)
        #expect(list.map { $0["op"]?.text } == ["clear_animation", "animate"], "\(note)")
        for c in list { b.ok(c) }
        #expect(try keys(b, r.clip, "scale") == [100, 120])
        // A fade can be meant for the end as well: that is added, and nothing is taken back.
        let w = b.ok(["op": "add_text", "text": "Hello", "at": 1, "duration": 3, "motion": "fade"]), more = try #require(w.warnings.first { $0.contains("fade out") })
        #expect(!more.contains("undo"), "\(more)")
        for c in try calls(more) { b.ok(c) }
        #expect(try b.clip(w.clip).says == "Hello" && keys(b, w.clip, "opacity") == [0, 100, 100, 0])

        // The same for a title that is made of several clips: it is named by its words.
        let t = b.ok(["op": "add_title", "title": "Lower Third", "texts": ["Anna Lee", "Director"], "at": 0, "duration": 4, "motion": "zoom in"]), said = try #require(t.warnings.first { $0.contains("slow zoom") })
        let words = try #require(try b.comp.clips.first { $0.says == "Anna Lee" }).id
        #expect(said.contains("how \(words) arrives") && !said.contains("undo"), "\(said)")
        for c in try calls(said) { b.ok(c) }
        #expect(try b.comp.clips.contains { $0.says == "Anna Lee" })
    }

    /// For several new clips it is said once, with a call that is for all of them.
    @Test func adviceForSeveral() throws {
        let b = try Bench.trip(), r = b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)], "motion": "zoom in"]), notes = r.warnings.filter { $0.contains("slow zoom") }
        #expect(notes.count == 1 && r.message.contains("Each arrives with Zoom In"), "\(r.message) \(r.warnings)")
        for c in try calls(notes.first ?? "") { b.ok(c) }
        #expect(try r.clips.allSatisfy { try keys(b, $0, "scale") == [100, 120] })
    }

    /// On a clip that was there one undo takes back just the movement. In a batch it would take back all of it.
    @Test func adviceBeginsWithUndoOnlyWhereThatIsEnough() throws {
        let (b, id) = try film(), r = b.ok(["op": "apply_motion", "clip": .string(id), "motion": "zoom in"]), note = try #require(r.warnings.first { $0.contains("slow zoom") })
        #expect(note.contains("undo, then animate"), "\(note)")
        let all = b.ok(["op": "batch", "commands": [["op": "add_text", "text": "Hi", "at": 0, "duration": 2], ["op": "apply_motion", "clip": .string(id), "motion": "zoom in"]]])
        #expect(!all.warnings.contains { $0.contains("undo, then") }, "\(all.warnings)")
        // The other movements of the call are in the call that is offered.
        let two = b.ok(["op": "apply_motion", "clip": .string(id), "motion": "pop, fade"]), fade = two.warnings.first { $0.contains("fade") } ?? ""
        #expect(!fade.contains("\"motion\": \"fade out\"") || fade.contains("pop"), "\(two.warnings)")
    }

    /// A push that always takes as long as its clip has a shorter one in its place. Under a pan that goes on another size showed the edge of the picture.
    @Test func aShorterPush() throws {
        let (b, id) = try film(), clip = JSON.string(id)
        for (name, sizes) in [("slow push in", [100.0, 115]), ("slow pull out", [115, 100])] {
            let r = b.ok(["op": "apply_motion", "clip": clip, "motion": .string(name), "duration": 2]), note = try #require(r.warnings.first { $0.contains("always takes as long as its clip (6 s). For one of 2 s: undo, then animate {") }, "\(r)")
            b.ok(["op": "undo"])
            for c in try calls(note) { b.ok(c) }
            #expect(try keys(b, id, "scale") == sizes && b.clip(id).prop("scale").keys.last?.t == 2, "\(note)")
            b.ok(["op": "undo"])
            // In a batch undo would take back more.
            let all = b.ok(["op": "batch", "ops": [["op": "apply_motion", "clip": clip, "motion": .string(name), "duration": 2]]]), list = try all.warnings.flatMap(calls)
            #expect(list.map { $0["op"]?.text } == ["clear_animation", "animate"], "\(all)")
            for c in list { b.ok(c) }
            #expect(try keys(b, id, "scale") == sizes)
            b.ok(["op": "set", "clip": clip, "scale": 100])
        }
        for name in ["Pan Left", "Ken Burns", "Drift"] {
            #expect(b.ok(["op": "apply_motion", "clip": clip, "motion": .string(name), "duration": 2]).warnings == ["“\(name)” always takes as long as its clip (6 s)."])
            b.ok(["op": "undo"])
        }
        // Of several each begins with the size that it has. A small picture in a corner became as large as the frame.
        b.ok(["op": "clear_animation", "clip": clip])
        let small = b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "at": 1, "lane": 1, "duration": 4, "scale": 30]).clip, last = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        let all = b.ok(["op": "apply_motion", "clip": "all", "motion": "slow push in", "duration": 2]), next = try #require(Echo.advised(all.all)), ops = try JSON.parse(String(next.drop { $0 != "{" }))["ops"]?.array ?? []
        b.ok(["op": "undo"])
        #expect(next.hasPrefix("batch {") && ops.map { $0["clip"]?.text } == ["\(id), \(last)", small] && all.warnings.filter { $0.contains("undo, then") }.count == 1, "\(all)")
        b.ok(["op": "batch", "ops": .array(ops)])
        #expect(try keys(b, id, "scale") == [100, 115] && keys(b, last, "scale") == [100, 115] && keys(b, small, "scale") == [30, 35] && b.clip(small).prop("scale").keys.last?.t == 2)
        b.ok(["op": "undo"])
        let zoom = b.ok(["op": "apply_motion", "clip": "all", "motion": "zoom in"]).warnings
        #expect(zoom.contains { $0.hasSuffix(#"undo, then apply_motion {"clip": "all", "motion": "Slow Push In"}."#) } && !zoom.contains { $0.contains("animate {") }, "\(zoom)")
        // One that grows already has none, and the others leave it as it is.
        b.ok(["op": "undo"]); b.ok(["op": "animate", "clip": .string(last), "property": "scale", "from": 100, "to": 110])
        #expect(b.ok(["op": "apply_motion", "clip": .string("\(id), \(last)"), "motion": "slow push in", "duration": 2]).warnings.contains { $0.contains("For one of 2 s: clear_animation {\"clip\": \"\(id)\", \"property\": \"scale\"}, then animate {\"clip\": \"\(id)\", ") })
        // It is said once for those that are of the same length.
        let two = b.ok(["op": "add_clip", "media": [.string(Material.sunset.path), .string(Material.beach.path)], "lane": 3, "duration": 4, "motion": "slow push in 2s"]).warnings
        #expect(two.filter { $0.contains("always takes as long as its clip (4 s)") }.count == 1, "\(two)")
    }

    /// The time, the length and the strength in an answer are those that an accent has.
    @Test func accentsAreAsTheyAreSaidToBe() throws {
        let (b, id) = try film(), text = b.ok(["op": "add_text", "text": "Hello", "at": 1, "duration": 3]).clip
        for (at, said, from) in [(7, "Pulse (0.5 s at 0:02.50).", 2.5), (2.9, "Pulse (0.5 s at 0:02.50).", 2.5), (2.7, "Pulse (0.3 s at 0:02.70).", 2.7), (1, "Pulse (0.5 s at 0:01.00).", 1)] as [(Double, String, Double)] {
            let r = b.ok(["op": "apply_motion", "clip": .string(text), "motion": "pulse", "at": .number(at)]), t = try b.clip(text).prop("scale").keys.map(\.t)
            #expect(r.message.hasSuffix(said) && abs((t.first ?? 0) - from) < 0.01 && r.warnings.contains { $0.contains("is only 3 s long, so Pulse is in its last 0.5 s and not at") } == (at > 2.8), "\(r) \(t)")
            b.ok(["op": "undo"])
        }
        // How long it is counts from there on.
        for (more, why) in [(["at": 1, "duration": 5], "“Pulse” takes 2 s instead of 5 s: from 0:01.00 on only 2 s of \(text) is left."), (["at": 2, "duration": 2], "“Pulse” takes 1 s instead of 2 s: from 0:02.00 on only 1 s of \(text) is left."), (["duration": 5], "“Pulse” takes 3 s instead of 5 s: \(text) is only 3 s long.")] as [([String: JSON], String)] {
            let r = b.ok(.object(["op": "apply_motion", "clip": .string(text), "motion": "pulse"].merging(more) { $1 }))
            #expect(r.warnings == [why], "\(r)")
            b.ok(["op": "undo"])
        }
        func far(_ amount: JSON) throws -> (Double, CommandResult) {
            let r = b.ok(["op": "apply_motion", "clip": .string(id), "motion": "shake", "at": 1, "amount": amount]), far = try b.clip(id).prop("position").keys.map { abs($0.v.point.x) }.max() ?? 0
            b.ok(["op": "undo"])
            return (far, r)
        }
        let usual = try far(1), five = try far(5), ten = try far(10), half = try far("50%"), fifty = try far(50)
        #expect(usual.0 > 0 && abs(five.0 - usual.0 * 5) < 1 && abs(ten.0 - usual.0 * 10) < 1 && abs(half.0 - usual.0 / 2) < 1 && fifty.0 == half.0)
        #expect(usual.1.message.hasSuffix("Shake (0.6 s at 0:01.00).") && ten.1.message.hasSuffix("Shake (0.6 s at 0:01.00, at 1000% of its usual strength).") && half.1.warnings.isEmpty && fifty.1.warnings.contains { $0.contains("50 was read as 50%") }, "\(ten.1) \(fifty.1)")
        #expect(b.ok(["op": "apply_motion", "clip": .string(text), "motion": "fade in", "amount": 2]).warnings.contains("“Fade In” has only one strength, so “amount” was left out."))
    }

    /// What belongs to an end of the clip, or to all of it, isn't where “at” says. What the call in the answer makes is.
    @Test func aTimeForWhatHasItsOwn() throws {
        let (b, id) = try film(), text = b.ok(["op": "add_text", "text": "Hello", "at": 1, "duration": 3]).clip, song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "at": 0, "duration": 4]).clip
        func apply(_ clip: ID, _ motion: String, _ at: Double) -> [String] {
            let r = b.ok(["op": "apply_motion", "clip": .string(clip), "motion": .string(motion), "at": .number(at)])
            b.ok(["op": "undo"])
            return r.warnings
        }
        for (clip, motion, at, name, ends) in [(id, "zoom in", 3, "scale", [100, 120]), (id, "slow pull out", 3, "scale", [120, 100]), (text, "fade out", 2, "opacity", [100, 0]), (text, "pop", 2, "scale", [100, 100]), (song, "fade out", 1, "volume", [100, 0])] as [(ID, String, Double, String, [Double])] {
            let said = apply(clip, motion, at)
            #expect(said.count == 1 && said[0].hasPrefix("“at” was left out: "), "\(motion): \(said)")
            for c in try calls(said[0]) { b.ok(c) }
            let k = try keys(b, clip, name)
            #expect(try b.clip(clip).prop(name).keys.first?.t == at && [k.first, k.last] == ends, "\(motion): \(k)")
            b.ok(["op": "undo"])
        }
        // Two clocks: the text is there from 1 to 4. Where it is anyway nothing is said, and a time is only read for what uses it.
        for (motion, at) in [("zoom in", 1), ("pop", 0), ("fade out", 2.5), ("fade out", 3.6), ("fade in, fade out", 1), ("fade in, pulse", 2)] as [(String, Double)] { #expect(!apply(text, motion, at).contains { $0.contains("“at”") }, "\(motion) \(at)") }
        #expect(apply(text, "slide in", 3.4) == ["“at” was left out: Slide from Left is how a clip arrives, so it is at its start."])
        // One call for both would take the smaller one its size.
        #expect(apply("\(id), \(text)", "zoom in", 2).contains { $0.contains("undo, then animate") })
        b.ok(["op": "set", "clip": .string(text), "scale": 50])
        #expect(apply("\(id), \(text)", "zoom in", 2) == ["“at” was left out: Zoom In is how a clip arrives, so it is at its start."])
        let r = b.ok(["op": "batch", "commands": [["op": "apply_motion", "clip": .string(id), "motion": "zoom in", "at": 3]]])
        #expect(r.warnings.contains { $0.hasSuffix("“at” was left out: Zoom In is how a clip arrives, so it is at its start.") }, "\(r.all)")
    }

    // MARK: Arriving

    /// A fade that is asked for beside a movement took its place: there is one way to arrive.
    @Test func arrivingAndFading() throws {
        let (b, id) = try film(), clip = JSON.string(id)
        let r = b.ok(["op": "apply_motion", "clip": clip, "motion": "zoom in, fade in"])
        #expect(r.message.contains("Zoom In") && !r.message.contains("Fade In") && r.warnings.contains { $0.contains("needed nothing more") }, "\(r.message) \(r.warnings)")
        #expect(try b.clip(id).prop("depth").isAnimated || b.clip(id).prop("scale").isAnimated)
        for words in ["slide in from the left, fade in, fade out", "fade in, slide in from the left, fade out"] {
            let s = b.ok(["op": "apply_motion", "clip": clip, "motion": .string(words)])
            #expect(try keys(b, id, "opacity") == [0, 100, 100, 0] && b.clip(id).prop("position").keys.count == 2, "\(words): \(s.message)")
        }
        // Another way to arrive takes the place of the first, and says so.
        #expect(b.ok(["op": "apply_motion", "clip": clip, "motion": "slide in from the right"]).message.contains("instead of Slide from Left"))
    }

    /// Only how it arrives is taken off; what somebody made stays.
    @Test func theArrivalAloneGoes() throws {
        let (b, id) = try film(), clip = JSON.string(id)
        b.ok(["op": "apply_motion", "clip": clip, "motion": "zoom in, fade out"])
        let r = b.ok(["op": "animate", "clip": clip, "property": "scale", "from": 100, "to": 120]), note = try #require(r.warnings.first { $0.contains("also arrives with Zoom In") })
        for c in try calls(note) { b.ok(c) }
        #expect(try keys(b, id, "scale") == [100, 120] && keys(b, id, "opacity") == [100, 0] && !b.clip(id).prop("depth").isAnimated)
        b.no(["op": "clear_animation", "clip": clip, "property": "arrival"], "without a ready-made movement", "scale, opacity")
        b.ok(["op": "clear_animation", "clip": clip, "property": "exit"])
        #expect(try keys(b, id, "scale") == [100, 120] && keys(b, id, "opacity").isEmpty)
    }

    /// A slow pull out on a picture that grows by keyframes of its own still grows.
    @Test func aCameraMoveOnOwnKeyframes() throws {
        let (b, id) = try film(), clip = JSON.string(id)
        b.ok(["op": "animate", "clip": clip, "property": "scale", "from": 100, "to": 120])
        let r = b.ok(["op": "apply_motion", "clip": clip, "motion": "slow pull out"]), note = try #require(r.warnings.first { $0.contains("has keyframes for the scale already") })
        for c in try calls(note) { b.ok(c) }
        let k = try keys(b, id, "scale")
        #expect(k.count == 2 && k[0] > k[1] && k[1] == 100, "\(k)")
        // One camera move after the other needs no word.
        #expect(!b.ok(["op": "apply_motion", "clip": clip, "motion": "slow push in"]).warnings.contains { $0.contains("for the scale already") })
    }

    /// What one of several clips lacks is no reason to leave the others as they are. It is told, and refused only when none of them has it.
    @Test func someHaveItAndSomeDont() throws {
        let (b, id) = try film(), other = b.ok(["op": "add_clip", "media": .string(Material.street.path)]).clip, song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "at": 0, "duration": 4]).clip
        b.no(["op": "clear_animation", "clip": "all", "property": "scale"], "has no keyframes")
        b.ok(["op": "apply_motion", "clip": .string(other), "motion": "slow push in"])
        let eased = b.ok(["op": "ease", "clip": "all", "property": "scale", "ease": "snappy"])
        #expect(eased.message.hasPrefix("\(other) ") && eased.warnings.contains { $0.contains(song) && $0.contains(id) && $0.hasSuffix("have no keyframes there and stayed as before.") }, "\(eased)")
        let r = b.ok(["op": "clear_animation", "clip": "videos", "property": "scale"])
        #expect(try !b.clip(other).prop("scale").isAnimated && r.warnings == ["\(b.clip(id).label) has no such movement and stayed as it was."], "\(r)")
        let wiggle: JSON = ["op": "set_expression", "clip": "all", "property": "rotation", "expression": "wiggle(2, 3)"]
        for call in [wiggle, ["op": "bake_expression", "clip": "all", "property": "rotation"]] as [JSON] {
            let r = b.ok(call)
            #expect(try b.clip(id).prop("rotation").isAnimated && b.clip(other).prop("rotation").isAnimated && r.warnings == ["\(b.clip(song).label) has no “rotation” and stayed as it was."], "\(r)")
        }
        // A title is told by its own clips, not by the one that moves it.
        b.ok(["op": "add_title", "title": "Clean Line", "texts": ["Ada", "Math"], "at": 1]); b.ok(["op": "apply_motion", "clip": "title", "motion": "slide in"]); b.ok(["op": "animate", "clip": "all", "property": "blur", "from": 20, "to": 0, "duration": 0.5])
        #expect(b.ok(["op": "ease", "clip": "all", "property": "blur", "ease": "snappy"]).warnings == ["\(b.k(song).label) has no keyframes there and stayed as before."])
        #expect(b.ok(["op": "clear_animation", "clip": "all", "property": "blur"]).warnings == ["\(b.k(song).label) has no such movement and stayed as it was."])
        // A mistake in what is asked for is still one for all of them.
        b.no(["op": "set_expression", "clip": "all", "property": "rotation", "expression": "wigle(2, 3)"], "wigle")
        b.no(["op": "clear_animation", "clip": "all", "property": "scael"], "scael")
    }

    /// “Blur” is the setting of an effect and “width” the scale: at a time they are keyframes there, and the clip as a whole stays as it is.
    @Test func whatIsSetForAMoment() throws {
        let (b, id) = try film(), song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "at": 0, "duration": 4]).clip
        func amounts(_ type: String, _ name: String) throws -> [Double] { try b.clip(id).effects.first { $0.type == type }?.params[name]?.keys.map { $0.v.number.rounded() } ?? [] }
        let r = b.ok(["op": "set", "clip": .string(id), "set": ["blur": 20], "at": 2])
        #expect(r.message.hasSuffix("gaussianBlur.radius goes from 0 px at 0:00.00 to 20 px at 0:02.00 of the clip.") && r.warnings == ["“blur” is gaussianBlur.radius here, a setting of the effect Gaussian Blur, which was put on for it."], "\(r)")
        #expect(b.ok(["op": "set", "clip": .string(id), "set": ["blur": 0], "at": 3]).warnings.isEmpty && b.ok(["op": "set", "clip": .string(id), "set": ["blur": ["radius": 30]], "at": 4]).warnings.isEmpty)
        #expect(try amounts("gaussianBlur", "radius") == [0, 20, 0, 30])
        // The same word for what looks at it afterwards.
        b.ok(["op": "ease", "clip": .string(id), "property": "blur", "ease": "snappy"]); b.ok(["op": "clear_animation", "clip": .string(id), "property": "blur"])
        #expect(try amounts("gaussianBlur", "radius").isEmpty)
        let glow = b.ok(["op": "animate", "clip": "all", "property": "glow", "from": 60, "to": 0, "duration": 1])
        #expect(try amounts("glow", "amount") == [60, 0] && glow.warnings.first == "\(b.clip(song).label) has no “glow” and stayed as it was.", "\(glow)")
        let frame = try b.comp.size, w = JSON.number(frame.x), h = JSON.number(frame.y)
        for (size, v) in [(["width": "50%"], 50), (["width": w], 100), (["width": .number(frame.x / 2), "height": .number(frame.y / 2)], 50), (["width": w, "height": h], 100)] as [(JSON, Double)] {
            let n = try keys(b, id, "scale").count, r = b.ok(["op": "set", "clip": .string(id), "set": size, "at": .number(Double(max(n, 1)))])
            #expect(try keys(b, id, "scale").count == max(n + 1, 2) && keys(b, id, "scale").last == v && r.warnings.isEmpty, "\(r)")
        }
        // Several settings at once are for the whole clip, and it says how one of them moves.
        #expect(b.ok(["op": "set", "clip": .string(id), "set": ["vignette": ["amount": 60, "size": 40]], "at": 1]).warnings == ["“vignette” was set for the whole clip. For keyframes name one setting: “vignette.amount”."])
        b.ok(["op": "set", "clip": .string(id), "set": ["vignette.amount": 20], "at": 1])
        #expect(try amounts("vignette", "amount") == [60, 20])
        b.no(["op": "set", "clip": .string(song), "set": ["blur": 20], "at": 1], "has no “blur”")
    }

    // MARK: Values

    /// From -20 to 0 is from faint to as recorded. 0 was silence, in percent.
    @Test func volumeInDecibels() throws {
        let b = try Bench.trip(), id = b.ok(["op": "add_clip", "media": .string(Material.song.path)]).clip, clip = JSON.string(id)
        for (from, to) in [(JSON(-20), JSON(0)), ("-20 dB", 0), ("-20dB", "0dB")] {
            b.ok(["op": "animate", "clip": clip, "property": "volume", "from": from, "to": to, "duration": 2])
            #expect(try keys(b, id, "volume") == [10, 100], "\(from.string()) \(to.string())")
        }
        b.ok(["op": "animate", "clip": clip, "property": "volume", "from": 0, "to": 100, "duration": 2])
        #expect(try keys(b, id, "volume") == [0, 100])
    }

    /// 130 % opaque is nothing; from 0 to 255 is a fade in another unit, and no picture that grows.
    @Test func whatIsMoreThanVisible() throws {
        let (b, id) = try film(), clip = JSON.string(id)
        b.no(["op": "animate", "clip": clip, "property": "opacity", "from": 100, "to": 130, "duration": 1], "“scale”", #""duration": 1"#)
        #expect(!b.ok(["op": "animate", "clip": clip, "property": "opacity", "from": 0, "to": 255, "duration": 1]).warnings.contains { $0.contains("“scale”") })
        #expect(try keys(b, id, "opacity") == [0, 100])
    }

    /// Without its movement a clip is as it was. In the middle of a pulse it was larger, in that of a spin it stood askew, and so it stayed.
    @Test func whatMovesNoMoreIsAtRest() throws {
        let b = try Bench.trip(), id = b.ok(["op": "add_text", "text": "Hello", "duration": 3]).clip, clip = JSON.string(id)
        for more: JSON in [["scale": 100], ["scale": 140, "rotation": 10, "position": [40, -60], "opacity": 60]] {
            b.ok(["op": "set", "clip": clip, "set": more])
            let was = try b.clip(id)
            for m in PresetRegistry.shared.motions where [.emphasis, .enter, .leave].contains(m.group) && m.kinds.contains(.text) {
                b.ok(["op": "apply_motion", "clip": clip, "motion": .string(m.id)]); b.ok(["op": "clear_animation", "clip": clip])
                let now = try b.clip(id), off = ["scale", "position", "rotation", "rotationX", "rotationY", "depth", "opacity"].filter { now.prop($0).value != was.prop($0).value }
                #expect(off.isEmpty && now.effects.allSatisfy { $0.params["amount"]?.value.number ?? 0 == 0 }, "\(m.name): \(off.map { "\($0) \(now.prop($0).value)" }) \(now.effects)")
                b.ok(["op": "undo", "steps": 2])
            }
        }
        // It stays where it can be seen, however short that was.
        func stays(_ name: String, _ keys: [(Double, JSON)]) throws -> Value {
            b.ok(["op": "animate", "clip": clip, "property": .string(name), "keyframes": .array(keys.map { ["time": .number($0.0), "value": $0.1] })]); b.ok(["op": "clear_animation", "clip": clip])
            defer { b.ok(["op": "undo", "steps": 2]) }
            return try b.clip(id).prop(name).value
        }
        let late = try stays("opacity", [(0, 0), (2, 0), (2.2, 80), (2.8, 80), (3, 0)]), there = try stays("position", [(0, [-600, 50]), (1.5, [0, 50]), (3, [-600, 50])]), round = try stays("rotation", [(0, 0), (3, 360)]), small = try stays("scale", [(0, 100), (1, 40)])
        #expect(late == .number(80) && there == .point(Vec2(0, 50)) && round == .number(0) && small == .point(Vec2(40, 40)), "\(late) \(there) \(round) \(small)")
        // A picture is made larger for a pan, so that no edge is seen on the way. Without the pan it has its size again, also when something else moves it, too.
        let (v, film) = try film()
        for (m, more, said) in [("Pan Left", nil, "scale is 100% again"), ("Handheld", nil, "scale is 100% again"), ("Pan Left", "Pulse", "scale stays at 100%"), ("Slow Push In", nil, "scale stays at 100%")] as [(String, String?, String)] {
            for m in [m, more].compactMap({ $0 }) { v.ok(["op": "apply_motion", "clip": .string(film), "motion": .string(m)]) }
            let r = v.ok(["op": "clear_animation", "clip": .string(film)])
            #expect(try v.clip(film).prop("scale").value == .point(Vec2(100, 100)) && v.clip(film).props.values.allSatisfy { !$0.isAnimated } && r.message.contains(said), "\(m): \(r.all)")
        }
        // Without its zoom Ken Burns still goes to the side, and an edge was seen on the way.
        v.ok(["op": "apply_motion", "clip": .string(film), "motion": "Ken Burns"])
        let large = v.ok(["op": "clear_animation", "clip": .string(film), "property": "scale"]), k = try v.clip(film)
        #expect(k.prop("scale").value.point.x > 110 && !k.prop("scale").isAnimated && k.prop("position").isAnimated && large.message.contains(", so that it fills the frame while it moves"), "\(large.all)")
        v.ok(["op": "undo", "steps": 2])
        // What was larger by itself stays so.
        v.ok(["op": "set", "clip": .string(film), "scale": 140]); v.ok(["op": "apply_motion", "clip": .string(film), "motion": "Pan Left"]); v.ok(["op": "clear_animation", "clip": .string(film)])
        #expect(try v.clip(film).prop("scale").value == .point(Vec2(140, 140)))
    }

    @Test func transparencyIsTheOtherWayRound() throws {
        let b = try Bench.colors()
        func keys(_ call: [String: JSON]) throws -> [[Double]] {
            defer { b.ok(["op": "undo"]) }
            b.ok(.object(call.merging(["clip": "c1"]) { a, _ in a }))
            return try b.clip("c1").prop("opacity").keys.map { [$0.t, $0.v.number] }
        }
        let all = try [keys(["op": "animate", "property": "transparency", "from": 0, "to": 100, "start": 0, "end": 1]), keys(["op": "animate", "property": "transparency", "from": 0, "to": 1, "start": 0, "end": 1]),
                       keys(["op": "animate", "property": "transparency", "keyframes": [["time": 0, "value": "30%"], ["time": 1, "value": 0.5]]]), keys(["op": "set", "at": 1, "set": ["transparency": 70]])]
        #expect(all == [[[0, 100], [1, 0]], [[0, 100], [1, 0]], [[0, 70], [1, 50]], [[0, 100], [1, 30]]])
    }

    /// Words that appear one letter after the other are no keyframes for the words.
    @Test func wordsThatAppear() throws {
        let (b, _) = try film(), id = b.ok(["op": "add_text", "text": "Hello world", "at": 1, "duration": 3]).clip, clip = JSON.string(id)
        #expect(b.ok(["op": "animate", "clip": clip, "property": "text", "from": "", "to": "Hello world", "duration": 1]).warnings.contains { $0.contains("“reveal”") })
        #expect(try keys(b, id, "reveal") == [0, 100] && b.clip(id).says == "Hello world" && !b.clip(id).prop("text").isAnimated)
        b.ok(["op": "animate", "clip": clip, "property": "text", "from": "Hello world", "to": "", "duration": 1])
        #expect(try keys(b, id, "reveal") == [0, 100, 100, 0] && b.clip(id).prop("reveal").keys.map(\.t) == [0, 1, 2, 3])
        // From 0 to 100 is meant for something else than what it says.
        b.no(["op": "animate", "clip": clip, "property": "text", "from": 0, "to": 100], "the words themselves", #""property": "reveal""#)
        b.no(["op": "animate", "clip": clip, "property": "text", "from": 100, "to": 120], "the words themselves", #""property": "scale""#)
        b.no(["op": "animate", "clip": clip, "property": "text"], "Say the values", #""property": "reveal""#)
        #expect(try b.clip(id).says == "Hello world")
        // A text that is a number can count.
        let n = b.ok(["op": "add_text", "text": "0", "at": 1, "duration": 3]).clip
        b.ok(["op": "animate", "clip": .string(n), "property": "text", "from": 0, "to": 100])
        #expect(try b.clip(n).prop("text").isAnimated)
    }

    // MARK: Times

    /// In a group clips have times of their own. One that only the video can have is one of the video.
    @Test func timesInAGroup() throws {
        let b = try Bench.trip()
        for m in [Material.beach, Material.street] { b.ok(["op": "add_clip", "media": .string(m.path)]) }
        let id = b.ok(["op": "add_text", "text": "Hello", "at": 7, "duration": 2]).clip, street = try #require(try Timeline.lane(0, of: b.comp).last).id
        b.ok(["op": "group_clips", "clip": [.string(street), .string(id)], "name": "End"])
        let group = try #require(try b.project.comps.first { $0.name == "End" }), k = try #require(group.clip(id))
        #expect(k.start == 1)
        let r = b.ok(["op": "animate", "clip": .string(id), "property": "opacity", "from": 0, "to": 100, "start": 7, "end": 8])
        let now = try #require(try b.project.comp(group.id)?.clip(id)).prop("opacity").keys.map(\.t)
        #expect(now == [0, 1] && r.warnings.contains { $0.contains("times on the timeline") } && r.message.contains("0:07.00–0:08.00 of the video"), "\(now) \(r.message) \(r.warnings)")
        // What the clip can have is a time of the clip.
        b.ok(["op": "clear_animation", "clip": .string(id)])
        b.ok(["op": "animate", "clip": .string(id), "property": "opacity", "from": 0, "to": 100, "start": 1, "end": 2])
        #expect(try b.project.comp(group.id)?.clip(id)?.prop("opacity").keys.map(\.t) == [1, 2])
    }

    /// The end is read by the same clock as the start.
    @Test func anEndAfterTheClip() throws {
        let (b, _) = try film(), id = b.ok(["op": "add_text", "text": "Hello", "at": 3, "duration": 2]).clip
        b.ok(["op": "animate", "clip": .string(id), "property": "opacity", "from": 0, "to": 100, "start": 4, "end": 6])
        #expect(try b.clip(id).prop("opacity").keys.map(\.t) == [1, 2])
    }

    // MARK: Anchors

    /// 0 % is the top left corner and 50 % the middle, as in other programs.
    @Test func anchorsInPercent() throws {
        let (b, id) = try film(), clip = JSON.string(id), size = try Sizing.natural(b.clip(id), b.project, b.comp)
        for (said, at) in [("50%, 50%", Vec2.zero), ("0%, 0%", Vec2(-size.x / 2, -size.y / 2)), ("100%, 50%", Vec2(size.x / 2, 0)), ("center", .zero), ("top left", Vec2(-size.x / 2, -size.y / 2)), ("bottom", Vec2(0, size.y / 2))] {
            b.ok(["op": "set", "clip": clip, "anchor": .string(said)])
            let a = try b.clip(id).prop("anchor").value.point
            #expect(abs(a.x - at.x) < 0.01 && abs(a.y - at.y) < 0.01, "\(said): \(a)")
        }
    }
}
