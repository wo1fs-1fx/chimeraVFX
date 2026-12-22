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
    }

    @Test func wordsOnBlackAreAStyle() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "teal", "duration": 4])
        b.ok(["op": "add_text", "text": "The End", "at": 4, "duration": 3])
        let m = lines(b)
        #expect(m.hasPrefix("No problems") && m.contains("on black until 0:07.00"), "\(m)")
    }

    @Test func blackBesideThePicture() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.sunset.path), .string(Material.tower.path)], "duration": 2])
        let row = try b.comp.clips.map(\.id), m = lines(b)
        #expect(m.contains("\(row[1]) “tower” leaves the frame black at the left and right") && m.contains("→ fit_media {\"clip\": \"\(row[1])\"}") && !m.contains(row[0]), "\(m)")
        // The command it names puts it right.
        b.ok(["op": "fit_media", "clip": .string(row[1])])
        #expect(lines(b).hasPrefix("No problems") && !lines(b).contains("black"), "\(lines(b))")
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
        #expect(!lines(b).contains("Beat Pulse") && b.ok(["op": "render_frame", "at": 1]).warnings.isEmpty, "\(lines(b))")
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
}
