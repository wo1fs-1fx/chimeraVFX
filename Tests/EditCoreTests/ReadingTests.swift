@testable import EditCore
import Foundation
import Testing

/// Project files as the app writes them, and as people and agents write them by hand.
@Suite struct ReadingTests {
    /// What came out, and what was said about it.
    func read<T: Decodable>(_ type: T.Type, _ j: String) throws -> (T, [String]) {
        let d = JSONDecoder(), n = ReadingNotes()
        d.userInfo[ReadingNotes.key] = n
        return (try d.decode(type, from: Data(j.utf8)), n.lines)
    }
    func again(_ c: Comp) throws -> Comp { try JSONDecoder().decode(Comp.self, from: JSONEncoder().encode(c)) }

    // MARK: Times

    @Test func everyFrameIsTheSameAfterSaving() throws {
        for fps in [23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60, 119.88, 240] {
            for lengths in [[100, 100, 100], [50, 60, 30], [1, 2, 1, 7, 11, 13]] {
                var c = Comp(id: "main", name: "Main", fps: fps), n = 0
                for (i, l) in lengths.enumerated() { c.clips.append(Clip(id: "c\(i)", kind: .solid, start: c.rate.time(ofFrame: n), duration: c.rate.time(ofFrame: l))); n += l }
                let d = try again(c)
                for f in 0..<n {
                    let t = c.rate.time(ofFrame: f), a = c.clips.filter { $0.contains(t) }.map(\.id)
                    #expect(a.count == 1 && d.clips.filter { $0.contains(t) }.map(\.id) == a, "frame \(f) at \(fps)")
                }
            }
        }
    }

