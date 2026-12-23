import CoreGraphics
import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXRender

/// Effects, looks, masks, movement and transitions, called the way agents call them.
@Lane3 struct EffectTests {
    // MARK: Finding things

    @Test func everydayWordsLeadToTheRightThing() {
        _ = CommandEngine.library
        for (w, id, kind) in Words.all { #expect(EffectRegistry.shared[id]?.kind == kind, "“\(w)” leads to \(id)") }
        for (w, n) in Words.allPresets { #expect(Words.sound(w)?.preset?.name == n, "“\(w)” leads to the preset “\(n)”") }
        for (w, n) in Words.allTitles { #expect(PresetRegistry.shared.titles.contains { $0.name == n }, "“\(w)” leads to the title “\(n)”") }
        for (w, n) in Words.allStacks { #expect(PresetRegistry.shared.stacks.contains { $0.name == n }, "“\(w)” leads to the stack “\(n)”") }
        for (w, n) in Words.allLooks { #expect(LookStore.shared.all.contains { $0.name == n }, "“\(w)” leads to the look “\(n)”") }
        let filters: [String: String] = ["blur": "gaussianBlur", "Film Grain": "filmGrain", "grain": "filmGrain", "vhs": "vhs", "VHS effect": "vhs", "glitch": "digitalGlitch", "drop-shadow": "dropShadow", "Black & White": "blackWhite", "chroma key": "greenScreen", "letterbox": "cinemaBars", "colorAdjust": "colorAdjust"]
        for (w, id) in filters { #expect(Words.find(w, kinds: [.filter])?.id == id, "\(w)") }
        let cuts = ["fade": "crossfade", "cross dissolve": "crossfade", "fade to black": "dipToColor", "whip pan": "whipPan", "glitch transition": "glitchCut", "zoom": "zoomThrough"]
        for (w, id) in cuts { #expect(Words.find(w, kinds: [.transition])?.id == id, "\(w)") }
        #expect(Words.find("", kinds: nil) == nil)
        #expect(Words.look("cinematic")?.name == "Golden Reel" && Words.look("nothing like it") == nil)
    }

    /// Whoever looks for something doesn't know on which list it is: a crossfade is a transition, a slow zoom is a movement.
    @Test func oneQuestionLooksEverywhere() throws {
        let b = try Bench.trip()
        let places: [(words: String, first: String, command: String)] = [
            ("crossfade", "crossfade", "add_transition"), ("old tape", "vhs", "add_effect"), ("slow zoom", "Slow Push In", "apply_motion"), ("lower third", "", "add_title"), ("countdown", "countdown", "add_generator"), ("reverb", "reverb", "add_effect"),
        ]
        for p in places {
            let r = b.ok(["op": "list_effects", "query": .string(p.words)]), lines = r.message.components(separatedBy: "\n")
            #expect(lines.first?.contains(p.command) == true, "\(p.words): \(lines.first ?? "")")
            if !p.first.isEmpty { #expect(r.data["results"]?.strings?.first == p.first, "\(p.words): \(r.data["results"]?.strings?.prefix(3) ?? [])") }
            #expect(r.message.count < 7000 && r.warnings.isEmpty, "\(p.words)")
        }
        // The names of the lists work as the question and as the category, too.
        for j in [["query": "transition"], ["query": "transitions"], ["category": "transitions"], ["kind": "transitions"]] as [[String: JSON]] {
            #expect(b.ok(.object(j.merging(["op": "list_effects"]) { a, _ in a })).message.contains("whipPan"), "\(j)")
        }
        // What can be done with a property is said, too; and a category that is too narrow doesn't hide what there is.
        #expect(b.ok(["op": "list_effects", "query": "fade"]).message.contains("\"op\": \"animate\""))
        #expect(b.ok(["op": "list_effects", "query": "grain", "category": "color"]).message.contains("filmGrain"))
        #expect(b.ok(["op": "list_effects", "query": "vhs", "kind": "effects"]).data["results"]?.strings?.first == "vhs")
    }

    @Test func listsAreShortEnoughToRead() throws {
        let b = try Bench.trip()
        for j in [["op": "list_effects"], ["op": "list_effects", "query": "glow"], ["op": "list_generators"], ["op": "list_transitions"], ["op": "list_motions"], ["op": "list_looks"], ["op": "list_easings"], ["op": "list_effects", "category": "retro"], ["op": "list_effects", "kind": "sounds", "query": "voice"]] as [JSON] {
            let r = b.ok(j)
            #expect(r.message.count < 7000, "\(j.string()): \(r.message.count) characters")
            #expect(r.warnings.isEmpty)
        }
        #expect(b.ok(["op": "list_effects", "query": "blur"]).data["results"]?.strings?.first == "gaussianBlur")
        #expect(b.ok(["op": "list_transitions", "query": "whip"]).message.contains("whipPan"))
        b.no(["op": "list_effects", "category": "sideways"], "Categories")
        #expect(b.ok(["op": "list_effects", "query": "xyzzy"]).message.contains("No effect fits") )
        let d = b.ok(["op": "describe_effect", "effect": "VHS Tape"])
        for w in ["tracking", "presets: ", "example: {\"op\": \"add_effect\"", "mix"] { #expect(d.message.contains(w)) }
        b.no(["op": "describe_effect", "effect": "Slow Push In"], "use apply_motion")
        b.no(["op": "describe_effect", "effect": "Golden Reel"], "use apply_look")
    }

    /// Every example that describe_effect shows works as it stands.
    @Test func examplesOfEveryEffectWork() throws {
        let b = try Bench.full()
        for d in EffectRegistry.shared.all where d.id != ChimeraFX.effect && !CustomEffects.isMine(d.id) {
            let line = try #require(Library.describe(d).components(separatedBy: "\n").last)
            #expect(line.hasPrefix("example: "))
            var j = try JSON.parse(String(line.dropFirst(9))).object ?? [:]
            if d.kind == .audio { j["clip"] = "c6" }
            let r = b.run(.object(j))
            #expect(r.ok && r.warnings.allSatisfy { !$0.contains("no setting") && !$0.contains("goes from") && !$0.contains("was read as") }, "\(d.id): \(r.all)")
            _ = b.run(["op": "undo"])
        }
    }

    // MARK: Effects of your own

    @Test func effectsOfYourOwnAreDrawnAndCanBeChanged() throws {
        let b = try Bench.colors(), engine = RenderEngine()
        /// The color of the first clip near a corner, where no title is.
        func color(_ t: Double = 0.5) throws -> [Int] {
            let i = try engine.image(b.project, at: t, scale: 0.1).image
            let c = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: i.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.draw(i, in: CGRect(x: -2, y: -2, width: i.width, height: i.height))
            let p = try #require(c.data).assumingMemoryBound(to: UInt8.self)
            return (0..<3).map { Int(p[$0]) }
        }
        func make(_ c: String, _ name: JSON = "Own One") -> JSON { ["op": "create_effect", "definition": ["name": name, "shader": .string("float4 effect(FX fx, P p) { return float4(\(c), 1.0); }")]] }
        b.ok(make("0.0, 0.0, 1.0"))
        b.ok(["op": "add_effect", "clip": "c1", "effect": "ownOne"])
        #expect(try color() == [0, 0, 255])
        // Written anew under the same name: drawn at once, wherever it is used.
        b.ok(make("0.0, 1.0, 0.0"))
        #expect(try color() == [0, 255, 0] && color(0.8) == [0, 255, 0])
        // One that doesn't compile changes nothing.
        b.no(make("nonsense"), "does not compile")
        #expect(try color() == [0, 255, 0])
        // It moves with the clip when that is all it reads.
        b.ok(make("float3(step(0.5, fx.progress))", "Own Two"))
        b.ok(["op": "add_effect", "clip": "c1", "effect": "ownTwo"])
        #expect(try color(0.5) == [0, 0, 0] && color(1.5) == [255, 255, 255])
        for e in ["ownOne", "ownTwo"] as [JSON] { b.ok(["op": "delete_custom_effect", "effect": e]) }
    }

    /// An own effect that is called like a built-in one was saved and promised, and every call for it took the built-in one.
    @Test func ownEffectsHaveNamesOfTheirOwn() throws {
        let b = try Bench.colors()
        func make(_ d: [String: JSON]) -> JSON { ["op": "create_effect", "definition": .object(d.merging(["shader": "float4 effect(FX fx, P p) { return float4(1.0, 0.0, 0.0, 1.0); }", "kind": "generator"]) { $1 })] }
        for (d, own, what) in [(["name": "Grid"], "gridLines", "name."), (["id": "grid", "name": "Red"], "gridLines", "“name” and “id”."), (["id": "red", "name": "VHS Tape"], "vhs", "“name” and “id”."), (["name": "vhs-tape"], "vhs", "name."), (["name": "Dots"], "dotGrid", "name."), (["id": "glow", "name": "Red"], "glow", "“name” and “id”.")] as [([String: JSON], String, String)] {
            b.no(make(d), "“\(own)” is the built-in effect ", "Give yours another \(what)")
        }
        // One that was saved before is what its id was promised for.
        let old = make(["id": "grid", "name": "Grid"])
        try FileManager.default.createDirectory(at: CustomEffects.folder, withIntermediateDirectories: true)
        try #require(old["definition"]).data(pretty: true).write(to: CustomEffects.file("grid"))
        CustomEffects.load()
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "grid", "at": 0]).clip).effects.map(\.type) == ["grid"])
        b.ok(old)
        b.ok(["op": "delete_custom_effect", "effect": "grid"])
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "grid", "at": 0, "duration": 1]).clip).effects.map(\.type) == ["gridLines"])
    }

    /// Shaders of strangers: no loop is without an end, no file is read, and what would keep the screen from moving isn't let in.
    @Test(.timeLimit(.minutes(2))) func ownEffectsAreOnALeash() throws {
        let b = try Bench.colors()
        func make(_ shader: String, _ more: [String: JSON] = [:]) -> JSON { ["op": "create_effect", "definition": .object(["name": "Leash Test", "shader": .string(shader)].merging(more) { $1 })] }
        func effect(_ body: String) -> String { "float4 effect(FX fx, P p) { float s = fx.uv.x; \(body) return float4(s, s, s, 1); }" }
        // Everyday loops do what they say, whatever is around them.
        b.ok(make(effect("s = 0; for (int i = 0, k = 9; i < k; i++, k--) { if (i == 2) continue; s += 0.1; } if (s > 9) for (int i = 0; i < 3; i++) s = 0; else s += 0.2; int n = 0; while (n < 5) { n++; if (n == 4) break; } s += n * 0.05;")))
        b.ok(["op": "add_effect", "clip": "c1", "effect": "leashTest"])
        let i = try RenderEngine(media: nil).image(b.project, at: 0.5, scale: 0.1).image, d = try #require(i.dataProvider?.data as Data?)
        #expect(abs(Int(d[0]) - 204) <= 2, "\(d[0])")
        // Without an end.
        for endless in ["for (;;) { s = fract(s * 1.1 + 0.1); }", "while (true) s = fract(s * 1.1 + 0.1);", "for (float a = 1; a > 0; a += 1) { s = fract(s + 0.1); }"] { b.ok(make(effect(endless))) }
        // Found out before it stops the graphics processor: it would be off then, and the second answer another one.
        for deep in [3, 4, 3, 4] { b.no(make(effect(String(repeating: "for (;;) ", count: deep) + "{ s = fract(s * 1.1 + 0.1); }")), "takes too long") }
        b.no(make("#define L for (;;)\n#define M L L L L\n" + effect("M M M { s = fract(s * 1.1 + 0.1); }")), "takes too long")
        for (shader, says) in [(effect("do { s += 0.1; } while (s < 1);"), "do { … } while"), ("#include \"/etc/hosts\"\n" + effect(""), "#include can't be used"), ("%:inc\\\nlude </etc/hosts>\n" + effect(""), "#include can't be used"),
                               ("#undef for\n" + effect(""), "another meaning"), ("float f(float x) { return x > 1e9 ? x : f(x + 1); }\n" + effect("s = f(s);"), "calls itself"),
                               ("float g(float x);\nfloat f(float x) { return g(x); }\nfloat g(float x) { return f(x) + 1; }\n" + effect("s = f(s);"), "calls itself")] {
            let r = b.no(make(shader), says)
            #expect(!"\(r)".contains("localhost"))
        }
        // The same name with other arguments is another function. The line of a mistake is the one that was written.
        b.ok(make("float n(float x) { return fract(sin(x)); }\nfloat n(float2 q) { return n(q.x + q.y); }\n" + effect("s = n(fx.uv);")))
        b.no(make("// do it\n" + effect("for (int i = 0; i < 3; i++) s += wrong;")), "line 2: error: use of undeclared identifier 'wrong'")
        // Nonsense in the settings.
        b.ok(make(effect("s = p.a;"), ["params": [["id": "a", "kind": "integer", "min": -1e300, "max": 1e300, "default": 1e300], ["id": "b", "kind": "spot", "default": []], ["id": "c", "kind": "choice", "options": ["x", "y"], "default": "z"],
                                                  ["id": "d", "kind": "angle", "default": 1e300]]]))
        let e = try #require(EffectRegistry.shared["leashTest"])
        #expect(e.param("a")?.range == -1e9...1e9 && e.param("b")?.def == .point(Vec2(50, 50)) && e.param("c")?.def == .text("x") && e.param("d")?.def == .number(36000))
        b.no(make(effect(""), ["params": .array((0..<61).map { ["id": .string("p\($0)"), "kind": "number"] })]), "at most 60 settings")
        b.ok(["op": "delete_custom_effect", "effect": "leashTest"])
    }

    // MARK: Effects on clips

    @Test func effectsGoOnAndChange() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "add_effect", "clip": "c1", "effect": "glow", "amount": "80%", "Radius": 60, "sparkle": 4])
        let e = try #require(try b.clip("c1").effects.first)
        #expect(e.type == "glow" && e.params["amount"]?.value == .number(80) && e.params["radius"]?.value == .number(60))
        #expect(r.data["effect"]?.text == e.id)
        #expect(r.warnings.contains { $0.contains("no setting “sparkle”") })
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "settings": ["amount": 20]])
        #expect(try b.clip("c1").effects.first?.params["amount"]?.value == .number(20))
        // Effect settings are properties like any other.
        b.ok(["op": "set", "clip": "c1", "set": ["glow.amount": 33]])
        #expect(try b.clip("c1").effects.first?.params["amount"]?.value == .number(33))
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "enabled": false])
        #expect(try b.clip("c1").effects.first?.enabled == false)
        let twice = b.ok(["op": "add_effect", "clip": "c1", "effect": "Glow"])
        #expect(twice.warnings.contains { $0.contains("already had Glow") })
        b.ok(["op": "remove_effect", "clip": "c1", "effect": "glow"])
        b.ok(["op": "remove_effect", "clip": "c1", "effect": "all"])
        #expect(try b.clip("c1").effects.isEmpty)
        #expect(b.ok(["op": "remove_effect", "clip": "c1"]).message == "Nothing to remove: c1 “Solid” has no effects.")
        b.no(["op": "remove_effect", "clip": "c1", "effect": "glow"], "no effect “glow”")
        #expect(b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "enabled": false]).message == "Nothing to switch off: c1 “Solid” has no effects.")
        b.no(["op": "add_effect", "clip": "c1", "effect": "sparkledust"], "There is no effect “sparkledust”")
        b.no(["op": "set", "clip": "c1", "set": ["scale": 120, "effect": "sparkledust"]], "There is no effect “sparkledust”")
        b.no(["op": "add_effect", "clip": "c1"], "effect")
    }

    /// “It is like that already” was read as done. And another effect than the named one was gone.
    @Test func settingsAndNamesNobodyKnows() throws {
        let b = try Bench.full(), before = try b.clip("c1").effects
        b.no(["op": "set_effect", "clip": "c1", "effect": "glow", "settings": ["sparkle": 80]], "Nothing was changed: “Glow” has no setting “sparkle”. It has: amount")
        let one = b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "settings": ["sparkle": 80, "amount": 20]])
        #expect(one.message.contains("20%") && one.warnings.contains { $0.contains("“sparkle”, so it was ignored") }, "\(one.all)")
        b.ok(["op": "undo"])
        for word in ["filter", "filter_name", "fx"] {
            b.no(["op": "remove_effect", "clip": "c1", .init(word): "vhs"], "no effect “vhs”")
            b.no(["op": "set_effect", "clip": "c1", .init(word): "crt", "enabled": false], "no effect “crt”")
            #expect(try b.clip("c1").effects == before)
        }
        b.ok(["op": "remove_filter", "clip": "c1", "filter": "vignette"])
        #expect(try b.clip("c1").effects.map(\.type) == ["glow"])
        // What a look has no setting for is changed in the look.
        b.ok(["op": "apply_look", "clip": "c2", "look": "Honey Hour"])
        let look = b.ok(["op": "set_effect", "clip": "c2", "effect": "chimeraFX", "settings": ["exposure": 15, "strength": 40]])
        #expect(look.message.contains("keeps the look “Honey Hour” at 40% with your changes") && look.message.contains("Exposure"), "\(look.all)")
        #expect(b.ok(["op": "remove_effect", "clip": "all", "effect": ["glow", "vhs"]]).warnings == ["None of these clips has “vhs”."])
    }

    @Test func presetsAndSeveralAtOnce() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "add_effect", "clip": "all", "effect": "vhs", "preset": "Tracking Trouble"])
        #expect(r.warnings.isEmpty && b.k("c6").effects.isEmpty, "\(r.warnings)")
        for id in ["c1", "c2", "c3", "c5", "c7", "c4"] { #expect(try b.clip(id).effects.last?.type == "vhs") }
        // The effect was wanted in any case; on one that is there already a preset is all that was asked for.
        #expect(b.ok(["op": "add_effect", "clip": "c2", "effect": "vhs", "preset": "Blue Moon"]).warnings.contains { $0.contains("has no preset “Blue Moon”, so none is on. It has: ") && $0.contains(#"To put the first one on: set_effect {"#) })
        b.ok(["op": "undo"])
        b.no(["op": "set_effect", "clip": "c2", "effect": "vhs", "preset": "Blue Moon"], "Presets: ")
        b.no(["op": "add_effect", "clip": "c6", "effect": "glow"], "changes pictures")
        b.ok(["op": "add_effect", "clip": "c6", "effect": "reverb"])
        #expect(try b.clip("c6").effects.map(\.type) == ["reverb"])
        b.ok(["op": "add_effect", "clip": "c2", "effect": "grain, vignette"])
        #expect(try b.clip("c2").effects.map(\.type) == ["vhs", "filmGrain", "vignette"])
        b.ok(["op": "reorder_effects", "clip": "c2", "effect": "vignette", "to": "first"])
        #expect(try b.clip("c2").effects.map(\.type) == ["vignette", "vhs", "filmGrain"])
        // A preset with a change of its own, sent again, changes nothing: no “28% → 30%” is told then.
        let fine: JSON = ["op": "set_effect", "clip": "c2", "effect": "filmGrain", "preset": "Fine Stock", "settings": ["amount": 30]]
        #expect(b.ok(fine).message.contains("preset Fine Stock, amount") && b.ok(fine).message == "Nothing to change: it is like that already.")
        // The tape is there already, with the same settings.
        #expect(b.ok(["op": "copy_effects", "from": "c2", "to": "c3, c5"]).message.contains("Copied Vignette, Film Grain from c2"))
        #expect(try b.clip("c3").effects.map(\.type) == ["vhs", "vignette", "filmGrain"])
        b.ok(["op": "copy_effects", "from": "c2", "to": "c3", "replace": true])
        #expect(try b.clip("c3").effects.map(\.type) == ["vignette", "vhs", "filmGrain"])
        let ids = try b.comp.clips.flatMap { $0.effects.map(\.id) }
        #expect(Set(ids).count == ids.count)
    }

    /// Among “all” are texts: nothing shakes in them, a frame is for whole pictures, and a look for footage.
    @Test func copiesGoWhereTheyShow() throws {
        let b = try Bench.full()
        func on(_ id: ID) -> [String] { b.k(id).effects.map(\.type) }
        b.ok(["op": "remove_effect", "clip": "all", "effect": "all"])
        for e in ["steady", "glow", "polaroid"] { b.ok(["op": "add_effect", "clip": "c1", "effect": .string(e)]) }
        b.ok(["op": "apply_look", "clip": "c1", "look": "Honey Hour"])
        func copy(_ to: JSON) -> CommandResult { b.ok(["op": "copy_effects", "from": "c1", "effects": ["steady", "glow", "instantPhoto", "chimeraFX"], "to": to]) }
        let all = on("c1"), r = copy("all")
        #expect(all.count == 4 && on("c2") == all && on("c3") == all.filter { $0 != "steady" } && on("c4") == ["glow"] && on("c6").isEmpty)
        #expect(r.warnings.contains { $0.hasPrefix("Steady isn't for ") && $0.hasSuffix(", so it was left out there.") } && r.warnings.contains { $0.contains("aren't for \(b.k("c4").label), so they were left out there.") }, "\(r.all)")
        // Who is named with its id gets the look.
        b.ok(["op": "undo"]); _ = copy("c2, c4")
        #expect(on("c4") == ["glow", ChimeraFX.effect] && on("c3").isEmpty)
        // Where only texts are left beside the clip that they come from, “all” still means footage.
        b.ok(["op": "undo"]); b.ok(["op": "delete_clips", "clip": "c2, c3, c5, c7"])
        b.no(["op": "copy_effects", "from": "c1", "effects": "chimeraFX", "to": "all"], "is for footage, and there is no other footage here", #""from": "c1", "to": "c4", "effects": "chimeraFX"}"#)
        #expect(on("c4").isEmpty)
    }

    /// Sent once more, a stack or a copy would show twice, and of two Steadys one does nothing.
    @Test func whatIsThereIsNotAddedAgain() throws {
        var b = try Bench.full()
        func on(_ id: ID) -> [String] { b.k(id).effects.map(\.type) }
        func calm(_ id: ID) -> [Double?] { b.k(id).effects.filter { $0.type == "steady" }.map { $0.params["smoothness"]?.value.number } }
        // How strong it is is how smooth it gets. Its amount is only the zoom that hides the edges.
        let s = b.ok(["op": "stabilize_clip", "clip": "c1", "strength": 40]), e = s.data["effect"]?.text ?? "", who = b.k("c1").label
        #expect(s.message.contains("smoothness 40%") && s.message.contains("zoom Automatic"), "\(s.all)")
        #expect(b.ok(["op": "stabilize_clip", "clip": "c1"]).message.contains("Nothing was added: \(who) has Steady (\(e)) already, and a second one would do nothing."))
        #expect(b.ok(["op": "stabilize_clip", "clip": "c1", "smoothness": 70]).message.contains("smoothness 40% → 70%") && calm("c1") == [70])
        let two = b.ok(["op": "stabilize_clip", "clip": "c1, c2", "smoothness": 90])
        #expect(two.warnings.contains { $0.hasPrefix("\(who) had Steady (\(e)) already, so that one has these settings now.") } && calm("c1") == [90] && calm("c2") == [90], "\(two.all)")
        // Only footage shakes: on a text or a photo it would be there and do nothing.
        b.no(["op": "stabilize_clip", "clip": "c4"], "“Steady” takes the shake out of footage, and c4 “", "is a text clip."); b.no(["op": "add_effect", "clip": "c3", "effect": "steady"], "is an image clip.")
        #expect(b.ok(["op": "stabilize_clip", "clip": "c2, c3", "smoothness": 60]).warnings.contains { $0.hasSuffix("so that one was changed. \(b.k("c3").label) can't have it.") } && calm("c2") == [60] && calm("c3").isEmpty && calm("c4").isEmpty)
        // What a copy can't have it isn't said to have.
        b.ok(["op": "add_effect", "clip": "c2", "effect": "glow"]); b.ok(["op": "copy_effects", "from": "c2", "to": "c4"])
        let twice = b.ok(["op": "copy_effects", "from": "c2", "to": "c4"])
        #expect(twice.message.hasPrefix("Nothing was copied: c4 ") && twice.message.contains(" has Glow already") && twice.warnings.contains { $0.hasPrefix("Steady isn't for c4 ") }, "\(twice.all)")
        b = try Bench.colors()
        // A stack
        let stack: JSON = ["op": "apply_stack", "clip": "c3", "stack": "Basement Tape"], had = b.ok(stack), n = on("c3").count, more = b.ok(stack)
        #expect(had.message.hasPrefix("Added “Basement Tape”") && more.message.hasPrefix("Nothing was added: c3 “Solid” has “Basement Tape” already") && on("c3").count == n, "\(more.all)")
        let next = b.ok(["op": "apply_stack", "clip": "c3, c4", "stack": "Basement Tape"])
        #expect(next.message.contains("to c4") && next.warnings.contains { $0.hasPrefix("c3 “Solid” had it already") } && on("c4") == on("c3") && on("c3").count == n, "\(next.all)")
        // What a clip had of its own isn't counted among what the stack has.
        b.ok(["op": "add_effect", "clip": "c1", "effect": "vignette", "settings": ["amount": 20]]); b.ok(["op": "apply_stack", "clip": "c1", "stack": "Basement Tape"])
        let own = b.k("c1").effects[0].id, again = b.ok(["op": "apply_stack", "clip": "c1", "stack": "Basement Tape"]).message
        #expect(again.hasPrefix("Nothing was added: ") && !again.contains(own + " ") && on("c1").count == n + 1, "\(again)")
        // Copies. What was there with other settings is told, with the call that takes it out.
        b.ok(["op": "add_effect", "clip": "c5", "effect": "glow", "settings": ["amount": 40]])
        let copy: JSON = ["op": "copy_effects", "from": "c5", "to": "c4"]
        b.ok(copy)
        #expect(b.ok(copy).message.hasPrefix("Nothing was copied: ") && on("c4").filter { $0 == "glow" }.count == 1)
        b.ok(["op": "set_effect", "clip": "c5", "effect": "glow", "settings": ["amount": 90]])
        let old = b.k("c4").effects.last?.id ?? "", r = b.ok(copy)
        #expect(r.warnings.contains { $0.contains("had Glow (\(old)) already, and that one shows as well. To keep only the new one: remove_effect {\"project\": \"trip\", \"clip\": \"c4\", \"effect\": \"\(old)\"}") }, "\(r.all)")
    }

    /// The calls that stand in an answer, in their order.
    private func calls(_ text: String) throws -> [JSON] {
        try NSRegularExpression(pattern: #"([a-z_]+) (\{.*?\})(?=[.,]|$)"#).matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let n = Range(m.range(at: 1), in: text), let a = Range(m.range(at: 2), in: text), let o = (try? JSON.parse(String(text[a])))?.object else { return nil }
            return .object(o.merging(["op": .string(String(text[n]))]) { a, _ in a })
        }
    }

    /// They are sent as they stand there, so each has to change what the answer is about and nothing else.
    @Test func theCallsOfTheAnswersWork() throws {
        let b = try Bench.colors(), gray: JSON = ["op": "add_effect", "clip": "c2", "effect": "vhs", "preset": "black_white"]
        // Undo takes back the step before, when this one changed nothing.
        #expect(b.ok(gray).warnings.contains { $0.contains("undo, then add_effect") } && b.ok(gray).warnings == ["“VHS Tape” has no preset “black_white”, so its “saturation” is 0%: it has no colors."])
        b.ok(["op": "batch", "ops": [gray, gray]])
        // What was there before comes off by itself.
        b.ok(["op": "add_effect", "clip": "c3", "effect": "vhs"])
        for c in try calls(b.ok(["op": "set_effect", "clip": "c3", "effect": "vhs", "preset": "black and white"]).warnings[0]) { b.ok(c) }
        #expect(b.k("c3").effects.map(\.type) == ["blackWhite"])
        // The new one gets the preset, and not the other of its kind.
        b.ok(["op": "add_effect", "clip": "c4", "effect": "vhs", "settings": ["noise": 77]])
        for c in try calls(b.ok(["op": "add_effect", "clip": "c4", "effect": "vhs", "preset": "blorp", "called": "Second"]).warnings[0]) { b.ok(c) }
        #expect(b.k("c4").effects.map { $0.params["wear"]?.value.number } == [nil, 35] && b.k("c4").effects[0].params["noise"]?.value.number == 77)
        for c in try calls(b.ok(["op": "add_effect", "clip": "c1, c4", "effect": "vhs", "preset": "blorp", "called": "Third"]).warnings.filter { $0.contains("blorp") }.joined(separator: " ")) { b.ok(c) }
        #expect(b.k("c4").effects.map { $0.params["wear"]?.value.number } == [nil, 35, 35] && b.k("c1").effects.map { $0.params["wear"]?.value.number } == [35])
        // One thing to change, that each has: a sound has no “mix”.
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path)]).clip
        var tried = 0
        for d in EffectRegistry.shared.all where d.stage != .shaky && (d.kind == .audio || d.kind == .filter && d.param("mix") == nil && d.id != "controls") {
            let add: JSON = ["op": "add_effect", "clip": .string(d.kind == .audio ? song : "c5"), "effect": .string(d.id)]
            guard b.run(add).ok, case let r = b.ok(add), let c = try calls(r.message).first else { continue }
            // (An equalizer that does nothing yet gets a preset.)
            #expect(r.message.hasPrefix("Nothing was added") && ["→", "preset"].contains(where: b.ok(c).message.contains), "\(d.id): \(r.all)")
            tried += 1
        }
        #expect(tried > 15)
    }

    /// Of several effects for several clips each is told what it got, and the same mask doesn't lie there twice.
    @Test func whoHadWhat() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_effect", "clip": "c1", "effect": "vhs"]); b.ok(["op": "add_effect", "clip": "c2", "effect": "glow"])
        let r = b.ok(["op": "add_effect", "clip": "c1, c2", "effect": "vhs, glow"])
        #expect(r.message.hasPrefix("Added Glow (") && r.message.contains(") to c1 “Solid” and VHS Tape (") && r.warnings == ["c1 “Solid” had VHS Tape already and c2 “Solid” had Glow already, so those weren't added again."], "\(r.all)")
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path)]), two = b.ok(["op": "add_effect", "clip": .string("\(song.clip), c5"), "effect": "vignette, reverb"])
        #expect(two.warnings == ["\(b.k(song.clip).label) can't have Vignette and c5 “Solid” can't have Reverb."] && b.k("c5").effects.map(\.type) == ["vignette"], "\(two.all)")
        let oval: JSON = ["op": "add_mask", "clip": "c3", "shape": "ellipse"], m = b.ok(oval).data["mask"]?.text ?? "", again = b.ok(oval)
        #expect(again.message.hasPrefix("Nothing was added: c3 “Solid” has this mask already (\(m)). To change it: set_mask {") && b.k("c3").masks.count == 1, "\(again.all)")
        for c in try calls(again.message) { b.ok(c) }
        #expect(b.k("c3").masks[0].props["feather"]?.value.number == 60)
        #expect(b.ok(["op": "add_mask", "clip": "c3, c4", "shape": "ellipse"]).message.contains("Added masks"))
        #expect(b.ok(["op": "add_mask", "clip": "c4, c5", "shape": "ellipse"]).warnings.contains { $0.hasPrefix("c4 “Solid” had it already") } && b.k("c4").masks.count == 1 && b.k("c5").masks.count == 1)
    }

    @Test func shortcutsPutEffectsOn() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c2", "set": ["shadow": true, "blur": 12]])
        #expect(try b.clip("c2").effects.map(\.type).sorted() == ["dropShadow", "gaussianBlur"])
        b.ok(["op": "set", "clip": "c2", "set": ["blur": 30]])
        #expect(try b.clip("c2").effects.first { $0.type == "gaussianBlur" }?.params["radius"]?.value == .number(30))
        b.ok(["op": "set", "clip": "c2", "set": ["shadow": false]])
        #expect(try b.clip("c2").effects.map(\.type) == ["gaussianBlur"])
        b.ok(["op": "set", "clip": "c1", "set": ["saturation": -40, "contrast": 20]])
        #expect(try b.clip("c1").effects.map(\.type) == ["colorAdjust"])
    }

    /// Who names one color gets a border in that color all round.
    @Test func aBorderInOneColor() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_effect", "clip": "c1", "effect": "white border"]); b.ok(["op": "add_border", "clip": "c2", "color": "white", "width": 10]); b.ok(["op": "style", "clip": "c3", "style": "white border"])
        b.ok(["op": "add_effect", "clip": "c4", "effect": "border", "settings": ["width": 8]]); b.ok(["op": "set_effect", "clip": "c4", "effect": "border", "settings": ["color": "white"]])
        for id in ["c1", "c2", "c3", "c4"] { let e = try b.clip(id).effects.last; #expect(e?.params["color"]?.value == .color(.white) && e?.params["style"]?.value.text == "solid", "\(id)") }
        // Another width is no other color.
        b.ok(["op": "add_effect", "clip": "c6", "effect": "border", "settings": ["color": "red", "style": "gradient"]]); b.ok(["op": "set_effect", "clip": "c6", "effect": "border", "settings": ["width": 9]])
        #expect(try b.clip("c6").effects.last?.params["style"] == nil && b.clip("c6").effects.last?.params["width"]?.value.number == 9)
        // Two colors, and a preset that has two, stay.
        for more in [["settings": ["color": "white", "second": "navy"]], ["preset": "Candy", "settings": ["color": "white"]]] as [[String: JSON]] {
            b.ok(.object(["op": "add_effect", "clip": "c5", "effect": "border", "called": .string("b\(more.count)")].merging(more) { a, _ in a }))
            #expect(try b.clip("c5").effects.last?.params["style"] == nil, "\(more)")
        }
    }

    /// What comes and goes by chance is there all the time where it has no time for that.
    @Test func aShortGlitchIsSeen() throws {
        let b = try Bench.colors()
        func often(_ call: JSON) throws -> (Double?, CommandResult) { let r = b.ok(call); return (try b.clip(r.clip).effects.last?.params["often"]?.value.number, r) }
        let (much, r) = try often(["op": "add_effect", "clip": "c1", "effect": "glitch", "start": 0.5, "duration": 0.3])
        #expect(much == 100 && r.warnings.contains { $0.hasSuffix("So “often” was set to 100%.") }, "\(r.all)")
        #expect(try often(["op": "add_adjustment", "effect": "glitch", "preset": "Small Twitches", "at": 3, "duration": 0.5]).0 == 100 && often(["op": "add_adjustment", "effect": "stutter", "at": 4, "duration": 0.5]).0 == 100)
        // What was asked for stays, and a longer one comes and goes.
        #expect(try often(["op": "add_adjustment", "effect": "glitch", "at": 5, "duration": 0.5, "settings": ["often": 40]]).0 == 40 && often(["op": "add_adjustment", "effect": "glitch", "at": 6, "duration": 2]).0 == nil)
        let n = try b.comp.clips.count
        #expect(b.ok(["op": "add_adjustment", "effect": "glitch", "at": 0.5, "duration": 0.3]).message.hasPrefix("Nothing was added"))
        #expect(try b.comp.clips.count == n)
    }

    /// Texts have a soft shadow of their own. One with a color or a place is the effect.
    @Test func shadowsOfTexts() throws {
        let b = try Bench.colors()
        func dark() throws -> Double { try b.clip("c6").prop("shadow").value.number }
        for (say, is_) in [(true, 50), (80, 80), ("off", 0), (1, 50), ("30%", 30), (false, 0)] as [(JSON, Double)] {
            b.ok(["op": "set", "clip": "c6", "set": ["shadow": say]])
            #expect(try dark() == is_ && b.clip("c6").effects.isEmpty)
        }
        b.ok(["op": "set", "clip": "c6", "set": ["textShadow": 40]])
        #expect(try dark() == 40)
        b.ok(["op": "set", "clip": "c6", "set": ["shadow": ["color": "red", "distance": 12]]])
        #expect(try b.clip("c6").effects.map(\.type) == ["dropShadow"] && dark() == 40)
        b.ok(["op": "set", "clip": "c6", "set": ["shadow": false]])
        #expect(try b.clip("c6").effects.isEmpty)
    }

    // MARK: Looks

    @Test func looksByNameValuesAndStrength() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "apply_look", "clip": "all", "look": "Golden Reel", "strength": 60])
        // Footage and groups get it; the title keeps its colors.
        #expect(r.message.contains("c4 “Hello” kept its colors") && r.warnings.isEmpty)
        for id in ["c1", "c2", "c3", "c5", "c7"] {
            let e = try #require(try b.clip(id).effects.last)
            #expect(e.type == ChimeraFX.effect && e.params["strength"]?.value == .number(60) && e.params["look"]?.value.text.contains("Golden Reel") == true)
        }
        b.ok(["op": "apply_look", "clip": "c1", "look": "black and white"])
        let e = try #require(try b.clip("c1").effects.last)
        #expect(try b.clip("c1").effects.count == 3 && e.params["strength"] == nil && e.params["look"]?.value.text.contains("Silver") == true)
        #expect(b.ok(["op": "get_clip", "clip": "c1"]).message.contains("look “Silver”"))
        let v = b.ok(["op": "apply_look", "clip": "c4", "exposure": 0.5, "warmth": 20, "contrast": 0.2])
        #expect(v.message.contains("Exposure (+0.50 stops)") && v.warnings.contains { $0.contains("read as stops") } && v.warnings.contains { $0.contains("“contrast” goes to 100") })
        b.ok(["op": "apply_look", "clip": "c4", "strength": 40])
        #expect(try b.clip("c4").effects.last?.params["strength"]?.value == .number(40))
        // Under cinema bars, which stay black.
        b.ok(["op": "add_effect", "clip": "c2", "effect": "cinemaBars"])
        b.ok(["op": "remove_effect", "clip": "c2", "effect": "chimeraFX"])
        b.ok(["op": "apply_look", "clip": "c2", "look": "Golden Reel"])
        #expect(try b.clip("c2").effects.map(\.type).suffix(2) == ["chimeraFX", "cinemaBars"])
        // Copied, it takes the place of the look that is there.
        b.ok(["op": "copy_effects", "from": "c1", "to": "c2", "effects": "chimeraFX"])
        #expect(try b.clip("c2").effects.map(\.type).suffix(2) == ["chimeraFX", "cinemaBars"] && b.clip("c2").effects.filter { $0.type == ChimeraFX.effect }.map { $0.params["look"] } == [e.params["look"]])
        b.no(["op": "apply_look", "clip": "c1", "look": "Neverland"], "There are: ")
        b.no(["op": "apply_look", "clip": "c1"], #"list_effects {"kind": "looks"}"#)
        b.no(["op": "apply_look", "clip": "c6", "look": "Silver"], "sound")
        // Named alone, a title is graded too.
        b.ok(["op": "apply_look", "clip": "c4", "look": ["exposure": 10, "grain": 20]])
        // A name and how much of it is that look, and not an empty one that is called so.
        let half = b.ok(["op": "apply_look", "clip": "c4", "look": ["name": "teal punch", "strength": 50]]).message
        #expect(half.contains("has the look “Teal Punch”: Teal & Orange") && half.contains(" at 50%"), "\(half)")
        // Of one video and one title, “all” is about the video, too.
        let two = try Bench.trip(), video = two.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip, title = two.ok(["op": "add_text", "text": "Hi"]).clip
        #expect(two.ok(["op": "apply_look", "clip": "all", "look": "Silver"]).message.hasSuffix(" A look is for footage: \(title) “Hi” kept its colors."))
        two.ok(["op": "style", "clip": "all", "style": "warm"])
        #expect(try two.clip(title).effects.isEmpty && two.clip(video).effects.count == 1)
    }

    /// More light after a look took the look away again, and "a bit warmer" did, too.
    @Test func valuesChangeTheLookThatIsThere() throws {
        let b = try Bench.full()
        func look(_ id: String) throws -> JSON { try JSON.parse(b.clip(id).effects.last { $0.type == ChimeraFX.effect }?.params["look"]?.value.text ?? "{}") }
        func has(_ name: String, _ id: String = "c1") throws -> Double { ChimeraFX.amount(of: name, in: try look(id)).tidy }
        b.ok(["op": "apply_look", "clip": "c1", "look": "Honey Hour", "strength": 40])
        let r = b.ok(["op": "apply_look", "clip": "c1", "exposure": 15]), share = try b.clip("c1").effects.last?.params["strength"]?.value
        #expect(r.message.contains("c1 “beach” keeps the look “Honey Hour” at 40% with your changes: ") && share == .number(40) && r.warnings.isEmpty, "\(r.all)")
        #expect(try look("c1")["name"]?.text == "Honey Hour" && has("exposure") == 15 && has("temperature") == 22)
        // A second value takes the place of the first, and a 0 that was only filled in says nothing.
        let z = b.ok(["op": "apply_look", "clip": "c1", "exposure": 10, "contrast": 0, "saturation": 0, "temperature": 0, "black_white": false])
        #expect(try has("exposure") == 10 && has("contrast") == 12.5 && has("temperature") == 22)
        #expect(z.warnings.count == 1 && z.warnings[0].contains("the look keeps its contrast and temperature. To take one of them out: apply_look {\"clip\": \"c1\", \"contrast\": 0}"), "\(z.all)")
        b.ok(["op": "apply_look", "clip": "c1", "contrast": 0])
        #expect(try has("contrast") == 0 && has("temperature") == 22)
        // “warmer” is meant from how it looks now.
        b.ok(["op": "style", "clip": "c1", "style": "a bit warmer, brighter"])
        #expect(try has("temperature") == 39.5 && has("exposure") == 40 && look("c1")["name"]?.text == "Honey Hour")
        // “Contrast 20” in the place of a look is what it is to have, however often it is sent.
        for _ in 1...2 { b.ok(["op": "apply_look", "clip": "c1", "look": "contrast 20, brightness 1.2"]) }
        #expect(try has("contrast") == 20 && has("exposure") == 13.2 && look("c1")["name"]?.text == "Honey Hour")
        b.ok(["op": "apply_look", "clip": "c3", "black_white": true])
        #expect(b.ok(["op": "apply_look", "clip": "c3", "contrast": 20]).message.contains("keeps its grade with your changes: Contrast (+16%), Black & White"))
        let all = b.ok(["op": "apply_look", "clip": "c1, c3, c5", "grain": 30]).message
        #expect(all.contains("c1 “beach” keeps the look “Honey Hour” at 40%") && all.contains("c3 “sunset” keeps its grade") && all.contains("c5 “tower” has a grade from your values"), "\(all)")
        #expect(!b.ok(["op": "apply_look", "clip": "c3", "black_white": false]).message.contains("Black & White"))
        b.no(["op": "apply_look", "clip": "c2", "black_white": false], "Say which “look”")
    }

    /// A look that is switched off comes on again, and one in a mask is for that part alone.
    @Test func looksThatAreOffOrInAMask() throws {
        let b = try Bench.full()
        func looks(_ k: ID) -> [String] { b.k(k).effects.filter { $0.type == ChimeraFX.effect }.map { "\(Show.look($0) ?? "?") \($0.params["strength"]?.value.number ?? 100) \($0.enabled) \($0.mask ?? "-")" } }
        b.ok(["op": "apply_look", "clip": "c3", "look": "Golden Reel"]); b.ok(["op": "set_effect", "clip": "c3", "effect": "Golden Reel", "enabled": false])
        #expect(b.ok(["op": "apply_look", "clip": "c3", "look": "Silver"]).warnings == ["The look on c3 “sunset” was switched off, and is on again now."] && looks("c3") == ["Silver 100.0 true -"])
        let m = b.ok(["op": "add_mask", "clip": "c2", "shape": "ellipse"]).data["mask"]?.text ?? ""
        b.ok(["op": "add_effect", "clip": "c2", "effect": "Silver", "mask": .string(m)])
        // How strong it is can only be about that one, a new look is for the picture around it.
        b.ok(["op": "apply_look", "clip": "c2", "strength": 40]); b.ok(["op": "apply_look", "clip": "c2", "look": "Golden Reel"])
        #expect(looks("c2") == ["Golden Reel 100.0 true -", "Silver 40.0 true \(m)"])
        let was = b.k("c2").effects
        b.ok(["op": "set_effect", "clip": "c2", "effect": "Silver", "settings": ["contrast": 30]])
        #expect(b.k("c2").effects[0] == was[0] && b.k("c2").effects[1].params["look"] != was[1].params["look"])
        #expect(b.ok(["op": "apply_look", "clip": "c2", "strength": 200]).warnings == ["“strength” goes from 0 to 100, so 200 became 100."] && looks("c2")[0] == "Golden Reel 100.0 true -")
        // A clip has one look, so one of them is copied, and takes the place of the one that is there.
        let r = b.ok(["op": "copy_effects", "from": "c2", "to": "c3"])
        #expect(looks("c3") == ["Golden Reel 100.0 true -"] && !r.all.contains("remove_effect") && r.warnings.contains { $0.hasPrefix("The new look took the place of “Silver” (") && $0.hasSuffix(" on c3 “sunset”: a clip has one look.") } && r.warnings.contains { $0.hasPrefix("A clip has one look, so of those on c2 only “Golden Reel” (") }, "\(r.all)")
    }

    /// The same for what a style puts on, and for a stack.
    @Test func stylesAndStacksForAPart() throws {
        let b = try Bench.full(), beach = b.k("c2"), stack = "tealOrange halation filmGrain vignette cinemaBars"
        /// The clip that was made last.
        func new() -> String { b.c.clips.max { Int($0.id.dropFirst()) ?? 0 < Int($1.id.dropFirst()) ?? 0 }.map { k in "\(k.kind) “\(k.name)” \(k.effects.map(\.type).joined(separator: " ")) \(k.start.short)–\(k.end.short)" } ?? "" }
        for (j, says) in [(["op": "style", "style": "black and white"], "“Black & White” blackWhite"), (["op": "style", "style": "moody, vhs"], "“Midnight Blue + Vignette + VHS Tape” chimeraFX vignette vhs"), (["op": "apply_stack", "stack": "Matinee"], "“Matinee” \(stack)")] as [(JSON, String)] {
            let j = JSON.object((j.object ?? [:]).merging(["clip": "c2", "start": 1, "end": 3]) { a, _ in a }), n = b.c.clips.count, r = b.ok(j)
            #expect(new() == "adjustment \(says) 6–8" && r.warnings.contains("An effect lasts as long as its clip. For 0:06.00–0:08.00 it is an adjustment clip over c2.") && !r.all.contains("does nothing") && b.k("c2") == beach, "\(new()): \(r.all)")
            // Sent once more it is there, and all of it is one step.
            #expect(b.ok(j).message.hasPrefix("Nothing was ") && b.c.clips.count == n + 1)
            b.ok(["op": "undo"])
            #expect(b.c.clips.count == n)
            b.ok(["op": "batch", "ops": [j]])
            #expect(new() == "adjustment \(says) 6–8")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "style", "clip": "c2", "style": "vhs", "start": 0, "end": 4]).warnings == ["c2 is 4 s long, so all of it has the effect."] && b.k("c2").effects.map(\.type) == ["vhs"])
        b.ok(["op": "style", "clip": "c2", "style": "snow", "start": 1, "end": 3])
        #expect(new() == "solid “Snow” snow 6–8")
        // What is to be taken off is only taken off of a whole clip, and what a stack doesn't take is no setting of its effects.
        for w in ["crt", "snow", "pulse"] { #expect(b.ok(["op": "style", "clip": "c2", "style": .string("\(w), no vhs"), "start": 1, "end": 3]).all.contains("Nothing was taken off. That is only possible for a whole clip: style {") && b.k("c2").effects.map(\.type) == ["vhs"], "\(w)") }
        #expect(b.ok(["op": "apply_stack", "clip": "c2", "stack": "Matinee", "strength": 40, "start": 1, "end": 3]).all.components(separatedBy: "“strength”").count == 2)
        // What takes the shake out of footage does nothing over it, so that is for the whole clip, and the answer says it.
        #expect(b.ok(["op": "style", "clip": "c2", "style": "steady", "start": 1, "end": 3]).warnings.contains { $0.hasPrefix("style doesn't take “end” or “start”") } && b.k("c2").effects.map(\.type) == ["vhs", "steady"])
        // Several clips have only the time of the video in common.
        for (j, says) in [(["op": "style", "style": "warmer, vhs"], "“Grade” chimeraFX vhs"), (["op": "apply_stack", "stack": "Matinee"], "“Teal & Orange” \(stack)")] as [(JSON, String)] {
            let way = b.no(.object((j.object ?? [:]).merging(["clip": "c2, c3", "start": 1, "end": 3]) { a, _ in a }), "For a part of the video: add_adjustment {").message.components(separatedBy: "add_adjustment ").last ?? ""
            b.ok(.object((try JSON.parse(String(way.dropLast())).object ?? [:]).merging(["op": "add_adjustment"]) { a, _ in a }))
            #expect(new() == "adjustment \(says) 1–3", "\(way)")
        }
        // A movement has times of its own.
        #expect(b.ok(["op": "style", "clip": "c5", "style": "pulse", "start": 1, "end": 2]).message.contains("Pulse (1 s at 0:01.00)"))
        let both = try calls(b.no(["op": "style", "clip": "c5", "style": "pulse, crt", "start": 0.5, "end": 1], "is a call of its own: style {").message)
        #expect(both.count == 2 && both.map { b.ok($0).message.contains("CRT") } == [true, false])
        b.no(["op": "style", "clip": "c5", "style": "fade in, crt", "duration": 1], #""style": "fade in", "clip": "c5", "duration": 1}"#)
        #expect(b.ok(["op": "style", "clip": "c5", "style": "blur", "from": 0, "to": 20]).warnings.contains { $0.hasPrefix("style doesn't take “from” or “to”") })
    }

    /// An effect lasts as long as its clip. With times it is an adjustment clip over that part, or the answer says what does it.
    @Test func timesBesideEffects() throws {
        let b = try Bench.full()
        func new(_ r: CommandResult) throws -> String { let k = try b.clip(r.clip); return "\(k.kind) \(k.effects.map(\.type).joined(separator: " ")) \(k.start.short)–\(k.end.short)" }
        #expect(try new(b.ok(["op": "add_effect", "clip": "c2", "effect": "vhs and glow", "start": 1, "duration": 2])) == "adjustment vhs glow 6–8")
        #expect(try new(b.ok(["op": "add_effect", "clip": "c2", "effect": "clouds", "start": 1, "duration": 2])) == "solid clouds 6–8")
        // (Beats are every half second, and the first is at 0.)
        #expect(try new(b.ok(["op": "add_effect", "clip": "c2", "effect": "kaleidoscope", "start": "beat 13", "end": "end"])) == "adjustment kaleidoscope 6–9")
        // “Duration” is another word for the pause between two strikes, but not beside a start.
        #expect(try new(b.ok(["op": "add_effect", "clip": "c2", "effect": "lightning", "start": 1, "duration": 2])) == "solid lightning 6–8")
        #expect(b.ok(["op": "add_effect", "clip": "c2", "effect": "vhs", "start": 0, "duration": 4]).warnings == ["c2 is 4 s long, so all of it has the effect."])
        // Among the settings they are meant the same way, and each of several can have its own.
        #expect(try new(b.ok(["op": "add_effect", "clip": "c2", "effect": "pixelate", "settings": ["size": 40, "start": 1, "end": 3]])) == "adjustment pixelate 6–8")
        b.ok(["op": "add_effect", "clip": "c5", "effect": [["type": "vhs", "start": 1, "duration": 2], ["type": "vignette"]]]); b.ok(["op": "add_effect", "clip": "c5", "effect": "crt, Silver", "start": 1, "duration": 2])
        #expect(try b.clip("c5").effects.map(\.type) == ["vignette"] && b.comp.clips.filter { $0.kind == .adjustment && $0.start == 14 && $0.end == 16 }.count == 3)
        // Beside the clip: both calls work.
        let over = b.no(["op": "add_effect", "clip": "c2", "effect": "crt", "start": 12, "end": 14], "c2 “beach” is over by then: it is 4 s long, and “start” and “end” are seconds from its start. For its last 2 s: add_effect {", " For that time of the video, whatever is there: add_adjustment {"), ways = try calls(over.message)
        #expect(try ways.map { try new(b.ok($0)) } == ["adjustment crt 7–9", "adjustment crt 12–14"], "\(over.message)")
        // Several clips have only the time of the video in common.
        for (j, says) in [(["op": "add_effect", "clip": "c2, c3", "effect": "crt, glow", "start": 1, "duration": 2, "settings": ["mix": 50]], "An effect lasts as long as its clip. For a part of the video: "), (["op": "apply_look", "clip": "all", "look": "Silver", "strength": 40, "start": 1, "duration": 2], "A look lasts as long as its clip. For a part of the video: ")] as [(JSON, String)] {
            for c in try calls(b.no(j, says).message) { let r = b.ok(c); #expect(try new(r).hasSuffix(" 1–3") && b.clip(r.clip).effects.allSatisfy { $0.params["mix"] == Prop(50) || $0.params["strength"] == Prop(40) }, "\(r.all)") }
        }
        b.no(["op": "apply_look", "clip": "c20, c21", "look": "Silver", "start": 0.5, "duration": 1], #""at": 0.5, "duration": 1, "comp": "comp1"}"#)
        #expect(b.ok(["op": "add_effect", "clip": "c2, c3", "effect": "crt", "start": 0, "duration": 19]).warnings == ["All of these clips are within that time, so each has the effect from its start to its end."])
        // A sound has no adjustment clip, so it is cut.
        for c in try calls(b.no(["op": "add_effect", "clip": "c6", "effect": "echo", "start": 1, "duration": 2], "A sound effect lasts as long as its clip.").message) { b.ok(c) }
        #expect(try b.row(-1).hasPrefix("c6 0-1, ") && b.comp.clips.contains { $0.kind == .audio && $0.start == 1 && $0.end == 3 })
        for c in try calls(b.no(["op": "add_effect", "clip": "lane -1", "effect": "echo", "start": 1, "duration": 2], " At that time there is only ").message) { b.ok(c) }
        #expect(try b.comp.clips.filter { $0.kind == .audio }.map(\.effects.count) == [0, 1, 0])
        let beside = try b.comp.clips.filter { $0.kind == .audio && $0.start != 1 }.map(\.id).joined(separator: ", ")
        b.no(["op": "add_effect", "clip": .string(beside), "effect": "echo", "start": 1, "duration": 2], "None of these clips is there at 0:01.00–0:03.00.")
        // From 0 to 20 of a blur can only be its value.
        b.ok(["op": "add_effect", "clip": "c3", "effect": "blur", "from": 0, "to": 20])
        #expect(try b.clip("c3").effects.last?.params["radius"]?.keys.map(\.v.number) == [0, 20])
    }

    /// Over round corners a border filled them up again. It lies under them and is as round as they are, whichever of the two comes first, and one wish is one border.
    @Test func aBorderRunsAlongRoundCorners() throws {
        let b = try Bench.colors()
        func isJoined(_ id: ID, _ radius: Double = 90) -> Bool { let e = b.k(id).effects; return e.map(\.type) == ["border", "roundCorners"] && e[0].params["radius"]?.value.number == radius && e[1].params["border"] == nil }
        b.ok(["op": "style", "clip": "c1", "style": "rounded corners with a white border"]); b.ok(["op": "style", "clip": "c2", "style": "white border and rounded corners"])
        b.ok(["op": "add_effect", "clip": "c3", "effect": ["rounded corners", "white border"]]); b.ok(["op": "add_effect", "clip": "c4", "effect": "white border"])
        #expect(b.ok(["op": "add_effect", "clip": "c4", "effect": "rounded corners"]).warnings.contains("Border runs along the round corners now: radius 0 px → 90 px."))
        for id in ["c1", "c2", "c3", "c4"] { #expect(isJoined(id) && b.k(id).effects[0].params["color"]?.value == .color(.white), "\(id): \(b.k(id).effects)") }
        // Sent again it is the same one.
        #expect(b.ok(["op": "add_effect", "clip": "c4", "effect": "white border"]).message.hasPrefix("Nothing was added") && isJoined("c4"))
        // It goes along with them, and is square without them.
        #expect(b.ok(["op": "set_effect", "clip": "c1", "effect": "roundCorners", "settings": ["radius": 43]]).message.contains("radius 90 px → 43 px, Border radius 90 px → 43 px") && isJoined("c1", 43))
        b.ok(["op": "set_effect", "clip": "c1", "effect": "roundCorners", "preset": "Card"]); #expect(isJoined("c1", 69.8))
        b.ok(["op": "set", "clip": "c1", "set": ["roundCorners.size": 100]]); #expect(isJoined("c1", 60))
        b.ok(["op": "remove_effect", "clip": "c1", "effect": "rounded corners"]); #expect(b.k("c1").effects.map(\.type) == ["border"] && b.k("c1").effects[0].params["radius"] == nil)
        // One that was given a radius keeps it, and one that runs outside of the picture lies over the corners.
        b.ok(["op": "set_effect", "clip": "c2", "effect": "border", "settings": ["radius": 10]]); b.ok(["op": "set_effect", "clip": "c2", "effect": "roundCorners", "settings": ["radius": 50]]); #expect(isJoined("c2", 10))
        b.ok(["op": "add_effect", "clip": "c5", "effect": "rounded corners"]); b.ok(["op": "add_effect", "clip": "c5", "effect": "border", "settings": ["inset": -20]])
        #expect(b.k("c5").effects.map(\.type) == ["roundCorners", "border"] && b.k("c5").effects[1].params["radius"]?.value.number == 110)
        b.ok(["op": "remove_effect", "clip": "c5", "effect": "border"]); b.ok(["op": "add_effect", "clip": "c5", "effect": "border", "settings": ["radius": 0]]); #expect(b.k("c5").effects[0].type == "border" && b.k("c5").effects[0].params["radius"] == nil)
    }

    // MARK: Masks and mattes

    @Test func masks() throws {
        let b = try Bench.colors()
        let m = b.ok(["op": "add_mask", "clip": "c1", "shape": "circle", "size": "40%", "softness": 30]).data["mask"]?.text ?? ""
        var k = try #require(try b.clip("c1").masks.first)
        #expect(k.id == m && k.shape == .ellipse && k.props["size"]?.value == .point(Vec2(40, 40)) && k.props["feather"]?.value == .number(30))
        b.ok(["op": "set_mask", "clip": "c1", "set": ["center": "30%, 40%", "inverted": true], "feather": 5])
        k = try #require(try b.clip("c1").masks.first)
        #expect(k.inverted && k.props["center"]?.value == .point(Vec2(30, 40)) && k.props["feather"]?.value == .number(5))
        // Parts of one are parts, not percent.
        #expect(b.ok(["op": "set_mask", "clip": "c1", "size": [0.5, 0.25]]).warnings.contains { $0.contains("percent") })
        #expect(try b.clip("c1").masks.first?.props["size"]?.value == .point(Vec2(50, 25)))
        // An effect that takes the mask of a clip lets all of the clip be seen again. Who gives it to a second one knows.
        for (i, call) in ([["op": "add_effect", "clip": "c3", "effect": "glow"], ["op": "set_effect", "clip": "c4", "effect": "vhs"]] as [JSON]).enumerated() {
            let id = "c\(i + 3)", m = b.ok(["op": "add_mask", "clip": .string(id), "shape": "ellipse"]).data["mask"]?.text ?? ""
            if i == 1 { b.ok(["op": "add_effect", "clip": .string(id), "effect": "vhs"]) }
            let first = b.ok(.object((call.object ?? [:]).merging(["mask": .string(m)]) { $1 }))
            #expect(first.warnings.contains { $0.hasPrefix("Until now \(m) cut \(id) “Solid”. Now it only says where") }, "\(first.all)")
            #expect(!b.ok(["op": "add_effect", "clip": .string(id), "effect": "sepia", "mask": .string(m)]).warnings.contains { $0.contains("Until now") })
        }
        b.ok(["op": "add_mask", "clip": "c1", "path": [[10, 10], [90, 10], [50, 90]]])
        #expect(try b.clip("c1").masks.last?.shape == .path)
        b.no(["op": "add_mask", "clip": "c1", "shape": "path"], "corners")
        b.no(["op": "add_mask", "clip": "c1", "shape": "hexagon"], "ellipse, rectangle or path")
        // For one effect only.
        b.ok(["op": "add_effect", "clip": "c2", "effect": "blur"])
        b.ok(["op": "add_mask", "clip": "c2", "effect": "blur"])
        #expect(try b.clip("c2").effects.first?.mask == b.clip("c2").masks.first?.id)
        // (Turned around, or taken away from the picture, it leaves out its inside.)
        for (more, words) in [(["inverted": true], "everywhere but inside it"), (["mode": "subtract"], "everywhere but inside it"), ([:], "only works inside it")] as [([String: JSON], String)] {
            #expect(b.ok(.object(["op": "add_mask", "clip": "c2", "shape": "rectangle", "effect": "blur"].merging(more) { $1 })).message.contains(words), "\(more)")
        }
        // The only one of its shape needs no number.
        b.ok(["op": "remove_mask", "clip": "c1", "shape": "circle"])
        #expect(try b.clip("c1").masks.map(\.shape) == [.path])
        b.ok(["op": "remove_mask", "clip": "c1"])
        #expect(try b.clip("c1").masks.isEmpty)
        b.no(["op": "set_mask", "clip": "c1", "feather": 2], "no mask")
    }

    /// A mask that was only there for an effect would cut the whole clip without it.
    @Test func masksGoWithTheirEffect() throws {
        let b = try Bench.colors(), off: JSON = ["op": "remove_effect", "clip": "c1", "effect": "blur"]
        func masks() throws -> [ID] { try b.clip("c1").masks.map(\.id) }
        b.ok(["op": "add_effect", "clip": "c1", "effect": "blur"])
        let one = b.ok(["op": "add_mask", "clip": "c1", "effect": "blur"]).data["mask"]?.text ?? "", r = b.ok(["op": "add_mask", "clip": "c1", "effect": "blur", "size": 30]), two = r.data["mask"]?.text ?? ""
        #expect(try masks() == [two] && b.clip("c1").effects[0].mask == two && r.warnings == ["An effect has one mask, so this one took the place of \(one)."], "\(r.all)")
        for j in [off, ["op": "set_effect", "clip": "c1", "effect": "blur", "mask": "none"], ["op": "apply_stack", "clip": "c1", "stack": "Basement Tape", "replace": true], ["op": "batch", "ops": [off, ["op": "add_text", "text": "Bye"]]]] as [JSON] {
            let r = b.ok(j)
            #expect(try masks().isEmpty && r.warnings.filter { $0 == "Mask \(two) was only there for Gaussian Blur, so it was taken off." }.count == 1, "\(r.all)")
            b.ok(["op": "undo"])
        }
        // A later step can still want it, and what another effect uses stays.
        b.ok(["op": "batch", "ops": [off, ["op": "add_effect", "clip": "c1", "effect": "pixelate", "mask": .string(two)], ["op": "add_effect", "clip": "c1", "effect": "glow", "mask": .string(two)]]])
        b.ok(["op": "remove_effect", "clip": "c1", "effect": "pixelate"])
        #expect(try masks() == [two] && b.clip("c1").effects.map(\.mask) == [two])
        #expect(b.ok(["op": "remove_mask", "clip": "c1"]).message == "Removed 1 mask from c1 “Solid”. Glow works on the whole picture now.")
        // One that cuts the clip has nothing to do with its effects.
        b.ok(["op": "add_mask", "clip": "c1", "shape": "ellipse"]); b.ok(["op": "remove_effect", "clip": "c1", "effect": "glow"])
        #expect(try masks().count == 1)
    }

    /// Who can't see the picture has to be told that a cutout has nothing to cut out.
    @Test func nobodyToCutOut() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.wall.path), "duration": 2])
        #expect(b.ok(["op": "add_effect", "clip": "wall", "effect": "cutout"]).warnings.contains { $0.contains("Cut Out Subject at 0:01") && $0.contains("nothing stands out") })
        #expect(b.ok(["op": "render_frame", "at": 1]).warnings.contains { $0.contains("Cut Out Subject: Nobody and nothing stands out") })
        #expect(b.ok(["op": "check"]).message.contains("Cut Out Subject at 0:01.00: Nobody"))
        b.ok(["op": "remove_effect", "clip": "all", "effect": "cutout"])
        #expect(b.ok(["op": "render_frame", "at": 1]).warnings.isEmpty)
    }

    @Test func titlesThatNeedNoWords() throws {
        let b = try Bench.colors()
        let bar = b.ok(["op": "add_title", "title": "progress bar"])
        #expect(try bar.clips.allSatisfy { try abs(b.clip($0).end - 10) < 0.05 }, "\(bar.message)")
        b.ok(["op": "add_title", "title": "countdown", "at": 0, "duration": 4])
        b.ok(["op": "add_title", "title": "subscribe", "at": 5])
        #expect(b.no(["op": "add_title", "title": "Clean Title"]).message.contains("texts"))
    }

    @Test func mattes() throws {
        let b = try Bench.colors()
        b.ok(["op": "set_matte", "clip": "c1", "by": "Hello"])
        #expect(try b.clip("c1").matte == Matte(clip: "c6", kind: .alpha, inverted: false))
        // Who can't see the picture reads that only the letters show it.
        #expect(b.ok(["op": "render_frame", "at": 1]).message.contains("only inside c6 “Hello”"))
        b.no(["op": "set_matte", "clip": "c1", "by": "c1"], "own matte")
        b.ok(["op": "set_matte", "clip": "c1", "by": "none"])
        #expect(try b.clip("c1").matte == nil)
        #expect(b.ok(["op": "set_matte", "clip": "c5", "by": "c6"]).warnings.contains { $0.contains("where there is no matte") })
        // Not in a circle, however long.
        b.ok(["op": "set_matte", "clip": "c6", "by": "c1"])
        b.no(["op": "set_matte", "clip": "c1", "by": "c5"], "both ways")
    }

    // MARK: Movement

    /// What `set` takes for an effect moves by the same word. Where it isn't there yet it comes with the movement, or both calls of the answer work as they stand.
    @Test func effectsMoveByTheWordsForThem() throws {
        let b = try Bench.colors()
        for (word, type, id, to, end) in [("blur", "gaussianBlur", "radius", 40, 40), ("glow", "glow", "amount", 80, 80), ("vignette.amount", "vignette", "amount", 60, 60), ("grain", "filmGrain", "amount", 60, 60), ("brightness", "colorAdjust", "exposure", 40, 0.8)] as [(String, String, String, Double, Double)] {
            let call: JSON = ["op": "animate", "clip": "c1", "property": .string(word), "from": 0, "to": .number(to), "duration": 1]
            if !word.contains(".") { b.ok(call) } else {
                for c in try calls(b.no(call, "has no “\(word)” yet: it comes from an effect. First add_effect {").message) { b.ok(c) }
            }
            let e = b.k("c1").effects.last
            #expect(e?.type == type && e?.params[id]?.keys.map(\.v.number) == [0, end], "\(word): \(String(describing: e))")
            b.ok(["op": "clear_animation", "clip": "c1", "property": .string(word)])
            #expect(b.k("c1").effects.last?.params[id]?.keys.isEmpty ?? true)
        }
        b.ok(["op": "set", "clip": "c1", "at": 1, "set": ["blur": 10, "saturation": -100]]); b.ok(["op": "animate", "clip": "c1", "property": "Film Grain", "to": 10])
        #expect(b.k("c1").effects.map { $0.params.values.filter { $0.keys.count == 2 }.count } == [1, 0, 0, 1, 1])
        // One that is put on to move isn't missing any settings.
        let turning = b.ok(["op": "add_effect", "clip": "c3", "effect": "contrast", "settings": ["from": 0, "to": 50]])
        #expect(!turning.all.contains("until something is set") && b.k("c3").effects.last?.params["contrast"]?.keys.map(\.v.number) == [0, 50], "\(turning.all)")
        let empty = "Color Adjust changes nothing until something is set"
        for (more, isTold) in [([], true), ([["op": "set_effect", "clip": "c4", "effect": "grade", "settings": ["contrast": 20]]], false), ([["op": "delete_clips", "clip": "c4"]], false)] as [([JSON], Bool)] {
            let r = b.ok(["op": "batch", "ops": .array([["op": "add_effect", "clip": "c4", "effect": "color adjust", "called": "grade"]] + more)])
            #expect(r.all.contains(empty) == isTold, "\(more): \(r.all)")
            b.ok(["op": "undo"])
        }
        // No effect is put on to take its movement off, or on a sound.
        let full = try Bench.full()
        for r in [b.no(["op": "clear_animation", "clip": "c2", "property": "glow"], "has no “glow”"), full.no(["op": "animate", "clip": "c6", "property": "blur", "from": 9, "to": 0], "has no “blur”")] { #expect(!r.message.contains("add_effect"), "\(r)") }
        full.ok(["op": "animate", "clip": "all", "property": "grain", "from": 0, "to": 50])
        #expect(try full.comp.clips.allSatisfy { $0.kind == .audio || $0.effects.last?.params["amount"]?.keys.count == 2 })
        for c in try calls(full.no(["op": "animate", "clip": "all", "property": "blackWhite.mix", "from": 0, "to": 50], "First add_effect {\"clip\": \"all\"").message) { full.ok(c) }
        #expect(try full.comp.clips.allSatisfy { $0.kind == .audio || $0.effects.last?.params["mix"]?.keys.count == 2 })
        // (Where the ends stand beside each name, it is the one of this name.)
        full.no(["op": "set", "clip": "c3", "set": ["gaussianBlur.radius": ["from": 0, "to": 12]]], "\"property\": [\"gaussianBlur.radius\"], \"from\": {\"gaussianBlur.radius\": 0}, \"to\": {\"gaussianBlur.radius\": 12}}.")
        full.ok(["op": "add_effect", "clip": "c3", "effect": "gaussianBlur"]); full.ok(["op": "animate", "clip": "c3", "property": ["gaussianBlur.radius"], "from": ["gaussianBlur.radius": 0], "to": ["gaussianBlur.radius": 12]])
        #expect(try full.clip("c3").effects.last?.params["radius"]?.keys.map(\.v.number) == [0, 12])
    }

    /// Colors that drain away go from 100 to 0, and 0 is no color at all, as `set` reads it: every command that moves them has to read it so.
    @Test func colorsDrainAway() throws {
        let b = try Bench.full()
        func saturation(_ id: ID, _ e: String = "colorAdjust") throws -> [Double?] { try b.clip(id).effects.last { $0.type == e }?.params["saturation"]?.keys.map(\.v.number) ?? [] }
        func points(_ v: Double...) -> JSON { .array(v.enumerated().map { ["time": .number(Double($0.offset)), "value": .number($0.element)] }) }
        let move: JSON = ["op": "animate", "clip": "c1", "property": "saturation", "from": 100, "to": 0]
        for (call, keys) in [(move, [0, -100]), (["op": "animate", "clip": "c1", "property": "saturation", "from": 0, "to": 100], [-100, 0]), (["op": "animate", "clip": "c1", "property": "saturation", "to": 0], [0, -100]), (["op": "animate", "clip": "c1", "property": "saturation", "from": 1, "to": 0], [0, -100]),
                             (["op": "add_effect", "clip": "c1", "effect": "saturation", "from": 100, "to": 0], [0, -100]), (["op": "set", "clip": "c1", "set": ["saturation": ["from": "100%", "to": "0%"]]], [0, -100]),
                             (["op": "add_keyframes", "clip": "c1", "property": "saturation", "keyframes": points(100, 50, 0)], [0, -50, -100]), (["op": "set_keyframes", "clip": "c1", "property": "saturation", "keyframes": points(100, 0)], [0, -100]),
                             (["op": "animate", "clip": "c4", "property": "saturation", "from": 100, "to": 0], [0, -100])] as [(JSON, [Double])] {
            let r = b.ok(call)
            #expect(try saturation(call["clip"]?.text ?? "") == keys && r.all.contains("“saturation” counts from 0, where nothing changes: ") && r.all.contains("0 "), "\(call.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        // Sent twice it stays, and what is meant as it counts here is taken so.
        for _ in 1...2 { b.ok(move); #expect(try saturation("c1") == [0, -100]) }
        b.ok(["op": "undo"])
        for (from, to) in [(0, -100), (-100, 0), (0, 60)] as [(Double, Double)] {
            let r = b.ok(["op": "animate", "clip": "c1", "property": "saturation", "from": .number(from), "to": .number(to)])
            #expect(try saturation("c1") == [from, to] && !r.all.contains("counts from 0"), "\(r.all)")
            b.ok(["op": "undo"])
        }
        // Brightness, which `set` counts in percent, moves as it counts there; and other scales have no colors at 0.
        b.ok(["op": "animate", "clip": "c1", "property": "brightness", "from": 0, "to": 50])
        #expect(b.k("c1").effects.last?.params["exposure"]?.keys.map(\.v.number) == [0, 1])
        b.ok(["op": "add_effect", "clip": "c4", "effect": "vhs"]); b.ok(["op": "animate", "clip": "c4", "property": "vhs.saturation", "from": 100, "to": 0])
        #expect(try saturation("c4", "vhs") == [100, 0])
    }

    /// Two tools of one kind: a setting is looked for where it is set, and a name is that of the one which is shown by it.
    @Test func aSettingIsLookedForWhereItIsSet() throws {
        func two() throws -> Bench { let b = try Bench.full(); b.ok(["op": "add_effect", "clip": "c2", "effect": "warm"]); b.ok(["op": "add_effect", "clip": "c2", "effect": "more contrast"]); return b }
        func now(_ b: Bench) -> [String] { b.k("c2").effects.map { e in ["temperature", "contrast"].map { (e.params[$0]?.value.number ?? 0).short }.joined(separator: " ") } }
        #expect(now(try two()) == ["30 0", "0 35"])
        for (call, after) in [(["op": "set_effect", "effect": "Color Adjust", "settings": ["temperature": 0]], ["0 0", "0 35"]), (["op": "set", "set": ["temperature": 50]], ["50 0", "0 35"]), (["op": "set_effect", "effect": "Color Adjust", "settings": ["temperature": 10, "contrast": 20]], ["10 0", "0 20"]),
                              (["op": "set", "set": ["temperature": 0, "contrast": 0]], ["0 0", "0 0"]), (["op": "set_effect", "effect": "Color Adjust 2", "settings": ["temperature": 50]], ["30 0", "50 35"]), (["op": "set_effect", "settings": ["temperature": 5]], ["5 0", "0 35"]),
                              (["op": "remove_effect", "effect": ["Color Adjust", "Color Adjust 2"]], []), (["op": "remove_effect", "effect": "color adjust, color adjust 2"], [])] as [([String: JSON], [String])] {
            let b = try two(), r = b.ok(.object(call.merging(["clip": "c2"]) { $1 }))
            #expect(now(b) == after, "\(call): \(r.all)")
        }
        let b = try two()
        b.ok(["op": "animate", "clip": "c2", "property": "temperature", "from": 0, "to": 60])
        #expect(b.k("c2").effects.map { $0.params["temperature"]?.keys.map(\.v.number) ?? [] } == [[0, 60], []])
        // Of two the one that stays is told.
        let r = b.ok(["op": "remove_effect", "clip": "c2", "effect": "Color Adjust"])
        #expect(now(b) == ["0 35"] && r.all.contains("still has Color Adjust 2 (e"), "\(r.all)")
    }

    @Test func animates() throws {
        let b = try Bench.colors()
        b.ok(["op": "animate", "clip": "c1", "property": "scale", "from": "80%", "to": 120, "ease": "snappy"])
        var q = try #require(try b.clip("c1").props["scale"])
        #expect(q.keys.map(\.t) == [0, 2] && q.keys.map(\.v.point.x) == [80, 120])
        // From what it is now, backwards from the end, by its name on an effect, one coordinate.
        b.ok(["op": "animate", "clip": "c1", "property": "opacity", "to": 0, "start": -0.5])
        q = try #require(try b.clip("c1").props["opacity"])
        #expect(q.keys.map(\.t) == [1.5, 2] && q.keys.map(\.v.number) == [100, 0])
        b.ok(["op": "add_effect", "clip": "c1", "effect": "glow"])
        b.ok(["op": "animate", "clip": "c1", "property": "glow.amount", "from": 0, "to": 90, "duration": 1])
        #expect(try b.clip("c1").effects.first?.params["amount"]?.keys.count == 2)
        b.ok(["op": "animate", "clip": "c1", "property": "x", "keyframes": [["time": 0, "value": -100], ["time": "50%", "value": 0, "ease": "hold"], ["time": 2, "value": 50]]])
        #expect(try b.clip("c1").props["position"]?.keys.map(\.v.point) == [Vec2(-100, 0), Vec2(0, 0), Vec2(50, 0)])
        // An ease on the last keyframe is for the way there.
        let last = b.ok(["op": "animate", "clip": "c2", "property": "rotation", "keyframes": [[0, 0], [1, 90, "bounce"]]])
        #expect(last.message.contains("bounce") && last.warnings.contains { $0.contains("way to its keyframe") })
        #expect(try b.clip("c2").props["rotation"]?.keys.first?.curve == "bounce")
        // Times on the timeline are understood where the clip has no such second.
        let far = b.ok(["op": "animate", "clip": "c3", "property": "opacity", "from": 0, "to": 100, "start": 4.5, "end": 5])
        #expect(far.warnings.contains { $0.contains("counts from the start of c3") })
        #expect(try b.clip("c3").props["opacity"]?.keys.map(\.t) == [0.5, 1])
        b.no(["op": "animate", "clip": "c1", "property": "blurriness", "to": 3], "has no “blurriness”")
        b.no(["op": "animate", "clip": "c1", "property": "scale"], "Say the values")
        b.no(["op": "animate", "clip": "c1", "property": "scale", "to": 3, "ease": "wobbly"], "Did you mean “wobble”")
        b.no(["op": "animate", "clip": "c1", "property": "scale", "from": 1, "to": 3, "start": 1, "end": 0.5], "end after it starts")
    }

    @Test func easesAndExpressions() throws {
        let b = try Bench.colors()
        b.ok(["op": "animate", "clip": "c1", "property": "opacity", "from": 0, "to": 100, "ease": "linear"])
        b.ok(["op": "ease", "clip": "c1", "ease": "0.2, 0.9, 0.1, 1"])
        #expect(try b.clip("c1").props["opacity"]?.keys.first?.out == .bezier)
        b.ok(["op": "ease", "clip": "c1", "influence": 80, "side": "in", "keyframe": -1])
        #expect(try b.clip("c1").props["opacity"]?.keys.last?.intoEase.first?.influence == 80)
        b.no(["op": "ease", "clip": "c2", "ease": "snappy"], "no movement")
        #expect(b.ok(["op": "set_expression", "clip": "c1", "property": "position", "expression": "[time * 30, 5]"]).message.contains("position is 0, 5 px at the start, 30, 5 px in the middle and 59, 5 px at the end."))
        #expect(b.ok(["op": "set_expression", "clip": "c1", "property": "position", "expression": "[40, 5]"]).message.contains("position is 40, 5 px at the start, in the middle and at the end."))
        b.ok(["op": "undo", "steps": 2])
        b.ok(["op": "set_expression", "clip": "c1", "property": "rotation", "expression": "time * 90"])
        #expect(b.ok(["op": "get_clip", "clip": "c1"]).message.contains("time * 90"))
        b.no(["op": "set_expression", "clip": "c1", "property": "rotation", "expression": "wiggle(2,"], "doesn't work")
        // An unknown word gets the list of those there are. Who only mistook a name is told that, and nothing else.
        b.no(["op": "set_expression", "clip": "c1", "property": "rotation", "expression": "wigle(2, 5)"], "wigle", "It knows", "guide {")
        #expect(b.no(["op": "set_expression", "clip": "c1", "property": "rotation", "expression": "thisComp.layer(\"Nobody\").rotation"]).message.utf8.count < 160)
        #expect(try b.clip("c1").props["rotation"]?.expression == "time * 90")
        b.ok(["op": "clear_animation", "clip": "c1"])
        let k = try b.clip("c1")
        #expect(k.prop("rotation").expression == nil && k.prop("opacity").keys.isEmpty && k.prop("opacity").value == .number(100))
    }

    /// "name" beside "effect" is what it is called. Lists say so, and commands and expressions find it by that, also after it was renamed.
    @Test func effectsHaveNames() throws {
        let b = try Bench.colors()
        func turned() throws -> Double { let p = try b.project; return Evaluator(project: p, comp: p.mainComp).value(try b.clip("c2"), "rotation", at: 0).number }
        let r = b.ok(["op": "add_effect", "clip": "c1", "effect": "controls", "name": "Speed", "settings": ["slider": 30]]), id = r.data["effect"]?.text ?? ""
        #expect(r.message.contains("“Speed” (\(id), Controls)") && r.warnings.isEmpty, "\(r.message) \(r.warnings)")
        // A second one of the same kind has a number, unless it is called something.
        let depth = b.ok(["op": "add_effect", "clip": "c1", "effect": "Controls", "called": "Depth"]), plain = b.ok(["op": "add_effect", "clip": "c1", "effect": "Controls"]), second = b.ok(["op": "add_effect", "clip": "c1", "effect": "Controls", "name": "controls"])
        #expect(depth.warnings.isEmpty && plain.message.contains("Controls (") && second.message.contains("Controls 2 (") && second.warnings.contains { $0.contains("called “Controls 2”") && $0.contains("\"\(id)\"") }, "\(second.message) \(second.warnings)")
        #expect(b.ok(["op": "get_project"]).message.contains("\(id) “Speed” (Controls)"))
        b.ok(["op": "set_expression", "clip": "c2", "property": "rotation", "expression": "thisComp.layer(\"c1\").effect(\"Speed\")(\"Slider\")"])
        #expect(try turned() == 30)
        for (n, command) in [("Speed", ["op": "set_effect", "clip": "c1", "effect": "speed", "settings": ["slider": 45]]), ("Pace", ["op": "set_effect", "clip": "c1", "effect": "Speed", "called": "Pace"]), ("Tempo", ["op": "rename_effect", "clip": "c1", "effect": "Pace", "name": "Tempo"])] as [(String, JSON)] {
            #expect(b.ok(command).message.contains("“\(n)” (\(id), Controls)"))
            #expect(try turned() == 45 && b.clip("c1").effects.first?.title == n)
        }
        // Its settings are properties by that name, too.
        b.ok(["op": "animate", "clip": "c1", "property": "Tempo.slider", "from": 0, "to": 90, "start": 0, "end": 2])
        b.ok(["op": "set", "clip": "c1", "set": ["Controls 2.slider": 7]])
        #expect(try b.clip("c1").effects.map { $0.params["slider"]?.keys.count ?? 0 } == [2, 0, 0, 0] && b.clip("c1").effects[3].params["slider"]?.value == .number(7))
        // By its usual name it is one of three. The others keep theirs.
        b.ok(["op": "set_effect", "clip": "c1", "effect": "Depth", "called": "controls"])
        #expect(try b.clip("c1").effects.map(b.clip("c1").called) == ["Tempo", "Controls 3", "Controls", "Controls 2"])
        b.no(["op": "set_effect", "clip": "c1", "effect": "Nothing", "settings": ["slider": 1]], "“Tempo” (Controls)")
        b.ok(["op": "remove_effect", "clip": "c1", "effect": "Tempo"])
        #expect(try b.clip("c1").effects.count == 3)
        // By its type the one is meant that has no name of its own, also when another one came later. Expressions read that one, too.
        b.ok(["op": "add_effect", "clip": "c3", "effect": "controls", "settings": ["slider": 5]])
        b.ok(["op": "add_effect", "clip": "c3", "effect": "controls", "called": "Speed", "settings": ["slider": 30]])
        b.ok(["op": "set_effect", "clip": "c3", "effect": "Controls", "settings": ["slider": 6]])
        #expect(try b.clip("c3").effects.map { $0.params["slider"]?.value } == [.number(6), .number(30)])
        // A name that another one has already is said to be taken, and what it is called instead.
        for (command, name) in [(["op": "add_effect", "clip": "c3", "effect": "glow", "called": "Speed"], "Speed 2"), (["op": "set_effect", "clip": "c3", "effect": "Controls", "name": "Speed"], "Speed 3"), (["op": "set_effect", "clip": "c3", "effect": "Speed 2", "name": "Tempo"], "Tempo")] as [(JSON, String)] {
            let r = b.ok(command)
            #expect(r.message.contains("“\(name)”") && r.warnings.contains { $0.contains("is called “Speed”, so this one is “\(name)”") } == (name != "Tempo"), "\(r.message) \(r.warnings)")
        }
        #expect(try b.clip("c3").effects.map(b.clip("c3").called) == ["Speed 3", "Speed", "Tempo"])
        // Sent again with the same name it is the same one.
        for _ in 1...2 { b.ok(["op": "add_effect", "clip": "c4", "effect": "glow", "called": "Shine"]) }
        #expect(try b.clip("c4").effects.map(b.clip("c4").called) == ["Shine"])
        // Copied to another clip they go on reading each other, also by their ids, which are other ones there.
        let ids = try b.clip("c3").effects.map(\.id)
        b.ok(["op": "set_expression", "clip": "c3", "property": "Speed.slider", "expression": .string("effect(\"\(ids[0])\")(\"Slider\") + 1")])
        b.ok(["op": "set_expression", "clip": "c3", "property": "rotation", "expression": .string("effect(\"\(ids[1])\")(\"Slider\")")])
        b.ok(["op": "copy_effects", "from": "c3", "to": "c2", "replace": true, "properties": true])
        b.ok(["op": "delete", "clip": "c3"])
        #expect(try turned() == 7)
    }

    /// Expressions become keyframes that do the same at every frame, as one step.
    @Test func bakesExpressions() throws {
        let b = try Bench.colors()
        func value(_ id: String, _ prop: String, _ t: Double) throws -> [Double] { Evaluator(project: try b.project, comp: try b.comp).value(try b.clip(id), prop, at: t).components ?? [] }
        b.ok(["op": "set_expression", "clip": "c1", "property": "rotation", "expression": "Math.sin(time * 4) * 20"])
        b.ok(["op": "set_expression", "clip": "c1", "property": "position", "expression": "[time * 100, wiggle(2, 30)[1]]"])
        b.ok(["op": "set_expression", "clip": "c2", "property": "opacity", "expression": "40 + 10"])
        let times = stride(from: 0, to: 1.9, by: 1.0 / 30).map { $0 }, before = try times.map { (try value("c1", "rotation", $0), try value("c1", "position", $0)) }
        let r = b.ok(["op": "bake_expression", "clip": "c1", "property": "rotation"])
        #expect(try r.message.contains("keyframes in place of its expression") && b.clip("c1").props["rotation"]?.expression == nil && b.clip("c1").props["position"]?.expression != nil, "\(r.message)")
        let all = b.ok(["op": "bake_expression", "clip": ["c1", "c2", "c3"]])
        #expect(all.message.contains("Opacity stays at 50") || all.message.contains("opacity stays at 50"), "\(all.message)")
        #expect(all.warnings.contains { $0.contains("c3") && $0.contains("no expression") }, "\(all.warnings)")
        #expect(try b.clip("c1").props["position"]?.expression == nil && b.clip("c1").props["position"]?.split == true && b.clip("c2").props["opacity"]?.expression == nil)
        for (t, was) in zip(times, before) {
            let turn = try value("c1", "rotation", t), place = try value("c1", "position", t)
            #expect(abs(turn[0] - was.0[0]) < 0.25 && abs(place[0] - was.1[0]) < 0.3 && abs(place[1] - was.1[1]) < 0.3, "at \(t): \(turn) \(place), not \(was)")
        }
        b.no(["op": "bake_expression", "clip": "c1"], "no expression to turn into keyframes")
        b.no(["op": "bake_expression", "clip": "c1", "property": "scale"], "no expression on scale")
    }

    /// The keyframes between the first and the last get the times at which one even movement passes them.
    @Test func rovesAcrossTime() throws {
        let b = try Bench.colors()
        func times() throws -> [Double] { try b.clip("c1").props["position"]?.keys.map { ($0.t * 1000).rounded() / 1000 } ?? [] }
        /// Ways of 100, 300 and 400 pixels.
        func path() {
            let keys: [JSON] = [["time": 0, "value": [0, 0], "ease": "linear"], ["time": 0.4, "value": [100, 0], "ease": "linear"], ["time": 0.6, "value": [100, 300], "ease": "linear"], ["time": 1.6, "value": [500, 300]]]
            b.ok(["op": "animate", "clip": "c1", "property": "position", "keyframes": .array(keys)])
        }
        path()
        #expect(try times() == [0, 0.4, 0.6, 1.6])
        #expect(b.ok(["op": "rove", "clip": "c1"]).message.contains("evenly through keyframes 2 at"))
        #expect(try times() == [0, 0.2, 0.8, 1.6])
        // Only the third: evenly from the second to the last.
        path()
        b.ok(["op": "rove", "clip": "c1", "keyframes": "3"])
        #expect(try times() == [0, 0.4, 0.914, 1.6])
        path()
        b.ok(["op": "rove", "clip": "c1", "keyframes": [2, 3]])
        #expect(try times() == [0, 0.2, 0.8, 1.6])
        let before = try b.clip("c1")
        b.no(["op": "rove", "clip": "c1", "keyframes": 1], "between them are 2 to 3")
        b.no(["op": "rove", "clip": "c1", "keyframes": "the middle"], "counted from 1")
        b.no(["op": "rove", "clip": "c2"], "three keyframes or more")
        #expect(try b.clip("c1") == before)
        let both = b.ok(["op": "rove", "clip": ["c1", "c2"]])
        #expect(both.warnings.contains { $0.contains("c2") && $0.contains("no path") }, "\(both.warnings)")
    }

    /// What is wrong with an expression is said at once, also what only shows together with other clips.
    @Test func expressionsAreTriedOut() throws {
        let b = try Bench.colors()
        b.ok(["op": "set_expression", "clip": "c1", "property": "rotation", "expression": "thisComp.layer(\"c2\").rotation + 1"])
        b.no(["op": "set_expression", "clip": "c2", "property": "rotation", "expression": "thisComp.layer(\"c1\").rotation + 1"], "circle")
        #expect(try b.clip("c2").props["rotation"] == nil)
        b.no(["op": "set_expression", "clip": "c2", "property": "rotation", "expression": "thisComp.layer(\"Nobody\").rotation"], "no clip called “Nobody”")
        b.no(["op": "set_expression", "clip": "c2", "property": "rotation", "expression": "while (true) {}"], "too long")
        b.no(["op": "set_expression", "clip": "c2", "property": "position", "expression": "wiggle(1, 5)[0]"], "Position needs two numbers")
        #expect(b.ok(["op": "set_expression", "clip": "c2", "property": "position", "expression": "value + [5, -5]"]).message.contains("5, -5"))
        // After a cut, time runs on. Whoever writes a new expression is told.
        b.ok(["op": "set_expression", "clip": "c3", "property": "rotation", "expression": "time * 90"])
        b.ok(["op": "split", "clip": "c3", "at": 5])
        let right = try #require(try b.comp.clips.first { $0.lane == 0 && $0.start == 5 })
        let r = b.ok(["op": "set_expression", "clip": .string(right.id), "property": "rotation", "expression": "time * 10"])
        #expect(r.message.contains("10°") && r.warnings.contains { $0.contains("“time” begins at 1 s") }, "\(r.all)")
        #expect(b.ok(["op": "set_expression", "clip": .string(right.id), "property": "rotation", "expression": "(time - inPoint) * 10"]).message.contains("0°"))
        #expect(b.ok(["op": "set_expression", "clip": "c4", "property": "rotation", "expression": "time * 10"]).warnings.isEmpty)
    }

    /// What follows the sound is told as it is with the sound: at three moments of silence it would seem to do nothing.
    @Test func expressionsHearTheSound() throws {
        let b = try Bench.colors(), beat: JSON = ["op": "set_expression", "clip": "c3", "property": "rotation", "expression": "5 + audio() * 40"]
        #expect(b.ok(beat).warnings.contains { $0.contains("audio() is 0") })
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "at": 0])
        let r = b.ok(beat), n = r.message.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
        #expect(r.message.contains("with the sound") && r.warnings.isEmpty && (n.max() ?? 0) > 15, "\(r.all)")
    }

    /// A loop on the time of a video plays that part again and again.
    @Test func loopsAVideo() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        #expect(b.ok(["op": "animate", "clip": "c2", "property": "timeRemap", "from": 1, "to": 2, "start": 0, "end": 1, "ease": "linear", "loop": "cycle"]).message.contains("repeating"))
        let k = try b.clip("c2"), e = Evaluator(project: try b.project, comp: try b.comp)
        for t in [0.25, 1.25, 4.25] { #expect(abs(e.sourceTime(k, at: t) - 1.25) < 0.01, "\(t)") }
    }

    @Test func readyMadeMovement() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "apply_motion", "clip": "c6", "motion": "fade in, fade out", "duration": 0.4])
        #expect(r.message.contains("arrives with Fade In (its first 0.4 s)") && r.message.contains("leaves with Fade Out (its last 0.4 s)"))
        #expect(try b.clip("c6").props["opacity"]?.keys.map(\.t) == [0, 0.4, 1.6, 2])
        b.ok(["op": "apply_motion", "clip": "main lane", "motion": "Ken Burns"])
        #expect(try b.clip("c3").props["scale"]?.keys.isEmpty == false)
        b.no(["op": "apply_motion", "clip": "c1", "motion": "slow psh in"], "Did you mean “Slow Push In”")
        b.no(["op": "apply_motion", "clip": "c1", "motion": "typewriter"], "text")
    }

    /// A blink of a second takes a second on a long clip as on a short one. A push in goes with its clip, whatever it is told, and says so.
    @Test func loopsKeepTheirPace() throws {
        let b = try Bench.colors()
        func code(_ p: String) throws -> String { try b.clip("c6").props[p]?.expression ?? "" }
        b.ok(["op": "apply_motion", "clip": "c6", "motion": "blink"])
        #expect(try code("opacity").contains("every = 1.0"))
        b.ok(["op": "apply_motion", "clip": "c6", "motion": "spin"])
        #expect(try code("rotation").contains("every = 8.0"))
        b.ok(["op": "apply_motion", "clip": "c6", "motion": "spin", "duration": 3])
        #expect(try code("rotation").contains("every = 3.0"))
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": "slow push in", "duration": 1]).warnings.contains { $0.contains("as long as its clip") && $0.contains("animate") })
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": "slow push in"]).warnings.isEmpty)
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": "beat pulse"]).warnings.contains { $0.contains("stands still") && $0.contains("beats") })
    }

    // MARK: Transitions

    @Test func transitions() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_transition", "clip": "c2", "duration": 0.6])
        #expect(try b.clip("c2").transitionIn == Transition(type: "crossfade", duration: 0.6, align: .center, ease: "easyEase", params: [:]))
        b.ok(["op": "add_transition", "clip": "all", "transition": "whip", "ease": "0.3, 0, 0.1, 1"])
        #expect(try ["c2", "c3", "c4", "c5"].allSatisfy { try b.clip($0).transitionIn?.type == "whipPan" } && b.clip("c1").transitionIn == nil)
        // The renderer reads its curve from the same text.
        #expect(Easing.named(try b.clip("c3").transitionIn?.ease ?? "") != nil)
        b.ok(["op": "add_transition", "clip": "c1, c2", "transition": "slide"])
        #expect(try b.clip("c2").transitionIn?.type == "slide" && b.clip("c3").transitionIn?.type == "whipPan")
        b.ok(["op": "add_transition", "at": 4.1, "transition": "fade to white"])
        #expect(try b.clip("c3").transitionIn?.type == "dipToColor" && b.clip("c3").transitionIn?.params["color"]?.value.color == RGBA("white"))
        b.ok(["op": "add_transition", "clip": "c5", "transition": "fade", "side": "end", "duration": 1])
        #expect(try b.clip("c5").transitionOut?.type == "crossfade")
        let long = b.ok(["op": "add_transition", "clip": "c4", "duration": 9])
        #expect(try (b.clip("c4").transitionIn?.duration ?? 9) <= 2 && long.warnings.contains { $0.contains("can't be longer") })
        // Each is counted once, though it lies between two clips.
        let n = try b.comp.clips.reduce(0) { $0 + ($1.transitionIn == nil ? 0 : 1) + ($1.transitionOut == nil ? 0 : 1) }
        #expect(b.ok(["op": "remove_transition", "clip": "all"]).message == "Removed \(n) transitions.")
        #expect(try b.comp.clips.allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil })
        // Clips that begin with their file: both pictures move when it lies after the cut. Those that have footage on both sides get it over the cut.
        let v = try Bench.trip()
        for a in [0, 0, 1] { v.ok(["op": "add_clip", "media": .string(Material.beach.path), "in": .number(Double(a)), "duration": 3]) }
        let r = v.ok(["op": "add_transition", "clip": "all"])
        #expect(try v.comp.clips.map { $0.transitionIn?.align } == [nil, .start, .center] && r.warnings.isEmpty, "\(r.warnings)")
        let still = v.ok(["op": "add_transition", "clip": .string(try v.comp.clips[1].id), "align": "center"]).warnings
        #expect(still.contains { $0.contains("run slower") && $0.contains("0.5 s shorter") }, "\(still)")
        b.no(["op": "remove_transition", "clip": "all"], "None of these 6 clips")
        try Bench.full().no(["op": "add_transition", "at": 2.5], "no cut near")
    }
}
