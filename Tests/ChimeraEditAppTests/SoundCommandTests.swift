import AppKit
@testable import ChimeraEditApp
import EditAgent
import EditCore
import EditRender
import Foundation
import Testing

/// What the menu Clip/Sound does, finding beats, and sound effects by the names of their presets.
@MainActor @Suite(.serialized)
struct SoundCommandTests {
    /// Somebody who says some words, no two of them as long, from 1 to 4 and from 7 to 10 seconds.
    private static let voice = Result {
        let words = [1.0, 1.31, 1.93, 2.2, 2.97, 3.18, 3.83, 7.05, 7.62, 7.79, 8.44, 9.21, 9.37]
        return try ModelBench.sound("Talk", 12) { t in
            guard let w = words.last(where: { $0 <= t }), t - w < 0.3 else { return 0 }
            return 0.25 * sin(2 * .pi * 300 * t) * sin(.pi * (t - w) / 0.3)
        }
    }
    /// A drum on every beat at 120 BPM and a tone under it.
    private static let song = Result { try ModelBench.sound("Song", 16) { t in
        let b = t.truncatingRemainder(dividingBy: 0.5)
        return 0.6 * exp(-b * 30) * sin(2 * .pi * 60 * b) + 0.08 * sin(2 * .pi * 440 * t)
    } }

