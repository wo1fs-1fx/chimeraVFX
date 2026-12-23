import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import VFXAgent
import VFXCore

/// What “check” finds, and what it leaves alone.
@Lane3 @Suite(.serialized) struct CheckTests {
    private func lines(_ b: Bench, quick: Bool = true) -> String { b.ok(["op": "check", "quick": .bool(quick)]).message }

    /// A picture of a moment never takes the place of somebody's file; of its own earlier ones only the newest stays.
    @Test func picturesLeaveFilesAlone() throws {
        let b = try Bench.colors(), folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frames-\(UUID().uuidString)", isDirectory: true), u = folder.appendingPathComponent("a.png")
        defer { try? FileManager.default.removeItem(at: folder) }
        func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
        func draw(_ file: String = "a.png", at t: Double = 1) -> CommandResult { b.ok(["op": "render_frame", "at": .number(t), "width": 64, "file": .string(folder.appendingPathComponent(file).path)]) }
        #expect(draw().warnings.isEmpty && draw(at: 2).warnings.isEmpty && names() == ["a.png"])
        // Somebody has drawn on it since.
        try Data("mine".utf8).write(to: u)
        #expect(draw().warnings.contains { $0.contains("“a 2.png”") } && draw(at: 2).message.contains("a 2.png") && names() == ["a 2.png", "a.png"])
        #expect(try Data(contentsOf: u) == Data("mine".utf8))
        // A name for something else was meant for that: “trip.mp4” is the video.
        #expect(draw("trip.mp4").warnings.contains { $0.contains("Nothing was written to “trip.mp4”") } && draw("b.heic").message.contains("b.heic.png") && names() == ["a 2.png", "a.png", "b.heic.png"])
    }

    /// Several moments come side by side in one picture, which is as wide as was asked and is saved like that of a single one.
    @Test func severalMomentsAreOnePicture() throws {
        let b = try Bench.colors(), folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("moments-\(UUID().uuidString)", isDirectory: true), u = folder.appendingPathComponent("three.png")
        defer { try? FileManager.default.removeItem(at: folder) }
        let r = b.ok(["op": "render_frame", "at": "1, 3, 5", "width": 700, "file": .string(u.path)])
        #expect(r.warnings.isEmpty && r.message.contains(u.path) && r.data["file"]?.text == u.path && r.data["times"]?.array?.count == 3, "\(r.message) \(r.warnings)")
        let i = try #require(CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(i.width == 700)
        // (A sheet of the whole video isn't saved, and says so.)
        #expect(b.ok(["op": "contact_sheet", "file": .string(u.path)]).warnings.contains { $0.contains("“file”") })
    }

