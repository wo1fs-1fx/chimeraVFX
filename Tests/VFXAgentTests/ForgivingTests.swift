import CoreGraphics
import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// Calls that say what is meant, only not the way the command has it. Small models really sent them.
@Lane4 struct ForgivingTests {
    @Test func framesInWords() throws {
        #expect(Format.size("vertical (1080x1920)")! == (1080, 1920) && Format.size("landscape (1920×1080)")! == (1920, 1080))
        #expect(Format.size("4K 9:16")! == (2160, 3840) && Format.size("Full HD portrait")! == (1080, 1350) && Format.size("720p vertical")! == (720, 1280))
        #expect(Format.size("youtube shorts")! == (1080, 1920) && Format.size("very big") == nil && Format.size("big wide one")! == (1920, 1080))
    }

    // MARK: Transitions

    @Test func theMomentDecides() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_transition", "clip": "c2", "side": "start", "at": 4])
        #expect(r.message.contains("c2 → c3 at 0:04.00") && r.warnings.contains { $0.contains("the end of c2") }, "\(r.all)")
        b.ok(["op": "undo"])
        // Several clips and one moment: only the cut there.
        b.ok(["op": "add_transition", "clip": ["c2", "c3", "c4"], "at": 6])
        #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id) == ["c4"])
    }

    @Test func theWholeVideoFades() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_text", "text": "The End", "at": 8, "duration": 2])
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"])
        func ends() throws -> [ID] { let l = try b.comp.clips.filter { $0.transitionOut != nil }.map(\.id).sorted(); b.ok(["op": "undo"]); return l }
        let song = try #require(try b.comp.clips.first { $0.kind == .audio }?.id), title = try #require(try b.comp.clips.first { $0.says == "The End" }?.id)
        for call: JSON in [["clip": "all", "side": "end"], ["side": "end"], ["at": "end"], ["at": 10]] {
            let r = b.ok(.object(["op": "add_transition", "transition": "fade to black"].merging(call.object ?? [:]) { a, _ in a }))
            #expect(try b.clip(song).prop("fadeOut").value.number == 1 && r.warnings.contains { $0.contains("fades out with it") }, "\(r.all)")
            #expect(try ends() == ["c5", title].sorted(), "\(call) \(r.all)")
        }
        // Nothing to join: the way to a fade is told, and works.
        let c = try Bench.trip()
        c.ok(["op": "add_solid", "color": "teal", "duration": 4])
        #expect(c.no(["op": "add_transition", "clip": "all", "transition": "dipToColor"]).message.contains("add_transition {\"clip\": \"all\", \"project\": \"trip\", \"side\": \"end\", \"transition\": \"dipToColor\"}"))
    }

    @Test func everySecondCut() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_transition", "every": 2, "transition": "glitch cut"])
        #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted() == ["c3", "c5"] && r.warnings.isEmpty, "\(r.all)")
        b.no(["op": "add_transition", "clip": "all", "every": 9], "only 4 cuts")
    }

    // MARK: Effects

    @Test func whatEveryClipHas() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "add_effect", "clip": "c1", "effect": "opacity", "settings": ["amount": 40]]).warnings.contains { $0.contains("set was used") })
        #expect(b.ok(["op": "set_effect", "clip": "c1", "effect": "scale", "scale": 130]).warnings.contains { $0.contains("set was used") })
        #expect(try b.clip("c1").prop("opacity").value.number == 40 && b.clip("c1").prop("scale").value.point.x == 130 && b.clip("c1").effects.isEmpty)
        #expect(b.no(["op": "add_effect", "clip": "c1", "effect": "opacity"]).message.contains("set {\"clip\": \"c1\", \"project\": \"trip\", \"set\": {\"opacity\": 50}}"))
        #expect(b.no(["op": "set", "clip": "c1", "fit": "blur"]).message.contains("“fit” is for videos"))
    }

    @Test func presetsAndIdsOfEffects() throws {
        let b = try Bench.colors(), e = b.ok(["op": "add_effect", "clip": "c1", "effect": "vhs", "preset": "default", "tracking": 90]).data["effect"]?.text ?? ""
        b.ok(["op": "set_effect", "clip": "c1", "effect": "vhs", "preset": "default"])
        #expect(try b.clip("c1").effects.map(\.params) == [[:]])
        let m = b.no(["op": "add_effect", "clip": "all", "effect": .string(e)]).message
        #expect(m.contains("\(e) is the VHS Tape that c1") && m.contains("set_effect {"), "\(m)")
    }

    // MARK: Words and times

    @Test func textsOfATitle() throws {
        let b = try Bench.colors()
        func says(_ title: String, _ texts: JSON) throws -> [String] {
            let r = b.ok(["op": "add_title", "title": .string(title), "texts": texts, "at": 1])
            defer { b.ok(["op": "undo"]) }
            return try r.clips.map { try b.clip($0) }.filter { $0.kind == .text }.map(\.says)
        }
        #expect(try says("Big Headline", [["Name": "CITY", "Role": "Headline"], ["Name": "NIGHT", "Role": "Headline"]]) == ["CITY NIGHT"])
        #expect(try says("Big Headline", ["Name": "Headline", "Role": "CITY NIGHT"]) == ["CITY NIGHT"])
        #expect(try says("Big Headline", [["text": "CITY NIGHT"]]) == ["CITY NIGHT"])
        #expect(try Set(says("Clean Line", ["Name": "Ada", "Role": "Name"])) == ["Ada", "Name"])
        #expect(try Set(says("Clean Line", [["text": "Ada"], ["text": "Mathematician"]])) == ["Ada", "Mathematician"])
    }

    @Test func timesThatBelongTogether() throws {
        let b = try Bench.colors()
        let k = b.ok(["op": "add_text", "text": "Later", "at": 3, "duration": 3]).clip
        func keys() throws -> [Double] { try b.clip(k).prop("opacity").keys.map(\.t) }
        #expect(b.ok(["op": "animate", "clip": .string(k), "property": "opacity", "from": 0, "to": 100, "start": 3, "end": 6]).warnings.count == 1)
        #expect(try keys() == [0, 3])
        b.ok(["op": "animate", "clip": .string(k), "property": "scale", "keyframes": [["time": 3, "value": 0], ["time": 4, "value": 100], ["time": 5.5, "value": 0]]])
        #expect(try b.clip(k).prop("scale").keys.map(\.t) == [0, 1, 2.5])
        // Both ways are possible: then the clip's own time it is.
        b.ok(["op": "animate", "clip": "c2", "property": "opacity", "from": 0, "to": 100, "start": 0.5, "end": 2])
        #expect(try b.clip("c2").prop("opacity").keys.map(\.t) == [0.5, 2])
        #expect(b.no(["op": "freeze_frame", "clip": "c1", "at": 1, "duration": "50%"]).message.contains("only videos"))
        #expect(b.no(["op": "delete_range", "from": 10, "to": "end"]).message.contains("ends at 0:10.00"))
        #expect(b.no(["op": "add_clip", "media": "c6"]).message.contains("is on the timeline already"))
    }

    // MARK: Pictures and sound

    @Test func theLongWayToAMontage() throws {
        let b = try Bench.trip(), files: [JSON] = [.string(Material.beach.path), .string(Material.street.path), .string(Material.song.path)]
        b.ok(["op": "import_media", "files": .array(files)])
        for f in files { b.ok(["op": "add_clip", "media": f, "lane": 0]) }
        #expect(try b.comp.clips.first { $0.kind == .audio }?.lane == -1 && b.comp.clips.filter { $0.lane == 0 }.count == 2)
        let r = b.ok(["op": "cut_to_beat", "duration": 8, "every": 4, "look": "crossfade"]), c = try b.comp
        #expect(c.duration < 8.2 && c.clips.filter { $0.kind == .audio }.count == 1 && r.warnings.contains { $0.contains("took their place") }, "\(r.all)")
        #expect(c.clips.contains { $0.transitionIn?.type == "crossfade" } && !c.clips.contains { $0.kind == .adjustment })
        // What somebody worked on stays.
        #expect(b.ok(["op": "cut_to_beat", "duration": 8]).warnings.contains { $0.contains("comes after them") })
    }

    @Test func framesThatAreFull() throws {
        let b = try Bench.trip()
        let k = b.ok(["op": "add_clip", "media": .string(Material.street.path)]).clip
        b.ok(["op": "fit_media", "style": "crop"])
        #expect(b.ok(["op": "fit_media", "style": "crop"]).message.contains("Nothing to do"))
        // Another wish: all of it shows again, with a copy behind it.
        b.ok(["op": "fit_media", "clip": .string(k), "style": "blur"])
        #expect(try b.clip(k).fit == .fit && b.comp.clips.count == 2)
        #expect(b.no(["op": "set", "clip": .string(k), "fit": "blur"]).message.contains("fit_media {"))
    }

    @Test func oneSpeedIsNoRamp() throws {
        let b = try Bench.trip()
        let k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        b.ok(["op": "speed_ramp", "clip": .string(k), "points": [["time": 0, "speed": 0.5], ["time": 4, "speed": 0.5]]])
        #expect(try b.clip(k).speed == 0.5 && b.clip(k).props["timeRemap"] == nil && b.clip(k).duration == 12)
        #expect(b.no(["op": "freeze_frame", "clip": .string(k), "at": 1, "duration": "50%"]).message.contains("{\"speed\": 0.5}"))
    }

    @Test func forgottenFiles() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.sunset.path)]])
        b.ok(["op": "import_media", "files": .string(Material.tower.path)])
        #expect(b.ok(["op": "check"]).message.contains("“tower” is in the project, but not in the video. → add_clip {"))
    }
}
