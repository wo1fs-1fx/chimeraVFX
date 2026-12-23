import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// What small models and people in a hurry send: other names, other units, things in boxes, commands of other programs.
/// It does what is meant, and says how it was read; nothing is dropped without a word.
@Lane4 struct SloppyTests {
    private func bench() throws -> Bench { try Bench.colors() }
    private func number(_ b: Bench, _ id: ID, _ prop: String) throws -> Double { try b.clip(id).prop(prop).value.number }
    private func point(_ b: Bench, _ id: ID, _ prop: String) throws -> Vec2 { try b.clip(id).prop(prop).value.point }

    // MARK: Names

    @Test func namesWithMoreWordsAndUnits() throws {
        let b = try bench()
        let t = try b.clip(b.ok(["op": "add_text", "text": "Hi", "start_ms": 1500, "durationInFrames": 30]).clip)
        #expect(t.start == 1.5 && t.duration == 1)
        let r = b.ok(["op": "split", "clip": "c1", "split_time": 1])
        #expect(r.warnings.contains("“split_time” was taken as “at”."), "\(r.warnings)")
        #expect(try b.clip("c1").duration == 1)
        for (range, start, end) in [([2, 4], 2.0, 4.0), ("2-6", 2, 6), (["start": 1, "end": "0:03"], 1, 3), ("0:02 to 0:05", 2, 5)] as [(JSON, Double, Double)] {
            let k = try b.clip(b.ok(["op": "add_text", "text": .string("Hi \(start)–\(end)"), "range": range]).clip)
            #expect(k.start == start && k.end == end, "\(range.string())")
        }
        // What nobody can guess is told, with what there is.
        let odd = b.ok(["op": "add_text", "text": "Hi", "wobble": 3])
        #expect(odd.warnings.contains { $0.contains("wobble") && $0.contains("ignored") }, "\(odd.warnings)")
        #expect(b.ok(["op": "set", "clip": "c6", "new_text": "Later", "clip_name": "Greeting", "opacity_percent": 40]).ok)
        let c = try b.clip("c6")
        #expect(c.name == "Greeting" && c.prop("text").value.text == "Later" && c.prop("opacity").value.number == 40)
    }

    /// With a unit a name means what it means without one. The “in” of "fade_in_ms" was taken for the one of "duration in ms", and “fade” and “source” are something else.
    @Test func aUnitChangesNothingAboutTheName() throws {
        let b = try Bench.full()
        #expect(b.ok(["op": "set", "clip": "c6", "fade_in_ms": 1000, "fade_out_ms": 2000]).message == "c6 “song”: fadeIn 0 s → 1 s, fadeOut 0 s → 2 s.")
        let words = try b.clip(b.ok(["op": "add_text", "text": "Bye", "at": 5, "fade_in_ms": 500]).clip).prop("opacity"), film = try b.clip(b.ok(["op": "add_clip", "media": "beach", "source_in_seconds": 1, "source_out_seconds": 3]).clip)
        #expect(words.keys.map(\.t) == [0, 0.5] && film.sourceIn == 1 && film.duration == 2)
        #expect(b.ok(["op": "trim", "clip": "c1", "source_in_ms": 1000, "source_out_ms": 3000]).message.contains("plays 0:01.00–0:03.00 of the file"))
        for (op, args, times) in [
            ("add_clip", ["media": "beach"], ["in": 1, "duration": 2]), ("add_clip", ["media": "beach"], ["clip_in": 1, "clip_out": 3]), ("add_clip", ["media": "song"], ["audio_fade_in": 1, "fade_out": 2]), ("add_text", ["text": "Hi"], ["start": 1, "end": 3]),
            ("set", ["clip": "c1"], ["source_in": 1, "source_out": 3]), ("set", ["clip": "c4"], ["start": 6, "end": 9]), ("set", ["clip": "c4"], ["fade_in_duration": 1]), ("trim", ["clip": "c6"], ["end": 7, "fade_out": 2]), ("trim", ["clip": "c1"], ["video_in": 1]), ("slip", ["clip": "c1"], ["trim_in": 1]),
            ("replace_media", ["clip": "c1", "media": "street"], ["source_in": 1]), ("fade", ["clip": "c1"], ["in": 1, "out": 2]), ("fade", [:], ["fade_in": 1, "fade_out": 2]), ("fade_audio", ["clip": "c6"], ["out": 2]), ("fade_audio", ["clip": "c6"], ["duration": 3]), ("fade_out_audio", ["clip": "c6"], ["start": 17, "end": 19]),
            ("mute", ["clip": "c1"], ["start": 1, "end": 3]), ("speed_up", ["clip": "c2"], ["duration": 2]), ("remove_text", [:], ["from": 2, "to": 3]), ("delete_clips", ["clip": "c4"], ["from": 0, "to": 5]), ("animate", ["clip": "c1", "property": "scale", "to": 120], ["start": 1, "end": 2]),
        ] as [(String, [String: JSON], [String: Double])] {
            func after(_ unit: String, _ f: Double) throws -> (ok: Bool, comp: Comp) {
                let b = try Bench.full(), r = b.run(.object(args.merging(["op": .string(op)]) { $1 }.merging(times.map { ($0.key + (unit == "InFrames" && $0.key.hasSuffix("in") ? "_frames" : unit), .number($0.value * f)) }) { $1 }))
                return (r.ok, try b.comp)
            }
            let plain = try after("", 1)
            for (unit, f) in [("_seconds", 1), ("_ms", 1000), ("InFrames", 30)] as [(String, Double)] { let x = try after(unit, f); #expect(x.ok == plain.ok && x.comp == plain.comp, "\(op) \(times) with \(unit)") }
        }
    }

    @Test func framesAreMoments() throws {
        let b = try bench(), r = b.ok(["op": "render_frame", "frame": 45, "width": 160])
        #expect(r.message.contains("0:01.50"), "\(r.message)")
    }

    @Test func commandsInBoxes() throws {
        let b = try bench()
        for j in [
            ["command": ["op": "add_text", "project": "trip", "text": "Boxed"]],
            ["tool": "add_text", "arguments": ["project": "trip", "text": "Boxed"]],
            ["name": "add_text", "input": ["project": "trip", "text": "Boxed"]],
            ["function": ["name": "add_text", "arguments": #"{"project": "trip", "text": "Boxed"}"#]],
            ["add_text": ["project": "trip", "text": "Boxed"]],
            ["command": "add_text trip text=Boxed"],
            "add_text trip Boxed",
        ] as [JSON] {
            let r = b.engine.run(j, who: "tester")
            #expect(r.ok, "\(j.string()) → \(r.message)")
            if r.ok { #expect(try b.clip(r.clip).prop("text").value.text == "Boxed", "\(j.string())") }
        }
        // A list is a batch.
        #expect(b.engine.run([["op": "add_text", "project": "trip", "text": "A"], ["op": "add_text", "project": "trip", "text": "B"]], who: "tester").ok)
        #expect(!b.engine.run(["command": ["wobble": 1]], who: "tester").ok)
    }

    // MARK: Values

    @Test func unitsAreUnderstood() throws {
        let b = try bench()
        for (name, value, want, note) in [
            ("opacity", 0.5, 50, true), ("opacity", "50%", 50, false), ("opacity", 40, 40, false), ("opacity", 1, 100, true), ("opacity", "1%", 1, false), ("opacity", "0.25x", 25, false),
            ("rotation", "0.5turn", 180, false), ("rotation", "45°", 45, false), ("rotation", "45%", 45, true), ("leading", 1.2, 120, true), ("leading", 130, 130, false),
            ("size", 40, 40, false), ("size", "2x", 80, true), ("size", "150%", 120, true), ("size", "10%", 36, true),
        ] as [(String, JSON, Double, Bool)] {
            let r = b.ok(["op": "set", "clip": "c6", "set": [name: value]]), now = try number(b, "c6", name)
            #expect(abs(now - want) < 0.01, "\(name) \(value.string()) became \(now)")
            #expect(r.warnings.isEmpty != note, "\(name) \(value.string()): \(r.warnings)")
        }
        b.ok(["op": "set", "clip": "c6", "scale": 1.5])
        #expect(try point(b, "c6", "scale") == Vec2(150, 150))
        b.ok(["op": "set", "clip": "c6", "scale_x": 1.2])
        #expect(try point(b, "c6", "scale") == Vec2(120, 150))
        b.ok(["op": "set", "clip": "c6", "all_caps": true])
        #expect(try b.clip("c6").prop("case").value.text == "upper")
        b.ok(["op": "set", "clip": "c6", "uppercase": false])
        #expect(try b.clip("c6").prop("case").value.text == "asTyped")
    }

    /// "+20%" and "-10" are more and less than now, where nothing is ever below zero.
    @Test func aSignMeansMoreOrLess() throws {
        let b = try Bench.full()
        for (clip, name, value, want, note) in [
            ("c6", "volume", "80%", 80, false), ("c6", "volume", "+20%", 100, true), ("c6", "volume", "-30%", 70, true), ("c6", "volume", "+30", 100, true), ("c6", "volume", "-6", 50.1, true), ("c6", "volume", "+6 dB", 199.5, false),
            ("c4", "opacity", "-20%", 80, true), ("c4", "opacity", "+50%", 100, true), ("c4", "opacity", "-=0.3", 70, false), ("c4", "size", 40, 40, false), ("c4", "size", "+10", 50, true), ("c4", "size", "-10%", 45, true), ("c4", "size", "+=10%", 49.5, false),
            // What can be below zero is set.
            ("c4", "rotation", "-20", -20, false), ("c4", "tracking", "+5", 5, false), ("c4", "x", "+400", 400, false), ("c4", "x", "-400", -400, false), ("c4", "x", "+=10%", -336, false),
        ] as [(String, String, JSON, Double, Bool)] {
            let r = b.ok(["op": "set", "clip": .string(clip), "set": [name: value]]), now = name == "x" ? try point(b, clip, "position").x : try number(b, clip, name)
            #expect(abs(now - want) < 0.05, "\(name) \(value.string()) became \(now)")
            #expect(r.warnings.contains { $0.contains("read as a") || $0.contains("read as -6 dB") } == note, "\(name) \(value.string()): \(r.warnings)")
        }
        // The call in the note sets it.
        #expect(b.ok(["op": "set", "clip": "c6", "volume": "-50%"]).all.contains("- 50% = 149.5%. To set it to 50% write “50%”."))
        for (value, want) in [("80%", Vec2(80, 80)), ("+20%", Vec2(100, 100)), ("-50%", Vec2(50, 50)), ("-100%", Vec2(-100, -100)), ("+=10", Vec2(-110, -110))] as [(JSON, Vec2)] {
            b.ok(["op": "set", "clip": "c1", "scale": value])
            #expect(try point(b, "c1", "scale") == want, "\(value.string())")
        }
        // A sign for each side. (A list of numbers is how a mirrored picture is stored.)
        for (value, want) in [("100%, 100%", Vec2(100, 100)), ("+20%, +20%", Vec2(120, 120)), (.array(["-20%", "-20%"]), Vec2(100, 100)), (.object(["x": "+10", "y": "+10"]), Vec2(110, 110)), ("+=10, +=10", Vec2(120, 120)), ("+10% -20%", Vec2(130, 100)), ("-100, 100", Vec2(-100, 100)), (.array([-50, -50]), Vec2(-50, -50))] as [(JSON, Vec2)] {
            let r = b.ok(["op": "set", "clip": "c1", "scale": value])
            #expect(try point(b, "c1", "scale") == want, "\(value.string()): \(r.all)")
        }
        #expect(b.ok(["op": "set", "clip": "c2", "scale": "+20%, +20%"]).warnings == ["“scale”: “+20%” was read as a change, 100% + 20% = 120%. To set it to 20% write “20%”."])
        b.ok(["op": "set", "clip": "c2", "position": "10, 10"]); b.ok(["op": "set", "clip": "c2", "position": "+=10, -=30"])
        #expect(try point(b, "c2", "position") == Vec2(20, -20))
        // Times and lengths, as trim has them.
        for (value, start, end) in [(["duration": "+1"], 1, 5), (["length": "-50%"], 1, 3), (["start": "+0.5"], 1.5, 3.5), (["end": "-1"], 1.5, 2.5)] as [(JSON, Double, Double)] {
            b.ok(["op": "set", "clip": "c4", "set": value])
            let k = try b.clip("c4")
            #expect(k.start == start && k.end == end, "\(value.string()): \(k.start)–\(k.end)")
        }
        b.ok(["op": "trim", "clip": "c4", "duration": "+1"])
        #expect(try b.clip("c4").duration == 2)
        for (value, want) in [("+20%", 1.2), ("-50%", 0.6), ("+=0.4", 1), ("+1", 2), ("50%", 0.5)] as [(JSON, Double)] {
            b.ok(["op": "set", "clip": "c1", "speed": value])
            #expect(try b.clip("c1").speed == want, "\(value.string())")
        }
        // Settings of effects, and the ends of a movement.
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "set": ["amount": 40]])
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "set": ["amount": "+20%"]])
        #expect(try b.clip("c1").effects.first { $0.type == "glow" }?.params["amount"]?.value == .number(60))
        b.ok(["op": "animate", "clip": "c4", "property": "size", "from": "100%", "to": "+20%"])
        #expect(try b.clip("c4").prop("size").keys.map(\.v.number) == [49.5, 59.4])
    }

