import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import VFXAgent
import VFXCore

/// A montage from files that aren't in the project yet: they have no ids to tell them apart by.
struct MontageTests {
    @Test func filesStraightFromTheDisk() throws {
        let b = try Bench.trip()
        b.ok(["op": "cut_to_beat", "music": .string(Material.song.path), "media": [.string(Material.beach.path), .string(Material.sunset.path)], "duration": 6])
        let p = try b.project, shots = p.mainComp.clips.filter { $0.lane == 0 }
        #expect(p.media.count == 3 && Set(p.media.map(\.id)).count == 3)
        #expect(Set(shots.compactMap { p.item($0.media)?.path }) == [Material.beach.path, Material.sunset.path])
        #expect(p.mainComp.clips.contains { $0.kind == .audio && p.item($0.media)?.path == Material.song.path })
    }

    /// What somebody set on the song stays when a montage lays it anew, a locked one isn't taken away, and two songs at once are told.
    @Test func theSongStaysAsItWasSet() throws {
        let b = try Bench.trip(), files: JSON = [.string(Material.beach.path), .string(Material.sunset.path)], song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": 9]).clip
        func music() throws -> Clip { try #require(b.comp.clips.last { $0.kind == .audio }) }
        b.ok(["op": "set", "clip": .string(song), "set": ["volume": 40, "fadeOut": 1, "locked": true]])
        b.no(["op": "cut_to_beat", "media": files, "duration": 4], "\(song) “song” is locked, so this montage can't take its place. Unlock it: set {")
        #expect(try music().id == song)
        b.ok(["op": "set", "clip": .string(song), "set": ["locked": false]])
        let r = b.ok(["op": "cut_to_beat", "media": files, "duration": 4]), new = try music()
        #expect(new.id != song && new.prop("volume").value.number == 40 && new.prop("fadeOut").value.number == 1)
        #expect(r.warnings.contains("\(new.id) “song” took the place of \(song) “song” and has its “fadeOut” and “volume”.") && !r.all.contains("as they are"), "\(r.all)")
        // Once more in its place, now with a length of its own for the fade.
        b.ok(["op": "set", "clip": .string(new.id), "set": ["fadeOut": 0.48]])
        let more = b.ok(["op": "cut_to_beat", "duration": 8]), last = try music()
        #expect(last.prop("volume").value.number == 40 && last.prop("fadeOut").value.number > 0.9 && more.warnings.contains("\(last.id) “song” has the “volume” of \(new.id) “song”."), "\(more.all)")
        // Behind the pictures, while the song goes on under all of it.
        b.ok(["op": "trim", "clip": .string(last.id), "in": 0, "duration": 20])
        let twice = b.ok(["op": "cut_to_beat", "media": files, "duration": 4, "replace": false]), end = try music()
        #expect(twice.warnings.contains { $0.hasPrefix("\(last.id) “song” plays at the same time as \(end.id) “song”") && $0.hasSuffix("To let it end where \(end.id) begins: trim {\"clip\": \"\(last.id)\", \"end\": \(end.start.short)}.") }, "\(twice.all)")
        // A picture that was made larger by hand isn't there “as it is”.
        let c = try Bench.trip(), shot = c.ok(["op": "add_clip", "media": files]).clip
        c.ok(["op": "set", "clip": .string(shot), "set": ["scale": 130]])
        c.no(["op": "cut_to_beat", "duration": 4], "would be seen twice", "\"replace\": true")
    }

    @Test func slowMotion() throws {
        let b = try Bench.trip()
        b.ok(["op": "cut_to_beat", "media": [.string(Material.beach.path)], "duration": 4, "speed": 0.5])
        let c = try b.comp, shots = c.clips.filter { $0.kind == .video && $0.lane == 0 }
        #expect(!shots.isEmpty && shots.allSatisfy { $0.speed == 0.5 && $0.sourceIn + $0.sourceDuration <= 6.05 } && abs(c.duration - 4) < 1)
        // What is too short for that gets slower still, rather than ending before the cut.
        b.no(["op": "cut_to_beat", "speed": 0], "speed")
    }

    /// Without a song there are no beats to go by, but it is cut as often as was asked for, and every file has its turn.
    @Test func withoutASong() throws {
        func shots(_ more: JSON...) throws -> [Clip] {
            let b = try Bench.trip()
            b.ok(.object(["op": "cut_to_beat", "media": [.string(Material.beach.path), .string(Material.street.path), .string(Material.sunset.path), .string(Material.tower.path)]].merging(more.reduce(into: [:]) { $0.merge($1.object ?? [:]) { $1 } }) { $1 }))
            return try b.comp.clips.filter { $0.lane == 0 }
        }
        #expect(try shots(["duration": 8, "every": 2]).count == 8 && shots(["duration": 8, "every": 4]).count == 4)
        #expect(try Set(shots(["duration": 2]).compactMap(\.media)).count == 4)
        // One that is a little short for its shot is slowed down, not left out.
        let long = try shots(["duration": 16, "every": 8])
        #expect(Set(long.compactMap(\.media)).count == 4 && long.contains { $0.kind == .video && $0.speed < 1 && $0.speed > 0.5 })
    }

    /// What has no room is named with the call that shows all of it: a longer montage, or shorter shots where a file is too short for its shot.
    @Test func whatHasNoRoomIsNamed() throws {
        func call(_ r: CommandResult, _ name: String) throws -> String {
            let w = try #require(r.warnings.first { $0.contains("“\(name)” had no room in it, so it isn't shown. To show all 3: ") }, "\(r.all)")
            return try String(#require(w.components(separatedBy: "To show all 3: ").last).dropLast())
        }
        let b = try Bench.trip(), files: JSON = [.string(Material.beach.path), .string(Material.sunset.path), .string(Material.tower.path)]
        let longer = try call(b.ok(["op": "cut_to_beat", "music": .string(Material.song.path), "media": files, "beats": 8]), "tower")
        #expect(longer.contains("\"duration\": 12, \"beats\": 8, \"replace\": true"), "\(longer)")
        let all = b.ok(.string(longer)), c = try b.comp
        #expect(Set(c.clips.filter { $0.lane == 0 }.compactMap(\.media)).count == 3 && !all.all.contains("no room"), "\(all.all)")
        // One of three seconds is too short for eight, whatever comes after it.
        let d = try Bench.trip(), short: JSON = [.string(Material.street.path), .string(Material.sunset.path), .string(Material.tower.path)]
        let r = d.ok(["op": "cut_to_beat", "music": .string(Material.song.path), "media": short, "beats": 16, "duration": 16]), fewer = try call(r, "street")
        #expect(r.data["files"] == 2, "\(r.all)")
        d.ok(.string(fewer))
        #expect(try Set(d.comp.clips.filter { $0.lane == 0 }.compactMap(\.media)).count == 3, "\(fewer)")
        // Behind others only this montage is taken back.
        d.ok(["op": "add_text", "text": "Hi", "at": 0, "duration": 1])
        #expect(d.ok(["op": "cut_to_beat", "beats": 16, "duration": 8, "replace": false]).warnings.contains { $0.contains(" had no room in it, so they aren't shown. To show all 3: undo, then cut_to_beat {") })
    }

    /// Made on the main lane, a montage doesn't throw that away for one who named a group, a clip, a lane or a time.
    @Test func anotherPlaceThanTheMainLane() throws {
        let b = try Bench.colors(), files: JSON = [.string(Material.beach.path), .string(Material.sunset.path)], group = b.ok(["op": "group", "clip": "c2", "name": "One"]).clip, before = try b.project
        for (name, value, place) in [("comp", "One", "inside of “One”"), ("group", JSON.string(group), "inside of “One”"), ("clip", "c2", "in place of only c2 “Solid”"), ("clip", .string(group), "in place of only \(group) “One”"), ("lane", 1, "on lane 1"), ("at", 4, "at 0:04.00")] {
            b.no(["op": "cut_to_beat", "media": files, "duration": 4, "replace": true, .init(stringLiteral: name): value], "Nothing was changed: cut_to_beat can't make a montage \(place). After all that is on the main lane: cut_to_beat {", "\"replace\": false}. In place of all of it (", "\"replace\": true}.")
            #expect(try b.project.isSaved(as: before), "\(name)")
        }
        // The main composition, all of its clips and its start are no other place.
        let r = b.ok(["op": "cut_to_beat", "media": files, "duration": 4, "replace": true, "comp": "main", "clip": "all", "at": 0])
        #expect(try !r.all.contains("“comp”") && b.comp.clip(group) == nil && b.comp.clip("c6") != nil, "\(r.all)")
    }

    // MARK: Pictures of other shapes

    /// Gray, with something red at the right that the eye goes to.
    private static let sign: URL = {
        let u = Material.folder.appendingPathComponent("sign.png"), w = 1280, h = 720
        if let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            g.setFillColor(CGColor(gray: 0.55, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
            g.setFillColor(CGColor(red: 0.95, green: 0.1, blue: 0.1, alpha: 1)); g.fillEllipse(in: CGRect(x: 980, y: 260, width: 200, height: 200))
            if let i = g.makeImage(), let d = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(d, i, nil); CGImageDestinationFinalize(d) }
        }
        return u
    }()

    /// Cropped to an upright frame, the sign stays in it, also when the picture is mirrored, turned or moves; and no edge of the picture comes in.
    @Test func cropsKeepWhatTheEyeGoesTo() throws {
        for more in [[:], ["flip": true], ["rotation": 180], ["motion": "Slow Push In"]] as [[String: JSON]] {
            let b = try Bench.trip(width: 360, height: 640)
            b.ok(["op": "add_clip", "file": .string(Self.sign.path), "duration": 2])
            if let m = more["motion"] { b.ok(["op": "apply_motion", "clip": "sign", "motion": m]) } else if !more.isEmpty { b.ok(["op": "set", "clip": "sign", "set": .object(more)]) }
            b.ok(["op": "fit_media", "clip": "sign", "style": "crop"])
            let p = try b.project
            for t in [0.1, 1.9] {
                let g = Self.pixels(try b.engine.tools.frame(p, p.main, at: t, side: 640).image), red = g.filter { $0.r > 150 && $0.g < 90 }
                #expect(red.count * 100 > g.count, "\(more) at \(t): \(red.count) of \(g.count)")
                #expect(!g.contains { $0.r < 40 && $0.g < 40 }, "\(more) at \(t): there is black")
            }
        }
    }

    private static func pixels(_ i: CGImage) -> [(r: Int, g: Int)] {
        let w = 90, h = 160
        var d = [UInt8](repeating: 0, count: w * h * 4)
        guard let g = CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        g.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return stride(from: 0, to: d.count, by: 4).map { (Int(d[$0]), Int(d[$0 + 1])) }
    }

    /// Whole pictures with something soft behind them, or cropped even where little of them is left.
    @Test func montagesFillTheFrameAsAsked() throws {
        for (fit, cropped) in [("crop", true), ("blur", false)] {
            let b = try Bench.trip(width: 360, height: 640)
            b.ok(["op": "cut_to_beat", "media": [.string(Self.sign.path), .string(Material.sunset.path)], "duration": 4, "fit": .string(fit)])
            let c = try b.comp, p = try b.project, shots = c.clips.filter { $0.lane == 0 && $0.kind == .image }
            #expect(!shots.isEmpty && shots.allSatisfy { ($0.fit == .fill) == cropped }, "\(fit)")
            #expect(shots.allSatisfy { k in !Structure.showsBars(k, p, c) }, "\(fit)")
        }
    }

    /// The frame of a project can have the shape of a picture, large enough for titles.
    @Test func theFrameOfAPicture() throws {
        let b = Bench()
        for (u, w, h) in [(Material.tower, 960, 1920), (Self.sign, 1920, 1080), (Material.street, 1080, 1920)] {
            let r = b.ok(["op": "create_project", "name": .string("Like \(u.lastPathComponent)"), "format": .string(u.path)])
            #expect(r.data["width"] == .num(w) && r.data["height"] == .num(h), "\(r.message)")
        }
        b.no(["op": "create_project", "name": "x", "format": "/nowhere/a.jpg"], "There is no file")
        b.no(["op": "create_project", "name": "x", "format": .string(Material.song.path)], "has no picture")
        // Words in a path are no formats.
        let square = FileManager.default.temporaryDirectory.appendingPathComponent("square-\(UUID().uuidString)/vertical 1-1.\(Material.tower.pathExtension)")
        try FileManager.default.createDirectory(at: square.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: square.deletingLastPathComponent()) }
        try FileManager.default.copyItem(at: Material.tower, to: square)
        for path in [square.path, square.absoluteString] {
            let r = b.ok(["op": "create_project", "name": "x", "format": .string(path)])
            #expect(r.data["width"] == 960 && r.data["height"] == 1920, "\(r.message)")
        }
    }
}
