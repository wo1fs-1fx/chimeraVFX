import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXRender

/// What an answer has to say. Every failed job of small models was read call by call: which words sent them somewhere else, what was taken for done, and
/// what nobody had told them. The comments say what had happened.
@Lane3 struct AnswerTests {
    // MARK: How something moves

    /// “scale 100% → 120%” was the answer to a new size and to a zoom alike, so a size was reported as a zoom.
    @Test func aSizeIsNoZoom() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "set", "clip": "c2", "set": ["scale": 120]]).message == "c2 “Solid”: scale is 120% now, all the time (it was 100%).")
        let zoom = b.ok(["op": "animate", "clip": "c3", "property": "scale", "from": 100, "to": 120]).message
        #expect(zoom.contains("scale 100% → 120% over its whole length (0:00.00–0:02.00 of the clip, 0:04.00–0:06.00 of the video), easy ease"), "\(zoom)")
        // Where something is, is no movement in anybody's eyes.
        #expect(b.ok(["op": "set", "clip": "c6", "set": ["x": 100]]).message.contains("position.x 0 px → 100 px"))
    }

    /// Opacity 100 → 120 for "get bigger slowly": the note told why nothing moves, and the next try went from 80 to 120.
    @Test func whatGetsBiggerIsTheScale() throws {
        let b = try Bench.colors()
        let scale = #"What gets bigger is “scale”: animate {"clip": "c2", "property": "scale", "from": 100, "to": 120}"#
        b.no(["op": "animate", "clip": "c2", "property": "opacity", "from": 100, "to": 120], "Nothing was changed: opacity ends at 100%", scale)
        #expect(b.ok(["op": "animate", "clip": "c2", "property": "opacity", "from": 80, "to": 120]).warnings.contains { $0.contains(scale) })
        #expect(!b.ok(["op": "animate", "clip": "c2", "property": "opacity", "from": 100, "to": 0]).all.contains("bigger"))
    }

    /// The length of the video as the end of a movement in a shorter clip: it stopped at 112.7 %.
    @Test func aMovementEndsWithItsClip() throws {
        let b = try Bench.colors(), r = b.ok(["op": "animate", "clip": "c3", "property": "scale", "from": 100, "to": 120, "end": "0:10.00"])
        #expect(try b.clip("c3").prop("scale").keys.map(\.t) == [0, 2] && r.warnings.contains { $0.contains("The video is 10 s long, but c3 only 2 s, so the movement ends with the clip.") }, "\(r.all)")
    }

    /// "fade" is the start of a clip, and most of those who sent it wanted the end. By any way it takes the other one is named.
    @Test func whichEndAFadeIsAt() throws {
        let other = #"undo, then apply_motion {"clip": "c6", "motion": "fade out"}"#
        for (op, name) in [("apply_motion", "motion"), ("add_effect", "effect"), ("set_effect", "effect")] {
            let b = try Bench.colors(), r = b.ok(["op": .string(op), "clip": "c6", name: "fade"])
            #expect(r.message.contains("arrives with Fade In") && r.all.contains(other), "\(op): \(r.all)")
            #expect(try b.clip("c6").prop("opacity").keys.map(\.v) == [.number(0), .number(100)])
        }
        // Said beside it, it is the end.
        for s: JSON in [["direction": "out"], ["out": true], ["type": "fade_out"]] {
            let b = try Bench.colors(), r = b.ok(["op": "add_effect", "clip": "c6", "effect": "fade", "settings": s])
            #expect(try b.clip("c6").prop("opacity").keys.map(\.v) == [.number(100), .number(0)] && !r.all.contains("undo"), "\(s.string()): \(r.all)")
        }
        // Nothing moves, and nothing is changed: a fade of no length is none.
        let b = try Bench.colors()
        #expect(b.ok(["op": "set", "clip": "c6", "set": ["fadeOut": 0]]).message.hasPrefix("Nothing to change"))
    }

    // MARK: Effects and looks

    /// Nine of nine that wanted a tape with strong errors sent them as the name of a preset, and got one as it comes.
    @Test func wordsInPlaceOfAPreset() throws {
        let b = try Bench.colors()
        let strong = b.ok(["op": "add_effect", "clip": "c1", "effect": "vhs", "preset": "strong tracking errors"])
        #expect(try b.clip("c1").effects[0].params["tracking"]?.value.number ?? 0 > 60 && strong.warnings.contains { $0.contains("is no preset of VHS Tape, so it was read as tracking ") }, "\(strong.all)")
        let gray = b.ok(["op": "add_effect", "clip": "c2", "effect": "vhs", "preset": "black_white"])
        #expect(try b.clip("c2").effects[0].params["saturation"]?.value.number == 0 && gray.warnings.contains { $0.contains(#"undo, then add_effect {"clip": "c2", "effect": "blackWhite"}"#) }, "\(gray.all)")
        // Only one color of the picture is gray then.
        let one = b.ok(["op": "add_effect", "clip": "c4", "effect": "selectiveColor", "preset": "black and white"])
        #expect(one.warnings.contains { $0.contains("only the color it is set to turns gray") } && !one.all.contains("it has no colors"), "\(one.all)")
        // In a batch “undo” would take back all of it.
        let inside = b.ok(["op": "batch", "commands": [["op": "set", "clip": "c2", "opacity": 90], ["op": "add_effect", "clip": "c2", "effect": "vhs", "preset": "black_white"]]])
        #expect(inside.all.contains("so its “saturation” is") && !inside.all.contains("undo, then"), "\(inside.all)")
        // One telling word of its name is enough, when it isn't in another.
        b.ok(["op": "add_effect", "clip": "c3", "effect": "vhs", "preset": "tracking"])
        #expect(try (b.clip("c3").effects[0].params["tracking"]?.value.number ?? 0) > 50)
        // “More” and “less” are meant from what it has: after 5% “less noise” had been 14%. “Not too much” is less than usual, and every value counts.
        let few = b.ok(["op": "add_effect", "clip": "c5", "effect": "vhs", "preset": "noise 80%, tracking 90"]), first = try b.clip("c5").effects[0].params
        #expect(first["noise"]?.value == .number(80) && first["tracking"]?.value == .number(90) && few.warnings.contains { $0.contains("so it was read as noise 80% and tracking 90%.") }, "\(few.all)")
        for (words, noise) in [("less noise", 32.0), ("half the noise", 16), ("not too much noise", 16)] {
            b.ok(["op": "set_effect", "clip": "c5", "effect": "vhs", "preset": .string(words)])
            #expect(try b.clip("c5").effects[0].params["noise"]?.value == .number(noise), "\(words)")
        }
        // “Not too strong” is about what was named without a word for how much, or else about all of it.
        for (words, set, left) in [("noise, but not too strong", ["noise": 16.0], ""), ("large radius, not too strong", ["radius": 66, "amount": 40], ""), ("large radius, low flurb", ["radius": 66], "“low flurb” was left out.")] as [(String, [String: Double], String)] {
            let r = b.ok(["op": "add_effect", "clip": "c6", "effect": .string(set["noise"] == nil ? "glow" : "vhs"), "preset": .string(words), "called": .string(words)]), e = try b.clip("c6").effects.last
            #expect(e?.params.mapValues(\.value.number) == set && r.all.contains(left.isEmpty ? "so it was read as" : left), "\(words): \(r.all)")
        }
        b.ok(["op": "set_effect", "clip": "c5", "effect": "vhs", "settings": ["tracking": 100]])
        #expect(b.ok(["op": "set_effect", "clip": "c5", "effect": "vhs", "preset": "more tracking errors"]).message.hasPrefix("Nothing to change"))
        // What fits nothing is said, with all there are.
        let odd = b.ok(["op": "add_effect", "clip": "c4", "effect": "vhs", "preset": "Blue Moon"])
        #expect(odd.warnings.contains { $0.contains("so none is on. It has: ") && $0.contains("Tracking Trouble") }, "\(odd.all)")
    }

    /// How much of it is about its main setting, and for one that is there it is more or less than now.
    @Test func wordsForHowMuch() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_effect", "clip": "c1", "effect": "glow", "preset": "just a little"])
        func now(_ s: String) throws -> Double { try b.clip("c1").effects[0].params[s]?.value.number ?? 100 }
        #expect(try now("amount") == 60)
        for (word, amount) in [("stronger", 90), ("a bit less", 72), ("very strong", 180), ("much weaker", 90), ("more subtle", 60)] as [(String, Double)] {
            let r = b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "preset": .string(word)]), got = try now("amount")
            #expect(got == amount && r.warnings.contains { $0.contains("“\(word)”") && $0.contains("was read as") }, "\(word): \(got), \(r.all)")
        }
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "settings": ["amount": "stronger"]])
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "preset": "large radius"])
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "preset": "purple"])
        #expect(try now("amount") == 90 && now("radius") == 66 && b.clip("c1").effects[0].params["tint"]?.value.color == Read.color("purple"))
        b.no(["op": "set_effect", "clip": "c1", "effect": "glow", "preset": "Blue Moon"], "Presets: ")
    }

    /// Small dots are not “Giant Dots”: one word of a name, or some letters in it, are not enough. And what somebody has set gives way only to a preset that is named.
    @Test func presetsThatOnlySoundAlike() throws {
        let b = try Bench.colors()
        for (e, w) in [("digitalGlitch", "thick lines"), ("filmGrain", "large gauge"), ("pixelate", "dots on white"), ("colorAdjust", "warm morning"), ("glow", "neon green"), ("vhs", "dirty playback"), ("blackWhite", "old"), ("vignette", "hot"), ("findEdges", "rain")] {
            let r = b.ok(["op": "add_effect", "clip": "c1", "effect": .string(e), "preset": .string(w)])
            #expect(try b.clip("c1").effects.last?.params == [:] && r.warnings.contains { $0.contains("“\(w)”, so none is on. It has: ") }, "\(e) \(w): \(r.all)")
        }
        let wipe = b.ok(["op": "add_transition", "clip": "c2", "transition": "wipe", "preset": "black line"])
        #expect(b.k("c2").transitionIn?.params == [:] && wipe.all.contains("To put the first one on: add_transition {") && wipe.all.contains(#""preset": "Hard Diagonal"}"#), "\(wipe.all)")
        let snow = b.ok(["op": "add_generator", "generator": "snow", "preset": "small flakes"])
        #expect(b.k(snow.clip).effects[0].params == [:] && snow.all.contains(#"set_effect {"clip": "\#(snow.clip)", "effect": "snow", "preset": "Quiet Night"}"#), "\(snow.all)")
        b.ok(["op": "add_effect", "clip": "c3", "effect": "halftone", "settings": ["size": 12, "ink": "red"]])
        let had = try b.clip("c3").effects
        b.no(["op": "set_effect", "clip": "c3", "effect": "halftone", "preset": "small lines"], "Presets: Comic")
        b.no(["op": "set_effect", "clip": "c3", "effect": "halftone", "preset": "dots"], #"set_effect {"clip": "c3", "effect": "\#(had[0].id)", "preset": "Giant Dots"}"#)
        b.ok(["op": "set_effect", "clip": "c3", "effect": "halftone", "preset": "Halftone"])
        #expect(try b.clip("c3").effects == had)
        // Dots are what it is made of, so they can be small, and the rest stays as it was.
        b.ok(["op": "set_effect", "clip": "c3", "effect": "halftone", "preset": "small dots"])
        #expect(try b.clip("c3").effects[0].params == had[0].params.merging(["size": Prop(.number(7.2))]) { $1 })
        b.ok(["op": "add_effect", "clip": "c5", "effect": "controls", "settings": ["slider": 40]])
        #expect(try b.ok(["op": "set_effect", "clip": "c5", "effect": "controls", "preset": "smooth"]).all.contains("has no presets") && !b.clip("c5").effects[0].params.isEmpty)
        // Faded colors are no fade.
        #expect(!b.ok(["op": "add_effect", "clip": "c4", "effect": "vhs", "preset": "faded colors"]).all.contains("fade to black") && b.ok(["op": "add_effect", "clip": "c4", "effect": "glow", "preset": "fade out"]).all.contains("fade to black"))
    }

    /// “In a few words how it should be”, as the definition puts it.
    @Test func howMuchInPlaceOfAPreset() throws {
        let b = try Bench.colors()
        for (e, w, id, v) in [("glow", "strong", "amount", 150), ("glow", "strong glow", "amount", 150), ("glow", "subtle", "amount", 60), ("filmGrain", "heavy grain", "amount", 81), ("vignette", "light", "amount", 43), ("gaussianBlur", "light blur", "radius", 8),
                              ("gaussianBlur", "radius 20", "radius", 20), ("kaleidoscope", "8 segments", "segments", 8), ("vhs", "no colors", "saturation", 0),
                              ("vhs", "strong colors", "saturation", 173), ("vhs", "soft colors", "saturation", 69), ("colorAdjust", "strong colors", "saturation", 70), ("halftone", "small dots", "size", 7.2), ("filmGrain", "large grain", "size", 3.9),
                              // Strong trails are long ones, and the fewer steps are left, the stronger it is.
                              ("trails", "strong", "length", 1.5), ("twirl", "strong", "angle", 315), ("twirl", "a bit weaker", "angle", 168), ("posterize", "strong", "steps", 5), ("posterize", "subtle", "steps", 12),
                              // A soft shadow has soft edges, and a subtle one is faint.
                              ("dropShadow", "soft", "soft", 48), ("dropShadow", "subtle", "opacity", 43), ("spotlight", "soft", "softness", 45), ("vignette", "soft edges", "soft", 120), ("vignette", "soft", "amount", 29)] as [(String, String, String, Double)] {
            let r = b.ok(["op": "add_effect", "clip": "c1", "effect": .string(e), "preset": .string(w), "called": .string("\(e) \(w)")])
            #expect(try b.clip("c1").effects.last?.params == [id: Prop(.number(v))], "\(e) \(w): \(r.all)")
        }
        b.ok(["op": "add_effect", "clip": "c1", "effect": "vhs", "preset": "heavy noise, no colors", "called": "two"])
        #expect(try b.clip("c1").effects.last?.params == ["noise": Prop(.number(82)), "saturation": Prop(.number(0))])
        // Beside a number of its own it says nothing more, and on one that is there only that setting changes.
        b.ok(["op": "add_effect", "clip": "c2", "effect": "glow", "preset": "strong", "settings": ["amount": 40, "tint": "red"]])
        #expect(try b.clip("c2").effects[0].params["amount"]?.value.number == 40)
        for op in ["add_effect", "set_effect"] {
            for (word, own, v) in [("heavy noise", "Noise", 12), ("black and white", "saturation", 80)] {
                let r = b.ok(["op": .string(op), "clip": "c3", "effect": "vhs", "preset": .string(word), "settings": [own: .number(Double(v))], "called": .string(word)]), id = own.lowercased()
                #expect(try b.clip("c3").effects.last?.params[id]?.value.number == Double(v) && r.warnings.contains { $0.contains("and “\(id)” was given beside it, so that is what counts") } && !r.all.contains("it has no colors"), "\(r.all)")
            }
        }
        b.ok(["op": "set_effect", "clip": "c2", "effect": "glow", "preset": "strong"])
        #expect(try b.clip("c2").effects[0].params["amount"]?.value.number == 150 && b.clip("c2").effects[0].params["tint"] != nil)
        for (w, v) in [("softer", 48), ("soft", 48), ("a bit softer", 60), ("less", 40)] as [(String, Double)] {
            if w == "softer" { b.ok(["op": "add_effect", "clip": "c4", "effect": "dropShadow"]) }
            let r = b.ok(["op": "set_effect", "clip": "c4", "effect": "dropShadow", "settings": ["softness": .string(w)]])
            #expect(b.k("c4").effects[0].params["soft"]?.value.number == v, "\(w): \(r.all)")
        }
    }

    /// A tool that changes nothing yet has nothing to be more or less of. “Low” beside “contrast” is about the contrast, and “warmer” is a setting.
    @Test func howMuchOfAColorTool() throws {
        let b = try Bench.colors()
        for (e, w, want) in [("contrast", "low", ["contrast": -30]), ("contrast", "strong", ["contrast": 70]), ("saturation", "less", ["saturation": -35]), ("temperature", "warm", ["temperature": 30]), ("colorAdjust", "warmer", ["temperature": 35]),
                             ("colorAdjust", "low contrast", ["contrast": -30]), ("colorAdjust", "more contrast, less saturation", ["contrast": 35, "saturation": -40]), ("colorAdjust", "strong", [:])] as [(String, String, [String: Double])] {
            let r = b.ok(["op": "add_effect", "clip": "c1", "effect": .string(e), "preset": .string(w), "called": .string("\(e) \(w)")])
            let has = try b.clip("c1").effects.last?.params.compactMapValues { $0.value.number }
            #expect(has == want, "\(e) \(w): \(r.all)")
        }
        // Where there is one already, “warmer” starts from what it has.
        b.ok(["op": "add_effect", "clip": "c2", "effect": "colorAdjust", "settings": ["contrast": 30, "temperature": 10]])
        b.ok(["op": "set_effect", "clip": "c2", "effect": "colorAdjust", "preset": "a bit warmer"])
        b.ok(["op": "set_effect", "clip": "c2", "effect": "colorAdjust", "preset": "less contrast"])
        #expect(try b.clip("c2").effects[0].params.compactMapValues { $0.value.number } == ["contrast": -5, "temperature": 27.5])
    }

    /// An amount beside “contrast” is about the contrast that is there: not about all of the tool, and what else is set in it stays.
    @Test func howMuchOfOneSettingOfATool() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_effect", "clip": "c1", "effect": "colorAdjust", "settings": ["contrast": 40, "temperature": 20]])
        func now() -> [String: Double] { b.k("c1").effects[0].params.compactMapValues { $0.value.number } }
        for (e, more, want) in [("contrast", ["settings": ["amount": 60]], ["contrast": 60, "temperature": 20]), ("contrast", ["preset": "strong"], ["contrast": 70, "temperature": 20]), ("contrast", ["preset": "less"], ["contrast": 5, "temperature": 20]),
                                ("saturation", ["settings": ["strength": "strong"]], ["contrast": 40, "saturation": 70, "temperature": 20]), ("brightness", ["settings": ["amount": 60]], ["contrast": 40, "exposure": 1.2, "temperature": 20]),
                                ("cool", ["settings": ["amount": 40]], ["contrast": 40, "temperature": -40]), ("cool", ["preset": "strong"], ["contrast": 40, "temperature": -70]), ("cool", ["preset": "more"], ["contrast": 40, "temperature": -15]), ("cool", ["settings": ["temperature": 40]], ["contrast": 40, "temperature": 40]),
                                // “None” is this one as it came. Beside something to change it is no preset, and by the tool's own name it is all of it.
                                ("contrast", ["preset": "none"], ["temperature": 20]), ("colorAdjust", ["preset": "none", "settings": ["contrast": 30]], ["contrast": 30, "temperature": 20]), ("colorAdjust", ["settings": ["amount": 60]], ["contrast": 40, "mix": 60, "temperature": 20]), ("colorAdjust", ["preset": "none"], [:])] as [(String, [String: JSON], [String: Double])] {
            let r = b.ok(.object(more.merging(["op": "set_effect", "clip": "c1", "effect": .string(e)]) { $1 }))
            #expect(now() == want, "\(e) \(more): \(r.all)")
            b.ok(["op": "undo"])
        }
        // The same for a movement, with both ends as that setting counts.
        for (op, clip) in [("set_effect", "c1"), ("add_effect", "c2")] { for (e, id, to) in [("contrast", "contrast", 50), ("brightness", "exposure", 1), ("cool", "temperature", -50)] as [(String, String, Double)] { for s in [["amount": ["from": 0, "to": 50]], ["from": 0, "to": 50]] as [JSON] {
            let r = b.ok(["op": .string(op), "clip": .string(clip), "effect": .string(e), "settings": s])
            #expect(b.k(clip).effects[0].params[id]?.keys.map(\.v) == [.number(0), .number(to)] && b.k(clip).effects[0].params["mix"] == nil, "\(op) \(e): \(r.all)")
            b.ok(["op": "undo"])
        } } }
        for (w, t) in [("strong", -70), ("a little", -20), ("more", -65)] as [(String, Double)] {
            let r = b.ok(["op": "add_effect", "clip": "c2", "effect": "cool", "preset": .string(w)])
            #expect(b.k("c2").effects[0].params["temperature"]?.value.number == t, "\(w): \(r.all)")
            b.ok(["op": "undo"])
        }
    }

    /// “Bass” and “treble” are the lows and the highs of the equalizer, which changes nothing by itself either.
    @Test func howMuchBass() throws {
        let b = try Bench.full()
        for (e, more, id, v) in [("bass", ["preset": "more"], "low", 4.2), ("bass", ["preset": "less"], "low", -4.2), ("treble", ["preset": "high"], "high", 8.4), ("bass", ["settings": ["amount": 6]], "low", 6), ("bass", ["settings": ["amount": "more"]], "low", 11.2), ("bass", [:], "low", 7)] as [(String, [String: JSON], String, Double)] {
            let r = b.ok(.object(more.merging(["op": "add_effect", "clip": "c6", "effect": .string(e), "called": .string("\(e) \(more.count) \(v)")]) { a, _ in a }))
            #expect(b.k("c6").effects.last?.params[id]?.value.number == v, "\(e): \(r.all)")
        }
        // A high voice goes up, a strong gate closes early, and what a picture has as a color is something else for a song.
        for (e, id, v) in [("more treble", "high", 4.2), ("high pitch", "semitones", 4), ("pitch up", "semitones", 4), ("strong noise gate", "threshold", -28), ("a little warmth", "drive", 18)] as [(String, String, Double)] {
            let r = b.ok(["op": "add_effect", "clip": "c6", "effect": .string(e), "called": .string(e)])
            #expect(b.k("c6").effects.last?.params[id]?.value.number == v, "\(e): \(r.all)")
        }
        #expect(b.ok(["op": "add_effect", "clip": "c6", "effect": "treble", "called": "t"]).warnings.contains(#"Equalizer changes nothing until something is set, like {"high": 4}: with set_effect, or a preset."#))
    }

    /// The name of our look tool as the name of an effect or of a look, and the name of an effect as a look with values of its own.
    @Test func looksAndEffectsMixedUp() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "add_effect", "clip": "c2", "effect": "chimeraFX", "settings": ["look": "Teal Punch"]])
        #expect(try b.clip("c2").effects.map(\.type) == ["chimeraFX"] && r.message.contains("has the look “Teal Punch”") && r.warnings.contains { $0.contains("put on by apply_look") }, "\(r.all)")
        b.no(["op": "add_effect", "clip": "c3", "effect": "chimeraFX"], "“chimeraFX” is the tool, not one of its looks", #"apply_look {"clip": "c3", "look": "#)
        let v = b.ok(["op": "apply_look", "clip": "c4", "look": "vhs", "contrast": 20])
        #expect(try b.clip("c4").effects.count == 1 && v.warnings.contains { $0.contains("so only your values were used") && $0.contains(#"add_effect {"clip": "c4", "effect": "vhs"}"#) }, "\(v.all)")
        // Nothing is on that could be switched off, and nothing is put on for it.
        #expect(b.ok(["op": "set_effect", "clip": "c5", "effect": "glow", "enabled": false]).message == "Nothing to switch off: c5 “Solid” has no effects.")
    }

    /// add_generator "black" for "fades to black at the end".
    @Test func aColorIsNoGenerator() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_generator", "generator": "black", "duration": 2])
        #expect(try b.clip(r.clip).kind == .solid && b.clip(r.clip).effects.isEmpty && r.warnings.contains { $0.contains(#"To fade the video to black instead: undo, then add_transition {"transition": "fade to black", "at": "end"}"#) }, "\(r.all)")
    }

    /// “Fade” is written with the letters of a color, and #FFAADDEE was the tint of a glow and the color of a gradient.
    @Test func aFadeIsNoColor() throws {
        for w in ["fade", "face", "Cafe", "dead", "facade"] { #expect(!Settings.isColor(.string(w)), "\(w)") }
        for w in ["fff", "AABBCC", "#fade", "red", "f00", "decaf0"] { #expect(Settings.isColor(.string(w)), "\(w)") }
        let b = try Bench.colors()
        let glow = b.ok(["op": "add_effect", "clip": "c1", "effect": "glow", "motion": "fade"]), g = b.ok(["op": "add_generator", "generator": "gradient", "duration": 2, "motion": "fade"])
        #expect(try b.clip("c1").effects[0].params.isEmpty && glow.warnings.contains { $0.contains("“motion”, so it was ignored") }, "\(glow.all)")
        #expect(try b.clip(g.clip).effects[0].params.isEmpty && g.warnings.contains { $0.contains("“motion”") }, "\(g.all)")
        b.no(["op": "add_generator", "generator": "fade"], #"add_transition {"transition": "fade to black", "at": "end"}"#, #""motion": "fade out"}"#)
    }

    // MARK: Transitions

    @Test func aFadeInTheWordsItIsAskedFor() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "add_transition", "transition": "fade to black"]).message == "The whole video fades to black in its last 1 s (0:09.00–0:10.00): Dip to Color (1 s, its usual “duration”, color #000000).")
        #expect(b.ok(["op": "add_transition", "transition": "fade from black", "at": 0]).message.hasPrefix("The whole video fades in from black in its first 1 s (0:00.00–0:01.00)"))
        let lines = b.ok(["op": "read_project"]).message.split(separator: "\n")
        #expect(lines.contains { $0.contains("c5 ") && $0.contains("<fades to black in its last 1 s>") } && lines.contains { $0.contains("c1 ") && $0.contains("<fades in from black in its first 1 s>") }, "\(lines)")
        // What can be seen of it at such a moment.
        #expect(b.ok(["op": "render_frame", "at": 9.5, "width": 160]).message.contains("c5 “Solid” is fading to black there, from 0:09.00 to 0:10.00."))
        #expect(!b.ok(["op": "render_frame", "at": 5, "width": 160]).message.contains("fading"))
        // With all clips it can be the cuts or the end of the video, and both are named.
        let all = try Bench.colors(), r = all.ok(["op": "add_transition", "transition": "fade to black", "clip": "all"])
        #expect(try all.comp.clips.filter { $0.transitionIn?.type == "dipToColor" }.count == 4 && r.message.contains(#"If only the end of the whole video was meant: undo, then add_transition {"project": "trip", "transition": "fade to black", "at": "end"}"#), "\(r.message)")
        #expect(all.ok(["op": "undo"]).ok && all.ok(["op": "add_transition", "transition": "fade to black", "clip": "all", "side": "end"]).message.hasPrefix("The whole video fades to black"))
        // A cut beside an end of the video is named: nothing fades in there.
        all.ok(["op": "undo"])
        #expect(all.ok(["op": "add_transition", "at": "4, end"]).message == "Cross Dissolve (1 s, its usual “duration”) on 2 places: c2 → c3 at 0:04.00, the end of c5 (0:09.00–0:10.00).")
    }

    /// The same transition was sent 33 times in a row, and the answer was always the same.
    @Test func allCutsHaveItAlready() throws {
        let b = try Bench.colors(), t = Talk(b), all: JSON = ["project": "trip", "clip": "all", "transition": "crossfade"]
        #expect(t.call("add_transition", all).text.contains("It is at all 4 cuts. If only every second one was to have it: the same with \"every\": 2."))
        let steps = try b.project.log.count, again = t.call("add_transition", all).text, third = t.call("add_transition", all).text
        #expect(again.hasPrefix("Nothing changed: all 4 cuts have Cross Dissolve already.\nThe video has no music yet.") && again.contains(#"add_clip {"project": "trip", "media": "<full path of the song>", "end": "end", "fadeOut": 2}"#), "\(again)")
        #expect(third.hasPrefix("Nothing changed, and this was the 3rd time. Send another call now."), "\(third)")
        #expect(try b.project.log.count == steps)
        // Another curve or length is a change.
        #expect(!t.call("add_transition", ["project": "trip", "clip": "all", "transition": "crossfade", "duration": 0.5]).text.hasPrefix("Nothing"))
    }

    @Test func aTransitionIsNoMinuteLong() throws {
        let b = try Bench.colors()
        b.no(["op": "add_transition", "clip": "c2", "transition": "crossfade", "duration": 50], "“50” is too long for a transition", #""duration": 0.5}"#)
        b.ok(["op": "add_transition", "clip": "c2", "transition": "crossfade", "duration": 500])
        #expect(try b.clip("c2").transitionIn?.duration == 0.5)
        // "all" are the cuts of the main lane, also where a song ends at the same moment.
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": 4])
        b.ok(["op": "add_transition", "clip": "all", "at": 4, "transition": "wipe"])
        #expect(try b.clip("c3").transitionIn?.type == "wipe" && b.comp.clips.filter { $0.kind == .audio }.allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil })
    }

    // MARK: Adding

    /// "Four shots of three seconds each": ten of ten put the files on in full.
    @Test func howLongTheFilesPlay() throws {
        let b = try Bench.trip(), r = b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        #expect(r.message.contains("Each plays from start to end, 9 s together. For only some seconds of each: trim {\"clip\": \"\(r.clips.joined(separator: ", "))\", \"duration\": \"<seconds>\"}."), "\(r.message)")
        #expect(!b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)], "duration": 2]).message.contains("For only some seconds"))
    }

    /// A song that ended with the pictures, and then more pictures.
    @Test func picturesBehindTheEndOfTheSong() throws {
        let b = try Bench.colors(), song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end", "fadeOut": 2]).clip
        let r = b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        #expect(r.warnings.contains { $0.contains("\(song) “song” ends at 0:10.00, 6 s before the picture.") && $0.contains(#""duration": 16"#) }, "\(r.all)")
        // What was silent there before is nobody's news.
        #expect(!b.ok(["op": "add_text", "text": "Bye", "at": 12]).all.contains("before the picture"))
    }

    /// The same title, the same star once more: it was there twice, on top of each other.
    @Test func theSameIsNotAddedTwice() throws {
        let b = try Bench.colors()
        for call: JSON in [["op": "add_title", "title": "Big Headline", "texts": ["CITY NIGHT"], "at": 2, "duration": 2], ["op": "add_shape", "shape": "star", "at": 5, "duration": 1], ["op": "add_generator", "generator": "confetti", "at": 0, "duration": 2, "lane": 3],
                           // (What these are given is in the keyframes of the movement, too.)
                           ["op": "add_text", "text": "Rome", "at": 3, "duration": 3, "position": "0, -100", "motion": "Shake"], ["op": "add_text", "text": "Paris", "at": 3, "duration": 3, "scale": 120, "motion": "slow push in"], ["op": "add_text", "text": "Oslo", "at": 3, "duration": 3, "style": ["color": "gold", "size": 40], "stroke": "2px black", "effect": "glow", "settings": ["amount": 60]],
                           ["op": "add_text", "text": "Bern", "at": 3, "duration": 3, "effect": "fade in, glow 50%"], ["op": "add_text", "text": "Kiel", "at": 3, "duration": 3, "fadeIn": 0.5, "fadeOut": 1, "look": "Teal Punch"],
                           ["op": "add_text", "text": "Ulm", "at": 3, "duration": 3, "look": "Teal Punch", "strength": 50], ["op": "add_shape", "shape": "heart", "at": 3, "duration": 3, "position": "0, 90", "motion": "Rise"]] {
            b.ok(call)
            let n = try (b.comp.clips.count, b.project.log.count), r = b.ok(call)
            #expect(try r.message.hasPrefix("Nothing was added: ") && b.comp.clips.count == n.0 && b.project.log.count == n.1, "\(r.all)")
        }
        let still = b.ok(["op": "add_text", "text": "Rome", "at": 3, "duration": 3, "position": "0, -100", "motion": "Rise"]), lower = b.ok(["op": "add_text", "text": "Paris", "at": 3, "duration": 3, "position": "0, 120"])
        #expect(!still.all.contains("in another place") && still.all.contains("says the same, at the same time") && lower.all.contains("in another place"), "\(still.all) \(lower.all)")
        // Another place, time or color is another one, and so is another effect.
        #expect(b.ok(["op": "add_text", "text": "Bern", "at": 3, "duration": 3, "effect": "fade in, glow 70%"]).message.hasPrefix("Added "))
        #expect(b.ok(["op": "add_shape", "shape": "star", "at": 5, "duration": 1, "position": "top left"]).message.hasPrefix("Added "))
        #expect(b.ok(["op": "add_title", "title": "Big Headline", "texts": ["CITY NIGHT"], "at": 6, "duration": 2]).message.hasPrefix("Added "))
    }

    /// After two files with their full paths the others were named without one.
    @Test func filesByTheirNames() throws {
        let b = try Bench.trip()
        b.no(["op": "add_clip", "media": "street.mov"], "isn't in this project yet, and its name alone doesn't say where it is", "full path")
        b.no(["op": "import_media", "files": ["street.mov"]], "“street.mov” is a name and not a place: send its full path")
        b.no(["op": "import_media", "files": ["street.mov", "beach.mov"]], "are names and not places: send their full paths")
        b.ok(["op": "import_media", "files": [.string(Material.beach.path)]])
        // Now there is a folder to look in, and no other one is looked through.
        let r = b.ok(["op": "add_clip", "media": "street.mov"])
        #expect(try b.clip(r.clip).kind == .video && r.warnings.contains { $0.contains("“street.mov” was taken from the folder the other files came from") }, "\(r.all)")
        let more = [Material.tower, Material.song].map { JSON.string($0.lastPathComponent) }, both = b.ok(["op": "import_media", "files": .array(more)])
        #expect(try Set(b.project.media.map(\.name)) == ["beach", "street", "tower", "song"], "\(both.all)")
        b.no(["op": "add_clip", "media": "nothing-like-that.mov"], "isn't in this project yet")
        // Beside a path a name is still a name, and nobody has to hear of the folder that this program was started from.
        for (name, what) in [("dawn.mp4", "“dawn.mp4” is a name and not a place: send its full path"), ("clips/dawn.mp4", "“clips/dawn.mp4” is only the end of a path: send its full path")] {
            let r = b.ok(["op": "import_media", "files": .list([Material.sunset.path, name])])
            #expect(r.warnings.count == 1 && r.warnings[0].hasPrefix(what), "\(r.all)")
            b.no(["op": "import_media", "files": .list([name])], what)
            b.no(["op": "add_clip", "media": .string(name)], "its name alone doesn't say where it is")
        }
        #expect(b.ok(["op": "add_clip", "media": "clips/sunset.jpg"]).warnings.contains { $0.contains("There is no “clips/sunset.jpg”, so m") })
        // Another project has other folders.
        b.id = b.ok(["op": "create_project", "name": "Other"]).project ?? ""
        b.no(["op": "add_clip", "media": "street.mov"], "isn't in this project yet")
    }

    /// A line of the list of files, copied as it stands, and "c1" where only a file has that number.
    @Test func linesOfTheListAsMedia() throws {
        let b = try Bench.trip()
        b.ok(["op": "import_media", "files": [.string(Material.beach.path), .string(Material.street.path), .string(Material.song.path)]])
        let text = b.ok(["op": "read_project"]).message, lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.range(of: #"^m\d “"#, options: .regularExpression) != nil }
        #expect(lines.count == 3 && lines[0].contains("“beach” video 320×180, 6 s long, 30 fps") && lines[1].contains("3 s long, 30 fps, silent") && lines[2].contains("“song” audio, 24 s long") && lines.allSatisfy { $0.contains("not on the timeline") }, "\(text)")
        for media: JSON in [.string(lines[0]), .string("\(lines[0]), \(lines[1])"), [.string(lines[0]), .string(lines[1])], .string(lines[2])] {
            let r = b.ok(["op": "add_clip", "media": media]), n = try b.comp.clips.compactMap(\.media)
            #expect(r.warnings.allSatisfy { !$0.contains("no ") } && n == (media == .string(lines[0]) ? ["m1"] : media == .string(lines[2]) ? ["m3"] : ["m1", "m2"]), "\(media.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        let c = b.ok(["op": "add_clip", "media": "c1"])
        #expect(try b.clip(c.clip).media == "m1" && c.warnings.contains { $0.contains("There is no “c1”, so the file m1 “beach” was taken.") }, "\(c.all)")
        b.no(["op": "move", "clip": "c3", "to": 5], "There is no clip “c3”, but a file: m3 “song” is in the project and not on the timeline", #"add_clip {"media": "m3""#)
    }

    /// Several files in one text, as answers write them and as people do: of three only the first was taken, and nothing said so.
    @Test func severalFilesInOneText() throws {
        let b = try Bench.trip()
        b.ok(["op": "import_media", "files": [.string(Material.beach.path), .string(Material.street.path), .string(Material.tower.path)]])
        let list = b.ok(["op": "list_media"]).message.split(separator: "\n").dropFirst().joined(separator: "\n")
        for (media, want) in [("m1 “beach”, m2 “street” and m3 “tower”", "m1 m2 m3"), ("m1 “beach” and m2 “street”", "m1 m2"), (list, "m1 m2 m3"), ("- m1 “beach”\n- m3 “tower”", "m1 m3"), ("m1 and m2", "m1 m2"), ("m1 m3", "m1 m3"),
                              ("m1-m3", "m1 m2 m3"), ("m1–m2 & m3", "m1 m2 m3"), ("beach and street.mov", "m1 m2"), ("beach (m1), tower.png", "m1 m3"), ("['m2', 'm1']", "m2 m1"),
                              ("m1: beach and street", "m1 m2"), ("m1 - beach.mov + tower (m3)", "m1 m3"), ("video m1 (beach), then the video m2 “street”", "m1 m2"), ("m1 “beach” / m2 “street”", "m1 m2"), ("m1 “beach” street.mov", "m1 m2"), ("- beach\n- `tower.png`", "m1 m3")] {
            let r = b.ok(["op": "add_clip", "media": .string(media)])
            #expect(try b.comp.clips.compactMap(\.media).joined(separator: " ") == want && !r.all.contains("Note"), "\(media): \(r.all)")
            b.ok(["op": "undo"])
        }
        b.no(["op": "add_clip", "media": "m1 and m9"], "There is no media “m9” in this project")
        b.no(["op": "add_clip", "media": "m1 “street”"], "There is no media “m1 “street”” in this project")
        // The whole disk is no material, and of two paths in one text the second alone was taken.
        for (op, arg) in [("import_media", "files"), ("add_clip", "media")] {
            for disk in ["/", "~"] { b.no(["op": .string(op), arg: .string(disk)]) }
            b.no(["op": .string(op), arg: "/Users/"], "“/Users/” is a folder with much more in it than the files for a video.")
        }
        b.no(["op": "add_clip", "media": .string("\(b.folder.path)/beach.mov or \(b.folder.path)/street.mov")], "There is no file or folder at")
        // What is no file is told.
        #expect(b.ok(["op": "add_clip", "media": "m1 “beach” (the first 2 s), m2"]).warnings.contains { $0.contains("“(the first 2 s)” behind m1 “beach”") })
        b.ok(["op": "undo"])
        // Only what is used is called so, and the rest can go.
        let on = b.ok(["op": "add_clip", "media": "m1"]).clip
        b.no(["op": "remove_media", "media": "all"], "m1 “beach” is used by \(on) “beach”. Delete", #"To take out only what no clip uses: remove_media {"project": "trip", "media": "m2, m3"}."#)
        b.no(["op": "remove_media", "media": "fog.mov"], "The file “fog.mov” isn't in this project. Media: ")
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "remove_media", "media": "m1 “beach” and m3 “tower”"]).message.contains("Took m1 “beach” and m3 “tower” out"))
    }

    /// The sound beside a video of its name was asked for, and the video came once more. And commas and “and” are in names, too.
    @Test func filesWithLikeNames() throws {
        let b = try Bench.trip(), folder = b.folder.appendingPathComponent("given", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (u, name) in [(Material.beach, "talk.mov"), (Material.song, "talk.wav"), (Material.street, "Rome, Italy.mov"), (Material.tower, "salt and pepper.png")] { try FileManager.default.linkItem(at: u, to: folder.appendingPathComponent(name)) }
        func path(_ name: String) -> String { folder.appendingPathComponent(name).path }
        func add(_ media: String) throws -> (kinds: [MediaKind], r: CommandResult) {
            let old = try b.comp.clips.count, r = b.ok(["op": "add_clip", "media": .string(media)]), p = try b.project
            return (p.mainComp.clips.dropFirst(old).compactMap { p.item($0.media)?.kind }, r)
        }
        b.ok(["op": "import_media", "files": .list([path("talk.mov")])])
        b.no(["op": "add_clip", "media": "talk.png"], "The file “talk.png” isn't in this project yet (m1 “talk” is talk.mov)")
        #expect(try add("talk.wav").kinds == [.audio] && add("talk.mov").kinds == [.video])
        b.no(["op": "add_clip", "media": "talk"], "“talk” fits 2 media items: m1 “talk” (talk.mov), ", " “talk” (talk.wav)")
        let other = try add("talk.mp4")
        #expect(other.kinds == [.video] && other.r.warnings.contains("There is no “talk.mp4”, so m1 “talk” (talk.mov) was taken."), "\(other.r.all)")
        #expect(try add("Rome, Italy.mov, talk.mov").kinds == [.video, .video] && add("salt and pepper.png").kinds == [.image] && add("Rome, Italy and salt and pepper").kinds == [.video, .image])
        try FileManager.default.linkItem(at: Material.sunset, to: folder.appendingPathComponent("talk, more.jpg"))
        #expect(try add("talk, more.jpg").kinds == [.image])
        let rome = try #require(b.project.media.first { $0.name == "Rome, Italy" }).id
        #expect(try add("\(rome): Rome, Italy and salt and pepper.png").kinds == [.video, .image] && add("salt and pepper + Rome, Italy (\(rome)), talk.wav").kinds == [.image, .video, .audio])
        // Its id and the name of another can mean either of them.
        b.no(["op": "add_clip", "media": .string("m1 talk, more.jpg")], "The file “more.jpg” isn't in this project yet")
        let all = b.ok(["op": "import_media", "files": .string("\(path("Rome, Italy.mov")), \(path("salt and pepper.png"))")])
        #expect(all.message.contains("Nothing new") && all.warnings.isEmpty, "\(all.all)")
        b.no(["op": "import_media", "files": .string("/nowhere/Venice, Italy.mov, \(path("none.mov"))")], "There is no file or folder at /nowhere/Venice, Italy.mov.")
    }

    /// Paths out of a shell, a browser or another list: the answer named the right file and refused it.
    @Test func pathsAsTheyAreWritten() throws {
        let b = try Bench.trip(), u = b.folder.appendingPathComponent("a day.mov"), p = u.path
        try FileManager.default.linkItem(at: Material.beach, to: u)
        for media: JSON in [.string("\(p)\n"), .string("\"\(p)\""), .string("'\(p)'"), .string(u.absoluteString), .string(p.replacingOccurrences(of: " ", with: "\\ ")), ["path": .string(p)], [["file": .string(p)]], .string("[\"\(p)\"]")] {
            for op in ["import_media", "add_clip"] {
                let r = b.ok(["op": .string(op), op == "add_clip" ? "media" : "files": media])
                #expect(try b.project.media.map(\.path) == [p] && b.comp.clips.count == (op == "add_clip" ? 1 : 0) && r.warnings.filter { !$0.contains("A list of clips is") }.isEmpty, "\(media.string()): \(r.all)")
            }
            b.ok(["op": "undo"])
        }
        b.ok(["op": "import_media", "files": .string("\(Material.sunset.path)\n\(Material.song.path) \(Material.tower.path)")])
        #expect(try b.project.media.map(\.name) == ["a day", "sunset", "song", "tower"])
        #expect(b.ok(["op": "add_clip", "media": ["path": .string(p), "duration": 2]]).warnings.contains { $0.hasPrefix("“duration” belongs beside “media” and not into it") })
        b.no(["op": "add_clip", "media": ["x": 1]], "There is no media “{\"x\":1}”")
    }

    // MARK: Cutting

    /// "duration": 12 without a clip was refused with a list of ids, "end": 10 for a clip that isn't there as well.
    @Test func whatATrimIsAbout() throws {
        let b = try Bench.colors()
        b.no(["op": "trim", "duration": 1], "Say which “clip” to trim. “duration” is the new length of a clip", #"trim {"end": "-1"}"#)
        b.no(["op": "trim", "clip": "c9", "end": 5], "At 0:05.00 it is c3 “Solid” (0:04.00–0:06.00): trim {\"clip\": \"c3\", \"end\": 5}")
        // Several in a row have one end between them.
        let r = b.ok(["op": "trim", "clip": "c2, c3, c4", "end": 7])
        #expect(try b.row() == "c1 0-2, c2 2-4, c3 4-6, c4 6-7, c5 7-9" && r.warnings.contains { $0.contains("it is the last one, c4, that ends at 0:07.00") }, "\(r.all)")
        b.ok(["op": "undo"])
        let steps = try b.project.log.count
        b.no(["op": "trim", "clip": "c2, c3, c4", "end": 8], "nothing of these clips is after 0:08.00", #"trim {"end": "-<seconds>"}"#)
        b.no(["op": "trim", "clip": "c2, c3, c4", "end": 5], "they can't all end at 0:05.00", #"trim {"end": 5}"#)
        #expect(try b.project.log.count == steps)
        // Shorter and fading out are one wish.
        b.ok(["op": "trim", "clip": "c5", "duration": 1.5, "fadeOut": 0.5])
        #expect(try b.clip("c5").duration == 1.5 && b.clip("c5").prop("opacity").keys.map(\.t) == [1, 1.5])
        // Without a clip it is the whole video, and that is said.
        #expect(b.ok(["op": "trim", "end": 9]).warnings.contains { $0.contains("this is about the whole video") })
        #expect(try b.comp.duration == 9)
    }

    /// The music was cut as well, or it was all that was meant.
    @Test func whatARangeTakesAndKeeps() throws {
        let b = try Bench.colors(), song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"]).clip
        let cut = b.ok(["op": "delete_range", "from": 3, "to": 4])
        #expect(cut.warnings.contains { $0.contains("\(song) “song” was cut as well and jumps at 0:03.00. To keep it whole: undo, then delete_range {") && $0.contains(#""keep": "\#(song)""#) }, "\(cut.all)")
        b.ok(["op": "undo"])
        #expect(!b.ok(["op": "delete_range", "from": 3, "to": 4, "keep": .string(song)]).all.contains("jumps"))
        b.ok(["op": "undo"])
        let steps = try b.project.log.count, none = b.ok(["op": "delete_range", "from": 0, "to": 1, "keep": "all"])
        #expect(try none.message.hasPrefix("Nothing was taken out: from 0:00.00 to 0:01.00 there is only") && none.message.contains("delete_clips {") && b.project.log.count == steps, "\(none.all)")
        #expect(b.ok(["op": "delete_range", "from": "end-2", "to": "end"]).message.contains("0:08.00–0:10.00"))
        // A clip of the main lane keeps its time, and what lies over it.
        b.ok(["op": "undo"])
        let part = b.ok(["op": "delete_range", "from": 1, "to": 3, "keep": "c1"])
        #expect(try part.message.hasPrefix("Took out 0:02.00–0:03.00 (1 s). c1 “Solid” stayed whole, so the rest of 0:01.00–0:03.00 is still there.") && b.clip("c6").end == 2 && b.row().hasPrefix("c1 0-2, c2 2-3, c3 3-5"), "\(part.all)")
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_range", "from": 0.5, "to": 1, "keep": "c1"]).message.contains("c1 “Solid” is on the main lane, and “keep” says that it stays"))
        // Around a clip that stays the music jumps twice.
        #expect(b.ok(["op": "delete_range", "from": 1, "to": 5, "keep": "c2"]).all.contains("was cut as well and jumps at 0:01.00 and 0:03.00."))
        b.ok(["op": "undo"])
        // (The music ends where the video ends then.)
        let soft = b.ok(["op": "delete_range", "from": 5, "to": "end", "keep": "c4", "fadeOut": 1]), sounds = try b.comp.clips.filter { $0.kind == .audio }
        #expect(sounds.map(\.end) == [5, 7] && sounds.map { $0.prop("fadeOut").value.number } == [0, 1], "\(soft.all)")
        b.no(["op": "delete_range", "from": 2.26, "to": 2.27], "is less than a frame, so there is nothing to take out")
        // Where the song is all there is, “keep” would leave nothing to take out.
        let alone = try Bench.trip(), only = alone.ok(["op": "add_clip", "media": .string(Material.song.path)]).clip, r = alone.ok(["op": "delete_range", "from": 2, "to": 4])
        #expect(r.warnings == ["\(only) “song” jumps at 0:02.00 now."], "\(r.all)")
    }

    /// A transition is never longer than the clips it joins. One that got shorter with them is told, and get_clip says the same as the outline.
    @Test func transitionsThatGotShorterAreTold() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_transition", "clip": "c2", "transition": "crossfade", "duration": 1]); b.ok(["op": "add_transition", "at": "end", "transition": "fade to black"])
        for (j, says) in [(["op": "split", "clip": "c1", "at": 1.8], " → c2 is only 0.2 s long now instead of 1 s: it can't be longer than c"), (["op": "delete_range", "from": 2.2, "to": 3], "Cross Dissolve at c1 → c2 is only 0.2 s long now instead of 1 s: it can't be longer than c2 “Solid”."),
                          (["op": "delete_range", "from": 0.5, "to": 2], "Cross Dissolve at c1 → c2 is only 0.5 s long now instead of 1 s: it can't be longer than c1 “Solid”."), (["op": "trim", "clip": "c2", "duration": 0.3], "Cross Dissolve at c1 → c2 is only 0.3 s long now instead of 1 s: it can't be longer than c2 “Solid”."),
                          (["op": "split", "clip": "c5", "at": 9.5], " is only 0.5 s long now instead of 1 s: it can't be longer than c"), (["op": "batch", "ops": [["op": "split", "clip": "c1", "at": 1.5]]], " → c2 is only 0.5 s long now instead of 1 s: it can't be longer than c")] as [(JSON, String)] {
            let r = b.ok(j)
            #expect(r.warnings.contains { $0.contains(says) }, "\(j.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        // Where it is as long as it was nothing is said, nor when somebody asks for a shorter one.
        for j in [["op": "split", "clip": "c1", "at": 1], ["op": "add_transition", "clip": "c2", "duration": 0.5], ["op": "delete_clips", "clip": "c3"]] as [JSON] { #expect(!b.ok(j).all.contains("instead of"), "\(j.string())"); b.ok(["op": "undo"]) }
        b.ok(["op": "split", "clip": "c1", "at": 1.8])
        #expect(b.ok(["op": "get_clip", "clip": "c2"]).message.contains("starts with transition Cross Dissolve, 0.2 s,") && b.ok(["op": "read_project"]).message.contains("with Cross Dissolve 0.2 s>"))
    }

    /// A cut that lacks its start or its end is asked back with what it can mean, and never with times that nobody named: that call would delete something.
    @Test func aCutWithoutAnEnd() throws {
        let b = try Bench.colors(), before = try b.comp
        b.no(["op": "delete_range", "from": 3, "keep": "texts"], #"To take out all from 0:03.00 on: delete_range {"project": "trip", "from": 3, "to": "end", "keep": "texts"}. To take out a part: delete_range {"project": "trip", "from": 3, "to": "<end>", "keep": "texts"}."#)
        b.no(["op": "delete_range", "to": 3], #"To take out all before 0:03.00: delete_range {"project": "trip", "from": 0, "to": 3}. To take out a part: delete_range {"project": "trip", "from": "<start>", "to": 3}."#)
        b.no(["op": "delete_range", "clip": "c2"], #"To delete all of c2 “Solid”: delete_clips {"clip": "c2"}. To take out a part: delete_range {"#, #""clip": "c2""#)
        for call in [["to": 0], ["from": 0], ["to": "end"], ["from": 3, "clip": "c2"], [:], ["from": 99], ["from": "beat 4"], ["from": 3, "keep": 1000]] as [[String: JSON]] {
            let r = b.no(.object(call.merging(["op": "delete_range"]) { a, _ in a })).message
            #expect(!r.contains("Example") && r.components(separatedBy: "delete_range {").count == 2 && r.contains("<"), "\(r)")
        }
        #expect(try b.comp == before)
        #expect(try b.ok(["op": "delete_range", "from": "end-2"]).all.contains("read as the end of the video") && b.comp.duration == 8)
        // Without any clips it isn't the times that are wrong.
        let empty = try Bench.trip()
        for call in [["op": "delete_range", "from": 2, "to": 4], ["op": "trim", "end": 5]] as [JSON] { empty.no(call, "There is nothing to take out. The timeline is empty") }
    }

    /// What closes up can run into what stayed whole on its lane: then both play at once, or one lies in front of the other.
    @Test func whatStaysIsInTheWay() throws {
        let b = try Bench.trip()
        func add(_ m: URL, _ at: Double, _ long: Double, _ lane: Double) -> ID { b.ok(["op": "add_clip", "media": .string(m.path), "at": .number(at), "duration": .number(long), "lane": .number(lane)]).clip }
        _ = add(Material.beach, 0, 6, 0); _ = add(Material.beach, 6, 6, 0)
        let song = add(Material.song, 0, 5, -1), next = add(Material.song, 5, 5, -1), shot = add(Material.beach, 0, 5, 1), over = add(Material.beach, 6, 2, 1)
        let r = b.ok(["op": "delete_range", "from": 1, "to": 3, "keep": .string("music, \(shot)")])
        #expect(r.warnings.contains("\(song) “song” and \(next) “song” play at the same time now, from 0:03.00 to 0:05.00. To let \(next) come after \(song): move {\"clip\": \"\(next)\", \"to\": 5}."), "\(r.all)")
        #expect(r.warnings.contains("\(over) “beach” lies in front of \(shot) “beach” now, from 0:04.00 to 0:05.00. To let \(over) come after \(shot): move {\"clip\": \"\(over)\", \"to\": 5}."), "\(r.all)")
        b.ok(["op": "undo"])
        // Where there is no room after it, it ends where the other begins.
        b.ok(["op": "trim", "clip": .string(next), "duration": 7])
        #expect(b.ok(["op": "delete_range", "from": 1, "to": 3, "keep": "music"]).all.contains("To let \(song) end where \(next) begins: trim {\"clip\": \"\(song)\", \"end\": 3}."))
        b.ok(["op": "trim", "clip": .string(song), "end": 3])
        #expect(try b.clip(song).end == b.clip(next).start)
    }

    /// "Take the music out" was sent to remove_silence, and a video in which nobody talks was cut to pieces.
    @Test func silenceIsForVideosWithTalk() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"]).clip, before = try b.comp.clips, steps = try b.project.log.count
        let r = b.ok(["op": "remove_silence", "clip": .string(song)])
        #expect(try r.message.hasPrefix("Nothing was cut: nobody talks in \(song) “song”.") && r.message.contains(#"delete_clips {"clip": "\#(song)"}"#) && b.comp.clips == before && b.project.log.count == steps, "\(r.all)")
    }

    /// The first shot was sent to the end, and nobody said what that did to the others.
    @Test func whatMovesAlong() throws {
        let b = try Bench.colors(), r = b.ok(["op": "move", "clip": "c4", "to": 0])
        #expect(try b.row() == "c4 0-2, c1 2-4, c2 4-6, c3 6-8, c5 8-10" && r.warnings.contains { $0.contains("Because of that others moved as well: c1 “Solid” to 0:02.00, c2 “Solid” to 0:04.00") }, "\(r.all)")
    }

    /// The same for whatever else pushes others on or closes up: who isn't in the call is told, wherever it lies.
    @Test func whateverMovesOthersSaysSo() throws {
        let b = try Bench.trip(), row = b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]]).clips, (one, two) = (row[0], row[1])
        let over = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "at": 0, "duration": 3, "lane": 1]).clip, word = b.ok(["op": "add_text", "text": "Rome", "at": 4, "duration": 1, "lane": 1]).clip
        let calls: [(op: String, id: ID, more: [String: JSON], says: String)] = [
            ("freeze_frame", over, ["at": 2, "duration": 3], "\(word) “Rome” to 0:07.00"), ("freeze_frame", one, ["at": 5, "duration": 1], "\(two) “street” to 0:07.00"),
            ("add_solid", "", ["color": "black", "after": .string(over), "duration": 2], "\(word) “Rome” to 0:06.00"), ("add_clip", "", ["media": .string(Material.sunset.path), "before": .string(two), "duration": 2], "\(two) “street” to 0:08.00"),
            ("duplicate", one, [:], "\(two) “street” to 0:12.00"), ("set", one, ["duration": 5], "\(two) “street” to 0:05.00"), ("set", one, ["speed": 2], "\(two) “street” to 0:03.00, \(word) “Rome” to 0:02.00"),
            ("trim", one, ["end": 5], "\(two) “street” to 0:05.00"), ("speed_ramp", one, ["points": [["at": 0, "speed": 1], ["at": 6, "speed": 2]]], "\(two) “street” to 0:04."),
            ("delete_clips", over, ["ripple": true], "\(word) “Rome” to 0:01.00"), ("swap", one, ["with": .string(two)], "\(over) “beach” to 0:03.00, \(word) “Rome” to 0:07.00"), ("replace_media", one, ["media": .string(Material.street.path)], "\(two) “street” to 0:03.00")]
        for x in calls {
            var j = x.more
            j["op"] = .string(x.op)
            if !x.id.isEmpty { j["clip"] = .string(x.id) }
            let r = b.ok(.object(j))
            #expect(r.warnings.contains { $0.hasPrefix("Because of that others moved as well: ") && $0.contains(x.says) }, "\(j): \(r.all)")
            b.ok(["op": "undo"])
        }
        // Where nobody else moved there is nothing to say; and in a batch the next step is written already.
        for j in [["op": "set", "clip": .string(two), "duration": 2], ["op": "duplicate", "clip": .string(word), "to": 7], ["op": "delete_clips", "clip": .string(word)], ["op": "batch", "commands": [["op": "duplicate", "clip": .string(one)]]]] as [JSON] {
            #expect(!b.ok(j).all.contains("others moved"), "\(j.string())")
            b.ok(["op": "undo"])
        }
        // A group is as long as what is in it, and a main lane that closes its gaps from now on does so at once.
        let long = b.ok(["op": "add_text", "text": "Long", "at": 5, "duration": 3, "lane": 2]).clip, group = b.ok(["op": "group", "clip": .string("\(one), \(long)")])
        #expect(group.warnings.contains("Because of that others moved as well: \(two) “street” to 0:08.00."), "\(group.all)")
        b.ok(["op": "undo"]); b.ok(["op": "update_project", "magnetic": false]); b.ok(["op": "move", "clip": .string(two), "to": 8])
        let closed = b.ok(["op": "update_project", "magnetic": true])
        #expect(closed.warnings.contains("Because of that others moved as well: \(two) “street” to 0:06.00."), "\(closed.all)")
    }

    /// Words that begin a moment before their picture go along when the one before it is deleted. Those over the deleted one stay, and that is told.
    @Test func wordsOfADeletedPicture() throws {
        let b = try Bench.colors(), hill = b.ok(["op": "add_text", "text": "Hill", "at": 1.8, "duration": 2, "lane": 2]).clip, r = b.ok(["op": "delete_clips", "clip": "c1"])
        #expect(try b.clip(hill).start == 0 && b.clip("c6").start == 0 && b.row().hasPrefix("c2 0-2, c3 2-4"), "\(r.all)")
        #expect(r.warnings.contains("c6 “Hello” lay over what was deleted and is still there.") && r.warnings.contains { $0.contains("others moved as well: c2 “Solid” to 0:00.00") }, "\(r.all)")
        b.ok(["op": "undo"])
        for j in [["op": "delete_clips", "clip": "c1, c6"], ["op": "batch", "commands": [["op": "delete_clips", "clip": "c1"], ["op": "delete_clips", "clip": "c6"]]], ["op": "delete_clips", "clip": "c5"]] as [JSON] {
            #expect(!b.ok(j).all.contains("still there"), "\(j.string())")
            b.ok(["op": "undo"])
        }
    }

    /// "Play everything after second 6 at half speed" was sent as a ramp for no clip. Which one is meant is said and not guessed.
    @Test func aRampForNoClip() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        let ids = try b.comp.clips.map(\.id), before = try b.comp.clips
        let r = b.no(["op": "speed_ramp", "points": [["time": 6, "speed": 0.5], ["time": 9, "speed": 0.5]]], "Say which “clip” it is about", "one speed for all of it is no ramp")
        #expect(r.message.contains(#"set {"clip": "\#(ids[1])", "set": {"speed": 0.5}}"#), "\(r.message)")
        b.no(["op": "speed_ramp", "style": "hero"], "speed_ramp needs “clip”")
        #expect(try b.comp.clips == before)
    }

    /// The third time it still said "twice", and who believed it took one back and was done.
    @Test func howOftenAPartIsThere() throws {
        let b = try Bench.trip(), beach: JSON = ["op": "add_clip", "media": .string(Material.beach.path)]
        for says in [nil, "twice now: c2 at", "3 times now: c2 and c3 were there before", "4 times now: c2–c4 were there before"] {
            let r = b.ok(beach).warnings.first { $0.hasPrefix("This part of m1 ") }
            #expect(says.map { r?.contains($0) == true } ?? (r == nil), "\(r ?? "-")")
        }
        // An overlay at the same place, with the same settings, is there once.
        let over: JSON = ["op": "add_clip", "media": "m1", "at": 1, "lane": 2, "scale": 40, "duration": 2], one = b.ok(over).clip, n = try b.comp.clips.count
        #expect(try b.ok(over).message.hasPrefix("Nothing was added: \(one) “beach” is there already, at 0:01.00–0:03.00 on lane 2.") && b.comp.clips.count == n)
        // Its lane was taken, both times. Nothing is said about the one that didn't come to be.
        let full: JSON = ["op": "add_clip", "media": "m1", "at": 1, "lane": 2], two = b.ok(full), again = b.ok(full)
        #expect(two.warnings.contains { $0.contains("Lane 2 is taken there") } && again.message.hasPrefix("Nothing was added: \(two.clip) ") && again.warnings.isEmpty, "\(again.all)")
    }

    /// For programs: whether a project is another way now. What is set once more isn't, whatever is rounded when it is saved, and it is no step to undo.
    @Test func changedOrNot() throws {
        let b = try Bench.colors(), fade: JSON = ["op": "animate", "clip": "c1", "property": "opacity", "from": 0, "to": 100, "duration": 0.7]
        #expect(b.ok(fade).changed == true && b.ok(fade).changed == false)
        b.ok(["op": "undo"])
        #expect(try b.clip("c1").prop("opacity").keys.isEmpty)
        #expect(b.ok(["op": "read_project"]).changed == false && b.no(["op": "set", "clip": "c99", "opacity": 5]).changed == false)
        let r = b.engine.run(["op": "create_project", "name": "New"], who: "tester")
        #expect(r.changed == true && CommandResult(json: r.json()).changed == true && CommandResult(json: ["ok": true, "message": "From an old one"]).changed == nil)
    }

    // MARK: Projects

    /// The name of an empty project sent once more took its shape, its frame rate and its color away.
    @Test func theSameProjectAgain() throws {
        let b = Bench()
        b.id = b.ok(["op": "create_project", "name": "City Night", "format": "vertical", "fps": 25, "background": "#223344"]).project ?? ""
        #expect(b.ok(["op": "create_project", "name": "City Night"]).warnings.isEmpty)
        #expect(try b.comp.width == 1080 && b.comp.height == 1920 && b.comp.fps == 25 && b.comp.background == RGBA(hex: 0x223344))
        let r = b.ok(["op": "create_project", "name": "City Night", "fps": 50])
        #expect(try b.comp.fps == 50 && b.comp.width == 1080 && r.warnings.contains { $0.contains("It had 25 fps before; undo brings that back.") }, "\(r.all)")
        b.ok(["op": "undo"])
        #expect(try b.comp.fps == 25)
        // With something on it nothing is changed, and what was asked for in vain is said.
        b.ok(["op": "add_solid", "color": "red", "duration": 2])
        let full = b.ok(["op": "create_project", "name": "City Night", "fps": 60])
        #expect(try b.comp.fps == 25 && full.warnings.contains { $0.contains("It has 25 fps, not 60.") && $0.contains(#"update_project {"project": "city-night", "fps": 60}"#) }, "\(full.all)")
        // “format” can have the rate in it, too, or nothing but that.
        let tall = Bench()
        tall.id = tall.ok(["op": "create_project", "name": "Trip", "format": "vertical"]).project ?? ""
        for (s, fps) in [("vertical 60fps", 60.0), ("50 fps", 50)] {
            let r = tall.ok(["op": "create_project", "name": "Trip", "format": .string(s)]), now = try tall.comp
            #expect(now.width == 1080 && now.height == 1920 && now.fps == fps && r.message.contains("1080×1920") && r.warnings.contains { $0.contains("fps before; undo") }, "\(s): \(r.all)")
        }
        tall.ok(["op": "add_solid", "color": "red", "duration": 2])
        #expect(tall.ok(["op": "create_project", "name": "Trip", "format": "25 fps"]).warnings == [#"It has 50 fps, not 25. To change that: update_project {"project": "trip", "fps": 25}."#])
        let c = Bench()
        c.id = c.ok(["op": "create_project", "name": "Rome", "format": "640x360"]).project ?? ""
        c.ok(["op": "add_solid", "color": "red", "duration": 2])
        #expect(c.ok(["op": "create_project", "name": "Rome", "background": "navy"]).warnings == [#"It has the background #000000, not navy. To change that: update_project {"project": "rome", "background": "navy"}."#])
    }

    /// “???” was the project “!!!”, and “C” was “C++”: without letters all names were the same.
    @Test func namesOfSignsAreNamesToo() throws {
        let b = Bench(), ids = ["!!!", "???", "C++", "C", "Rome!"].map { b.ok(["op": "create_project", "name": .string($0)]).project ?? "" }
        #expect(Set(ids).count == 5, "\(ids)")
        // An id that isn't all of the name doesn't stand for it.
        #expect(b.ok(["op": "list_projects"]).message.contains("\(ids[2]) “C++” ") && b.no(["op": "read_project", "project": "Paris"], "Projects: ").message.contains("\(ids[2]) (“C++”)"))
        for (name, i) in [("???", 1), ("c++", 2), ("c", 3), ("rome", 4)] { #expect(b.ok(["op": "create_project", "name": .string(name)]).project == ids[i], "\(name)") }
    }

    /// What was said already is answered as nothing new: a place in percent, a switch, a preset, a mask of an effect.
    @Test func whatIsSoAlready() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_effect", "clip": "c2", "effect": "glow"])
        b.ok(["op": "add_mask", "clip": "c2", "shape": "ellipse"])
        for call: JSON in [["op": "set", "clip": "c6", "set": ["position": "50%, 80%"]], ["op": "set_effect", "clip": "c2", "effect": "glow", "enabled": true], ["op": "set_effect", "clip": "c2", "effect": "glow", "preset": "Dreamy"],
                           ["op": "set_effect", "clip": "c2", "effect": "glow", "mask": .string(try b.clip("c2").masks[0].id)], ["op": "set_effect", "clip": "c2", "effect": "glow", "enabled": false]] {
            b.ok(call)
            let n = try b.project.log.count, r = b.ok(call)
            #expect(try r.message.hasPrefix("Nothing to change: ") && b.project.log.count == n, "\(call.string()) \(r.all)")
        }
        #expect(b.ok(["op": "set_effect", "clip": "c2", "effect": "glow", "enabled": true]).message.hasSuffix(": on."))
        // Of all clips those are meant that can have it, the second time as well.
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"]).clip
        b.ok(["op": "set", "clip": "all", "set": ["opacity": 80]])
        let again = b.ok(["op": "set", "clip": "all", "set": ["opacity": 80]])
        #expect(again.message.hasPrefix("Nothing to change: ") && !again.message.contains(song), "\(again.all)")
        b.no(["op": "set", "clip": "c2, \(song)", "set": ["opacity": 80]], "\(song) “song” is an audio clip and has no “opacity”")
        // Whatever the command is, what it says is told as something that was so before.
        for call: JSON in [["op": "set_mask", "clip": "c2", "set": ["feather": 20]], ["op": "apply_motion", "clip": "c6", "motion": "Fade In"], ["op": "animate", "clip": "c3", "property": "scale", "from": 100, "to": 120],
                           ["op": "set_lane", "lane": 1, "name": "Words"], ["op": "duck_music"], ["op": "apply_look", "clip": "c4", "look": "warm"]] {
            let first = b.ok(call).message
            b.ok(["op": "add_markers", "at": 1])
            let n = try b.project.log.count, r = b.ok(call)
            #expect(try !first.contains("Nothing") && r.message == "Nothing to change, it is like that already: \(first)" && b.project.log.count == n, "\(call.string()) \(r.all)")
        }
        #expect(!b.ok(["op": "batch", "commands": [["op": "delete_clips", "clip": .string(song)], ["op": "set_lane", "lane": 1, "name": "Words"]]]).message.hasPrefix("Nothing"))
    }

    /// “It is like that already” was the answer to a call that didn't say like what.
    @Test func whatToChangeHasToBeSaid() throws {
        let b = try Bench.trip()
        for j: JSON in [["op": "update_project"], ["op": "update_project", "name": " "]] { b.no(j, "Say what to change: “name”, “format”", "“background”") }
        #expect(b.ok(["op": "update_project", "fps": 30]).message == "Nothing to change: it is like that already.")
        // What is told as a change is one that undo takes back.
        b.ok(["op": "add_solid", "color": "red", "duration": 4])
        b.ok(["op": "update_project", "range": "1-2", "notes": "About Rome"])
        for j: JSON in [["shutter": 180], ["range": "0:01-0:02"], ["notes": "About Rome"]] { #expect(b.ok(.object(["op": "update_project"].merging(j.object ?? [:]) { $1 })).message.hasPrefix("Nothing to change"), "\(j)") }
        let some = b.ok(["op": "check", "quick": true]).message, out = b.ok(["op": "export_video", "file": .string(b.folder.path + "/part"), "size": "64x36"])
        #expect(some.contains("- Only 0:01.00–0:02.00 of it is written to a file") && some.contains("Is it as it was asked for: 1 s long,"), "\(some)")
        #expect(out.message.contains("(1 s, ") && out.warnings == ["Only 0:01.00–0:02.00 of it is in the file, because the “range” of the project is 0:01.00–0:02.00."], "\(out.all)")
        #expect(b.ok(["op": "export_video", "file": .string(b.folder.path + "/part 2"), "size": "64x36", "from": 0, "to": 0.5]).warnings.isEmpty)
        // A part that lies behind the end leaves nothing to export.
        #expect(b.ok(["op": "update_project", "range": "5-6"]).warnings == ["The video ends at 0:04.00, so there is nothing in that part yet."])
        let none = b.ok(["op": "check", "quick": true]).message
        #expect(none == "1 problem in “Trip”:\n- Nothing of it can be exported: the “range” of the project begins at 0:05.00, and the video ends at 0:04.00. → update_project {\"range\": \"all\"}", "\(none)")
        b.no(["op": "export_video", "file": .string(b.folder.path + "/part 3")], "There is nothing to export: the “range” of the project is 0:05.00–0:06.00, and the video ends at 0:04.00.", #"update_project {"project": "trip", "range": "all"}"#)
        #expect(b.ok(["op": "update_project", "range": "all"]).message == "Changed range: everything." && b.ok(["op": "update_project", "range": "all"]).message.hasPrefix("Nothing to change"))
        // The one of a group can't be seen or changed from here, so it holds nothing back.
        b.ok(["op": "group_clips", "clips": "all", "name": "Intro"])
        let group = try #require(try b.project.comps.first { $0.name == "Intro" }?.id)
        try b.engine.host.edit("trip", who: "t") { p in (p.edit(group) { ($0.rangeIn, $0.rangeOut) = (5, 6) }, "Range") }
        #expect(b.ok(["op": "export_video", "comp": .string(group), "file": .string(b.folder.path + "/part 4"), "size": "64x36"]).all.contains("(4 s, "))
        // Two projects of one name can only be told apart by their ids.
        b.ok(["op": "create_project", "name": "Beta"])
        #expect(b.ok(["op": "update_project", "project": "beta", "name": "Trip"]).warnings == ["Another project is called “Trip” as well: trip. For this one say its id, beta."])
    }

    /// Everything was taken back with undo, and then the clips were asked for that "had been there from the start".
    @Test func emptiedByUndo() throws {
        let b = try Bench.trip(), t = Talk(b)
        for c in ["red", "green"] { _ = t.call("add_solid", ["project": "trip", "color": .string(c), "duration": 2]) }
        _ = t.call("undo", ["project": "trip"]); _ = t.call("undo", ["project": "trip"])
        let r = t.call("read_project", ["project": "trip"]).text
        #expect(r.hasPrefix(#"The timeline is empty, and 2 steps were taken back with undo. To have them back: redo {"project": "trip", "steps": 2}."#), "\(r)")
        _ = t.call("redo", ["project": "trip", "steps": 2])
        #expect(try b.comp.clips.count == 2)
        #expect(!t.call("read_project", ["project": "trip"]).text.contains("undo"))
        // They were deleted before that: redo goes as far as they were there.
        _ = t.call("delete_clips", ["project": "trip", "clip": "all"])
        for _ in 0..<3 { _ = t.call("undo", ["project": "trip"]) }
        #expect(t.call("read_project", ["project": "trip"]).text.contains(#"To have them back: redo {"project": "trip", "steps": 2}."#))
        _ = t.call("redo", ["project": "trip", "steps": 2])
        #expect(try b.comp.clips.count == 2)
    }

    // MARK: Done or not

    /// “No problems found” was read as "everything that was asked for is there". Now it says what there is.
    @Test func aCheckTellsWhatIsInIt() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_transition", "clip": "all", "transition": "crossfade"])
        b.ok(["op": "add_transition", "transition": "fade to black", "at": "end"])
        b.ok(["op": "add_effect", "clip": "c2", "effect": "vhs"])
        let r = b.ok(["op": "check"]).message
        #expect(r.hasPrefix("Nothing is broken in “Trip”."), "\(r)")
        for w in ["- 10 s long, 640×360.", "c2 “Solid” 2 s (VHS Tape)", "- On the cuts: Cross Dissolve at all 4.", "- It fades to black in its last 1 s.", "- Words: “Hello” (c6) 0:00.00–0:02.00.", "- Music and other sounds: none.", "Is it as it was asked for: 10 s long, with these pictures, cuts, words and sounds? Then it is done:", #"export_video {"project": "trip"}"#] { #expect(r.contains(w), "“\(w)” is missing in: \(r)") }
        // One plain cut among others was forgotten. It is asked for with its call, and that call does it.
        b.ok(["op": "remove_transition", "clip": "c3", "side": "start"])
        let plain = b.ok(["op": "check"]).message, fix = #"add_transition {"project": "trip", "transition": "crossfade", "clip": "c3"}"#
        #expect(plain.contains("Is something missing that was asked for?\n- The cut at 0:04.00 is plain, and the others have Cross Dissolve: \(fix) puts it there.\nWhen nothing is missing any more, the video is done:"), "\(plain)")
        b.ok(["op": "add_transition", "clip": "c3", "transition": "crossfade"])
        #expect(!b.ok(["op": "check"]).message.contains("is plain"))
        // Every second one is a choice.
        for k in ["c2", "c4"] { b.ok(["op": "remove_transition", "clip": .string(k), "side": "start"]) }
        #expect(!b.ok(["op": "check"]).message.contains("Is something missing"))
        b.ok(["op": "add_transition", "clip": "all", "transition": "crossfade"])
        // What is broken comes first, and then nobody is told to export.
        for (at, color) in [(4, "white"), (4.5, "yellow")] as [(Double, String)] { b.ok(["op": "add_text", "text": "Same", "at": .number(at), "duration": 2, "color": .string(color), "position": "0, 0"]) }
        let twice = b.ok(["op": "check"]).message
        #expect(!twice.hasPrefix("Nothing is broken") && twice.contains("say the same at the same time, one over the other") && twice.contains("delete_clips {") && !twice.contains("the video is done"), "\(twice)")
        // What a list needs that is asked for by a program.
        #expect(try b.ok(["op": "read_project"]).data["lacks"]?.array?.compactMap { $0["what"]?.text } == ["music"])
        #expect(try Bench.trip().ok(["op": "read_project"]).data["lacks"]?.array?.compactMap { $0["what"]?.text } ?? [] == ["music", "words"])
    }

    /// “It fades out in its last 1 s” was said where only a small picture did, and a video at volume 0 was heard.
    @Test func aCheckNamesWhatFadesAndSounds() throws {
        let b = try Bench.trip()
        for _ in 0..<2 { b.ok(["op": "add_clip", "media": .string(Material.beach.path)]) }
        b.ok(["op": "add_text", "text": "Hello", "at": 0, "duration": 2])
        let c = try b.comp, all = Timeline.lane(0, of: c), end = c.duration, small = b.ok(["op": "add_solid", "color": "red", "at": .number(end - 1), "duration": 1, "width": 90, "height": 90, "lane": 3]).clip, word = try #require(c.clips.first { $0.kind == .text }?.id)
        b.ok(["op": "add_transition", "clip": .string(word), "side": "start", "transition": "crossfade"])
        b.ok(["op": "add_transition", "clip": .string(small), "side": "end", "transition": "crossfade"])
        b.ok(["op": "set", "clip": .string(all[0].id), "set": ["volume": 0]])
        let r = b.ok(["op": "check", "quick": true]).message
        #expect(!r.contains("It fades") && r.contains("“Hello” (\(word)) 0:00.00–0:02.00 (fades in)") && r.contains("- Pictures on other lanes: \(small) “") && r.contains(" (fades out).") && r.contains("- Music and other sounds: none, only what \(all[1].id) recorded."), "\(r)")
        b.ok(["op": "add_transition", "transition": "fade to black", "at": "end"])
        #expect(b.ok(["op": "check", "quick": true]).message.contains("- It fades to black in its last 1 s."))
    }

    /// In a group the song and the words were gone from the list, and the call that was offered instead put the song on once more.
    @Test func aCheckLooksIntoGroups() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "blue", "duration": 6, "name": "Blue"])
        b.ok(["op": "add_text", "text": "Hello", "at": 1, "duration": 2])
        b.ok(["op": "add_text", "text": "Late", "at": 5, "duration": 1])
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end", "fadeOut": 2])
        let c = try b.comp, blue = c.clips[0].id, song = try #require(c.clips.first { $0.kind == .audio }), hello = try #require(c.clips.first { $0.says == "Hello" }?.id), late = try #require(c.clips.first { $0.says == "Late" }?.label)
        b.ok(["op": "group", "clip": "all", "name": "Everything"])
        let k = try b.comp.clips[0], g = k.label
        var r = b.ok(["op": "check", "quick": true]).message
        for w in ["- Pictures: \(g) 6 s (with \(blue) “Blue” in it).", "“Hello” (\(hello) in \(g)) 0:01.00–0:03.00", "“Late”", "\(song.label) in \(g) 0:00.00–0:06.00 (fading out in its last 2 s)."] { #expect(r.contains(w), "\(w): \(r)") }
        #expect(try b.ok(["op": "read_project"]).data["lacks"]?.array?.isEmpty ?? false)
        // Only what is shown of the group counts, and what isn't is named. Nor counts what is heard of a silent one.
        b.ok(["op": "trim", "clip": "all", "duration": 4]); b.ok(["op": "move", "clip": "all", "to": 1, "lane": 1]); b.ok(["op": "add_solid", "color": "green", "duration": 6, "at": 0, "lane": 0])
        r = b.ok(["op": "check", "quick": true]).message
        #expect(r.contains("“Hello” (\(hello) in \(g)) 0:02.00–0:04.00.") && r.contains("- There, but not seen: \(late) in \(g) (\(k.id) plays only 0:00.00–0:04.00 of that group).") && r.contains("\(song.label) in \(g) 0:01.00–0:05.00."), "\(r)")
        // Backwards the end comes first: “Late” from 5 to 6 s is seen in the first second.
        b.ok(["op": "trim", "clip": .string(k.id), "duration": 6]); b.ok(["op": "reverse", "clip": .string(k.id)])
        r = b.ok(["op": "check", "quick": true]).message
        for w in ["“Hello” (\(hello) in \(g)) 0:04.00–0:06.00 (reversed)", " in \(g)) 0:01.00–0:02.00 (reversed)", "\(song.label) in \(g) 0:01.00–0:07.00."] { #expect(r.contains(w), "\(w): \(r)") }
        b.ok(["op": "trim", "clip": .string(k.id), "end": 6]); b.ok(["op": "set", "clip": .string(k.id), "set": ["volume": 0, "opacity": 0]])
        r = b.ok(["op": "check", "quick": true]).message
        for w in ["- Music and other sounds: none.", "- Words: none.", "- There, but not seen: \(g) (at 0% opacity)."] { #expect(r.contains(w), "\(w): \(r)") }
    }

    /// Twelve of fourteen files stood in the call that was offered, and nobody missed the others.
    @Test func manyFilesAreAllInTheNextCall() throws {
        let b = try Bench.trip(), t = b.engine.tools
        var p = try b.project
        for i in 1...15 { var m = try t.probe((i == 15 ? Material.song : Material.sunset).path); m.id = "m\(i)"; m.name = "file\(i)"; p.media.append(m) }
        #expect(Show.next(p)?.hasPrefix(#"Next: add_clip {"project": "trip", "media": "m1–m14, m15"} puts them on the timeline, one after the other, with the song under them."#) ?? false, "\(Show.next(p) ?? "")")
        try b.store.save(p)
        #expect(b.ok(["op": "add_clip", "media": "m1–m14, m15", "duration": 1]).clips.count == 15)
        #expect(try b.comp.duration == 14)
        // Of two sounds only one can be the song.
        p.media[1] = p.media[14]; p.media[1].id = "m2"; p.media[1].name = "wind"; p.media.removeSubrange(3..<14)
        #expect(Show.next(p)?.contains(#""media": "m1, m3, m2"} puts them on the timeline, one after the other, with m2 “wind” under them. Not in it: m15 “file15”."#) ?? false, "\(Show.next(p) ?? "")")
    }

    /// Words on a hidden lane and a song that was muted were “none”, so they were added a second time.
    @Test func aCheckTellsWhatIsThereUnseen() throws {
        let b = try Bench.colors(), song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"]).clip, over = b.ok(["op": "add_solid", "color": "red", "at": 0, "duration": 10, "lane": 2]).clip
        b.ok(["op": "set", "clip": .string(song), "set": ["muted": true]]); b.ok(["op": "set_lane", "lane": 1, "hidden": true]); b.ok(["op": "set", "clip": .string(over), "set": ["enabled": false]])
        let r = b.ok(["op": "check", "quick": true]).message
        #expect(r.contains("- Words: none.") && !r.contains("breaks off"), "\(r)")
        for w in ["c6 “Hello” (lane 1 is hidden)", "\(song) “song” (muted)", "\(over) “Solid” (switched off)"] { #expect(r.contains(w), "\(w): \(r)") }
        // One that is on alone leaves the others out.
        b.ok(["op": "delete_clips", "clip": "c6"]); b.ok(["op": "set", "clip": .string(over), "set": ["enabled": true, "solo": true]])
        let alone = b.ok(["op": "check", "quick": true]).message
        #expect(alone.contains("- There, but not heard: \(song) “song” (muted)."), "\(alone)")
        #expect(alone.contains("- Pictures on other lanes: \(over) “Solid”") && alone.contains(" (only \(over) is seen, because of “solo”)"), "\(alone)")
        // Clips that aren't seen have no cuts between them.
        b.ok(["op": "set", "clip": .string(over), "set": ["solo": false]])
        #expect(b.ok(["op": "check", "quick": true]).message.contains("All 4 cuts are plain ones.") && !alone.contains("plain"), "\(alone)")
        b.ok(["op": "set_lane", "lane": 0, "hidden": true])
        let dark = b.ok(["op": "check", "quick": true]).message
        #expect(!dark.contains("plain") && dark.contains("(the main lane is hidden)"), "\(dark)")
    }

    /// All looks were “ChimeraFX Look”, whichever had been asked for.
    @Test func looksByTheirNames() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "blue", "duration": 2])
        let look = try #require(b.ok(["op": "apply_look", "clip": "c1", "look": "noir"]).message.split(separator: "“").last?.prefix { $0 != "”" }).description
        #expect(b.ok(["op": "check", "quick": true]).message.contains("2 s (the look “\(look)”)"))
        #expect(b.ok(["op": "read_project"]).message.contains("“\(look)” (ChimeraFX Look)"))
        for name in [look, "noir", "ChimeraFX Look"] { b.ok(["op": "set_effect", "clip": "c1", "effect": .string(name), "settings": ["strength": .num(name.count)]]) }
    }

    /// "format": "vertical" for a video that isn't: the file came out as it was, or with bars.
    @Test func theShapeOfAFile() throws {
        let b = try Bench.colors(), out = b.folder.appendingPathComponent("a.mp4").path
        for s in ["vertical", "Instagram Reels"] { b.no(["op": "export_video", "format": .string(s)], "“Trip” is 640×360, so its file can't be “\(s)”", #"update_project {"project": "trip", "format": "1080x1920"}"#) }
        let r = b.ok(["op": "export_video", "file": .string(out), "size": "360x640", "to": 0.2])
        #expect(r.warnings.contains { $0.contains("360×640 has another shape than the video (640×360), so the file has bars at the top and the bottom") }, "\(r.all)")
        #expect(b.ok(["op": "export_video", "file": .string(out), "size": "320x180", "to": 0.2, "overwrite": true]).warnings.allSatisfy { !$0.contains("bars") })
        #expect(b.ok(["op": "export_video", "file": .string(out), "format": "landscape", "to": 0.2, "overwrite": true]).ok)
    }

    /// "1080" came out as 1080×608, "20MB" as 20×12 pixels, and "4:3" made the picture larger.
    @Test func howLargeAFileIs() throws {
        let wide = Comp(id: "a", name: "a", width: 1920, height: 1080, fps: 30), tall = Comp(id: "b", name: "b", width: 1080, height: 1920, fps: 30), old = Comp(id: "c", name: "c", width: 640, height: 480, fps: 30)
        for (s, c, w, h) in [("1080", wide, 1920, 1080), ("720", wide, 1280, 720), ("900", wide, 900, 506), ("0.5", wide, 960, 540), ("1080", tall, 1080, 1920), ("1920", tall, 1080, 1920), ("720p", tall, 720, 1280), ("2x", old, 1280, 960), ("4:3", old, 640, 480), ("classic", old, 640, 480),
                             ("1920x1080 landscape", wide, 1920, 1080), ("4k 16:9", wide, 3840, 2160), ("hd 1280x720", wide, 1280, 720), ("1280:720", wide, 1280, 720), ("960 px wide", wide, 960, 540), ("720 pixels", wide, 1280, 720), ("360", tall, 360, 640), ("original size", old, 640, 480),
                             ("1080p (Full HD)", tall, 1080, 1920), ("HD 720p", tall, 720, 1280), ("1080p, high quality", tall, 1080, 1920), ("1080p 30 fps", tall, 1080, 1920), ("4K Ultra HD", tall, 2160, 3840), ("9:16 1080p", tall, 1080, 1920), ("720p portrait", tall, 720, 1280), ("16:9 720p", wide, 1280, 720)] as [(String, Comp, Int, Int)] {
            let r = try Output.size(s, c)
            #expect(r.w == w && r.h == h, "\(s) of \(c.width)×\(c.height): \(r)")
        }
        for s in ["50", "20", "8mbps", "20mbps", "1080x", "3%"] { #expect(throws: CommandError.self) { try Output.size(s, wide) } }
        // So many megabytes a second say nothing about the whole file.
        #expect(Output.megabytes("1080p 5mb/s") == nil && Output.megabytes("8 Mbps") == nil && Output.megabytes("1080p, max 20 MB") == 20)
        let b = try Bench.colors(), u = b.folder.appendingPathComponent("a.mp4")
        let r = b.ok(["op": "export_video", "file": .string("\"\(b.folder.path)/a.avi\""), "format": "video/mp4", "size": "20MB", "quality": "best", "to": 0.2])
        #expect(r.warnings == ["“20MB” says how large the file may be, so it was read as \"max_mb\": 20.", "The file ends in .mp4 instead of .avi, to fit what is in it."], "\(r.all)")
        #expect(try MediaProbe.inspect(u).width == 640)
        #expect(b.ok(["op": "export_video", "file": .string(u.path), "size": 720, "to": 0.2, "overwrite": true]).warnings == ["“720” was read as 720p, which is 1280×720 here."])
        b.no(["op": "export_video", "file": .string(u.path), "max_mb": "1 KB"], "don't fit into a file")
        b.no(["op": "export_video", "size": 50], #"For 50% of the frame: export_video {"project": "trip", "size": "50%"}. For a file of 50 MB: export_video {"project": "trip", "max_mb": 50}."#)
        #expect(b.ok(["op": "export_video", "file": .string(u.path), "quality": 180, "to": 0.2, "overwrite": true]).warnings == ["“180” was read as 180 pixels wide, which is 180×102 here."])
        // Of two things that are said in one text none gets lost.
        let both = b.ok(["op": "export_video", "file": .string(u.path), "size": "720p60 (max 20 MB)", "to": 0.2, "overwrite": true]).warnings
        #expect(both == ["“720p60 (max 20 MB)” was read as \"size\": \"720p60\" and \"max_mb\": 20.", "“720p60” was read as “720p” with 60 frames per second."], "\(both)")
        #expect(try MediaProbe.inspect(u).width == 1280 && MediaProbe.inspect(u).fps == 60)
        b.no(["op": "export_video", "size": "9:16 1080p"], #"For 1080p in the shape it has: export_video {"project": "trip", "size": "1080p"}. For the other shape change the project first: update_project {"project": "trip", "format": "1080x1920"}."#)
        b.no(["op": "export_video", "size": 2], #"For 2 times the size of the frame: export_video {"project": "trip", "size": "2x"}. For a file of 2 MB: export_video {"project": "trip", "max_mb": 2}."#)
        // What is said beside a shape counts as well.
        #expect(b.ok(["op": "export_video", "file": .string(u.path), "format": "landscape", "quality": "small", "max_mb": 3, "to": 0.2, "overwrite": true]).warnings.isEmpty)
    }

    /// The picture at "50%" was called trip-50s.png, and frames that got a folder of their own were somewhere else than the answer said.
    @Test func filesAreWhereTheAnswerSays() throws {
        let b = try Bench.colors(), folder = b.folder.appendingPathComponent("keep"), notes = folder.appendingPathComponent("notes.txt")
        #expect(b.ok(["op": "render_frame", "at": "50%", "file": true, "width": 64]).message.contains("/trip-5s"))
        // In a folder every moment is a file of its own.
        for (at, name) in [(1, "trip-1s.png"), (2.5, "trip-2.5s.png"), ("1, 2.5", "trip-1s-2.5s.png")] as [(JSON, String)] { #expect(b.ok(["op": "render_frame", "at": at, "file": .string(b.folder.path + "/stills/"), "width": 64]).message.contains("/stills/\(name).")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.folder.path + "/stills").count == 3)
        for (more, name) in [(["output_dir": .string(b.folder.path), "filename": "Two words"], "Two words.mp4"), (["folder": .string(b.folder.path + "/")], "trip.mp4")] as [([String: JSON], String)] {
            #expect(b.ok(.object(["op": "export_video", "to": 0.1].merging(more) { $1 })).data["file"]?.text == b.folder.path + "/" + name)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Mine".utf8).write(to: notes)
        let r = b.ok(["op": "export_video", "file": .string(folder.path), "format": "png", "to": 0.1, "overwrite": true]), place = try #require(r.data["file"]?.text)
        #expect(try r.message.contains(" to \(place) (") && FileManager.default.contentsOfDirectory(atPath: place).count == 3 && String(contentsOf: notes, encoding: .utf8) == "Mine", "\(r.all)")
        // The same call again replaces those and nothing else; without “overwrite” they stay, too. An empty folder is taken as it is.
        #expect(b.ok(["op": "export_video", "file": .string(folder.path), "format": "png", "to": 0.2, "overwrite": true]).data["file"]?.text == place)
        #expect(b.ok(["op": "export_video", "file": .string(folder.path), "format": "png", "to": 0.1]).data["file"]?.text == place + " 2")
        // Frames from another day are only replaced by their own name.
        let old = folder.appendingPathComponent("Trip frames 2").path, new = try Bench.colors()
        let kept = new.ok(["op": "export_video", "file": .string(folder.path), "format": "png", "to": 0.1, "overwrite": true])
        #expect(kept.data["file"]?.text == place + " 3" && kept.warnings.contains { $0.contains("To replace it: export_video {") && $0.contains("\"file\": \"\(place)\"") }, "\(kept.all)")
        #expect(new.ok(["op": "export_video", "file": .string(old), "format": "png", "to": 0.1, "overwrite": true]).data["file"]?.text?.hasSuffix("/Trip frames 2") == true)
        let empty = b.folder.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try Data().write(to: empty.appendingPathComponent(".DS_Store"))
        let e = b.ok(["op": "export_video", "file": .string(empty.path), "format": "png", "to": 0.1])
        #expect(try e.warnings.isEmpty && FileManager.default.contentsOfDirectory(atPath: empty.path).count == 3 && FileManager.default.contentsOfDirectory(atPath: folder.path).count == 4, "\(e.all)")
    }
}
