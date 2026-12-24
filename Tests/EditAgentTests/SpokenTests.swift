@testable import EditAgent
import EditCore
import Foundation
import Testing

/// Calls as other programs name them: small models know those better than ours, and don't read the list of tools again.
@Lane3 struct SpokenTests {
    // MARK: Commands

    @Test func commandsOfOtherPrograms() throws {
        _ = CommandEngine.library
        let names = [
            "render_video": "export_video", "get_timeline": "read_project", "add_video": "add_clip", "add_audio_track": "add_clip", "insert_clip": "add_clip", "addVideoToTimeline": "add_clip", "add_image_to_timeline": "add_clip",
            "load_media": "import_media", "upload_file": "import_media", "add_text_overlay": "add_text", "create_text_layer": "add_text", "add_subtitle": "add_captions", "burn_subtitles": "add_captions",
            "cut_segment": "delete_range", "remove_section": "delete_range", "razor": "split", "split_clip_at_playhead": "split", "delete_clip": "delete_clips", "remove_layer": "delete_clips", "move_clip": "move", "reorder_clips": "move",
            "set_opacity": "set", "set_volume": "set", "change_speed": "set", "add_keyframe": "animate", "set_keyframes": "animate", "apply_filter": "add_effect", "add_vhs_effect": "add_effect", "stabilize_video": "add_effect", "stabilize_clip": "add_effect", "warp_stabilizer": "add_effect", "remove_filter": "remove_effect",
            "add_crossfade": "add_transition", "crossfade_transition": "add_transition", "apply_lut": "apply_look", "color_grade": "apply_look", "get_screenshot": "render_frame", "preview_frame": "render_frame", "generate_storyboard": "contact_sheet",
            "new_sequence": "create_project", "create_composition": "create_project", "detect_beats": "analyze_media", "get_video_info": "look_at_media", "ffprobe": "look_at_media", "list_filters": "list_effects",
        ]
        for (word, op) in names.sorted(by: { $0.key < $1.key }) {
            var given: [String: JSON] = [:]
            #expect((Op.find(word)?.name ?? Habits.command(word, &given)?.op.name) == op, "\(word) leads to \(Op.find(word)?.name ?? Habits.command(word, &given)?.op.name ?? "nothing")")
        }
        #expect(CommandEngine.unknown("remove_shake").contains("steady") && CommandEngine.unknown("play_video").contains("contact_sheet"))
    }

    // MARK: Arguments

