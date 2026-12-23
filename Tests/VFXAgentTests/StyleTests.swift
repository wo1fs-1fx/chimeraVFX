import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXRender

/// Looks, effects and movements in people's own words.
struct StyleTests {
    /// (The library is there once an engine is.)
    init() { _ = Bench() }
    private func names(_ text: String, exact: Bool = false) -> [String] { Style.read(text, exact: exact).parts.map(\.name) }

    /// The table names things of the library: every one of them has to be there.
    @Test func allOfTheTableExists() {
        #expect(Style.all.count > 80)
        for l in Style.all { #expect(l.parts == l.wanted, "\(l.line)") }
    }

    /// And every phrase does something to a clip. A storm of rain and lightning had come to nothing.
    @Test func allOfTheTableDoesSomething() throws {
        let b = try Bench.full()
        for l in Style.all where !l.line.contains("normal speed") {
            let words = l.line.components(separatedBy: ": ")[1].components(separatedBy: ", ")[0], was = try b.comp
            let r = b.ok(["op": "style", "clip": "c1", "style": .string(words)])
            // (“warmer” only means itself.)
            #expect(try b.comp != was && [" → ", "."].contains { r.message.hasPrefix("c1 “beach”: \(words)\($0)") }, "\(words): \(r.message)")
            b.ok(["op": "undo"])
            #expect(try b.comp == was, "\(words)")
        }
    }

    @Test func plainWords() {
        #expect(names("old camcorder, slow push in, a bit warmer, snow") == ["Camcorder", "Slow Push In", "warmer", "Snow"])
        for (words, name) in [("dreamy", "Dream Diary"), ("like van gogh", "Oil Paint"), ("cyberpunk", "Neon Noir"), ("a soft glow", "Glow"), ("zoom out slowly", "Slow Pull Out"), ("make it warm", "Honey Hour"),
                              ("slightly darker", "darker"), ("portrait mode", "Blur Background"), ("lego", "Toy Bricks"), ("VHS", "VHS Tape"), ("falling leaves", "Autumn Leaves"), ("white petals", "White Wedding"), ("heavy snow", "Snow (Blizzard)"), ("gold confetti", "Confetti (Gold)"), ("ash", "Falling Ash"), ("blurred bars", "Fill the Bars"), ("fill the black bars with a blurred copy of the video", "Fill the Bars"), ("fill the bars on the sides with a blurred background", "Fill the Bars"), ("bars filled with a blurred copy", "Fill the Bars"), ("a blurred copy of it behind the black bars", "Fill the Bars"), ("blur fill", "Fill the Bars"), ("fill the frame with a blurred copy of the video", "Fill the Bars")] { #expect(names(words) == [name], "\(words): \(names(words))") }
        // What is left out is said, and what is unknown.
        let r = Style.read("no grain, just the VHS, and flurb")
        #expect(r.parts.map(\.name) == ["VHS Tape"] && r.without.map(\.name) == ["Film Grain"] && r.unknown == ["flurb"])
        // How much
        #expect(Style.read("slightly darker").parts[0].ops[0]["exposure"] == -15 && Style.read("much darker").parts[0].ops[0]["exposure"] == -51)
    }

    /// What is said about a style is done, too: how strong it is, and what is to be seen of it.
    @Test func detailsOfAStyle() throws {
        func ops(_ s: String, _ exact: Bool = false) -> [[String: JSON]] { Style.read(s, exact: exact).parts.flatMap(\.ops) }
        func set(_ s: String, _ exact: Bool = false) -> JSON? { ops(s, exact).last?["settings"] }
        for s in ["old VHS tape with strong tracking errors", "VHS with strong tracking", "vhs, strong tracking errors", "VHS, with really bad tracking problems"] { #expect(set(s) == ["tracking": 78], "\(s)") }
        #expect(set("make it look like an old VHS tape with strong tracking errors and write SALE on it", true) == ["tracking": 78])
        #expect(set("VHS without tracking errors and noise") == ["tracking": 0, "noise": 0] && set("CRT with less curve and no flicker") == ["curve": 18, "flicker": 0])
        #expect(Style.read("VHS with 20% tracking and 30% noise").spare.isEmpty && Style.read("VHS with 20% banana").spare == ["20", "banana"])
        #expect(set("VHS with noise at 80%") == ["noise": 80] && set("VHS with 20% noise") == ["noise": 20] && set("VHS with bleeding colors") == ["bleed": 71])
        // A number in front of a setting is that setting's, with its unit and without one, and no word of it is left over. In another unit nothing is set.
        for (s, values) in [("glow with 20 px radius", ["radius": 20]), ("glow with a radius of 20 px", ["radius": 20]), ("glow, a 20px radius", ["radius": 20]), ("glow, radius 20 px", ["radius": 20]), ("blur with 10 px radius", ["radius": 10]), ("blur with a 10px radius", ["radius": 10]),
                            ("rounded corners with 40 px radius", ["radius": 40]), ("white outline with 8 px width", ["color": "#FFFFFF", "width": 8]), ("vhs with 80 noise", ["noise": 80]), ("vhs, 80 noise", ["noise": 80]), ("vhs with 80 noise and 20% bleed", ["noise": 80, "bleed": 20]), ("vhs 50 noise 80", ["noise": 80])] as [(String, [String: JSON])] {
            #expect(set(s) == .object(values) && Style.read(s).spare == (s == "vhs 50 noise 80" ? ["50"] : []), "\(s): \(String(describing: set(s))) \(Style.read(s).spare)")
        }
        #expect(set("glow with 20 px amount") == nil && set("vhs with 3 lines") == nil && Style.read("glow with 20 px amount").spare == ["20", "px", "amount"])
        // How much of all of it. (Half of a shaken picture over one that isn't would show everything twice.)
        #expect(set("strong glow") == ["amount": 170] && set("soft glow") == ["amount": 40] && set("glow at 50%") == ["mix": 50] && set("glow 200%") == ["amount": 200])
        #expect(set("soft shadow") == ["soft": 48] && set("a very soft shadow") == ["soft": 64] && set("subtle shadow") == ["opacity": 29] && set("soft vignette") == ["amount": 29])
        #expect(set("a really old VHS tape") == ["wear": 85] && set("subtle camera shake") == ["amount": 40] && set("camera shake at 50%") == ["amount": 50] && set("glitch, really heavy") == ["amount": 94])
        #expect(ops("20% brighter")[0]["exposure"] == 20 && ops("darker by 20%")[0]["exposure"] == -20)
        #expect(ops("worn out CRT screen")[0]["preset"] == "Worn Out")
        // What stands behind belongs to the last one before it, and another style is one of its own.
        let all = Style.read("film grain and VHS with strong tracking errors and snow").parts
        #expect(all.map(\.name) == ["Film Grain", "VHS Tape", "Snow"] && all[0].details.isEmpty && all[1].details == ["tracking error 78%"] && all[2].details.isEmpty)
        #expect(names("old camcorder with heavy shake") == ["Camcorder", "Camera Shake"] && names("VHS and a bit of noise") == ["VHS Tape", "Film Grain"])
        // In a sentence about other things nothing else is meant by it, and an amount of something else isn't one of a style.
        for s in ["is there a way to make it look like VHS", "VHS look, and write SALE with big letters", "make the title 50% bigger and add VHS", "VHS for 5 seconds"] { #expect(set(s, true) == nil, "\(s)") }
        // Nothing is dropped in silence.
        #expect(Style.read("VHS from my basement").spare == ["basement"] && Style.read("an old VHS look, please").spare.isEmpty)
        let b = try Bench.colors()
        let r = b.ok(["op": "style", "clip": "c1", "style": "VHS from my basement with strong tracking errors"]), e = try #require(b.clip("c1").effects.last)
        #expect(e.type == "vhs" && e.params["tracking"]?.value.number == 78 && r.message.contains("with tracking error 78%") && r.warnings.contains { $0.contains("“basement” was left out") })
    }

    /// In a sentence about other things, everyday words are only a style when they are said like one.
    @Test func inWholeSentences() {
        for (words, all) in [("make this a 6 second vertical clip, slow push in, VHS look, and write SALE on it", ["Slow Push In", "VHS Tape"]), ("turn it upside down in black and white", ["upside down", "Black & White"]),
                             ("add snow", ["Snow"]), ("now make it a vertical video with falling leaves, 6 seconds", ["Autumn Leaves"]), ("my clip of leaves in the wind", []), ("with red snow and neon rain", ["Snow", "Neon Rain"]), ("a montage of my snow trip clips", []), ("a cool edit of my party", []), ("with snow and rain", ["Snow", "Rain"]), ("snow and rain in rome", []), ("a summer night party video", []), ("a slow pan left", ["Pan Left"]), ("the sound of rain in my old house", []), ("make a video of a warm summer night", []),
                             ("mirror it and add a VHS look", ["mirrored", "VHS Tape"])] as [(String, [String])] { #expect(names(words, exact: true) == all, "\(words): \(names(words, exact: true))") }
        for words in ["without the snow", "take the snow out", "get rid of the snow", "turn off the snow"] {
            let r = Style.read(words, exact: true)
            #expect(r.parts.isEmpty && r.without.map(\.name) == ["Snow"], "\(words)")
        }
    }

    /// What comes and goes is a movement, whatever effect has such a word among its tags: “fade” was a Gradient Blur, “bounce in” a Beat Pulse.
    @Test func comingAndGoingIsAMovement() throws {
        for (words, name) in [("fade", "Fade In"), ("fades in", "Fade In"), ("fade away", "Fade Out"), ("slide in", "Slide from Left"), ("fly in from the right", "Slide from Right"), ("bounce in", "Pop"), ("dissolve", "Cross Dissolve"), ("fade to black", "Fade to Black"),
                              ("split panels", "Split Panels"), ("faded", "Faded Denim")] { #expect(names(words) == [name], "\(words): \(names(words))") }
        #expect(names("slide in, glow") == ["Slide from Left", "Glow"] && names("glow pulse").count == 2)
        let b = try Bench.colors()
        b.ok(["op": "style", "clip": "c2", "style": "VHS, fade to black"])
        #expect(try b.clip("c2").effects.map(\.type) == ["vhs"] && b.clip("c3").transitionIn?.type == "dipToColor")
        // For all of it that is the end of the video, not every cut.
        #expect(b.ok(["op": "style", "clip": "all", "style": "fade to black"]).message == "c5 “Solid”: fade to black → the transition Fade to Black at the end of the video.")
        #expect(try b.clip("c5").transitionOut?.type == "dipToColor" && b.clip("c4").transitionIn == nil)
        // A bare fade is one at the start, and the other one is told.
        #expect(b.ok(["op": "style", "clip": "c4", "style": "fade"]).warnings.contains { $0.contains(#"For a fade at the end: apply_motion {"clip": "c4", "motion": "fade out"}"#) })
    }

    /// “Fade to black and white” ended in black: the colors go, and the picture stays.
    @Test func colorsFadeAway() throws {
        let b = try Bench.full()
        for (words, keys) in [("fade to black and white", [[0, 0], [4, 100]]), ("slowly fade to black & white", [[0, 0], [4, 100]]), ("fades into b&w over 2 seconds", [[0, 0], [2, 100]]), ("fade from black and white to color", [[0, 100], [4, 0]]), ("fade to monochrome at 50%", [[0, 0], [4, 50]]), ("fade the video to a black and white look", [[0, 0], [4, 100]]), ("fade out the colors", [[0, 0], [4, 100]]), ("the colors fade in", [[0, 100], [4, 0]]), ("black and white", [])] as [(String, [[Double]])] {
            let r = b.ok(["op": "style", "clip": "c2", "style": .string(words)]), e = try b.clip("c2").effects
            #expect(try e.map(\.type) == ["blackWhite"] && e[0].params["mix"]?.keys.map { [$0.t, $0.v.number] } ?? [] == keys && b.clip("c3").transitionIn == nil && b.clip("c2").transitionOut == nil && r.warnings.isEmpty, "\(words): \(r.all)")
            b.ok(["op": "undo"])
        }
        #expect(names("black and white, fade to black") == ["Black & White", "Fade to Black"] && names("fade the video to black") == ["Fade to Black"])
    }

    /// “Speed up” came in from below, “slow down” was a pan down and “light it up” an LCD close-up: they had only the small word in common.
    @Test func smallWordsAreNoMovement() throws {
        let b = try Bench.full()
        for (words, speed) in [("speed up the video", 2), ("slow down", 0.5), ("slow the clip down to half speed", 0.5), ("speed it up by 50%", 1.5), ("slow down by 20%", 0.8), ("slow down to 25% of the original speed", 0.25), ("slow down 2x", 0.5), ("slow down to a quarter of the speed", 0.25), ("half of the original speed", 0.5), ("three quarters of the speed", 0.75), ("slowly slowed down", 0.25)] {
            b.ok(["op": "set", "clip": "c1", "set": ["speed": 1]])
            let was = try b.clip("c1").props
            b.ok(["op": "style", "clip": "c1", "style": .string(words)])
            let k = try b.clip("c1")
            #expect(abs(k.speed - speed) < 1e-9 && k.props == was, "\(words): \(k.speed)")
        }
        for (words, same) in [("cool it down", "cooler"), ("warm up the colors", "warmer"), ("light it up", "brighter"), ("crush the blacks", "deeper blacks"), ("slow down the zoom", "slow zoom"), ("warm it up a bit", "a bit warmer"), ("cool it down slightly", "slightly cooler"), ("zoom in and slow down", "zoom in, slow motion")] {
            #expect(Style.read(words).parts.map(\.ops) == Style.read(same).parts.map(\.ops) && !names(words).isEmpty, "\(words)")
        }
        for words in ["spice it up", "close in", "up", "close up", "a close-up of the face"] { #expect(names(words).isEmpty, "\(words): \(names(words))") }
        b.no(["op": "style", "clip": "c1", "style": "close up"], #"“close up” is no style. The size in the frame: set {"clip": "c1", "set": {"scale": "bigger"}}."#)
        #expect(Style.read("CRT, extreme close-up").parts.first?.ops.first?["preset"] == "Extreme Close-up")
        #expect(names("LCD close-up") == ["LCD Close-Up"] && names("slide up") == ["Slide from Bottom"] && names("pan down") == ["Pan Down"])
    }

    /// “Zoom in by 20%” was a fifth of the usual zoom, which are 3%, and “slightly” counted only in front.
    @Test func aZoomGoesAsFarAsIsSaid() throws {
        let b = try Bench.full()
        func ends(_ id: ID) throws -> [Double] { try b.clip(id).props["scale"]?.keys.map { ($0.v.point.x * 100).rounded() / 100 } ?? [] }
        for (words, a, z) in [("zoom in by 20%", 100.0, 120.0), ("slow zoom in to 130%", 100, 130), ("zoom 120%", 100, 120), ("zoom in, 5%", 100, 105), ("zoom out by 10%", 110, 100), ("slow motion, zoom in by 20%", 100, 120), ("speed up, pan right, zoom in by 20%", 100, 120), ("zoom in slightly by 10%", 100, 110), ("zoom in slowly to 110%, subtle", 100, 110),
                              ("zoom in from 100% to 120%", 100, 120), ("zoom from 1x to 1.2x", 100, 120), ("scale from 1 to 1.2", 100, 120), ("zoom from 120% to 100%", 120, 100), ("scale up to 120%", 100, 120), ("slowly scale it up by 20%", 100, 120), ("scale from 100% to 110%, warm", 100, 110)] {
            #expect(b.ok(["op": "style", "clip": "c1, c5", "style": .string(words)]).message.contains("with a zoom from \(a.short)% to \(z.short)%"), "\(words)")
            let there = try [ends("c1"), ends("c5")]
            #expect(there == [[a, z], [a, z]], "\(words): \(there)")
        }
        // It ends at the size that is there, and what it can't do is told.
        b.ok(["op": "set", "clip": "c3", "set": ["scale": 50]])
        let small = b.ok(["op": "style", "clip": "c3", "style": "zoom in to 60%"]).warnings, grown = try ends("c3")
        #expect(small.isEmpty && grown == [50, 60], "\(small) \(grown)")
        b.ok(["op": "add_title", "title": "Clean Line", "texts": ["Ada"], "at": 5, "duration": 3])
        let word = try b.comp.clips.last { $0.kind == .text }?.id ?? "", whole = b.ok(["op": "style", "clip": .string(word), "style": "zoom in by 20%"]).message
        let one = try b.comp.clips.first { $0.kind == .null }?.id ?? "", all = try ends(one)
        #expect(all == [100, 120] && whole.contains("with a zoom from 100% to 120%"), "\(all) \(whole)")
        #expect(b.ok(["op": "style", "clip": "c5", "style": "zoom out to 80%"]).warnings == [#"Slow Pull Out can't go to 80% on c5 “tower”. For that: animate {"clip": "c5", "property": "scale", "from": 100, "to": 80}."#])
        #expect(b.ok(["op": "style", "clip": "c5", "style": "zoom in from 110% to 130%"]).warnings == [#"Slow Push In can't go from 110% to 130% on c5 “tower”. For that: animate {"clip": "c5", "property": "scale", "from": 110, "to": 130}."#])
        #expect(b.ok(["op": "style", "clip": "c5", "style": "scale from 0 to 100%"]).warnings == [#"Slow Push In can't go from 0% to 100% on c5 “tower”. For that: animate {"clip": "c5", "property": "scale", "from": 0, "to": 100}."#])
        // More than the most stays the most.
        b.ok(["op": "style", "clip": "c5", "style": "zoom in by 80%"])
        for _ in 0..<3 { _ = b.run(["op": "style", "clip": "c5", "style": "more zoom"]) }
        let most = try ends("c5").last ?? 0
        #expect(most > 180, "\(most)")
        for (words, same) in [("zoom in slightly", "slightly zoom in"), ("pan slightly right", "slightly pan right"), ("slides in gently from the right", "gently slides in from the right"), ("slide in gently", "slide in slowly"), ("zoom in slightly with a vignette", "slightly zoom in, vignette"), ("zoom in a light leak", "zoom in, light leak")] { #expect(Style.read(words).parts.map(\.ops) == Style.read(same).parts.map(\.ops) && !names(words).isEmpty, "\(words)") }
        #expect(Style.read("zoom in at 50% strength").parts.first?.goal == nil && names("soft pop in") == ["Soft Pop"])
        // When it is and what else has a number are no ends of it.
        #expect(Style.read("zoom in from 2 to 5 seconds").parts.first?.goal == nil && Style.read("zoom in 120% 50% opacity").parts.first?.goal?.percent == 120)
        // A transition has no strength, and a sound no size.
        #expect(Style.read("crossfade gently").parts.first?.details == [] && Style.read("crossfade, 50%").spare == ["50"])
        #expect(b.run(["op": "style", "clip": "c6", "style": "zoom in by 20%"]).warnings == [])
    }

    /// What is no style is told with the call that does it, and taking off is offered only where there is something.
    @Test func whatNoStyleDoesIsNamed() throws {
        let b = try Bench.full()
        b.ok(["op": "style", "clip": "c2", "style": "slow push in, warm"])
        for (id, words, call) in [("c1", "freeze frame", #"freeze_frame {"project": "trip", "clip": "c1", "at": 3, "#), ("c1", "freeze the last frame", #""clip": "c1", "at": 5, "#), ("c1", "no effects", #"remove_effect {"clip": "c1", "effect": "all"}"#), ("c2", "stop the movement", #"clear_animation {"clip": "c2"}"#),
                                  ("c2", "take the look off", #"remove_effect {"clip": "c2", "effect": "look"}"#), ("c1", "turn off the sound", #"set {"clip": "c1", "set": {"muted": true}}"#), ("c1", "captions", "add_captions"), ("c1", "bold text", "add_title {"), ("c4, c1", "bold text", #"set {"clip": "c4", "set": {"weight": "bold"}}"#),
                                  ("c1, c6", "reverb", #"add_effect {"clip": "c1, c6", "effect": "Reverb"}"#), ("c1", "cube", "add_transition {"), ("c1", "follow button", "add_title {"), ("c1", "aurora", #"add_generator {"generator": "Aurora"}"#), ("c1", "clouds", "add_effect {"), ("c1", "clear voice", "list_effects {"),
                                  ("c1", "hue", #"style {"style": "hue shift 90", "clip": "c1"}"#), ("c1", "coarse burlap", #"add_effect {"clip": "c1", "effect": "canvas", "preset": "Coarse Burlap"}"#), ("c1", "white background", #"update_project {"background": "white"}"#), ("c1", "more speed", "“speed”: 0.5"),
                                  ("c1", "4:3", #""settings": {"ratio": "43"}}. The shape of the whole project: update_project {"format": "4:3"}."#), ("c1", "24 fps", #"update_project {"fps": 24}"#), ("c1", "color graded", #"style {"style": "film look", "clip": "c1"}"#), ("c1", "fast cuts", #"split {"at": 2.5, "clip": "c1"}"#), ("c1", "cut it in half", #"split {"at": 2.5, "clip": "c1"}"#), ("c1", "crop the top", #"set {"clip": "c1", "set": {"cropTop": 10}}"#), ("c1", "crop to 4:5", #"update_project {"format": "4:5"}"#),
                                  ("c1", "louder", #""set": {"volume": "louder"}"#), ("c1", "minimal lower third", #"add_title {"title": "Clean Line", "#), ("c6", "muted", #"set {"clip": "c6", "set": {"muted": true}}"#), ("c1", "faster", #""set": {"speed": 2}"#), ("c6", "cathedral", #"add_effect {"clip": "c6", "effect": "Reverb", "preset": "Cathedral"}"#)] { b.no(["op": "style", "clip": .string(id), "style": .string(words)], "“\(words)” ", call) }
        for (id, words, none) in [("c1", "no movement", "movement"), ("c1", "original colors, no transitions", "look or transition"), ("c2", "no effects, no sound effects", "sound effects"), ("c1", "no silent movie", "Silent Movie"), ("c1", "no crop", "crop"), ("c1", "no color grading", "look"), ("c6", "no reverb", "Reverb")] {
            let was = try b.comp, r = Talk(b, tools: .all).call("style", ["project": "trip", "clip": .string(id), "style": .string(words)])
            #expect(try b.comp == was && r.text.contains("” has no \(none)."), "\(r.text)")
        }
        // A montage takes the place of files as they are, but not of what somebody has made.
        let raw = try Bench.trip()
        raw.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        raw.no(["op": "style", "clip": "all", "style": "fast cuts"], #"cut_to_beat {"project": "trip"}"#)
        // What only says how much is told with something that it can be said of.
        for (words, way) in [("more subtle", "less"), ("too much", "less"), ("tone it down", "less"), ("much stronger", "more")] { b.no(["op": "style", "clip": "c2", "style": .string(words)], "“\(words)” says how much, but not of what. For the ", #"style {"style": "\#(way) "#) }
        b.no(["op": "style", "clip": "c1", "style": "top left"], #"set {"clip": "c1", "set": {"position": "top left", "scale": 40}}"#); b.no(["op": "style", "clip": "c1", "style": "center"], "c1 “beach” is in the middle already")
        // Beside a style only what was there before is meant.
        #expect(b.ok(["op": "style", "clip": "c1", "style": "crt, no other effects"]).all.contains(#"To take off what was there: remove_effect {"clip": "c1", "effect": ["e4", "e5"]}"#))
        for words in ["remove all effects and make it crt", "crt without any other effects", "take the effects off and add crt"] { #expect(b.ok(["op": "style", "clip": "c1", "style": .string(words)]).all.contains(#"To take off what was there: remove_effect {"clip": "c1", "effect": ["e4", "e5"]}"#), "\(words)") }
        #expect(b.ok(["op": "style", "clip": "c2", "style": "noir, no look, no text"]).warnings.filter { $0.contains("look") }.isEmpty)
        // What “replace” takes off needs no call for that, and without anything new it takes nothing off that wasn't named.
        #expect(b.ok(["op": "style", "clip": "c1", "style": "crt, no other effects", "replace": true]).warnings.isEmpty)
        let r = b.ok(["op": "style", "clip": "c1", "style": "no grain", "replace": true])
        #expect(try b.clip("c1").effects.map(\.type) == ["crt"] && r.warnings.first?.contains(#"the other effects stayed. To take all of them off: remove_effect {"clip": "c1", "effect": "all"}"#) == true, "\(r.all)")
    }

    /// “Black and white with red accents” had been a red picture, and “only blue” a cold one.
    @Test func oneColorStays() {
        for s in ["black and white except red", "b&w, only red", "everything gray but the red", "black and white with red accents", "only the red stays", "color splash red"] {
            let r = Style.read(s)
            #expect(r.parts.count == 1 && r.parts.first?.ops.first?["effect"] == "colorPop" && r.parts.first?.ops.first?["preset"] == "Red" && r.unknown.isEmpty && r.spare.isEmpty, "\(s): \(r)")
        }
        // “Color grading” beside a look is nothing of its own, and it is no gradient.
        for s in ["cinematic color grading", "color graded, cinematic", "cinematic color grade"] { let r = Style.read(s); #expect(r.parts.map(\.name) == Style.read("cinematic").parts.map(\.name) && r.unknown.isEmpty && r.spare.isEmpty, "\(s): \(r)") }
        #expect(Style.read("only blue").parts.first?.ops.first?["preset"] == "Blue" && Style.read("black and white with a red tint").parts.map(\.name) == ["Black & White", "Hue & Saturation"])
        // The date over a tape is no second camera.
        #expect(Style.read("timestamp, vhs").parts.map { $0.ops } == [[["op": "add_effect", "effect": "vhs", "settings": ["display": "record"]]]] && Style.read("security camera with a date stamp").parts.count == 1)
    }

    /// “Not” alone leaves it out, but “not too much” asks for a little of it. It had been twice as much as usual.
    @Test func notTooMuchIsLittle() {
        func set(_ s: String) -> JSON? { Style.read(s).parts.last?.ops.last?["settings"] }
        for s in ["a not too strong glow", "glow, but not too strong", "glow but not too much", "not such a heavy glow", "a subtle glow"] { #expect(set(s) == ["amount": 40], "\(s): \(set(s)?.string() ?? "")") }
        for s in ["vhs, not too much noise", "VHS with not so much noise", "vhs without too much noise"] { #expect(set(s) == ["noise": 16], "\(s): \(set(s)?.string() ?? "")") }
        #expect(set("half as strong vhs") == ["wear": 25] && set("vhs at half strength") == ["mix": 50] && set("vhs, twice the noise") == ["noise": 80])
        for (s, parts, without) in [("no strong glow", [], ["Glow"]), ("noir, not too dark", ["Hard Shadow + Film Grain"], ["darker"]), ("no glow or vignette", [], ["Glow", "Vignette"]), ("without glow, and a vignette", ["Vignette"], ["Glow"]), ("less dark", ["brighter"], [])] {
            let r = Style.read(s)
            #expect(r.parts.map(\.name) == parts && r.without.map(\.name) == without && r.unknown.isEmpty, "\(s): \(r.parts.map(\.name)) \(r.without.map(\.name))")
        }
    }

    // MARK: On clips

    /// A clip has one look, and with two words about colors the second had taken the place of the first.
    @Test func allAboutColorsIsOneLook() throws {
        let b = try Bench.colors()
        func look(_ id: ID) throws -> (name: String, has: [Double]) {
            let fx = try b.clip(id).effects.filter { $0.type == ChimeraFX.effect }, text = try #require(fx.first?.params["look"]?.value.text), l = try JSON.parse(text)
            #expect(fx.count == 1)
            return (l["name"]?.text ?? "", ["temperature", "contrast", "exposure"].map { ChimeraFX.amount(of: $0, in: l).tidy })
        }
        // (Not “warmer → warmer”.)
        let r = b.ok(["op": "style", "clip": "c1", "style": "warmer, more contrast, a bit brighter"])
        #expect(r.message.contains(": warmer; more contrast; brighter."), "\(r.all)")
        #expect(try look("c1").has == [35, 35, 15])
        // A look that is named beside them has all of it, and a word that only stands for colors changes it as well.
        b.ok(["op": "apply_look", "clip": "c2", "look": "Midnight Blue"])
        b.ok(["op": "style", "clip": "c3", "style": "moody, warm"])
        let night = try look("c2"), warm = try look("c3")
        #expect(warm.name == "Midnight Blue" && abs(warm.has[0] - night.has[0] - 35) < 0.1)
        // A look that is there stays, and the call that puts the other one on is told.
        b.ok(["op": "apply_look", "clip": "c4", "look": "Golden Reel"])
        let kept = b.ok(["op": "style", "clip": "c4", "style": "warm"]), two = b.ok(["op": "style", "clip": "c5", "style": "vintage, noir"])
        #expect(try look("c4").name == "Golden Reel" && kept.warnings.contains { $0.contains(#"To have “Honey Hour” instead: apply_look {"clip": "c4", "look": "Honey Hour"}"#) }, "\(kept.all)")
        #expect(try look("c5").name == "Old Postcard" && two.warnings.contains { $0.contains(#"“Hard Shadow” was left out. To have it instead: apply_look {"clip": "c5", "look": "Hard Shadow"}"#) }, "\(two.all)")
        #expect(b.ok(["op": "style", "clip": "c1", "style": "brighter, darker"]).warnings.contains("“brighter” and “darker” are opposites, so only the second was done."))
    }

    /// “Contrast 20” is a value and stays 20, “more contrast” is a change of it.
    @Test func colorsHaveValues() throws {
        let b = try Bench.colors()
        func style(_ words: String) -> CommandResult { b.ok(["op": "style", "clip": "c1", "style": .string(words)]) }
        func has() throws -> [Double] {
            let text = try #require(try b.clip("c1").effects.first { $0.type == ChimeraFX.effect }?.params["look"]?.value.text), l = try JSON.parse(text)
            return ["contrast", "saturation", "exposure"].map { ChimeraFX.amount(of: $0, in: l).tidy }
        }
        let first = style("contrast 20, saturation 150%")
        #expect(first.message.hasPrefix("c1 “Solid”: contrast +20; saturation 150% → saturation +50.") && first.warnings.contains("“saturation” counts from 0, where nothing changes: 150% was read as 50."), "\(first.all)")
        #expect(try has() == [20, 50, 0] && style("contrast 20, saturation 150%").message.hasPrefix("Nothing was changed: "))
        _ = style("increase the contrast by 10%, dim")
        #expect(try has() == [30, 50, -30])
        // “Too dark” is what is wrong now, and “less dark” is brighter, too.
        _ = style("too dark"); _ = style("less dark")
        #expect(try has() == [30, 50, 0])
        #expect(style("vhs, brightness").warnings.contains("“brightness” doesn't say how much: style {\"style\": \"brighter\", \"clip\": \"c1\"} or style {\"style\": \"darker\", \"clip\": \"c1\"}."))
        // A small one is read once: 0.05 of a stop is no 2.5 stops, and 2% isn't twice as much.
        _ = style("brightness 0.05, contrast 2%")
        #expect(try has() == [2, 50, 2.5])
        #expect(b.ok(["op": "apply_look", "clip": "c1", "look": "contrast 20%"]).warnings == ["“contrast 20%” is no look, so “contrast” was set to 20."])
        #expect(try has() == [20, 50, 2.5])
        // With a sign and % it is so much more than there is, as apply_look reads it.
        #expect(style("contrast +10%, saturation -20%").message == "c1 “Solid”: contrast +10% → 10 more contrast; saturation -20% → 20 less saturation.")
        #expect(try has() == [30, 30, 2.5])
        // “A little contrast” is some, and “little contrast” is less.
        #expect(["a little contrast", "a touch of warmth", "little contrast", "soft warmth"].map { Style.read($0).parts.first?.name } == ["more contrast", "warmer", "less contrast", "warmer"])
        #expect(b.ok(["op": "apply_look", "clip": "c2", "look": "a little contrast"]).message.contains("Contrast (+"))
    }

    /// Lists of names with their values: as JSON, as pages of the web have it, and in words.
    @Test func listsWithNamesAreRead() throws {
        let b = try Bench.full()
        func put(_ words: String) throws -> [String: [ID: JSON]] {
            b.ok(["op": "style", "clip": "c5", "style": .string(words), "replace": true])
            return try b.clip("c5").effects.reduce(into: [:]) { $0[$1.type] = $1.params.mapValues(\.value.json) }
        }
        let web = try put("filter: brightness(1.2) blur(4px) hue-rotate(20deg) sepia(80%)")
        #expect(Set(web.keys) == [ChimeraFX.effect, "gaussianBlur", "hueSaturation", "oldPhoto"] && web["gaussianBlur"]?["radius"] == 4 && web["hueSaturation"]?["hue"] == 20 && web["oldPhoto"]?["mix"] == 80, "\(web)")
        #expect(try put("{\"effect\": \"vhs\", \"noise\": 50}") == ["vhs": ["noise": 50]])
        // “Subtle” is no look here, and “mood” no effect.
        let list = try put("vignette: strong, grain: subtle"), mood = try put("mood: vhs, lighting: glow")
        #expect(Set(list.keys) == ["vignette", "filmGrain"] && list["filmGrain"]?["amount"] == 18 && Set(mood.keys) == ["vhs", "glow"], "\(list) \(mood)")
        #expect(try put("glow, subtle") == ["glow": ["amount": 40]] && put("subtle, glow") == ["glow": ["amount": 40]])
        #expect(try Set(put("contrast: high, saturation: low").keys) == [ChimeraFX.effect])
    }

    /// On a text “bold red” is about its letters: an effect that colors the picture changes nothing on white ones.
    @Test func wordsAboutLettersSetTheText() throws {
        let b = try Bench.trip(), t = b.ok(["op": "add_text", "text": "Hello", "size": 40]).clip
        func style(_ words: String) throws -> (r: CommandResult, k: Clip) { (b.ok(["op": "style", "clip": .string(t), "style": .string(words)]), try b.clip(t)) }
        func has(_ k: Clip, _ n: String) -> JSON { k.prop(n).value.json }
        var (r, k) = try style("bold red")
        #expect(has(k, "color") == "#FF0000" && has(k, "weight") == 700 && k.effects.isEmpty && r.message.contains("red → color #FF0000"), "\(r.all)")
        #expect(try style("bold red").r.message.hasPrefix("Nothing was changed: "))
        (r, k) = try style("font: Helvetica; font-size: 72px; color: #00ff00; text-transform: uppercase; text-align: left")
        #expect(has(k, "font") == "Helvetica" && has(k, "size") == 72 && has(k, "color") == "#00FF00" && has(k, "case") == "upper" && has(k, "align") == "left" && k.effects.isEmpty && r.warnings.isEmpty, "\(r.all)")
        (r, k) = try style("big yellow text with a black outline")
        #expect(has(k, "color") == "#FFFF00" && has(k, "size") == 72 && k.effects.map(\.type) == ["outline"] && k.effects[0].params["color"]?.value.json == "#000000" && k.effects[0].params["secondColor"] == nil, "\(r.all)")
        #expect(r.warnings == ["“big” doesn't say how big, so the size stayed. To make the letters bigger: set {\"clip\": \"\(t)\", \"set\": {\"size\": \"bigger\"}}."])
        #expect(try has(style("make the text bold and red").k, "color") == "#FF0000" && has(style("blue to purple gradient").k, "fill2") == "#8000FF")
        // What stands behind them, where they stand, and a color that has no name of its own.
        (r, k) = try style("clean light blue sans-serif caption on a semi-transparent black box, centered, bottom left, letter spacing 5")
        #expect(has(k, "color") == "#8080FF" && has(k, "boxColor") == "#000000A6" && has(k, "align") == "center" && has(k, "tracking") == 5 && k.prop("position").value.point.y > 0 && k.effects.map(\.type) == ["outline"], "\(r.all)")
        #expect(r.warnings.contains("“clean”, “sans” and “serif” were left out: nothing here can be set by these words."), "\(r.all)")
        #expect(try has(style("Arial Bold, 48, black on white").k, "font") == "Arial" && has(b.clip(t), "size") == 48 && has(b.clip(t), "color") == "#000000" && has(b.clip(t), "boxColor") == "#FFFFFF")
        // What is about something else stays that: a red glow, a black and white picture.
        k = try style("red glow, black and white").k
        #expect(has(k, "color") == "#000000" && k.effects.map(\.type) == ["outline", "glow", "blackWhite"], "\(k.effects.map(\.type))")
        #expect(try has(style("not bold").k, "weight") == 400 && has(style("bold, no italics").k, "weight") == 700)
        // The space between them can be less than usual, and it goes without a number.
        for (words, v) in [("letter spacing: -3", -3), ("wide letter spacing", 20), ("tracking -2", -2), ("uppercase, spaced out", 20), ("letter spacing tight", -4)] as [(String, JSON)] { #expect(try has(style(words).k, "tracking") == v && b.clip(t).effects.count == 3, "\(words)") }
        b.no(["op": "style", "clip": .string(t), "style": "more letter spacing"], #""set": {"tracking": 6}"#); b.no(["op": "style", "clip": .string(t), "style": "handwriting"], #""set": {"font": "Bradley Hand"}"#)
        b.no(["op": "style", "clip": .string(t), "style": "typewriter font"], #""set": {"font": "Menlo"}"#); b.no(["op": "style", "clip": .string(t), "style": "minimal lower third"], #""set": {"position": "lower third"}"#)
        #expect(try style("make the text pop").r.message.contains("the movement Pop.") && style("bouncy").r.message.contains("the movement Bounce Drop.") && b.clip(t).effects.count == 3)
        // The commands for texts have no “style”, but they know that this is one.
        let css = "font: Helvetica; color: #ff0000", n = b.ok(["op": "add_text", "text": "Two", "at": 1, "style": .string(css)])
        #expect(n.warnings.contains { $0.contains("To give it that look: style {\"style\": \"\(css)\", \"clip\": \"\(n.clip)\"}") }, "\(n.all)")
        b.ok(["op": "set", "clip": .string(n.clip), "set": ["style": .string(css)]])
        #expect(try has(b.clip(n.clip), "font") == "Helvetica" && has(b.clip(n.clip), "color") == "#FF0000")
        // A white circle is no more red by an effect than white letters are.
        let s = b.ok(["op": "add_shape", "shape": "circle"]).clip
        b.ok(["op": "style", "clip": .string(s), "style": "red, glow"])
        #expect(try has(b.clip(s), "fill") == "#FF0000" && b.clip(s).effects.map(\.type) == ["glow"])
    }

    /// Without a picture to take them from a color match changes nothing, and it had been told as done.
    @Test func colorsAreTakenFromAnotherPicture() throws {
        let b = try Bench.full()
        func from() throws -> String? { try b.clip("c5").effects.last { $0.type == "colorMatch" }?.params["from"]?.value.text }
        for (words, m) in [("match the colors of c1", "m1"), ("color match with street, vignette", "m3"), ("make it look like c3", "m4"), ("match the look of m8", "m8")] {
            let r = b.ok(["op": "style", "clip": "c5", "style": .string(words), "replace": true])
            #expect(try from() == m && r.message.contains("the effect Color Match with the colors of \(m) “") && r.warnings.isEmpty, "\(words): \(r.all)")
        }
        #expect(["match m8", "color match"].allSatisfy { b.ok(["op": "style", "clip": "c5", "style": .string($0)]).message.hasPrefix("Nothing was changed: ") })
        b.no(["op": "style", "clip": "c5", "style": "color match", "replace": true], "another picture whose colors are taken, like that of c1 “beach”: ", #"style {"style": "match the colors of c1", "clip": "c5"}"#); b.no(["op": "style", "clip": "c5", "style": "match c4"], "another picture")
        // The effect by itself says so too, and takes a clip or a path for the file.
        #expect(b.ok(["op": "add_effect", "clip": "c3", "effect": "color match"]).warnings.contains { $0.contains("changes nothing until it has a picture whose colors it takes, like m1 “beach.mov”: set_effect {") })
        #expect(b.ok(["op": "add_effect", "clip": "c3", "effect": "color match"]).message.contains(#""settings": {"from": "m1"}}"#) && b.ok(["op": "set_effect", "clip": "c3", "effect": "color match", "settings": ["from": "c1"]]).warnings.contains("c1 is a clip, so the file that it shows was taken: m1 “beach.mov”."))
        b.ok(["op": "set_effect", "clip": "c3", "effect": "color match", "settings": ["from": .string(Material.street.path)]]); b.no(["op": "set_effect", "clip": "c3", "effect": "color match", "settings": ["from": "/nowhere/x.png"]], "import_media {")
        #expect(try b.clip("c3").effects.last?.params["from"]?.value.text == "m3")
        // Less of what changes nothing yet is no change.
        b.ok(["op": "add_effect", "clip": "c3", "effect": "color adjust"])
        #expect(b.ok(["op": "add_effect", "clip": "c3", "effect": "color adjust"]).message.contains(#""preset": "Punchy"}"#))
    }

    /// Many names say how an effect is to be: in what color, in what direction, or which preset it is.
    @Test func aNameSaysHowItIs() throws {
        let b = try Bench.full()
        for (words, type, want) in [("blue glow", "glow", ["tint": "#0000FF"]), ("red tint", "hueSaturation", ["colorize": true, "color": "#FF0000"]), ("horizontal blur", "gaussianBlur", ["direction": "horizontal"]),
                                    ("pinch", "bulge", ["amount": -70]), ("VHS (Clean Playback)", "vhs", ["tracking": 0]), ("duotone, red and blue", "duotone", ["dark": "#FF0000", "light": "#0000FF"])] as [(String, ID, [ID: JSON])] {
            let r = b.ok(["op": "style", "clip": "c5", "style": .string(words)]), e = try b.clip("c5").effects.last
            #expect(e?.type == type && want.allSatisfy { e?.params[$0.key]?.value.json == $0.value }, "\(words): \(r.message)")
            #expect(b.ok(["op": "style", "clip": "c5", "style": .string(words)]).message.hasPrefix("Nothing was changed: "), "\(words)")
        }
    }

    @Test func numbersAndTimesCount() throws {
        let b = try Bench.full()
        func style(_ words: String) throws -> Clip { let r = b.ok(["op": "style", "clip": "c5", "style": .string(words)]); #expect(r.warnings.isEmpty, "\(r.all)"); return try b.clip("c5") }
        func number(_ words: String, _ type: ID, _ name: ID) throws -> Double? { try style(words).effects.last { $0.type == type }?.params[name]?.value.number }
        #expect(try number("vhs 50", "vhs", "mix") == 50 && number("vhs, but only 30%", "vhs", "mix") == 30 && number("blur 10 px", "gaussianBlur", "radius") == 10 && number("vhs, noise 80%", "vhs", "noise") == 80)
        #expect(try style("2.35:1 letterbox").effects.last?.type == "cinemaBars" && style("letterbox 1.85:1").effects.last?.params["ratio"]?.value.text == "185")
        let k = try style("opacity 50%, rotate 90")
        #expect(k.props["opacity"]?.value.number == 50 && k.props["rotation"]?.value.number == 90)
        // What none of the clips can have keeps nothing else away from them.
        let r = b.ok(["op": "style", "clip": "c5", "style": "slow motion at 25%, opacity 60%"])
        #expect(try b.clip("c5").props["opacity"]?.value.number == 60 && r.warnings.contains("c5 “tower” can't have “slow motion” and stayed without it."), "\(r.all)")
        #expect(try style("fade in over two seconds").props["opacity"]?.keys.last?.t == 2)
    }

    @Test func whatIsLeftOutGoes() throws {
        let b = try Bench.full()
        func types() throws -> [String] { try b.clip("c1").effects.map(\.type) }
        func has(_ n: String) throws -> Bool { try b.clip("c1").effects.last { $0.type == ChimeraFX.effect }?.params["look"].map { ChimeraFX.amount(of: n, in: try JSON.parse($0.value.text)) != 0 } ?? false }
        #expect(b.ok(["op": "style", "style": "no glow"]).message.hasPrefix("Nothing was changed: “no glow” only takes something away. "))
        #expect(try b.ok(["op": "style", "clip": "c1", "style": "vhs, no glow"]).message.contains("Taken off: Glow (e5).") && types() == ["vignette", "vhs"])
        #expect(b.ok(["op": "style", "clip": "c1", "style": "no glow"]).message.hasPrefix("Nothing was changed: c1 “beach” has no Glow."))
        // A look without a part of it, and a tape that is there without its noise: a second one over it would show the noise of the first.
        b.ok(["op": "style", "clip": "c1", "style": "noir without grain, vhs without noise"])
        #expect(try types().sorted() == [ChimeraFX.effect, "vhs", "vignette"].sorted() && b.clip("c1").effects.first { $0.type == "vhs" }?.params["noise"]?.value == .number(0))
        // What the look brings itself goes out of the look, in the same breath and later.
        #expect(try !has("grain") && has("vignette") && b.ok(["op": "style", "clip": "c1", "style": "noir without grain"]).message.hasPrefix("Nothing was changed: "))
        let less = b.ok(["op": "style", "clip": "c3", "style": "warm, less glow"]), no = b.ok(["op": "style", "clip": "c3", "style": "no glow"])
        #expect(less.message.contains("less glow → the look Honey Hour with glow 11%") && no.message.hasPrefix("c3 “sunset”: no glow → the look Honey Hour without glow."), "\(less.all) \(no.all)")
        #expect(b.ok(["op": "style", "clip": "c3", "style": "no glow"]).message.hasPrefix("Nothing was changed: c3 “sunset” has no Glow."))
        b.ok(["op": "style", "clip": "c1", "style": "without vhs and vignette, not mirrored"])
        #expect(try types() == [ChimeraFX.effect] && b.clip("c1").prop("scale").value.point.x == 100)
        // What is a clip of its own and what moves stays, with the call that takes it out.
        b.ok(["op": "style", "clip": "c1", "style": "snow, slow push in"])
        let snow = try #require(try b.comp.clips.first { $0.effects.first?.type == "snow" }).id, was = try b.comp, r = b.ok(["op": "style", "clip": "c1", "style": "no snow, no zoom"])
        #expect(try b.comp == was && r.message.hasPrefix("Nothing was changed") && r.all.contains(#"delete_clips {"clip": "\#(snow)"}"#) && r.all.contains(#"clear_animation {"clip": "c1"}"#), "\(r.all)")
        // Less of it is another thing.
        b.ok(["op": "style", "clip": "c1", "style": "less snow"])
        #expect(try b.clip(snow).effects[0].params["amount"]?.value.number ?? 100 < 50)
        // An adjustment clip is nothing without its effect.
        b.ok(["op": "style", "clip": "c1, c2", "style": "letterbox"])
        #expect(b.ok(["op": "style", "clip": "all", "style": "no letterbox"]).warnings.contains { $0.contains("“Cinema Bars” has no effect any more") && $0.contains("delete_clips {") })
        // What went for a style that takes the place of all others is told, too.
        #expect(try b.ok(["op": "style", "clip": "c1", "style": "crt", "replace": true]).message.contains("Taken off: “Hard Shadow” (") && types() == ["crt"])
        // It goes only where something comes in its place.
        for (k, e) in [("c1", "glow"), ("c4", "glow"), ("c6", "reverb")] as [(JSON, JSON)] { b.ok(["op": "add_effect", "clip": k, "effect": e]) }
        let r2 = b.ok(["op": "style", "clip": "all", "style": "warm, no glow", "replace": true])
        #expect(try types() == [ChimeraFX.effect] && !has("glow") && b.clip("c4").effects.isEmpty && b.clip("c6").effects.map(\.type) == ["reverb"] && !r2.message.contains("There was no"), "\(r2.all)")
    }

    @Test func moreAndLessAreMeantFromNow() throws {
        let b = try Bench.colors()
        func value(_ type: String, _ name: String) throws -> Double { let e = try b.clip("c1").effects.filter { $0.type == type }; #expect(e.count == 1); return e.first?.params[name]?.value.number ?? -1 }
        b.ok(["op": "add_effect", "clip": "c1", "effect": "vhs", "settings": ["noise": 10]])
        for (words, noise) in [("vhs, less noise", 4.0), ("vhs with more noise", 71), ("vhs, half the noise", 36), ("a bit less noise", 25), ("no noise", 0)] {
            b.ok(["op": "style", "clip": "c1", "style": .string(words)])
            #expect(try value("vhs", "noise") == noise, "\(words)")
        }
        #expect(b.ok(["op": "style", "clip": "c1", "style": "less glow"]).message.hasPrefix("Nothing was changed: c1 “Solid” has no Glow."))
        b.ok(["op": "style", "clip": "c1", "style": "glow, heavy"])
        let was = try value("glow", "amount")
        b.ok(["op": "style", "clip": "c1", "style": "more glow"])
        #expect(try value("glow", "amount") > was)
        b.ok(["op": "style", "clip": "c1", "style": "half the glow, warm"])
        #expect(try value("glow", "amount") < was)
    }

    /// “Very” and “more” had come to nothing for what has no setting of its own for how strong it is: stacks, looks and all that is made of several things.
    @Test func veryAndMoreCountForAllOfAStyle() throws {
        let b = try Bench.full()
        func much(_ id: String, _ type: String, _ name: String) throws -> Double { try b.clip(id).effects.last { $0.type == type }?.params[name]?.value.number ?? -1 }
        func say(_ id: String, _ words: String) -> CommandResult { b.ok(["op": "style", "clip": .string(id), "style": .string(words)]) }
        _ = say("c3", "cinematic")
        let usual = try much("c3", "vignette", "amount")
        #expect(say("c3", "very cinematic").message == "c3 “sunset”: cinematic → the effects Matinee, stronger than usual.")
        let very = try much("c3", "vignette", "amount")
        #expect(very > usual && say("c3", "very cinematic").message.hasPrefix("Nothing was changed: c3 “sunset” has all of that already: "))
        #expect(say("c3", "even more cinematic").warnings.isEmpty)
        #expect(try much("c3", "vignette", "amount") > very)
        // A bit more is a little where there is none, and a little more where there is some.
        _ = say("c5", "a bit more cinematic")
        #expect(try much("c5", "vignette", "mix") == 50)
        _ = say("c5", "a bit more cinematic")
        #expect(try much("c5", "vignette", "mix") > 50 && much("c5", "vignette", "mix") < 90)
        // A look can't be more than whole, but the grain beside it can.
        #expect(say("c7", "very vintage").warnings.isEmpty)
        let grain = try much("c7", "filmGrain", "amount")
        #expect(grain > 40 && say("c7", "very vintage").message.hasPrefix("Nothing was changed: "))
        b.ok(["op": "apply_look", "clip": "c7", "look": "Old Postcard", "strength": 50])
        _ = say("c7", "more vintage")
        #expect(try much("c7", ChimeraFX.effect, "strength") == 85)
        _ = say("c7", "very vintage")
        #expect(try b.clip("c7").effects.last { $0.type == ChimeraFX.effect }?.params["strength"] == nil)
        #expect(say("c7", "very natural").warnings.contains("“natural” is at full strength, so it can't get any stronger."))
        #expect(say("c7", "very black and white").warnings.contains("“black and white” is at full strength. Its other settings: describe_effect {\"effect\": \"blackWhite\"}."))
        // “Very warm” is warmer than warm.
        _ = say("c1", "warm")
        let warm = try b.clip("c1")
        #expect(say("c1", "very warm").message.hasSuffix("warm → the look Honey Hour, warmer."))
        #expect(try b.clip("c1") != warm && say("c1", "very warm").message.hasPrefix("Nothing was changed: "))
    }

    /// A speed in percent was dropped, “less slow motion” had taken all of it off, and a fade was as long as ever, however slow it was to be.
    @Test func speedsAndMovesAreMoreAndLess() throws {
        let b = try Bench.full()
        for (words, speed) in [("slow motion at 25%", 0.25), ("less slow motion", 0.5), ("more slow motion", 0.25), ("no slow motion", 1), ("very slow motion", 0.25), ("slow motion, but not too slow", 0.75), ("very fast motion", 4), ("less fast motion", 2)] {
            b.ok(["op": "style", "clip": "c1", "style": .string(words)])
            #expect(try b.clip("c1").speed == speed, "\(words)")
        }
        b.no(["op": "style", "clip": "c1", "style": "make it slow"], "“speed”: 0.5")
        func zoom(_ words: String) throws -> Double { b.ok(["op": "style", "clip": "c5", "style": .string(words)]); return try b.clip("c5").props["scale"]?.keys.last?.v.point.x ?? 0 }
        let usual = try zoom("zoom"), more = try zoom("more zoom"), most = try zoom("more zoom, please"), less = try zoom("less zoom")
        #expect(usual > 100 && more > usual && most > more && less < most && less > 100, "\(usual) \(more) \(most) \(less)")
        for (words, end) in [("a slow fade in", 1), ("fades in quickly", 0.3)] {
            b.ok(["op": "style", "clip": "c7", "style": .string(words)])
            let long = try b.clip("c7").props["opacity"]?.keys.last?.t ?? 0
            #expect(abs(long - end) < 0.02, "\(words)")
        }
        // A turn has no strength, so more of it is a faster one.
        for (words, said) in [("spin", "Spin."), ("more spin", "Spin with 4 s a round."), ("a gentle spin", "Spin with 16 s a round.")] { #expect(b.ok(["op": "style", "clip": "c5", "style": .string(words)]).message.hasSuffix(said), "\(words)") }
        #expect(b.ok(["op": "style", "clip": "c5", "style": "a slow vhs"]).warnings.contains("“slow” was left out: nothing here can be set by that word."))
    }

    /// The answer names who has it afterwards. Titles had got looks and a song a tape, and a locked clip was named with those that were changed.
    @Test func theAnswerNamesWhoHasIt() throws {
        let b = try Bench.full(), over = b.ok(["op": "add_adjustment", "effect": "vignette"]).clip
        b.ok(["op": "set", "clip": "c2", "set": ["locked": true]])
        let r = b.ok(["op": "style", "clip": "all", "style": "vhs, warm, mirrored"]), c = try b.comp
        #expect(c.clips.filter { $0.effects.contains { $0.type == "vhs" } }.map(\.id).sorted() == ["c1", "c3", "c4", "c5", "c7"] && c.clips.filter { $0.effects.contains { $0.type == ChimeraFX.effect } }.map(\.id).sorted() == ["c1", "c3", "c5", "c7"])
        #expect(!["c2 ", "c6 ", "\(over) "].contains(where: r.message.contains) && r.warnings.contains { $0.contains("c2 “beach” is locked") } && r.warnings.contains("A look is for footage: c4 “Hello” kept its colors."), "\(r.all)")
        #expect(b.ok(["op": "style", "clip": "c3, c6", "style": "glow"]).warnings.contains("c6 “song” can't have “glow” and stayed without it."))
    }

    @Test func theSameStyleTwiceIsOnce() throws {
        let b = try Bench.full()
        for s in ["mirrored", "cinematic", "a not too strong glow, noir", "slow push in, VHS, snow", "upside down", "fade to black", "cinematic without grain", "cinematic look, warm, high contrast, lifted shadows", "dark, desaturated", "shadows 15, highlights -20"] {
            b.ok(["op": "style", "clip": "c1, c5", "style": .string(s)])
            let was = try b.comp, r = b.ok(["op": "style", "clip": "c1, c5", "style": .string(s)])
            #expect(try r.message.hasPrefix("Nothing was changed: ") && b.comp == was, "\(s): \(r.message)")
        }
    }

    /// “Warm” and “dark” say how it is to be, “warmer” and “darker” change how it is.
    @Test func howItIsToBeIsDoneOnce() throws {
        let b = try Bench.colors()
        func style(_ words: String) -> CommandResult { b.ok(["op": "style", "clip": "c1", "style": .string(words)]) }
        func warmth() throws -> Double { try ChimeraFX.amount(of: "temperature", in: JSON.parse(b.clip("c1").effects.last { $0.type == ChimeraFX.effect }?.params["look"]?.value.text ?? "{}")).tidy }
        b.ok(["op": "apply_look", "clip": "c1", "look": "Golden Reel"])
        for (words, then) in [("warm", 35), ("warm", 35), ("slightly warm", 35), ("cold", -35), ("warm", 35), ("very warm", 59.5), ("warmer", 94.5), ("a bit warmer", 100), ("too warm", 82.5), ("less warm", 47.5)] as [(String, Double)] {
            let r = style(words)
            #expect(try warmth() == then, "\(words): \(r.all)")
        }
        #expect(style("warm, high contrast").message == "c1 “Solid”: high contrast → more contrast. Already on c1 “Solid”: warm.")
        // Two names for the same are both told.
        #expect(style("bright, high key").message == "c1 “Solid”: bright and high key → brighter.")
        let r = style("vintage, old postcard")
        #expect(r.message.hasPrefix("c1 “Solid”: vintage and old postcard → the look Old Postcard + Film Grain") && r.warnings.isEmpty, "\(r.all)")
    }

    @Test func puttingItOnClips() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "style", "clip": "c3", "style": "VHS, a bit warmer, snow, turn it upside down"]), c = try b.comp
        #expect(r.message.contains("VHS Tape") && r.data["parts"]?.array?.count == 4)
        let k = try b.clip("c3"), snow = try #require(c.clips.first { $0.effects.first?.type == "snow" })
        #expect(k.effects.contains { $0.type == "vhs" } && k.effects.contains { $0.type == ChimeraFX.effect } && abs(k.prop("rotation").value.number) == 180)
        #expect(snow.start == 9 && snow.duration == 4 && snow.lane > k.lane)
        // One step to take back.
        b.ok(["op": "undo"])
        #expect(try b.clip("c3").effects.isEmpty && b.comp.clips.count == c.clips.count - 1)
        // Without a clip it only says what would fit.
        #expect(b.ok(["op": "style", "style": "oil painting"]).message.contains("Oil Paint"))
        // How fast a video runs is said like a style as well. (In a batch nothing else says that it got longer.)
        #expect(b.ok(["op": "batch", "steps": [["op": "style", "clip": "c1", "style": "slow motion"]]]).message.contains("twice as long. The timeline is 0:24.00 long now."))
        b.ok(["op": "undo"])
        let was = try b.clip("c1").duration, slow = b.ok(["op": "style", "clip": "c1", "style": "slow motion"])
        #expect(try slow.warnings.contains { $0.hasPrefix("Because of that others moved as well: c2 “beach” to 0:10.") } && slow.message.contains("twice as long") && b.clip("c1").speed == 0.5 && abs(b.clip("c1").duration - was * 2) < 0.05, "\(slow.all)")
        // The lists say which preset is meant, and what one can see through.
        let leaves = b.ok(["op": "list_effects", "kind": "generators", "query": "autumn leaves"])
        #expect(leaves.data["results"]?.strings?.first == "petals" && leaves.data["presets"]?.strings?.first == "Autumn Leaves" && leaves.data["overlays"]?.strings?.contains("petals") == true && leaves.message.contains("“Autumn Leaves” fits"))
        b.ok(["op": "style", "clip": "c3", "style": "falling leaves"])
        #expect(try b.comp.clips.contains { $0.effects.first?.type == "petals" && $0.effects.first?.params["kind"]?.value == .text("leaf") })
        #expect(b.no(["op": "style", "clip": "c3", "style": "flurb"], "Nothing in the library fits “flurb”").warnings.isEmpty)
        #expect(b.ok(["op": "style", "style": "bianco e nero"]).message.contains("Black & White"))
        // The bars of the cinema would leave a strip of an upright picture.
        let tall = try Bench.trip(width: 360, height: 640)
        tall.ok(["op": "add_clip", "file": .string(Material.sunset.path)])
        tall.ok(["op": "style", "clip": "all", "style": "cinematic"])
        let e = try tall.comp.clips.flatMap(\.effects)
        #expect(!e.isEmpty && !e.contains { $0.type == "cinemaBars" })
    }

    /// “Heavy snow” after “snow” is the snow that is there. One that somebody has changed stays as it is, and so does a locked one.
    @Test func anOverlayIsPutOnOnce() throws {
        let b = try Bench.colors()
        func style(_ words: String) -> CommandResult { b.ok(["op": "style", "clip": "c1", "style": .string(words)]) }
        func snow() throws -> [(id: ID, amount: Double)] { try b.comp.clips.compactMap { k in k.effects.first { $0.type == "snow" }.map { (k.id, $0.params["amount"]?.value.number ?? -1) } } }
        _ = style("snow"); _ = style("heavy snow")
        let one = try snow()
        #expect(one.count == 1 && one[0].amount == 100)
        let id = try #require(one.first).id
        b.ok(["op": "set_effect", "clip": .string(id), "effect": "snow", "settings": ["amount": 33]])
        let r = style("heavy snow"), two = try snow()
        #expect(two.count == 2 && two.first { $0.id == id }?.amount == 33 && r.all.contains(#"“Snow” lies there as well. To take it out: delete_clips {"clip": "\#(id)"}."#), "\(r.all)")
        b.ok(["op": "set", "clip": .string(id), "set": ["locked": true]])
        let less = style("less snow"), no = style("no snow")
        #expect(try snow().map(\.amount).sorted() == [33, 40] && less.all.contains(#"To unlock it: set {"clip": "\#(id)", "set": {"locked": false}}"#), "\(less.all)")
        #expect(no.all.contains(#""locked": false}}, then delete_clips {"clip": ""#) && two.allSatisfy { no.all.contains($0.id) }, "\(no.all)")
        // Over a clip in a group it is in there, and named like any other.
        b.ok(["op": "group", "clip": "c2, c3", "name": "Middle"])
        let in3 = b.ok(["op": "style", "clip": "c3", "style": "rain, warm"]), rain = try #require(b.project.comps.last?.clips.first { $0.effects.first?.type == "rain" })
        #expect(rain.start == 2 && rain.end == 4 && in3.message.hasSuffix(" and \(rain.id) “Rain”."), "\(in3.all)")
        #expect(b.ok(["op": "style", "clip": "c3", "style": "rain"]).message.hasPrefix("Nothing was changed: c3 “Solid” has all of that already"))
    }

    /// A song has no picture for a tape. There the same word is a sound.
    @Test func aSoundGetsWhatGoesByThatName() throws {
        let b = try Bench.full()
        func style(_ words: String) -> CommandResult { b.ok(["op": "style", "clip": "c6", "style": .string(words)]) }
        #expect(style("vhs").message.contains("vhs → the effect Tape Wobble.") && style("vhs").message.hasPrefix("Nothing was changed: "))
        let was = try b.clip("c6").effects
        #expect(style("less vhs").message.contains("Tape Wobble with wow "))
        let now = try b.clip("c6").effects
        #expect(now.count == 1 && ["wow", "age", "hiss"].allSatisfy { now[0].params[$0]?.value.number ?? 100 < was[0].params[$0]?.value.number ?? 0 })
        #expect(try style("no vhs, echo").message.contains("Taken off: Tape Wobble (") && b.clip("c6").effects.map(\.type) == ["echo"])
    }

    /// A frame is for a whole picture: on a word its bars lay over the letters.
    @Test func framesStayOffWords() throws {
        let b = try Bench.full(), style: JSON = ["op": "style", "clip": "c3, c4", "style": "cinematic"], bare = ["tealOrange", "halation", "filmGrain"]
        func types(_ k: String) throws -> [String] { try b.clip(k).effects.map(\.type) }
        for j in [style, ["op": "apply_stack", "clip": "c3, c4", "stack": "Matinee"]] {
            let r = b.ok(j)
            #expect(try types("c4") == bare && types("c3") == bare + ["vignette", "cinemaBars"] && r.warnings.contains { $0.hasPrefix("Vignette and Cinema Bars aren't for c4 “") }, "\(r.all)")
            b.ok(["op": "undo"])
        }
        // Also when the picture has all of it already. Alone the words can have it.
        b.ok(["op": "style", "clip": "c3", "style": "cinematic"])
        #expect(try b.ok(style).warnings.contains { $0.hasPrefix("Vignette and Cinema Bars aren't for c4 “") } && types("c4") == bare)
        let r = b.ok(["op": "style", "clip": "c3, c4", "style": "film strip"])
        #expect(try types("c4") == bare && r.message.hasPrefix("c3 “sunset”: film strip → ") && r.warnings.contains { $0.hasPrefix("Film Strip is a frame for whole pictures, so c4 “") }, "\(r.all)")
        b.ok(["op": "style", "clip": "c4", "style": "film strip"])
        #expect(try types("c4") == bare + ["filmStrip"])
    }

    /// Several effects under one name came on top of themselves each time they were sent.
    @Test func aStackIsPutOnOnce() throws {
        let b = try Bench.colors(), dreamy: JSON = ["op": "style", "clip": "c1", "style": "dreamy"], both: [String: JSON] = ["op": "apply_stack", "clip": "c1, c2", "stack": "Dream Diary"]
        b.ok(dreamy)
        let once = try b.clip("c1").effects
        #expect(try once.count > 2 && b.ok(dreamy).message.hasPrefix("Nothing was changed: c1 “Solid” has all of that already") && b.clip("c1").effects == once)
        // Those that don't have it yet get it.
        let r = b.ok(.object(both))
        #expect(try r.warnings.contains { $0.hasPrefix("c1 “Solid” had it already") } && b.clip("c1").effects == once && b.clip("c2").effects.map(\.type) == once.map(\.type), "\(r.all)")
        #expect(b.ok(.object(both)).message.hasPrefix("Nothing was added: c1 “Solid” and c2 “Solid” have “Dream Diary” already"))
        // One that was changed since isn't the same any more, and "replace" is about what else is there.
        b.ok(["op": "set_effect", "clip": "c2", "effect": .string(once[0].type), "enabled": false]); b.ok(["op": "add_effect", "clip": "c1", "effect": "glow"])
        b.ok(.object(both.merging(["replace": true]) { a, _ in a }))
        #expect(try b.clip("c1").effects.map(\.type) == once.map(\.type) && b.clip("c2").effects.allSatisfy(\.enabled) && b.clip("c2").effects.count == once.count)
        // Made weaker it is still that one. A grain and a vignette of somebody's own are none of it.
        for s in ["cinematic", "less cinematic"] { b.ok(["op": "style", "clip": "c3", "style": .string(s)]) }
        let weak = try b.clip("c3").effects
        #expect(try b.ok(["op": "style", "clip": "c3", "style": "cinematic"]).message.hasPrefix("Nothing was changed: ") && b.clip("c3").effects == weak && weak.count == 5)
        for (e, v) in [("filmGrain", 11), ("vignette", 12)] as [(JSON, JSON)] { b.ok(["op": "add_effect", "clip": "c4", "effect": e, "settings": ["amount": v]]) }
        #expect(try b.ok(["op": "style", "clip": "c4", "style": "no cinematic"]).message.contains("has no Matinee.") && b.clip("c4").effects.count == 2)
    }
}
