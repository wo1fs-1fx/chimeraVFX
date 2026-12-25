@testable import EditAgent
import EditCore
import EditRender
import Foundation
import Testing

/// The Head for Chimera, run the way Chimera runs it: the request as JSON on its input, a folder for its files, the answer as its last line.
@Lane4 final class HeadTests {
    /// The one of the system first: it is the oldest that a Head may meet.
    nonisolated static let python = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first { FileManager.default.isExecutableFile(atPath: $0) }
    private let home = Bench.home.appendingPathComponent("head-\(UUID().uuidString)", isDirectory: true)
    private let head: ChimeraHead
    private var cache: URL { home.appendingPathComponent("Chimera/plugin-cache/chimeraedit", isDirectory: true) }

    init() throws {
        let fm = FileManager.default, media = home.appendingPathComponent("Movies/Harbour", isDirectory: true)
        head = ChimeraHead(chimera: home.appendingPathComponent("Chimera", isDirectory: true))
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent("Chimera"), withIntermediateDirectories: true)
        try head.add()
        for (u, name) in [(Material.beach, "Old_Lighthouse.mov"), (Material.street, "fish-market 02.mov"), (Material.song, "Blue Train.wav")] { try fm.copyItem(at: u, to: media.appendingPathComponent(name)) }
        try "# Clips and songs\n\(home.path)/Movies\n~/nowhere\n".write(to: head.mediaFolders, atomically: true, encoding: .utf8)
    }
    deinit { try? FileManager.default.removeItem(at: home) }

    private struct Answer {
        let code: Int32, answer: JSON, files: [URL], progress: [Double]
        var ok: Bool { code == 0 && answer["ok"]?.bool == true }
        var said: String { answer["summary"]?.text ?? answer["error"]?.text ?? "" }
    }

    /// - Parameter old: with settings by the app's old name.
    private func start(_ words: [String], input: String, into out: URL, tool: String? = nil, old: Bool = false) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: try #require(Self.python))
        p.arguments = ["-E", "-s", head.folder.appendingPathComponent("run.py").path] + words
        p.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory(), "PYTHONDONTWRITEBYTECODE": "1", "CHIMERA_OUT": out.path, "CHIMERA_CACHE": cache.path,
                         "CHIMERAEDIT_TOOL": tool ?? Bundle(for: Bench.self).bundleURL.deletingLastPathComponent().appendingPathComponent("chimeraedit").path, "CHIMERAEDIT_HOME": home.appendingPathComponent("app").path]
        if old { p.environment = Dictionary(uniqueKeysWithValues: p.environment!.map { ($0.key.replacingOccurrences(of: "CHIMERAEDIT_", with: "CHIMERAVFX_"), $0.value) }) }
        p.currentDirectoryURL = out
        // Files, not pipes: nothing has to be read while it runs.
        for (name, text) in [("in", input), ("said", ""), ("steps", "")] { try text.write(to: out.appendingPathExtension(name), atomically: true, encoding: .utf8) }
        p.standardInput = try FileHandle(forReadingFrom: out.appendingPathExtension("in"))
        p.standardOutput = try FileHandle(forWritingTo: out.appendingPathExtension("said"))
        p.standardError = try FileHandle(forWritingTo: out.appendingPathExtension("steps"))
        try p.run()
        return p
    }

    private func folder() throws -> URL {
        let out = home.appendingPathComponent("out-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        return out
    }

    private func answer(_ p: Process, _ out: URL) throws -> Answer {
        p.waitUntilExit()
        let said = try String(contentsOf: out.appendingPathExtension("said"), encoding: .utf8), steps = try String(contentsOf: out.appendingPathExtension("steps"), encoding: .utf8)
        let j = try JSON.parse(Data((said.split(separator: "\n").last.map(String.init) ?? "").utf8))
        let files = (j["files"]?.array ?? []).compactMap { $0["path"]?.text }
        // What isn't in the answer isn't left behind.
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: out.path)) == Set(files), "\(steps)")
        return Answer(code: p.terminationStatus, answer: j, files: files.map(out.appendingPathComponent), progress: steps.split(separator: "\n").compactMap { (try? JSON.parse(Data($0.utf8)))?["fraction"]?.double })
    }

    private func ask(_ words: String, picture: URL? = nil, options: JSON = [:], tool: String? = nil) throws -> Answer {
        let out = try folder()
        var j: [String: JSON] = ["request": .string(words), "options": options, "return": "files"]
        if let picture { j["image"] = ["name": .string(picture.lastPathComponent), "data_base64": .string(try Data(contentsOf: picture).base64EncodedString())] }
        return try answer(start([out.path], input: JSON.object(j).string(), into: out, tool: tool), out)
    }

    private func probe(_ u: URL?) throws -> MediaItem { try Bench().engine.tools.probe(try #require(u).path) }

    // MARK: Whether it can run

    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func sayingWhatIsThere() throws {
        func probe(_ tool: String? = nil, old: Bool = false) throws -> JSON {
            let out = try folder(), p = try start(["--probe"], input: "", into: out, tool: tool, old: old)
            p.waitUntilExit()
            return try JSON.parse(Data(contentsOf: out.appendingPathExtension("said")))
        }
        let here = try probe()
        #expect(here["have"]?.bool == true && here["missing"]?.array?.isEmpty == true)
        // Only folders that are there, and nothing of a home folder but them.
        let read = here["sandbox"]?["read"]?.strings ?? []
        #expect(read.contains(home.path + "/Movies") && !read.contains { $0.hasSuffix("nowhere") || $0 == home.path } && Set(read).count == read.count)
        #expect(try probe(old: true) == here)
        let gone = try probe("/nowhere/chimeraedit")
        #expect(gone["have"]?.bool == false && gone["missing"]?.strings?.joined().contains("Applications") == true)
    }

    // MARK: Jobs

    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func aPictureComesToLifeAndChanges() throws {
        // The small model that fills in the options has made up a song and a length.
        let first = try ask("make this a 2 second vertical clip, slow push in, VHS look, and write SALE on it", picture: Material.sunset, options: ["title": "SALE", "music": "Happy Song", "seconds": 30, "look": "VHS"])
        #expect(first.ok && first.files.map(\.lastPathComponent) == ["sale.mp4"], "\(first.said)")
        let film = try probe(first.files.first)
        #expect(film.kind == .video && film.width == 1080 && film.height == 1920 && abs(film.duration - 2) < 0.1)
        for w in ["vertical", "VHS Tape", "Slow Push In", "“SALE”"] { #expect(first.said.contains(w), "\(w) is missing in: \(first.said)") }
        #expect(!first.said.contains("Happy") && first.progress.last == 1 && first.progress == first.progress.sorted())
        // The next message is about the same video.
        let second = try ask("now in black and white, and 1 second long"), long = try probe(second.files.first).duration
        #expect(second.ok && second.said.contains("Black & White") && second.said.contains("“SALE”") && abs(long - 1) < 0.1, "\(second.said)")
        // The person goes on with it in the editor: a project of their own, with the picture, whatever becomes of the Head's things.
        #expect(head.videos.map(\.name) == ["SALE", "SALE"])
        let b = Bench(), mine = try head.take(try #require(head.videos.first).id, into: b.store)
        try FileManager.default.removeItem(at: cache.appendingPathComponent("pictures"))
        #expect(mine.media.map(\.path) == ["asset:sunset.jpg"] && mine.mainComp.clips.contains { $0.says == "SALE" })
        #expect(try Glance(#require(b.engine.tools.frame(b.store.load(mine.id), mine.main, at: 0.5, side: 320).image))?.mean ?? 0 > 0.05)
        // A look alone makes a picture.
        let third = try ask("oil painting", picture: Material.tower)
        #expect(third.ok && third.files.map(\.pathExtension) == ["png"] && third.said.contains("Oil Paint"), "\(third.said)")
    }

    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func aTitleFromWordsAlone() throws {
        let r = try ask("a 2 second intro that says HARBOUR in chrome letters over a starfield", options: ["title": "HARBOUR", "clips": "harbour.mp4"])
        #expect(r.ok && r.files.map(\.lastPathComponent) == ["harbour.mp4"] && r.said.contains("“HARBOUR” in Chrome Y2K") && r.said.contains("Starfield"), "\(r.said)")
        let film = try probe(r.files.first)
        #expect(film.width == 1920 && film.height == 1080 && abs(film.duration - 2) < 0.1)
        // The length isn't the name of a lettering.
        #expect(try ask("a 1 second neon title that says HALLO").said.contains("1-second title: “HALLO” in Neon Sign"))
    }

    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func aMontageOfClipsNamedInTheWords() throws {
        let r = try ask("a 4 second square montage of my old lighthouse and fish market clips to blue train")
        #expect(r.ok && r.said.contains("montage of 2 clips") && r.said.contains("cut to “Blue Train”") && r.progress == r.progress.sorted(), "\(r.said)")
        let film = try probe(r.files.first)
        #expect(film.width == 1080 && film.height == 1080 && film.hasAudio && abs(film.duration - 4) < 1)
        // A song that isn't there: made without it, and said so.
        let no = try ask("the first second of my old lighthouse clip with the song Red Bus under it")
        #expect(no.ok && no.said.contains("“Red Bus”") && no.said.contains("media-folders.txt"), "\(no.said)")
        // A clip that isn't there: nothing sensible is left.
        let lost = try ask("a montage of my windmill and seagull clips")
        #expect(lost.code == 2 && lost.said.contains("“windmill” or “seagull”") && lost.said.contains("Movies") && lost.said.contains("media-folders.txt") && !lost.said.contains("Lighthouse"), "\(lost.said)")
    }

    /// A chat as people write it: clips put together as they are, then changed, and then something else altogether.
    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func oneWishAfterTheOther() throws {
        let both = try ask("put fish-market 02.mov and Old_Lighthouse.mov together with rain and the word HARBOUR"), film = try probe(both.files.first)
        #expect(both.ok && both.said.contains("9-second video of 2 clips") && both.said.contains("“HARBOUR”") && abs(film.duration - 9) < 0.1, "\(both.said)")
        // “It” is what is written there: a video has no top.
        #expect(try ask("put it at the top").ok)
        let turned = try ask("the second clip first, but with snow and without the text, 2 seconds")
        #expect(turned.ok && turned.said.contains("Snow") && !turned.said.contains("HARBOUR") && turned.said.contains("in this order: “Old_Lighthouse” and “fish-market 02”"), "\(turned.said)")
        #expect(try ask("the fifth clip first").said == "The last video has only 2 clips.")
        // “Sin” is Spanish for “without”, but not here.
        #expect(try ask("a montage of my sin city clips").said.contains("“sin city”"))
        // This isn't about the clips any more.
        let new = try ask("a 1 second christmas video that says Merry Christmas")
        #expect(new.ok && new.said.contains("title: “Merry Christmas”") && !new.said.contains("clips"), "\(new.said)")
    }

    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func partsAndRepeats() throws {
        let r = try ask("cut out the part from 1 to 5 seconds of my old lighthouse clip, play it twice and fade out"), film = try probe(r.files.first)
        #expect(r.ok && r.said.contains("without what was from 1 to 5 seconds, 2 times in a row, fading out") && abs(film.duration - 4) < 0.1, "\(r.said)")
        let german = try ask("Mach ein Video aus fish-market 02.mov, 1 Sekunde, schwarz-weiß, mit dem Text FISCH")
        #expect(german.ok && german.said.contains("1-second") && german.said.contains("Black & White") && german.said.contains("“FISCH”"), "\(german.said)")
        // What it can't do is said, rather than a copy of the clip made.
        let no = try ask("add subtitles to my old lighthouse clip")
        #expect(!no.ok && no.said.contains("Captions") && no.files.isEmpty, "\(no.said)")
    }

    /// One bad file doesn't spoil the others, and the answer counts what is really in it.
    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func aDamagedClipAmongOthers() throws {
        try Data(repeating: 7, count: 9000).write(to: home.appendingPathComponent("Movies/Harbour/broken.mov"))
        let r = try ask("a 1 second montage of my harbour clips")
        #expect(r.ok && r.said.contains("montage of 2 clips") && r.said.contains("“broken” can't be read, so I left it out."), "\(r.said)")
    }

    /// What is missing in a project is an empty place in its video. Nobody should have to find that out by watching.
    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func aProjectWithAMissingFile() throws {
        let b = Bench(), projects = home.appendingPathComponent("app/Projects"), id = "harbour-days"
        b.ok(["op": "create_project", "name": "Harbour Days", "id": .string(id), "width": 320, "height": 180])
        b.ok(["op": "add_clip", "project": .string(id), "media": .string(Material.street.path), "duration": 1])
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        var p = try b.store.load(id)
        (p.media[0].path, p.media[0].bookmark) = ("/Volumes/Gone/street.mov", nil)
        try ProjectFile.encode(p).write(to: projects.appendingPathComponent(id + ".json"))
        let r = try ask("export my project harbour days")
        #expect(r.ok && r.said.contains("Your project “Harbour Days”") && r.said.contains("“street” of it can't be read from here") && r.said.contains("media-folders.txt"), "\(r.said)")
    }

    /// Each undo goes one version further back, until there is none.
    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func undoGoesOnAndOn() throws {
        #expect(try ask("a 1 second intro that says HI").ok && ask("make it square").ok && ask("now in black and white").said.contains("Black & White"))
        let one = try ask("undo the last change to the video"), two = try ask("undo the last change to the video"), three = try ask("undo the last change to the video")
        #expect(one.ok && one.said.contains("square") && !one.said.contains("Black & White"), "\(one.said)")
        #expect(two.ok && !two.said.contains("square"), "\(two.said)")
        #expect(three.code == 2 && three.said.contains("no earlier version"), "\(three.said)")
    }

    /// A clip named afterwards is seen, also when the last video had none, and what can't be done is said.
    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func aClipForATitleAndNothingLeft() throws {
        #expect(try ask("a 1 second intro that says HI").ok)
        let r = try ask("now with my old lighthouse clip behind it")
        #expect(r.ok && r.said.contains("“Old_Lighthouse” as a 1-second video") && r.said.contains("“HI”"), "\(r.said)")
        let none = try ask("my old lighthouse clip without the last 30 seconds")
        #expect(none.code == 2 && none.said.contains("nothing would be left"), "\(none.said)")
        // Half an emoji, as it is left where a chat cuts a message.
        let out = try folder(), half = try answer(start([out.path], input: #"{"request": "a 1 second intro that says HALLO \ud83d", "options": {}}"#, into: out), out)
        #expect(half.ok && half.said.contains("“HALLO”"), "\(half.said)")
    }

    /// What can't be tidied up afterwards is no reason to say that the video isn't made.
    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func tidyingUpDoesNotFail() throws {
        let fm = FileManager.default, old = cache.appendingPathComponent("pictures/old"), picture = old.appendingPathComponent("a.png")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try "x".write(to: picture, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9000)], ofItemAtPath: picture.path)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: old.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: old.path) }
        let r = try ask("a 1 second intro that says HI")
        #expect(r.ok && r.files.count == 1, "\(r.said)")
    }

    /// A song goes under a project of the person's as well, right away or later, and one that can't be read is told.
    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func aSongForAProject() throws {
        let b = Bench(), projects = home.appendingPathComponent("app/Projects")
        b.ok(["op": "create_project", "name": "Harbour Days", "id": "harbour-days", "width": 320, "height": 180])
        b.ok(["op": "add_solid", "project": "harbour-days", "color": "red", "duration": 1])
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: b.store.file("harbour-days"), to: projects.appendingPathComponent("harbour-days.json"))
        let r = try ask("export my project harbour days with my song Blue Train")
        #expect(try r.ok && r.said.contains("“Blue Train” under it") && probe(r.files.first).hasAudio, "\(r.said)")
        #expect(try ask("without music").ok)
        let later = try ask("add the song Blue Train to it")
        #expect(later.ok && later.said.contains("“Blue Train” under it"), "\(later.said)")
        try Data(repeating: 7, count: 9000).write(to: home.appendingPathComponent("Movies/Harbour/Noise Tune.m4a"))
        let bad = try ask("the first second of my old lighthouse clip with my song Noise Tune")
        #expect(bad.ok && bad.said.contains("“Noise Tune” can't be read, so there is no music."), "\(bad.said)")
    }

    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func whatCanBeWrong() throws {
        let out = try folder(), noJSON = try answer(start([out.path], input: "{", into: out), out)
        #expect(noJSON.code == 2 && noJSON.answer["ok"]?.bool == false)
        let text = home.appendingPathComponent("notes.txt")
        try "no picture".write(to: text, atomically: true, encoding: .utf8)
        #expect(try ask("make it black and white", picture: text).said.contains("no picture"))
        let torn = home.appendingPathComponent("torn.jpg"), whole = try Data(contentsOf: Material.sunset)
        try (whole.prefix(200) + Data(count: max(0, whole.count - 200))).write(to: torn)
        #expect(try ask("make it black and white", picture: torn).said.hasPrefix("The attached picture can't be read"))
        // Chimera stops a job: it ends at once and leaves nothing.
        let long = try folder(), p = try start([long.path], input: #"{"request": "a 60 second intro that says WAIT", "options": {}}"#, into: long)
        Thread.sleep(forTimeInterval: 1.5)
        let since = Date()
        p.terminate()
        let stopped = try answer(p, long)
        #expect(stopped.code == 1 && stopped.said == "Stopped." && Date().timeIntervalSince(since) < 6)
    }

    /// Another program can stop the graphics processor in the middle of a video. Then only the video is made again, not the edits.
    @Test(.enabled(if: HeadTests.python != nil, "needs python3")) func onceMoreWhenAVideoFails() throws {
        let tool = home.appendingPathComponent("tool"), real = Bundle(for: Bench.self).bundleURL.deletingLastPathComponent().appendingPathComponent("chimeraedit").path
        try """
        #!/bin/sh
        for list; do :; done
        if grep -q export_video "$list" && [ ! -e "$0.failed" ]; then
            touch "$0.failed"
            "\(real)" "$@" | sed 's/"ok" : true/"ok" : false/; s/"message" : "/&The export ran out of video memory. /'
            rm "$CHIMERA_OUT"/*.mp4
        else
            exec "\(real)" "$@"
        fi
        """.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let a = try ask("a tv static background that says AGAIN, 2 seconds", tool: tool.path)
        #expect(a.ok && a.files.count == 1 && a.said.contains("“TV Static” behind it") && FileManager.default.fileExists(atPath: tool.path + ".failed"), "\(a.said)")
        let p = try ProjectStore(folder: cache.appendingPathComponent("home/Projects")).load(try #require(head.videos.first).id)
        #expect(p.comps.flatMap(\.clips).filter { $0.effects.first?.type == "tvStatic" }.count == 1)
    }
}

/// The Head on its way into Chimera's folder, and out of it.
struct ChimeraHeadTests {
    private let fm = FileManager.default
    private let chimera = Bench.home.appendingPathComponent("chimera-\(UUID().uuidString)", isDirectory: true), source = Bench.home.appendingPathComponent("source-\(UUID().uuidString)", isDirectory: true)
    private var head: ChimeraHead { ChimeraHead(chimera: chimera, source: source) }

    init() throws {
        try fm.createDirectory(at: chimera, withIntermediateDirectories: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try offer("1.9.0", "print('new')")
    }

    private func offer(_ version: String, _ code: String) throws {
        for (name, text) in [("plugin.json", #"{"id": "chimeraedit", "version": "\#(version)"}"#), ("run.py", code), ("README.md", "Say what you want"), ("media-folders.txt", "~/Movies")] { try text.write(to: source.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    }
    private func there(_ name: String) -> String? { try? String(contentsOf: head.folder.appendingPathComponent(name), encoding: .utf8) }

    @Test func addedUpdatedAndRemoved() throws {
        #expect(head.state == .missing && head.hasChimera)
        try head.add()
        #expect(head.state == .ready && there("run.py") == "print('new')" && there("media-folders.txt") == "~/Movies")
        // An update brings all that is ours and keeps what is the person's.
        try "/Volumes/Clips".write(to: head.mediaFolders, atomically: true, encoding: .utf8)
        try "ask for rain".write(to: head.folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        #expect(head.state == .ready)
        try offer("1.10.0", "print('newer')")
        #expect(head.state == .older)
        try head.add()
        #expect(head.state == .ready && there("run.py") == "print('newer')" && there("media-folders.txt") == "/Volumes/Clips" && there("notes.txt") == "ask for rain")
        // Nothing is left beside it, not even under a name Chimera skips.
        #expect(try fm.contentsOfDirectory(atPath: chimera.appendingPathComponent("plugins").path) == ["chimeraedit"])
        // The same number with other contents is no longer the same; one from a newer app is fine.
        try offer("1.10.0", "print('fixed')")
        #expect(head.state == .older)
        try offer("1.2.0", "print('old')")
        #expect(head.state == .ready)
        let cache = chimera.appendingPathComponent("plugin-cache/chimeraedit/home", isDirectory: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try head.remove()
        #expect(head.state == .missing && !fm.fileExists(atPath: cache.path) && fm.fileExists(atPath: chimera.path))
        try head.remove()
    }

    /// A Head by somebody else in a folder of the same name isn't ours to replace or to take away.
    @Test func anothersHeadStays() throws {
        try fm.createDirectory(at: head.folder, withIntermediateDirectories: true)
        try #"{"id": "chimeraedit", "name": "My video helper", "version": "0.1.0"}"#.write(to: head.folder.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
        try "echo mine".write(to: head.folder.appendingPathComponent("run.py"), atomically: true, encoding: .utf8)
        #expect(head.state == .other("My video helper"))
        #expect(throws: CommandError.self) { try head.add() }
        #expect(throws: CommandError.self) { try head.remove() }
        #expect(there("run.py") == "echo mine" && there("README.md") == nil)
    }

    /// One from when the app was called chimeraVFX looks for that app. The new one takes its place, with what the person put there and the last videos.
    @Test func fromBeforeTheNewName() throws {
        let plugins = chimera.appendingPathComponent("plugins", isDirectory: true), old = plugins.appendingPathComponent("chimeravfx", isDirectory: true)
        let kept = chimera.appendingPathComponent("plugin-cache/chimeravfx", isDirectory: true), picture = kept.appendingPathComponent("chat/cat.png")
        func write(_ u: URL, _ text: String) throws { try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try text.write(to: u, atomically: true, encoding: .utf8) }
        for (name, text) in [("plugin.json", #"{"id": "chimeravfx", "name": "chimeraVFX", "version": "1.0.0"}"#), ("run.py", "print('old')"), ("media-folders.txt", "/Volumes/Clips"), ("notes.txt", "ask for rain")] {
            try write(old.appendingPathComponent(name), text)
        }
        try write(picture, "cat")
        var p = Project(id: "cat", name: "Cat", width: 64, height: 64, fps: 30)
        p.media = [MediaItem(id: "m1", name: "cat.png", kind: .image, path: picture.path)]
        try ProjectStore(folder: kept.appendingPathComponent("home/Projects", isDirectory: true)).save(p)
        #expect(head.state == .older && head.videos.map(\.id) == ["cat"] && fm.contents(atPath: head.mediaFolders.path) == Data("/Volumes/Clips".utf8))
        // A copy that can't be made changes nothing.
        try fm.moveItem(at: source, to: source.appendingPathExtension("away"))
        #expect(throws: (any Error).self) { try head.add() }
        #expect(head.state == .older && fm.fileExists(atPath: old.appendingPathComponent("run.py").path) && head.videos.count == 1)
        try fm.moveItem(at: source.appendingPathExtension("away"), to: source)

        try head.add()
        #expect(head.state == .ready && there("run.py") == "print('new')" && there("media-folders.txt") == "/Volumes/Clips" && there("notes.txt") == "ask for rain")
        #expect(try fm.contentsOfDirectory(atPath: plugins.path) == ["chimeraedit"])
        // The pictures of its videos are known by their old place, and are taken along when one of them is opened.
        #expect(head.videos.map(\.id) == ["cat"])
        let store = ProjectStore(folder: chimera.appendingPathComponent("own", isDirectory: true)), taken = try head.take("cat", into: store)
        #expect(taken.media.first?.path == "asset:cat.png" && fm.contents(atPath: store.assets(taken.id).appendingPathComponent("cat.png").path) == Data("cat".utf8))
        try head.remove()
        #expect(head.state == .missing && head.videos.isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: plugins.path) == [] && fm.contentsOfDirectory(atPath: chimera.appendingPathComponent("plugin-cache").path) == [])

        // Somebody else's in the old folder isn't ours.
        try write(old.appendingPathComponent("plugin.json"), #"{"id": "chimeravfx", "name": "My video helper", "version": "0.1.0"}"#)
        #expect(head.state == .missing)
        try head.add()
        try head.remove()
        #expect(try fm.contentsOfDirectory(atPath: plugins.path) == ["chimeravfx"])
    }

    @Test func allOrNothing() throws {
        try head.add()
        // What it is copied from is gone: the one that is there stays as it was.
        try fm.removeItem(at: source)
        #expect(throws: (any Error).self) { try head.add() }
        #expect(there("run.py") == "print('new')")
        #expect(try fm.contentsOfDirectory(atPath: chimera.appendingPathComponent("plugins").path) == ["chimeraedit"])
        // Without Chimera nothing is made up.
        try fm.removeItem(at: chimera)
        #expect(!head.hasChimera && head.state == .missing)
        #expect(throws: CommandError.self) { try head.add() }
        #expect(!fm.fileExists(atPath: chimera.path))
    }

    /// Tests, and the driver of the app, have a home of their own: then Chimera is looked for in there, never in the person's own folder.
    @Test func neverTheRealOneInTests() {
        #expect(Places.chimera.path.hasPrefix(Bench.home.path) && ChimeraHead().folder.path.hasPrefix(Bench.home.path))
    }
}
