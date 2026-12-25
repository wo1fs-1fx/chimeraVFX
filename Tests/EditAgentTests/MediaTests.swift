@testable import EditAgent
import EditCore
import EditRender
import Foundation
import Testing

/// What is in files: looking, listening, writing down what is said.
@Lane3 struct MediaTests {
    // MARK: Pictures

    @Test func aFileIsShownAndDescribed() throws {
        let b = try Bench.trip()
        let r = b.ok(["op": "look_at_media", "media": .string(Material.beach.path)])
        #expect(r.picture != nil && r.message.hasPrefix("“beach”") && r.message.contains("320×180") && r.message.contains("What it shows:"), "\(r.message)")
        let best = (r.data["best"]?.array ?? []).compactMap(\.double)
        #expect(best.allSatisfy { $0 >= 0 && $0 <= 6 })
        // It was only looked at.
        #expect(try b.project.media.isEmpty)
        let one = b.ok(["op": "look_at_media", "media": .string(Material.beach.path), "time": "50%"])
        #expect(one.message.contains("at 3 s") && one.message.contains("colors #"), "\(one.message)")
        b.no(["op": "look_at_media", "media": .string(Material.beach.path), "time": 20], "only 6 s long")
        // What can't be read isn't the start, and two moments are two pictures.
        for (t, words) in [("end-1", "at 5 s"), ("00:00:02,500", "at 2.5 s"), ("2, end-1", "The picture shows 2 moments of it")] as [(JSON, String)] { #expect(b.ok(["op": "look_at_media", "media": .string(Material.beach.path), "time": t]).message.contains(words), "\(t)") }
        #expect(b.ok(["op": "look_at_media", "media": .string(Material.beach.path), "time": [2, 5.5]]).data["times"] == [2, 5.5])
        b.no(["op": "look_at_media", "media": .string(Material.beach.path), "time": "halfway"], "“halfway” isn't one")
        b.no(["op": "look_at_media", "media": .string(Material.beach.path), "time": -1], "before the start", "\"end-1\"")
        let song = b.ok(["op": "look_at_media", "media": .string(Material.song.path)])
        #expect(song.picture == nil && song.message.contains("loud"))
    }

    @Test func aVideoIsTakenApart() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "analyze_media", "media": "street.mov"])
        #expect(r.message.hasPrefix("m3 “street.mov”: ") && r.message.contains("What it shows:"), "\(r.message)")
        let all = b.ok(["op": "analyze_media", "media": "m1", "find": "all"])
        #expect(all.message.contains("Loudness") && all.message.contains("What it shows:") && !all.message.contains("What is said"))
        b.no(["op": "analyze_media", "media": "song.mp3", "find": "shots"], "has no picture")
        b.no(["op": "analyze_media", "media": "street.mov", "find": "speech"], "has no sound")
        b.no(["op": "analyze_media", "media": "sunset.jpg"], "look_at_media")
        b.no(["op": "analyze_media", "media": "song.mp3", "find": "taste"], "beats, energy, scenes, content, silence, sounds, words or all")
    }

    /// Where there is only one thing it can be, it needs no name.
    @Test func theOnlySongNeedsNoName() throws {
        let b = try Bench.full()
        #expect(b.ok(["op": "find_beats"]).message.contains("120 bpm"))
        #expect(b.ok(["op": "analyze_media", "find": "tempo"]).data["media"]?.text == "m2")
        b.no(["op": "analyze_media", "find": "scenes"], "Say which media.", "m1 “beach.mov”", "m3 “street.mov”")
        #expect(b.ok(["op": "look_at_media"]).data["media"]?.array?.count == 4)
        let empty = try Bench.trip()
        empty.no(["op": "analyze_media"], "Say which media.", "no media yet")
        empty.no(["op": "look_at_media"], "no media yet")
    }

    /// On the command line a word can also be a folder where one works, and many have a “Music” there. What the project has under that name comes first.
    @Test func aWordIsNotAFolder() throws {
        let b = try Bench.full(), here = FileManager.default.temporaryDirectory.appendingPathComponent("chimeraedit-words-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: here) }
        for n in ["Music", "m3", "beach", "holiday"] { try FileManager.default.createDirectory(at: here.appendingPathComponent(n), withIntermediateDirectories: true) }
        try FileManager.default.copyItem(at: Material.sunset, to: here.appendingPathComponent("holiday/lake.jpg"))
        try FileManager.default.copyItem(at: Material.sunset, to: here.appendingPathComponent("street.jpg"))
        func sent(_ word: String) -> JSON { .object(Reference.absolute(["op": "look_at_media", "media": .string(word)], from: here.path)) }
        for (word, name) in [("music", "song.mp3"), ("m3", "street.mov"), ("beach", "beach.mov"), ("m1, m3", "beach.mov"), ("holiday", "lake"), ("street.jpg", "“street”")] {
            #expect(b.ok(sent(word)).message.contains(name), "\(word)")
        }
        // Written as a path it is the folder.
        for word in ["./Music", "Music/", here.appendingPathComponent("Music").path] { b.no(sent(word), "There is nothing in", "Music") }
        // In a batch, too, and for files that come in with it.
        let empty = try Bench.trip()
        let r = empty.ok(.object(Reference.absolute(["op": "batch", "ops": [["op": "import_media", "files": .string(Material.song.path)], ["op": "add_clip", "media": "music"]]], from: here.path)))
        #expect(r.message.contains("“song”"), "\(r.message)")
    }

    // MARK: Sound

    @Test func musicAndSpeechAreToldApart() throws {
        let b = try Bench.full()
        let song = b.ok(["op": "analyze_media", "media": "song.mp3", "find": "bpm, loudness"])
        #expect(song.message.contains("120 bpm") && song.message.contains("loud 8.5–15.25 s"), "\(song.message)")
        #expect(try b.project.item("m2")?.bpm.map { abs($0 - 120) < 1 } == true)
        #expect(b.ok(["op": "analyze_media", "media": .string(Material.voice.path), "find": "pauses"]).message.contains("4 pauses"))
        // Where there is no beat none is made up.
        let hum = b.folder.appendingPathComponent("hum.wav")
        try Material.wav(hum, seconds: 6) { 0.3 * sin(2 * .pi * 220 * $0) }
        let r = b.ok(["op": "analyze_media", "media": .string(hum.path), "find": "beats", "markers": true])
        #expect(r.message.contains("No beat was found") && !r.message.contains("markers"), "\(r.message)")
        let m = try #require(try b.project.media.last)
        #expect(m.name.hasPrefix("hum") && m.bpm == nil && m.beats?.isEmpty == true)
        // Over the music, it takes nothing of the music's away. The same beats once more are no step.
        let c = try Bench.trip()
        for u in [Material.song, hum] { c.ok(["op": "add_clip", "media": .string(u.path), "at": 0]) }
        for _ in 0..<2 {
            let all = c.ok(["op": "analyze_media", "media": "all", "find": "beats", "markers": true])
            #expect(try c.comp.markers.count == 48 && all.message.contains("48 beat markers are on the timeline") && all.warnings.isEmpty, "\(all.all)")
        }
        #expect(c.ok(["op": "undo"]).message.hasPrefix("Undid: Mark the beats of “song”") && c.ok(["op": "undo"]).message.hasPrefix("Undid: Add “hum”"))
    }

    // MARK: Speech

    /// Ears that hear a word every half second, each called by its number, in a file of six seconds.
    private func ears(_ b: Bench) { b.engine.tools.listen = { _, _, _ in Captions((0..<12).map { i in let t = Double(i) / 2; return Captions.Cue(start: t, end: t + 0.4, text: "w\(i)", words: [Captions.Word(start: t, end: t + 0.4, text: "w\(i)")]) }) } }

    @Test func captionsAreWrittenFromWhatIsSaid() throws {
        let b = try Bench.trip()
        b.no(["op": "add_captions"], "Nothing on the timeline can be heard")
        // Seconds 2 to 4 of the file, then 0 to 2 at double speed.
        b.ok(["op": "add_clip", "media": .string(Material.beach.path), "in": 2, "duration": 2])
        b.ok(["op": "add_clip", "media": "beach", "in": 0, "out": 4, "speed": 2])
        ears(b)
        let r = b.ok(["op": "add_captions", "words": 1])
        let list = try r.clips.map(b.clip)
        #expect(list.map { $0.prop("text").value.text } == ["w4", "w5", "w6", "w7", "w0", "w1", "w2", "w3", "w4", "w5", "w6", "w7"], "\(r.message)")
        try #require(list.count == 12)
        #expect(list[1].start == 0.5 && list[4].start == 2 && abs(list[5].start - 2.25) < 0.02)
        // Everything at once, in lines people can read; the word for it doesn't matter.
        let lines = b.ok(["op": "add_captions", "captions": "auto", "replace": true])
        let first = try b.clip(lines.clip)
        #expect(lines.clips.count == 1 && first.prop("text").value.text.hasPrefix("w4 w5 w6") && first.start == 0, "\(lines.message)")
        #expect(b.ok(["op": "analyze_media", "media": "beach", "find": "words"]).message.contains("What is said:\n  0–"))
    }

    @Test func whatStandsInTheWayOfListeningIsSaid() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.voice.path), "lane": -1])
        b.engine.tools.listen = { _, _, language in throw CommandError("There is no speech recognition for “\(language ?? "")”.") }
        // A voice below the pictures is heard too.
        b.no(["op": "add_captions", "language": "tlh"], "“tlh”")
        b.engine.tools.listen = { _, _, _ in Captions([]) }
        b.no(["op": "add_captions"], "No words could be understood", "language")
        #expect(b.ok(["op": "analyze_media", "media": "voice", "find": "transcript", "language": "de"]).message.contains("No words could be understood."))
        #expect(try b.comp.clips.count == 1)
    }

    @Test func captionsBecomeAFile() throws {
        let b = try Bench.colors(), srt = b.folder.appendingPathComponent("trip.srt")
        b.no(["op": "export_video", "format": "srt"], "no captions", "add_captions")
        b.ok(["op": "add_captions", "style": "Karaoke", "captions": [["start": 0.5, "end": 2, "text": "This is Rome"], ["start": 2, "end": 4, "text": "in the summer"]]])
        #expect(b.ok(["op": "export_video", "file": .string(srt.path)]).message.contains("Wrote 2 captions"))
        #expect(try String(contentsOf: srt, encoding: .utf8) == "1\n00:00:00,500 --> 00:00:02,000\nThis is Rome\n\n2\n00:00:02,000 --> 00:00:04,000\nin the summer\n")
        // A part of the video starts at zero again, and nothing is written over.
        let r = b.ok(["op": "export_video", "file": .string(srt.path), "from": 1, "to": 1.5])
        #expect(r.warnings.contains { $0.contains("trip 2.srt") })
        #expect(try String(contentsOf: b.folder.appendingPathComponent("trip 2.srt"), encoding: .utf8).contains("00:00:00,000 --> 00:00:00,500"))
        let same = b.ok(["op": "export_video", "file": .string(srt.path), "from": 1, "duration": 0.5, "overwrite": true])
        #expect(try String(contentsOf: srt, encoding: .utf8).contains("00:00:00,000 --> 00:00:00,500") && same.warnings.allSatisfy { !$0.contains("duration") })
        #expect(b.ok(["op": "export_video", "file": .string(srt.path), "format": "vtt"]).message.contains("trip.vtt"))
        // Texts that somebody put there one by one are captions when they are named.
        let own = b.folder.appendingPathComponent("own.srt")
        #expect(b.ok(["op": "export_video", "file": .string(own.path), "clip": "c6"]).message.contains("Wrote 1 caption "))
        #expect(try String(contentsOf: own, encoding: .utf8) == "1\n00:00:00,000 --> 00:00:02,000\nHello\n")
        // In a group they are seen as well, from where it begins.
        let c = try Bench.trip(), film = c.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip, inside = b.folder.appendingPathComponent("group.srt")
        let words = c.ok(["op": "add_captions", "captions": [["start": 1, "end": 2, "text": "One"], ["start": 3, "end": 4, "text": "Two"]]]).clips
        let group = c.ok(["op": "group", "clip": .list(words), "name": "Words"]).clip
        c.ok(["op": "move", "clip": .string(group), "to": 2])
        for named in [nil, group] as [ID?] {
            #expect(c.ok(["op": "export_video", "file": .string(inside.path), "clip": .str(named), "overwrite": true]).message.contains("Wrote 2 captions"))
            #expect(try String(contentsOf: inside, encoding: .utf8) == "1\n00:00:02,000 --> 00:00:03,000\nOne\n\n2\n00:00:04,000 --> 00:00:05,000\nTwo\n")
        }
        c.no(["op": "export_video", "format": "srt", "clip": .string(film)], "no captions")
        // An address is a place like a path.
        let more = b.folder.appendingPathComponent("a trip.srt")
        #expect(b.ok(["op": "export_video", "file": .string(more.absoluteString)]).message.contains(more.path) && FileManager.default.fileExists(atPath: more.path))
    }

    /// A film that was brought in is never written over: not with another ending or in capitals, not from another project, and not where the project has a copy of it.
    @Test func whatWasGivenIsNeverWrittenOver() throws {
        let b = try Bench.trip(width: 64, height: 36), fm = FileManager.default, passing = fm.temporaryDirectory.appendingPathComponent("given-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: passing) }
        try b.store.create(Project(id: "other", name: "Other", width: 64, height: 36, fps: 30))
        for p in ["trip", "other"] { b.ok(["op": "add_solid", "project": .string(p), "color": "teal", "duration": 0.2]) }
        for folder in [passing, b.folder] {
            func place(_ name: String) -> JSON { .string(folder.appendingPathComponent(name).path) }
            for (op, name) in [("export_video", "film.mp4"), ("render_frame", "still.png")] { b.ok(["op": .string(op), "file": place(name)]); b.ok(["op": "add_clip", "media": place(name), "duration": 0.2]) }
            let film = try Data(contentsOf: folder.appendingPathComponent("film.mp4")), still = try Data(contentsOf: folder.appendingPathComponent("still.png"))
            for name in ["film.mp4", "film.avi", "FILM.MP4", "film"] {
                let r = b.no(["op": "export_video", "file": place(name), "overwrite": true], "is used in this project, so nothing is written over it. Take another name: export_video {\"project\": \"trip\", \"file\": \"\(folder.path)/")
                #expect(r.warnings.isEmpty, "\(r.all)")
                b.no(["op": "export_video", "project": "other", "file": place(name), "overwrite": true], "is used in the project “Trip”")
            }
            #expect(throws: CommandError.self) { try Exporter.export(b.project, to: folder.appendingPathComponent("Film.mp4"), ExportSettings(), media: MediaPool(), sound: Mixer(), subjects: nil) }
            let r = b.ok(["op": "export_video", "file": place("film.mp4")])
            #expect(r.warnings == ["“film.mp4” is used in this project, so this one is “film 2.mp4”."], "\(r.all)")
            // What nobody brought in is replaced when that is asked for.
            #expect(b.ok(["op": "export_video", "file": place("film 2.mp4"), "overwrite": true]).message.contains("/film 2.mp4 ("))
            for p in ["trip", "other"] { #expect(!b.ok(["op": "render_frame", "project": .string(p), "file": place("Still.png")]).message.contains("Still.png")) }
            #expect(try Data(contentsOf: folder.appendingPathComponent("film.mp4")) == film && Data(contentsOf: folder.appendingPathComponent("still.png")) == still)
        }
    }

    /// Undo after analyze_media took back what had been found, and the change before it was still there.
    @Test func whatWasFoundIsNoChange() throws {
        let b = try Bench.trip()
        let k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        b.ok(["op": "set", "clip": .string(k), "set": ["opacity": 50]])
        b.ok(["op": "analyze_media", "media": "m1", "find": "scenes"])
        #expect(try !b.ok(["op": "undo"]).message.contains("Analyze") && b.clip(k).prop("opacity").value.number == 100)
        #expect(try !b.ok(["op": "redo"]).message.contains("Analyze") && b.clip(k).prop("opacity").value.number == 50)
        // A file that came in for it is one, and it is named by its id in the call that cuts to it.
        let song = b.ok(["op": "analyze_media", "media": .string(Material.song.path), "find": "beats"]), id = try #require(b.project.media.last).id
        #expect(song.message.contains(#"cut_to_beat {"project": "trip", "music": "\#(id)", "beats": 4, "replace": true}"#), "\(song.message)")
        #expect(try b.project.media.count == 2 && b.ok(["op": "undo"]).message.contains("Import “song”") && b.project.media.count == 1)
    }

    /// The file was gone, and nothing was said when it was put on the timeline.
    @Test func filesThatAreGoneAreTold() throws {
        let b = try Bench.trip(), u = b.folder.appendingPathComponent("gone.png")
        try Material.picture(u, 320, 180, hue: 0.2)
        b.ok(["op": "import_media", "files": .string(u.path), "describe": false])
        #expect(b.ok(["op": "add_clip", "media": "m1"]).warnings.allSatisfy { !$0.contains("missing") })
        try FileManager.default.removeItem(at: u)
        #expect(b.ok(["op": "add_clip", "media": "m1", "duration": 1]).warnings.contains { $0.hasPrefix("The file of m1 “gone” is missing") })
    }

    /// "overwrite" was said of film.avi, and the film.mp4 beside it, which nobody had named, was gone.
    @Test func overwriteIsForTheFileThatWasNamed() throws {
        let b = try Bench.trip(width: 64, height: 36), mine = ["film.mp4", "film.srt"].map(b.folder.appendingPathComponent)
        func place(_ name: String) -> String { b.folder.appendingPathComponent(name).path }
        b.ok(["op": "add_solid", "color": "teal", "duration": 0.2]); b.ok(["op": "add_captions", "captions": [["start": 0, "end": 0.2, "text": "Hi"]]])
        for u in mine { try Data("Mine".utf8).write(to: u) }
        for (more, end) in [([:], "mp4"), (["format": "srt"], "srt")] as [([String: JSON], String)] {
            let r = b.ok(.object(["op": "export_video", "file": .string(place("film.avi")), "overwrite": true].merging(more) { $1 }))
            #expect(r.data["file"]?.text == place("film 2.\(end)") && r.warnings.contains { $0.contains("“film.\(end)”, which is not the file you named, so this one is “film 2.\(end)”. To replace it: export_video {") && $0.contains(#""file": "\#(place("film.\(end)"))""#) }, "\(r.all)")
        }
        #expect(try mine.allSatisfy { try String(contentsOf: $0, encoding: .utf8) == "Mine" })
        // One that was made here by such a call is replaced by the next.
        for _ in 0..<2 { #expect(b.ok(["op": "export_video", "file": .string(place("new.avi")), "overwrite": true]).data["file"]?.text == place("new.mp4")) }
    }

    /// No export takes the file of another: not in one batch, not at the same moment, and not while the folder isn't there yet. In a batch each shows what there is at its step.
    @Test func everyExportHasAFileOfItsOwn() throws {
        let b = try Bench.trip(width: 64, height: 36), folder = URL(fileURLWithPath: "/private" + b.folder.path).appendingPathComponent("new")
        func file(_ name: String, _ more: [String: JSON] = [:]) -> JSON { .object(["op": "export_video", "file": .string(folder.appendingPathComponent(name).path)].merging(more) { $1 }) }
        func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
        func long(_ name: String) throws -> Double { try MediaProbe.inspect(folder.appendingPathComponent(name)).duration }
        b.ok(["op": "add_solid", "color": "teal", "duration": 0.2]); b.ok(["op": "add_captions", "captions": [["start": 0, "end": 0.2, "text": "Hi"]]])
        // A batch that is given up keeps no names.
        b.no(["op": "batch", "ops": [file("a.mp4"), file("a.srt"), ["op": "delete_media", "media": "nothing"]]])
        let r = b.ok(["op": "batch", "ops": [file("a.mp4"), file("a.srt"), ["op": "add_solid", "color": "red", "duration": 0.4], file("a.mp4"), file("a.srt", ["to": 0.1])]])
        #expect(r.warnings.contains { $0.hasPrefix("step 4: Another export writes “a.mp4”, so this one is “a 2.mp4”.") }, "\(r.all)")
        b.ok(["op": "export_status", "wait": 60])
        #expect(names() == ["a 2.mp4", "a 2.srt", "a.mp4", "a.srt"])
        #expect(try abs(long("a.mp4") - 0.2) < 0.02 && abs(long("a 2.mp4") - 0.6) < 0.02)
        try FileManager.default.removeItem(at: folder)
        for _ in 0..<2 { b.ok(file("b.mp4", ["wait": 0])) }
        // Who sends “overwrite” means that very file, also while it is on its way.
        #expect(b.ok(file("b.mp4", ["wait": 60, "overwrite": true])).data["file"]?.text?.hasSuffix("/b.mp4") == true)
        DispatchQueue.concurrentPerform(iterations: 4) { _ in for n in ["c.mp4", "c.srt"] { b.ok(file(n, ["wait": 60])) } }
        #expect(names() == ["b 2.mp4", "b.mp4"] + ["c 2", "c 3", "c 4", "c"].flatMap { ["\($0).mp4", "\($0).srt"] })
    }
}

/// How words are understood when they aren't quite right.
@Lane3 struct WordingTests {
    /// Bringing a file in again that was changed on disk reads it again: its clips would go on with the old size and length.
    @Test func changedFilesAreReadAgain() throws {
        let b = try Bench.trip(), u = b.folder.appendingPathComponent("poster.png")
        try Material.picture(u, 320, 180, hue: 0.2)
        let add: JSON = ["op": "import_media", "files": .list([u.path]), "describe": false]
        #expect(b.ok(add).message.contains("Imported 1 file"))
        #expect(b.ok(add).message.contains("Nothing new"))
        try Material.picture(u, 200, 400, hue: 0.6)
        #expect(b.ok(add).message.contains("Read 1 changed file again"))
        let m = try #require(try b.project.media.first)
        #expect(try b.project.media.count == 1 && m.id == "m1" && m.width == 200 && m.height == 400)
    }

    /// What an agent has just made often lies in a folder that is emptied after a few days. The project keeps it.
    @Test func passingFilesAreKept() throws {
        let b = try Bench.trip(), fm = FileManager.default, there = fm.temporaryDirectory.appendingPathComponent("passing-\(UUID().uuidString)"), one = there.appendingPathComponent("a/shot.png"), other = there.appendingPathComponent("b/shot.png")
        defer { try? fm.removeItem(at: there) }
        for (u, w) in [(one, 320), (other, 200)] { try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try Material.picture(u, w, 180, hue: 0.2) }
        // Only looked at, it isn't kept.
        b.ok(["op": "look_at_media", "media": .string(one.path)])
        #expect(try b.project.media.isEmpty && !fm.fileExists(atPath: Places.assets(b.id).path))
        func told(_ r: CommandResult) -> Int { r.warnings.filter { $0.contains("folder for temporary things") }.count }
        #expect(told(b.ok(["op": "import_media", "files": .list([one.path]), "describe": false])) == 1)
        #expect(b.ok(["op": "add_clip", "media": .string(one.path)]).warnings.isEmpty)
        #expect(try b.project.media.map(\.path) == ["asset:shot.png"])
        // Another one with its name doesn't take its place, unless that is wanted.
        let r = b.ok(["op": "add_clip", "media": .string(other.path)])
        #expect(told(r) == 0, "Once is enough: \(r.warnings)")
        #expect(try b.project.media.map(\.path) == ["asset:shot.png", "asset:shot 2.png"] && r.warnings.contains { $0.contains("relink_media") && $0.contains("\"m1\"") }, "\(r.warnings)")
        b.ok(["op": "relink_media", "media": "m1", "file": .string(other.path)])
        try fm.removeItem(at: there)
        let m = try b.project.media
        #expect(m.map(\.path) == ["asset:shot 2.png", "asset:shot 2.png"] && m.map(\.width) == [200, 200] && m.allSatisfy { Places.file($0, project: b.id) != nil })
        // Two files in one call are one note, too.
        for u in [one, other] { try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try Material.picture(u, 240, 180, hue: 0.7) }
        #expect(told(b.ok(["op": "batch", "ops": [["op": "create_project", "name": "Two"], ["op": "add_clip", "media": .list([one.path, other.path])]]])) == 1)
    }

    /// A copy is known by the name of its file, in any capitals, and by where it came from, also when nothing is there any more.
    @Test func copiesAreKnownByTheirFiles() throws {
        let b = Bench(), fm = FileManager.default, there = fm.temporaryDirectory.appendingPathComponent("known-\(UUID().uuidString)"), empty = there.appendingPathComponent("empty")
        defer { try? fm.removeItem(at: there) }
        b.id = b.ok(["op": "create_project", "name": .string("Known \(UUID().uuidString.prefix(8))")]).project ?? ""
        func place(_ s: String) -> JSON { .string(there.appendingPathComponent(s).path) }
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        for (i, s) in ["talk.png", "a/shot.png", "b/shot.png"].enumerated() { try fm.createDirectory(at: there.appendingPathComponent(s).deletingLastPathComponent(), withIntermediateDirectories: true); try Material.picture(there.appendingPathComponent(s), 100 + 20 * i, 90, hue: 0.2) }
        try fm.linkItem(at: Material.song, to: there.appendingPathComponent("talk.wav"))
        // What is only true when it is done isn't told before.
        #expect(!b.no(["op": "add_clip", "media": place("talk.png"), "at": "banana"], "“banana” isn't one").all.contains("is copied"))
        let r = b.ok(["op": "import_media", "files": [place("talk.png"), place("empty"), place("talk.wav")], "describe": false])
        #expect(r.warnings.count == 2 && r.warnings.contains { $0.contains("There is nothing in \(empty.path) that can be imported: it is empty") } && r.warnings.contains { $0.contains("is copied into the project") }, "\(r.all)")
        for name in ["TALK.WAV", "talk.wav", "asset:talk.wav"] { let r = b.ok(["op": "add_clip", "media": .string(name), "at": 0]); #expect(try b.project.item(b.clip(r.clip).media)?.path == "asset:talk.wav" && r.warnings.isEmpty, "\(name): \(r.all)") }
        for files: JSON in [["TALK.PNG"], [place("TALK.PNG")]] where fm.fileExists(atPath: there.appendingPathComponent("TALK.PNG").path) { #expect(b.ok(["op": "import_media", "files": files]).message.hasPrefix("Nothing ")) }
        // Swapped for another file of its name it keeps its own, and doing it once is enough.
        b.ok(["op": "import_media", "files": [place("a/shot.png")], "describe": false])
        let shot = try #require(try b.project.media.last), swap: JSON = ["op": "relink_media", "media": .string(shot.id), "file": place("b/shot.png")]
        #expect(b.ok(swap).all == "\(shot.label) now plays asset:shot 2.png.")
        #expect(b.ok(swap).all == "Nothing to change: \(shot.label) plays asset:shot 2.png already.")
        try fm.removeItem(at: #require(b.project.item(shot.id).flatMap { try Places.file($0, project: b.project.id) }))
        #expect(b.ok(swap).all == "\(shot.label) plays asset:shot 2.png again.")
        // The folder is enough when a file of its name is in it, and a name is looked for beside the others.
        func relink(_ file: JSON) -> JSON { ["op": "relink_media", "media": .string(shot.id), "file": file] }
        #expect(b.ok(relink(place("a"))).message == "\(shot.label) now plays asset:shot.png.")
        #expect(b.ok(relink("talk.png")).message == "\(shot.label) now plays asset:talk.png.")
        b.ok(["op": "undo"])
        b.no(relink(place("empty")), "/empty is a folder, and there is no “shot.png” in it. Send the full path of the file.")
        b.no(relink("nothing.png"), "“nothing.png” is a name and not a place")
        try fm.removeItem(at: there)
        let gone = b.ok(["op": "add_clip", "media": place("talk.png")])
        #expect(try gone.warnings.contains("There is no file at \(there.path)/talk.png, so m1 “talk” of this project was taken.") && b.clip(gone.clip).media == "m1", "\(gone.all)")
        b.no(["op": "add_clip", "media": place("other.png")], "There is no file or folder at")
        #expect(b.ok(["op": "remove_media", "media": place("b/shot.png")]).message.contains("Took \(shot.label) out"))
    }

    /// Folders in folders, a list of what stayed out, and copies of what macOS can't open.
    @Test(.enabled(if: MediaProbe.converter != nil, "needs ffmpeg")) func foreignFilesAreConvertedOnRequest() throws {
        let b = try Bench.trip(), day = b.folder.appendingPathComponent("Trip/Day 1"), mkv = day.appendingPathComponent("beach.mkv")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try Material.picture(day.appendingPathComponent("poster.png"), 320, 180, hue: 0.2)
        try Data("Dear diary".utf8).write(to: b.folder.appendingPathComponent("Trip/diary.txt"))
        let p = Process()
        p.executableURL = MediaProbe.converter
        p.arguments = ["-v", "error", "-nostdin", "-i", Material.beach.path, "-t", "1", "-c", "copy", mkv.path]
        try p.run()
        p.waitUntilExit()
        let r = b.ok(["op": "import_media", "files": .list([b.folder.appendingPathComponent("Trip").path]), "describe": false])
        #expect(r.message.contains("Imported 1 file") && r.warnings.contains { $0.contains("“beach.mkv”") } && r.warnings.contains { $0.contains("\"convert\": true") } && r.warnings.contains { $0.contains("1 other file") }, "\(r.warnings)")
        b.no(["op": "import_media", "files": .list([mkv.path])], "“beach.mkv”", "\"convert\": true")
        let done = b.ok(["op": "import_media", "files": .list([mkv.path]), "convert": true, "describe": false]), m = try #require(try b.project.media.last)
        #expect(m.path == "asset:beach.mp4" && m.kind == .video && abs(m.duration - 1) < 0.25 && Places.file(m, project: b.id) != nil && done.warnings.contains { $0.contains("was converted") }, "\(m) \(done.warnings)")
        // From then on its path means that copy: nothing is converted twice.
        b.ok(["op": "add_clip", "media": .string(mkv.path)])
        #expect(b.ok(["op": "look_at_media", "media": .string(mkv.path)]).message.hasPrefix(m.label) && b.ok(["op": "import_media", "files": .list([mkv.path]), "convert": true]).message.hasPrefix("Nothing new"))
        #expect(try b.project.media.filter { $0.name.hasPrefix("beach") }.map(\.id) == [m.id] && b.comp.clips.map(\.media) == [m.id])
        // When a later one fails, the copy of the first doesn't stay behind.
        func own() throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: Places.assets(b.id).path)) }
        let broken = day.appendingPathComponent("broken.mkv"), before = try own()
        try Data([0x1A, 0x45, 0xDF, 0xA3, 0, 0, 0, 0]).write(to: broken)
        b.no(["op": "import_media", "files": .list([mkv.path, broken.path]), "convert": true], "“broken.mkv”")
        #expect(try own() == before && before.contains("beach.mp4"))
    }

    @Test func onlyNearNamesAreSuggested() {
        #expect(Words.near("glwo", ["Blur", "Glow", "Glass"]) == "Glow")
        #expect(Words.near("opasity", ["opacity", "position"]) == "opacity")
        #expect(Words.near("rome", ["Trip to Rome", "Paris"]) == "Trip to Rome")
        // Another number is no slip, and a short word has to be nearly right.
        #expect(Words.near("c9", ["c1", "c2", "c19"]) == nil)
        #expect(Words.near("xx", ["Fax", "Rain"]) == nil)
        #expect(Words.near("supernova", ["Blur", "Glow"]) == nil)
        #expect(Words.meant("glwo", ["Glow"]) == " Did you mean “Glow”?" && Words.meant("c9", ["c2"]).isEmpty)
    }

    @Test func filesAreShownInTurnsWithoutALoop() {
        #expect(Montage.order(5, 5) == [0, 1, 2, 3, 4])
        #expect(Montage.order(5, 10) == [0, 1, 2, 3, 4, 1, 3, 0, 2, 4])
        #expect(Montage.order(1, 3) == [0, 0, 0] && Montage.order(0, 3).isEmpty)
        for n in 3...9 { let o = Montage.order(n, 60); #expect(zip(o, o.dropFirst()).allSatisfy { $0 != $1 }, "\(n)") }
    }

    /// Photos drift and zoom in a montage, but no edge of them ever shows.
    @Test func photosAlwaysFillTheFrame() throws {
        let c = Comp(id: "main", name: "Main", width: 1920, height: 1080, fps: 30), p = Project(id: "p", name: "P", width: 1920, height: 1080, fps: 30)
        for (level, length) in [(1.0, 0.5), (1.0, 1.0), (0.6, 2.0), (0.2, 4.0), (0.2, 9.0)] {
            for turn in 0..<4 {
                var k = Clip(id: "c1", kind: .image, name: "photo", duration: length)
                k.fit = .fill
                Montage.move(&k, Montage.Shot(start: 0, end: length, level: level), turn: turn, c)
                let e = Evaluator(project: p, comp: c)
                for t in [0, length * 0.3, length - 1 / 30.0] { #expect(Geometry.placement(k, size: c.size, e, time: t).covers(c.size), "level \(level), \(length) s, turn \(turn), at \(t)") }
            }
        }
    }
}