    @Test func blackBehindWhatIsNoPicture() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "teal", "duration": 4])
        b.ok(["op": "add_generator", "generator": "audio bars", "at": 0, "duration": 10])
        let long = lines(b)
        #expect(long.contains("The picture ends at 0:04.00, but c") && long.contains("“Audio Bars” goes on until 0:10.00") && long.contains("→ trim {") && long.contains("\"end\": 4"), "\(long)")
        // A sky fills the frame.
        b.ok(["op": "add_generator", "generator": "clouds", "duration": 6])
        #expect(!lines(b).contains("black"), "\(lines(b))")
        b.ok(["op": "add_generator", "generator": "snow", "at": 12, "duration": 3, "lane": 1])
        b.ok(["op": "add_solid", "color": "red", "at": 15, "duration": 2, "lane": 1])
        #expect(lines(b).contains("The picture is black behind") && lines(b).contains("“Snow” from 0:10.00 to 0:15.00"), "\(lines(b))")
        // From the end of the main lane it goes over the pictures and not between them.
        let c = try Bench.colors(), snow = c.ok(["op": "add_generator", "generator": "snow", "duration": 3, "lane": 0]).clip
        #expect(lines(c).contains(#"“Snow” goes on until 0:13.00: black at the end. → move {"clip": "\#(snow)", "to": 7, "lane": 1}"#), "\(lines(c))")
        c.ok(["op": "move", "clip": .string(snow), "to": 7, "lane": 1])
        #expect(try !lines(c).contains("black at the end") && c.row(0) == "c1 0-2, c2 2-4, c3 4-6, c4 6-8, c5 8-10", "\(lines(c))")
    }

    /// A clip that is off, on a hidden lane or at no opacity is there. Whoever hears of a gap adds another one.
    @Test func aPictureThatIsThereAndNotSeen() throws {
        let b = try Bench.colors()
        for (hide, why, show) in [(["op": "set", "clip": "c2", "enabled": false], "c2 “Solid” is there, but switched off.", #"set {"clip": "c2", "set": {"enabled": true}}"#), (["op": "set", "clip": "c2", "opacity": 0], "c2 “Solid” is there, but at 0% opacity.", #"set {"clip": "c2", "set": {"opacity": 100}}"#)] as [(JSON, String, String)] {
            b.ok(hide)
            #expect(lines(b).contains("The picture is black from 0:02.00 to 0:04.00: \(why) → \(show)"), "\(lines(b))")
            #expect(b.run(.string(show)).ok && !lines(b).contains("is black"), "\(lines(b))")
        }
        // At the end of the video, and on a lane that is hidden.
        b.ok(["op": "set", "clip": "c4, c5", "enabled": false])
        #expect(lines(b).contains(#"The picture is black from 0:06.00 to 0:10.00: c4 “Solid” and c5 “Solid” are there, but switched off. → set {"clip": "c4, c5", "set": {"enabled": true}}"#), "\(lines(b))")
        b.ok(["op": "set", "clip": "c4, c5", "enabled": true]); b.ok(["op": "add_solid", "color": "red", "at": 10, "duration": 2, "lane": 2]); b.ok(["op": "set_lane", "lane": 2, "hidden": true])
        #expect(lines(b).contains(#"is there, but on a hidden lane. → set_lane {"lane": 2, "hidden": false}"#), "\(lines(b))")
    }

    @Test func wordsOnBlackAreAStyle() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "teal", "duration": 4])
        b.ok(["op": "add_text", "text": "The End", "at": 4, "duration": 3])
        let m = lines(b)
        #expect(m.hasPrefix("Nothing is broken") && m.contains("on black until 0:07.00"), "\(m)")
    }

    @Test func blackBesideThePicture() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.sunset.path), .string(Material.tower.path)], "duration": 2])
        let row = try b.comp.clips.map(\.id), m = lines(b)
        #expect(m.contains("\(row[1]) “tower” leaves the frame black at the left and right") && m.contains("→ fit_media {\"clip\": \"\(row[1])\"}") && !m.contains(row[0]), "\(m)")
        // The command it names puts it right.
        b.ok(["op": "fit_media", "clip": .string(row[1])])
        #expect(lines(b).hasPrefix("Nothing is broken") && !lines(b).contains("black"), "\(lines(b))")
        // A small picture on a color is a design.
        b.ok(["op": "undo"])
        b.ok(["op": "update_project", "background": "navy"])
        #expect(!lines(b).contains("black"))
    }

    @Test func effectsThatWait() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        let k = try #require(try b.comp.clips.first?.id), first = b.ok(["op": "add_effect", "clip": .string(k), "effect": "beat pulse"])
        #expect(first.warnings.contains { $0.contains("Beat Pulse: It waits for beats") && $0.contains("analyze_media") }, "\(first.all)")
        b.ok(["op": "import_media", "media": .string(Material.song.path)])
        #expect(lines(b).contains("\(k) “beach”, Beat Pulse: It waits for beats") && lines(b).contains("→ add_clip {"), "\(lines(b))")
        b.ok(["op": "add_clip", "media": "song", "end": "end", "fadeOut": 1])
        let marks = b.ok(["op": "render_frame", "at": 1]).warnings.first { $0.contains("Beat Pulse") } ?? ""
        #expect(marks.contains("→ analyze_media {") && marks.contains("\"markers\": true"), "\(marks)")
        b.ok(["op": "analyze_media", "media": "song", "find": "beats", "markers": true])
        #expect(!lines(b).contains("It waits for beats") && b.ok(["op": "render_frame", "at": 1]).warnings.isEmpty, "\(lines(b))")
        b.ok(["op": "delete_clips", "clip": "song"])
        let bars = b.ok(["op": "add_generator", "generator": "audio wave", "at": 0])
        #expect(!bars.warnings.contains { $0.contains("moves with the sound") }, "The video has a sound: \(bars.all)")
    }

    @Test func musicThatBreaksOff() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"])
        #expect(lines(b).contains("breaks off at the end of the video") && lines(b).contains("\"fadeOut\": 2"), "\(lines(b))")
        b.ok(["op": "set", "clip": "music", "set": ["fadeOut": 2]])
        #expect(!lines(b).contains("breaks off"))
    }

    @Test func wordsOverAFace() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "teal", "duration": 4])
        b.ok(["op": "add_text", "text": "Hello", "at": 0, "duration": 4])
        let p = try b.project, k = try #require(p.mainComp.clips.last), face = CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.35)
        let hit = try #require(Check.overFace(k, Vec2(0.35, 0.45), Vec2(0.65, 0.55), [face], p, p.mainComp, at: 2))
        #expect(hit.text.contains("lies over a face") && hit.text.contains("down") && hit.line.contains("→ set {"), "\(hit.line)")
        // From the middle (50 %) to 84 % of 360 points.
        #expect(hit.fix?["set"]?["position"]?.array?.last?.double == (0.34 * 360).rounded(), "\(hit.line)")
        #expect(Check.overFace(k, Vec2(0.35, 0.8), Vec2(0.65, 0.9), [face], p, p.mainComp, at: 2) == nil)
        #expect(Check.overFace(k, Vec2(0, 0.02), Vec2(1, 0.98), [face], p, p.mainComp, at: 2)?.text.contains("smaller") == true)
    }

    /// White words on a white shirt are lost, also when most of the picture is dark.
    @Test func wordsThatGetLost() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "#202020", "duration": 4])
        b.ok(["op": "add_text", "text": "Hello", "at": 0, "duration": 4, "color": "#FFFFFF"])
        let p = try b.project, k = try #require(p.mainComp.clips.last)
        /// A dark picture with something light in it from the left on, up to a part of its width.
        func picture(_ part: Int) -> Glance { Glance(width: 100, height: 50, luma: (0..<5000).map { $0 % 100 < part ? 0.92 : 0.1 }) }
        func said(_ g: Glance, _ change: (inout Clip) -> Void = { _ in }) -> Check.Item? { var k = k; change(&k); return Check.pale(k, g, Vec2(0, 0), Vec2(1, 1), p, at: 2) }
        #expect(said(picture(0)) == nil && said(picture(15)) == nil)
        let some = try #require(said(picture(40))), all = try #require(said(picture(100)))
        #expect(some.text.contains("light letters over light places") && some.fix?["set"]?["shadow"]?.double == 80, "\(some.line)")
        #expect(all.text.contains("light letters on a light picture") && all.fix?["set"]?["boxColor"]?.text == "#000000B0", "\(all.line)")
        // With a shadow, an outline or a box it can be read; dark letters need something light.
        #expect(said(picture(40)) { $0.props["shadow"] = 80 } == nil && said(picture(100)) { $0.props["strokeWidth"] = 6 } == nil)
        #expect(said(picture(40)) { $0.props["color"] = Prop(.color(RGBA("#101010")!)) }?.fix?["set"]?["boxColor"]?.text == "#FFFFFFD0")
        // Each picture behind it is looked at.
        b.ok(["op": "add_solid", "color": "#F3EAD8", "duration": 4])
        b.ok(["op": "set", "clip": .string(k.id), "duration": 7])
        #expect(Check.moments(try b.clip(k.id), try b.project.mainComp) == [3.5, 5.5])
        let drawn = lines(b, quick: false)
        #expect(drawn.contains("“Hello” is hard to read at 0:05.50: light letters on a light picture"), "\(drawn)")
        b.ok(["op": "set", "clip": .string(k.id), "set": ["shadow": 80]])
        #expect(!lines(b, quick: false).contains("hard to read"))
    }

    /// What is offered for hidden words brings them out: also when they are on the main lane, share their lane with pictures or are part of a title.
    @Test func hiddenWordsComeOut() throws {
        func solid(_ b: Bench, _ lane: Int, _ at: Double, _ duration: Double) -> String { b.ok(["op": "add_solid", "color": "navy", "lane": .num(lane), "at": .number(at), "duration": .number(duration)]).clip }
        func hidden(_ b: Bench) throws -> [Check.Item] { Check.structure(try b.project).filter { $0.text.contains("can't be seen") } }
        for i in 0..<5 {
            let b = try Bench.trip(), words = b.ok(["op": "add_text", "text": "Chapter one", "at": 0, "duration": 3, "lane": .num(i == 0 ? 0 : 1)]).clip
            var over = ""
            switch i {
            case 0: _ = solid(b, 0, 3, 3); over = solid(b, 1, 0, 4)
            case 1: _ = solid(b, 1, 3, 3); over = solid(b, 2, 0, 4)
            case 2: _ = solid(b, 0, 0, 6); over = solid(b, 9, 0, 6); b.ok(["op": "add_title", "title": "Lower Third", "texts": ["Anna Lee", "Director"], "at": 0, "duration": 4])
            case 3: over = solid(b, 4, 0, 4); b.ok(["op": "set", "clip": .string(over), "set": ["locked": true]])
            default: over = solid(b, 4, 0, 4); b.ok(["op": "set", "clip": .string(words), "set": ["locked": true]])
            }
            let told = try hidden(b)
            #expect(told.first?.clips.contains(over) ?? false && told.first?.clips.contains(words) ?? false, "\(i) \(told.map(\.line))")
            for x in told { if let f = x.fix { b.ok(f) } else { Issue.record("\(i) no way out: \(x.line)") } }
            let left = try hidden(b)
            #expect(left.isEmpty, "\(i) \(told.map(\.line)) \(left.map(\.line))")
        }
        // Where both are locked no call helps.
        let b = try Bench.trip(), words = b.ok(["op": "add_text", "text": "Hello", "at": 0, "duration": 3, "lane": 1]).clip, over = solid(b, 2, 0, 4)
        b.ok(["op": "set", "clip": .string("\(words), \(over)"), "set": ["locked": true]])
        let told = try hidden(b)
        #expect(told.count == 1 && told[0].fix == nil, "\(told.map(\.line))")
    }

    /// Words stay in front of a picture that is laid over the main lane later. What hides them all the same is told, with the way out.
    @Test func wordsBehindAPicture() throws {
        let b = try Bench.colors()
        b.ok(["op": "set_lane", "lane": 1, "name": "Words"])
        let r = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "at": 0.5, "duration": 1]), id = r.clip
        #expect(try b.clip(id).lane == 1 && b.clip("c6").lane == 2 && b.comp.lanes[2]?.name == "Words" && b.comp.lanes[1] == nil && r.warnings.contains("c6 “Hello” stays in front of it."), "\(r.all)")
        #expect(!lines(b).contains("can't be seen"))
        // Above them on purpose: that is where it goes.
        b.ok(["op": "move", "clip": .string(id), "lane": 3])
        #expect(try b.clip(id).lane == 3 && b.clip("c6").lane == 2)
        #expect(lines(b).contains("c6 “Hello” can't be seen: \(id) “beach” lies in front of it and fills the frame. → move {\"clip\": \"\(id)\", \"lane\": 2}"), "\(lines(b))")
        #expect(b.ok(["op": "render_frame", "at": 1, "width": 64]).message.contains("Hidden behind that: c6 “Hello” and c1 “Solid”."))
        let sheet = b.ok(["op": "contact_sheet"]).message
        #expect(sheet.contains("1. 0:01.00 \(id) “beach”\n"), "\(sheet)")
        b.ok(["op": "move", "clip": .string(id), "lane": 2])
        #expect(try b.clip(id).lane == 2 && b.clip("c6").lane == 3 && !lines(b).contains("can't be seen"))
        // A flash in the middle of the word is over before anybody misses it.
        b.ok(["op": "add_solid", "color": "white", "at": 0.95, "duration": 0.1, "lane": 9])
        #expect(!lines(b).contains("can't be seen"), "\(lines(b))")
        // At another time it goes under the words there, too; and what stays where it is hasn't moved.
        b.ok(["op": "add_text", "text": "Later", "at": 5, "duration": 1, "lane": 2])
        b.ok(["op": "move", "clip": .string(id), "to": 5])
        let k = try b.clip(id), later = try b.comp.clips.filter { $0.kind == .text && $0.start == 5 }
        #expect(k.start == 5 && later.count == 1 && later[0].lane > k.lane)
        #expect(b.ok(["op": "move", "clip": .string(id), "to": 5]).message.hasPrefix("Nothing moved: \(id) “beach” is at 0:05.00–0:06.00"))
    }

    /// A group in which nothing is seen isn't on screen, whatever the reason, and not in another group either.
    @Test func aGroupThatShowsNothing() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_solid", "color": "red", "duration": 4]).clip, group = b.ok(["op": "group", "clip": .string(k), "name": "One"]).clip, inside = try b.clip(group).comp ?? ""
        func told() -> String { b.ok(["op": "render_frame", "at": 1, "width": 64]).message + b.ok(["op": "contact_sheet", "count": 1]).message }
        #expect(told().contains("\(group) “One” (comp) fills the frame") && told().contains("1. 0:02.00 \(group) “One”"))
        for (off, on) in [(["op": "set", "clip": .string(k), "enabled": false], ["op": "set", "clip": .string(k), "enabled": true]), (["op": "set_lane", "comp": .string(inside), "lane": 0, "hidden": true], ["op": "set_lane", "comp": .string(inside), "lane": 0, "hidden": false]),
                          (["op": "set", "clip": .string(k), "opacity": 0], ["op": "set", "clip": .string(k), "opacity": 100])] as [(JSON, JSON)] {
            b.ok(off)
            #expect(told().contains("nothing is on screen. Nothing is seen in \(group) “One” there.") && told().contains("1. 0:02.00 nothing"), "\(off): \(told())")
            b.ok(on)
        }
        let outer = b.ok(["op": "group", "clip": .string(group), "name": "Two"]).clip
        #expect(told().contains("\(outer) “Two” (comp) fills the frame"))
        b.ok(["op": "delete_clips", "clip": .string(k)])
        #expect(told().contains("Nothing is seen in \(outer) “Two” there.") && told().contains("1. 0:02.00 nothing"), "\(told())")
    }

    /// What is said of a moment goes by the rules of the picture and of the sound: “solo” counts among clips of its kind, a hidden lane is still heard, and so is a group.
    @Test func whatIsSeenAndHeardAtAMoment() throws {
        let b = try Bench.trip(), file = b.folder.appendingPathComponent("sea.mov")
        try FileManager.default.copyItem(at: Material.beach, to: file)
        let sea = b.ok(["op": "add_clip", "media": .string(file.path)]).clip, song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": 6]).clip, words = b.ok(["op": "add_text", "text": "Hello", "at": 0, "duration": 3]).clip
        func told() -> [[String]] {
            let parts = b.ok(["op": "render_frame", "at": 1, "width": 64]).message.components(separatedBy: "From front to back: ").last?.components(separatedBy: " Sound: ") ?? []
            return parts.map { s in s.matches(of: #/(c\d+) “/#).map { String($0.output.1) } }
        }
        func solo(_ id: String, _ on: Bool) { b.ok(["op": "set", "clip": .string(id), "set": ["solo": .bool(on)]]) }
        for (id, there) in [(song, [[words, sea], [song]]), (sea, [[sea], [sea]]), (words, [[words], [sea, song]])] { solo(id, true); #expect(told() == there, "\(id)"); if id != words { solo(id, false) } }
        // The words of a sheet are those of its pictures.
        let sheet = b.ok(["op": "contact_sheet", "count": 2]).message
        #expect(sheet.contains("1. 0:01.50 \(words) “Hello”\n2. 0:04.50 nothing"), "\(sheet)")
        solo(words, false)
        b.ok(["op": "set_lane", "lane": 0, "hidden": true])
        #expect(told() == [[words], [sea, song]])
        b.ok(["op": "set_lane", "lane": 0, "hidden": false])
        let group = b.ok(["op": "group", "clip": .string(sea), "name": "Sea"]).clip
        #expect(told() == [[words, group], [group, song]])
        try FileManager.default.removeItem(at: #require(b.project.media.first { $0.name == "sea" }.flatMap { try Places.file($0, project: b.project.id) }))
        // (An open file is looked after about once a second, when a picture is drawn anew.)
        let limit = Date(timeIntervalSinceNow: 20)
        while b.ok(["op": "render_frame", "at": 1, "width": 64]).warnings.isEmpty, limit.timeIntervalSinceNow > 0 { Thread.sleep(forTimeInterval: 0.2); b.engine.tools.engine.forget() }
        for j in [["op": "contact_sheet"], ["op": "render_frame", "at": "1, 2"]] as [JSON] { let r = b.ok(j); #expect(r.warnings.contains { $0.contains("can't be read") && $0.contains("sea.mov") }, "\(r.all)") }
    }

    /// Credits and tickers are longer than the frame, or gone in the middle of their clip. That is what they are for. What stands outside is a mistake.
    @Test func whatPassesThroughTheFrame() throws {
        let b = try Bench.trip(width: 1920, height: 1080)
        b.ok(["op": "add_solid", "color": "black", "duration": 12])
        b.ok(["op": "add_title", "title": "Rolling Credits", "texts": ["Directed by Anna", .string((1...16).map { "Part \($0): Name \($0)" }.joined(separator: "\n"))], "at": 0, "duration": 12])
        let news = b.ok(["op": "add_text", "text": "Breaking news from the coast today", "position": "bottom", "duration": 6, "motion": "ticker"])
        let said = b.ok(["op": "check"]).message
        #expect(!said.contains("the frame at") && !news.all.contains("the frame at"), "\(said)\n\(news.all)")
        for (more, words) in [(["x": 3000], "is outside the frame at"), (["x": 3000, "motion": "slide in"], "is outside the frame at"), (["x": 900, "motion": "slow push in"], "sticks out of the frame at the right")] as [([String: JSON], String)] {
            b.ok(.object(["op": "add_text", "text": "Far away", "at": 8, "duration": 3].merging(more) { $1 }))
            #expect(b.ok(["op": "check"]).message.contains("“Far away” \(words)"))
            b.ok(["op": "undo"])
        }
    }

    /// Several in a row stay on one lane, and captions that come later stay on their moment.
    @Test func aRowOfPicturesUnderCaptions() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_captions", "captions": [["start": 5, "end": 6, "text": "One"], ["start": 7, "end": 8, "text": "Two"]], "replace": true])
        let words = try b.comp.clips.filter { $0.kind == .text }.map(\.start), r = b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.sunset.path)], "at": 4, "duration": 1.5])
        let row = try b.row(1)
        #expect(try row == "\(r.clips[0]) 4-5.5, \(r.clips[1]) 5.5-7" && b.comp.clips.filter { $0.kind == .text }.map(\.start) == words, "\(row); \(r.all)")
        #expect(try b.comp.clips.filter { $0.kind == .text && $0.start >= 5 }.allSatisfy { $0.lane == 2 } && !lines(b).contains("can't be seen"))
        // Backgrounds hide as much. Snow doesn't, somebody cut out is to be in front, and so is a small picture.
        let sky = b.ok(["op": "add_generator", "generator": "clouds", "at": 7, "duration": 1])
        #expect(try b.clip(sky.clip).lane == 1 && !lines(b).contains("can't be seen"), "\(sky.all)")
        for more in [["op": "add_generator", "generator": "snow"], ["op": "add_clip", "media": .string(Material.beach.path), "effect": "cutout"], ["op": "add_clip", "media": .string(Material.beach.path), "scale": 30]] as [JSON] {
            let k = try b.clip(b.ok(.object((more.object ?? [:]).merging(["at": 7, "duration": 1]) { a, _ in a })).clip)
            #expect(k.lane > 2, "\(more)")
        }
    }

    /// What is put on without a lane is put on to be seen: in front of a picture that fills the frame at that time.
    @Test func whatIsPutOnIsSeen() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path), "at": 4, "duration": 4, "lane": 2])
        for j in [["op": "add_text", "text": "Rome"], ["op": "add_shape", "shape": "star"], ["op": "add_generator", "generator": "snow"], ["op": "add_title", "title": "clean title", "texts": ["Rome"]],
                  ["op": "add_title", "title": "clean line", "texts": ["Ada", "Poet"]], ["op": "add_text", "text": "Rome", "how": "connect"], ["op": "batch", "commands": [["op": "add_text", "text": "Rome", "at": 5, "duration": 2]]]] as [JSON] {
            let old = try b.comp, r = b.ok(j["op"] == "batch" ? j : .object((j.object ?? [:]).merging(["at": 5, "duration": 2]) { a, _ in a })), new = try b.comp.clips.filter { old.clip($0.id) == nil }
            #expect(!new.isEmpty && new.allSatisfy { $0.lane > 2 } && !r.all.contains("can't be seen"), "\(r.all)")
            b.ok(["op": "undo"])
        }
        let words = b.ok(["op": "add_captions", "captions": [["start": 1, "end": 2, "text": "One"], ["start": 5, "end": 6, "text": "Two"]]])
        #expect(try words.clips.allSatisfy { try b.clip($0).lane == 3 } && !lines(b).contains("can't be seen"), "\(words.all)")
        // Before it and after it the lowest free lane will do.
        #expect(try b.clip(b.ok(["op": "add_text", "text": "Early", "at": 2, "duration": 2]).clip).lane == 1 && b.clip(b.ok(["op": "add_text", "text": "Late", "at": 8, "duration": 1]).clip).lane == 1)
    }

    /// Whatever hides something says so, with the call that brings it to the front.
    @Test func whatGetsHiddenIsTold() throws {
        let b = try Bench.colors(), over = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "at": 4, "duration": 4, "lane": 2]).clip
        func note(_ id: ID, _ more: String = "") throws -> String { "\(try b.clip(id).label) can't be seen\(more): \(over) “beach” lies in front of it and fills the frame. To bring it to the front: move {\"clip\": \"\(id)\", \"lane\": \"front\"}." }
        for j in [["op": "move", "clip": "c6", "to": 5], ["op": "set", "clip": "c6", "start": 5], ["op": "duplicate", "clip": "c6", "to": 5], ["op": "add_text", "text": "Low", "at": 5, "duration": 2, "lane": 1], ["op": "add_shape", "shape": "star", "at": 5, "duration": 2, "lane": 1]] as [JSON] {
            let r = b.ok(j)
            #expect(try r.warnings.contains(note(r.clip)), "\(r.all)")
            b.ok(["op": "move", "clip": .string(r.clip), "lane": "front"])
            #expect(!lines(b).contains("can't be seen"), "\(lines(b))")
            b.ok(["op": "undo"]); b.ok(["op": "undo"])
        }
        // For a part of its time, and by two pictures that join on to each other. At its edge nobody misses it.
        let long = b.ok(["op": "add_text", "text": "Long", "at": 3, "duration": 6, "lane": 1])
        #expect(try long.warnings == [note(long.clip, " from 0:04.00 to 0:08.00")], "\(long.all)")
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "add_text", "text": "Edge", "at": 7, "duration": 3, "lane": 1]).warnings.isEmpty)
        b.ok(["op": "undo"])
        let next = b.ok(["op": "add_solid", "color": "black", "at": 8, "duration": 2, "lane": 2]).clip, both = b.ok(["op": "add_text", "text": "Both", "at": 5, "duration": 5, "lane": 1])
        #expect(both.warnings.contains { $0.contains("“Both” can't be seen: \(over) “beach” and \(next) “Solid” lie in front of it and fill the frame.") }, "\(both.all)")
        b.ok(["op": "delete_clips", "clip": .string(both.clip)])
        // Once is enough: the next edit says nothing about it. In a batch it is told at the end, when it is still so then.
        #expect(!b.ok(["op": "set", "clip": "c1", "color": "navy"]).all.contains("can't be seen"))
        let low: JSON = ["op": "add_text", "text": "Low", "at": 5, "duration": 1, "lane": 1]
        #expect(b.ok(["op": "batch", "commands": [low, ["op": "set", "clip": "c1", "color": "red"]]]).all.components(separatedBy: "“Low” can't be seen").count == 2)
        b.ok(["op": "undo"])
        #expect(!b.ok(["op": "batch", "commands": [low, ["op": "move", "clip": "$1.clip", "lane": "front"]]]).all.contains("can't be seen"))
        b.ok(["op": "undo"])
        // The lane above all others can be locked or hidden: then it goes on the next one.
        for shut in ["locked", "hidden"] {
            b.ok(["op": "set_lane", "lane": 3, .init(shut): true])
            let k = b.ok(low).clip
            b.ok(["op": "move", "clip": .string(k), "lane": "front"])
            #expect(try b.clip(k).lane == 4 && !lines(b).contains("can't be seen"), "\(shut): \(lines(b))")
            for _ in 0..<3 { b.ok(["op": "undo"]) }
        }
        // A picture of the main lane is laid over on purpose, but not when it goes behind the others. Words on it never are.
        let back = b.ok(["op": "move", "clip": "c3", "lane": "back"])
        #expect(back.warnings.contains { $0.hasPrefix("c3 “Solid” can't be seen: ") }, "\(back.all)")
        b.ok(["op": "undo"])
        b.ok(["op": "move", "clip": "c6", "after": "c1", "lane": 0])
        let laid = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "at": 2, "duration": 2, "lane": 1])
        #expect(laid.warnings.contains { $0.hasPrefix("c6 “Hello” can't be seen: \(laid.clip) “beach” lies in front of it") && $0.hasSuffix("The clips after it on the main lane start earlier then.") } && !laid.all.contains("c1 “Solid” can't be seen"), "\(laid.all)")
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        // A group hides as much as what is in it, a half-clear color doesn't.
        b.ok(["op": "delete_clips", "clip": .string("\(over), \(next)")])
        let clear = b.ok(["op": "add_solid", "color": "#00000080", "at": 4, "duration": 4, "lane": 2]).clip
        #expect(!b.ok(low).all.contains("can't be seen"))
        b.ok(["op": "set", "clip": .string(clear), "color": "black"])
        let group = b.ok(["op": "group", "clip": .string(clear)])
        #expect(lines(b).contains("“Low” can't be seen: \(group.clip) “Group” lies in front of it") && !group.all.contains("can't be seen"), "\(lines(b)) \(group.all)")
        // What was hidden for half of its time is told again when nothing of it is left. The moment between two pictures helps nobody.
        let half = b.ok(["op": "add_text", "text": "Half", "at": 3, "duration": 2, "lane": 1]), rest = b.ok(["op": "add_solid", "color": "black", "at": 3, "duration": 0.9, "lane": 3])
        #expect(half.all.contains("“Half” can't be seen from 0:04.00 to 0:05.00") && rest.warnings.contains { $0.contains("“Half” can't be seen: \(rest.clip) “Solid” and \(group.clip) “Group” lie in front of it") }, "\(half.all) \(rest.all)")
    }

    /// A group that holds only sounds hides behind nothing, and nothing in it ends too late or too early for a picture.
    @Test func aGroupOfSoundsIsNoPicture() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": 9]).clip, voice = b.ok(["op": "add_clip", "media": .string(Material.voice.path), "at": 1, "duration": 5]).clip
        func silent(_ r: CommandResult) { let all = r.all + lines(b); for s in ["can't be seen", "last picture", "before the picture", "other lanes"] { #expect(!all.contains(s), "\(s): \(all)") } }
        let group = b.ok(["op": "group", "clip": .string("\(song), \(voice)")])
        silent(group)
        silent(b.ok(["op": "move", "clip": .string(group.clip), "lane": 2]))
        #expect(!b.ok(["op": "render_frame", "at": 2, "width": 64]).message.contains("(comp)") && !b.ok(["op": "contact_sheet", "count": 2]).message.contains(group.clip))
        let outer = b.ok(["op": "group", "clip": .string(group.clip)])
        silent(outer)
        silent(b.ok(["op": "set", "clip": .string(voice), "duration": 4]))
        // With a picture in it, it is one.
        b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "comp": .string(try b.clip(outer.clip).comp ?? "?"), "at": 0, "duration": 9, "lane": 1])
        #expect(b.ok(["op": "move", "clip": .string(outer.clip), "lane": -2]).all.contains("can't be seen"))
    }

    /// Music and a grade for all of it, when the video got longer since.
    @Test func whatEndsBeforeThePicture() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_adjustment", "effect": "vignette"])
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": 10, "fadeOut": 1])
        #expect(!lines(b).contains("before the picture"), "\(lines(b))")
        b.ok(["op": "set", "clip": "c5", "duration": 4])
        let m = lines(b), fixes = m.split(separator: "\n").compactMap { $0.components(separatedBy: "→ ").dropFirst().first }.compactMap { s in s.firstIndex(of: "{").flatMap { i in (try? JSON.parse(Data(s[i...].utf8)).object)?.merging(["op": .string(s[..<i].trimmingCharacters(in: .whitespaces))]) { a, _ in a } } }
        #expect(m.hasPrefix("Nothing is broken") && m.contains("“Vignette” ends at 0:10.00, 2 s before the picture, which looks different from there on.") && m.contains("“song” ends at 0:10.00, 2 s before the picture.") && fixes.count == 2, "\(m)")
        for f in fixes { b.ok(.object(f)) }
        // (The song still fades out where it ends now. Trimmed, it had kept its fade where the video had ended before.)
        #expect(try b.comp.clips.first { $0.kind == .audio }.map { [$0.duration, $0.prop("fadeOut").value.number] } == [12, 1])
        #expect(!lines(b).contains("before the picture"), "\(lines(b))")
        // A song that is shorter than all the pictures: that is said when it comes in, with what would fit.
        let c = try Bench.trip()
        c.ok(["op": "add_clip", "media": [.string(Material.sunset.path), .string(Material.tower.path), .string(Material.wall.path)], "duration": 12])
        let r = c.ok(["op": "add_clip", "media": .string(Material.song.path)]), row = try c.comp.clips.filter { $0.lane == 0 }.map(\.id)
        #expect(r.warnings.contains { $0.contains("12 s before the picture, and its file isn't longer.") && $0.hasSuffix("→ trim {\"clip\": \"\(row.joined(separator: ", "))\", \"duration\": 8}") }, "\(r.all)")
    }
}