    @Test func loudness() throws {
        let b = try Bench.full()
        for (value, want) in [("-6dB", 50.1), (0.4, 40), (1, 100), (1.5, 150), ("80%", 80), (60, 60)] as [(JSON, Double)] {
            b.ok(["op": "set", "clip": "c6", "volume": value])
            let now = try number(b, "c6", "volume")
            #expect(abs(now - want) < 0.05, "\(value.string()) became \(now)")
        }
        b.ok(["op": "set", "clip": "c6", "volume_db": -12])
        #expect(try abs(number(b, "c6", "volume") - 25.1) < 0.05)
        #expect(b.ok(["op": "set", "clip": "c6", "fade_in": 1]).ok)
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": "fade out"]).ok)
        #expect(try number(b, "c6", "fadeIn") == 1 && number(b, "c6", "fadeOut") > 0)
    }

    @Test func places() throws {
        let b = try bench()
        func put(_ j: JSON) throws -> (at: Vec2, notes: [String]) {
            var o: [String: JSON] = ["op": "set", "clip": "c6"]
            b.ok(["op": "set", "clip": "c6", "position": "7, 7"])
            for (k, v) in j.object ?? [:] { o[k] = v }
            let r = b.ok(.object(o))
            return (try point(b, "c6", "position"), r.warnings)
        }
        // Percent are measured from the top left corner, pixels from the middle (the frame is 640×360).
        #expect(try put(["x": "50%", "y": "80%"]).at == Vec2(0, 108))
        #expect(try put(["position": "25%, 25%"]).at == Vec2(-160, -90))
        #expect(try put(["position": [40, -30]]).at == Vec2(40, -30))
        let bottom = try put(["position": "bottom"]).at
        #expect(bottom.x == 0 && bottom.y > 90)
        #expect(try put(["position": ["center", "bottom"]]).at == bottom)
        #expect(try put(["x": "center", "y": "bottom"]).at == bottom)
        // Pixels from the top left corner, where only those make sense.
        let web = try put(["position": [320, 300]])
        #expect(web.at == Vec2(0, 120) && web.notes.contains { $0.contains("top left") }, "\(web)")
        #expect(try put(["x": 320, "y": 180]).at == .zero)
        #expect(try put(["position": "center"]).at == .zero)
        b.no(["op": "set", "clip": "c6", "position": 5], "two numbers")
        #expect(b.no(["op": "set", "clip": "c6", "position": 0.5], "two numbers").warnings.isEmpty)
        // Parts of the frame, as many tools count them. Whole numbers alone are pixels, and what says so is, too.
        for (said, x, y) in [(["position": [0.5, 0.85]], 0, 126), (["x": 0.25, "y": 1], -160, 180), (["position": "0.5, 0.25"], 0, -90), (["position": ["x": "center", "y": 0.75]], 0, 90), (["y": 0.85], 7, 126),
                             // It can be a little outside.
                             (["position": [0.5, 1.1]], 0, 216), (["position": "-0.25, 0.5"], -480, 0), (["x": 0.5, "y": 1.25], 0, 270), (["position": [-0.25, 1.25]], -480, 270)] as [(JSON, Double, Double)] {
            let r = try put(said)
            #expect((r.at - Vec2(x, y)).length < 1e-6 && r.notes.contains { $0.contains("as parts of the frame, from its ") }, "\(said): \(r)")
        }
        for (said, x, y) in [(["position": [1, 1]], 1, 1), (["position": [0, 1]], 0, 1), (["x": 1], 1, 7), (["position": ["0.5px", "0.5px"]], 0.5, 0.5), (["x": "+=0.5"], 7.5, 7), (["position": [0.5, 40]], 0.5, 40), (["x": -0.2], -0.2, 7), (["position": [-1.5, 1.5]], -1.5, 1.5)] as [(JSON, Double, Double)] {
            let r = try put(said)
            #expect((r.at - Vec2(x, y)).length < 1e-6 && r.notes.isEmpty, "\(said): \(r)")
        }
        let new = b.ok(["op": "add_text", "text": "Low", "at": 0, "duration": 1, "x": 0.5, "y": 0.75])
        #expect(try point(b, new.clip, "position") == Vec2(0, 90))
        // For a new clip a single number can only be the time.
        #expect(try b.clip(b.ok(["op": "add_text", "text": "Hi", "position": 3]).clip).start == 3)
        #expect(try b.clip(b.ok(["op": "add_solid", "color": "red", "position": "start"]).clip).start == 0)
    }

    /// The places of one movement are counted in the same way.
    @Test func placesOfAMovement() throws {
        let b = try bench()
        func goes(_ more: [String: JSON]) throws -> [Vec2] {
            b.ok(.object(["op": "animate", "clip": "c6", "duration": 1].merging(more) { $1 }))
            let l = try b.clip("c6").prop("position").keys.map(\.v.point)
            b.ok(["op": "undo"])
            return l
        }
        #expect(try goes(["property": "position", "from": [0.25, 0.5], "to": [0.75, 0.5]]) == [Vec2(-160, 0), Vec2(160, 0)])
        #expect(try goes(["property": "position", "from": [0, 1], "to": [0.5, 0.5]]) == [Vec2(-320, 180), .zero])
        #expect(try goes(["property": "position", "keyframes": [[0, [0.5, 1]], [1, [1, 1]]]]) == [Vec2(0, 180), Vec2(320, 180)])
        #expect(try goes(["property": "x", "from": 0, "to": 0.5]) == [Vec2(-320, 0), .zero])
        #expect(try goes(["property": "x, y", "from": ["x": 0.5, "y": 1], "to": ["x": 0.75, "y": 1]]) == [Vec2(0, 180), Vec2(160, 180)])
        #expect(try goes(["property": "position", "from": [0, 0], "to": [1, 1]]) == [.zero, Vec2(1, 1)])
        // From below the frame, and from the left of it.
        #expect(try goes(["property": "position", "from": [0.5, 1.2], "to": [0.5, 0.85]]) == [Vec2(0, 252), Vec2(0, 126)])
        #expect(try goes(["from": ["x": -0.3, "y": 0.5], "to": ["x": 0.5, "y": 0.5]]) == [Vec2(-512, 0), .zero])
        #expect(try goes(["property": "position", "keyframes": [[0, [0.5, 1.2]], [1, [0.5, 1]]]]) == [Vec2(0, 252), Vec2(0, 180)])
        #expect(try goes(["property": "position", "from": ["50%", "50%"], "to": [0.5, 0.75]]) == [.zero, Vec2(0, 90)])
        // A shake made by hand is one in pixels.
        #expect(try goes(["property": "position", "keyframes": [[0, [0, 0]], [0.1, [1.5, -1]], [0.2, [0.5, 0.5]], [0.3, [0, 0]]]]) == [.zero, Vec2(1.5, -1), Vec2(0.5, 0.5), .zero])
        b.ok(["op": "set", "clip": "c6", "at": 1, "set": ["position": [0.75, 0.5]]])
        #expect(try b.clip("c6").prop("position").keys.map(\.v.point) == [.zero, Vec2(160, 0)])
        // A title goes there as a whole.
        let title = b.ok(["op": "add_title", "title": "Lower Third", "texts": ["Anna Lee", "Director"], "at": 0, "duration": 3])
        #expect(b.ok(["op": "set", "clip": .string(title.clip), "set": ["position": [0.5, 0.25]]]).message.contains("→ 0, -90 px"))
    }

    @Test func widthAndHeightAreOneSize() throws {
        let b = try Bench.full()
        b.ok(["op": "set", "clip": "c1", "width": 320, "height": 180])
        #expect(try point(b, "c1", "scale") == Vec2(50, 50))
        b.ok(["op": "set", "clip": "c1", "width": 640, "height": 360])
        #expect(try point(b, "c1", "scale") == Vec2(100, 100))
        // A shape has a size of its own.
        let s = b.ok(["op": "add_shape", "shape": "circle", "width": 90, "height": 60]).clip
        #expect(try point(b, s, "shapeSize") == Vec2(90, 60))
        // “Size” in pixels is the same, and of two large numbers nobody means percent.
        for (name, v, to, isTold) in [("size", "320x180", Vec2(50, 50), false), ("size", ["width": 320, "height": 180], Vec2(50, 50), false), ("size", [320, 180], Vec2(50, 50), true), ("scale", [480, 270], Vec2(75, 75), true), ("size", [60, 60], Vec2(60, 60), false), ("scale", [150, 120], Vec2(150, 120), false)] as [(String, JSON, Vec2, Bool)] {
            let r = b.ok(["op": "set", "clip": "c1", "set": [name: v]])
            #expect(try point(b, "c1", "scale") == to && r.warnings.contains { $0.contains("“\(name)” is in percent, so ") && $0.contains(" was read as pixels.") } == isTold, "\(name) \(v.string()): \(r)")
        }
        #expect(b.ok(["op": "set", "clip": "c1", "set": ["size": "320x180"]]).message.hasSuffix("scale is 50% now, all the time (it was 150, 120%) (320×180 px)."))
        b.ok(["op": "set", "clip": "c1", "at": 1, "set": ["size": [640, 360]]])
        #expect(b.k("c1").prop("scale").keys.map(\.v.point) == [Vec2(50, 50), Vec2(100, 100)])
        b.ok(["op": "animate", "clip": "c1", "property": "size", "from": [160, 90], "to": "320x180"])
        #expect(b.k("c1").prop("scale").keys.map(\.v.point) == [Vec2(25, 25), Vec2(50, 50)])
        #expect(try point(b, b.ok(["op": "add_clip", "media": .string(Material.beach.path), "size": [320, 180]]).clip, "scale") == Vec2(50, 50))
        #expect(try point(b, b.ok(["op": "add_shape", "shape": "rect", "size": "320x180"]).clip, "shapeSize") == Vec2(320, 180))
    }

    // MARK: Shapes and masks

    @Test func linesFromHereToThere() throws {
        let b = try bench()
        let a = try b.clip(b.ok(["op": "add_shape", "shape": "arrow", "from": "0%, 100%", "to": "center", "color": "red"]).clip)
        // From the lower left corner of a 640×360 frame to its middle.
        #expect(a.prop("position").value.point == Vec2(-160, 90))
        #expect(a.prop("shapeSize").value.point == Vec2(367, 0))
        #expect(abs(a.prop("rotation").value.number + 29.4) < 0.05)
        #expect(a.prop("stroke").value.color == RGBA(hex: 0xFF0000))
        let web = b.ok(["op": "add_shape", "shape": "line", "x1": 100, "y1": 300, "x2": 500, "y2": 300]), l = try b.clip(web.clip)
        #expect(l.prop("position").value.point == Vec2(-20, 120) && l.prop("shapeSize").value.point == Vec2(400, 0) && web.warnings.contains { $0.contains("top left") }, "\(web.warnings)")
        let box = try b.clip(b.ok(["op": "add_shape", "shape": "rect", "from": "25%, 25%", "to": "75%, 75%", "end": 2]).clip)
        #expect(box.prop("shapeSize").value.point == Vec2(320, 180) && box.prop("position").value.point == .zero && box.duration == 2)
        b.no(["op": "add_shape", "shape": "arrow", "from": "top left"], "belong together")
        b.no(["op": "add_shape", "shape": "arrow", "from": "center", "to": "center"], "same place")
    }