    /// Eight seconds of picture, the voice on one lane and the song on another. (Who speaks is known, or it would be listened to.)
    private func film(_ change: (inout Project) -> Void = { _ in }) throws -> AppModel {
        let talk = try Self.voice.get(), song = try Self.song.get()
        return try ModelBench.open("Film") { p in
            p.media = [MediaItem(id: "m1", name: "Talk", kind: .audio, path: talk.path, duration: 12, hasAudio: true), MediaItem(id: "m2", name: "Song", kind: .audio, path: song.path, duration: 16, hasAudio: true)]
            p.media[0].spoken = true; p.media[1].spoken = false
            p.mainComp.clips = [.plain("a", 0, 5), .plain("b", 5, 12), .plain("talk", 0, 12, .audio, lane: -1) { $0.media = "m1" }, .plain("song", 0, 16, .audio, lane: -2) { $0.media = "m2" }]
            change(&p)
        }
    }
    private func rests(_ m: AppModel) async -> Bool { await ModelBench.until { m.helper.doing == nil && m.searching.isEmpty } }
    private func press(_ m: AppModel, _ button: String) throws { try #require(m.toast?.buttons.first { $0.title == button }, "\(m.toast?.text ?? "nothing is said")").run() }

    @Test func musicMakesRoomForAVoice() async throws {
        let m = try film()
        #expect(!m.ducks)
        m.duckUnderVoice()
        #expect(await rests(m))
        let e = try #require(m.comp.clip("song")?.effects.first)
        #expect(e.type == "ducking" && (e.params["amount"]?.value.number ?? 0) > 6 && m.comp.clip("talk")?.effects.isEmpty == true && m.ducks)
        #expect(m.toast?.text == "“SONG” gets quieter while somebody speaks." && m.done.last?.name == "Duck Under Voice")
        // Once more: it stays up. Both can be undone.
        m.duckUnderVoice()
        #expect(m.comp.clip("song")?.effects.isEmpty == true && m.done.last?.name == "Stop Ducking")
        m.undo()
        #expect(m.ducks)
        m.undo()
        #expect(!m.ducks && m.done.isEmpty)
        // With a voice selected it is still the music that goes down.
        m.select("talk")
        m.duckUnderVoice()
        #expect(await rests(m))
        #expect(m.comp.clip("song")?.effects.count == 1 && m.comp.clip("talk")?.effects.isEmpty == true)
    }

    @Test func voicesBecomeAsLoudAsOnTheWeb() async throws {
        let m = try film()
        m.matchLoudness()
        #expect(await rests(m))
        let p = try #require(m.project)
        #expect(abs((m.mixer.measure(p, comp: "main", clip: "talk").raw ?? 0) + 14) < 0.6 && m.comp.clip("song")?.props["volume"] == nil, "\(m.toast?.text ?? "")")
        #expect(m.toast?.text == "“TALK” is as loud as videos on the web now. “SONG” plays behind and stayed as it was." && m.done.last?.name == "Match Loudness")
        // The next step is offered.
        try press(m, "Duck Under Voice")
        #expect(await rests(m))
        #expect(m.ducks)
    }

    /// Two songs that meet: the cut between them gets a crossfade, which has nothing of a picture to choose.
    @Test func soundsCrossfade() throws {
        let m = try film { $0.mainComp.clips += [.plain("next", 16, 4, .audio, lane: -2) { $0.media = "m2" }] }
        m.select("song")
        m.addTransition("crossfade", at: m.transitionPlaces)
        let r = TransitionRef("next", atStart: true)
        #expect(m.comp.clip("next")?.transitionIn != nil && m.transition == r && m.isCrossfade(r))
        m.addTransition("crossfade", at: [TransitionRef("b", atStart: true)])
        #expect(!m.isCrossfade(TransitionRef("b", atStart: true)))
    }

    /// Where the volume line is drawn is where it is grabbed, also above the clip.
    @Test func theVolumeLineGoesBothWays() {
        let r = CGRect(x: 0, y: 40, width: 300, height: 36)
        for v in [0.0, 10, 50, 100, 200, 300, 400] { #expect(abs(ClipPainter.volume(atHeight: ClipPainter.height(ofVolume: v, in: r, most: 400), in: r) - v) < 1e-6) }
        #expect(r.contains(CGPoint(x: 1, y: ClipPainter.height(ofVolume: 400, in: r))) && r.contains(CGPoint(x: 1, y: ClipPainter.height(ofVolume: 0, in: r))))
    }

    @Test func musicEndsWithThePicture() throws {
        let m = try film()
        #expect(m.outlasts)
        m.endWithPicture()
        let k = try #require(m.comp.clip("song"))
        #expect(k.end == 12 && k.prop("fadeOut").value.number > 0 && m.comp.clip("talk")?.end == 12 && !m.outlasts)
        try press(m, "Undo")
        #expect(m.comp.clip("song")?.end == 16 && m.outlasts)
    }

    /// It is said how much of the talk went, not how much less music goes on after it.
    @Test func pausesGo() async throws {
        let m = try film()
        m.cutPauses()
        #expect(await rests(m))
        let end = m.comp.clips.filter { $0.id != "song" }.map(\.end).max() ?? 0
        #expect(end < 9 && m.comp.clip("song")?.start == 0 && abs((m.comp.clip("song")?.end ?? 0) - end) < 0.05)
        #expect(m.toast?.text.contains("cut out: \(shortText(12 - end)) less. “SONG” ends with the picture now.") ?? false, "\(m.toast?.text ?? ""), \(end)")
        try press(m, "Undo")
        #expect(m.comp.clip("song")?.end == 16 && m.comp.clips.count == 4 && m.done.isEmpty)
    }

    /// The talk is selected and comes first, but only the song has a beat. How it is counted can be changed afterwards.
    @Test func beatsAreFoundInTheMusic() async throws {
        let m = try film(), beats = { m.comp.markers.filter { $0.kind == .beat }.map(\.t) }
        m.select("talk")
        m.findBeats()
        #expect(await rests(m))
        #expect(abs(beats().count - 32) <= 1 && zip(beats(), beats().dropFirst()).allSatisfy { abs($1 - $0 - 0.5) < 0.04 }, "\(beats())")
        #expect(m.toast?.text.contains("120 BPM in “Song”") ?? false, "\(m.toast?.text ?? "")")
        try press(m, "Half as Many")
        #expect(await rests(m))
        #expect(abs(beats().count - 16) <= 1 && m.toast?.text.contains("60 BPM") ?? false, "\(m.toast?.text ?? "")")
        m.undo()
        #expect(abs(beats().count - 32) <= 1)
        m.undo()
        #expect(beats().isEmpty)
    }

    /// A song that only plays inside a nested clip is found from outside and from inside; a silent nested clip has the beats of the song over it.
    @Test func beatsAreFoundThroughNestedClips() async throws {
        func beats(_ m: AppModel, _ comp: ID) -> [Double] { m.project?.comp(comp)?.markers.filter { $0.kind == .beat }.map(\.t) ?? [] }
        for (songInside, from) in [(true, "main"), (true, "n"), (false, "main"), (false, "n")] {
            let m = try film { p in
                var n = Comp(id: "n", name: "Inside", fps: 30), k = Clip.plain("nested", 4, 12, .comp)
                n.clips = [.plain("x", 0, 8)]
                if songInside { n.clips.append(.plain("song", 0, 8, .audio, lane: -1) { $0.media = "m2" }) }
                k.comp = "n"
                p.mainComp.clips = songInside ? [.plain("a", 0, 4), k] : [.plain("a", 0, 4), k, .plain("song", 0, 16, .audio, lane: -1) { $0.media = "m2" }]
                p.comps.append(n)
            }
            let main = try #require(m.project?.mainComp.id), what = "the song is \(songInside ? "inside" : "outside"), found from \(from)"
            if from == "n" { m.enter("n") }
            #expect(m.music == "m2", "\(what)")
            m.findBeats()
            #expect(await rests(m))
            #expect(abs(beats(m, "n").count - 16) <= 1 && abs(beats(m, main).count - (songInside ? 16 : 32)) <= 1, "\(what): \(beats(m, "n").count) inside, \(beats(m, main).count) outside")
            // Each one inside is where it is heard outside.
            #expect(beats(m, "n").allSatisfy { t in beats(m, main).contains { abs($0 - t - 4) < 0.04 } }, "\(what)")
            m.undo()
            #expect(beats(m, "n").isEmpty && beats(m, main).isEmpty, "\(what)")
        }
    }

    /// A beat that was taken off doesn't come back when the end of the song is dragged over it and out again, in one go.
    @Test func dragsLeaveBeatsOffThatWereTakenOff() throws {
        let m = try film { p in
            p.media[1].beats = (0..<32).map { Double($0) / 2 }
            Timeline.markBeats(p.media[1].beats!, of: "m2", in: &p)
            p.mainComp.markers.removeAll { $0.t == 14 }
        }
        let before = try #require(m.project), beats = { m.comp.markers.filter { $0.kind == .beat }.map(\.t) }
        for end in [15.0, 13, 12.2, 14.3, 16] { m.drag("Trim End", "trim") { Timeline.trim("song", atStart: false, to: end, comp: before.mainComp.id, in: &$0) } }
        #expect(beats().count == 31 && !beats().contains(14), "\(beats())")
        #expect(m.comp.markers == before.mainComp.markers && m.comp.clips == before.mainComp.clips)
        m.endGesture()
        // In several goes it is the same: what is off is known by the song's own beats.
        for end in [14.2, 16] { m.edit("Trim End") { Timeline.trim("song", atStart: false, to: end, comp: before.mainComp.id, in: &$0) } }
        #expect(!beats().contains(14), "\(beats())")
    }

    /// They are listened to first, and go only where there is something to hear.
    @Test func soundEffectsAreHeardOnTheClip() throws {
        let m = try film(), s = LibraryState(m)
        m.select("a")
        s.listen()
        #expect(!m.player.playing && m.toast?.text == "Select a clip with sound first.")
        let silent = try #require(m.comp.clip("a"))
        #expect(m.addEffect("echo").isEmpty && !m.goes(.effect("echo", preset: nil), on: silent) && m.done.isEmpty)
        m.select("talk")
        m.player.seek(14)
        s.listen()
        // (It lies from 0 to 12: the playhead goes there.)
        #expect(m.player.playing && m.player.time < 1)
        s.listen()
        #expect(!m.player.playing && m.addEffect("echo").count == 1)
    }

    /// Their cards show the words as they are, in gray, and then with the effect: in every one something is different.
    @Test func soundEffectsHaveAPicture() throws {
        _ = ModelBench.home
        let painter = SoundPicture()
        func bytes(_ i: CGImage, from: Double, to: Double) throws -> [Int] {
            let d = try #require(i.dataProvider?.data as Data?), n = i.bytesPerRow
            return stride(from: Int(Double(i.width) * from) * 4, to: Int(Double(i.width) * to) * 4, by: 4).flatMap { x in (0..<i.height * 3).map { y in Int(d[y / 3 * n + x + y % 3]) } }
        }
        for def in EffectRegistry.shared.all where def.kind == .audio && def.id != "voiceIsolation" {
            let v = painter.settings(def), with = try painter.draw(def, v, width: 88, height: 50), without = try painter.draw(def, v, without: true, width: 88, height: 50)
            #expect(try bytes(with, from: 0, to: 0.27) == bytes(without, from: 0, to: 0.27), "\(def.id)")
            let a = try bytes(with, from: 0.3, to: 1), b = try bytes(without, from: 0.3, to: 1), apart = Double(zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) }) / Double(a.count)
            #expect(apart > 2.5, "\(def.id) looks like nothing: \(apart)")
        }
    }

