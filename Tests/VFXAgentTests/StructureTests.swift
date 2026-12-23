import AVFoundation
import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXRender

/// Markers, captions, jump cuts, montages: the shape of the whole video.
@Lane2 struct StructureTests {
    /// The same limits however the size is written.
    @Test func framesHaveLimits() throws {
        let b = try Bench.colors()
        for size in ["99999x99999", "1e30x1e30", "1920x9000", "10x10"] {
            for op in [["op": "create_project", "name": "Big"], ["op": "set_project"]] as [[String: JSON]] { b.no(.object(op.merging(["format": .string(size)]) { $1 }), "16 to 8192") }
        }
        for w in [1e30, 8] { b.no(["op": "set_project", "width": .number(w)], "16 to 8192") }
        let r = b.ok(["op": "set_project", "format": "1281x721"]), c = try b.comp
        #expect(c.width == 1282 && c.height == 722 && r.warnings.contains { $0.contains("even") })
    }

    @Test func markers() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_markers", "at": "4, 0:08", "name": "Chorus", "color": "red"])
        b.ok(["op": "add_markers", "markers": [["time": 1, "name": "Verse"], ["at": "50%", "kind": "chapter"], 2]])
        #expect(try b.comp.markers.map(\.t) == [1, 2, 4, 5, 8] && b.comp.markers.map(\.name) == ["Verse", "", "Chorus 1", "", "Chorus 2"])
        #expect(try b.comp.markers[3].kind == .chapter)
        #expect(b.ok(["op": "add_markers", "at": 30]).warnings.contains { $0.contains("after its end") })
        #expect(b.ok(["op": "add_markers", "at": 3, "color": "mauve-ish"]).warnings.contains { $0.contains("Markers can be") })
        b.no(["op": "add_markers", "name": "x"], "Say when")
        b.no(["op": "add_markers", "at": "-3"], "before the start")
        b.ok(["op": "remove_markers", "markers": "Verse, Chorus 2"])
        b.ok(["op": "remove_markers", "markers": "chapters"])
        b.ok(["op": "remove_markers", "marker": "2"])
        #expect(try b.comp.markers.map(\.t) == [3, 4, 30])
        b.no(["op": "remove_markers", "markers": "Bridge"], "There is no marker “Bridge”")
        b.ok(["op": "remove_markers", "markers": "all"])
        b.no(["op": "remove_markers", "markers": "all"], "There are no markers")
    }

    // MARK: Captions

    @Test func captionsFromAFileATextAndAList() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "add_captions", "file": .string(Material.srt.path)])
        #expect(r.clips.count == 2 && r.message.contains("Added 2 captions from 0:00.50 to 0:03.50"))
        let k = try b.clip(r.clips[0]), z = try b.clip(r.clips[1])
        #expect(k.props["text"]?.value == .text("This is Rome") && z.props["text"]?.value == .text("in the summer\nof 1962"))
        #expect(k.start == 0.5 && abs(k.end - 1.9) < 0.02 && k.lane == 2 && k.props["boxPerLine"]?.value == .bool(true))
        // Low in the frame, inside it.
        let y = k.props["position"]?.value.point.y ?? 0
        #expect(y > 100 && y < 170)
        // Again, in smaller pieces, in place of the first ones.
        let again = b.ok(["op": "add_captions", "captions": .string(Material.srt.path), "words": 2, "replace": true, "color": "yellow", "size": 30])
        #expect(again.message.contains("Took 2 earlier captions out and added 5 captions"))
        let words = try again.clips.map { try b.clip($0) }
        #expect(words.map { $0.props["text"]?.value.text ?? "" } == ["This is", "Rome", "in the", "summer", "of 1962"] || words.map { $0.props["text"]?.value.text ?? "" } == ["This is", "Rome", "in the", "summer of", "1962"])
        #expect(zip(words, words.dropFirst()).allSatisfy { $0.end <= $1.start + 1e-6 } && words.allSatisfy { $0.props["size"]?.value == .number(30) && $0.props["color"]?.value.color == RGBA("yellow") })
        // As text, the way a model writes it, and as a list with holes.
        #expect(b.ok(["op": "add_captions", "captions": .string("“\(Material.srt.path)”\n"), "replace": true]).clips.count == 2)
        b.ok(["op": "add_captions", "captions": "WEBVTT\\n\\n00:01.000 --> 00:02.000\\nHello", "replace": true])
        #expect(try b.comp.clips.filter { $0.notes == "caption" }.map(\.name) == ["Hello"])
        let list = b.ok(["op": "add_captions", "captions": [["start": 0, "text": "One"], ["start": "0:02", "end": "3", "text": "Two"], [4, 5, "Three"]], "offset": 0.5, "replace": true])
        #expect(try list.clips.map { try b.clip($0).start } == [0.5, 2.5, 4.5])
        #expect(try b.clip(list.clips[0]).end <= 2.5)
        #expect(b.ok(["op": "add_captions", "captions": [["start": 6, "end": 7, "text": "More"]]]).warnings.isEmpty)
        // One that is locked stays, so nothing takes its place.
        let one: JSON = .string(list.clips[1]), before = try b.comp.clips.count
        for (on, off, word) in [(["op": "set", "clip": one, "locked": true], ["op": "set", "clip": one, "locked": false], "“Two” is locked"), (["op": "set_lane", "lane": 2, "locked": true], ["op": "set_lane", "lane": 2, "locked": false], "on a locked lane")] as [(JSON, JSON, String)] {
            b.ok(on)
            b.no(["op": "add_captions", "captions": .string(Material.srt.path), "replace": true], word)
            #expect(try b.comp.clips.count == before)
            b.ok(off)
        }
    }

    /// The same captions sent again lay over the first ones.
    @Test func captionsAreThereOnce() throws {
        let b = try Bench.colors(), one: JSON = ["start": 0, "end": 2, "text": "One"], two: JSON = ["start": 2, "end": 4, "text": "Two"]
        let first = b.ok(["op": "add_captions", "captions": [one, two]]).clips
        let again = b.ok(["op": "add_captions", "captions": [one, two]])
        #expect(again.message == "Nothing was added: these captions are there already, \(Show.ids(first))." && again.clips == first && again.warnings.isEmpty, "\(again.all)")
        let look = b.ok(["op": "add_captions", "captions": [one, two], "color": "yellow"])
        #expect(look.message.hasSuffix(#"To change how they look: set {"project": "trip", "clip": "\#(first[0]), \#(first[1])", "set": {"color": "yellow"}}."#) && look.warnings.isEmpty, "\(look.all)")
        // With one more, only that one is new.
        let more = b.ok(["op": "add_captions", "captions": [one, two, ["start": 4, "end": 5, "text": "Three"]]])
        #expect(more.clips.count == 1 && more.warnings.contains { $0.hasPrefix("\(Show.ids(first)) are there already") } && !more.all.contains("earlier caption"), "\(more.all)")
        // With one of them corrected the old one is told, and only that.
        let other = b.ok(["op": "add_captions", "captions": [one, ["start": 2, "end": 4, "text": "Zwei"]]])
        #expect(other.warnings.contains(#"\#(first[1]) “Two” is an earlier caption at the same time. To take it out: delete_clips {"project": "trip", "clip": "\#(first[1])"}."#), "\(other.all)")
        b.ok(["op": "undo"])
        // In a design each has several clips.
        #expect(b.ok(["op": "add_captions", "captions": [one, two], "style": "Karaoke", "replace": true]).message.contains("Took 3 earlier captions out"))
        let n = try b.comp.clips.count
        b.ok(["op": "add_captions", "captions": [one, two], "style": "Karaoke"])
        #expect(try b.comp.clips.count == n)
        // At another time the same words are another caption.
        #expect(b.ok(["op": "add_captions", "captions": [one], "offset": 5]).clips.count == 1)
        // Those that begin together are lines of one. (They lay on each other, and the first was there for two frames.)
        let both = b.ok(["op": "add_captions", "captions": [["start": 6, "end": 8, "text": "Hello"], ["start": 6, "end": 8, "text": "Bonjour"], ["start": 6, "end": 8, "text": "Hello"], ["start": 7, "end": 9, "text": "Bye"]], "replace": true])
        let k = try both.clips.map { try b.clip($0) }
        #expect(k.map { $0.prop("text").value.text } == ["Hello\nBonjour", "Bye"] && k.map(\.end) == [7, 9] && both.warnings.count == 2, "\(both.all)")
    }

    @Test func captionsAreOneGroup() throws {
        let b = try Bench.colors()
        // Spoken words are read faster than titles, and a design that colors one word after the other is no mistake.
        let r = b.ok(["op": "add_captions", "style": "Karaoke", "captions": [["start": 0.5, "end": 1.5, "text": "about making bread now"], ["start": 1.5, "end": 3, "text": "at home"]]])
        #expect(b.ok(["op": "check"]).message.hasPrefix("Nothing is broken"), "\(b.run(["op": "check"]).message)")
        b.ok(["op": "set", "clip": "captions", "set": ["size": 44]])
        #expect(try r.clips.allSatisfy { try b.clip($0).props["size"]?.value == .number(44) } && b.clip("c6").props["size"]?.value != .number(44))
        b.ok(["op": "delete_clips", "clip": "captions"])
        #expect(try b.comp.clips.map(\.id) == ["c1", "c2", "c3", "c4", "c5", "c6"])
        // Those in boxes get smaller with their boxes.
        b.ok(["op": "add_captions", "style": "Boxed", "captions": [["start": 0.5, "end": 1.5, "text": "bread"], ["start": 1.5, "end": 3, "text": "at home"]]])
        #expect(b.ok(["op": "set", "clip": "captions", "set": ["size": 20]]).warnings.contains { $0.hasSuffix("“at home” are 20 px large now. All of the title was scaled, so the rest keeps its proportions.") })
        b.ok(["op": "delete_clips", "clip": "captions"])
        b.no(["op": "set", "clip": "captions", "set": ["size": 44]], "captions")
    }

    /// Titles that count, fill up or lie on each other look fine to someone who sees them.
    @Test func finishedTitlesPassTheCheck() throws {
        let b = try Bench.trip(width: 1920, height: 1080)
        b.ok(["op": "add_solid", "color": "#203040", "duration": 5])
        for j: JSON in [["title": "Countdown", "duration": 5], ["title": "Clean Title", "texts": ["Rome", "three days in May"], "duration": 4], ["title": "Clean Line", "texts": ["Ada Lovelace", "Mathematician"], "at": 1, "duration": 3], ["title": "progress bar"]] {
            guard var o = j.object else { continue }
            o["op"] = "add_title"
            if o["at"] == nil { o["at"] = 0 }
            let r = b.ok(.object(o)), c = b.ok(["op": "check"])
            #expect(c.message.hasPrefix("Nothing is broken"), "\(r.message) \(c.message)")
            b.ok(["op": "undo"])
        }
        // The path in a list, in brackets or in quotes. "remove_captions" takes out all of them, and nothing else.
        for path in [[.string(Material.srt.path)], .string("[\"\(Material.srt.path)\"]"), .string("[\(Material.srt.path)]"), .string("\"\(Material.srt.path)\"")] as [JSON] {
            let n = b.c.clips.count, r = b.ok(["op": "add_captions", "captions": path])
            #expect(r.clips.count == 2, "\(path)")
            b.ok(["op": "remove_captions"])
            #expect(b.c.clips.count == n && !b.c.clips.contains { $0.notes == "caption" }, "\(path)")
            b.ok(["op": "undo"])
            b.ok(["op": "undo"])
        }
        // But one that can't be read in its time doesn't.
        b.ok(["op": "add_text", "text": "There is far too much to read here for a moment as short as this one", "at": 0, "duration": 1])
        #expect(b.ok(["op": "check"]).message.contains("too short to read"))
    }

    @Test func captionsThatCantBeRead() throws {
        let b = try Bench.colors(), before = try b.project
        b.no(["op": "add_captions"], "captions")
        b.no(["op": "add_captions", "captions": "/nowhere/words.srt"], "There is no file at /nowhere/words.srt")
        b.no(["op": "add_captions", "captions": "words.srt"], "full path")
        b.no(["op": "add_captions", "captions": []], "no captions in it")
        b.no(["op": "add_captions", "captions": [["text": "No time"]]], "Caption 1 needs “start”", "“silence”")
        b.no(["op": "add_captions", "captions": [["start": 3, "end": 2, "text": "Back"]]], "ends before it starts")
        b.no(["op": "add_captions", "captions": [["start": 1, "end": 2, "text": "x"]], "style": "no such design at all"], "design")
        #expect(try b.project == before)
        #expect(b.ok(["op": "add_captions", "captions": [["start": 11, "end": 12, "text": "Late"]]]).warnings.contains { $0.contains("after the picture ends") })
    }

    @Test func longCaptionsAreSharedOutEvenly() {
        let c = Captions.Cue(start: 2, end: 6, text: "one two three four five six seven")
        let s = c.split(words: 3)
        #expect(s.map(\.text) == ["one two", "three four five", "six seven"] || s.allSatisfy { $0.text.split(separator: " ").count <= 3 } && s.count == 3)
        #expect(s.first?.start == 2 && abs((s.last?.end ?? 0) - 6) < 1e-9 && zip(s, s.dropFirst()).allSatisfy { abs($0.end - $1.start) < 1e-9 })
        #expect(c.split(words: 7).count == 1 && c.split(words: 0).count == 1)
    }

    // MARK: Pauses

    @Test func quietPartsOfWhatIsOnTheTimeline() {
        var c = Comp(id: "a", name: "A", width: 100, height: 100, fps: 30)
        c.clips = []
        var k = Clip(id: "c1", kind: .video, name: "v", start: 10, duration: 8)
        // Silent from 1 to 2, from 3 to 3.3 (too short) and at the very end.
        let silent = [1.0...2.0, 3.0...3.3, 7.0...8.0]
        func cuts(_ k: Clip, padding: Double = 0.1, minimum: Double = 0.5) -> [(Double, Double)] { Structure.quiet([(clip: k, silent: silent)], padding: padding, minimum: minimum, c) }
        func same(_ a: [(Double, Double)], _ b: [(Double, Double)]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0.0 - $1.0) < 0.02 && abs($0.1 - $1.1) < 0.02 } }
        #expect(same(cuts(k), [(11.1, 11.9), (17.1, 18)]))
        // A clip that starts later in its file, twice as fast.
        k.sourceIn = 1; k.speed = 2; k.duration = 3
        #expect(same(cuts(k, padding: 0), [(10, 10.5), (13, 13)].filter { $0.0 < $0.1 }))
        k = Clip(id: "c1", kind: .video, name: "v", start: 0, duration: 8)
        k.reversed = true
        #expect(same(cuts(k), [(0, 0.9), (6.1, 6.9)]))
        // Somebody else speaks then.
        let two = Structure.quiet([(clip: Clip(id: "c1", kind: .video, name: "v", start: 0, duration: 8), silent: silent), (clip: Clip(id: "c2", kind: .audio, name: "w", start: 0, duration: 4), silent: [])], padding: 0.1, minimum: 0.5, c)
        #expect(same(two, [(7.1, 8)]))
    }

    @Test func cuttingTimeOutKeepsTheMusicWhole() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": 10])
        b.ok(["op": "add_markers", "at": [1.5, 5]])
        var p = try b.project
        let music = try #require(p.mainComp.clips.first { $0.kind == .audio }).id
        Timeline.cutOut(1, 3, keep: [music], comp: p.main, in: &p)
        #expect(p.mainComp.duration == 10 && Edits.pictureEnd(p.mainComp) == 8)
        #expect(p.mainComp.clip(music)?.duration == 10)
        #expect(Timeline.lane(0, of: p.mainComp).map { ($0.end - $0.start).tidy } == [1, 1, 2, 2, 2])
        #expect(p.mainComp.markers.map(\.t) == [3])
        // The text that lay over the first clip loses its end with it.
        #expect(p.mainComp.clip("c6")?.duration == 1)
    }

    @Test func pausesAreCutOutOfSpeech() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        b.no(["op": "remove_silence", "clip": "c9"], "no clip “c9”")
        let quiet = try Bench.colors()
        quiet.no(["op": "remove_silence"], "no clip with sound")
        quiet.no(["op": "remove_silence", "clip": "c1"], "no sound")
        // Words at 0–1, 2–3, 4–5 and 6–7.
        let v = try Bench.trip()
        v.ok(["op": "add_clip", "media": .string(Material.voice.path), "lane": -1])
        let r = v.run(["op": "remove_silence", "clip": "all", "padding": 0.1])
        #expect(r.ok && r.message.contains("Cut 4 pauses out"), "\(r.message)")
        let end = try v.comp.duration
        #expect(abs(end - 4.7) < 0.25, "\(end)")
    }

    /// −38 decibels are not silence everywhere: in a noisy room nothing is that quiet, and in a faint recording everything is.
    @Test func pausesOfOtherRecordings() {
        typealias S = Speech.Span
        let talk: [S] = [1...4, 6...9, 12...20], between: [S] = [0...1, 4...6, 9...12]
        func pick(_ usual: [S], _ talk: [S], _ own: [S] = [], line: Double = -24) -> Speech.Pauses { Speech.pick(usual, talk: talk, length: 20, minimum: 0.5) { (line, own) } }
        // It fits: that is the answer, with short pauses inside of what counts as talking.
        #expect(pick([0...0.9, 4.1...5.9, 9.2...12, 15...15.8], talk, between).silent == [0...0.9, 4.1...5.9, 9.2...12, 15...15.8])
        // Nothing is quiet, or a bit of silence at the start is all: the threshold of the recording decides, and it is said.
        for usual in [[], [0...0.6]] as [[S]] {
            let r = pick(usual, talk, [0...1.1, 4...5.9, 9...12])
            #expect(r.silent == [0...1.1, 4...5.9, 9...12] && r.note?.contains("noisy place") == true && r.note?.contains("-24 dB") == true)
        }
        // Everything is quiet, also the words.
        #expect(pick([0...20], talk, between, line: -52).note?.contains("very quietly") == true)
        // No level tells them apart.
        let r = pick([0...20], talk, [2...3.5, 7...9, 13...19])
        #expect(r.silent == between && r.note?.contains("nobody is heard") == true)
        // Somebody who talks without a pause, music, and pictures without a sound worth hearing lose nothing.
        #expect(pick([], [0...20], [3...4]).silent.isEmpty && pick([], [], [3...4]).silent.isEmpty && pick([0...20], []).silent.isEmpty && pick([0...20], []).talk == false)
        // Sounds of another kind have pauses, too.
        #expect(pick([3...9], []).silent == [3...9])
    }

    /// Voices of macOS: a clear one, one in a noisy room, one from far away; and pictures that are only quiet.
    @Test func realWords() throws {
        let u = Material.folder.appendingPathComponent("words.wav"), say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", u.path, "--file-format=WAVE", "--data-format=LEI16@48000", "We came to Rome in the summer of that year. [[slnc 1500]] The streets were empty, and it was very hot."]
        guard (try? say.run()) != nil else { return }
        say.waitUntilExit()
        guard let file = try? AVAudioFile(forReading: u), let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)), (try? file.read(into: b)) != nil, let x = b.floatChannelData?[0], b.frameLength > 96_000 else { return }
        let n = Int(b.frameLength), length = Double(n) / 48000
        var g = SystemRandomNumberGenerator()
        func made(_ name: String, _ loud: Double, noise: Double) throws -> JSON {
            let u = Material.folder.appendingPathComponent(name + ".wav")
            try Material.wav(u, seconds: length) { t in loud * Double(x[min(n - 1, Int(t * 48000))]) + noise * Double.random(in: -1...1, using: &g) }
            return .string(u.path)
        }
        for (name, loud, noise, word) in [("clear", 0.8, 0.0, "Cut 1 pause"), ("noisy", 0.6, 0.06, "noisy place"), ("faint", 0.02, 0.0, "Cut 1 pause")] {
            let v = try Bench.trip()
            v.ok(["op": "add_clip", "media": try made(name, loud, noise: noise)])
            let r = v.ok(["op": "remove_silence"]), end = try v.comp.duration
            // (With noise, the short pause at the comma counts, too: the soft end of the word before it can't be heard.)
            #expect(r.message.hasPrefix("Cut ") && r.message.contains(word) && end < length - 0.9 && end > length - 2.6, "\(name): \(r.message)")
        }
        let v = try Bench.trip()
        v.ok(["op": "add_clip", "media": try made("clear", 0.8, noise: 0)])
        v.ok(["op": "add_clip", "media": try made("hiss", 0, noise: 0.002), "after": "clear"])
        v.ok(["op": "add_clip", "media": .string(Material.song.path), "at": 0, "duration": .number(length * 2)])
        let r = v.ok(["op": "remove_silence"])
        #expect(r.message.contains("Cut 1 pause") && r.message.contains("“hiss” stayed whole: nobody talks in it"), "\(r.message)")
        // It moves along, and the music under both ends with them.
        let hiss = try #require(try v.comp.clips.last { $0.name == "hiss" }), song = try #require(try v.comp.clips.first { $0.name == "song" })
        #expect(abs(hiss.duration - length) < 0.1 && hiss.end < length * 2 - 0.9 && song.start == 0 && abs(song.end - hiss.end) < 0.05, "\(hiss.start)–\(hiss.end), song to \(song.end)")
        #expect(v.ok(["op": "remove_silence", "clip": "hiss"]).message.hasPrefix("Nothing was cut: nobody talks in "))
        #expect(v.ok(["op": "remove_silence", "clip": "hiss", "threshold": -20]).message.contains("nothing of it was cut: try -30"))
        #expect(try v.comp.clips.last { $0.name == "hiss" }.map { abs($0.duration - length) < 0.1 } == true)
    }

    // MARK: Montage

    private static let beats = (0..<48).map { Double($0) * 0.5 }
    private static let bars = (0..<12).map { Double($0) * 2 }
    /// Quiet for eight seconds, loud for eight, quiet again.
    private static let energy = Energy(levels: (0..<2400).map { (800..<1600).contains($0) ? 0.8 : 0.15 }, rate: 100)

    @Test func theMusicSaysWhereToCut() {
        let e = StructureTests.energy
        #expect(e.level(at: 2) < 0.4 && e.level(at: 12) > 0.9 && e.level(at: 20) < 0.4)
        #expect(e.sections.count == 3)
        let s = Montage.shots(grid: StructureTests.beats, bars: StructureTests.bars, from: 0, to: 24, every: nil, energy: e)
        #expect(s.first?.start == 0 && s.last?.end == 24 && zip(s, s.dropFirst()).allSatisfy { $0.end == $1.start })
        // Every cut is on a beat, and there are more of them where it is loud.
        #expect(s.dropLast().allSatisfy { ($0.end * 2).truncatingRemainder(dividingBy: 1) == 0 })
        let calm = s.filter { $0.end <= 6 }.map(\.length), loud = s.filter { $0.start >= 9 && $0.end <= 15 }.map(\.length)
        #expect((calm.min() ?? 0) >= 2 && (loud.max() ?? 9) <= 1)
        #expect(s.contains { $0.drop })
        // Every so many beats; calmer when there is little to show.
        #expect(Montage.shots(grid: StructureTests.beats, bars: StructureTests.bars, from: 2, to: 10, every: 4, energy: e).map(\.start) == [0, 2, 4, 6])
        #expect(Montage.shots(grid: StructureTests.beats, bars: StructureTests.bars, from: 0, to: 24, every: nil, energy: e, slow: 2).count < s.count)
        #expect(Montage.shots(grid: [], bars: [], from: 3, to: 9, every: nil, energy: nil).reduce(0) { $0 + $1.length } == 6)
        #expect(Montage.even(6, 3).map(\.end) == [2, 4, 6])
    }

    @Test func beatsAreMadeUsable() {
        // Too fast to cut on, too slow to feel, with holes, and not from the start.
        let fast = (0..<40).map { Double($0) * 0.3 }, slow = (0..<10).map { Double($0) }
        #expect(Montage.grid(fast, bars: [0.3]).prefix(3).map { ($0 * 10).rounded() / 10 } == [0.3, 0.9, 1.5])
        #expect(Montage.grid(slow, bars: []).prefix(3) == [0, 0.5, 1])
        let f = Montage.filled([2, 2.5, 4, 4.5], from: 0, to: 6)
        #expect(f.map { ($0 * 100).rounded() / 100 } == stride(from: 0, through: 6, by: 0.5).map { $0 })
        // The best part: starts on a bar and is loud.
        let w = Montage.window(8, of: 24, starts: StructureTests.bars, energy: StructureTests.energy)
        #expect(w >= 6 && w <= 8)
        #expect(Montage.window(24, of: 24, starts: StructureTests.bars, energy: StructureTests.energy) == 0)
        // All of the seconds that were asked for, though the best bar begins a hair too late for them.
        let late = Energy(levels: (0..<2400).map { $0 >= 1600 ? 0.8 : 0.15 }, rate: 100)
        #expect(Montage.window(8, of: 24, starts: StructureTests.bars, energy: late) == 16 && Montage.window(8, of: 23.97, starts: StructureTests.bars, energy: late) == 14)
    }

    @Test func momentsArePickedOffCutsAndNotTwice() {
        let m = [Montage.Moment(t: 3, score: 0.9, motion: 0.5), Montage.Moment(t: 8, score: 0.7, motion: 0.5)]
        let a = Montage.pick(2, in: 10, m, cuts: [], used: [], level: 0.5, spare: 0)
        #expect(a > 1.5 && a < 3)
        let b = Montage.pick(2, in: 10, m, cuts: [], used: [a...(a + 2)], level: 0.5, spare: 0)
        #expect(b > 6)
        // Never over a cut.
        let c = Montage.pick(2, in: 10, m, cuts: [2.6], used: [], level: 0.5, spare: 0)
        #expect(c >= 2.6 || c + 2 <= 2.6)
        // Longer than the file: from its start.
        #expect(Montage.pick(12, in: 10, m, cuts: [], used: [], level: 0.5, spare: 0) == 0)
    }

    @Test func aMontageFillsTheMusicWithWhatIsThere() throws {
        let b = try Bench.trip()
        b.no(["op": "cut_to_beat"], "no videos or pictures")
        b.ok(["op": "import_media", "files": .list([Material.beach.path, Material.street.path, Material.sunset.path, Material.tower.path, Material.song.path])])
        let r = b.ok(["op": "cut_to_beat", "duration": 12, "look": "Golden Reel"])
        let c = try b.comp, row = Timeline.lane(0, of: c)
        #expect(row.count >= 4 && row.first?.start == 0 && abs((row.last?.end ?? 0) - 12) < 1.2, "\(r.message)")
        #expect(zip(row, row.dropFirst()).allSatisfy { abs($0.end - $1.start) < 1e-6 })
        // Whole frames, and nothing beyond the end of a file.
        for k in row {
            #expect(abs((k.start * 30).rounded() - k.start * 30) < 1e-6)
            if let m = try b.project.item(k.media), m.kind == .video { #expect(k.sourceIn + k.sourceDuration <= m.duration + 0.05) }
        }
        let music = try #require(c.clips.first { $0.kind == .audio })
        #expect(music.start == 0 && abs(music.end - (row.last?.end ?? 0)) < 0.05 && row.allSatisfy(\.muted))
        #expect(c.clips.contains { $0.kind == .adjustment && $0.effects.first?.type == ChimeraFX.effect })
        // Upright and narrow material doesn't leave bars.
        for k in row { if Structure.hasBars(k, try b.project, c) { #expect(k.blursBars) } }
        if !r.warnings.contains(where: { $0.contains("cuts evenly") }) {
            // Found the beat: all cuts lie on it (120 a minute).
            let from = music.sourceIn
            for k in row.dropFirst() { let t = (k.start + from) * 2; #expect(abs(t - t.rounded()) < 0.12, "cut at \(k.start) in the video, \(k.start + from) in the song") }
            #expect(!c.markers.isEmpty)
        }
        #expect(b.engine.run(["op": "check", "project": "trip"], who: "x").message.contains("black") == false)
        b.no(["op": "cut_to_beat", "every": "sometimes"], "“beats” is")
        b.no(["op": "cut_to_beat", "music": "sunset.jpg"], "no sound")
        // Once more in its place, not after it.
        b.ok(["op": "cut_to_beat", "duration": 6, "beats": 4, "motion": "none", "transition": "crossfade", "replace": true])
        #expect(try b.comp.duration < 8)
        // A flash where the music gets loud, but not for somebody who wants plain cuts.
        #expect(row.contains { $0.transitionIn?.type == "flashCut" })
        b.ok(["op": "cut_to_beat", "duration": 12, "transition": "none", "replace": true])
        #expect(try Timeline.lane(0, of: b.comp).allSatisfy { $0.transitionIn == nil })
    }

    // MARK: Other shapes

    @Test func barsAreFilled() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "fit_media"])
        // Only the narrow picture on the main lane has bars.
        #expect(r.message.contains("c5 “tower”"))
        // The copy is part of the clip, so it goes along with everything that happens to it, transitions included.
        let count = try Bench.full().comp.clips.count
        #expect(try b.clip("c5").blursBars && b.clip("c5").fit == .fit && b.comp.clips.count == count && b.comp.clips.filter(\.blursBars).count == 1)
        #expect(b.ok(["op": "fit_media"]).message.contains("Nothing to do"))
        // Another softness is for the copy that is there.
        b.ok(["op": "fit_media", "blur": 30])
        #expect(try b.clip("c5").effects.map(\.type) == ["fillBars"] && b.clip("c5").effects[0].params["blur"]?.value == .number(30))
        #expect(!b.ok(["op": "check"]).message.contains("leaves the frame black"))
        // A sound doesn't “fill the frame already”.
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "as": "song", "lane": -1])
        let song = try #require(try b.comp.clips.first { $0.kind == .audio }).id
        b.no(["op": "fit_media", "clip": .string(song)], "only heard", "no picture")
        #expect(b.ok(["op": "fit_media", "clip": "c1"]).message.contains("c1 “beach” fills the frame already"))
        // Cropped it fills the frame, so the copy behind it goes, too.
        b.ok(["op": "fit_media", "clip": "c5", "style": "crop"])
        #expect(try b.clip("c5").fit == .fill && !b.comp.clips.contains(where: \.blursBars))
        #expect(b.ok(["op": "fit_media"]).message.contains("Nothing to do: all clips on the main lane fill the frame"))
        // Neither do words, nor a picture that was made smaller.
        let text = b.ok(["op": "add_text", "text": "Hello"]).clip
        b.no(["op": "fit_media", "clip": .string("\(song), \(text)")], "\(text) “Hello” is none. To make it bigger or smaller: set {\"clip\": \"\(text)\", \"set\": {\"scale\": \"<percent>\"}}")
        b.ok(["op": "set", "clip": "c1", "set": ["scale": 40, "position": "top right"]])
        let small = b.ok(["op": "fit_media", "clip": "all"]).message
        #expect(small == #"Nothing was changed: c1 “beach” was made smaller or moved, and so it doesn't fill the frame. To let it fill it: set {"clip": "c1", "set": {"position": "center", "scale": 100}}."#)
        // One on its side has to be larger for that.
        b.ok(["op": "set", "clip": "c1", "set": ["position": "center", "scale": 100, "rotation": 90]])
        let turned = b.ok(["op": "fit_media", "clip": "c1", "style": "crop"]).message
        #expect(turned == #"Nothing was changed: c1 “beach” is turned by 90°, and so it doesn't fill the frame. To let it fill it: set {"clip": "c1", "set": {"position": "center", "scale": 178}}."#)
        b.ok(.string(#"set {"clip": "c1", "set": {"position": "center", "scale": 178}}"#))
        #expect(b.ok(["op": "fit_media", "clip": "c1"]).message.contains("c1 “beach” fills the frame already"))
        b.ok(["op": "set", "clip": "c1", "set": ["position": "center", "scale": 100, "rotation": 0]])
        let every = b.ok(["op": "fit_media", "clip": "all"]), all = every.message
        #expect(all.contains("c1 “beach”") && all.contains(" fill the frame already.") && !every.all.contains(song) && !every.all.contains(text), "\(every.all)")
        // Who names them beside a picture hears that nothing was done with them.
        for named: JSON in [.string("c1, \(text)"), ["c1", "Hello"]] { #expect(b.ok(["op": "fit_media", "clip": named]).warnings == ["\(text) “Hello” is no picture, so it stayed as it was."]) }
        #expect(try Bench.trip().ok(["op": "fit_media"]).message == "Nothing to do: there is no clip on the main lane.")
    }

    /// How a picture is turned and how large it is already counts: lying down it can have the shape of the frame, and turned a little it leaves the corners empty.
    @Test func turnedAndLargePictures() throws {
        let b = try Bench.trip(width: 360, height: 640), id = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip, crop: JSON = ["op": "fit_media", "style": "crop"]
        func set(_ more: JSON) throws { b.ok(["op": "set", "clip": .string(id), "set": more]) }
        try set(["rotation": 90, "position": [20, 40]])
        let r = b.ok(crop), k = try b.clip(id)
        #expect(r.message == "\(id) “beach” fills the frame now, turned by 90° as it is, and nothing of it is cut off. \(id): its scale is 178% now (it was 100%)." && r.warnings == ["\(id) “beach” was moved for that: where it was, it left a side of the frame empty."], "\(r.all)")
        #expect(k.fit == .fit && k.prop("scale").value.point == Vec2(178, 178) && k.prop("position").value.point == .zero)
        try set(["rotation": 0, "scale": 317])
        for large in [[:], ["rotation": 90, "scale": 178]] as [JSON] {
            if large != [:] { try set(large) }
            #expect(try b.ok(["op": "fit_media", "style": "fill"]).message.hasPrefix("Nothing to do: all clips on the main lane fill the frame already.") && b.clip(id).fit == .fit, "\(large)")
        }
        // Larger than it was, but not large enough: no more of it is cut off than has to be, and what moves goes on moving.
        try set(["rotation": 0, "scale": 150])
        #expect(try b.ok(crop).message.hasSuffix(" \(id): its scale is 100% now (it was 150%).") && b.clip(id).fit == .fill && b.clip(id).prop("scale").value.point == Vec2(100, 100))
        let m = try Bench.trip(width: 360, height: 640), zoom = m.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        m.ok(["op": "animate", "clip": .string(zoom), "property": "scale", "from": 200, "to": 240])
        m.ok(crop)
        #expect(try m.clip(zoom).prop("scale").keys.map { $0.v.point.x.rounded() } == [100, 120])
        // Of the shape of the frame, and turned by a few degrees: the call fills the corners, and then there is nothing to do.
        let c = try Bench.trip(), other = c.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        func seen() -> String { c.ok(["op": "render_frame", "at": 1, "width": 64]).message }
        for (by, scale) in [(5, 116), (-2, 107), (45, 197)] {
            c.ok(["op": "set", "clip": .string(other), "set": ["rotation": .num(by), "scale": 100]])
            let say = c.ok(crop).message, call = #"set {"clip": "\#(other)", "set": {"position": "center", "scale": \#(scale)}}"#
            #expect(say == "Nothing was changed: \(other) “beach” is turned by \(by)°, and so it doesn't fill the frame. To let it fill it: \(call).", "\(say)")
            #expect(seen().contains("“beach” (video) is turned, so the corners of the frame are empty"))
            c.ok(.string(call))
            #expect(c.ok(crop).message.hasPrefix("Nothing to do: ") && seen().contains("“beach” (video) fills the frame"))
        }
    }

    // MARK: Pictures as numbers

    @Test func aGlanceTellsBrightFromDark() {
        let flat = Glance(width: 8, height: 8, luma: Array(repeating: 0.2, count: 64)), stripes = Glance(width: 8, height: 8, luma: (0..<64).map { $0 % 2 == 0 ? 0 : 1 })
        #expect(abs(flat.mean - 0.2) < 1e-6 && flat.spread < 1e-6 && flat.detail < 1e-6)
        #expect(stripes.spread > 0.49 && stripes.detail > 1 && stripes.brightest == 1)
        #expect(abs(flat.change(to: Glance(width: 8, height: 8, luma: Array(repeating: 0.5, count: 64))) - 0.3) < 1e-6 && flat.change(to: Glance(width: 2, height: 2, luma: [0, 0, 0, 0])) == 1)
        let half = Glance(width: 8, height: 8, luma: (0..<64).map { $0 % 8 < 4 ? 0.1 : 0.9 })
        #expect((half.tone(Vec2(0, 0), Vec2(0.4, 1))?.mean ?? 1) < 0.2 && (half.tone(Vec2(0.6, 0), Vec2(1, 1))?.mean ?? 0) > 0.8)
    }
}
