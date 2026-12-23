import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXRender

/// Loudness, music under voices, and the end of the music.
@Lane3 struct SoundOpTests {
    /// Eight seconds of a tone, so many decibels under full.
    private static func tone(_ name: String, _ level: Double, _ f: Double = 440, seconds: Double = 8) -> URL {
        let u = Material.folder.appendingPathComponent("\(name).wav")
        if !FileManager.default.fileExists(atPath: u.path) { do { try Material.wav(u, seconds: seconds) { pow(10, level / 20) * sin(2 * .pi * f * $0) } } catch { Issue.record("\(name): \(error)") } }
        return u
    }
    /// Puts a file on the timeline. `spoken`: whether somebody talks in it, as if it had been listened to.
    private func add(_ b: Bench, _ u: URL, at: Double, lane: Int, duration: Double = 8, spoken: Bool) throws -> ID {
        let id = try #require(b.ok(["op": "add_clip", "media": .string(u.path), "at": .number(at), "lane": .number(Double(lane)), "duration": .number(duration)]).clips.first)
        var p = try b.project
        let m = try #require(p.mainComp.clip(id)?.media)
        p.media[try #require(p.media.firstIndex { $0.id == m })].spoken = spoken
        try b.store.save(p)
        return id
    }
    private func level(_ b: Bench, _ id: ID) throws -> Double { try #require(b.engine.tools.mixer.measure(try b.project, comp: "main", clip: id).raw) }

    @Test func clipsBecomeEquallyLoud() throws {
        let b = try Bench.trip()
        let loud = try add(b, Self.tone("loud", -3), at: 0, lane: -1, spoken: false), soft = try add(b, Self.tone("soft", -20), at: 8, lane: -1, spoken: false)
        b.ok(["op": "animate", "clip": .string(soft), "property": "volume", "keyframes": [["time": 0, "value": 50], ["time": 1, "value": 100]]])
        let r = b.ok(["op": "match_loudness"])
        #expect(abs(try level(b, loud) + 14) < 0.3 && r.data["clips"]?.array?.count == 2 && r.warnings.isEmpty)
        // Keyframes keep their proportions.
        let v = try b.clip(soft).prop("volume").keys.map(\.v.number)
        #expect(v.count == 2 && abs(v[0] * 2 - v[1]) <= 1.01)
        #expect(abs(try level(b, soft) + 14) < 0.4)
        b.ok(["op": "match_loudness", "clip": .string(loud), "loudness": 20])
        #expect(abs(try level(b, loud) + 20) < 0.3)
        // Once more changes nothing any more.
        let before = try b.clip(loud).prop("volume").value.number
        b.ok(["op": "match_loudness", "clip": .string(loud), "loudness": -20])
        #expect(abs(try b.clip(loud).prop("volume").value.number - before) <= 1)
        let steps = try b.project.log.count, again = b.ok(["op": "match_loudness", "clip": .string(loud), "loudness": -20])
        #expect(try again.message == "Nothing to change: \(loud) “loud” is as loud as -20 LUFS already." && b.project.log.count == steps, "\(again.all)")
        let both = b.ok(["op": "match_loudness", "loudness": -20])
        #expect(both.message.hasPrefix("\(soft) “soft” is as loud as -20 LUFS now") && both.warnings == ["\(loud) “loud” was that loud already."], "\(both.all)")
        b.ok(["op": "set_expression", "clip": .string(loud), "property": "volume", "expression": "value + 10"])
        b.no(["op": "match_loudness", "clip": .string(loud)], "Nothing was changed: the volume of \(loud) “loud” follows an expression.")
    }

    /// The sound of pictures under music, and music under a voice, are as loud as somebody chose. A faint voice gets help, faint noise doesn't.
    @Test func whatPlaysBehindStaysThere() throws {
        let b = try Bench.trip()
        let voice = try add(b, Self.tone("faintvoice", -38, 300), at: 0, lane: -1, spoken: true), music = try add(b, Self.tone("music", -10), at: 0, lane: -2, spoken: false)
        let wind = try add(b, Self.tone("wind", -45, 200), at: 10, lane: -1, spoken: false)
        let r = b.ok(["op": "match_loudness"])
        #expect(r.data["left"]?.strings == [music] && r.data["lifted"]?.strings == [voice] && r.data["faint"]?.strings == [wind])
        #expect(try b.clip(voice).effects.map(\.type) == ["voiceBoost"] && b.clip(wind).props["volume"] == nil && b.clip(music).props["volume"] == nil)
        #expect(abs(try level(b, voice) + 14) < 1)
        // Asked for by itself, it gets as loud as it goes.
        let alone = b.ok(["op": "match_loudness", "clip": .string(wind)])
        #expect(try b.clip(wind).prop("volume").value.number == 400 && alone.message.contains("“wind” is louder now, but not as loud as videos on the web play (-14 LUFS)") && alone.data["short"]?.strings == [wind], "\(alone.all)")
        let most = b.ok(["op": "match_loudness", "clip": .string(wind)])
        #expect(most.message.hasPrefix("Nothing to change: \(wind) “wind” has a volume of 400 % already, which is the most, and is still ") && most.message.hasSuffix(" dB softer than videos on the web play (-14 LUFS).") && most.warnings.isEmpty, "\(most.all)")
        // Music that makes room by itself is made as loud as the voice.
        b.ok(["op": "duck_music"])
        #expect(b.ok(["op": "match_loudness"]).data["left"]?.strings == [])
    }

    /// Who was listened to and says nothing doesn't turn the music down from within a group either.
    @Test func aGroupSpeaksAsWhatIsInIt() throws {
        let b = try Bench.trip(), other = try add(b, Self.tone("crowd", -20, 500), at: 0, lane: -3, spoken: false), m = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -2, spoken: false)
        b.ok(["op": "duck_music", "clip": .string(m)])
        func over() throws -> [ID] { try Voices.over(b.clip(m), b.comp, b.project).map(\.id) }
        #expect(try over().isEmpty)
        let g = b.ok(["op": "group", "clip": .string(other)]).clip
        #expect(try over().isEmpty)
        // As long as nobody has listened to it, it may be a voice.
        var p = try b.project
        for i in p.media.indices { p.media[i].spoken = nil }
        try b.store.save(p)
        #expect(try over() == [g])
    }

    @Test func musicGoesDownAsFarAsTheVoiceNeedsIt() throws {
        for (voice, down) in [(-20.0, 24.0), (-30, 34), (-6, 10)] {
            let b = try Bench.trip()
            let v = try add(b, Self.tone("voice\(Int(-voice))", voice, 1000), at: 0, lane: -1, spoken: true), other = try add(b, Self.tone("crowd", -20, 500), at: 0, lane: -3, spoken: false)
            let m = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -2, spoken: false)
            let r = b.ok(["op": "duck_music", "clip": .string(m)]), e = try #require(try b.clip(m).effects.first)
            #expect(r.data["over"]?.strings == [v] && e.type == "ducking" && e.params["by"] == nil, "it makes room for who speaks, not for \(other)")
            #expect(abs((e.params["amount"]?.value.number ?? 0) - down) <= 1, "\(voice): \(e.params["amount"]?.value.number ?? 0)")
            // Once more with a number: still one effect.
            b.ok(["op": "duck_music", "clip": .string(m), "amount": 9, "under": .string("lane -3")])
            let again = try b.clip(m).effects
            #expect(again.count == 1 && again[0].params["amount"]?.value.number == 9 && again[0].params["by"]?.value == .text("lane -3"))
        }
        let b = try Bench.trip()
        b.no(["op": "duck_music"], "nothing can be heard")
        _ = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -2, spoken: false)
        #expect(b.ok(["op": "duck_music"]).warnings.contains { $0.contains("Nobody speaks") })
    }

    @Test func musicEndsWithThePicture() throws {
        let b = try Bench.colors()
        let id = try add(b, Material.song, at: 1, lane: -1, duration: 20, spoken: false)
        let fix = try #require(b.ok(["op": "check"]).data["items"]?.array?.compactMap { $0["fix"] }.first { $0["clip"]?.text == id })
        #expect(fix["op"] == "set", "models with the small set of tools have no end_with_picture: \(fix)")
        b.ok(fix)
        let k = try b.clip(id)
        #expect(abs(k.end - 10) < 1e-6 && k.prop("fadeOut").value.number == 2 && k.sourceIn == 0)
        #expect(b.ok(["op": "end_with_picture"]).message.hasSuffix("which ends at 0:10.00."))
        // It ends in time, but breaks off: that is told with the call for it.
        b.ok(["op": "set", "clip": .string(id), "fadeOut": 0])
        #expect(b.ok(["op": "fade_out_music"]).message.contains(#"ends there without a fade. To let it fade out: set {"clip": "\#(id)", "set": {"fadeOut": 2}}."#))
        b.ok(["op": "fade_out_music", "clip": .string(id)])
        #expect(try b.clip(id).prop("fadeOut").value.number == 1)
        #expect(!b.ok(["op": "check"]).message.contains("black at the end"))
    }

    /// Too loud, too soft, words that get lost: each with a command that puts it right.
    @Test func checkListens() throws {
        let b = try Bench.trip()
        let id = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -1, spoken: false)
        b.ok(["op": "set", "clip": .string(id), "volume": 400])
        func fix(_ words: String) throws -> JSON { let i = b.ok(["op": "check"]).data["items"]?.array ?? []; return try #require(i.first { $0["text"]?.text?.contains(words) ?? false }?["fix"], "\(words): \(i.map { $0["text"]?.text ?? "" })") }
        b.ok(try fix("pressed flat"))
        #expect(abs(try level(b, id) + 14) < 0.5)
        b.ok(["op": "set", "clip": .string(id), "volume": 10])
        // Soft may be how it was wanted: that is only a hint.
        #expect(b.ok(["op": "check"]).data["items"]?.array?.first { $0["text"]?.text?.contains("The sound is soft") ?? false }.map { $0["fix"] == nil } == true)
        b.ok(["op": "match_loudness"])
        #expect(abs(try level(b, id) + 14) < 0.5)
        let voice = try add(b, Self.tone("voice20", -20, 1000), at: 0, lane: -2, spoken: true)
        // On solo it is all that is heard.
        for on in [true, false] { b.ok(["op": "set", "clip": .string(voice), "solo": .bool(on)]); #expect(b.ok(["op": "check"]).message.contains("words get lost") == !on) }
        b.ok(try fix("words get lost"))
        #expect(try b.clip(id).effects.map(\.type) == ["ducking"] && !(b.ok(["op": "check"]).message.contains("lost")))
    }

    /// On sound, words mean something to hear, and names of presets are those presets.
    @Test func soundEffectsByTheNamesPeopleUse() throws {
        let b = try Bench.trip(), id = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -1, spoken: false), film = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clips[0]
        for (word, type, preset) in [("chipmunk", "pitch", "Chipmunk"), ("Underwater", "muffled", "Underwater"), ("deep voice", "pitch", "Deep"), ("remove noise", "voiceIsolation", nil), ("bass boost", "equalizer", "Bass Boost"), ("slowed + reverb", "reverb", "Slowed + Reverb"), ("walkie talkie", "telephone", "Walkie-Talkie"), ("echo", "echo", nil)] {
            let r = b.ok(["op": "add_effect", "clip": .string(id), "effect": .string(word)]), e = try #require(try b.clip(id).effects.last), d = try #require(EffectRegistry.shared[type])
            #expect(e.type == type, "\(word): \(r.message)")
            guard let preset else { continue }
            let want = try #require(d.presets.first { $0.name == preset }).values.filter { d.param($0.key)?.def != $0.value }
            #expect(r.message.contains("“\(preset)”") && e.params.mapValues(\.value) == want, "\(word)")
        }
        // On a picture the same word is something to see; what only sounds have is found there as well.
        for (word, type) in [("Underwater", "underwater"), ("remove noise", "reduceNoise"), ("bass boost", "equalizer")] {
            b.ok(["op": "add_effect", "clip": .string(film), "effect": .string(word)])
            #expect(try b.clip(film).effects.last?.type == type, "\(word)")
        }
    }

    /// “Noise reduction” is said of a picture and of a voice: one of them is cleaned, and the way to the other is told where there is something to hear.
    @Test func noiseIsSeenOrHeard() throws {
        let b = try Bench.trip(), film = b.ok(["op": "add_clip", "media": .string(Material.talk.path)]).clips[0]
        let way = "It cleans the picture. For noise behind a voice: add_effect {\"project\": \"trip\", \"clip\": \"\(film)\", \"effect\": \"voiceIsolation\"}."
        for w in ["noise reduction", "remove noise", "denoise"] {
            #expect(b.ok(["op": "add_effect", "clip": .string(film), "effect": .string(w)]).warnings == [way], "\(w)")
            b.ok(["op": "undo"])
        }
        for w in ["reduceNoise", "remove grain"] { #expect(b.ok(["op": "add_effect", "clip": .string(film), "effect": .string(w)]).warnings.isEmpty, "\(w)"); b.ok(["op": "undo"]) }
        #expect(b.ok(["op": "style", "clip": .string(film), "style": "denoise"]).warnings == [way])
        b.ok(["op": "undo"]); b.ok(["op": "set", "clip": .string(film), "muted": true])
        #expect(b.ok(["op": "add_effect", "clip": .string(film), "effect": "denoise"]).warnings.isEmpty)
        #expect(b.ok(["op": "add_clip", "media": .string(Material.talk.path), "effect": "denoise"]).warnings.contains { $0.hasPrefix("It cleans the picture.") })
    }

    /// "louder" and "slower" are said of a clip. Of a song "slowed" is a sound of its own, and "nightcore" is higher, not deeper.
    @Test func whatIsSaidOfAClip() throws {
        let b = try Bench.trip(), song = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -1, spoken: false), film = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clips[0]
        b.ok(["op": "set", "clip": .string(song), "volume": 40])
        for (clip, word, name, value) in [(song, "louder", "volume", 60.0), (song, "quieter", "volume", 20), (film, "slowed", "speed", 0.5), (film, "faster", "speed", 2), (song, "sped up", "speed", 1.25), (film, "bigger", "scale", 120)] {
            b.no(["op": "add_effect", "clip": .string(clip), "effect": .string(word)], "no effect", "\"\(name)\": \(JSON.number(value).string())")
        }
        #expect(try b.clip(song).effects.isEmpty && b.clip(film).effects.isEmpty)
        b.ok(["op": "add_effect", "clip": .string(song), "effect": "slowed"])
        #expect(try b.clip(song).effects.last?.params["drop"]?.value.number == 3)
        let r = b.ok(["op": "add_effect", "clip": .string(song), "effect": "nightcore"])
        #expect(try b.clip(song).effects.last?.params["semitones"]?.value.number == 4 && r.warnings.contains { $0.contains(#""speed": 1.25"#) }, "\(r.warnings)")
        // A voice is lifted.
        let voice = try add(b, Self.tone("voice", -30, 300), at: 0, lane: -2, spoken: true)
        b.ok(["op": "add_effect", "clip": .string(voice), "effect": "louder"])
        #expect(try b.clip(voice).effects.map(\.type) == ["voiceBoost"])
    }

    // MARK: How much, and for whom

    /// “volume” is percent, here as everywhere: 50 was read as -50 LUFS, and the music was gone.
    /// Longer than its clip a fade would never come to its end.
    @Test func aFadeIsNoLongerThanItsClip() throws {
        let b = try Bench.colors(), song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": 6]).clip
        for (n, way) in [("fadeIn", "in"), ("fadeOut", "out")] {
            let r = b.ok(["op": "set", "clip": .string(song), "set": [n: 100]])
            #expect(try b.clip(song).prop(n).value.number == 6 && r.message.contains("\(n) 0 s → 6 s") && r.warnings == ["\(song) is only 6 s long, so its sound fades \(way) over all of it."], "\(r.all)")
        }
    }

    @Test func volumeIsNoLoudness() throws {
        let b = try Bench.trip(), song = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -1, spoken: false), clip = JSON.string(song)
        let r = b.ok(["op": "match_loudness", "clip": clip, "volume": 50])
        #expect(try b.clip(song).prop("volume").value.number == 50 && r.warnings.contains { $0.contains("how loud a clip is") })
        b.no(["op": "match_loudness", "volume": 50], #""set": {"volume": 50}"#)
        #expect(b.ok(["op": "match_loudness", "clip": clip, "volume": -20]).message.contains("-20 LUFS"))
    }

    /// 30 % is not 30 decibels, which is silence. It can mean two things, and neither is guessed.
    @Test func decibelsAreNoPercent() throws {
        let b = try Bench.trip(), song = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -1, spoken: false), clip = JSON.string(song)
        for amount: JSON in ["30%", 0.3] { b.no(["op": "duck_music", "clip": clip, "amount": amount], "Down to 30%", #""amount": 10}"#, #""amount": 3}"#) }
        #expect(try b.clip(song).effects.isEmpty)
        for amount: JSON in [12, -12, "12 dB", "-12dB"] {
            b.ok(["op": "duck_music", "clip": clip, "amount": amount])
            #expect(try b.clip(song).effects.last?.params["amount"]?.value.number == 12, "\(amount.string())")
        }
        // Quieter than it is, not half as loud as in its file.
        b.ok(["op": "set", "clip": clip, "volume": 20])
        #expect(b.ok(["op": "duck_music", "clip": clip]).warnings.contains { $0.contains(#""volume": 10}"#) })
        // Of two songs both are told about, and both get quieter with the call that says so.
        let more = try add(b, Self.tone("rain", -10, 700), at: 0, lane: -2, spoken: false)
        #expect(!b.ok(["op": "duck_music"]).all.contains("quieter all the time"))
        b.ok(["op": "set", "clip": .string(more), "volume": 20])
        let both = b.ok(["op": "duck_music"])
        #expect(both.message.contains("2 clips go down by 14 dB while somebody speaks") && both.warnings.contains { $0.hasSuffix("Until then they are as loud as before. To make them quieter all the time: set {\"clip\": \"\(song), \(more)\", \"set\": {\"volume\": 10}}.") }, "\(both.all)")
    }

    /// Who the others make room for doesn't make room itself, and whoever they made room for before is named.
    @Test func whoMakesRoomForWhom() throws {
        let b = try Bench.trip(), song = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -1, spoken: false)
        b.no(["op": "duck_music", "clip": "c99"], "no clip “c99”")
        let voice = try add(b, Self.tone("voice", -20, 300), at: 0, lane: -2, spoken: true), r = b.ok(["op": "duck_music", "clip": "all"])
        #expect(try b.clip(voice).effects.isEmpty && b.clip(song).effects.map(\.type) == ["ducking"] && r.warnings.contains { $0.contains("stayed as loud as before") }, "\(r.message) \(r.warnings)")
        let other = try add(b, Self.tone("wind", -20, 500), at: 0, lane: -3, spoken: false), s = b.ok(["op": "duck_music", "clip": .string(song), "under": .string(other)])
        #expect(s.warnings.contains { $0.contains("no longer makes room for a voice") && $0.contains("\"under\": \"voice, \(other)\"") }, "\(s.warnings)")
        let both = b.ok(["op": "duck_music", "clip": .string(song), "under": .string("voice, \(other)")])
        #expect(!both.warnings.contains { $0.contains("no longer") } && both.message.contains(voice) && both.message.contains(other), "\(both.message) \(both.warnings)")
        // The voice alone is meant when it is named alone.
        b.ok(["op": "duck_music", "clip": .string(voice), "under": .string(other)])
        #expect(try b.clip(voice).effects.map(\.type) == ["ducking"])
    }

    /// A sound that is named alone is what is to be heard: other music makes room for it, whatever is in its file. The only music there is goes down itself.
    @Test func whoIsNamedIsHeard() throws {
        let b = try Bench.trip(), song = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -1, spoken: false), wind = try add(b, Self.tone("wind", -20, 500), at: 2, lane: -2, spoken: false), file = try #require(b.clip(wind).media)
        for (word, name) in [("voice", wind), ("under", "wind"), ("under", "lane -2"), ("under", file)] {
            let r = b.ok(["op": "duck_music", .init(stringLiteral: word): .string(name)])
            #expect(try r.data["over"]?.strings == [wind] && b.clip(wind).effects.isEmpty && b.clip(song).effects.map(\.type) == ["ducking"], "\(word) \(name): \(r.all)")
            #expect(r.warnings.contains { $0.hasPrefix("\(wind) “wind” is who the others make room for, so it stayed as loud as before.") && $0.contains("If it is to go down instead: undo, then duck_music {\"project\": \"trip\", \"clip\": \"\(wind)\"}.") == (word == "under") }, "\(r.all)")
            b.ok(["op": "undo"])
        }
        b.ok(["op": "delete_clips", "clip": .string(wind)])
        #expect(try b.ok(["op": "duck_music", "voice": .string(song)]).all.contains("the music itself") && b.clip(song).effects[0].params["by"] == nil)
    }

    /// Two videos are no voices.
    @Test func thereIsNoMusic() throws {
        let b = try Bench.trip()
        b.no(["op": "duck_music"], "nothing can be heard")
        let film = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clips[0]
        b.no(["op": "duck_music"], "no music on the timeline yet", film)
    }

    /// Bars are counted like beats, whether they are marked yet or not.
    @Test func cutsOnBars() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_solid", "color": "teal", "duration": 24, "at": 0, "lane": 1, "name": "Wall"])
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "at": 0])
        b.ok(["op": "split_clip", "clip": "Wall", "at": "bars"])
        let cuts = try b.comp.clips.filter { $0.name == "Wall" }.map(\.start).sorted()
        #expect(cuts.count > 9 && zip(cuts.dropFirst(2), cuts.dropFirst()).allSatisfy { abs($0 - $1 - 2) < 0.05 }, "\(cuts)")
        let k = b.ok(["op": "add_text", "text": "Hey", "at": "bar 3", "duration": 1]).clip
        #expect(try cuts.contains { abs($0 - (try b.clip(k).start)) < 1e-6 })
    }

    /// A reverb can only make a song deeper. That "slowed" also means slower is said once, with the speed that fits.
    @Test func slowedMeansSlowerToo() throws {
        let b = try Bench.trip(), id = try add(b, Self.tone("tune", -10, 1000), at: 0, lane: -1, spoken: false), r = b.ok(["op": "add_effect", "clip": .string(id), "effect": "slowed + reverb"])
        #expect(try Timeline.slowedSpeed(b.clip(id)) == 0.84 && r.warnings.contains { $0.contains("\"speed\": 0.84") }, "\(r.warnings)")
        b.ok(["op": "set", "clip": .string(id), "speed": 0.84])
        #expect(try Timeline.slowedSpeed(b.clip(id)) == nil)
        b.ok(["op": "set", "clip": .string(id), "speed": 1])
        b.ok(["op": "set_effect", "clip": .string(id), "effect": "reverb", "settings": ["drop": 0]])
        #expect(try Timeline.slowedSpeed(b.clip(id)) == nil)
    }

    /// Pictures and titles over a voice begin with the same words as before and aren't cut to pieces. What was filmed with it is cut with it.
    @Test func picturesStayWholeWherePausesGo() throws {
        // Words at 0–1, 2–3, 4–5 and 6–7.
        let b = try Bench.colors(), id = try add(b, Material.voice, at: 0, lane: -1, spoken: true)
        // Of this one a quarter of a second would be left: a flash.
        let flash = b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "at": 1, "lane": 3, "duration": 1]).clip
        let main = try Timeline.lane(0, of: b.comp), r = b.ok(["op": "remove_silence", "padding": 0.1])
        #expect(try b.comp.clip(flash) == nil && r.message.contains("went with it"))
        let now = try Timeline.lane(0, of: b.comp), voice = try Timeline.lane(-1, of: b.comp)
        #expect(r.message.contains("Cut 4 pauses") && r.message.contains("in one piece"), "\(r.message)")
        #expect(voice.count == 4 && now.map(\.id) == Array(main.map(\.id).prefix(now.count)), "\(now.map(\.id)) \(main.map(\.id))")
        // Each begins where its word is now, right after the one before it.
        #expect(zip(now, now.dropFirst()).allSatisfy { abs($0.end - $1.start) < 0.001 } && now.allSatisfy { k in main.first { $0.id == k.id }?.sourceIn == k.sourceIn })
        let text = try b.comp.clips.filter { $0.kind == .text }
        #expect(try text.count == 1 && text[0].start == 0 && text[0].duration < 1.4 && b.clip(id).start == 0, "\(text.map(\.duration))")
        // Somebody speaks in this video, too: a camera that ran along.
        let v = try Bench.trip(), film = try add(v, Material.beach, at: 0, lane: 0, duration: 3, spoken: true)
        v.ok(["op": "set", "clip": .string(film), "muted": true])
        _ = try add(v, Material.voice, at: 0, lane: -1, spoken: true)
        v.ok(["op": "remove_silence", "padding": 0.1])
        #expect(try Timeline.lane(0, of: v.comp).count == 2)
    }

    /// The sound of a picture is no music that goes on under the cuts: it stays in step with it. What is listened to can't stay whole.
    @Test func soundGoesWithItsPictureWherePausesGo() throws {
        let b = try Bench.trip(), film = try add(b, Material.beach, at: 0, lane: 0, duration: 6, spoken: false), sound = b.ok(["op": "detach_audio", "clip": .string(film)]).clip
        let voice = try add(b, Material.voice, at: 0, lane: -3, spoken: true)
        func both() throws -> [Clip] { [try b.clip(film), try b.clip(sound)] }
        b.ok(["op": "remove_silence", "padding": 0.1])
        let now = try both()
        #expect(now.allSatisfy { $0.start == 0 && $0.sourceIn == 0 && $0.duration < 5 } && now[0].duration == now[1].duration, "\(now.map(\.duration))")
        b.ok(["op": "undo"])
        let r = b.ok(["op": "remove_silence", "padding": 0.1, "keep": "audio"])
        #expect(try both().map(\.duration) == [6, 6] && b.clip(voice).duration < 2 && r.message.contains("“keep” was read without \(voice) “voice”, which belongs to what is listened to."), "\(r.message)")
    }

    /// Two songs one after the other go on under the cuts, and the second begins earlier with the pictures there: both play at once then.
    @Test func twoSongsUnderTheTalk() throws {
        // Words at 0–1, 2–3 and so on.
        let b = try Bench.trip(), talk = [0.0, 12].map { t in b.ok(["op": "add_clip", "media": .string(Material.talk.path), "at": .number(t)]).clip }
        let song = try add(b, Material.song, at: 0, lane: -1, duration: 12, spoken: false), next = try add(b, Material.song, at: 12, lane: -1, duration: 12, spoken: false)
        let r = b.ok(["op": "remove_silence", "clip": .string(talk.joined(separator: ", ")), "padding": 0.1]), (one, two) = try (b.clip(song), b.clip(next))
        #expect(two.start < one.end - 1 && r.warnings.contains { $0.hasPrefix("\(song) “song” and \(next) “song” play at the same time now, from \(Show.time(two.start)) to \(Show.time(min(one.end, two.end))).") }, "\(one.start)–\(one.end), \(two.start)–\(two.end): \(r.all)")
    }

    /// Where two clips still meet they keep the transition between them, and the first and the last picture keep how they begin and end.
    @Test func transitionsStayWherePausesGo() throws {
        // Words at 0–1, 2–3 and so on: each begins and ends with a pause.
        let b = try Bench.trip(), talk = JSON.string(Material.talk.path), one = b.ok(["op": "add_clip", "media": talk, "in": 1, "out": 6]).clip, two = b.ok(["op": "add_clip", "media": talk, "in": 5, "out": 10]).clip
        for (clip, name, at) in [(one, "fade to black", "start"), (two, "crossfade", "start"), (two, "fade to black", "end")] { b.ok(["op": "add_transition", "clip": .string(clip), "transition": .string(name), "at": .string(at), "duration": 0.4]) }
        let was = try Timeline.transitions(b.comp).sorted { $0.start < $1.start }.map(\.transition)
        func rest() throws -> [Transition] { try Timeline.transitions(b.comp).sorted { $0.start < $1.start }.map(\.transition) }
        for call: JSON in [["op": "remove_silence", "clip": .string("\(one), \(two)")], ["op": "remove_silence", "clip": .string(two)], ["op": "delete_range", "from": 0, "to": 1], ["op": "delete_range", "from": 9, "to": 10], ["op": "delete_range", "from": 4, "to": 6]] {
            let r = b.ok(call), c = try b.comp, cut = try #require(Timeline.transitions(c).first { $0.transition.type == "crossfade" })
            #expect(try rest() == was && cut.to == two && c.duration < 9.5, "\(call.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "remove_silence", "clip": .string(two)]).message.contains(": the timeline went from 0:10.00 to 0:0"))
        b.ok(["op": "undo"])
        // In a group it is the inside of that.
        b.ok(["op": "group", "clip": .string(two), "name": "Talk"])
        #expect(b.ok(["op": "remove_silence", "clip": .string(two)]).message.contains(": “Talk” went from 0:05.00 to 0:0"))
    }

    /// A clip that is a pause from its start to its end has none in it. Beside others it goes with their pauses, and that is said.
    @Test func aClipThatIsOnePause() throws {
        // Words at 0–1, 2–3 and so on.
        let b = try Bench.trip(), quiet = b.ok(["op": "add_clip", "media": .string(Material.talk.path), "in": 1.1, "duration": 0.8]).clip, before = try b.comp
        #expect(b.ok(["op": "remove_silence", "clip": .string(quiet), "threshold": -40]).message == "Nothing was cut: all of \(quiet) “talk” is below -40 dB. Try “threshold” -50, or leave it out.")
        #expect(b.ok(["op": "remove_silence", "clip": .string(quiet)]).message.hasPrefix("Nothing was cut: \(quiet) “talk” is a pause from start to end. To take it out of the video: delete_clips {"))
        #expect(try b.comp == before)
        let words = b.ok(["op": "add_clip", "media": .string(Material.talk.path), "in": 2, "duration": 2]).clip, r = b.ok(["op": "remove_silence", "clip": "all"])
        #expect(try b.comp.clip(quiet) == nil && b.comp.clip(words) != nil && r.message.contains("\(quiet) “talk” was a pause from start to end, so it is gone."), "\(r.message)")
    }

    /// Nobody pauses: nothing is cut, and the music that goes on after the last picture keeps its length.
    @Test func withoutPausesNothingChanges() throws {
        let b = try Bench.colors()
        _ = try add(b, Self.tone("lead", -20), at: 0, lane: -1, spoken: true)
        let song = try add(b, Material.song, at: 0, lane: -2, duration: 20, spoken: false), before = try b.comp
        #expect(b.ok(["op": "remove_silence"]).message.hasPrefix("No pause of"))
        #expect(try b.comp == before && b.clip(song).duration == 20)
    }

    /// The words of the song under a voice aren't what somebody wants to read. Where nobody speaks they are.
    @Test func captionsAreWhatIsSaid() throws {
        let b = try Bench.colors(), id = try add(b, Self.tone("lead", -20), at: 1, lane: -1, spoken: true), song = try add(b, Self.tone("chorus", -20), at: 0, lane: -2, spoken: false)
        b.engine.pretend([.init(start: 0.5, end: 0.9, text: "Hello"), .init(start: 1, end: 1.4, text: "there")])
        func starts() throws -> [Double] { try b.comp.clips.filter { $0.notes == "caption" }.map(\.start) }
        b.ok(["op": "add_captions"])
        #expect(try starts() == [1.5])
        b.ok(["op": "add_captions", "replace": true, "clip": .string(song)])
        #expect(try starts() == [0.5])
        b.ok(["op": "remove_clip", "clip": .string(id)])
        b.ok(["op": "add_captions", "replace": true])
        #expect(try starts() == [0.5])
    }

    /// A group and a clip with a speed ramp are heard, only not listened to from outside: the call that works is said, and that it isn't silent.
    @Test func whoTalksInAGroup() throws {
        // Words at 0–1, 2–3 and so on. What lies beside it is only noise.
        let b = try Bench.trip(), noise = try add(b, Material.beach, at: 0, lane: 0, duration: 6, spoken: false), voice = try add(b, Material.voice, at: 0, lane: -1, spoken: true), group = b.ok(["op": "group", "clip": .string(voice), "name": "Talk"]).clip
        b.engine.pretend([.init(start: 0.5, end: 0.9, text: "Hello")])
        for op in ["remove_silence", "add_captions"] {
            let call = #"\#(op) {"project": "trip", "clip": "\#(voice)"}"#
            b.no(["op": .string(op)], "Somebody talks inside the group \(group) “Talk”.", call)
            b.no(["op": .string(op), "clip": .string(group)], "\(group) “Talk” is a group.", call)
        }
        // Beside others that can be listened to it isn't passed over in silence.
        let both = b.ok(["op": "add_captions", "clip": .list([noise, group])])
        #expect(both.clips.count == 1 && both.warnings.contains { $0.hasPrefix("\(group) “Talk” is a group.") }, "\(both.all)")
        // The calls work: inside the group, where the times are its own.
        b.ok(["op": "add_captions", "project": "trip", "clip": .string(voice)])
        #expect(b.ok(["op": "remove_silence", "project": "trip", "clip": .string(voice)]).message.hasPrefix("Cut 4 pauses out"))
        #expect(try b.project.comps.first { $0.id != "main" }?.clips.filter { $0.notes == "caption" }.map(\.start) == [0.5] && b.clip(noise).duration == 6)
        // Music in a group: nobody talks.
        let m = try Bench.trip(), song = try add(m, Material.song, at: 0, lane: -1, spoken: false)
        m.ok(["op": "group", "clip": .string(song), "name": "Music"])
        #expect(m.ok(["op": "remove_silence"]).message == "Nothing was cut: nobody talks in this video.")
        m.no(["op": "add_captions"], "Nobody talks in this video")
        // Where the speed changes no pause can be cut, but before that.
        let v = try Bench.trip(), film = try add(v, Material.talk, at: 0, lane: 0, spoken: true)
        v.ok(["op": "speed_ramp", "clip": .string(film), "points": [["at": 0, "speed": 1], ["at": 3, "speed": 2]]])
        for j in [["op": "remove_silence"], ["op": "remove_silence", "clip": .string(film)], ["op": "add_captions"]] as [JSON] { v.no(j, "\(film) “talk” has a speed ramp.", #"set {"project": "trip", "clip": "\#(film)", "set": {"speed": 1}}"#, "That takes the ramp away.") }
        let deep = v.ok(["op": "group", "clip": .string(film), "name": "Film"]).clip
        for j in [["op": "remove_silence"], ["op": "remove_silence", "clip": .string(deep)], ["op": "add_captions"]] as [JSON] { v.no(j, "\(film) “talk” in the group \(deep) “Film” has a speed ramp.", #"set {"project": "trip", "clip": "\#(film)", "set": {"speed": 1}}, then "#, #" {"project": "trip", "clip": "\#(film)"}. That takes the ramp away."#) }
        v.ok(["op": "ungroup", "clip": .string(deep)])
        // Beside somebody else who talks it is only told that nothing was done to them.
        _ = try add(v, Material.voice, at: 20, lane: -1, spoken: true)
        let inside = try add(v, Material.voice, at: 30, lane: -1, spoken: true), talk = v.ok(["op": "group", "clip": .string(inside), "name": "Talk"]).clip
        #expect(v.ok(["op": "remove_silence"]).warnings.contains { $0 == #"Somebody talks inside the group \#(talk) “Talk”. To cut the pauses in it: remove_silence {"project": "trip", "clip": "\#(inside)"}."# })
        v.ok(["op": "ungroup", "clip": .string(talk)])
        #expect(v.ok(["op": "remove_silence", "clip": "all"]).warnings.contains("\(film) “talk” has a speed ramp, so it was left out."))
        v.ok(["op": "set", "clip": .string(film), "set": ["speed": 1]])
        #expect(v.ok(["op": "remove_silence"]).message.hasPrefix("Cut "))
    }

    /// The beats are found on the way, and stay with the song.
    @Test func cutsMoveToTheBeats() throws {
        let b = try Bench.trip()
        for d in [1.3, 0.9, 2.2, 1.6] { b.ok(["op": "add_solid", "color": "red", "duration": .number(d)]) }
        b.no(["op": "fit_cuts_to_beats"], "no music with a clear beat")
        let song = try add(b, Material.song, at: 0.8, lane: -1, duration: 12, spoken: false), was = try Timeline.lane(0, of: b.comp).map(\.end)
        let r = b.ok(["op": "fit_cuts_to_beats"]), now = try Timeline.lane(0, of: b.comp).map(\.end), beats = try b.comp.markers.filter { $0.kind == .beat }.map(\.t)
        #expect(beats.count > 20 && r.message.contains("cuts moved to the nearest beat of “song” (120 BPM)"), "\(r.message)")
        #expect(zip(was, now).allSatisfy { old, new in abs(old - new) < 0.27 && beats.contains { abs($0 - new) < 0.02 } }, "\(was) \(now)")
        #expect(try b.clip(song).start.tidy == 0.8)
        #expect(b.ok(["op": "fit_cuts_to_beats"]).message.hasPrefix("No cut had to move."))
        b.ok(["op": "group", "clip": "lane 0", "name": "One"])
        let inside = b.ok(["op": "fit_cuts_to_beats", "comp": "One"]).message
        #expect(inside.contains(" “One” is 0:0") && !inside.contains("The timeline"), "\(inside)")
    }

    /// Beats show wherever the song plays, also inside groups, and new ones take the place of old ones.
    @Test func beatsAreMarkedOnceAndEverywhere() throws {
        let b = try Bench.colors(), id = try add(b, Material.song, at: 0, lane: -1, duration: 10, spoken: false)
        b.ok(["op": "add_markers", "at": 3.1, "name": "Mine"])
        b.ok(["op": "analyze_media", "media": "song", "markers": true])
        func beats() throws -> [Double] { try b.comp.markers.filter { $0.kind == .beat }.map(\.t) }
        let first = try beats()
        #expect(first.count == 20 && zip(first, first.dropFirst()).allSatisfy { abs($1 - $0 - 0.5) < 0.04 })
        b.ok(["op": "analyze_media", "media": "song", "markers": true, "bpm": 60])
        #expect(try beats().count == 10 && b.comp.markers.contains { $0.name == "Mine" })
        // Half as fast in a group: the beats are twice as far apart outside, and as they were inside.
        b.ok(["op": "group_clips", "clips": .array([.string(id)])])
        let group = try #require(try b.comp.clips.first { $0.kind == .comp })
        b.ok(["op": "set", "clip": .string(group.id), "speed": 50])
        b.ok(["op": "analyze_media", "media": "song", "markers": true, "bpm": 120])
        let out = try beats(), inside = try #require(try b.project.comp(group.comp)).markers.filter { $0.kind == .beat }.map(\.t)
        #expect(inside.count == 20 && out.count >= 19 && zip(out, out.dropFirst()).allSatisfy { abs($1 - $0 - 1) < 0.04 }, "\(out)")
    }

    /// The sound that is taken off a video keeps what was done to it.
    @Test func detachedSoundTakesItsEffectsAlong() throws {
        let b = try Bench.trip(), film = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clips[0]
        for e in ["glow", "echo"] { b.ok(["op": "add_effect", "clip": .string(film), "effect": .string(e)]) }
        b.ok(["op": "set", "clip": .string(film), "volume": 40])
        let id = b.ok(["op": "detach_audio", "clip": .string(film)]).clips.last ?? ""
        #expect(try b.clip(id).effects.map(\.type) == ["echo"] && b.clip(id).prop("volume").value.number == 40)
        #expect(try b.clip(film).effects.map(\.type) == ["glow"] && b.clip(film).muted)
    }
}