    @Test func masksAsBoxes() throws {
        let b = try bench()
        func mask(_ j: [String: JSON]) throws -> (center: Vec2, size: Vec2) {
            let r = b.ok(.object(j.merging(["op": "add_mask", "clip": "c1"]) { a, _ in a })), m = try #require(b.clip("c1").masks.first { $0.id == r.data["mask"]?.text })
            return (m.props["center"]?.value.point ?? Vec2(50, 50), m.props["size"]?.value.point ?? Vec2(50, 50))
        }
        #expect(try mask(["shape": "rect", "x": 10, "y": 20, "width": 40, "height": 30]) == (Vec2(30, 35), Vec2(40, 30)))
        // As a corner this would leave the picture, so it is the middle.
        #expect(try mask(["shape": "rect", "x": 25, "y": 50, "width": 50, "height": 100]) == (Vec2(25, 50), Vec2(50, 100)))
        #expect(try mask(["left": 0.1, "top": 0.1, "right": 0.5, "bottom": 0.6]) == (Vec2(30, 35), Vec2(40, 50)))
        // Pixels of a 640×360 picture.
        #expect(try mask(["x": 160, "y": 90, "width": 320, "height": 180]) == (Vec2(50, 50), Vec2(50, 50)))
        #expect(try mask(["center": [320, 90], "size": "0.5, 0.25"]) == (Vec2(50, 25), Vec2(50, 25)))
        // One side leaves the other as it is.
        b.ok(["op": "remove_mask", "clip": "c1"])
        b.ok(["op": "add_mask", "clip": "c1", "center": "30%, 40%"])
        b.ok(["op": "set_mask", "clip": "c1", "x": 70])
        #expect(try b.clip("c1").masks[0].props["center"]?.value.point == Vec2(70, 40))
        b.ok(["op": "set_mask", "clip": "c1", "set": ["x": 0, "y": 0, "width": 50, "height": 50]])
        #expect(try b.clip("c1").masks[0].props["center"]?.value.point == Vec2(25, 25))
        #expect(b.ok(["op": "set_mask", "clip": "c1", "wobble": 1, "feather": 8]).warnings.contains { $0.contains("wobble") })
    }

    // MARK: Effects and movement

    @Test func effectsInManyForms() throws {
        let b = try bench()
        func effects(_ j: JSON) throws -> [Effect] {
            b.ok(["op": "remove_effect", "clip": "c1", "effect": "all"])
            b.ok(["op": "add_effect", "clip": "c1", "effect": j])
            return try b.clip("c1").effects
        }
        b.ok(["op": "add_effect", "clip": "c1", "effect": "glow"])
        for j in [["glow": 40], ["glow": ["amount": 40]], [["type": "glow", "settings": ["amount": 40]]], [["name": "glow", "amount": 40]], #"[{"type": "glow", "amount": 40}]"#] as [JSON] {
            let e = try effects(j)
            #expect(e.map(\.type) == ["glow"] && e[0].params["amount"]?.value.number == 40, "\(j.string())")
        }
        #expect(try effects([["type": "glow", "amount": 40], "vignette"]).map(\.type) == ["glow", "vignette"])
        #expect(try effects("glow, vignette").map(\.type) == ["glow", "vignette"])
        // The place of an effect as x and y, in percent, in parts of 1 or in pixels of the picture.
        for (x, y) in [(20, 30), (0.2, 0.3), ("128px", "108px")] as [(JSON, JSON)] {
            b.ok(["op": "remove_effect", "clip": "c1", "effect": "all"])
            let r = b.ok(["op": "add_effect", "clip": "c1", "effect": "lens flare", "x": x, "y": y])
            #expect(try b.clip("c1").effects[0].params["position"]?.value.point == Vec2(20, 30), "\(x.string()): \(r.all)")
        }
        b.ok(["op": "set_effect", "clip": "c1", "effect": "lens flare", "x": 320])
        #expect(try b.clip("c1").effects[0].params["position"]?.value.point == Vec2(50, 30))
        #expect(b.ok(["op": "set_effect", "clip": "c1", "effect": "lens flare", "wobble": 1, "size": 80]).warnings.contains { $0.contains("wobble") })
        b.no(["op": "add_effect", "clip": "c1", "effect": ["blorp": 1]], "blorp")
    }

    @Test func severalPropertiesAtOnce() throws {
        let b = try bench()
        func keys(_ prop: String) throws -> [String] { try b.clip("c6").prop(prop).keys.map { "\($0.t.short):\($0.v.components?.map(\.short).joined(separator: "/") ?? "?")" } }
        b.ok(["op": "animate", "clip": "c6", "from": ["scale": 80, "opacity": 0], "to": ["scale": 100, "opacity": 100], "start": 0, "end": 1])
        #expect(try keys("scale") == ["0:80/80", "1:100/100"] && keys("opacity") == ["0:0", "1:100"])
        b.ok(["op": "animate", "clip": "c6", "keyframes": [["time": 0, "rotation": 0, "opacity": 100], ["time": 1, "rotation": 90], ["time": 2, "opacity": 0]]])
        #expect(try keys("rotation") == ["0:0", "1:90"] && keys("opacity") == ["0:100", "2:0"])
        // What was there after the new keyframes stays.
        b.ok(["op": "animate", "clip": "c6", "property": "opacity", "keyframes": [["frame": 0, "value": "0%"], ["time_ms": 500, "value": "100%"]]])
        #expect(try keys("opacity") == ["0:0", "0.5:100", "2:0"])
        b.ok(["op": "animate", "clip": "c6", "property": "scale", "keyframes": ["0": 100, "1": 120]])
        #expect(try keys("scale") == ["0:100/100", "1:120/120"])
        b.ok(["op": "animate", "clip": "c6", "property": "position", "keyframes": [["time": 0, "x": 0, "y": 0], ["time": 1, "x": 100, "y": 50]]])
        #expect(try keys("position") == ["0:0/0", "1:100/50"])
        // Off screen is where things fly in from: nothing is corrected here.
        #expect(b.ok(["op": "animate", "clip": "c6", "property": "position", "from": [640, 0], "to": [0, 0], "start": 0, "end": 1]).ok)
        #expect(try keys("position") == ["0:640/0", "1:0/0"])
    }

    @Test func rampsFromOneSpeedToAnother() throws {
        let b = try Bench.full()
        b.ok(["op": "speed_ramp", "clip": "c1", "start_speed": 1, "end_speed": 3])
        // Five seconds at two times the speed on average.
        #expect(try abs(b.clip("c1").duration - 2.5) < 0.05)
        b.ok(["op": "speed_ramp", "clip": "c1", "points": [["time": "0%", "speed": 1], ["time": "50%", "speed": 1], ["time": "50%", "speed": 0.5], ["time": "100%", "speed": 0.5]], "smooth": false])
        #expect(try abs(b.clip("c1").duration - 7.5) < 0.1)
        b.no(["op": "speed_ramp", "clip": "c1", "points": [["time": "50%"]]], "speed")
    }

    /// 0 and "0%" are the same place, and so are "end" and "100%". No two keyframes are at one time.
    @Test func rampsAtParts() throws {
        let b = try Bench.full()
        func ramp(_ times: [JSON], _ speeds: [Double] = [2, 0.4, 2]) throws -> (at: [Double], notes: [String]) {
            let r = b.ok(["op": "speed_ramp", "clip": "c1", "points": .array(zip(times, speeds).map { ["time": $0, "speed": .number($1)] })]), keys = try b.clip("c1").prop("timeRemap").keys
            b.ok(["op": "undo"])
            #expect(zip(keys, keys.dropFirst()).allSatisfy { $1.t - $0.t > 0.01 }, "\(times): \(keys.map(\.t))")
            return (keys.map { ($0.t * 100).rounded() / 100 }, r.warnings.filter { $0.contains("beside percents") })
        }
        let whole = try ramp(["0%", "50%", "100%"])
        #expect(whole.at == [0, 2.08, 4.17] && whole.notes.isEmpty)
        for times in [[0, "50%", "100%"], ["start", "50%", "end"], [0, "50%", 5], ["0", "50%", "0:05"]] as [[JSON]] {
            let r = try ramp(times)
            #expect(r.at == whole.at && r.notes.isEmpty, "\(times): \(r)")
        }
        #expect(try ramp(["0%", "middle", "100%"]).at == whole.at)
        // Another second among percents is what shows then.
        let mixed = try ramp([0, "50%", 4])
        #expect(try mixed.at.dropLast() == ramp(["0%", "50%", "80%"]).at.dropLast() && mixed.notes == ["“time”: “4” stands beside percents, so it was read as 80%: what c1 showed at 4 s."], "\(mixed)")
        // "0%" beside seconds is 0.
        #expect(try ramp(["0%", 1, 2]).at == ramp([0, 1, 2]).at)
        _ = try ramp([0, 2, 4], [1, 4, 1])
        _ = try ramp([0, 1, 1], [1, 1, 0.5])
        // How long it was is only told where it is another length now.
        let hero: JSON = ["op": "speed_ramp", "clip": "c1", "style": "hero"], first = b.ok(hero).message, second = b.ok(hero).message
        #expect(first.contains(" s long (was ") && second.hasPrefix("Nothing to change, ") && second.contains(" s long.") && !second.contains("(was"), "\(second)")
    }

    @Test func transitionsBetweenTwoClips() throws {
        let b = try bench()
        b.ok(["op": "add_transition", "from_clip": "c1", "to_clip": "c2", "type": "crossfade", "duration": 0.5])
        #expect(try b.clip("c2").transitionIn?.type == "crossfade")
        b.ok(["op": "add_transition", "clip": "c1", "side": "in", "type": "fade from black"])
        #expect(try b.clip("c1").transitionIn?.type == "dipToColor")
    }

    // MARK: Changing clips

    @Test func everyClipWithItsOwnValues() throws {
        let b = try bench()
        b.ok(["op": "set", "clips": [["id": "c1", "opacity": 50], ["id": "c2", "opacity": 20, "scale": 80]]])
        #expect(try number(b, "c1", "opacity") == 50 && number(b, "c2", "opacity") == 20 && point(b, "c2", "scale") == Vec2(80, 80) && point(b, "c1", "scale") == Vec2(100, 100))
        b.ok(["op": "set", "clip": "c1", "property": "opacity", "value": 70])
        #expect(try number(b, "c1", "opacity") == 70)
        b.ok(["op": "set", "clip": "c1", "set": "opacity=60, rotation=3"])
        #expect(try number(b, "c1", "opacity") == 60 && number(b, "c1", "rotation") == 3)
        b.ok(["op": "set", "clip": "c6", "text": ["content": "New", "color": "red", "font_size": 40]])
        #expect(try b.clip("c6").prop("text").value.text == "New" && b.clip("c6").prop("color").value.color == RGBA(hex: 0xFF0000) && number(b, "c6", "size") == 40)
        let t = try b.clip(b.ok(["op": "add_text", "text": ["content": "Styled", "color": "gold", "duration": 1]]).clip)
        #expect(t.prop("text").value.text == "Styled" && t.duration == 1 && t.prop("color").value.color != .white)
    }

    @Test func namesGoBeforeWords() throws {
        let b = try bench()
        b.ok(["op": "set", "clip": "c2", "name": "Main"])
        b.ok(["op": "set", "clip": "Main", "opacity": 30])
        #expect(try number(b, "c2", "opacity") == 30 && number(b, "c1", "opacity") == 100)
        b.ok(["op": "set", "clip": "main lane", "opacity": 90])
        #expect(try number(b, "c1", "opacity") == 90 && number(b, "c2", "opacity") == 90 && number(b, "c6", "opacity") == 100)
    }