    @Test func cutsGoToTheBeats() async throws {
        let m = try film { $0.mainComp.clips[0].duration = 4.8; $0.mainComp.clips[1].start = 4.8 }
        // The beats are found on the way.
        m.fitCuts()
        #expect(await ModelBench.until { m.done.last?.name == "Fit Cuts to Beats" })
        #expect(abs((m.comp.clip("b")?.start ?? 0) - 5) < 0.04 && m.done.map(\.name) == ["Find Beats", "Fit Cuts to Beats"] && m.toast?.buttons.map(\.title) == ["Undo"], "\(m.toast?.text ?? "")")
        m.fitCuts()
        #expect(m.toast?.text == "The cuts are on the beats already." && m.done.count == 2)
        #expect(m.comp.clip("song")?.start == 0 && m.comp.clip("talk")?.start == 0)
    }

    /// Nothing is recognized here, and macOS isn't asked: the words are made up, and so is what macOS says.
    @Test func captionsFromSpeech() async throws {
        let m = try film(), f = m.captions
        defer { CaptionsForm.pretended = nil }
        m.helper.engine.pretend("So this is the lake we found last summer and nobody else was there".split(separator: " ").enumerated().map { .init(start: 1 + Double($0) * 0.4, end: 1.35 + Double($0) * 0.4, text: String($1)) })
        CaptionsForm.pretended = .refused
        m.askForCaptions()
        #expect(m.panels.over == .captions && f.state == .refused && CaptionsSheet.button(f.state) == "Open System Settings")
        m.writeCaptions()
        #expect(m.panels.over == nil && m.helper.doing == nil && m.comp.clips.count == 4)
        // Allowed when macOS asks.
        CaptionsForm.pretended = .notAsked
        m.askForCaptions()
        CaptionsForm.pretended = .ready
        f.words = 4
        m.writeCaptions()
        #expect(await rests(m))
        let made = m.comp.clips.filter { $0.notes == "caption" }
        #expect(made.count == 4 && Set(made.map(\.id)) == m.selection && abs((made.map(\.start).min() ?? 0) - 1) < 0.05, "\(m.toast?.text ?? "") \(made.map(\.name))")
        #expect(m.done.last?.name == "Add Captions" && m.toast?.text.hasPrefix("4 captions") ?? false)
        // Written again they take the place of the first ones; one step back takes all of it back.
        m.askForCaptions()
        #expect(f.earlier == 4 && f.replaces)
        f.words = 2
        m.writeCaptions()
        #expect(await rests(m))
        #expect(m.comp.clips.filter { $0.notes == "caption" }.count == 7)
        m.undo(); m.undo()
        #expect(m.comp.clips.count == 4)
        f.words = 0
    }

