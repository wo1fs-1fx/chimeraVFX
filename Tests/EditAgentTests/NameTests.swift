@testable import EditAgent
import EditCore
import EditRender
import Foundation
import Testing

/// Names, directions, settings and numbers as agents know them from other tools, and what they lead to here.
@Lane1 struct NameTests {
    // MARK: The tables

    @Test func everyWordLeadsToSomethingThatIsThere() {
        _ = CommandEngine.library
        var about = 0
        for (w, id, _) in Words.all {
            guard let d = EffectRegistry.shared[id], let a = Words.about(w, d) else { continue }
            about += 1
            let s = d.param(a.setting)
            #expect(s != nil, "“\(w)” is about \(id).\(a.setting)")
            if let v = a.value { #expect(s?.coerce(.text(v)) != nil, "“\(w)” sets \(id).\(a.setting) to \(v)") }
        }
        #expect(about > 20)
        #expect(MotionWords.all.count > 100)
        // Two that are said in one go keep their own words, and one word for both ends is for both.
        for (words, two) in [("slide in from the right and fade out", ["Slide from Right", "Fade Out"]), ("slide in from left and out to right", ["Slide from Left", "Slide to Right"]), ("fade in, then slide out", ["Fade In", "Slide to Left"]), ("fade out and slide in", ["Fade Out", "Slide from Left"]),
                             ("typewriter and fade out", ["Typewriter", "Fade Out"]), ("slow zoom in and fade out", ["Slow Push In", "Fade Out"]), ("words pop in and fade out", ["Words Pop", "Fade Out"]), ("fade in and out", ["Fade In", "Fade Out"]), ("fade in and out letter by letter", ["Letters Rise", "Letters Sink"])] {
            #expect(MotionWords.meant(words) == two, "\(words)")
        }
        for (w, n) in MotionWords.all { #expect(PresetRegistry.shared.motions.contains { $0.name == n }, "“\(w)” leads to the motion “\(n)”") }
    }

    /// An effect has to be found by its own name, whatever words others have.
    @Test func everythingIsFoundByItsOwnName() {
        _ = CommandEngine.library
        for d in EffectRegistry.shared.all where d.id != "chimeraFX" {
            for n in [d.id, d.name, d.name.lowercased()] {
                let got = try? Effects.def(n, [d.kind], "effect")
                // (Another test makes effects of its own and deletes them meanwhile.)
                if EffectRegistry.shared[d.id] == nil { continue }
                #expect(got.map { $0.id == d.id || Easing.key($0.name) == Easing.key(d.name) } ?? false, "“\(n)” leads to \(got?.id ?? "nothing")")
            }
        }
        for m in PresetRegistry.shared.motions { #expect((try? Motion.preset(m.name))?.name == m.name, "\(m.name)") }
    }

    /// Commands for several clips, or for "items" and "layers", are the same as for one clip.
    @Test func clipsByOtherNames() throws {
        func leads(_ word: String, _ given: [String: JSON]) -> String? { var g = given; return Op.find(word)?.name ?? Habits.command(word, &g)?.op.name }
        for (verb, name) in ["move": "move", "trim": "trim", "split": "split", "delete": "delete_clips", "remove": "delete_clips", "reverse": "reverse", "slip": "slip", "set": "set", "scale": "set", "rotate": "set", "flip": "set", "mute": "set",
                             "lock": "set", "hide": "set", "group": "group", "ungroup": "ungroup", "nudge": "move", "slide": "move", "animate": "animate", "ripple_delete": "delete_clips", "select": "show", "get": "get_clip"] {
            for n in ["clip", "clips", "item", "items", "element", "elements", "segment", "segments"] { #expect(leads("\(verb)_\(n)", ["clip": "c1"]) == name, "\(verb)_\(n) leads to \(leads("\(verb)_\(n)", ["clip": "c1"]) ?? "nothing")") }
        }
        for (word, name) in ["move_layer": "move", "delete_layers": "delete_clips", "crossfade_clips": "add_transition", "glitch_clip": "add_effect"] { #expect(leads(word, ["clip": "c1"]) == name, "\(word) leads to \(leads(word, ["clip": "c1"]) ?? "nothing")") }
        // Without a clip a lane is meant, a stretch of time, or all of it.
        for (word, given, name) in [("hide_layer", ["lane": 1], "set_lane"), ("remove_segment", ["from": 1, "to": 2], "delete_range"), ("ripple_delete", ["from": 1, "to": 2], "delete_range"), ("get_items", [:], "read_project"), ("list_layers", [:], "read_project")] as [(String, [String: JSON], String)] {
            #expect(leads(word, given) == name, "\(word) leads to \(leads(word, given) ?? "nothing")")
        }
        let b = try Bench.colors()
        #expect(b.ok(["op": "move_clips", "clips": "c4, c5", "before": "c2"]).warnings.contains("“move_clips” is called move here."))
        #expect(try b.row() == "c1 0-2, c4 2-4, c5 4-6, c2 6-8, c3 8-10")
        b.ok(["op": "ripple_delete", "clip": "c4"])
        #expect(try b.row() == "c1 0-2, c5 2-4, c2 4-6, c3 6-8")
        b.no(["op": "stretch_clip", "clip": "c2", "duration": 4], "“speed”")
        #expect(b.ok(["op": "help", "command": "move_clips"]).message.hasPrefix("“move_clips” is called move here."))
    }

    // MARK: Directions

    /// Where a help text says which number is which side, a direction in words has to give that number.
    @Test func directionsAgreeWithTheHelp() {
        _ = CommandEngine.library
        var checked = 0
        for d in EffectRegistry.shared.all {
            for s in d.params where s.kind == .angle {
                for t in Way.told(s.help.lowercased()) {
                    guard let v = Way.read(t.word)?.value(s)?.double else { continue }
                    let off = (v - t.angle).truncatingRemainder(dividingBy: 360)
                    #expect(abs(off) < 0.5 || abs(abs(off) - 360) < 0.5, "\(d.id).\(s.id): “\(t.word)” gave \(v). \(s.help)")
                    checked += 1
                }
            }
        }
        #expect(checked > 60, "\(checked)")
    }

    @Test func transitionsGoWhereTheyAreTold() throws {
        let b = try Bench.colors()
        func angle(_ j: JSON) -> Double? {
            var o = j.object ?? [:]
            o["op"] = "add_transition"; o["clip"] = "c2"
            b.ok(.object(o))
            return b.k("c2").transitionIn.flatMap { t in t.params["angle"]?.value.number ?? EffectRegistry.shared[t.type]?.param("angle")?.def.number }
        }
        for (n, id) in [("slide", "slide"), ("push", "push"), ("wipe", "wipe")] {
            for (w, a) in [("left", 180.0), ("right", 0), ("up", -90), ("down", 90)] {
                for j in [["transition": .string("\(n) \(w)")], ["transition": .string(n + w.capitalized)], ["transition": .string("\(n)_\(w)")], ["transition": .string(n), "direction": .string(w)],
                          ["transition": .string(n), "settings": ["direction": .string(w)]], ["transition": .string(n), "settings": ["angle": .string(w)]]] as [JSON] {
                    #expect(angle(j) == a, "\(j.string())")
                    #expect(b.k("c2").transitionIn?.type == id)
                }
            }
            // From one side is to the other.
            #expect(angle(["transition": .string("\(n) from the left")]) == 0)
            #expect(angle(["transition": .string(n), "from": "right"]) == 180)
        }
        // What moved is said in words, too.
        #expect(b.ok(["op": "add_transition", "clip": "c2", "transition": "push", "direction": "up"]).message.contains("angle -90° = to the top"))
        // Some go somewhere without an angle.
        b.ok(["op": "add_transition", "clip": "c2", "transition": "zoom out"])
        #expect(b.k("c2").transitionIn?.type == "zoomThrough" && b.k("c2").transitionIn?.params["way"]?.value == .text("out"))
        b.ok(["op": "add_transition", "clip": "c2", "transition": "iris out"])
        #expect(b.k("c2").transitionIn?.type == "iris" && b.k("c2").transitionIn?.params["move"] != nil)
    }

    @Test func effectsTakeDirections() throws {
        let b = try Bench.colors()
        #expect(put("horizontal blur", on: b)["angle"]?.number ?? 0 == 0)
        #expect(put("vertical motion blur", on: b)["angle"] == .number(90))
        #expect(put("drop shadow", ["direction": "left"], on: b)["angle"]?.number.magnitude == 180)
        #expect(put("mirror", ["direction": "vertical"], on: b)["sides"] == .text("topBottom"))
        b.ok(["op": "add_generator", "generator": "gradient", "colors": ["navy", "gold"], "direction": "down"])
        #expect(b.c.clips.last { $0.effects.first?.type == "gradient" }?.effects.first?.params["angle"]?.value == .number(90))
    }

    // MARK: Names of other tools

    @Test func transitionsByOtherNames() throws {
        let b = try Bench.colors()
        let names = [
            "crossDissolve": "crossfade", "dissolve": "crossfade", "fade": "crossfade", "fadeToBlack": "dipToColor", "dip to white": "dipToColor", "clock wipe": "clockWipe", "radial wipe": "clockWipe", "circleOpen": "iris",
            "barn door": "barnDoors", "page turn": "pageCurl", "cube spin": "cube", "card flip": "flip", "zoom": "zoomThrough", "radial blur": "crossZoom", "swish pan": "whipPan", "whoosh": "whipPan", "motion blur": "blurDissolve",
            "rgb split": "glitchCut", "pixelize": "pixelMelt", "white flash": "flashCut", "light leak": "lightLeakCut", "film burn": "filmBurnCut", "luma fade": "lumaDissolve", "ink": "inkBleed", "vhs": "tapeRoll", "tv static": "staticBurst",
            "curtain": "barnDoors", "smoothleft": "wipe", "wipetl": "wipe", "hblur": "blurDissolve", "cover": "slide", "morph": "morphFlow",
        ]
        for (n, id) in names.sorted(by: { $0.key < $1.key }) {
            b.ok(["op": "add_transition", "clip": "c2", "transition": .string(n)])
            #expect(b.k("c2").transitionIn?.type == id, "“\(n)” leads to \(b.k("c2").transitionIn?.type ?? "nothing")")
        }
        #expect(b.k("c2").transitionIn?.params["color"] == nil)
        b.ok(["op": "add_transition", "clip": "c2", "transition": "fade to white"])
        #expect(b.k("c2").transitionIn?.params["color"]?.value == .color(RGBA(1, 1, 1, 1)))
        // A cut is what there is without one.
        b.ok(["op": "remove_transition", "clip": "all"])
        #expect(b.ok(["op": "add_transition", "clip": "c3", "transition": "cut"]).message.contains("Nothing to change"))
        for n in ["cut", "jump cut", "none"] {
            b.ok(["op": "add_transition", "clip": "c3", "transition": "wipe"])
            #expect(b.ok(["op": "add_transition", "clip": "c3", "transition": .string(n)]).warnings.contains { $0.contains("remove_transition was used") } && b.k("c3").transitionIn == nil, "\(n)")
        }
        b.no(["op": "add_transition", "clip": "c3", "transition": "gaussian blurrr"], "no transition")
    }

    @Test func motionsByOtherNames() throws {
        let b = try Bench.colors()
        let names = [
            "slideInLeft": "Slide from Left", "slide in from the right": "Slide from Right", "slideInUp": "Slide from Bottom", "slide_in_down": "Slide from Top", "slideOutLeft": "Slide to Left", "fly out": "Slide to Left", "fadeInUp": "Rise",
            "fadeInDown": "Drop", "fade out": "Fade Out", "appear": "Fade In", "bounceIn": "Pop", "zoomIn": "Zoom In", "scale down": "Soft Shrink", "rotateIn": "Spin In", "flipInX": "Flip In", "headShake": "Wiggle", "tada": "Look Here",
            "slow zoom": "Slow Push In", "pull out": "Slow Pull Out", "kenburns": "Ken Burns", "type on": "Typewriter", "letter by letter": "Typewriter", "jitter": "Shake", "blur in": "Blur In",
        ]
        for (n, m) in names.sorted(by: { $0.key < $1.key }) {
            let r = b.ok(["op": "apply_motion", "clip": "c6", "motion": .string(n)])
            #expect(r.message.contains(m), "“\(n)”: \(r.message)")
        }
        // Words that only say how, and other endings.
        for (n, m) in [("gentle float", "Float"), ("handheld camera", "Handheld"), ("slides in from below", "Slide from Bottom"), ("flies in from the left", "Slide from Left"), ("fading out", "Fade Out"), ("slide up", "Slide from Bottom"), ("flip", "Flip In")] {
            #expect(try Motion.preset(n).name == m, "\(n)")
        }
        // Coming or going? The likelier one, and the other is named.
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": "slide left"]).warnings.contains { $0.contains("“Slide from Left”") && $0.contains("“Slide to Left”") })
        // What isn't a movement is done by the command it belongs to.
        b.ok(["op": "apply_motion", "clip": "c6", "motion": "camera shake"])
        b.ok(["op": "apply_motion", "clip": "c6", "motion": "whip pan right"])
        #expect(b.k("c6").effects.map(\.type) == ["shake"] && b.k("c6").transitionIn?.type == "whipPan" && b.k("c6").transitionIn?.params["angle"]?.value.number == 0)
        // Of these alone nobody can tell.
        for n in ["text", "smooth", "animation"] { b.no(["op": "apply_motion", "clip": "c6", "motion": .string(n)], "Slide from Left", "Slow Push In") }
    }

    @Test func easesByOtherNames() throws {
        _ = CommandEngine.library
        for n in ["easeInQuad", "power2.in", "easeInCubic", "expo.in", "ease-in", "easeInSine", "accelerate"] {
            let e = try #require(Words.curve(n), "\(n)")
            #expect(e(0.25) < 0.25 && e(0.5) < 0.5, "\(n) starts slowly")
        }
        for n in ["easeOutQuad", "power2.out", "easeOutCubic", "expo.out", "ease-out", "easeOutQuart", "decelerate"] {
            let e = try #require(Words.curve(n), "\(n)")
            #expect(e(0.25) > 0.25 && e(0.5) > 0.5, "\(n) ends slowly")
        }
        for n in ["easeInOutCubic", "power2.inOut", "ease-in-out", "easeInOutSine"] {
            let e = try #require(Words.curve(n), "\(n)")
            #expect(e(0.15) < 0.15 && e(0.85) > 0.85 && abs(e(0.5) - 0.5) < 0.1, "\(n) does both")
        }
        for n in ["back.out(1.7)", "easeOutBack", "elastic.out", "easeOutElastic"] {
            let e = try #require(Words.curve(n), "\(n)")
            #expect(stride(from: 0.1, to: 1, by: 0.02).contains { e($0) > 1.01 }, "\(n) goes too far first")
        }
        #expect(Words.curve("cubic-bezier(.17,.67,.83,.67)") != nil && Words.curve("sideways") == nil)
        // What the words of a name say.
        for (n, id) in ["easeInEaseOut": "easyEase", "ease in and out": "easyEase", "kCAMediaTimingFunctionEaseOut": "easeOut", "soft start": "easeIn", "quick start": "easeOut", "fast start": "snappy", "slow start and end": "easyEase", "constant speed": "linear", "no easing": "linear",
                        "hold keyframe": "hold", "interpolatingSpring": "spring", "easeInOutElastic": "elastic", "accelerateDecelerate": "easyEase", "Continuous Bezier": "easyEase", "exponential out": "snappy"] {
            #expect(Words.curve(n)?.id == id, "\(n): \(Words.curve(n)?.id ?? "nothing")")
        }
    }

    /// Rain is no effect on a clip but a picture of its own: it goes over the clip, or into one that has nothing but a color.
    @Test func whatIsNoEffectIsDoneAnotherWay() throws {
        let b = try Bench.colors()
        for (n, id) in [("rain", "rain"), ("snowfall", "snow"), ("fire", "fire"), ("stars", "starfield"), ("matrix", "codeRain"), ("confetti", "confetti")] {
            let k = b.k(b.ok(["op": "add_effect", "clip": "c6", "effect": .string(n)]).clip), under = b.k("c6")
            #expect(k.id != "c6" && k.effects.first?.type == id && k.start == under.start && k.duration == under.duration && k.lane > under.lane, "\(n): \(k.start), \(k.duration)")
            b.ok(["op": "add_effect", "clip": "c2", "effect": .string(n)])
            #expect(b.k("c2").effects.last?.type == id)
        }
        func told(_ n: String, _ command: String) { #expect(b.ok(["op": "add_effect", "clip": "c6", "effect": .string(n)]).warnings.contains { $0.contains("\(command) was used") }, "\(n)") }
        told("wiggle", "apply_motion"); told("slide in left", "apply_motion"); told("whip pan right", "add_transition"); told("neon alley", "apply_look"); told("dark and moody", "apply_look")
        #expect(b.k("c6").transitionIn?.params["angle"]?.value.number == 0)
        // Where something is missing for that, or nothing fits, the answer says how to go on.
        let n = b.k("c6").effects.count
        for (w, words) in [("lower third", "add_title"), ("subtitles", "add_captions"), ("crop", "cropLeft"), ("speed", "speed"), ("quarterly report", "list_effects")] { b.no(["op": "add_effect", "clip": "c6", "effect": .string(w)], words) }
        #expect(b.k("c6").effects.count == n)
    }

    /// Words, a song or a transition are no effect on a clip, though some effect or other is tagged with each of these.
    @Test func whatIsAThingOfItsOwnIsNoEffect() throws {
        let b = try Bench.colors()
        for (n, words) in [("text", "add_text {\"text\": \"<your words>\", \"at\": 2, \"duration\": 2}"), ("music", "add_clip {\"media\": \"<the sound file>\"}"), ("sound effect", "list_effects {\"kind\": \"sounds\"}"), ("photo", "\"lane\": 1"), ("picture in picture", "\"scale\": 32"),
                           ("transition", "add_transition {\"transition\": \"crossfade\", \"clip\": \"c2\"}"), ("animation", "apply_motion {\"clip\": \"c2\", \"motion\": \"fade in\"}"), ("speed up", "only video, sound and nested compositions have a speed"),
                           ("background", "add_effect {\"clip\": \"c2\", \"effect\": \"backgroundBlur\"}"), ("background", "\"lane\": -1")] { b.no(["op": "add_effect", "clip": "c2", "effect": .string(n)], words) }
        b.no(["op": "add_effect", "clip": "c6", "effect": "text", "settings": ["text": "Bye"]], "set {\"clip\": \"c6\"")
        // (A solid under lane 1 went between the clips of the main lane.)
        b.no(["op": "add_effect", "clip": "c6", "effect": "background"], "To put a color behind the words: set {\"clip\": \"c6\", \"set\": {\"boxColor\": \"navy\"}}.")
        #expect(b.k("c2").effects.isEmpty && b.k("c6").prop("text").value.text == "Hello")
        // With what it needs beside it, it is done.
        let t = b.k(b.ok(["op": "add_effect", "clip": "c2", "effect": "text", "settings": ["text": "Hi", "position": "top"]]).clip)
        #expect(t.kind == .text && t.prop("text").value.text == "Hi" && t.start == 2 && t.prop("position").value.point.y < 0)
        let r = b.ok(["op": "add_effect", "clip": "c3", "effect": "transition", "settings": ["type": "wipe", "duration": 0.5]])
        #expect(b.k("c3").transitionIn?.type == "wipe" && b.k("c3").transitionIn?.duration == 0.5 && r.warnings == ["“transition” is no effect. What joins two clips is a transition, so add_transition was used."], "\(r.all)")
        // How a clip mixes with what lies below it belongs to every clip.
        let mix = b.ok(["op": "add_effect", "clip": "c4", "effect": "soft light", "settings": ["opacity": 50]])
        #expect(b.k("c4").blend == .softLight && b.k("c4").prop("opacity").value.number == 50 && b.k("c4").effects.isEmpty && mix.warnings == ["“soft light” is no effect: every clip has a “blend”, so set was used."], "\(mix.all)")
        for n in [JSON("screen"), ["multiply", "vignette"]] { b.no(["op": "add_effect", "clip": "c4", "effect": n], #"set {"clip": "c4", "blend": "\#(n.text ?? "multiply")"}"#) }
        // What is offered fits the clip: words have a box behind them, and a song has no picture.
        b.no(["op": "add_effect", "clip": "c6", "effect": "background"], #"set {"clip": "c6", "set": {"boxColor": "navy"}}"#)
        b.no(["op": "add_effect", "clip": "c6", "effect": "freeze frame"], "is a text clip: only videos and groups have frames to hold")
        let f = try Bench.full()
        f.no(["op": "add_effect", "clip": "c2", "effect": "freeze frame"], #"freeze_frame {"clip": "c2", "at": 7, "duration": 1.5}"#)
        for (n, words) in [("background", #"set {"clip": "c6", "volume": 25}"#), ("photo", #""lane": 1"#), ("flip", "There is no sound effect “flip”. There are: voiceIsolation"), ("screen", "There is no sound effect “screen”")] { f.no(["op": "add_effect", "clip": "c6", "effect": .string(n)], words) }
        // It is for all the clips that were named, and not for one that isn't there because of that.
        b.no(["op": "add_effect", "clip": "c2, c3", "effect": "flip"], #"set {"clip": "c2, c3", "flip": "horizontal"}"#)
        b.no(["op": "add_adjustment", "effect": "screen"], #"set {"clip": "<the clip>", "blend": "screen"}"#)
        // Something that only has to do with the word says so.
        #expect(b.ok(["op": "add_effect", "clip": "c2", "effect": "camera"]).warnings.first?.hasPrefix("There is no effect called “camera”, so “") ?? false)
    }

    /// Effects that take a background away are tagged with “black background”: on white words nothing was left of them.
    @Test func aBackgroundLiesBehind() throws {
        let b = try Bench.colors()
        for (words, color) in [("black background", "#000000"), ("White box", "#FFFFFF"), ("a semi-transparent black background", "#000000A6"), ("background #202020", "#202020")] {
            let r = b.ok(["op": "add_effect", "clip": "c6", "effect": .string(words)])
            #expect(b.k("c6").prop("boxColor").value.color.hex == color && b.k("c6").effects.isEmpty && r.warnings == ["“\(words)” is no effect: a text has a “boxColor” behind its words, so set was used."], "\(r.all)")
        }
        let t = b.ok(["op": "add_text", "text": "Hi", "at": 4, "duration": 2, "effect": "black background"])
        #expect(b.k(t.clip).effects.isEmpty && t.warnings.contains { $0.contains("set {\"clip\": \"\(t.clip)\", \"set\": {\"boxColor\": \"black\"}}") }, "\(t.all)")
        // A picture can have one that is to go, or is to get one.
        b.no(["op": "add_effect", "clip": "c2", "effect": "black background"], #"To take black out of the picture: add_effect {"clip": "c2", "effect": "removeBlack"}. To put black behind the clip: add_solid {"color": "black", "#, #""lane": -1"#)
        b.no(["op": "add_effect", "clip": "c2", "effect": "white background"], #"add_effect {"clip": "c2", "effect": "colorKey", "preset": "White Paper"}"#)
        b.no(["op": "add_adjustment", "effect": "black background"], #"update_project {"background": "black"}"#)
        #expect(b.k("c2").effects.isEmpty)
        b.ok(["op": "add_effect", "clip": "c2", "effect": "removeBlack"]); b.ok(["op": "add_effect", "clip": "c2", "effect": "colorKey", "preset": "White Paper"])
    }

    /// Names are also written like the ids of the effects, and then they are the same words. What is called so goes by its name.
    @Test func wordsWrittenLikeIds() throws {
        let b = try Bench.colors()
        for (name, color) in [("black_background", "#000000"), ("whiteBackground", "#FFFFFF"), ("semi_transparent_black_box", "#000000A6"), ("background_#202020", "#202020")] {
            let r = b.ok(["op": "add_effect", "clip": "c6", "effect": .string(name)])
            #expect(b.k("c6").prop("boxColor").value.color.hex == color && b.k("c6").effects.isEmpty, "\(r.all)")
        }
        for (name, types) in [("vhs_and_grain", ["vhs", "filmGrain"]), ("vhsAndGlow", ["vhs", "glow"]), ("blur_20", ["gaussianBlur"]), ("black_and_white", ["blackWhite"]), ("removeBlack", ["removeBlack"])] {
            b.ok(["op": "add_effect", "clip": "c2", "effect": .string(name)])
            #expect(b.k("c2").effects.map(\.type) == types, "\(name)")
            b.ok(["op": "remove_effect", "clip": "c2", "effect": .string(name == "blur_20" ? "blur" : name)])
            #expect(b.k("c2").effects.isEmpty, "\(name)")
        }
    }

    /// The color of a background that is to go was painted over it.
    @Test func aBackgroundOfOneColorGoes() throws {
        let b = try Bench.colors()
        let ways: [(String, String, String?)] = [("remove black background", "removeBlack", nil), ("remove the black background", "removeBlack", nil), ("remove_black_background", "removeBlack", nil), ("black background removal", "removeBlack", nil),
                                                 ("remove white background", "colorKey", "#FFFFFF"), ("remove green background", "greenScreen", nil), ("remove the blue background", "greenScreen", "#2456C8"), ("remove red background", "colorKey", "#FF0000")]
        for (words, type, color) in ways {
            for op in ["add_effect", "style"] where op == "add_effect" || !words.contains("_") && !words.contains("removal") && !words.contains("red") {
                b.ok(["op": .string(op), "clip": "c2", op == "style" ? "style" : "effect": .string(words)])
                let e = b.k("c2").effects.last
                #expect(b.k("c2").effects.count == 1 && e?.type == type && (e?.params["color"] ?? e?.params["key"])?.value.color.hex == color, "\(op) \(words): \(String(describing: e))")
                b.ok(["op": "remove_effect", "clip": "c2", "effect": "all"])
            }
        }
        // Another one in its place is something else.
        b.ok(["op": "add_effect", "clip": "c2", "effect": "remove background with white"])
        #expect(b.k("c2").effects.first?.type == "cutout" && b.k("c2").effects.first?.params["background"]?.value.text == "tint")
    }

    /// A new clip with the effect “none” comes without one. On a clip that is there nothing goes by a guess, and what a generator shows is no effect to take off.
    @Test func noEffectIsNone() throws {
        let b = try Bench.colors(), file = JSON.string(Material.beach.path)
        for call: JSON in [["op": "add_clip", "media": file, "effect": "none"], ["op": "add_text", "text": "Hi", "effects": ["None"]], ["op": "add_shape", "shape": "star", "effect": "none"], ["op": "add_adjustment", "effect": "none"]] {
            #expect(try b.clip(b.ok(call).clip).effects.isEmpty)
        }
        let sky = b.ok(["op": "add_generator", "generator": "starfield", "at": 0, "duration": 1]).clip
        b.no(["op": "add_effect", "clip": "c2, c3", "effect": "none"], "“none” is no effect, and none of these clips has one to take off.")
        b.no(["op": "set_effect", "clip": .string(sky), "effect": "none"], "“Starfield” has none to take off.")
        let glow = JSON.string(b.ok(["op": "add_effect", "clip": .string(sky), "effect": "glow"]).data["effect"]?.text ?? ""); b.ok(["op": "add_effect", "clip": "c2", "effect": "vignette"])
        b.no(["op": "add_effect", "clip": "c2, c3", "effect": "no effect"], #": remove_effect {"clip": "c2", "effect": "all"}."#)
        b.no(["op": "set_effect", "clip": .string(sky), "effect": "none"], "remove_effect {\"clip\": \"\(sky)\", \"effect\": \(glow.string())}.")
        #expect(b.k("c2").effects.count == 1)
    }

    /// “Night vision look” is Night Vision and no color grade for the night. A “cinematic look” is one.
    @Test func lookAtTheEndOfAnEffectsName() throws {
        let b = try Bench.colors()
        for (n, id) in ["night vision look": "nightVision", "old tv look": "crt", "old film look": "oldFilm", "disposable camera look": "disposableCamera", "vhs look": "vhs", "glitch look": "digitalGlitch", "comic book style": "comicBook", "film look": "filmTone"] { put(n, on: b, is: id) }
        for n in ["cinematic look", "noir look", "teal punch look", "dramatic look"] { #expect(put(n, on: b, is: ChimeraFX.effect)["look"] != nil, "\(n)") }
        // The list shows both, and first what is really called that.
        func found(_ q: String) -> String { b.ok(["op": "list_effects", "query": .string(q)]).message }
        for (q, first, look) in [("colorPop", "colorPop", "apply_look"), ("film tone", "filmTone", "Golden Reel"), ("night vision look", "nightVision", "Midnight Blue"), ("glow look", "glow", "Sodium Glow"), ("old tv look", "crt", "Old Postcard")] {
            let lines = found(q).components(separatedBy: "\n")
            #expect(lines.count > 1 && lines[1].contains("\(first): ") && found(q).contains(look), "\(q): \(lines.prefix(3))")
        }
        #expect(found("warm cinematic color grade").contains("filmTone: ") && found("cinematic look").components(separatedBy: "\n")[1].contains("Golden Reel"))
        #expect(found("warm look").components(separatedBy: "\n")[1].contains("Honey Hour"))
    }

    /// A look is known by its name, by a word for it, and by whole words of what is told about it. Letters inside other words say nothing, and nor do “on” or “light”.
    @Test func looksByOtherWords() throws {
        let b = try Bench.colors()
        func on(_ k: ID) -> [String] { b.k(k).effects.compactMap { Show.look($0) } }
        for (w, n) in ["cinematic": "Golden Reel", "the Golden Reel look, please": "Golden Reel", "goldn reel": "Golden Reel", "teal/orange": "Teal Punch", "warm colors": "Honey Hour", "film noir look": "Hard Shadow", "day": "Daylight Studio", "postcard": "Old Postcard", "chimeraFX: Honey Hour": "Honey Hour", "Look - Silver": "Silver"] {
            b.ok(["op": "add_effect", "clip": "c1", "effect": "chimeraFX", "preset": .string(w)])
            #expect(on("c1") == [n], "\(w): \(on("c1"))")
        }
        for w in ["on", "a", "ice", "art", "light", "not too dark", "no vignette", "lofi", "blorp"] { b.no(["op": "apply_look", "clip": "c1", "look": .string(w)], "There is no look called “\(w)”. There are: Clear Morning") }
        // As a setting it is one of them too, or none, and then what is there stays.
        b.ok(["op": "set_effect", "clip": "c1", "effect": "chimeraFX", "settings": ["look": "noir"]])
        b.no(["op": "set", "clip": "c1", "chimeraFX.look": "blorp"], "There is no look called “blorp”")
        b.no(["op": "set_effect", "clip": "c1", "effect": "chimeraFX", "preset": "vhs"], "“VHS Tape” is an effect: use add_effect")
        #expect(on("c1") == ["Hard Shadow"])
        // What an effect is really called is that effect, and words for values change the look that is there.
        #expect(b.ok(["op": "apply_look", "clip": "c2", "look": "film grain"]).message.contains("Added Film Grain"))
        b.ok(["op": "apply_look", "clip": "c3", "look": "Honey Hour"])
        let r = b.ok(["op": "apply_look", "clip": "c3", "look": "a bit warmer"])
        #expect(r.message.contains("the look “Honey Hour” with your changes: Warm / Cool (Warmer 39.5") && r.warnings == ["“a bit warmer” is no look, so “temperature” was changed by 17.5."], "\(r.all)")
        #expect(b.ok(["op": "apply_look", "clip": "c3", "look": "less saturated"]).message.contains("(Sat 60%"))
        b.no(["op": "set_effect", "clip": "c3", "effect": "chimeraFX", "settings": ["look": "film grain"]], #"“Film Grain” is an effect: use add_effect {"clip": "c3", "effect": "Film Grain"}"#)
        b.no(["op": "set_effect", "clip": "c3", "effect": "chimeraFX", "settings": ["look": "more contrast"]], #"{"look":{"contrast":35}}"#, #"apply_look {"clip": "c3", "contrast": "+=35"}"#)
        // Over everything it is the same, but there is no look yet that could change.
        func over(_ w: String) throws -> (said: [String], effects: [Effect]) { let r = b.ok(["op": "add_adjustment", "at": 0, "duration": 1, "look": .string(w)]); return (r.warnings, try b.clip(r.clip).effects) }
        for (w, id) in ["film grain": "filmGrain", "vhs": "vhs", "strong vignette": "vignette"] { #expect(try over(w).effects.map(\.type) == [id], "\(w)") }
        let own = try over("more contrast")
        #expect(own.said == ["“more contrast” is no look, so “contrast” was set to 35."] && own.effects.map(\.type) == ["chimeraFX"], "\(own.said)")
    }

    /// All of the words count, whichever comes first: warm and moody is no blue night. What no look is gets none.
    @Test func aLookIsNeverTheOppositeOfAWord() throws {
        let b = try Bench.colors()
        for (words, name) in [("warm and moody", "Candle Room"), ("cold and dark", "Midnight Blue"), ("bright and cold", "Glacier"), ("cinematic cold blue", "Long Take"), ("film, cold", "North Light"), ("desaturated", "After the Rain"), ("muted earth tones", "Terracotta"),
                              ("warm vintage film", "Attic Reel"), ("evening", "Honey Hour"), ("spring", "Clear Morning"), ("soft, dreamy", "Cloud Nine"), ("soft and dreamy", "Cloud Nine"), ("orange teal", "Teal Punch")] {
            let r = b.ok(["op": "apply_look", "clip": "c1", "look": .string(words)])
            #expect(b.k("c1").effects.compactMap(Show.look) == [name], "\(words): \(r.all)")
        }
        for words in ["bright night", "desaturated and warm", "warm and contrasty"] { b.no(["op": "apply_look", "clip": "c2", "look": .string(words)], "There is no look called “\(words)”. There are: Clear Morning") }
        // What several words call an effect is that, and no look for one of them.
        for (clip, words, type) in [("c2", "silent film", "oldFilm"), ("c3", "90s camcorder", "camcorder"), ("c4", "old movie", "oldFilm")] {
            b.ok(["op": "apply_look", "clip": .string(clip), "look": .string(words)])
            #expect(b.k(clip).effects.map(\.type) == [type], "\(words)")
        }
        // “Spring” is one only where a look is asked for.
        b.ok(["op": "apply_motion", "clip": "c6", "motion": "spring"])
        #expect(b.k("c6").effects.isEmpty && b.k("c6").prop("scale").isAnimated)
        // The list has every look that clearly goes the other way.
        for l in LookStore.shared.all {
            let j = try JSON.parse(l.json), warmth = ChimeraFX.amount(of: "temperature", in: j), light = ChimeraFX.amount(of: "exposure", in: j)
            #expect(warmth > -6 || Words.isOpposite(l.name, ["warm"]), "\(l.name)")
            #expect(warmth < 7 || Words.isOpposite(l.name, ["cold"]), "\(l.name)")
            #expect(light >= 0 || Words.isOpposite(l.name, ["bright"]), "\(l.name)")
            #expect(light <= 0 || Words.isOpposite(l.name, ["dark"]), "\(l.name)")
        }
    }

    /// A clip has one look. Another one isn't meant by its name, “none” takes it off, and with a mask or for a part of the clip there is one more.
    @Test func whichLookIsMeant() throws {
        let b = try Bench.colors()
        b.ok(["op": "apply_look", "clip": "c1", "look": "Honey Hour"])
        let was = b.k("c1").effects, id = was[0].id
        b.no(["op": "set_effect", "clip": "c1", "effect": "Golden Reel", "settings": ["strength": 40]], "has the look “Honey Hour” (\(id)), not “Golden Reel”", "set_effect {\"clip\": \"c1\", \"effect\": \"\(id)\", \"settings\": {\"strength\": 40}}", #"apply_look {"clip": "c1", "look": "Golden Reel", "strength": 40}"#)
        b.no(["op": "remove_effect", "clip": "c1", "effect": "Golden Reel"], "not “Golden Reel”", "remove_effect {\"clip\": \"c1\", \"effect\": \"\(id)\"}")
        #expect(b.no(["op": "set_effect", "clip": "c1", "effect": "Golden Reel", "enabled": false], "To switch that off: set_effect {\"clip\": \"c1\", \"effect\": \"\(id)\", \"enabled\": false}").message.contains("apply_look") == false)
        #expect(b.k("c1").effects == was)
        #expect(b.ok(["op": "set_effect", "clip": "c1", "effect": "honey hour look", "settings": ["strength": 40]]).message.contains("strength 100% → 40%"))
        // “Warm” alone would be a color.
        #expect(b.ok(["op": "set_effect", "clip": "c1", "effect": "warm look", "settings": ["strength": 60]]).message.contains("strength 40% → 60%"))
        b.no(["op": "set_effect", "clip": "c1", "effect": "cold look", "settings": ["strength": 60]], "has the look “Honey Hour” (\(id)), not “North Light”")
        #expect(b.ok(["op": "set_effect", "clip": "c2", "effect": "Golden Reel", "settings": ["strength": 40]]).message.contains("has the look “Golden Reel” at 40%"))
        for j in [["op": "apply_look", "look": "none"], ["op": "apply_look", "look": "original colors"], ["op": "set_effect", "effect": "chimeraFX", "preset": "none"], ["op": "set_effect", "effect": "chimeraFX", "settings": ["look": "off"]]] as [[String: JSON]] {
            b.ok(["op": "apply_look", "clip": "c1", "look": "Honey Hour"])
            let j = JSON.object(j.merging(["clip": "c1"]) { $1 })
            let text = b.ok(j).message
            #expect(text.contains("“Honey Hour” (e") && text.hasSuffix(", ChimeraFX Look) removed.") && b.k("c1").effects.isEmpty, "\(text)")
            #expect(b.ok(j).message.hasPrefix("Nothing to take off: c1"))
        }
        // The name it was given stays with it.
        #expect(b.ok(["op": "add_effect", "clip": "c1", "effect": "chimeraFX", "preset": "cinematic", "called": "My grade"]).message.contains("called “My grade”"))
        b.ok(["op": "add_effect", "clip": "c1", "effect": "Hard Shadow", "called": "Darker"])
        #expect(b.k("c1").effects.map(\.name) == ["Darker"] && b.k("c1").effects.compactMap { Show.look($0) } == ["Hard Shadow"])
        let m = b.ok(["op": "add_mask", "clip": "c1", "shape": "circle"]).data["mask"]?.text ?? ""
        b.ok(["op": "apply_look", "clip": "c1", "look": "Silver", "mask": .string(m), "called": "Face"])
        #expect(b.k("c1").effects.map(\.name) == ["Darker", "Face"] && b.k("c1").effects.map(\.mask) == [nil, m])
        let r = b.ok(["op": "apply_look", "clip": "c2", "look": "Silver", "at": 2.5, "duration": 1]), k = b.k(r.clip)
        #expect(k.kind == .adjustment && k.start == 2.5 && k.duration == 1 && k.effects.compactMap { Show.look($0) } == ["Silver"] && r.warnings.contains { $0.contains("it is an adjustment clip over c2") }, "\(r.all)")
        b.no(["op": "apply_look", "clip": "all", "look": "Silver", "at": 1, "duration": 1], #"add_adjustment {"#, #""look": "Silver""#)
    }

    /// “Warm” is one setting of a tool, and the others that were set in it stay when it goes.
    @Test func whatIsOneSettingOfATool() throws {
        let b = try Bench.colors()
        func tool(_ c: String) -> [String: Prop]? { b.k(c).effects.first { $0.type == "colorAdjust" }?.params }
        b.ok(["op": "add_effect", "clip": "c1", "effect": "colorAdjust", "settings": ["exposure": 0.5, "saturation": 20, "contrast": 10]])
        b.ok(["op": "add_effect", "clip": "c2", "effect": "colorAdjust", "settings": ["temperature": 25, "contrast": 10]])
        let was = tool("c1"), id = b.k("c1").effects[0].id
        for w in ["warm", "warm look", "temperature", "darker"] { b.no(["op": "remove_effect", "clip": "c1", "effect": .string(w)], "with exposure 0.5, contrast 10% and saturation 20%. “\(w)” isn't set in it.", "remove_effect {\"clip\": \"c1\", \"effect\": \"\(id)\"}") }
        b.no(["op": "set_effect", "clip": "c1", "effect": "warm", "enabled": false], "“warm” isn't set in it. To switch all of it off: set_effect {\"clip\": \"c1\", \"effect\": \"\(id)\", \"enabled\": false}")
        #expect(b.ok(["op": "set_effect", "clip": "c1, c2", "effect": "warm", "enabled": false]).warnings.contains { $0.contains("switched off contrast 10% of c2") && $0.contains(#""settings": {"temperature": 0}"#) } && b.k("c1").effects[0].enabled)
        b.ok(["op": "remove_effect", "clip": "all", "effect": "warm"])
        #expect(tool("c1") == was && tool("c2")?.keys.sorted() == ["contrast"])
        let r = b.ok(["op": "remove_effect", "clip": "c1", "effect": "brightness"])
        #expect(r.message.contains("exposure 0.5 → 0") && r.warnings.contains { $0.contains("keeps Color Adjust (\(id)) with contrast 10% and saturation 20%") } && tool("c1")?.keys.sorted() == ["contrast", "saturation"], "\(r.all)")
        b.ok(["op": "remove_effect", "clip": "c1", "effect": .string("\(id).contrast")])
        #expect(tool("c1")?.keys.sorted() == ["saturation"])
        // The last one takes the tool with it, and so do all of them at once and its own name.
        b.ok(["op": "remove_effect", "clip": "all", "effect": ["saturation", "contrast"]])
        #expect(tool("c1") == nil && tool("c2") == nil)
        b.ok(["op": "add_effect", "clip": "c1", "effect": "colorAdjust", "called": "Warm", "settings": ["exposure": 0.5, "saturation": 20]])
        b.ok(["op": "remove_effect", "clip": "c1", "effect": "warm"])
        #expect(b.k("c1").effects.isEmpty)
    }

    /// Names with a color, a preset or a style in them.
    /// They flash in the light. The embers of a fire came instead.
    @Test func sparklesAreNoFire() throws {
        let b = try Bench.colors()
        for word in ["sparkles", "sparkle"] {
            let r = b.ok(["op": "add_generator", "generator": .string(word), "at": 0, "duration": 1])
            #expect(try b.clip(r.clip).effects.map(\.type) == ["bling"] && b.clip(r.clip).kind == .adjustment && r.warnings.contains { $0.contains("“Bling Sparkles” is an effect") }, "\(r.all)")
            b.ok(["op": "undo"])
        }
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "sparks", "at": 0, "duration": 1]).clip).effects.map(\.type) == ["sparks"])
    }

    @Test func namesSayMoreThanTheEffect() throws {
        let b = try Bench.colors()
        #expect(put("red neon", on: b)["color"] == .color(RGBA(1, 0, 0, 1)) && put("red neon", on: b)["coloring"] != nil)
        #expect(put("gold outline", on: b, is: "outline")["color"] == RGBA("gold").map { .color($0) })
        #expect(put("creepy fog", on: b, is: "haze").count > 1)
        #expect(put("earthquake", on: b, is: "shake").count > 1)
        for (n, id) in ["film": "filmTone", "cinematic": "filmTone", "80s": "broadcast80s", "retro": "vhs", "chrome": "liquidChrome", "echo": "motionEcho", "black and white": "blackWhite", "schwarz-weiß": "blackWhite", "noir et blanc": "blackWhite", "blanco y negro": "blackWhite", "dream": "softFocus", "y2k": "digicam"] { put(n, on: b, is: id) }
        #expect(put("warm", on: b, is: "colorAdjust") == ["temperature": .number(30)])
        #expect(put("cool", ["amount": 40], on: b, is: "colorAdjust") == ["temperature": .number(-40)])
        #expect(put("darken", on: b, is: "colorAdjust")["exposure"]?.number ?? 0 < 0)
        #expect(put("tint", ["color": "red", "amount": 50], on: b, is: "hueSaturation") == ["colorize": .bool(true), "color": .color(RGBA(1, 0, 0, 1)), "mix": .number(50)])
    }

    // MARK: Settings

    @Test func settingsByOtherNames() throws {
        let b = try Bench.colors()
        func same(_ effect: String, _ settings: JSON, _ want: [String: Value], _ at: SourceLocation = #_sourceLocation) {
            let got = put(effect, settings, on: b)
            for (k, v) in want { #expect(got[k].map { near($0, v) } ?? false, "\(effect) \(settings.string()): \(k) is \(got[k].map { "\($0)" } ?? "not set"), not \(v)", sourceLocation: at) }
            #expect(got.count == want.count, "\(effect) \(settings.string()) set \(got.keys.sorted())", sourceLocation: at)
        }
        let red = Value.color(RGBA(1, 0, 0, 1)), navy = Value.color(RGBA(0, 0, 128.0 / 255, 1))
        same("blur", ["amount": 10], ["radius": .number(10)])
        same("blur", ["size": 12], ["radius": .number(12)])
        same("blur", ["blur_radius": "12px"], ["radius": .number(12)])
        same("blur", ["radius": 9, "opacity": 50], ["radius": .number(9), "mix": .number(50)])
        same("glow", ["strength": 80, "color": "red"], ["amount": .number(80), "tint": red])
        same("glow", ["radius": 20, "size": 10], ["radius": .number(20)])
        same("drop shadow", ["color": "red", "blur": 20, "offset": 10, "opacity": 0.5], ["color": red, "soft": .number(20), "distance": .number(10), "opacity": .number(50)])
        same("drop shadow", ["x": 3, "y": 4, "shadow_blur": 6], ["distance": .number(5), "angle": .number(53), "soft": .number(6)])
        same("drop shadow", ["offset": [0, 10]], ["distance": .number(10), "angle": .number(90)])
        // No blur is no blur, and no color without one.
        same("drop shadow", ["blur": "none", "offset": "none"], ["soft": .number(0), "distance": .number(0)])
        same("drop shadow", ["color": "none"], ["color": .color(.clear)])
        same("drop shadow", ["softness": "soft"], ["soft": .number(48)])
        same("vignette", ["softness": "none"], ["soft": .number(0)])
        same("pixelate", ["block_size": 21], ["size": .number(21)])
        same("vignette", ["radius": 0.4, "darkness": 61], ["size": .number(40), "amount": .number(61)])
        same("chroma key", ["color": "green", "similarity": 0.3, "blend": 0.1], ["key": .color(RGBA("green") ?? .clear), "tolerance": .number(30), "softness": .number(10)])
        same("digital glitch", ["intensity": 81, "frequency": 3], ["amount": .number(81), "often": .number(3)])
        same("wave", ["amplitude": 31, "wavelength": 201], ["height": .number(31), "length": .number(201)])
        same("posterize", ["levels": 4], ["steps": .number(4)])
        same("lens flare", ["x": "80%", "y": "20%"], ["position": .point(Vec2(80, 20))])
        same("sepia", ["amount": 50], ["mix": .number(50)])
        same("duotone", ["colors": ["navy", "red"]], ["dark": navy, "light": red])
        same("duotone", ["shadows": "navy", "highlights": "red"], ["dark": navy, "light": red])
        same("duotone", ["color1": "navy", "color_b": "red"], ["dark": navy, "light": red])
        same("letterbox", ["ratio": 1.85], ["ratio": .text("185")])
        same("letterbox", ["aspect_ratio": "4:3"], ["ratio": .text("43")])
        same("hue", ["degrees": 90], ["hue": .number(90)])
        // What was read in another way than it was written is told, with the name to use the next time.
        let r = b.ok(["op": "add_effect", "clip": "c3", "effect": "glow", "settings": ["color": "red", "size": 10, "radius": 20, "wobble": 3]])
        #expect(r.all.contains("“color” is called “tint” here") && r.all.contains("no setting “size”") && r.all.contains("no setting “wobble”"), "\(r.all)")
    }

    /// Numbers as other tools count them.
    @Test func numbersOfOtherTools() throws {
        let b = try Bench.colors()
        func value(_ effect: String, _ settings: JSON, _ id: String) -> Double? { put(effect, settings, on: b)[id]?.number }
        func close(_ a: Double?, _ z: Double) -> Bool { a.map { abs($0 - z) < 0.011 } ?? false }
        // Brightness is in stops here.
        #expect(close(value("brightness", ["amount": 20], "exposure"), 0.4) && close(value("color adjust", ["brightness": 1.2], "exposure"), 0.26) && close(value("color adjust", ["brightness": 0.2], "exposure"), 0.4))
        #expect(close(value("color adjust", ["brightness": -30], "exposure"), -0.6) && close(value("color adjust", ["brightness": "120%"], "exposure"), 0.26) && close(value("exposure", ["amount": 0.5], "exposure"), 0.5))
        // Contrast and saturation are 0 when nothing changes, and 1 elsewhere.
        #expect(close(value("contrast", ["value": 1.2], "contrast"), 20) && close(value("contrast", ["amount": 20], "contrast"), 20) && close(value("color adjust", ["contrast": -20], "contrast"), -20))
        #expect(close(value("color adjust", ["saturation": 1.5], "saturation"), 50) && close(value("color adjust", ["saturation": 150], "saturation"), 150))
        // No saturation is gray. Among other settings it is one that stays as it is.
        #expect(close(value("color adjust", ["saturation": 0], "saturation"), -100) && value("color adjust", ["saturation": 0, "contrast": 10], "saturation") == nil)
        // Half of it is half of what is usual.
        let top = try #require(EffectRegistry.shared["gaussianBlur"]?.param("radius")?.slider?.upperBound)
        #expect(close(value("blur", ["strength": 0.5], "radius"), top / 2) && close(value("blur", ["radius": "50%"], "radius"), top / 2) && close(value("blur", ["radius": 0.5], "radius"), 0.5))
        // Words for how much: more or less than usual, or a part of the most where 0 is usual.
        #expect(value("glow", ["strength": "high"], "amount").map { $0 == 150 } == true && close(value("contrast", ["amount": "low"], "contrast"), 20) && b.ok(["op": "add_effect", "clip": "c3", "effect": "vignette", "amount": "medium"]).all.contains("“medium” was read as"))
        #expect(b.ok(["op": "set", "clip": "c6", "size": "large"]).all.contains("“large” was read as 48 px") && b.ok(["op": "set", "clip": "c1", "opacity": "low"]).all.contains("read as 60%"))
        // Where the strength is a length in seconds, 40 is a part of the most; a tunnel isn't stronger because it is faster.
        #expect(close(value("trails", ["strength": 40], "length"), 0.8) && close(value("tunnel", ["strength": 40], "mix"), 40) && close(value("digicam", ["strength": 50], "mix"), 50))
        #expect(close(value("sharpen", ["amount": 1.5], "amount"), 150) && close(value("sharpen", ["amount": 15], "amount"), 15))
        #expect(b.ok(["op": "add_effect", "clip": "c3", "effect": "brightness", "settings": ["amount": 20]]).all.contains("in stops"))
    }

    /// Low contrast is less than there was. A low twist is a little of it, and so is a low amount of an effect. “+10” is ten more than now, and Kelvin don't say which way it goes.
    @Test func lessAndMoreThanThereWas() throws {
        let b = try Bench.colors()
        func value(_ effect: String, _ settings: JSON, _ id: String) -> Double? { put(effect, settings, on: b)[id]?.number }
        for (id, word, v) in [("contrast", "low", -30), ("saturation", "very low", -60), ("saturation", "minimal", -60), ("temperature", "low", -30), ("exposure", "low", -0.9), ("contrast", "subtle", 20), ("contrast", "a little", 20), ("contrast", "little", -30), ("contrast", "soft", -30), ("temperature", "soft", 20), ("contrast", "very subtle", 10), ("contrast", "high", 70)] {
            #expect(value("colorAdjust", [id: .string(word)], id) == v, "\(id) \(word)")
        }
        #expect(value("colorAdjust", ["contrast": "normal", "tint": "low"], "contrast") == nil && value("motionTile", ["speed": "low"], "speed") == 40 && value("hueSaturation", ["brightness": "low"], "brightness") == -30 && value("lensDistortion", ["corners": "low"], "corners") == 20)
        #expect(b.ok(["op": "set", "clip": "c2", "contrast": "low"]).message.contains("contrast -30%") && b.ok(["op": "set", "clip": "c2", "saturation": "vivid"]).warnings.contains("“saturation” takes a number here, so “vivid” was ignored."))
        func now(_ v: String, _ id: String = "contrast") -> Double? { b.ok(["op": "set_effect", "clip": "c2", "effect": "colorAdjust", "settings": [id: .string(v)]]); return b.k("c2").effects.last?.params[id]?.value.number }
        #expect(now("30") == 30 && now("+10") == 40 && now("+2") == 42 && now("-10") == -10 && now("1", "exposure") == 1 && now("+0.5", "exposure") == 0.5 && now("+20%", "exposure") == 0.9)
        #expect(b.ok(["op": "set", "clip": "c2", "exposure": "+1"]).warnings == ["“colorAdjust.exposure”: “+1” was read as the value 1. For so much more than there was write “+=1”."])
        // “+=20” of what isn't there yet is 20, and what can't be read puts nothing on.
        for (v, x) in [(["brightness": "+=20"], 0.4), (["brightness": "+=20"], 0.8), (["brightness": "-=10"], 0.6)] as [(JSON, Double)] { b.ok(["op": "set", "clip": "c3", "set": v]); #expect(b.k("c3").effects.first?.params["exposure"]?.value.number.tidy == x) }
        b.ok(["op": "set", "clip": "c4", "set": ["saturation": "banana", "vignette": "-=10", "blur": "+=20"]])
        #expect(try b.clip("c4").effects.map(\.type) == ["gaussianBlur"] && b.clip("c4").effects.first?.params["radius"]?.value.number == 20)
        #expect(b.ok(["op": "set", "clip": "c2", "contrast": "+20"]).warnings == ["“colorAdjust.contrast”: “+20” was read as a change, -10% + 20% = 10%. To set it to 20% write “20%”."])
        b.ok(["op": "animate", "clip": "c2", "property": "contrast", "from": "+20", "to": "+40"])
        let moves = b.k("c2").effects.last?.params["contrast"]?.keys ?? []
        #expect(moves.map(\.v) == [.number(20), .number(40)])
        for v in [5600, "3200K"] as [JSON] { b.no(["op": "set_effect", "clip": "c2", "effect": "colorAdjust", "settings": ["temperature": v]], "isn't in Kelvin", "Warmer: \"temperature\": 30. Colder: \"temperature\": -30.") }
    }

    /// “More contrast” and “warmer” start from what there is, “warm” and “dark” are so much in themselves.
    @Test func moreContrastAndWarmer() throws {
        let b = try Bench.colors()
        func now(_ v: String, _ id: String = "contrast") -> Double? { b.ok(["op": "set", "clip": "c1", id: .string(v)]); return b.k("c1").effects.last?.params[id]?.value.number }
        #expect(now("more") == 35 && now("a bit less") == 17.5 && now("much more") == 87.5 && now("less", "saturation") == -35 && now("high", "saturation") == 70)
        #expect(now("warm", "temperature") == 30 && now("warmer", "temperature") == 65 && now("cold", "temperature") == -30 && now("dark", "exposure") == -0.6 && now("a bit brighter", "exposure") == -0.3)
        #expect(b.ok(["op": "set", "clip": "c1", "contrast": "less"]).warnings == ["“colorAdjust.contrast”: “less” was read as a change, 87.5% - 35% = 52.5%."])
        // A look counts in the same way.
        #expect(b.ok(["op": "apply_look", "clip": "c2", "temperature": "warm", "contrast": "more"]).message.contains("Contrast (+28%), Warm / Cool (Warmer 30)"))
        #expect(b.ok(["op": "apply_look", "clip": "c2", "temperature": "warmer"]).message.contains("Warm / Cool (Warmer 65)"))
        b.no(["op": "set_effect", "clip": "c1", "effect": "colorAdjust", "settings": ["tint": "more"]], "“colorAdjust.tint” is a number from -100 to 100%, not “more”")
    }

    /// “Dreamy glow” is a glow and one of its presets, however the two are put together. What the answers call an effect of a clip is that effect.
    @Test func aPresetBesideTheNameOfItsEffect() throws {
        let b = try Bench.colors(), voice = b.ok(["op": "add_clip", "media": .string(Material.voice.path), "lane": -1]).clip
        for (name, clip, has) in [("dreamy glow", "c1", "Glow “Dreamy”"), ("Glow “Dreamy”", "c2", "Glow “Dreamy”"), ("CRT: Arcade", "c3", "CRT Screen “Arcade”"), ("old photo vignette", "c3", "Vignette “Old Photo”"), ("sepia black and white", "c3", "Black & White “Sepia”"), ("hall reverb", voice, "Reverb “Hall”")] {
            let r = b.ok(["op": "add_effect", "clip": .string(clip), "effect": .string(name)])
            #expect(r.message.hasPrefix("Added \(has) (e"), "\(name): \(r.all)")
        }
        #expect(b.ok(["op": "apply_look", "clip": "c4", "look": "arcade crt"]).message.hasPrefix("Added CRT Screen “Arcade”"))
        // (There is a shadow with a preset “Hard”, but a look is really called that.)
        #expect(b.ok(["op": "add_effect", "clip": "c4", "effect": "hard shadow"]).message.contains("the look “Hard Shadow”"))
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "haunted fog"]).clip).effects.first?.params.isEmpty == false)
        b.ok(["op": "add_transition", "clip": "c2", "transition": "star iris"])
        #expect(b.k("c2").transitionIn?.params["shape"]?.value.text == "star")
        let e = b.k("c1").effects[0].id
        for (i, n) in ["Glow “Dreamy”", "Glow (\(e))", "\(e) Glow", "Glow “Dreamy” (\(e))", "dreamy glow"].enumerated() {
            b.ok(["op": "set_effect", "clip": "c1", "effect": .string(n), "settings": ["amount": .number(Double(50 + i))]])
            #expect(b.k("c1").effects[0].params["amount"]?.value.number == Double(50 + i), "\(n)")
        }
        // Another one isn't meant, and is no reason to take this one off.
        b.no(["op": "remove_effect", "clip": "c1", "effect": .string("Vignette (\(e))")], "has no effect “Vignette (\(e))”. It has: \(e) Glow")
        b.no(["op": "set_effect", "clip": "c1", "effect": "golden glow", "settings": ["amount": 20]], "has no effect “golden glow”. It has: \(e) Glow")
    }

    /// An amount before or after the name of an effect is one for that effect. What is really called like that stays what it is.
    @Test func howMuchOfWhat() throws {
        let b = try Bench.colors()
        for (name, type, id, v) in [("strong glow", "glow", "amount", 150), ("heavy film grain", "filmGrain", "amount", 81), ("a bit of blur", "gaussianBlur", "radius", 14), ("vignette (strong)", "vignette", "amount", 100), ("more contrast", "colorAdjust", "contrast", 35), ("less contrast", "colorAdjust", "contrast", -35),
                                    ("low saturation", "colorAdjust", "saturation", -30), ("a bit warmer", "colorAdjust", "temperature", 17.5), ("blur 20", "gaussianBlur", "radius", 20), ("glow 50%", "glow", "amount", 50), ("contrast +20", "colorAdjust", "contrast", 20),
                                    // (Other effects have presets that are called like these.)
                                    ("soft vignette", "vignette", "amount", 29), ("soft bloom", "bloom", "amount", 36), ("a little warmth", "colorAdjust", "temperature", 20), ("soft contrast", "colorAdjust", "contrast", -30), ("old television", "crt", "curve", nil)] {
            let r = b.ok(["op": "add_effect", "clip": "c1", "effect": .string(name), "called": .string(name)]), e = b.k("c1").effects.last
            #expect(e?.type == type && e?.params[id]?.value.number == v, "\(name): \(r.all)")
        }
        // Small is a size, the same in every frame, and strong colors are a lot of color.
        for (name, type, id, v) in [("small dots", "dotGrid", "size", 42), ("small halftone", "halftone", "size", 7.2), ("big pixels", "pixelate", "size", 42), ("strong colors", "colorAdjust", "saturation", 70), ("slow shutter", "longExposure", "time", nil), ("picture frame", "border", "width", nil), ("more film", "filmTone", "mix", nil), ("big vignette", "vignette", "amount", 100)] as [(String, String, String, Double?)] {
            let r = b.ok(["op": "add_effect", "clip": "c3", "effect": .string(name), "called": .string(name)]), e = b.k("c3").effects.last
            #expect(e?.type == type && e?.params[id]?.value.number == v, "\(name): \(r.all)")
        }
        #expect(b.ok(["op": "add_effect", "clip": "c4", "effect": "more cinematic"]).warnings.contains("“filmTone.mix” stays at 100%: that is the most."))
        for e in ["e1", "all"] { _ = b.run(["op": "remove_effect", "clip": "c3, c4", "effect": .string(e)]) }
        for (name, type) in [("light leak", "lightLeak"), ("soft focus", "softFocus"), ("low poly", "lowPoly"), ("super 8", "homeMovie")] {
            b.ok(["op": "add_effect", "clip": "c2", "effect": .string(name)])
            #expect(b.k("c2").effects.last?.type == type, "\(name)")
        }
        b.ok(["op": "add_effect", "clip": "c3", "effect": ["strong vignette", "vhs", "subtle"]])
        #expect(b.k("c3").effects.map(\.type) == ["vignette", "vhs"] && b.k("c3").effects.last?.params["wear"]?.value.number == 30)
        // There is none that could be less, and an opacity is no effect.
        b.no(["op": "add_effect", "clip": "c4", "effect": "less vignette"], "There is no effect “less vignette”")
        b.ok(["op": "add_effect", "clip": "c4", "effect": "lower opacity"])
        #expect(b.k("c4").effects.isEmpty && b.k("c4").prop("opacity").value.number == 67)
        let rain = b.ok(["op": "add_generator", "generator": "heavy rain"]).clip
        #expect(b.k(rain).effects.last?.type == "rain" && b.k(rain).effects.last?.params["amount"]?.value.number == 100)
        #expect(b.ok(["op": "add_effect", "clip": "c5", "effect": "strong vignette", "preset": "Tunnel Vision"]).warnings == ["“strong” in “strong vignette” was left out, as “preset” is “Tunnel Vision”."])
        // It is the same for every command that takes an effect. “Glow 2” is rather the second one than 2%.
        let over = b.ok(["op": "add_adjustment", "effect": "strong vignette, a bit warmer"]).clip, text = b.ok(["op": "add_text", "text": "Hi", "effect": "glow 50%"]).clip
        #expect(b.k(over).effects.map { $0.params["amount"]?.value.number ?? $0.params["temperature"]?.value.number } == [100, 17.5] && b.k(text).effects.last?.params["amount"]?.value.number == 50)
        #expect(b.k(b.ok(["op": "add_adjustment", "look": "subtle cinematic"]).clip).effects.last?.params["strength"]?.value.number == 60)
        b.no(["op": "add_effect", "clip": "c5", "effect": "glow 2"], "There is no effect “glow 2”. Did you mean “Glow”?")
    }

    /// “Subtle” beside the name of a look is how much of it, and so is “50%”. Other words say what it is like.
    @Test func howMuchOfALook() throws {
        let b = try Bench.colors()
        for (look, name, v) in [("subtle cinematic", "Golden Reel", 60), ("Golden Reel 50%", "Golden Reel", 50), ("a touch of sepia", "Tea Stain", 60), ("golden reel (subtle)", "Golden Reel", 60), ("strong teal and orange", "Teal Punch", 100), ("soft pastel tones", "Cloud Nine", 100), ("high contrast black and white", "Silver", 100), ("portra 400", "Soft Negative", 100)] {
            let r = b.ok(["op": "apply_look", "clip": "c1", "look": .string(look)]), e = b.k("c1").effects.last
            #expect(e.flatMap(Show.look) == name && e?.params["strength"]?.value.number ?? 100 == Double(v), "\(look): \(r.all)")
        }
        #expect(b.ok(["op": "apply_look", "clip": "c1", "strength": "low"]).warnings.contains("“strength”: “low” was read as 60%."))
        #expect(b.ok(["op": "apply_look", "clip": "c1", "look": "subtle cinematic", "strength": 30]).message.contains("“Golden Reel” at 30%"))
        #expect(b.ok(["op": "add_effect", "clip": "c2", "effect": "subtle cinematic look"]).message.contains("“Golden Reel” at 60%"))
        // An effect stays one, and the opposite is never put on.
        b.ok(["op": "apply_look", "clip": "c3", "look": "heavy film grain"])
        #expect(b.k("c3").effects.map(\.type) == ["filmGrain"] && b.k("c3").effects.last?.params["amount"]?.value.number == 81)
        #expect(b.ok(["op": "apply_look", "clip": "c3", "look": "less vivid"]).message.contains("a grade from your values: Saturation (Sat 80%)"))
    }

    /// One word that fits anything says nothing beside others, and neither do letters inside another word.
    @Test func oneCommonWordIsNoEvidence() throws {
        let b = try Bench.colors()
        for w in ["new", "day", "hard", "modern", "small", "simple", "soft", "bold", "night to day", "cinematic zoom", "soft edges"] { b.no(["op": "add_effect", "clip": "c1", "effect": .string(w)], "There is no effect “\(w)”") }
        #expect(b.k("c1").effects.isEmpty)
        func look(_ w: String, _ op: String = "add_effect", _ arg: String = "effect") -> String? { b.ok(["op": .string(op), "clip": "c2", arg: .string(w)]); return b.k("c2").effects.last.flatMap(Show.look) }
        #expect(look("dark and moody") == "Midnight Blue" && look("more vivid") == "Carnival" && look("instagram filter") == "Clear Morning" && look("night to day", "apply_look", "look") == "Daylight Studio" && look("cinematic teal and orange", "apply_look", "look") == "Teal Punch")
        for (w, type, name) in [("cinematic teal and orange", "tealOrange", "Teal & Orange"), ("retro vhs tape effect", "vhs", "VHS Tape")] {
            #expect(b.ok(["op": "add_effect", "clip": "c3", "effect": .string(w)]).warnings.contains("“\(w)” has “\(name)” in it, so that was taken.") && b.k("c3").effects.last?.type == type, "\(w)")
        }
        b.no(["op": "add_effect", "clip": "c3", "effect": "remove film grain"], "There is no effect “remove film grain”")
        #expect(b.ok(["op": "add_effect", "clip": "c4", "effect": "trippy look"]).message.contains("“Acid Garden”"))
        // A search looks for the thing and not for how much of it, and a whole name in it goes first.
        #expect(!b.ok(["op": "list_effects", "query": "a bit warmer"]).message.contains("bitCrush") && b.ok(["op": "list_effects", "query": "high contrast black and white"]).message.hasPrefix("Effects (add_effect with \"effect\"):\n  blackWhite: "))
        // A picture is flipped by its clip, and who finds nothing sees all names.
        b.no(["op": "add_effect", "clip": "c4", "effect": "flip"], #"set {"clip": "c4", "flip": "horizontal"}"#, #"add_transition {"transition": "Flip", "clip": "c4"}"#)
        b.no(["op": "add_effect", "clip": "c4", "effect": "blorp"], "Look for others: list_effects {}.")
    }

    /// The values of a look go from -100 to 100, and 0 changes nothing. What is counted in another way is read so or refused, and what goes too far is told.
    @Test func valuesOfALook() throws {
        let b = try Bench.colors()
        func look(_ values: JSON, _ says: String, _ note: String...) {
            b.ok(["op": "remove_effect", "clip": "c1", "effect": "all"])
            let r = b.ok(.object((values.object ?? [:]).merging(["op": "apply_look", "clip": "c1"]) { $1 }))
            #expect(r.message.contains(says) && note.allSatisfy(r.warnings.contains), "\(values.string()): \(r.all)")
        }
        look(["contrast": 1.2, "saturation": 1.3], "Contrast (+16%), Saturation (Sat 130%)", "“contrast” counts from 0, where nothing changes: 1.2 was read as 20.", "“saturation” counts from 0, where nothing changes: 1.3 was read as 30.")
        look(["contrast": "110%", "saturation": 80], "Contrast (+8%), Saturation (Sat 180%)", "“contrast” counts from 0, where nothing changes: 110% was read as 10.")
        look(["brightness": 200], "Exposure (+1.00 stops)")
        // A brightness of 1.2 is a fifth more, an exposure of 1.2 is in stops.
        look(["brightness": 1.2], "Exposure (+0.26 stops)", "“exposure” counts from 0, where nothing changes: 1.2x was read as 13.2.")
        look(["exposure": 1.2], "Exposure (+1.20 stops)", "“exposure” 1.2 was read as stops: 60, where 50 is one stop.")
        look(["contrast": "low", "grain": "strong", "vignette": "none"], "Contrast (-24%), Film Grain (70%", "“contrast”: “low” was read as -30%.")
        look(["glow": 150, "temperature": 400], "Warm / Cool (Warmer 100)", "“glow” goes from 0 to 100, so 150 became 100.", "“temperature” goes from -100 to 100, so 400 became 100.")
        for v in [5600, 3200, "6500K"] as [JSON] { b.no(["op": "apply_look", "clip": "c1", "temperature": v], "isn't in Kelvin", #""clip": "c1", "temperature": 30}"#, #""clip": "c1", "temperature": -30}"#) }
        // “+10” is ten more than the look has.
        b.ok(["op": "apply_look", "clip": "c2", "look": "Honey Hour"])
        #expect(b.ok(["op": "apply_look", "clip": "c2", "temperature": "+10"]).all.contains("(Warmer 32") && b.ok(["op": "apply_look", "clip": "c3", "look": "Honey Hour", "temperature": "+10"]).all.contains("“temperature”: “+10” was read as a change, 22 + 10 = 32. To set it to 10 write 10."))
        #expect(b.ok(["op": "apply_look", "clip": "c2", "temperature": 10]).message.contains("(Warmer 10"))
    }

    /// A color for something that isn't there shows nothing: it is turned on with it.
    @Test func whatASettingNeedsIsTurnedOn() throws {
        let b = try Bench.colors()
        #expect(put("neon edges", ["color": "red"], on: b)["coloring"] != nil)
        #expect(put("halftone", ["color": "red"], on: b)["inks"] != nil)
        b.ok(["op": "add_transition", "clip": "c2", "transition": "wipe", "color": "red"])
        #expect(b.k("c2").transitionIn?.params["line"]?.value.number ?? 0 > 0)
        // For an effect that is there already, too.
        b.ok(["op": "add_effect", "clip": "c4", "effect": "neon edges"])
        #expect(b.ok(["op": "set_effect", "clip": "c4", "effect": "neon edges", "settings": ["color": "blue"]]).message.contains("coloring"))
        #expect(b.k("c4").effects.first?.params["coloring"] != nil)
        // But not against what was asked for.
        let r = b.ok(["op": "add_effect", "clip": "c5", "effect": "neon edges", "settings": ["color": "blue", "coloring": "picture"]])
        #expect(b.k("c5").effects.first?.params["coloring"] == nil && r.all.contains("only shows with"), "\(r.all)")
    }

    @Test func picturesMadeOfColors() throws {
        let b = try Bench.colors()
        func gradient(_ more: JSON) -> [String: Value] {
            let k = b.k(b.ok(.object((more.object ?? [:]).merging(["op": "add_generator", "generator": "gradient"]) { a, _ in a })).clip)
            return k.effects.first?.params.mapValues(\.value) ?? [:]
        }
        let two: [String: Value] = ["color1": .color(RGBA(1, 0, 0, 1)), "color2": .color(RGBA(0, 0, 1, 1)), "count": .text("2")]
        for j in [["colors": ["red", "blue"]], ["colors": "red, blue"], ["settings": ["colors": ["red", "blue"]]], ["color1": "red", "color2": "blue"], ["start_color": "red", "end_color": "blue"], ["from": "red", "to": "blue"],
                  ["colors": [["color": "red", "position": 0], ["color": "blue", "position": 1]]]] as [JSON] {
            #expect(gradient(j) == two, "\(j.string()): \(gradient(j))")
        }
        #expect(gradient(["colors": ["red", "blue", "gold", "white"]])["count"] == .text("4"))
        #expect(gradient(["colors": ["red", "blue"], "count": 3])["count"] != .text("2"))
        // "from" and "to" stay times when they are times, and what any clip has goes to the clip.
        let k = b.k(b.ok(["op": "add_generator", "generator": "stars", "from": 1, "to": 3, "opacity": 60, "name": "Sky", "background_color": "navy", "count": 40]).clip)
        #expect(k.start == 1 && k.duration == 2 && k.name == "Sky" && k.props["opacity"]?.value == .number(60) && k.props["color"]?.value == .color(.clear))
        #expect(k.effects.first?.params["background"]?.value == .color(RGBA(0, 0, 128.0 / 255, 1)) && k.effects.first?.params["amount"]?.value == .number(40))
        #expect(b.k(b.ok(["op": "add_generator", "name": "Sky", "type": "stars"]).clip).name == "Sky")
        let t = b.k(b.ok(["op": "add_text", "text": "Rome", "from": "0:01", "to": "0:03.5"]).clip), s = b.k(b.ok(["op": "add_shape", "shape": "circle", "from": 1, "to": 2]).clip)
        #expect(t.start == 1 && t.end == 3.5 && s.start == 1 && s.end == 2)
    }

    // MARK: Outlines and boxes

    @Test func outlinesAndBoxesCanBeSeen() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c6", "set": ["strokeColor": "red"]])
        #expect(b.k("c6").prop("strokeWidth").value.number > 0 && b.k("c6").prop("strokeColor").value == .color(RGBA(1, 0, 0, 1)))
        // Who says how wide it is, or takes it away, is right.
        b.ok(["op": "set", "clip": "c6", "set": ["strokeColor": "red", "strokeWidth": 0]])
        #expect(b.k("c6").prop("strokeWidth").value.number == 0)
        b.ok(["op": "set", "clip": "c6", "set": ["stroke": ["color": "blue", "width": 5]]])
        #expect(b.k("c6").prop("strokeWidth").value.number == 5 && b.k("c6").prop("strokeColor").value == .color(RGBA(0, 0, 1, 1)))
        let r = b.ok(["op": "set", "clip": "c6", "set": ["background": ["color": "black", "opacity": 0.5, "padding": 20, "radius": 10, "blur": 3]]])
        #expect(abs(b.k("c6").prop("boxColor").value.color.a - 0.5) < 0.01 && b.k("c6").prop("boxPadding").value.number == 20 && b.k("c6").prop("boxRound").value.number == 10 && r.all.contains("no “blur”"), "\(r.all)")
        b.ok(["op": "set", "clip": "c6", "set": ["box": false]])
        #expect(b.k("c6").prop("boxColor").value.color.a == 0)
        #expect(b.ok(["op": "set", "clip": "c6", "set": ["boxPadding": 30]]).all.contains("no box behind its text yet"))
        let t = b.k(b.ok(["op": "add_text", "text": "Rome", "outline": "red", "shadow": ["x": 0, "y": 8, "blur": 12, "color": "navy"]]).clip), s = t.effects.first
        #expect(t.prop("strokeWidth").value.number > 0 && s?.type == "dropShadow" && s?.params["distance"]?.value == .number(8) && s?.params["angle"]?.value == .number(90) && s?.params["soft"]?.value == .number(12))
        #expect(b.k(b.ok(["op": "add_shape", "shape": "circle", "stroke": "red"]).clip).prop("strokeWidth").value.number > 0)
    }

    @Test func shortcutsCountLikeTheirEffects() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c1", "set": ["brightness": 1.2, "blur": 10]])
        #expect(b.k("c1").effects.map(\.type).sorted() == ["colorAdjust", "gaussianBlur"])
        // The second time it is the same effect that changes.
        b.ok(["op": "set", "clip": "c1", "set": ["brightness": -40, "blur": 4]])
        let all = Dictionary(b.k("c1").effects.map { ($0.type, $0.params) }) { a, _ in a }
        #expect(b.k("c1").effects.count == 2 && all["colorAdjust"]?["exposure"]?.value == .number(-0.8) && all["gaussianBlur"]?["radius"]?.value == .number(4), "\(all)")
    }

    /// One word for clips of all kinds is one effect: that of the pictures, if there are any.
    @Test func oneNameForPicturesAndSounds() throws {
        let b = try Bench.colors()
        let m = b.ok(["op": "add_clip", "media": .string(Material.song.path), "at": 0]).clip
        let r = b.ok(["op": "add_effect", "clip": "all", "effect": "vhs"])
        #expect(b.k(m).effects.isEmpty && b.k("c1").effects.first?.type == "vhs" && r.warnings.isEmpty, "\(r.all)")
        b.ok(["op": "add_effect", "clip": .list(["c2", m]), "effect": "echo"])
        #expect(b.k("c2").effects.last?.type == "motionEcho" && b.k(m).effects.isEmpty)
        b.ok(["op": "add_effect", "clip": .string(m), "effect": "echo"])
        #expect(b.k(m).effects.map(\.type) == ["echo"])
        // On sound alone the word is a sound, here a preset of one; what sounds have nothing like is refused.
        b.ok(["op": "add_effect", "clip": .string(m), "effect": "vhs"])
        #expect(b.k(m).effects.map(\.type) == ["echo", "tapeWobble"])
        b.no(["op": "add_effect", "clip": .string(m), "effect": "gaussian blur"], "changes pictures")
        #expect(b.ok(["op": "add_effect", "clip": .string(m), "effect": "distorted"]).warnings == ["There is no effect called “distorted”, so “Distortion” was taken."])
        let n = b.no(["op": "add_effect", "clip": .string(m), "effect": "loud"], "no sound effect “loud”", "compressor").message
        #expect(EffectRegistry.shared.all.allSatisfy { $0.kind == .audio || !n.contains($0.id) }, "\(n)")
        b.no(["op": "add_effect", "clip": .string(m), "effect": "sped up"], #""clip": "\#(m)", "set": {"speed": 1.25}}"#)
    }

    // MARK: Effects that wait or change nothing

    /// Whoever adds one of these and sees no difference has to be told why.
    @Test func effectsThatChangeNothingYetSaySo() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_text", "text": "Rome", "at": 2, "duration": 2, "color": "gold"])
        func frame() -> Data? { b.ok(["op": "render_frame", "at": 3, "size": 240, "format": "png"]).picture }
        let plain = try #require(frame())
        for id in Effects.idle.sorted() where EffectRegistry.shared[id]?.kind == .filter {
            let e = b.ok(["op": "add_effect", "clip": "c2", "effect": .string(id)])
            #expect(e.all.contains("changes nothing until"), "\(e.all)")
            #expect(frame() == plain, "\(id) changes the picture")
            b.ok(["op": "remove_effect", "clip": "c2", "effect": .string(id)])
        }
        #expect(!b.ok(["op": "add_effect", "clip": "c2", "effect": "contrast", "settings": ["amount": 20]]).all.contains("changes nothing"))
        #expect(frame() != plain)
        // A shadow falls outside, and a picture that fills the frame has no outside there. Around a text it can be seen.
        #expect(b.ok(["op": "add_effect", "clip": "c3", "effect": "drop shadow"]).all.contains("fills the frame"))
        #expect(!b.ok(["op": "add_effect", "clip": "c6", "effect": "drop shadow"]).all.contains("fills the frame"))
    }

    @Test func effectsThatWaitForSoundSaySo() throws {
        let b = try Bench.colors(), music: JSON = ["op": "add_clip", "media": .string(Material.song.path), "lane": -1, "at": 0]
        let bars: JSON = ["op": "add_generator", "generator": "audio bars", "at": 0, "duration": 2]
        let r = b.ok(bars)
        #expect(r.all.contains("add_clip"), "\(r.all)")
        #expect(b.ok(["op": "check"]).all.contains("Audio Bars"))
        #expect(b.ok(["op": "describe_effect", "effect": "audio bars"]).message.contains("needs: "))
        // A copy is no news.
        #expect(!b.ok(["op": "duplicate", "clip": .string(r.clip)]).all.contains("nothing can be heard"))
        // In a batch the music may still come.
        let two = try Bench.colors()
        #expect(!two.ok(["op": "batch", "ops": [bars, music]]).all.contains("nothing can be heard"))
        let one = try Bench.colors()
        #expect(one.ok(["op": "batch", "ops": [bars, ["op": "add_text", "text": "Rome"]]]).all.contains("nothing can be heard"))
    }

    // MARK: -

    /// The settings an effect ends up with, which is of the type `id` if one is given. It is taken off again.
    @discardableResult private func put(_ effect: String, _ settings: JSON = [:], on b: Bench, is id: String? = nil, _ at: SourceLocation = #_sourceLocation) -> [String: Value] {
        b.ok(["op": "add_effect", "clip": "c1", "effect": .string(effect), "settings": settings], at)
        let e = b.k("c1").effects.last
        if let id { #expect(e?.type == id, "“\(effect)” leads to \(e?.type ?? "nothing")", sourceLocation: at) }
        b.ok(["op": "remove_effect", "clip": "c1", "effect": .string(e?.id ?? "?")], at)
        return e?.params.mapValues(\.value) ?? [:]
    }

    private func near(_ a: Value, _ z: Value) -> Bool {
        switch (a, z) {
        case (.number(let x), .number(let y)): return abs(x - y) < 0.01
        case (.color(let x), .color(let y)): return abs(x.r - y.r) + abs(x.g - y.g) + abs(x.b - y.b) + abs(x.a - y.a) < 0.01
        default: return a == z
        }
    }
}
