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

    @Test func plainWords() {
        #expect(names("old camcorder, slow push in, a bit warmer, snow") == ["Camcorder", "Slow Push In", "warmer", "Snow"])
        for (words, name) in [("dreamy", "Dream Diary"), ("like van gogh", "Oil Paint"), ("cyberpunk", "Neon Noir"), ("a soft glow", "Glow"), ("zoom out slowly", "Slow Pull Out"), ("make it warm", "Honey Hour"),
                              ("slightly darker", "darker"), ("portrait mode", "Blur Background"), ("lego", "Toy Bricks"), ("VHS", "VHS Tape"), ("falling leaves", "Autumn Leaves"), ("white petals", "White Wedding"), ("heavy snow", "Snow (Blizzard)"), ("gold confetti", "Confetti (Gold)"), ("ash", "Falling Ash")] { #expect(names(words) == [name], "\(words): \(names(words))") }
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
        #expect(set("VHS with noise at 80%") == ["noise": 80] && set("VHS with 20% noise") == ["noise": 20] && set("VHS with bleeding colors") == ["bleed": 71])
        // How much of all of it. (Half of a shaken picture over one that isn't would show everything twice.)
        #expect(set("strong glow") == ["amount": 170] && set("soft glow") == ["amount": 40] && set("glow at 50%") == ["mix": 50] && set("glow 200%") == ["amount": 200])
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
        // How fast a video runs is said like a style as well.
        let was = try b.clip("c1").duration, slow = b.ok(["op": "style", "clip": "c1", "style": "slow motion"])
        #expect(try slow.warnings.isEmpty && slow.message.contains("twice as long") && b.clip("c1").speed == 0.5 && abs(b.clip("c1").duration - was * 2) < 0.05)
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
    }
}