    @Test func gapsAreOneAndNobodysClip() throws {
        let b = try bench()
        #expect(b.ok(["op": "delete_clips", "clip": "c2, c3", "ripple": false]).message.contains("nothing there now"))
        // One gap where two clips were, and "last" is a clip somebody made.
        #expect(try b.comp.clips.filter(Timeline.isGap).map { [$0.start, $0.duration] } == [[2, 4]] && b.comp.duration == 10)
        #expect(b.ok(["op": "get_clip", "clip": "last"]).message.hasPrefix("c6"))
        b.ok(["op": "delete_clips", "clip": "c4", "ripple": false])
        #expect(try b.comp.clips.filter(Timeline.isGap).map(\.duration) == [6])
        // At the end there is nothing to hold open.
        b.ok(["op": "delete_clips", "clip": "c5", "ripple": false])
        #expect(try b.comp.clips.filter(Timeline.isGap).isEmpty && b.comp.duration == 2)
    }

    @Test func frontAndBack() throws {
        let b = try bench()
        b.ok(["op": "add_text", "text": "Over", "at": 0, "duration": 2])
        #expect(try b.clip("c7").lane == 2)
        b.ok(["op": "move", "clip": "c6", "to": "front"])
        #expect(try b.clip("c6").lane == 3)
        b.ok(["op": "send_to_back", "clip": "c6"])
        #expect(try b.clip("c6").lane == -1)
        b.ok(["op": "order", "clip": "c6", "to": "top"])
        #expect(try b.clip("c6").lane == 3)
    }

    // MARK: Titles and captions

    @Test func titlesWithoutADesign() throws {
        let b = try bench()
        func texts(_ j: [String: JSON]) throws -> [String] {
            let r = b.ok(.object(j.merging(["op": "add_title"]) { a, _ in a }))
            return try r.clips.map { try b.clip($0) }.filter { $0.kind == .text }.map { $0.prop("text").value.text }
        }
        #expect(try texts(["title": "My Holiday", "subtitle": "Rome 1962"]) == ["My Holiday", "Rome 1962"])
        #expect(try texts(["style": "lower third", "name": "Jane Doe", "role": "Director"]) == ["Jane Doe", "Director"])
        #expect(try texts(["name": "lower third", "texts": ["Ada", "Coder"]]) == ["Ada", "Coder"])
        #expect(try texts(["title": "lower third", "Name": "Ada", "Role": "Coder"]) == ["Ada", "Coder"])
        #expect(try texts(["text": "Just words"]) == ["Just words"])
        // More texts than the design has fields: none is lost.
        #expect(try texts(["title": "big headline", "texts": ["Opening", "Night"]]) == ["Opening\nNight"])
        #expect(b.ok(["op": "add_title", "text": "Other words"]).warnings.contains { $0.contains("Clean Title") })
        b.no(["op": "add_title", "title": "Wobble Title", "text": "Hello"], "There is no title “Wobble Title”", "Neon Sign")
        // A name with a job under it. The words and the design come under one name here, so the call for the words is told.
        b.no(["op": "add_title", "title": "Ada Lovelace", "text": "Mathematician", "at": 3], "There is no title “Ada Lovelace”.", "above “Mathematician”: add_title {\"project\": \"trip\", \"texts\": [\"Ada Lovelace\", \"Mathematician\"], \"at\": 3}.")
        b.ok(["op": "add_title", "at": 3, "texts": ["Ada Lovelace", "Mathematician"]])
        #expect(b.c.clips.filter { $0.kind == .text && $0.start >= 3 }.map(\.says).sorted() == ["Ada Lovelace", "Mathematician"])
        b.ok(["op": "undo"])
        // A look that is only a little like it is no help to anybody who wants a title.
        #expect(!b.no(["op": "add_title", "title": "Pop Block", "text": "Hello"], "There is no title “Pop Block”", "Titles: ", "Neon Sign").message.contains("is a look"))
        // A word that only one design has is the one that is meant.
        #expect(b.ok(["op": "add_title", "title": "Neon Glow Title", "text": "Hello"]).warnings.contains { $0.contains("There is no title “Neon Glow Title”, so “Neon Sign” was taken.") })
        b.no(["op": "add_title", "title": "lower third"], "What should it say?")
    }

    /// "style": "bold" beside a design took its place, and the name of the design was written on the picture.
    @Test func aStyleBesideATitle() throws {
        let b = try bench()
        func made(_ j: [String: JSON]) throws -> (design: String, texts: [String], notes: [String]) {
            let r = b.ok(.object(j.merging(["op": "add_title", "at": 1]) { a, _ in a }))
            defer { b.ok(["op": "undo"]) }
            return (r.message.components(separatedBy: "“")[1].components(separatedBy: "”")[0], try r.clips.map { try b.clip($0) }.filter { $0.kind == .text }.map { $0.prop("text").value.text }, r.warnings)
        }
        for (name, word) in [("style", "bold"), ("type", "modern"), ("preset", "elegant"), ("template", "simple")] {
            let m = try made(["title": "Lower Third", "texts": ["Ada", "Mathematician"], name: .string(word)])
            #expect(m.design == "Clean Line" && m.texts == ["Ada", "Mathematician"] && m.notes == ["“\(name)” means the same as “title”, which was given too, so it was ignored."], "\(m)")
        }
        let two = try made(["title": "Lower Third", "name": "Ada", "role": "Mathematician", "style": "Neon Sign"])
        #expect(two.design == "Clean Line" && two.texts == ["Ada", "Mathematician"] && two.notes.count == 1 && two.notes[0].contains("If the design Neon Sign was meant: undo, then add_title {\"title\": \"Neon Sign\", \"texts\": [\"Ada\", \"Mathematician\"]"), "\(two)")
        // What is no design is the first line, before those in “texts”.
        for texts: JSON in [["Mathematician"], "Mathematician", [["text": "Mathematician"]], ["Role": "Mathematician"]] {
            let m = try made(["title": "Ada Lovelace", "texts": texts, "style": "lower third"])
            #expect(m.design == "Clean Line" && m.texts == ["Ada Lovelace", "Mathematician"] && m.notes.isEmpty, "\(texts) \(m)")
        }
        #expect(try made(["title": "Rome", "texts": ["Summer 2024"], "style": "modern"]).texts == ["Rome", "Summer 2024"])
        #expect(try made(["title": "The End", "style": "cinematic"]).texts == ["The End"])
        // Words with no place left are told by themselves, not by a name that nobody sent.
        #expect(try made(["title": "Speaker intro", "texts": ["Name": "Ada", "Role": "Poet"], "style": "lower third"]).notes == ["Every field of “Clean Line” has its words already, so “Speaker intro” was left out."])
        // The name of a design is nothing to show.
        b.no(["op": "add_title", "title": "Neon Sign", "style": "bold"], "What should it say?", "\"title\": \"Neon Sign\"")
        #expect(try made(["title": "Countdown", "style": "bold"]).design == "Countdown")
    }

    @Test func captionsAsManyToolsWriteThem() throws {
        let b = try bench()
        let r = b.ok(["op": "add_captions", "captions": [["start": 0, "end": 1.5, "text": "One"], ["start_time": 1.5, "end_time": "0:03", "content": "Two"], ["timestamp": [3.2, 4], "text": " Three"], ["start_ms": 4500, "duration": 1, "text": "Four"], [6, 7, "Five"]]])
        let cues = try r.clips.map { try b.clip($0) }.map { "\($0.prop("text").value.text) \($0.start.short)-\($0.end.short)" }
        #expect(cues == ["One 0-1.5", "Two 1.5-3", "Three 3.2-4", "Four 4.5-5.5", "Five 6-7"], "\(cues)")
        b.no(["op": "add_captions", "captions": [["text": "No time"]]], "start")
        b.ok(["op": "add_markers", "markers": [["timestamp": 4, "label": "Drop"], ["time_ms": 500, "name": "Early"]]])
        #expect(try b.comp.markers.map { "\($0.name) \($0.t.short)" }.sorted() == ["Drop 4", "Early 0.5"])
    }

    // MARK: Commands of other programs