    /// "bass boost" finds an equalizer, which does nothing by itself: it comes with the preset that is called so.
    @Test func whatIsSearchedForIsWhatComes() async throws {
        let m = try film()
        m.panels.library = .effects
        let s = LibraryState(m)
        func find(_ words: String, _ id: String, _ preset: String?) async {
            s.query = words
            #expect(await ModelBench.until { s.shelves.first?.cards.first.map { $0.item.name == id && s.item($0).preset == preset } ?? false }, "“\(words)”: \(s.shelves.first?.cards.first.map { "\(s.item($0))" } ?? "nothing")")
        }
        await find("bass boost", "equalizer", "bass-boost")
        await find("chipmunk", "pitch", "chipmunk")
        // Captions are called that, too. With a sound selected it is something to hear.
        await find("karaoke", "captionKaraoke", nil)
        m.select("song")
        await find("karaoke", "voiceIsolation", "without-the-voice")
        // The default can be chosen all the same, until something else is looked for.
        let c = try #require(s.shelves.first?.cards.first)
        s.use(c, preset: nil)
        #expect(s.preset(c) == nil && m.comp.clip("song")?.effects.first?.params.isEmpty == true)
        // Words both kinds of effects have.
        await find("underwater", "muffled", "underwater")
        m.select("a")
        await find("underwater", "underwater", nil)
        s.query = ""
        #expect(await ModelBench.until { !s.searching })
        #expect(s.shelves.flatMap(\.cards).allSatisfy { s.preset($0) == nil })

        // The palette goes by the same names.
        let list = m.palette
        list.open()
        m.select("song")
        list.query = "church"
        #expect(list.hits.first?.entry.title == "Reverb" && list.hits.first?.entry.detail == "Cathedral")
        list.run()
        #expect(await ModelBench.until { m.comp.clip("song")?.effects.last?.type == "reverb" })
        #expect(m.comp.clip("song")?.effects.last?.params["size"]?.value.number == 100)
        // A picture effect says what it is for.
        m.addEffect("glow")
        #expect(m.comp.clip("song")?.effects.count == 2 && m.toast?.text == "“Glow” changes pictures. Select a clip that has one.")
    }
}