    /// Every line does the same as the first of its group, and none of them says that something was ignored.
    @Test func argumentsOfOtherPrograms() throws {
        let b = try Bench.colors(), beach = JSON.string(Material.beach.path)
        let groups: [(String, [JSON])] = [
            ("add_clip", [
                ["media": beach, "at": 3, "in": 1, "out": 3, "lane": 1], ["file_path": beach, "start_time": 3, "source_start": 1, "source_end": 3, "track": "V2"],
                ["videoPath": beach, "timelineStart": "3s", "inPoint": "1s", "outPoint": "00:00:03", "trackIndex": 1], ["src": beach, "position": 3, "trim_start": 1, "duration_ms": 2000, "layer": 1],
            ]),
            ("add_text", [
                ["text": "Hi", "at": 1, "duration": 2, "size": 60, "color": "yellow", "position": "bottom"], ["content": "Hi", "start_time": 1, "end_time": 3, "font_size": "60px", "font_color": "#FFFF00", "placement": "bottom"],
                ["caption": "Hi", "startTime": 1, "endTime": 3, "style": ["fontSize": 60, "color": "yellow"], "position": "bottom"],
            ]),
            ("trim", [["clip": "c2", "start": 2.5, "end": 3.5], ["clip_id": "c2", "startTime": 2.5, "endTime": 3.5], ["clipId": "c2", "start_offset": 0.5, "end_offset": 0.5], ["clip": "c2", "left": 0.5, "right": 0.5]]),
            ("split", [["clip": "c2", "at": 3], ["clip_id": "c2", "split_time": 3], ["clipId": "c2", "timestamp": "0:03"], ["clip": "c2", "frame": 90], ["clip": "c2", "parts": 2]]),
            ("set", [
                ["clip": "c1", "set": ["scale": 120, "opacity": 50]], ["clip_id": "c1", "scale": 1.2, "opacity": 0.5], ["clip": "c1", "properties": ["scale": "120%", "opacity": "50%"]],
                ["clip": "c1", "changes": [["property": "scale", "value": 120], ["property": "opacity", "value": 50]]],
            ]),
            ("animate", [
                ["clip": "c1", "property": "opacity", "keys": [["t": 0, "v": 0], ["t": 1, "v": 100]]], ["clip_id": "c1", "property": "opacity", "keyframes": [["time": 0, "value": 0], ["time": 1, "value": 1]]],
                ["clip": "c1", "property": "opacity", "start_value": 0, "end_value": 100, "start_time": 0, "end_time": 1], ["clip": "c1", "property": "opacity", "values": [0, 100], "times": [0, 1]],
                ["clip": "c1", "animations": [["property": "opacity", "from": 0, "to": 100, "duration": 1]]],
            ]),
            ("add_effect", [["clip": "c1", "effect": "glow", "settings": ["amount": 40]], ["clip_id": "c1", "effect_type": "glow", "params": ["amount": 40]], ["clip": "c1", "filter": "glow", "intensity": 0.4], ["clip": "c1", "effect": "glow(amount=40)"]]),
            ("add_transition", [
                ["clip": "c2", "transition": "crossfade", "duration": 0.5], ["from_clip": "c1", "to_clip": "c2", "type": "dissolve", "duration": 0.5], ["clip1_id": "c1", "clip2_id": "c2", "transition_type": "crossfade", "duration_ms": 500],
                ["between": ["c1", "c2"], "name": "Cross Dissolve", "duration": 0.5], ["after_clip": "c1", "transition": "crossfade", "duration": 0.5],
            ]),
        ]
        /// What is there afterwards, without the ids, which are new every time.
        func state() throws -> String {
            try b.comp.clips.sorted { ($0.lane, $0.start) < ($1.lane, $1.start) }.map { k in
                "\(k.lane) \(k.name) \(k.start.tidy)-\(k.end.tidy) \(k.sourceIn.tidy) \(k.says) \(k.props.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }) \(k.effects.map { "\($0.type) \($0.params)" }) \(k.transitionIn.map { "\($0.type) \($0.duration)" } ?? "")"
            }.joined(separator: "\n").replacingOccurrences(of: #"id: "?[a-z]+\d+"?"#, with: "", options: .regularExpression)
        }
        for (op, calls) in groups {
            var first: String?
            for c in calls {
                let r = b.ok(.object(["op": .string(op)].merging(c.object ?? [:]) { a, _ in a })), now = try state()
                #expect(!r.warnings.contains { $0.contains("ignored") }, "\(op) \(c.string()): \(r.warnings)")
                if let first { #expect(now == first, "\(op) \(c.string()) made\n\(now)\ninstead of\n\(first)") } else { first = now }
                b.ok(["op": "undo"])
            }
        }
    }

    @Test func aListOfClips() throws {
        let b = try Bench.trip(), beach = JSON.string(Material.beach.path)
        let r = b.ok(["op": "add_clip", "clips": [["path": beach, "start": 0, "duration": 2], ["path": .string(Material.sunset.path), "start": 2, "duration": 1], ["path": beach, "start": 3, "end": 5]]])
        #expect(try b.comp.clips.map(\.duration) == [2, 1, 2] && b.comp.duration == 5, "\(r.all)")
        b.ok(["op": "undo"])
        #expect(try b.comp.clips.isEmpty)
    }

    @Test func anEffectForAPartOfAClip() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_effect", "clip": "c2", "effect": "glow", "start": 0.5, "duration": 1, "amount": 40])
        let k = try #require(try b.comp.clips.first { $0.kind == .adjustment })
        #expect((k.start, k.duration, k.lane) == (2.5, 1, 1) && k.effects.first?.type == "glow" && k.effects.first?.params["amount"]?.value.number == 40 && r.warnings.contains { $0.contains("as long as its clip") }, "\(r.all)")
        // All of the clip is no part of it.
        b.ok(["op": "add_effect", "clip": "c3", "effect": "glow", "start": 0, "duration": 2])
        #expect(try b.clip("c3").effects.count == 1)
    }

    @Test func thirdsOfThePicture() throws {
        #expect(ParamSpec.namedSpot("lower third").map { ($0.x, $0.y.rounded()) == (50, 83) } == true && ParamSpec.namedSpot("upper left third").map { ($0.x, $0.y.rounded()) == (0, 17) } == true && ParamSpec.namedSpot("third") == nil)
        let b = try Bench.trip()
        b.ok(["op": "add_text", "text": "Rome", "position": "lower third"])
        #expect(try b.comp.clips[0].prop("position").value.point == Vec2(0, 120))
        b.ok(["op": "add_text", "text": "Up", "position": ["x": "center", "y": "top"]])
        b.ok(["op": "add_text", "text": "Side", "position": ["x": "center", "y": -40]])
        let up = try b.comp.clips.first { $0.says == "Up" }?.prop("position").value.point
        #expect(try up?.x == 0 && (up?.y ?? 0) < -100 && b.comp.clips.first { $0.says == "Side" }?.prop("position").value.point == Vec2(0, -40))
    }

    /// Calls over HTTP come in many wrappings.
    @Test func wrappings() throws {
        let args: JSON = ["project": "trip", "text": "Hi"]
        for c: JSON in [["op": "add_text", "project": "trip", "text": "Hi"], ["method": "add_text", "params": args], ["function": "add_text", "arguments": args], ["type": "add_text", "project": "trip", "text": "Hi"], ["add_text": args],
                        ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "add_text", "arguments": args]], "add_text {\"project\": \"trip\", \"text\": \"Hi\"}"] {
            let b = try Bench.trip()
            b.ok(c)
            #expect(try b.comp.clips.map(\.says) == ["Hi"], "\(c.string())")
        }
        let (op, list, _) = try CommandEngine.understand(["project": "trip", "operations": [["type": "add_text", "text": "Hi"]]])
        #expect(op.name == "batch" && list["ops"]?.array?.count == 1 && list["project"] == "trip")
        // Music that stops with the picture, as others say it.
        let b = try Bench.colors()
        #expect(try b.clip(b.ok(["op": "add_audio", "file": .string(Material.song.path), "trim_to_video": true]).clip).end == 10)
    }

    // MARK: What jobs in different styles showed

    @Test func croppedToAShape() throws {
        let b = try Bench.trip(), k = JSON.string(b.ok(["op": "add_clip", "media": .string(Material.tower.path), "lane": 1]).clip)
        // 240 × 480: the square in its middle leaves out a quarter above and below.
        b.ok(["op": "set", "clip": k, "crop": "square"])
        #expect(try number(b, k, "cropTop") == 25 && number(b, k, "cropBottom") == 25 && number(b, k, "cropLeft") == 0)
        b.ok(["op": "set", "clip": k, "crop": "circle"])
        #expect(try number(b, k, "cropTop") == 25 && number(b, k, "cropRound") == 100)
        b.ok(["op": "set", "clip": k, "crop": "none"])
        #expect(try number(b, k, "cropTop") == 0 && number(b, k, "cropRound") == 0)
        b.no(["op": "set", "clip": k, "crop": "heart"], "square")
    }

    @Test func clipsChangePlaces() throws {
        let b = try Bench.colors()
        b.ok(["op": "swap_clips", "clip1": "c1", "clip2": "c3"])
        #expect(try b.comp.clips.filter { $0.lane == 0 }.sorted { $0.start < $1.start }.map(\.id).prefix(3) == ["c3", "c2", "c1"])
        b.no(["op": "swap_clips", "clip1": "c1", "clip2": "c1"], "Two different clips")
        // One piece of a title has no place of its own.
        let t = b.ok(["op": "add_title", "title": "Clean Line", "texts": ["Anna", "Diver"], "at": 1])
        b.no(["op": "swap_clips", "clip1": .string(t.clip), "clip2": "c1"], "as a whole")
    }

    @Test func aNameAndARole() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_lower_third", "name": "Dr. Anna Berg", "title": "Marine Biologist", "at": 1, "duration": 3])
        #expect(try Set(["Dr. Anna Berg", "Marine Biologist"]).isSubset(of: b.comp.clips.map(\.says)))
        // Two colors on a “solid” are a gradient.
        let g = b.ok(["op": "add_solid", "type": "gradient", "colors": ["#FF0000", "#0000FF"], "duration": 2]).clip
        #expect(try b.clip(g).effects.first.flatMap { EffectRegistry.shared[$0.type]?.kind } == .generator)
    }

    @Test func barsOnceOverEverything() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_text", "text": "Hi", "at": 0, "duration": 2])
        b.ok(["op": "add_effect", "clip": "all", "effect": "letterbox"])
        let c = try b.comp, over = c.clips.filter { $0.kind == .adjustment }
        #expect(over.count == 1 && over[0].effects.map(\.type) == ["cinemaBars"] && over[0].start == 0 && over[0].end == c.duration)
        #expect(c.clips.allSatisfy { $0.kind == .adjustment || $0.effects.isEmpty })
        // "all" is what lies under it, or the vignette would show twice.
        b.ok(["op": "add_effect", "clip": "all", "effect": "vignette"])
        #expect(try b.comp.clips.first { $0.kind == .adjustment }?.effects.count == 1 && b.clip("c1").effects.map(\.type) == ["vignette"])
    }

    @Test func otherUnitsAndShapes() throws {
        let b = try Bench.colors()
        b.ok(["op": "split", "clip": "c2", "parts": 4])
        #expect(try b.comp.clips.filter { $0.lane == 0 && $0.start >= 2 && $0.end <= 4 }.map(\.duration) == [0.5, 0.5, 0.5, 0.5])
        b.ok(["op": "add_text", "text": "Hi", "at": "00:00:02,500", "duration": 1])
        #expect(try b.comp.clips.first { $0.says == "Hi" }?.start == 2.5)
        let film = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        b.ok(["op": "speed_up", "clip": .string(film), "factor": 2])
        #expect(try b.clip(film).speed == 2)
        // A single caption.
        let r = b.ok(["op": "add_subtitle", "text": "Good morning", "start_time": 1, "end_time": 2.5])
        let k = try #require(try b.comp.clips.first { $0.says == "Good morning" })
        #expect((k.start, k.end) == (1, 2.5), "\(r.all)")
    }

    @Test func looksByOtherNames() {
        for (word, name) in ["warm film": "Golden Reel", "Portra": "Soft Negative", "teal and orange": "Teal Punch", "moody": "Midnight Blue"] { #expect(Words.look(word)?.name == name, "\(word)") }
        #expect(Words.look("chocolate factory") == nil)
    }

    private func number(_ b: Bench, _ id: JSON, _ p: String) throws -> Double { try b.clip(id.text ?? "").prop(p).value.number }

    // MARK: Answers

    @Test func wordsForTheShell() throws {
        let c = try Line.command(["add_clip", "{\"project\": \"trip\", \"media\": \"beach.mov\", \"at\": 2}"]) { _ in true }
        #expect(c["project"] == "trip" && c["media"] == "beach.mov" && c["at"] == 2)
        let s = try Line.command(["set", "trip", "c1", "{\"scale\": 120}"]) { $0 == "trip" }
        #expect(s["project"] == "trip" && s["clip"]?.strings == ["c1"] && s["scale"] == 120)
        // A command to copy names a clip by its id, also behind another note.
        #expect(Read.joined(["“src” was taken as “media”.", "c4 “owl” (5×5) is odd: set {\"clip\": \"c4\"}."])[1] == "c4 “owl” (5×5) is odd: set {\"clip\": \"c4\"}.")
        #expect(Read.joined(["c7 “Ada” stays in front of it.", "c8 “Poet” stays in front of it."]) == ["c7 “Ada” and c8 “Poet” stay in front of it."])
    }

    @Test func partsBeyondTheFile() throws {
        let b = try Bench.trip(), beach = JSON.string(Material.beach.path)
        b.no(["op": "add_clip", "media": beach, "in": 9], "only")
        b.ok(["op": "add_clip", "media": beach])
        // On a timeline with clips it can only be the place there.
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "in": 6, "out": 9]).clip).start == 6)
    }

    @Test func aNewClipFitsLikeTheOthers() throws {
        let b = try Bench.trip(), street = JSON.string(Material.street.path)
        b.ok(["op": "set", "clip": .string(b.ok(["op": "add_clip", "media": street]).clip), "fit": "fill"])
        #expect(try b.clip(b.ok(["op": "add_clip", "media": street]).clip).fit == .fill)
    }

    @Test func aCutOutPartLeavesTheTransition() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_transition", "clip": "c3", "transition": "crossfade", "duration": 0.4])
        b.ok(["op": "delete_range", "from": 4.5, "to": 5.5])
        #expect(try b.clip("c3").transitionIn?.type == "crossfade" && b.comp.duration == 9)
    }

    @Test func theSongIsInTheFolder() throws {
        let b = try Bench.trip(), folder = b.folder.appendingPathComponent("holiday", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for u in [Material.beach, Material.street, Material.song] { try FileManager.default.copyItem(at: u, to: folder.appendingPathComponent(u.lastPathComponent)) }
        let r = b.ok(["op": "cut_to_beat", "media": .string(folder.path), "duration": 6]), c = try b.comp
        #expect(c.clips.filter { $0.kind == .audio }.count == 1 && c.clips.contains { $0.kind == .video } && c.duration <= 6.2, "\(r.all)")
    }

    @Test func aFileThatIsNotThere() throws {
        let b = try Bench.trip(), near = Material.beach.deletingLastPathComponent().appendingPathComponent("beach.mp4").path
        b.no(["op": "add_clip", "media": .string(near)], "beach.mov")
    }

    @Test func anEmptyProjectSaysHowToBegin() throws {
        let b = Bench(), r = b.ok(["op": "create_project", "name": "Rome"])
        #expect(["add_clip", "add_generator", "add_title"].allSatisfy(r.message.contains) && !r.message.contains("/"), "\(r.message)")
        // The same name again gives it back, with the same way on.
        let again = b.ok(["op": "create_project", "name": "Rome"])
        #expect(again.project == r.project && again.message == r.message, "\(again.message)")
    }
}