    @Test func habitsLeadSomewhere() throws {
        let b = try bench()
        b.ok(["op": "lock", "clip": "c1"]); b.ok(["op": "unlock", "clip": "c1"]); b.ok(["op": "hide", "clip": "c2"]); b.ok(["op": "flip", "clip": "c3"]); b.ok(["op": "rotate", "clip": "c4", "angle": 90]); b.ok(["op": "rename", "clip": "c5", "name": "End"])
        #expect(try !b.clip("c1").locked && !b.clip("c2").enabled && point(b, "c3", "scale") == Vec2(-100, 100) && number(b, "c4", "rotation") == 90 && b.clip("c5").name == "End")
        #expect(b.no(["op": "mute", "clip": "c2"], "has no sound").warnings.contains("“mute” is called set here, with \"muted\": true."))
        b.ok(["op": "crop", "project": "trip", "clip": "c4", "left": 10, "right": 20])
        #expect(try number(b, "c4", "cropLeft") == 10 && number(b, "c4", "cropRight") == 20)
        b.ok(["op": "zoom_in", "clip": "c5"])
        #expect(try b.clip("c5").prop("scale").isAnimated)
        b.ok(["op": "vhs", "clip": "c1"]); b.ok(["op": "add_glow", "clip": "c1", "amount": 30]); b.ok(["op": "fade_in", "clip": "c6"]); b.ok(["op": "glitch_transition", "clip": "c3"])
        #expect(try b.clip("c1").effects.contains { $0.type == "glow" } && b.clip("c6").prop("opacity").isAnimated)
        #expect(try b.clip("c3").transitionIn != nil || b.clip("c3").transitionOut != nil)
        b.ok(["op": "overlay_text", "text": "Hey"]); b.ok(["op": "set_background", "color": "navy"])
        #expect(try b.comp.background == RGBA(hex: 0x000080))
        #expect(b.ok(["op": "list_clips"]).message.contains("main lane"))
        let g = b.ok(["op": "merge_clips", "clips": "c1, c2"])
        #expect(try b.clip(g.clip).kind == .comp)
        // Every word of the table is a command that exists.
        for w in ["mute", "unmute", "hide", "enable", "lock", "unlock", "flip", "flip_vertical", "slow_motion", "speed_up", "change_speed", "zoom_in", "zoom_out", "join", "concat", "overlay", "pip", "text_overlay", "set_resolution", "remove_background",
                  "get_clips", "bring_to_front", "send_backward", "z_index", "crossfade", "vhs", "neon_sign_title", "ken_burns", "gradient_generator"] { #expect(Habits.op(w) != nil, "\(w)") }
        #expect(Habits.op("blorp") == nil && Habits.op("") == nil)
    }

    /// What is done to a clip is done to it, whatever it shows, and no transition or movement of that name is put on.
    @Test func clipsByWhatTheyShow() throws {
        let b = try bench()
        b.ok(["op": "split_video", "clip": "c5", "at": 9])
        #expect(try b.clip("c5").duration == 1)
        b.ok(["op": "rotate_image", "clip": "c1", "degrees": 90]); b.ok(["op": "flip_video", "clip": "c2", "direction": "vertical"]); b.ok(["op": "scale_video", "clip": "c3", "value": 50]); b.ok(["op": "pan_video", "clip": "c4", "direction": "left"])
        #expect(try number(b, "c1", "rotation") == 90 && point(b, "c2", "scale") == Vec2(100, -100) && point(b, "c3", "scale") == Vec2(50, 50) && b.clip("c4").prop("position").isAnimated)
        b.ok(["op": "zoom_video", "clip": "c1", "scale": 150])
        #expect(try b.clip("c1").prop("scale").keys.last?.v.point == Vec2(150, 150))
        b.ok(["op": "move_text", "clip": "c6", "to": 3]); b.ok(["op": "edit_title", "clip": "c6", "text": "Bye"]); b.ok(["op": "color_text", "clip": "c6", "color": "red"]); b.ok(["op": "rename_text", "clip": "c6", "to": "End"])
        let t = try b.clip("c6")
        #expect(t.start == 3 && t.prop("text").value.text == "Bye" && t.prop("color").value.color == RGBA(1, 0, 0) && t.name == "End")
        b.ok(["op": "change_caption", "clip": "c6", "text": "example.com"])
        #expect(try b.clip("c6").prop("text").value.text == "example.com")
        b.ok(["op": "hide_text", "clip": "c6"])
        #expect(try !b.clip("c6").enabled && b.comp.clips.allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil && $0.effects.isEmpty })
        // What makes one, shows it, takes it away or puts another file in its place has words of its own.
        for (w, op) in ["set_portrait": "update_project", "list_videos": "list_media", "check_video": "check", "get_errors": "check", "unnest_sequence": "ungroup", "split_timeline": "split", "show_effect": "describe_effect", "denoise_audio": "add_effect", "split_screen_transition": "add_transition", "insert_text": "add_text", "get_texts": "get_clip", "get_captions": "get_clip", "delete_title": "delete_clips", "replace_image": "replace_media", "mute_layer": "set_lane", "crossfade_clip": "add_transition", "blur_clip": "add_effect"] { #expect(Habits.op(w)?.name == op, "\(w)") }
        #expect(Habits.op("split_audio") == nil && Habits.op("align_audio") == nil)
        // Two pictures beside each other are no transition of that name.
        b.no(["op": "split_screen", "clips": ["c1", "c2"]], "with “lane”: 1")
        b.ok(["op": "set_frame_rate", "value": 25])
        #expect(try b.comp.fps == 25 && b.ok(["op": "color_layer", "clip": "c6", "color": "blue"]).changed != false && b.clip("c6").prop("color").value.color == RGBA(0, 0, 1))
        b.ok(["op": "blur_image", "clip": "c1"])
        #expect(try b.clip("c1").effects.map(\.type) == ["gaussianBlur"])
    }

    /// "set_volume" {"value": 50}: the verb says what the value is of.
    @Test func valuesOfAVerb() throws {
        let b = try Bench.full()
        b.ok(["op": "set_volume", "clip": "c1", "value": 60]); b.ok(["op": "set_opacity", "clip": "c1", "value": 40]); b.ok(["op": "set_scale", "clip": "c1", "factor": 0.5]); b.ok(["op": "set_position", "clip": "c1", "to": "10, 20"])
        #expect(try number(b, "c1", "volume") == 60 && number(b, "c1", "opacity") == 40 && point(b, "c1", "scale") == Vec2(50, 50) && point(b, "c1", "position") == Vec2(10, 20))
        b.ok(["op": "rotate", "clip": "c1", "by": 45]); b.ok(["op": "rotate_clip", "clip": "c1", "by": 30]); b.ok(["op": "set_volume", "clip": "c1", "db": -6]); b.ok(["op": "set_speed", "clip": "c1", "factor": 2])
        #expect(try number(b, "c1", "rotation") == 75 && abs(number(b, "c1", "volume") - 50.1) < 0.1 && b.clip("c1").speed == 2)
        // Its size, and how long it is.
        b.ok(["op": "resize_clip", "clip": "c4", "scale": 60]); b.ok(["op": "resize_clip", "clip": "c4", "duration": 2]); b.ok(["op": "set_duration", "clip": "c4", "seconds": 1.5])
        #expect(try point(b, "c4", "scale") == Vec2(60, 60) && b.clip("c4").duration == 1.5)
        b.ok(["op": "opacity", "clip": "c4", "from": 0, "to": 100, "duration": 1])
        #expect(try b.clip("c4").prop("opacity").isAnimated)
        b.ok(["op": "resize_video", "width": 1280, "height": 720])
        #expect(try b.comp.size == Vec2(1280, 720))
    }

    /// A place in the picture is no time and no lane: a text that was sent to the bottom lay under the video.
    @Test func placesAreNoTimes() throws {
        let b = try bench(), r = b.ok(["op": "move", "clip": "c6", "to": "bottom"]), t = try b.clip("c6")
        #expect(t.lane == 1 && t.start == 0 && t.prop("position").value.point.y > 90 && r.warnings.contains { $0.contains("“bottom” is a place in the picture") && $0.contains("\"lane\": \"back\"") }, "\(r.all)")
        b.ok(["op": "move_text", "clip": "c6", "x": 40, "y": -30])
        #expect(try point(b, "c6", "position") == Vec2(40, -30))
        b.ok(["op": "move", "clip": "c6", "to": [10, 20]])
        #expect(try point(b, "c6", "position") == Vec2(10, 20))
        b.ok(["op": "move_to_center", "clip": "c6"])
        #expect(try point(b, "c6", "position") == .zero && b.clip("c6").start == 0)
        b.ok(["op": "move", "clip": "c6", "from": "left", "to": "right"])
        #expect(try b.clip("c6").prop("position").isAnimated)
        b.ok(["op": "move", "clip": "c6", "to": "lane 3"])
        #expect(try b.clip("c6").lane == 3)
        // With a time or a lane beside it that is done, and the place isn't lost.
        #expect(b.ok(["op": "move", "clip": "c6", "to": 3, "x": 40]).all.contains("To put c6 there: set {\"clip\": \"c6\", \"x\": 40}."))
        #expect(b.ok(["op": "move", "clip": "c6", "to": "top right", "lane": 2]).all.contains("To put c6 there: set {\"clip\": \"c6\", \"position\": \"top right\"}."))
        #expect(try b.clip("c6").start == 3 && b.clip("c6").lane == 2)
        // What fills the frame has its place in the row and in the lanes.
        b.ok(["op": "move", "clip": "c2", "to": "top"])
        #expect(try b.clip("c2").lane > 0 && point(b, "c2", "position") == .zero)
        b.no(["op": "move", "clip": "c6"], "For its place in the picture: set {\"clip\": \"c6\", \"position\": \"top right\"}")
        // (It has none in the picture, and neither has a clip that isn't there.)
        #expect(!b.no(["op": "move", "clip": "c2"], "Say where: ").all.contains("top right"))
        b.no(["op": "move", "clip": "c99"], "There is no clip “c99”.")
    }

    /// Nothing of a refused call has happened, so the text is called what it was.
    @Test func aRefusedTextKeepsItsName() throws {
        let b = try bench()
        b.no(["op": "set", "clip": "c6", "text": "Ben", "role": "Chef"], "c6 “Hello” is a text clip and has no “role”")
    }

    @Test func whatHasTheIdOfAClipIsOne() throws {
        let b = try bench()
        b.ok(["op": "set", "text_id": "c6", "opacity": 50]); b.ok(["op": "set", "layer": "c2", "opacity": 40]); b.ok(["op": "trim", "video_id": "c5", "end": 9])
        #expect(try number(b, "c6", "opacity") == 50 && number(b, "c2", "opacity") == 40 && b.clip("c5").duration == 1)
        #expect(b.ok(["op": "delete_clips", "element_id": "c4"]).warnings.contains("“element_id” was taken as “clip”."))
        b.ok(["op": "add_effect", "clip": "c1", "effect": "glow"]); b.ok(["op": "copy_effects", "video_id": "c1", "to": "c2"])
        #expect(try b.clip("c2").effects.map(\.type) == ["glow"])
        // The words in “set”, as set takes them
        let t = b.ok(["op": "add_text", "set": ["text": "Late", "size": 40], "at": 9]).clip
        #expect(try b.clip(t).says == "Late" && number(b, t, "size") == 40)
        // Two of them don't say which, and a number is a lane.
        b.no(["op": "set", "text_id": "c6", "video_id": "c2", "opacity": 10], "“text_id”")
        b.no(["op": "set", "layer": 1, "opacity": 10], "set needs “clip”")
        #expect(try number(b, "c2", "opacity") == 40)
    }

    /// An effect goes off and on as a clip does, and stays where it is.
    @Test func effectsGoOffAndOn() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_effect", "clip": "c2", "effect": "glow, vhs"])
        let steps: [([String: JSON], [Bool])] = [
            (["op": "disable_effect", "effect": "glow"], [false, true]), (["op": "toggle_effect", "effect": "glow"], [true, true]), (["op": "bypass_effect", "effect": "vhs"], [true, false]), (["op": "disable_effects"], [false, false]),
            (["op": "enable_filter", "filter": "vhs"], [false, true]), (["op": "set", "set": ["glow.enabled": true]], [true, true]), (["op": "set", "set": ["effects.vhs.on": "false"]], [true, false]), (["op": "set", "glow.disabled": true], [false, false]),
            (["op": "enable_effects", "effects": ["glow"]], [true, false]), (["op": "set_effect", "effect": "glow, vhs", "enabled": true], [true, true]), (["op": "turn_off_all_effects"], [false, false]), (["op": "turn_effect_on", "effect": "vhs"], [false, true]), (["op": "enable_glow"], [true, true])]
        for (call, state) in steps {
            let r = b.ok(.object(call.merging(["clip": "c2"]) { a, _ in a })), now = try b.clip("c2").effects.map(\.enabled)
            #expect(now == state, "\(call): \(r.all)")
        }
        b.no(["op": "set", "clip": "c1", "set": ["glow.enabled": false]], "c1 “Solid” has no effects")
        b.no(["op": "disable_effect", "clip": "c2", "effect": "vignette"], "has no effect “vignette”", "Glow")
        b.no(["op": "disable_effects", "clip": "c2", "effects": "glow, vignette"], "has no effect “vignette”", "Glow")
        #expect(try b.clip("c2").effects.map(\.enabled) == [true, true])
        #expect(Habits.op("hide_layer")?.name != "set_effect" && Habits.op("turn_on_the_music")?.name != "set_effect")
    }

    /// The name says what is to go. What is something else stays, and which one it is isn't guessed.
    @Test func onlyWhatTheNameSaysIsDeleted() throws {
        let b = try Bench.full(), was = try b.project
        let text = #"To take out c4 “Hello”: delete_clips {"clip": "c4"}."#, video = #"To take out c1 “beach”: delete_clips {"clip": "c1"}."#, song = #"To take out c6 “song”: delete_clips {"clip": "c6"}."#
        for w in ["remove_text", "remove_title", "delete_title", "remove_caption", "remove_overlay", "delete_overlay"] { b.no(["op": .string(w), "clip": "beach, c4"], "so nothing was deleted", text); b.no(["op": .string(w), "clip": "c1"], "so nothing was deleted", text, video) }
        b.no(["op": "batch", "ops": [["op": "remove_text", "clip": "c1"]]], text, video)
        b.no(["op": "remove_overlay", "clip": "c6"], "c6 “song” is on lane -1, so nothing was deleted", text)
        b.no(["op": "remove_music", "clip": "c1"], song, #"To silence c1 “beach”: set {"clip": "c1", "set": {"muted": true}}."#)
        // (Neither picture lies over it, so none of them is offered.)
        b.no(["op": "delete_image", "clip": "c1"], "The images are c3 “sunset” and c5 “tower”.", video)
        for w in ["delete_music", "remove_song", "remove_background_music", "delete_audio"] { b.no(["op": .string(w)], song) }
        b.no(["op": "delete_text"], text)
        b.no(["op": "remove_layer", "layer": 1], #"On lane 1 is c4 “Hello”"#, #"delete_clips {"clip": "lane 1"}"#)
        for w in ["delete_all", "clear_timeline", "delete_all_clips"] { b.no(["op": .string(w)], #"delete_clips {"clip": "all"}"#) }
        #expect(try b.project == was)
        // Named by its words it is certain. (“Delete Text” is a motion, too.)
        for j: JSON in [["op": "delete_text", "text": "Hello"], ["op": "delete_text", "clip": "c4"], ["op": "clear_text", "clip": "c4"], ["op": "delete", "text": "Hello"], ["op": "erase", "clip": "c4"]] {
            #expect(b.ok(j).message.hasPrefix("Deleted c4 “Hello”"), "\(j.string())")
            b.ok(["op": "undo"])
        }
        // The sound of a video is muted. Without a clip it can be both, and so it can when both are named.
        for w in ["remove_audio", "removeAudio", "stripaudio", "delete_sound"] {
            #expect(b.ok(["op": .string(w), "clip": "c1"]).message == "c1 “beach”: muted off → on.")
            b.ok(["op": "undo"])
            #expect(b.ok(["op": .string(w), "clip": "c6"]).message.hasPrefix("Deleted c6 “song”"))
            b.ok(["op": "undo"])
            for j: JSON in [["op": .string(w)], ["op": .string(w), "clip": "c1, c2, c6"]] { b.no(j, song, #"set {"clip": "c1, c2", "set": {"muted": true}}"#) }
        }
        #expect(b.ok(["op": "delete_lane", "lane": 1]).message.hasPrefix("Deleted c4 “Hello”"))
        b.ok(["op": "undo"])
        b.ok(["op": "delete_all_except", "clip": "c1, c6"])
        #expect(try b.comp.clips.map(\.id).sorted() == ["c1", "c6"])
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_song", "clip": "c6"]).message.hasPrefix("Deleted c6 “song”"))
        b.no(["op": "delete_song"], #"set {"clip": "c1, c2", "set": {"muted": true}}"#)
        for n in 1...3 { b.ok(["op": "add_text", "text": .string("Text \(n)"), "at": .num(n * 5), "duration": 1]) }
        b.no(["op": "delete_text"], "There are 4 texts", "To take out all of them")
        b.no(["op": "remove_text", "clip": "c2", "text": "Text 3"], "To take out c9 “Text 3”")
        b.ok(["op": "remove_glow", "clip": "c1"])
        #expect(try b.clip("c1").effects.map(\.type) == ["vignette"])
        for w in ["reset_timeline", "wipe_timeline"] { b.no(["op": .string(w)], #"delete_clips {"clip": "all"}"#) }
        // What is reset is still there, and what is cleared can be what was put on the clip.
        for w in ["reset_all", "clear_all"] { b.no(["op": .string(w), "clip": "c1"], "Nothing was deleted: “\(w)” can mean c1", #"remove_effect {"clip": "c1", "effect": "all"}"#, #"To delete the clip: delete_clips {"clip": "c1"}"#) }
        b.no(["op": "reset_all", "clip": "all"], "or only what was put on them", #"To delete the clips: delete_clips {"clip": "all"}"#)
        #expect(b.ok(["op": "delete_all", "clip": "texts"]).message.hasPrefix("Deleted "))
    }

    /// Beside a stretch of time the name still says what is to go. The picture went with it, and what was named needn't even be there.
    @Test func aStretchIsForWhatTheNameSays() throws {
        let b = try Bench.full(), was = try b.project
        for w in ["remove_text", "delete_text", "remove_title", "clear_texts"] { b.no(["op": .string(w), "from": 2, "to": 3], "c4 “Hello” runs from 0:01.00 to 0:04.00", #"split {"at": "2, 3", "clip": "c4"}, then delete_clips with that part"#) }
        for w in ["remove_music", "remove_background_music", "delete_song"] { b.no(["op": .string(w), "start": 8, "end": 11], #"split {"at": "8, 11", "clip": "c6"}"#) }
        b.no(["op": "delete_text", "time_range": [5, 8]], "Nothing of it is in 0:05.00–0:08.00")
        b.no(["op": "remove_overlay", "from": 2, "to": 3], "which one is to go. To take c4 “Hello” out of 0:02.00–0:03.00: batch {")
        b.no(["op": "remove_layer", "layer": 1, "from": 2, "to": 3], "On lane 1 is c4 “Hello”")
        b.no(["op": "batch", "ops": [["op": "remove_music", "from": 8, "to": 11]]], #"split {"at": "8, 11", "clip": "c6"}"#)
        // It can be the sound of a video as well, and with that one named its picture stays, too.
        b.no(["op": "remove_audio", "start": 1, "end": 3], "of c1 “beach” and c6 “song”: batch {", #""clip": "$part.clips.1, $part.clips.4", "op": "set", "set": {"muted": true}}"#)
        b.no(["op": "remove_audio", "clip": "c1", "start": 1, "end": 3], #""at": "1, 3", "clip": "c1", "op": "split"}"#)
        #expect(b.ok(["op": "remove_captions", "from": 1, "to": 3]).message.hasPrefix("Nothing to delete"))
        #expect(try b.project == was)
        // What lies in it goes, and nothing else. All of the video is there for who says so.
        #expect(b.ok(["op": "remove_text", "from": 0, "to": 5]).message.hasPrefix("Deleted c4 “Hello”"))
        #expect(try b.comp.duration == 19 && b.comp.clips.count == 6)
        b.ok(["op": "remove_video", "from": 1, "to": 3])
        #expect(try b.comp.duration == 17)
        // Several clips over the picture: only from them, and the call for it works.
        let c = try Bench.colors()
        c.ok(["op": "add_text", "text": "World", "at": 3, "duration": 3])
        c.no(["op": "remove_text", "from": 1, "to": 4], #"delete_clips takes whole clips, and not all of these are in 0:01.00–0:04.00. To take only 0:01.00–0:04.00 out of them: batch {"#, #"{"clip": "$part1.clip, c7", "op": "delete_clips"}"#)
        c.ok(["op": "batch", "ops": [["op": "split", "clip": "c6", "at": "1", "as": "part1"], ["op": "split", "clip": "c7", "at": "4", "as": "part2"], ["op": "delete_clips", "clip": "$part1.clip, c7"]]])
        #expect(try c.row(1).hasPrefix("c6 0-1") && c.row(1).hasSuffix("4-6") && c.comp.duration == 10)
    }

    /// Muted, slow or see-through is a clip from its start to its end. A stretch of time beside such a word was its new place, and the rest of the clip was gone.
    @Test func aStretchBesideAPropertyCutsNothing() throws {
        let b = try Bench.full(), was = try b.project
        func part(_ clip: String, _ at: String, _ set: String, _ who: String = "$part.clip") -> String { #"{"as": "part", "at": "\#(at)", "clip": "\#(clip)", "op": "split"}, {"clip": "\#(who)", "op": "set", "set": {\#(set)}}"# }
        for (w, more, set) in [("mute", [:], #""muted": true"#), ("slow_motion", [:], #""slowMotion": 0.5"#), ("speed_up", [:], #""speed": 2"#), ("set_volume", ["value": 20], #""volume": 20"#), ("set_opacity", ["opacity": 50], #""opacity": 50"#),
                               ("rotate", ["degrees": 90], #""rotation": 90"#), ("hide", [:], #""enabled": false"#), ("flip", [:], #""flip": "horizontal""#)] as [(String, [String: JSON], String)] {
            for time in [["start": 1, "end": 3], ["from": 1, "to": 3], ["in": 1, "out": 3], ["at": 1, "duration": 2], ["time_range": [1, 3]]] as [[String: JSON]] { b.no(.object(time.merging(more) { $1 }.merging(["op": .string(w), "clip": "c1"]) { $1 }), "“\(w)” is for a whole clip", part("c1", "1, 3", set)) }
        }
        // One end of it, and seconds of the clip. What comes first keeps the id.
        b.no(["op": "mute", "clip": "c2", "start": 7], part("c2", "7", #""muted": true"#))
        b.no(["op": "mute", "clip": "c2", "end": 7], part("c2", "7", #""muted": true"#, "c2"))
        b.no(["op": "slow_motion", "clip": "c1", "duration": 3], part("c1", "3", #""slowMotion": 0.5"#, "c1"))
        b.no(["op": "mute", "clip": "c2", "start": 1, "end": 3], "For only 0:06.00–0:08.00 of it", part("c2", "6, 8", #""muted": true"#))
        // Every kind of clip, several, and those that are only meant.
        for (w, clip, a, z) in [("hide_text", "c4", 2, 3), ("rotate_image", "c3", 10, 12), ("mute_music", "c6", 8, 11), ("hide", "c7", 17.5, 18.5)] as [(String, String, Double, Double)] { b.no(.object(["op": .string(w), "clip": .string(clip), "start": .number(a), "end": .number(z)].merging(w.hasPrefix("rotate") ? ["degrees": 5] : [:]) { $1 }), "\(clip) “", #""clip": "\#(clip)", "op": "split"}"#) }
        b.no(["op": "mute", "clip": "c1, c2", "start": 3, "end": 7], #"{"as": "part1", "at": "3", "clip": "c1", "op": "split"}, {"as": "part2", "at": "7", "clip": "c2", "op": "split"}, {"clip": "$part1.clip, c2", "op": "set""#)
        for w in ["hide_text", "hide_texts"] { b.no(["op": .string(w), "start": 2, "end": 3], part("c4", "2, 3", #""enabled": false"#)) }
        b.no(["op": "mute", "start": 1, "end": 3], "needs “clip”", part("c1, c6", "1, 3", #""muted": true"#, "$part.clips.1, $part.clips.4"), part("c1", "1, 3", #""muted": true"#))
        b.no(["op": "hide_text", "start": 5, "end": 8], "c4 “Hello” runs from 0:01.00 to 0:04.00, and nothing of it is in 0:05.00–0:08.00")
        b.no(["op": "mute", "clip": "c4", "start": 1, "end": 2], "has no sound")
        // Steps go into the batch that is there: no batch can be one of them.
        #expect(!b.no(["op": "batch", "ops": [["op": "mute", "clip": "c1", "start": 1, "end": 3]]], "in place of this step " + part("c1", "1, 3", #""muted": true"#)).message.contains("batch {"))
        #expect(try b.project == was)
        // All of a clip is all of it, and so is the length it has then.
        for (j, id) in [(["op": "mute", "clip": "c2", "start": 5, "end": 9], "c2"), (["op": "mute", "clip": "c2", "start": 0, "end": 4], "c2"), (["op": "mute", "clip": "c1, c2", "start": 0, "end": 5], "c1"), (["op": "mute_music", "start": 0, "end": 19], "c6")] as [(JSON, ID)] {
            b.ok(j)
            #expect(try b.comp.clips.filter(\.muted).map(\.id) == [id] && b.comp.duration == 19, "\(j.string())")
            b.ok(["op": "undo"])
        }
        b.ok(["op": "speed_up", "clip": "c2", "duration": 2])
        #expect(try b.clip("c2").speed == 2 && b.clip("c2").duration == 2)
        b.ok(["op": "undo"])
        // The call for a part does it for that part.
        b.ok(["op": "batch", "ops": [["op": "split", "clip": "c1, c6", "at": "1, 3", "as": "part"], ["op": "set", "clip": "$part.clips.1, $part.clips.4", "set": ["muted": true]]]])
        #expect(try b.comp.clips.filter(\.muted).map { [$0.start, $0.end] } == [[1, 3], [1, 3]] && b.comp.duration == 19)
        // With `set` itself they are the clip's own times, and its length is told as it was.
        let c = try Bench.full()
        #expect(c.ok(["op": "set", "clip": "c1", "set": ["start": 1, "end": 3]]).message.contains("5 s → 2 s long"))
        #expect(c.ok(["op": "set_position", "clip": "c4", "start": 6]).message.contains("moved to 0:06.00"))
    }

    /// The numbers beside a fade are how long it takes, or when: never what is left of the song.
    @Test func aFadeOfTheSoundLeavesTheSong() throws {
        let b = try Bench.full()
        func fades(_ j: [String: JSON], _ a: Double, _ z: Double, _ at: SourceLocation = #_sourceLocation) throws {
            b.ok(.object(j), at)
            let k = try b.clip("c6"), has = [k.prop("fadeIn").value.number, k.prop("fadeOut").value.number], long = try b.comp.duration
            #expect(has == [a, z] && k.start == 0 && k.duration == 19 && long == 19, "\(JSON.object(j).string()) → \(has), \(k.start)–\(k.end)", sourceLocation: at)
            b.ok(["op": "undo"])
        }
        for (j, a, z) in [(["op": "fade_audio", "in": 1, "out": 2], 1, 2), (["op": "fade_audio", "type": "in", "duration": 2], 2, 0), (["op": "fade_audio", "direction": "both"], 1, 1), (["op": "fade_audio"], 0, 1), (["op": "fade_out_audio", "start": 17, "end": 19], 0, 2),
                          (["op": "fade_out_audio", "start": 17, "duration": 2], 0, 2), (["op": "fade_out_audio", "end": 19, "duration": 3], 0, 3), (["op": "audio_fade_out", "start": 16], 0, 3), (["op": "fade_in_audio", "start": 0, "end": 2], 2, 0), (["op": "audio_fade_in", "end": 2], 2, 0),
                          (["op": "fade_out_audio", "duration": 3], 0, 3), (["op": "fade_audio", "start": 0, "end": 19], 0, 1)] as [([String: JSON], Double, Double)] { try fades(j.merging(["clip": "c6"]) { $1 }, a, z) }
        try fades(["op": "fade_music", "start": 17, "end": 19], 0, 2)
        // (What is told beside it is no other length.)
        #expect(b.ok(["op": "fade_out_audio", "clip": "c6", "start": 17, "end": 19]).all.contains("“fade_out_audio” is called set here.") && b.ok(["op": "undo"]).ok)
        // A fade of a second that is there already is another one, too.
        b.ok(["op": "set", "clip": "c6", "set": ["fadeIn": 1, "fadeOut": 1]])
        try fades(["op": "fade_out_audio", "clip": "c6", "start": 16, "end": 19], 1, 3)
        try fades(["op": "fade_in_audio", "clip": "c6", "from": 0, "to": 3], 3, 1)
        b.no(["op": "fade_out_audio", "clip": "c6", "start": 5, "end": 7], "goes on after 0:07.00, so nothing was changed.")
        b.ok(["op": "undo"])
        let was = try b.project
        b.no(["op": "fade_out_audio", "clip": "c6", "start": 5, "end": 7], #"trim {"clip": "c6", "end": 7, "fadeOut": 2}"#, #"animate {"clip": "c6", "property": "volume", "from": 100, "to": 0, "start": 5, "end": 7}"#)
        b.no(["op": "fade_in_audio", "clip": "c6", "start": 5, "end": 7], #"trim {"clip": "c6", "start": 5, "fadeIn": 2}"#)
        b.no(["op": "fade_audio", "clip": "c6", "start": 1, "end": 2], #""set": {"fadeIn": 1, "fadeOut": 2}"#)
        #expect(try b.project == was)
    }

    /// "move_text", "hide_captions": the name says what kind of clip is meant. The only one is taken, else it is asked, and a video that has nothing to do with it stays.
    @Test func aNameWithAKindOfClipFindsIt() throws {
        let b = try Bench.full()
        func done(_ j: JSON, _ holds: () throws -> Bool, _ note: String = "", _ at: SourceLocation = #_sourceLocation) throws {
            let r = b.ok(j, at), right = try holds()
            #expect(right && (note.isEmpty || r.all.contains(note)), "\(j.string()) → \(r.all)", sourceLocation: at)
            b.ok(["op": "undo"])
        }
        try done(["op": "move_text", "to": 6], { try b.clip("c4").start == 6 }, "No “clip” was named, so c4 “Hello” was taken: there is no other text.")
        try done(["op": "trim_music", "end": 5], { try b.clip("c6").duration == 5 && b.comp.duration == 19 }, "there is no other sound")
        for j: JSON in [["op": "trim_music"], ["op": "cut_music", "clip": "c6"]] { #expect(b.ok(j).message.contains("no sound goes on after the last picture")) }
        try done(["op": "hide_text"], { try !b.clip("c4").enabled })
        try done(["op": "disable_audio", "clip": "c1"], { try b.clip("c1").muted && b.clip("c1").enabled })
        b.no(["op": "move_image", "to": 3], "which of the 2 images is meant", "For c3 “sunset”: move {", #""clip": "c3", "to": 3}. For c5 “tower”: "#, #""clip": "c5", "to": 3}."#)
        b.no(["op": "batch", "ops": [["op": "move_image", "to": 3]]], "which of the 2 images is meant")
        b.no(["op": "rename_video", "name": "Rome"], "set needs “clip”")
        // What is said of it may stand behind the kind, and another command that takes over finds it, too.
        try done(["op": "set_text_position", "to": "top"], { try b.clip("c4").prop("position").value.point.y < -50 && b.clip("c4").says == "Hello" })
        try done(["op": "set_music_volume", "volume": 20], { try b.clip("c6").prop("volume").value.number == 20 })
        try done(["op": "animate_text", "motion": "typewriter"], { try b.clip("c4").prop("reveal").isAnimated }, "is a ready-made movement, so apply_motion was used")
        try done(["op": "style_text", "style": "chrome"], { try b.clip("c4").effects.map(\.type) == ["liquidChrome"] })
        #expect(b.no(["op": "animate_text"], #""clip": "c4""#).message.contains("animate needs “property”"))
        // New words, and old ones that say where they go.
        try done(["op": "change_text", "text": "Good night"], { try b.clip("c4").says == "Good night" })
        b.ok(["op": "add_text", "text": "Hello again", "at": 5, "duration": 1])
        b.no(["op": "change_text", "text": "Good night"], "which of the 2 texts is meant", #""clip": "c4", "text": "Good night"}"#)
        let new = try #require(try b.comp.clips.first { $0.says == "Hello again" }).id
        for j in [["old": "again", "new": "there"], ["from": "again", "to": "there"], ["find": "Again", "replace": "there"], ["text": "again", "with": "there"]] as [[String: JSON]] {
            try done(.object(j.merging(["op": "replace_text"]) { a, _ in a }), { try b.clip(new).says == "Hello there" }, "“\(j["old"]?.text ?? j["from"]?.text ?? j["find"]?.text ?? "again")” is in \(new)")
        }
        b.no(["op": "replace_text", "old": "Hello", "new": "Bye"], "“Hello” is in 2 texts", #""clip": "c4", "text": "Bye"}"#, #""text": "Bye again"}"#)
        b.no(["op": "replace_text", "old": "Evening", "new": "Bye"], "No text says “Evening”", "c4 “Hello”")
        // Beside a text numbers are times, and no words.
        b.no(["op": "set_text", "clip": "c4", "text": "Hi", "from": 2, "to": 5], "no “from”")
        // All of a kind are all of them, and of a title it is the main line.
        b.ok(["op": "add_captions", "captions": [["text": "Eins", "start": 0, "end": 1], ["text": "Zwei", "start": 1, "end": 2]]])
        try done(["op": "hide_captions"], { try b.comp.clips.filter { !$0.enabled }.map(\.says).sorted() == ["Eins", "Zwei"] }, "this is about both captions")
        #expect(b.ok(["op": "set", "clip": "caption", "color": "red"]).warnings.contains { $0.contains("fits 2 clips") })
        let t = try Bench.colors()
        t.ok(["op": "delete_clips", "clip": "c6"]); t.ok(["op": "add_title", "title": "Lower Third", "texts": ["Ada", "Editor"], "at": 1])
        t.ok(["op": "set_title", "text": "Grace"])
        #expect(try t.comp.clips.map(\.says).filter { !$0.isEmpty }.sorted() == ["Editor", "Grace"])
    }

    /// Names that say how or where, and what they came to before.
    @Test func whatANameSaysIsDone() throws {
        let b = try Bench.colors()
        func scale(_ id: ID) throws -> [Double] { let s = try b.clip(id).prop("scale"); return s.keys.isEmpty ? [s.value.point.x] : s.keys.map(\.v.point.x) }
        for (name, more, want) in [("zoom_out", ["scale": 120], [120, 100]), ("zoom_in", ["scale": 80], [80, 100]), ("zoom_in", ["scale": 130], [100, 130]), ("zoom_out", ["factor": 0.8], [100, 80])] as [(String, JSON, [Double])] {
            let r = b.ok(.object((more.object ?? [:]).merging(["op": .string(name), "clip": "c2"]) { a, _ in a }))
            #expect(try scale("c2") == want, "\(name) \(more.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        for (more, want) in [(["factor": 1.5], 150), (["factor": 150], 150), (["ratio": "50%"], 50)] as [(JSON, Double)] {
            b.ok(.object((more.object ?? [:]).merging(["op": "set_scale", "clip": "c3"]) { a, _ in a }))
            #expect(try scale("c3") == [want], "\(more.string())")
        }
        b.ok(["op": "set_scale", "clip": "c3", "x": 50, "y": 80])
        #expect(try b.clip("c3").prop("scale").value.point == Vec2(50, 80) && b.clip("c3").prop("position").value.point == .zero)
        b.ok(["op": "resize_text", "clip": "c6", "size": 90])
        #expect(try b.clip("c6").prop("size").value.number == 90)
        b.ok(["op": "move_to_end", "clip": "c1"])
        #expect(try b.row().hasSuffix("c1 8-10"))
        b.ok(["op": "move_to_lane", "clip": "c6", "lane": 3])
        #expect(try b.clip("c6").lane == 3)
        b.ok(["op": "color_overlay", "clip": "c2", "color": "red"])
        #expect(try b.clip("c2").effects.count == 1 && b.comp.clips.count == 6)
        b.ok(["op": "set_captions", "captions": [["text": "Eins", "start": 0, "end": 1]]])
        #expect(try b.comp.clips.contains { $0.says == "Eins" })
        #expect(Habits.op("denoise_audio") != nil && Habits.op("bring_to_front") != nil)
        b.ok(["op": "change_video_end", "clip": "c2", "end": 1])
        #expect(try b.clip("c2").duration == 1)
        b.no(["op": "set_text_crop", "clip": "c6", "left": 10], "has no “crop”")
        // "layer" with the id of a clip is that clip, and what moves can be called “type”.
        b.ok(["op": "move", "layer": "c6", "to": 1])
        #expect(try b.clip("c6").start == 1)
        b.ok(["op": "animate", "clip": "c3", "type": "opacity", "from": 0, "to": 100])
        #expect(try b.clip("c3").prop("opacity").isAnimated)
        b.ok(["op": "animate", "clip": "c4", "animation": "fade in"])
        #expect(try b.clip("c4").prop("opacity").isAnimated)
        // Without a clip `style` changes nothing, and doesn't say that it is so already.
        #expect(b.ok(["op": "style", "style": "warm"]).message.hasPrefix("This fits: warm"))
    }

    /// Whoever asks for a word like delete_scene doesn't mean the whole project.
    @Test func aProjectGoesOnlyByItsName() throws {
        let b = try bench()
        // An empty project is still there.
        for w in ["clear_project", "empty_project", "reset_project", "clear_timeline"] { #expect(b.no(["op": .string(w)], "To take everything off the timeline: delete_clips {\"clip\": \"all\"}. The files stay in the project.").message.contains("delete_project") == false) }
        for w in ["delete", "remove", "clear", "erase"] {
            for n in ["music", "video", "song", "shot", "scene", "file", "background", "all", "track", "object", "sequence", "keyframe", "zoom", "stuff"] {
                let word = "\(w)_\(n)", op = Habits.op(word)?.name ?? ""
                #expect(op.isEmpty ? !CommandEngine.unknown(word).contains("delete_project") && !CommandEngine.unknown(word).contains("add_") : op != "delete_project", "\(word): \(op) \(CommandEngine.unknown(word))")
            }
        }
        #expect(CommandEngine.unknown("delete_projects").contains("delete_project") && CommandEngine.unknown("delete_keyframe").contains("clear_animation") && CommandEngine.unknown("delete_clps").contains("Did you mean delete_clips"))
    }

    @Test func adviceForWhatIsDifferentHere() throws {
        let b = try bench()
        for (word, tip) in [("crop", "cropLeft"), ("play", "contact_sheet"), ("add_track", "“lane”: 1"), ("add_watermark", "bottom right")] { b.no(["op": .string(word), "clip": "c1"], "There is no command “\(word)”", tip) }
        b.no(["op": "ad_text"], "Did you mean add_text")
        // Some save by habit: that is no reason to stop.
        #expect(b.ok(["op": "batch", "ops": [["op": "add_text", "text": "A"], ["op": "save"]]]).ok)
        #expect(b.ok(["op": "save_project"]).message.contains("saved"))
    }

    @Test func listsOfTheLibrary() throws {
        let b = try bench()
        #expect(b.ok(["op": "list_effects", "type": "transitions"]).message.contains(" transitions"))
        #expect(b.ok(["op": "list_effects", "what": "looks"]).message.contains(" looks"))
        #expect(b.ok(["op": "list_transitions"]).message.contains(" transitions"))
        #expect(b.ok(["op": "list_effects"]).message.contains(" effects"))
    }

    @Test func aSizeInsteadOfAQuality() throws {
        let op = try #require(Op.find("export_video")), read = try #require(op.reading)
        var given: [String: JSON] = ["quality": "720p"], rest: [String: JSON] = [:]
        try read(&given, &rest)
        #expect(given["size"] == "720p" && given["quality"] == nil)
        given = ["quality": "high"]
        try read(&given, &rest)
        #expect(given["quality"] == "high" && given["size"] == nil)
    }

    @Test func errorsOfTheSystemInWords() {
        let e = CocoaError(.fileWriteVolumeReadOnly, userInfo: [NSFilePathErrorKey: "/nope/dir"])
        #expect(!Show.error(e).contains("NSCocoaErrorDomain") && Show.error(e).contains("dir"), "\(Show.error(e))")
        #expect(Show.error(CommandError("Plain words.")) == "Plain words.")
    }

    // MARK: What single choices of small models showed

    /// Some models send 0 where they have nothing to say. Where a 0 can't be meant it is left out, and that is said.
    @Test func zerosThatSayNothing() throws {
        let b = try Bench.colors(), t = Talk(b)
        let text = t.call("add_text", ["project": "trip", "text": "Hi", "at": 1, "duration": "0:00", "end": 0, "size": 0])
        #expect(!text.bad && text.text.contains("“duration”, “end” and “size” were 0, which can't be, so they were left out."), "\(text.text)")
        let k = try #require(try b.comp.clips.last { $0.prop("text").value.text == "Hi" })
        #expect(k.start == 1 && k.duration > 1)
        // What else was said counts.
        let cut = t.call("trim", ["project": "trip", "clip": "c1", "duration": "0", "end": 1.5])
        #expect(!cut.bad && cut.text.contains("“duration” was 0"), "\(cut.text)")
        #expect(try b.clip("c1").duration == 1.5)
        // A length of 0 and nothing else is a mistake.
        #expect(t.call("trim", ["project": "trip", "clip": "c2", "duration": 0]).bad)
        // Where nothing would come of it: a word a caption, a picture of no size, a movement that takes no time.
        #expect(t.call("add_captions", ["project": "trip", "captions": [["start": 0, "end": 2, "text": "One two three"]], "words": 0]).text.contains("Added 1 caption"))
        #expect(!t.call("animate", ["project": "trip", "clip": "c3", "property": "scale", "from": 100, "to": 120, "start": 0, "end": 0, "duration": 0]).bad)
        #expect(try b.clip("c3").props["scale"]?.keys.last?.t == 2)
        #expect(!t.call("create_project", ["name": "Tall", "format": "vertical", "width": 0, "height": 0, "fps": 0]).bad)
        // And where a 0 is a place or a goal, it is one.
        #expect(!t.call("move", ["project": "trip", "clip": "c6", "to": 0]).bad)
        #expect(try b.clip("c6").start == 0)
        #expect(t.call("animate", ["project": "trip", "clip": "c4", "property": "opacity", "from": 100, "end": 0]).text.contains("opacity 100% → 0%"))
    }

    @Test func wordsInAList() throws {
        #expect(Read.lines(#"["Half time"]"#) == ["Half time"] && Read.lines(["Milk", "Eggs"]) == ["Milk", "Eggs"] && Read.lines(#"[{"text": "Glow"}]"#) == ["Glow"] && Read.lines([3, 2, 1]) == ["3", "2", "1"])
        // What somebody may want to read just so.
        for s in ["[applause]", "[1]", "[2026]", "{}", "[]", "Hello", #"{"a": 1}"#] { #expect(Read.lines(.string(s)) == nil, "\(s)") }
        let b = try bench()
        func says(_ id: ID?) throws -> String? { try b.clip(#require(id)).prop("text").value.text }
        #expect(try says(b.ok(["op": "add_text", "text": "[1]", "at": 3]).clip) == "[1]")
        let r = b.ok(["op": "add_text", "text": [["text": "Milk", "at": 4], ["text": "Eggs", "at": 6, "color": "red"]], "duration": 1])
        #expect(r.warnings.contains { $0.contains("times of their own") }, "\(r.warnings)")
        let new = try b.comp.clips.filter { $0.kind == .text }.suffix(2)
        #expect(new.map(\.start) == [4, 6] && new.map(\.duration) == [1, 1] && new.map { $0.prop("text").value.text } == ["Milk", "Eggs"])
    }

    @Test func noLineOfATitleGetsLost() throws {
        let b = try bench()
        func texts(_ r: CommandResult) throws -> [String] {
            let ids: [ID] = r.data["clips"]?.strings ?? [], made: [Clip] = try b.comp.clips.filter { $0.kind == .text && ids.contains($0.id) }
            return made.sorted { $0.lane < $1.lane }.compactMap { $0.prop("text").value.text }
        }
        let three = b.ok(["op": "add_title", "texts": [["text": "Milk"], ["text": "Eggs"], ["text": "Bread"]], "at": 3])
        #expect(try texts(three) == ["Milk", "Eggs\nBread"] && three.warnings.contains { $0.contains("further lines") }, "\(three.warnings)")
        // (Beside an error there is nothing to undo.)
        #expect(!b.no(["op": "add_title", "title": "clean title", "texts": ["Milk", "Eggs", "Bread"], "color": "blue to pink"], "is a color").all.contains("undo"))
        #expect(try texts(b.ok(["op": "add_title", "texts": [["main": "Ada", "sub": "Mathematician"]], "at": 3])) == ["Ada", "Mathematician"])
        #expect(try texts(b.ok(["op": "add_title", "title": "Speech Bubble", "texts": [["text": "One"], ["text": "Two"]], "at": 3])) == ["One", "Two"])
        // With more than its words, and one too many.
        #expect(try texts(b.ok(["op": "add_title", "title": "Big Headline", "texts": [["text": "One", "x": 1], ["text": "Two", "x": 2]], "at": 3])) == ["One\nTwo"])
    }

    @Test func timesAndEffectsAreNoClips() throws {
        let b = try bench()
        b.no(["op": "delete_clips", "clip": "0:03"], "is a time, not a clip", "c2")
        b.no(["op": "move", "clip": "c6", "before": "0:03.5"], "is a time", #""to": 3.5"#)
        #expect(try b.comp.clips.count == 6)
        for w in ["3", "#3", "clip 3", "Clip3", "clip_3"] { #expect(b.ok(["op": "get_clip", "clip": .string(w)]).message.contains("c3"), "\(w)") }
        b.ok(["op": "add_effect", "clip": "c2", "effect": "glow", "settings": ["amount": 37]])
        let on = try b.clip("c2").effects, e = try #require(on.first?.id)
        // What it is called with, and what it is set to.
        #expect(b.ok(["op": "create_project", "name": "Newer"]).ok)
        for j in [["effect": .string(e)], ["effect": "glow", "clip": "c2"], ["effect": "Glow", "on": "c1, c2"], ["effect_id": .string(e), "clip": "c2"]] as [[String: JSON]] {
            let r = b.ok(.object(j.merging(["op": "get_effect", "project": "trip"]) { a, _ in a }))
            #expect(r.message.hasPrefix("\(e) Glow on c2") && r.message.contains("amount 37%") && r.warnings.allSatisfy { $0.contains("taken as “effect”") }, "\(r.warnings)")
        }
        #expect(b.ok(["op": "get_effect", "project": "trip", "clip": "c2", "effect": "vignette"]).warnings.contains { $0.contains("has no “vignette”, so this is what the library says") && $0.contains("It has: \(e) Glow.") })
        b.no(["op": "get_effect", "project": "trip", "clip": "c99", "effect": "glow"], "no clip “c99”")
        // With a clip and nothing to look for it is about what is on that one.
        for w in ["get_effect", "get_effects", "list_effects", "get_clip_effects"] { #expect(b.ok(["op": .string(w), "project": "trip", "clip": "c2"]).message.contains("effect \(e) Glow (glow): amount 37%"), "\(w)") }
        #expect(b.ok(["op": "get_effect", "project": "trip", "clip": "c2", "effect": "all"]).message.contains("effect \(e) Glow (glow): amount 37%") && b.ok(["op": "get_effects", "project": "trip", "clip": "c1"]).message.contains("no effects"))
        // The call in the answer changes this one, and adds no other.
        let said = b.ok(["op": "get_effect", "project": "trip", "clip": "c2", "effect": "glow"]).message
        #expect(said.contains(#"set_effect changes it: set_effect {"clip": "c2", "effect": "\#(e)", "settings": {"amount": 37}}"#) && !said.contains("add_effect"), "\(said)")
        #expect(b.ok(["op": "list_effects", "project": "trip", "clip": "c2", "query": "vhs"]).message.contains("vhs: VHS Tape"))
        let r = b.ok(["op": "apply_look", "clip": .string(e), "look": "Silver"])
        #expect(try b.clip("c2").effects.contains { $0.type == "chimeraFX" } && r.warnings.contains { $0.contains("is no clip but the effect") }, "\(r.warnings)")
        b.no(["op": "delete_clips", "clip": .string(e)], "is no clip but the effect", "remove_effect")
    }

    @Test func earlierThanTheStartIsHowFar() throws {
        let b = try bench()
        b.ok(["op": "move", "clip": "c6", "to": 1])
        let r = b.ok(["op": "move", "clip": "c6", "to": "-0.5"])
        #expect(try b.clip("c6").start == 0.5 && r.warnings.contains { $0.contains("No time is before 0") }, "\(r.warnings)")
        let later = b.ok(["op": "move", "clip": "c6", "to": "+1.5"])
        #expect(try b.clip("c6").start == 2 && later.warnings == ["“to”: “+1.5” was read as “by”: 1.5 s later."], "\(later.warnings)")
        let copy = b.ok(["op": "duplicate", "clip": "c6", "to": "+1"])
        #expect(copy.message.contains("0:03.00–") && copy.warnings.contains("“to”: “+1” was read as 1 s later than c6 “Hello”."), "\(copy.all)")
        b.ok(["op": "undo"])
    }

    @Test func trimsOfEverything() throws {
        let b = try bench()
        let r = b.ok(["op": "trim", "clip": "all", "end": 7])
        #expect(try b.comp.duration == 7 && b.comp.clips.count == 5 && r.warnings.contains { $0.contains("the end of the video") }, "\(r.warnings)")
        // (With a sign it is how much each of them loses.)
        b.ok(["op": "trim", "clip": "c1, c2", "end": "-0.5"])
        #expect(try b.clip("c1").duration == 1.5 && b.clip("c2").duration == 1.5)
        b.no(["op": "trim", "duration": 2, "end": 6], "needs “clip”", #""from": 4"#)
        #expect(b.ok(["op": "trim", "clip": "c1", "duration": 1, "end": 1.4]).warnings.contains { $0.contains("“end” was left out") })
    }

    @Test func answersThatLeadOn() throws {
        let b = try Bench.full()
        let p = try b.project, shown = Set(p.comps.flatMap(\.clips).compactMap(\.media)), m = try #require(p.media.first { !shown.contains($0.id) }, "every file is shown")
        b.no(["op": "get_clip", "clip": .string(m.id)], "is a file of the project that no clip shows yet", "add_clip")
        let r = b.ok(["op": "duck_music", "clip": "c6"])
        #expect(r.warnings.contains { $0.contains(#""volume": 50"#) }, "\(r.warnings)")
        #expect(b.ok(["op": "duck_music", "under": "song"]).warnings.contains { $0.contains("the music itself") })
        #expect(try b.clip("c6").effects.first { $0.type == "ducking" }?.params["by"] == nil)
        // A look that was guessed is said to be one.
        #expect(b.ok(["op": "apply_look", "clip": "c1", "look": "black_white"]).warnings.contains { $0.contains("so “Silver” was taken") })
        #expect(b.ok(["op": "apply_look", "clip": "c1", "look": "silver"]).warnings.allSatisfy { !$0.contains("was taken") })
        // What nobody has named yet is searched for, and the lists begin with what is usually meant.
        let w = b.ok(["op": "apply_look", "clip": "c1", "look": "warm vintage"])
        #expect(w.warnings.contains { $0.contains("There is no look called “warm vintage”, so “Attic Reel” was taken") }, "\(w.warnings)")
        b.no(["op": "apply_look", "clip": "c1", "look": "blorp shine"], "There is no look called “blorp shine”", "Golden Reel")
        for (list, word, name) in [("list_looks", "noir", "Hard Shadow"), ("list_looks", "warm vintage", "Attic Reel"), ("list_titles", "lyrics", "Karaoke"), ("list_stacks", "home video", Words.stack("home video")?.name ?? "?")] {
            #expect(b.ok(["op": .string(list), "query": .string(word)]).data["results"]?.strings?.first == name, "\(list) \(word)")
        }
        // Those that are named one by one all get it, texts as well.
        b.ok(["op": "apply_look", "clip": "c1, c4, c3", "grain": 30])
        #expect(try ["c1", "c3", "c4"].allSatisfy { try b.clip($0).effects.contains { $0.type == "chimeraFX" } })
    }
}