    @Test func holdKeysSwitchOnTheirFrame() throws {
        for fps in [23.976, 29.97, 30, 59.94, 60, 240] {
            let r = FrameRate(fps), zero = r.nearestFrame(3600)
            for n in 1..<40 {
                var k = Clip(id: "c1", kind: .text, duration: 4)
                k.props["opacity"] = Prop(0, keys: [Keyframe(0, 0, out: .hold), Keyframe(r.time(ofFrame: n), 100, out: .hold), Keyframe(3, 50)])
                k.props["text"] = Prop("a", keys: [Keyframe(0, "a"), Keyframe(r.time(ofFrame: n), "b"), Keyframe(3, "c")])
                k.props["timeRemap"] = Prop(0, keys: [Keyframe(0, 1, out: .hold), Keyframe(r.time(ofFrame: n), 2, out: .hold)])
                let d = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(k))
                // At the start of a composition, and an hour into it, where the clip's start is taken off a large number.
                for (x, t) in [(k, { r.time(ofFrame: $0) }), (d, { r.time(ofFrame: $0) }), (d, { r.time(ofFrame: zero + $0) - r.time(ofFrame: zero) })] as [(Clip, (Int) -> Double)] {
                    #expect(x.prop("opacity").keyed(at: t(n - 1), path: false).number == 0 && x.prop("opacity").keyed(at: t(n), path: false).number == 100, "frame \(n) at \(fps)")
                    #expect(x.prop("text").keyed(at: t(n - 1), path: false).text == "a" && x.prop("text").keyed(at: t(n), path: false).text == "b", "frame \(n) at \(fps)")
                    #expect(x.sourceTime(at: t(n - 1)) == 1 && x.sourceTime(at: t(n)) == 2, "frame \(n) at \(fps)")
                }
            }
        }
    }

    /// Two or three decimals, as people write them: clips that touch still do, and they are on whole frames.
    @Test func timesWrittenByHand() throws {
        let (c, said) = try read(Comp.self, #"{"id":"main","fps":30,"clips":[{"id":"c1","kind":"solid","start":0,"duration":3.333},{"id":"c2","kind":"solid","start":3.333,"duration":3.333},{"id":"c3","kind":"solid","start":6.667,"duration":2.5},{"id":"t1","kind":"text","lane":1,"start":6.67,"duration":1}]}"#)
        #expect(c.clips.map { c.rate.nearestFrame($0.start) } == [0, 100, 200, 200] && c.clips.map { c.rate.nearestFrame($0.duration) } == [100, 100, 75, 30])
        #expect(c.clips.allSatisfy { abs(c.snapToFrame($0.start) - $0.start) < 1e-9 && abs(c.snapToFrame($0.end) - $0.end) < 1e-9 } && c.magnetic)
        #expect(said.count == 1 && said[0].contains("whole frames"))
        let (d, more) = try read(Comp.self, #"{"id":"main","fps":25,"clips":[{"id":"c1","kind":"solid","start":-1,"duration":3},{"id":"c2","kind":"solid","lane":1,"start":2,"duration":0}]}"#)
        #expect(d.clips.map(\.start) == [0, 2] && d.clips.map(\.duration) == [2, 0.04] && more.count == 1)
        // One that lies before the start altogether is there as a whole.
        let (f, last) = try read(Comp.self, #"{"id":"main","fps":25,"clips":[{"id":"c1","kind":"video","start":-7,"duration":3,"in":2},{"id":"c2","kind":"solid","lane":1,"start":-1e30,"duration":2}]}"#)
        #expect(f.clips.map(\.start) == [0, 0] && f.clips.map(\.duration) == [3, 2] && f.clips[0].sourceIn == 2 && last.count == 1)
    }

    /// Gaps on the main lane stay, unless the file says that it closes them.
    @Test func gapsAreMeant() throws {
        let j = #"{"id":"main","clips":[{"id":"c1","kind":"solid","start":1,"duration":2},{"id":"c2","kind":"solid","start":5,"duration":2},{"id":"t1","kind":"text","lane":1,"start":5.5,"duration":1}]"#
        var p = Project(id: "p", name: "T")
        p.comps = [try read(Comp.self, j + "}").0]
        #expect(!p.comps[0].magnetic)
        Timeline.trim("t1", atStart: false, to: 6, comp: "main", in: &p)
        #expect(p.comps[0].clips.map(\.start) == [1, 5, 5.5])
        let (c, said) = try read(Comp.self, j + #","magnetic":true}"#)
        #expect(c.clips.map(\.start) == [0, 2, 2.5] && said.count == 1)
    }

    /// Two clips can't be at the same time on one lane, on any timeline: the later one goes in front, and that is said.
    @Test func clipsOverEachOther() throws {
        let j = #"{"id":"main","clips":[{"id":"c1","kind":"solid","start":0,"duration":4},{"id":"c2","kind":"solid","start":3,"duration":2},{"id":"t1","kind":"text","lane":1,"start":3,"duration":1}],"magnetic":"#
        let (c, said) = try read(Comp.self, j + "false}")
        #expect(c.clips.map(\.lane) == [0, 1, 2] && c.clips.map(\.start) == [0, 3, 3] && said.count == 1 && said[0].contains("c2, t1"))
        // Where the main lane closes up nothing has to leave it.
        let (d, more) = try read(Comp.self, j + "true}")
        #expect(d.clips.map(\.lane) == [0, 0, 1] && d.clips.map(\.start) == [0, 4, 4] && more.count == 1)
    }

    @Test func noSuchTimes() {
        let r = FrameRate(30), c = Comp(id: "main", name: "Main")
        for s in ["infinity", "inf", "-inf", "nan", "inf%", "nan%", "1:inf", "inf:00", "00:00:nan:00", "infs", "nanms", "1e999", "infinity frames"] { #expect(TimeText.read(.string(s), rate: r, length: 10) == nil, "\(s)") }
        #expect(TimeText.read(.number(.infinity), rate: r, length: 10) == nil && TimeText.read("end", rate: r, length: .infinity) == nil)
        for t in [Double.infinity, -.infinity, .nan, 1e300, -1e300] {
            #expect(c.snapToFrame(t).isFinite && abs(r.frame(at: t)) <= 1_000_000_000_000_000)
            #expect(!TimeText.clock(t).isEmpty && !TimeText.timecode(t, r).isEmpty && RGBA(t, 0, 0).hex.count == 7)
            #expect(ParamSpec.choice("a", "A", "x", [("x", "X"), ("y", "Y")]).coerce(.number(t)) == nil)
        }
        #expect(c.rate.frame(at: .nan) == 0)
    }

    // MARK: Mistakes

    @Test func oneMistakeCostsNoMoreThanItself() throws {
        let (k, said) = try read(Clip.self, #"{"id":"c1","kind":"text","start":0,"duration":2,"opacity":50,"blend":"glowy","props":{"text":"Hi","scale":{"x":120,"y":120},"position":{"keys":[{"time":0,"v":[0,0]},{"t":1,"v":[5,5]}]},"color":null,"rotation":{"degrees":5}},"effects":[{"id":"e1","type":"glow"},{"type":"blur"},{"id":"e3"},null,"sharpen"],"masks":[{"shape":"ellipse","props":{"size":[10,20]}}]}"#)
        #expect(k.prop("text").value.text == "Hi")
        #expect(k.prop("scale").value.point == Vec2(120, 120))
        #expect(k.prop("position").keys.map(\.v) == [.point(Vec2(5, 5))])
        #expect(k.prop("rotation").value.number == 0 && k.props["color"] == nil)
        #expect(k.effects.map(\.type) == ["glow", "blur"] && k.masks.map { $0.props["size"]?.value.point } == [Vec2(10, 20)])
        for part in ["“opacity” means nothing here", "blend", "position › keys › 0", "“time” means nothing here", "rotation", "effects › 2: “type” is missing", "effects › 4"] { #expect(said.contains { $0.contains(part) }, "\(part): \(said)") }
    }

    /// Values of another kind than a setting needs are understood; what has none starts from its default.
    @Test func looseValues() throws {
        // (It has no shader, and other tests look at all there are.)
        defer { EffectRegistry.shared.retire("test.reading") }
        EffectRegistry.shared.register([EffectDef("test.reading", "Reading", .blur, about: "", params: [.number("amount", "Amount", 40, 0...100), .color("tint", "Tint", "#FF0000"), .toggle("soft", "Soft", true)])])
        let (k, said) = try read(Clip.self, #"{"id":"c1","kind":"video","start":0,"duration":2,"speed":-2,"matte":{"clip":"t1"},"props":{"opacity":"50%","scale":{"expression":"value * 1.1"},"position":"10, 20","anchor":{"value":5},"volume":{"keys":[{"t":0,"v":"80 %"}]}},"effects":[{"id":"e1","type":"test.reading","params":{"amount":{"expression":"value + 1"},"tint":"red","soft":0}}]}"#)
        #expect(said.isEmpty)
        #expect(k.speed == 2 && k.reversed && k.matte == Matte(clip: "t1"))
        #expect(k.prop("opacity").value == 50 && k.prop("scale").value == .point(Vec2(100, 100)) && k.prop("position").value == .point(Vec2(10, 20)))
        #expect(k.prop("anchor").value == .point(Vec2(5, 5)) && k.prop("volume").keys.map(\.v) == [80])
        #expect(k.effects[0].params["amount"]?.value == 40 && k.effects[0].params["tint"]?.value == .color(RGBA("red")!) && k.effects[0].params["soft"]?.value == false)
    }

    /// Videos from before repeat their frames in slow motion, and nothing about it is written. What was chosen is, and goes along with every part.
    @Test func slowMotion() throws {
        let j = #"{"id":"c1","kind":"video","start":0,"duration":4,"speed":0.5"#, (old, said) = try read(Clip.self, j + "}")
        #expect(old.slowMotion == .repeatFrames && said.isEmpty)
        #expect(try !String(decoding: JSONEncoder().encode(old), as: UTF8.self).contains("slowMotion"))
        let (new, more) = try read(Clip.self, j + #","slowMotion":"opticalFlow"}"#)
        #expect(new.slowMotion == .opticalFlow && more.isEmpty)
        #expect(try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(new)) == new)
        let (odd, why) = try read(Clip.self, j + #","slowMotion":"magic"}"#)
        #expect(odd.slowMotion == .repeatFrames && why == ["slowMotion: “magic” means nothing here, so it was left out"], "\(why)")
        let parts = try #require(Timeline.split(new, at: 1, id: "c2"))
        #expect(parts.0.slowMotion == .opticalFlow && parts.1.slowMotion == .opticalFlow)
    }

    /// Forty compositions, each with the next one twice: they are looked into once each, not in all the ways that lead to them.
    @Test func videosAreFoundInWhatIsNestedOften() {
        func film(_ last: ClipKind) -> Project {
            var p = Project(id: "p", name: "P")
            p.comps += (0..<40).map { n in
                var c = Comp(id: "n\(n)", name: "N\(n)", width: 640, height: 360, fps: 30)
                c.clips = (0..<2).map { i in var k = Clip(id: "k\(n)-\(i)", kind: n == 39 ? last : .comp, duration: 5); k.comp = n == 39 ? nil : "n\(n + 1)"; return k }
                return c
            }
            return p
        }
        var k = Clip(id: "k", kind: .comp, duration: 5)
        k.comp = "n0"
        #expect(!k.playsVideo(in: film(.text)) && k.playsVideo(in: film(.video)))
    }

    /// What means nothing for a setting is left out, and said. (The curve from a color to a number ended the app.)
    @Test func valuesThatMeanNothingThere() throws {
        let (k, said) = try read(Clip.self, ##"{"id":"c1","kind":"text","start":0,"duration":5,"props":{"opacity":{"keys":[{"t":0,"v":"#FFFFFF"},{"t":1,"v":50},{"t":2,"v":"80%"}]},"position":{"value":[7,7],"keys":[{"t":0,"v":[1,2]},{"t":1,"v":"over there"}]},"rotation":{"keys":[{"t":0,"v":"left"}]},"color":"reddish"}}"##)
        #expect(k.prop("opacity").keys.map(\.v) == [50, 80] && k.prop("opacity").value == 50)
        #expect(k.prop("position").keys.map(\.v) == [.point(Vec2(1, 2))] && k.prop("position").value == .point(Vec2(7, 7)))
        #expect(k.prop("rotation") == 0 && k.prop("color").value == k.spec("color")?.def)
        for part in ["props › opacity: “#FFFFFF” means nothing here, so the keyframe at 0 s was left out", "position: “over there” means nothing here, so the keyframe at 1 s", "rotation: “left”", "color: “reddish” means nothing here, so it is #FFFFFF"] {
            #expect(said.contains { $0.contains(part) }, "\(part): \(said)")
        }
    }

    /// A frame of no size or of a million pixels can't be drawn, and nothing plays at 0 pictures a second.
    @Test func framesThatCantBe() throws {
        for (size, now) in [(#""width":0,"height":-5"#, [16, 16]), (#""width":1000000,"height":1080"#, [8192, 1080]), (#""width":640.5,"height":"tall""#, [1920, 1080])] {
            let (c, said) = try read(Comp.self, #"{"id":"main",\#(size)}"#)
            #expect([c.width, c.height] == now && !said.isEmpty, "\(size): \(c.width)×\(c.height), \(said)")
        }
        for (fps, now) in [("0", 30), ("-25", 30), ("1000", 240), ("0.2", 1), ("23.976", 23.976), ("29.97", 29.97), ("240", 240)] as [(String, Double)] {
            let (c, said) = try read(Comp.self, #"{"id":"main","fps":\#(fps)}"#)
            #expect(c.fps == now && said.isEmpty == (Double(fps) == now), "\(fps): \(c.fps), \(said)")
        }
    }

    /// Points of a tone curve in any order, and outside of it.
    @Test func curvesInAnyOrder() throws {
        EffectRegistry.shared.register([EffectDef("test.curve", "Curve", .color, about: "", params: [.curve("tones", "Tones")])])
        let (e, _) = try read(Effect.self, #"{"id":"e1","type":"test.curve","params":{"tones":[[1,1.5],[0.5,0.8],[0,0]]}}"#)
        #expect(e.params["tones"]?.value == .curve([Vec2(0, 0), Vec2(0.5, 0.8), Vec2(1, 1)]), "\(String(describing: e.params["tones"]))")
    }

    /// An old file is written again the way this version writes, so it has to say that.
    @Test func versions() throws {
        for v in [#""version":0,"#, #""version":-3,"#, ""] { #expect(try read(Project.self, "{\(v)\"id\":\"p\"}").0.version == Project.formatVersion) }
    }

    @Test func titlesThatLookLikeColors() throws {
        for s in ["#facade", "#FACADE", "#Facade", "#FACADEFF", "#12345678", "#123456", "123456", "true", "1e5", "", " "] {
            var k = Clip(id: "c1", kind: .text)
            k.props = ["text": Prop(.text(s), keys: [Keyframe(0, .text(s)), Keyframe(1, .text("x"))]), "color": Prop(.color(RGBA(1, 0.5, 0, 0.25)))]
            let d = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(k))
            #expect(d.props["text"] == k.props["text"], "\(s): \(d.prop("text").value)")
            #expect(d.prop("color").value.color.hex == "#FF800040")
        }
        let (k, _) = try read(Clip.self, ##"{"id":"c1","kind":"solid","start":0,"duration":2,"props":{"color":"#ff8000"}}"##)
        #expect(k.prop("color").value == .color(RGBA("#FF8000")!))
    }

    // MARK: Ids and references

    @Test func idsAreThereOnce() throws {
        let (p, said) = try read(Project.self, #"""
        {"id":"p","counter":3,"media":[{"id":"m1","kind":"video","path":"/a.mov"},{"id":"m1","kind":"video","path":"/b.mov"}],
         "comps":[{"id":"main","markers":[{"t":1},{"id":"c1","t":2}],"clips":[
            {"id":"c1","kind":"solid","start":0,"duration":4,"masks":[{"id":"k1"}],"effects":[{"id":"e1","type":"glow","mask":"k1"}]},
            {"id":"c1","kind":"solid","start":4,"duration":4,"masks":[{"id":"k1"}],"effects":[{"id":"e1","type":"glow","mask":"k1"},{"type":"blur"}]},
            {"id":"t1","kind":"text","lane":1,"start":1,"duration":1,"parent":"c1","matte":{"clip":"c1"}}]},
          {"id":"in","clips":[{"id":"c1","kind":"solid","start":0,"duration":4},{"id":"x","kind":"text","lane":1,"start":1,"duration":1,"parent":"c1","matte":{"clip":"gone"}}]},
          {"id":"in","clips":[]}]}
        """#)
        let clips = p.comps.flatMap(\.clips), ids = clips.map(\.id) + clips.flatMap { $0.effects.map(\.id) + $0.masks.map(\.id) } + p.comps.flatMap { $0.markers.map(\.id) }
        #expect(Set(ids).count == ids.count && !ids.contains(""), "\(ids)")
        #expect(Set(p.media.map(\.id)).count == 2 && Set(p.comps.map(\.id)).count == 3 && p.item("m1")?.path == "/a.mov")
        // What was meant is still meant: the first of that name, in the same composition, on the same clip.
        #expect(p.comps[0].clips[2].parent == "c1" && p.comps[0].clips[2].matte?.clip == "c1")
        #expect(p.comps[1].clips[1].parent == p.comps[1].clips[0].id && p.comps[1].clips[1].matte == nil)
        for k in p.comps[0].clips.prefix(2) { #expect(k.effects[0].mask == k.masks[0].id) }
        for part in ["“m1” is there twice", "second clip with it", "second composition with it", "matte of “x”"] { #expect(said.contains { $0.contains(part) }, "\(part): \(said)") }
        // The main composition is still that when it gets another id.
        #expect(try read(Project.self, #"{"id":"p","main":"","comps":[{"id":"a"},{"id":"","name":"Film"}]}"#).0.main == "comp1")
        // The same file gives the same ids every time, and the next new ones don't clash.
        let raw = try JSONEncoder().encode(p)
        var q = try JSONDecoder().decode(Project.self, from: raw)
        #expect(q.comps.flatMap(\.clips).map(\.id) == clips.map(\.id) && !ids.contains(q.newID("c")))
    }

    /// It is said when what a clip plays isn't there, and nothing new gets that name: it would play in the clip.
    @Test func missingFilesAndCompositions() throws {
        var (p, said) = try read(Project.self, #"{"id":"p","comps":[{"id":"main","clips":[{"id":"c1","kind":"video","media":"m2","start":0,"duration":4},{"id":"c3","kind":"video","media":"m2","start":4,"duration":4},{"id":"c4","kind":"comp","comp":"comp5","start":8,"duration":4}]}]}"#)
        #expect(said == ["the file “m2” isn't there, so c1, c3 can't show it", "the composition “comp5” isn't there, so c4 can't show it"])
        #expect(p.comps[0].clips.map { $0.media ?? $0.comp } == ["m2", "m2", "comp5"])
        var q = p
        let new = (0..<6).flatMap { _ in [p.newID("m"), p.newID("comp")] }
        #expect(!new.contains("m2") && !new.contains("comp5"), "\(new)")
        // Many at once are the same as one after the other.
        var r = q
        #expect(q.newIDs("comp", 7) == (0..<7).map { _ in r.newID("comp") } && q.newID("m") == r.newID("m") && q.newIDs("m", 0) == [])
    }

    @Test func compositionsCantPlayThemselves() throws {
        func nested(_ id: String, _ plays: String) -> String { #"{"id":"\#(id)","clips":[{"id":"\#(id)-1","kind":"comp","comp":"\#(plays)","start":0,"duration":4}]}"# }
        let (p, said) = try read(Project.self, #"{"main":"a","comps":[\#(nested("c", "a")),\#(nested("b", "c")),\#(nested("a", "b")),\#(nested("self", "self"))]}"#)
        #expect(p.comps.map { $0.clips[0].comp } == [nil, "c", "b", nil] && said.count == 2)
        // Asking about a loop ends, too.
        var q = Project(id: "p", name: "T"); q.comps.append(Comp(id: "in", name: "Inner"))
        var k = Clip(id: "c1", kind: .comp, duration: 4); k.comp = "in"
        q.comps[1].clips = [k]
        #expect(!q.comp("in", contains: "main") && q.comp("in", contains: "in"))
        q.comps[0].clips = [k]
        #expect(q.comp("main", contains: "in") && !q.comp("in", contains: "main"))
    }

    /// Of clips that follow each other none would lead, and of clips that show through each other none could be seen.
    @Test func circles() throws {
        let clips = [("a", #""parent":"b""#), ("b", #""parent":"c""#), ("c", #""parent":"a""#), ("d", #""parent":"b""#), ("e", #""parent":"e""#), ("f", #""matte":{"clip":"g"}"#), ("g", #""matte":{"clip":"f"}"#)]
        let (c, said) = try read(Comp.self, #"{"id":"main","clips":[\#(clips.enumerated().map { #"{"id":"\#($1.0)","kind":"solid","lane":\#($0),"start":0,"duration":2,\#($1.1)}"# }.joined(separator: ","))]}"#)
        #expect(c.clips.map { $0.parent ?? $0.matte?.clip } == [nil, "c", "a", "b", nil, nil, "f"], "\(c.clips.map { $0.parent ?? $0.matte?.clip })")
        #expect(said.count == 3 && said.contains { $0.contains("“a” and “b” follow each other") } && said.contains { $0.contains("“e” follows itself") } && said.contains { $0.contains("“f” and “g” show through each other") }, "\(said)")
    }

    /// From a script gone wrong, or from somebody who means no good: the file opens, and quickly.
    @Test(.timeLimit(.minutes(1))) func nothingIsTooMuch() throws {
        func file(_ comps: String, _ more: String = "") -> String { #"{"main":"main"\#(more),"comps":[\#(comps)]}"# }
        func comp(_ id: String, _ clips: String) -> String { #"{"id":"\#(id)","clips":[\#(clips)]}"# }
        // Three thousand compositions, each inside the one before.
        let deep = (0..<3000).map { i in comp(i == 0 ? "main" : "n\(i)", #"{"id":"c\#(i)","kind":"comp","comp":"n\#(i + 1)","start":0,"duration":4}"#) }.joined(separator: ",")
        let (p, said) = try read(Project.self, file(deep))
        #expect(p.comps.count == 3000 && said.count(where: { $0.contains("levels deep") }) == 58, "\(said.count)")
        // Ten thousand clips that each follow the next one, the last one the first.
        let row = (0..<10_000).map { #"{"id":"c\#($0)","kind":"solid","start":\#($0),"duration":1,"parent":"c\#(($0 + 1) % 10_000)"}"# }.joined(separator: ",")
        let (q, told) = try read(Project.self, file(comp("main", row)))
        #expect(told.count(where: { $0.contains("a row of more than 200 clips") }) == 49 && told.contains { $0.contains("“c0” and “c1” follow each other") }, "\(told.count)")
        let ahead = Dictionary(uniqueKeysWithValues: q.mainComp.clips.map { ($0.id, $0.parent) })
        #expect(ahead.keys.allSatisfy { k in var x = ahead[k] ?? nil, n = 0; while let y = x, n < 300 { x = ahead[y] ?? nil; n += 1 }; return n <= 200 })
        // The largest number there is as the last id, an id twice, and numbers nobody can calculate with.
        var (r, _) = try read(Project.self, file(comp("main", #"{"id":"c1","kind":"shape","start":0,"duration":1,"props":{"position":[1e300,-1e300],"rotation":{"keys":[{"t":-1e300,"v":1e300},{"t":1e300,"v":-1e300}]}}},{"id":"c1","kind":"solid","start":1,"duration":1}"#), #","counter":9223372036854775807"#))
        #expect(r.mainComp.clips.count == 2 && r.newID("c") != r.newID("c"))
        let k = r.mainComp.clips[0], e = Evaluator(project: r, comp: r.mainComp)
        for t in [0.0, 0.5, 1] { #expect(e.value(k, "rotation", at: t).number.isFinite && e.value(k, "position", at: t).point.length.isFinite) }
        #expect(Slug.nearest(String(repeating: "long ", count: 50_000), in: ["alpha", "beta"]) == nil)
    }

    @Test func whatTheAppWritesIsReadWithoutRemarks() throws {
        var p = TimelineTests().project()
        p.edit("main") { c in
            c.markers = [Marker(id: "b1", t: 1.2345, kind: .beat, bar: true), Marker(id: "m9", t: 2, name: "Here", color: "rose")]
            c.lanes = [1: Lane(name: "Titles", locked: true)]
            c.rangeIn = 1; c.rangeOut = 3; c.fixedDuration = 20; c.shutter = 90; c.background = .clear
            c.clips[0].effects = [Effect(id: "e1", type: "glow", enabled: false, params: ["a": Prop(1, keys: [Keyframe(0, 1, into: .bezier, out: .hold, intoEase: [Ease(speed: 2, influence: 40)], curve: "bounce")])], mask: "k1")]
            c.clips[0].masks = [Mask(id: "k1", shape: .path, props: ["path": Prop(.outline(Outline([PathPoint(Vec2(1, 2), into: Vec2(1, 1)), PathPoint(Vec2(3, 4))])))])]
            c.clips[0].transitionIn = Transition(type: "crossfade", params: ["soft": 5])
            c.clips[1].matte = Matte(clip: "t1", kind: .luma, inverted: true)
            c.clips[1].props = ["position": Prop(.point(.zero), keys: [Keyframe(0, .point(.zero), pathOut: Vec2(5, 5)), Keyframe(1, .point(Vec2(9, 9)))], split: true), "timeRemap": Prop(5, keys: [Keyframe(0, 5), Keyframe(4, 9)])]
            c.clips[3].props["text"] = Prop("Hi", expression: "value + time")
        }
        let (q, said) = try read(Project.self, JSON.from(p).string())
        #expect(said.isEmpty, "\(said)")
        #expect(q.comps == p.comps && q.media == p.media)
    }
}
