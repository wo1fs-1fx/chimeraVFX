import AVFoundation
@testable import EditAgent
import EditCore
import EditRender
import Foundation
import Testing

/// A whole edit the way an agent makes one, up to the file that people see.
@Lane2 struct EndToEndTests {
    /// What is really in an exported file.
    private struct Film {
        let seconds: Double, size: CGSize, rate: Float, loudness: Float, asset: AVURLAsset

        init(_ url: URL) throws {
            asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let late = Late<(Double, CGSize, Float)>(), a = asset, done = DispatchSemaphore(value: 0)
            Task.detached {
                if let v = try? await a.loadTracks(withMediaType: .video).first, let (s, r) = try? await v.load(.naturalSize, .nominalFrameRate), let d = try? await a.load(.duration) { late.value = (d.seconds, s, r) }
                done.signal()
            }
            done.wait()
            let v = try #require(late.value)
            (seconds, size, rate) = v
            let f = try AVAudioFile(forReading: url), b = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)))
            try f.read(into: b)
            let n = Int(b.frameLength), p = try #require(b.floatChannelData)[0]
            loudness = (0..<n).reduce(Float(0)) { max($0, abs(p[$1])) }
        }

        func picture(at t: Double) throws -> Glance {
            let g = AVAssetImageGenerator(asset: asset)
            g.requestedTimeToleranceBefore = .zero
            g.requestedTimeToleranceAfter = .zero
            return try #require(Glance(try g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil)))
        }
    }

    @Test func fromFilesToAFilm() throws {
        let b = Bench(), out = b.folder.appendingPathComponent("Summer.mp4"), files: [URL] = [Material.beach, Material.street, Material.sunset, Material.tower]
        b.id = try #require(b.ok(["op": "create_project", "name": "Summer", "width": 640, "height": 360, "fps": 30]).project)
        // One call for the montage, one batch for what makes it a video of its own.
        let made = b.ok(["op": "cut_to_beat", "music": .string(Material.song.path), "media": .list(files.map(\.path)), "duration": 6])
        #expect(made.clips.count >= 3, "\(made.message)")
        b.ok(["op": "batch", "ops": [
            ["op": "add_title", "title": "Clean Title", "texts": ["Summer", "at the sea"], "at": 0.3, "duration": 2.5],
            ["op": "add_effect", "clip": "main lane", "effect": "film grain"],
            ["op": "add_transition", "clip": .string(made.clips[1]), "transition": "crossfade", "duration": 0.4],
            ["op": "add_captions", "captions": [["start": 3, "end": 4.6, "text": "The first morning"]]],
            ["op": "apply_look", "clip": "all", "look": "Golden Reel", "strength": 60],
        ]])
        let c = try b.comp
        #expect(b.ok(["op": "check"]).message.hasPrefix("Nothing is broken"), "\(b.run(["op": "check"]).message)")
        #expect(b.ok(["op": "contact_sheet"]).picture.map { $0.count > 5000 && $0.count < 1_000_000 } == true)

        let r = b.ok(["op": "export_video", "file": .string(out.path), "wait": 100])
        #expect(r.data["state"]?.text == "done" && r.message.contains(out.path), "\(r.message)")
        let film = try Film(out)
        #expect(abs(film.seconds - c.duration) < 0.1 && film.size == CGSize(width: 640, height: 360) && abs(film.rate - 30) < 0.5, "\(film.seconds) s, \(film.size), \(film.rate) fps")
        #expect(film.loudness > 0.05 && film.loudness <= 1)
        // What the renderer draws is what is in the file: nothing is black, and the moments differ from each other.
        for t in [0.5, 1.5, 3.5] {
            let drawn = try #require(Glance(try b.engine.tools.frame(b.project, b.project.main, at: t, side: 640).image)), seen = try film.picture(at: t)
            #expect(seen.mean > 0.05 && seen.change(to: drawn) < 0.05, "at \(t): \(seen.change(to: drawn))")
        }
        #expect(try film.picture(at: 0.5).change(to: film.picture(at: 1.5)) > 0.02, "\(made.message)")
        // All of it can be taken back, step by step.
        for _ in 0..<2 { b.ok(["op": "undo"]) }
        #expect(try b.comp.clips.isEmpty)
    }

    /// Asked for without waiting, an export says how it stands. Only one that has another before it waits for that.
    @Test func exportsInARow() throws {
        let b = try Bench.full()
        let r = ["a.mp4", "b.mp4"].map { b.ok(["op": "export_video", "file": .string(b.folder.appendingPathComponent($0).path), "wait": 0]) }
        for x in r { b.engine.exports.cancel(x.data["export"]?.text ?? "") }
        #expect(!r[0].message.contains("waits for") && r[1].message.contains("waits for the one before it"), "\(r.map(\.message))")
        // While one is waited for the others go on, and that is what is told about them then.
        let two = ["c.mp4", "d.mp4"].map { b.ok(["op": "export_video", "file": .string(b.folder.appendingPathComponent($0).path), "size": "25%", "to": 0.5, "wait": 0]) }, last = b.ok(["op": "export_status", "wait": 60]).message
        for x in two { #expect(!last.contains("\(x.data["export"]?.text ?? "?") is running") && b.engine.exports[x.data["export"]?.text ?? ""]?.isOver == true, "\(last)") }
        // A project stays until its last export is done: without its files the rest of it would be empty.
        let id = b.ok(["op": "export_video", "file": .string(b.folder.appendingPathComponent("e.mp4").path), "size": "4k", "wait": 0]).data["export"]?.text ?? ""
        b.no(["op": "delete_project"], "“Trip” is being exported", #"export_status {"export": "\#(id)", "wait": 40}"#, #"cancel_export {"export": "\#(id)"}"#)
        b.ok(["op": "cancel_export", "export": .string(id)])
        b.ok(["op": "delete_project"])
    }

    /// Named by its project or its file an export is stopped, and never that of another project.
    @Test func whoseExportIsStopped() throws {
        let b = try Bench.full(), other = b.ok(["op": "create_project", "name": "Other"]).data["project"]?.text ?? ""
        b.ok(["op": "add_solid", "project": .string(other), "color": "red", "duration": 4])
        let ids = [("trip", "a.mp4"), (other, "b.mp4")].map { p, f in b.ok(["op": "export_video", "project": .string(p), "file": .string(b.folder.appendingPathComponent(f).path), "size": "4k", "wait": 0]).data["export"]?.text ?? "" }
        func over() -> [Bool] { ids.map { b.engine.exports[$0]?.isOver ?? true } }
        for (name, w) in [("project", "nowhere"), ("export", "zzzz"), ("file", "c.mp4"), ("project", "b.mp4")] {
            b.no(["op": "cancel_export", .init(stringLiteral: name): .string(w)], "Nothing was stopped: no export of “\(w)” is running. To stop “Trip” (a.mp4): cancel_export {\"export\": \"\(ids[0])\"}. To stop “Other” (b.mp4): cancel_export {\"export\": \"\(ids[1])\"}.")
        }
        #expect(over() == [false, false])
        b.ok(["op": "cancel_export", "file": "b.mp4"])
        #expect(over() == [false, true] && b.ok(["op": "cancel_export", "project": .string(other)]).message.hasPrefix("Nothing to stop. ") && over() == [false, true])
        b.ok(["op": "cancel_export", "name": "Trip"])
        #expect(over() == [true, true])
        b.no(["op": "cancel_export"], "No export is running.")
    }

    /// Sizes, parts, sound alone, moving pictures: what people ask for.
    @Test func otherKindsOfFiles() throws {
        let b = try Bench.full()
        func export(_ name: String, _ more: [String: JSON]) throws -> URL {
            let u = b.folder.appendingPathComponent(name)
            var j: [String: JSON] = ["op": "export_video", "file": .string(u.path), "wait": 100]
            for (k, v) in more { j[k] = v }
            let r = b.ok(.object(j))
            #expect(r.data["state"]?.text == "done", "\(name): \(r.message)")
            return URL(fileURLWithPath: r.data["file"]?.text ?? "")
        }
        // An ending that can't be written is put right, and “wait: true” waits until it is done.
        let file = try export("small.webm", ["from": 1, "to": 2, "size": "50%", "quality": "small", "fps": 15, "wait": true]), small = try Film(file)
        #expect(file.lastPathComponent == "small.mp4")
        #expect(abs(small.seconds - 1) < 0.1 && small.size == CGSize(width: 320, height: 180) && abs(small.rate - 15) < 0.5)
        let wav = try AVAudioFile(forReading: export("sound.wav", ["to": 1.5]))
        #expect(abs(Double(wav.length) / wav.processingFormat.sampleRate - 1.5) < 0.05)
        let gif = try #require(CGImageSourceCreateWithURL(export("loop.gif", ["from": 9, "to": 9.5, "size": "160x90"]) as CFURL, nil))
        #expect(CGImageSourceGetCount(gif) > 4)
        let frames = try FileManager.default.contentsOfDirectory(atPath: export("frames", ["format": "png", "to": 0.2, "size": "25%"]).path)
        #expect(frames.count == 6 && frames.allSatisfy { $0.hasSuffix(".png") })
        b.no(["op": "export_video", "size": "enormous"], "4k, 1080p")
    }

    /// Files that have to fit into a message: never larger than asked for, and smaller pictures before ugly ones.
    @Test func filesOfALimitedSize() throws {
        let b = try Bench.trip(width: 1920, height: 1080)
        b.ok(["op": "add_generator", "generator": "tvStatic", "duration": 3])
        // (Nothing is harder for an encoder than pure noise.)
        for (mb, small) in [(12.0, false), (4, true), (0.6, true)] {
            let u = b.folder.appendingPathComponent("\(mb).mp4"), r = b.ok(["op": "export_video", "file": .string(u.path), "max_mb": .number(mb), "wait": 100]), size = try MediaProbe.inspect(u)
            #expect(try Double(Data(contentsOf: u).count) <= mb * 1_000_000 && Double(size.width) / Double(size.height) == 1920 / 1080, "\(r.message)")
            #expect((size.width < 1920) == small && r.warnings.contains { $0.contains("small enough") } == small, "\(mb): \(size.width), \(r.warnings)")
        }
        b.no(["op": "export_video", "max_mb": 0.001], "don't fit into a file")
        b.no(["op": "export_video", "max_mb": 5, "format": "gif"], "works for mp4 and hevc")
        b.no(["op": "export_video", "max_mb": -1], "how many megabytes")
    }
}
