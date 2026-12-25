@testable import EditAgent
import EditCore
import EditRender
@testable import EditTool
import Foundation
import Testing

/// The built tool, started the way a shell or an agent starts it, with a home of its own.
@Lane4 final class BinaryTests {
    private let home = Bench.home.appendingPathComponent("cli-\(UUID().uuidString)", isDirectory: true)
    private var project: Project { get throws { try ProjectStore(folder: home.appendingPathComponent("Projects", isDirectory: true)).load("trip") } }

    init() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // The tool is started in the folder with these.
        _ = (Material.beach, Material.sunset, Material.srt)
    }
    deinit { try? FileManager.default.removeItem(at: home) }

    /// A started tool: what goes in, and what came out so far.
    private final class Run: @unchecked Sendable {
        let p = Process(), into = Pipe()
        private let from = Pipe(), errors = Pipe(), over = DispatchGroup(), lock = NSLock()
        private var out = Data(), bad = Data()
        static let tool = Bundle(for: Bench.self).bundleURL.deletingLastPathComponent().appendingPathComponent("chimeraedit")
        init(_ words: [String], home: URL, _ more: [String: String] = [:], start: URL = tool) throws {
            p.executableURL = start
            p.arguments = words
            var e = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CHIMERA") }
            e["CHIMERAEDIT_HOME"] = home.path
            p.environment = e.merging(more) { $1 }
            p.currentDirectoryURL = Material.folder
            p.standardInput = into; p.standardOutput = from; p.standardError = errors
            over.enter()
            p.terminationHandler = { [over] _ in over.leave() }
            for (pipe, first) in [(from, true), (errors, false)] {
                over.enter()
                let h = pipe.fileHandleForReading
                Thread { [self] in
                    while case let d = h.availableData, !d.isEmpty { lock.lock(); if first { out += d } else { bad += d }; lock.unlock() }
                    over.leave()
                }.start()
            }
            try p.run()
        }
        var said: String { lock.lock(); defer { lock.unlock() }; return String(decoding: out, as: UTF8.self) }
        var complained: String { lock.lock(); defer { lock.unlock() }; return String(decoding: bad, as: UTF8.self) }
        func write(_ s: String) { into.fileHandleForWriting.write(Data(s.utf8)) }
        /// Waits until it has said something.
        func hears(_ s: String, _ seconds: Double = 15) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if said.contains(s) || complained.contains(s) { return true }; Thread.sleep(forTimeInterval: 0.02) }
            return false
        }
        func end(_ seconds: Double = 60) -> (code: Int32, out: String, err: String) {
            try? into.fileHandleForWriting.close()
            if over.wait(timeout: .now() + seconds) == .timedOut { kill(p.processIdentifier, SIGKILL); return (-1, said, "It didn't end. " + complained) }
            return (p.terminationStatus, said, complained)
        }
    }

    @discardableResult private func tool(_ words: String..., input: String? = nil, more: [String: String] = [:]) throws -> (code: Int32, out: String, err: String) {
        let r = try Run(words, home: home, more)
        if let input { r.write(input) }
        return r.end()
    }

    /// As the installer leaves it: the app's own program, and links that lead to it. Called by its name, or by its place with a command, no window opens.
    @Test func whenItIsInstalled() throws {
        let app = home.appendingPathComponent("Some.app/Contents"), bin = home.appendingPathComponent("bin"), real = app.appendingPathComponent("MacOS/chimeraEDIT"), inside = app.appendingPathComponent("Helpers/chimeraedit"), fm = FileManager.default
        for f in [real.deletingLastPathComponent(), inside.deletingLastPathComponent(), bin] { try fm.createDirectory(at: f, withIntermediateDirectories: true) }
        try fm.copyItem(at: Run.tool.deletingLastPathComponent().appendingPathComponent("ChimeraEditApp"), to: real)
        try fm.createSymbolicLink(atPath: inside.path, withDestinationPath: "../MacOS/chimeraEDIT")
        for name in ["chimeraedit", "chimeravfx"] { try fm.createSymbolicLink(at: bin.appendingPathComponent(name), withDestinationURL: inside) }
        try (["CFBundleShortVersionString": "7.8.9"] as NSDictionary).write(to: app.appendingPathComponent("Info.plist"))
        for name in ["chimeraedit", "chimeravfx"] {
            #expect(try Run([name, "--version"], home: home, ["PATH": bin.path], start: URL(fileURLWithPath: "/usr/bin/env")).end().out == "chimeraedit 7.8.9\n")
        }
        for start in [inside, real] {
            let r = try Run(["create_project", "Trip"], home: home, start: start).end()
            #expect(r.code == 0 && r.out.contains("Trip"), "\(r)")
        }
    }

    @Test func appOrTool() {
        let app = "/Applications/chimeraEDIT.app/Contents/MacOS/chimeraEDIT", inside = "/Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit"
        for (path, words) in [(app, []), (app, ["-psn_0_12345"]), (app, ["-AppleLanguages", "(de)"]), (app, ["--drive", "a.json"]), ("/Applications/chimeraEDIT.app/Contents/Helpers/../MacOS/chimeraEDIT", []), ("/src/.build/debug/ChimeraEditApp", [])] {
            #expect(!Tool.isMeant(path: path, words: words), "\(path) \(words)")
        }
        // (On most disks chimeraEDIT and chimeraedit are the same name, so it doesn't tell which one was meant.)
        for (path, words) in [(inside, []), (inside, ["mcp"]), ("/Users/me/.local/bin/chimeraedit", []), ("/Users/me/.local/bin/chimeraEDIT", []), ("/Users/me/.local/bin/chimeravfx", ["help"]), ("/tmp/chimeraedit", ["-h"]), (app, ["mcp"]), (app, ["--json", "apply", "-"]), ("/src/.build/debug/chimeraedit", [])] {
            #expect(Tool.isMeant(path: path, words: words), "\(path) \(words)")
        }
    }

    /// Somebody had it when it was called chimeraVFX. Their projects are there with the first command, also by the old command's name, and what scripts
    /// say with CHIMERAVFX_ is understood.
    @Test func afterTheOldName() throws {
        let user = home.appendingPathComponent("user"), all = user.appendingPathComponent("Library/Application Support"), old = all.appendingPathComponent("chimeraVFX"), command = home.appendingPathComponent("chimeravfx")
        #expect(try tool("create_project", "Trip", more: ["CHIMERAEDIT_HOME": "", "CHIMERAVFX_HOME": old.path]).code == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: all.path) == ["chimeraVFX"])
        try FileManager.default.createSymbolicLink(at: command, withDestinationURL: Run.tool)
        // Who only asks what this is and what it can do has nothing moved for that. (A server is started with every chat of an agent, wanted or not.)
        let theirs = ["CHIMERAEDIT_HOME": "", "HOME": user.path, "CFFIXED_USER_HOME": user.path]
        for words in [[], ["--version"], ["--help"], ["help", "set"], ["ops"], ["docs"], ["completion"], ["set", "--help"], ["--nonsense"]] { _ = try Run(words, home: home, theirs, start: command).end() }
        let server = try Run(["mcp"], home: home, theirs, start: command)
        server.write("{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"initialize\", \"params\": {}}\n{\"jsonrpc\": \"2.0\", \"id\": 2, \"method\": \"tools/list\"}\n")
        #expect(server.hears("add_clip") && server.end().code == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: all.path) == ["chimeraVFX"])
        for _ in 0..<2 {
            let r = try Run(["read_project"], home: home, ["CHIMERAEDIT_HOME": "", "CHIMERAVFX_PROJECT": "trip", "HOME": user.path, "CFFIXED_USER_HOME": user.path], start: command).end()
            #expect(r.code == 0 && r.out.contains("Trip"), "\(r)")
            #expect(FileManager.default.fileExists(atPath: all.appendingPathComponent("chimeraEDIT/Projects/trip.json").path))
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: old.path) == "chimeraEDIT")
        }
    }

    /// Their folder comes from a backup or another Mac when the new app has been opened already. As long as nothing was made with that one it makes
    /// room; otherwise both stay as they are, and whoever asks for the projects hears of the others.
    @Test(arguments: [false, true]) func projectsThatComeLater(works: Bool) throws {
        let user = home.appendingPathComponent("user"), all = user.appendingPathComponent("Library/Application Support"), old = all.appendingPathComponent("chimeraVFX"), theirs = ["CHIMERAEDIT_HOME": "", "HOME": user.path, "CFFIXED_USER_HOME": user.path]
        try FileManager.default.createDirectory(at: all.appendingPathComponent("chimeraEDIT/Projects"), withIntermediateDirectories: true)
        if works { #expect(try tool("create_project", "New", more: theirs).code == 0) }
        #expect(try tool("create_project", "Trip", more: ["CHIMERAEDIT_HOME": "", "CHIMERAVFX_HOME": old.path]).code == 0)
        let r = try tool("list_projects", more: theirs), told = (r.out + r.err).contains("more projects in \(old.path)/Projects")
        #expect(r.code == 0 && told == works && r.out.contains("trip 1920") == !works && r.out.contains("new 1920") == works, "\(r)")
        #expect(FileManager.default.fileExists(atPath: old.appendingPathComponent("Projects/trip.json").path))
    }

    /// A copy of the app from before the new name, used once more after the move, makes a folder for its caches again. It goes a week after its last use.
    @Test(arguments: [6.0, 8.0]) func cachesOfTheOldName(days: Double) throws {
        let user = home.appendingPathComponent("user"), all = user.appendingPathComponent("Library/Caches"), old = all.appendingPathComponent("engineering.chimera.vfx"), sound = old.appendingPathComponent("Sound"), fm = FileManager.default
        for f in [sound, old.appendingPathComponent("Library"), all.appendingPathComponent("engineering.chimera.edit")] { try fm.createDirectory(at: f, withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: sound.appendingPathComponent("a.pcm"))
        for (f, d) in [(old.appendingPathComponent("Library"), 20), (sound, days), (old, 20)] { try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400 * d)], ofItemAtPath: f.path) }
        #expect(try tool("create_project", "Trip", more: ["CHIMERAEDIT_HOME": "", "HOME": user.path, "CFFIXED_USER_HOME": user.path]).code == 0)
        #expect(fm.fileExists(atPath: user.appendingPathComponent("Library/Application Support/chimeraEDIT/Projects/trip.json").path))
        #expect(fm.fileExists(atPath: sound.appendingPathComponent("a.pcm").path) == (days < 7) && fm.fileExists(atPath: old.path) == (days < 7))
    }

    // MARK: Words

    @Test func aVideoFromAFewLines() throws {
        #expect(try tool("--version").out == "chimeraedit \(About.version)\n")
        let new = try tool("create_project", "Trip", "format=vertical")
        #expect(new.code == 0 && new.out.contains("1080×1920") && new.out.contains("Its id is trip") && new.err.isEmpty)
        // Paths as seen from where it was started; the project by its name.
        #expect(try tool("add_clip", "Trip", "beach.mov", "duration=2").code == 0 && tool("add_clip", "trip", "./sunset.jpg", "--duration", "1.5", "--fit", "fill").code == 0)
        let text = try tool("add_text", "trip", "Rome, at last", "at=0.5", "motion=rise", "color=gold", more: ["CHIMERAEDIT_AGENT": "robo"])
        #expect(text.code == 0 && text.out.contains("“Rome, at last”"))
        let p = try project
        #expect(p.mainComp.clips.count == 3 && p.media.count == 2 && p.log.last?.who == "robo" && p.log.first?.who == "terminal")
        // The project from the environment.
        let read = try tool("read_project", more: ["CHIMERAEDIT_PROJECT": "trip"])
        #expect(read.code == 0 && read.out.contains("lane 1:") && read.out.contains("main lane:"))
        #expect(try tool("undo", "trip").out.contains("Undid: Add"))
        // Notes and mistakes go to the other channel, and mistakes have a code.
        let odd = try tool("add_text", "trip", "Hi", "glitter=3")
        #expect(odd.code == 0 && odd.err.contains("Note: ") && !odd.out.contains("glitter"))
        let bad = try tool("add_text", "tripp", "Hi")
        #expect(bad.code == 1 && bad.out.isEmpty && bad.err.contains("Error: ") && bad.err.contains("Did you mean"))
        #expect(try tool("add_txt", "trip", "Hi").err.contains("add_text"))
        #expect(try tool("--nonsense").code == 1)
    }

    @Test func helpIsThere() throws {
        #expect(try tool().out.contains("chimeraedit <command>"))
        let ops = try tool("ops").out
        for o in ["cut_to_beat", "add_text", "export_video"] { #expect(ops.contains(o)) }
        let h = try tool("help", "add_text").out
        #expect(h.contains("Example: chimeraedit add_text") && h.contains("text"))
        #expect(try tool("help", "motion").out.contains("animate") && tool("help", "nonsense").code == 1)
        #expect(try tool("help", "VHS").out.contains("presets"))
        // The usage names more than commands. After one, --help is about that one.
        for w in ["mcp", "serve", "chimera", "apply", "completion"] { #expect(try tool("help", w).out.contains("chimeraedit \(w)") && tool(w, "--help").out == tool("help", w).out, "\(w)") }
        #expect(try tool("add_text", "trip", "--help").out == h && tool("--help").out == tool().out)
        #expect(try JSON.parse(tool("ops", "--json").out).array?.count == Op.all.count)
    }

    @Test func programsGetJSON() throws {
        try tool("create_project", "Trip")
        let r = try tool("add_solid", "trip", "color=red", "duration=1", "--json")
        let j = try JSON.parse(r.out)
        #expect(j["ok"] == true && j["project"] == "trip" && j["data"]?["clip"] == "c1" && r.err.isEmpty)
        let bad = try tool("add_solid", "nowhere", "--json"), k = try JSON.parse(bad.out)
        #expect(bad.code == 1 && k["ok"] == false && k["message"]?.text?.contains("nowhere") == true)
        #expect(try JSON.parse(tool("nonsense", "--json").out)["ok"] == false)
        // A picture goes into a file, and the answer says which.
        let to = home.appendingPathComponent("frame.jpg").path, f = try JSON.parse(tool("render_frame", "trip", "at=0.5", "--json", "--picture", to).out)
        #expect(f["picture"]?.text == to && FileManager.default.contents(atPath: to)?.starts(with: [0xFF, 0xD8]) == true)
        // It is what its name says.
        let png = home.appendingPathComponent("frame.png").path
        #expect(try tool("render_frame", "trip", "at=0.5", "--picture", png).code == 0 && FileManager.default.contents(atPath: png)?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
        // A list of commands tells how far it is, and in the end which files it made.
        let film = home.appendingPathComponent("a.mp4").path, all = try tool("apply", "-", "trip", "--json", "--progress", input: "[{\"op\": \"export_video\", \"file\": \"\(film)\", \"size\": \"25%\"}]")
        let steps = all.err.split(separator: "\n").compactMap { try? JSON.parse(String($0)) }
        #expect(all.code == 0 && steps.count > 1 && steps.allSatisfy { $0["event"] == "progress" && $0["message"]?.text?.isEmpty == false } && steps.compactMap { $0["fraction"]?.double }.allSatisfy { (0...1).contains($0) }, "\(all.err)")
        #expect(try JSON.parse(all.out)["exports"]?.array?.first?["file"]?.text == film && FileManager.default.fileExists(atPath: film))
    }

    /// The Head for the Chimera app, in the Chimera of this test's home.
    @Test func theHeadForChimera() throws {
        #expect(try tool("chimera").out.contains("isn't on this Mac") && tool("chimera", "add").code == 1)
        let there = home.appendingPathComponent("Chimera", isDirectory: true), head = there.appendingPathComponent("plugins/chimeraedit/run.py").path
        try FileManager.default.createDirectory(at: there, withIntermediateDirectories: true)
        let more = ["CHIMERAEDIT_RESOURCES": Places.resources.path]
        #expect(try tool("chimera", more: more).out.contains("isn't in Chimera") && tool("chimera", "add", more: more).out.contains("Settings → Heads") && FileManager.default.fileExists(atPath: head))
        #expect(try tool("chimera", "remove", more: more).code == 0 && !FileManager.default.fileExists(atPath: head))
        #expect(try tool("chimera", "destroy").err.contains("add or remove"))
    }

    @Test func listsOfCommands() throws {
        try tool("create_project", "Trip")
        let list = "[{\"op\": \"add_solid\", \"duration\": 2, \"as\": \"back\"}, {\"op\": \"add_text\", \"text\": \"Hi\", \"at\": 0}, {\"op\": \"set\", \"clip\": \"$back\", \"set\": {\"opacity\": 50}}]", file = home.appendingPathComponent("edit.json")
        try list.write(to: file, atomically: true, encoding: .utf8)
        #expect(try tool("apply", file.path, "trip").code == 0)
        #expect(try tool("apply", "-", "trip", input: "add_text trip 'From a line' at=1\n# a comment\nset trip c2 opacity=30\n").code == 0)
        #expect(try tool("add_text", "trip", "text=@words.srt", "at=0").code == 0)
        let c = try project.mainComp
        #expect(c.clips.count == 4 && c.clip("c1")?.props["opacity"]?.value == .number(50) && c.clip("c2")?.props["opacity"]?.value == .number(30) && c.clips.last?.props["text"]?.value.text.contains("-->") == true)
        let bad = try tool("apply", "-", "trip", input: "[{\"op\": \"add_solid\"}, {\"op\": \"set\", \"clip\": \"c77\", \"opacity\": 2}]")
        #expect(bad.code == 1 && bad.err.contains("Step 2"))
        #expect(try project.mainComp == c)
        #expect(try tool("apply", "nowhere.json").code == 1 && tool("apply", "-", input: "what?").code == 1)
        // The same without a file, as it goes to MCP and HTTP.
        #expect(try tool("{\"op\": \"set\", \"clip\": \"c2\", \"opacity\": 45}", "trip").code == 0 && tool("[{\"add_markers\": {\"at\": 1}}]", "project=trip").code == 0)
        #expect(try project.mainComp.clip("c2")?.props["opacity"]?.value == .number(45) && project.mainComp.markers.count == 1)
        let half = try tool("{\"op\": \"set\"", "trip")
        #expect(half.code == 1 && half.err.contains("isn't JSON") && !half.err.contains("DecodingError"), "\(half.err)")
    }

    @Test func manyAtOnceLoseNothing() throws {
        try tool("create_project", "Trip")
        let runs = try (0..<12).map { try Run(["add_markers", "trip", "at=\($0)"], home: home) }
        for r in runs { let e = r.end(); #expect(e.code == 0, "\(e.err)") }
        let m = try project.mainComp.markers
        #expect(m.map(\.t).sorted() == (0..<12).map(Double.init) && Set(m.map(\.id)).count == 12)
        for _ in 0..<12 { try tool("undo", "trip") }
        #expect(try project.mainComp.markers.isEmpty)
    }

    /// What the TAB key offers.
    @Test func wordsAreCompleted() throws {
        try tool("create_project", "Rome", "width=320", "height=180")
        func offered(_ words: String...) throws -> [String] { try Run(["complete"] + words, home: home).end().out.split(separator: "\n").map { String($0.split(separator: ":")[0]) } }
        #expect(try offered("add_cl") == ["add_clip"] && offered("").contains("serve"))
        #expect(try offered("add_clip", "").prefix(2) == ["rome", "media="] && offered("add_clip", "rome", "media=x.mov", "du") == ["duration="])
        #expect(try offered("add_clip", "rome", "fit=f") == ["fit=fit", "fit=fill"] && offered("add_effect", "rome", "effect=vh") == ["effect=vhs"] && offered("add_clip", "rome", "media=").isEmpty)
    }

    // MARK: Exports

    @Test func exportsAreWaitedForAndCanBeStopped() throws {
        try tool("create_project", "Trip", "width=320", "height=180")
        try tool("add_clip", "trip", "beach.mov", "duration=1")
        let to = home.appendingPathComponent("out.mp4"), r = try tool("export_video", "trip", "file=\(to.path)")
        #expect(r.code == 0 && r.out.contains(to.path), "\(r.out) \(r.err)")
        #expect(abs(try MediaProbe.inspect(to).duration - 1) < 0.1)
        // Ctrl-C in the middle leaves nothing behind.
        #expect(try tool("set", "trip", "all", "duration=20", "speed=0.05").code == 0 && tool("add_effect", "trip", "all", "vhs").code == 0)
        try tool("update_project", "trip", "width=3840", "height=2160")
        let long = home.appendingPathComponent("long.mov"), x = try Run(["export_video", "trip", "file=\(long.path)", "format=prores"], home: home)
        Thread.sleep(forTimeInterval: 1.2)
        kill(x.p.processIdentifier, SIGINT)
        let e = x.end()
        #expect(try e.code == 130 && FileManager.default.contentsOfDirectory(atPath: home.path).filter { $0.contains("long") }.isEmpty, "\(e.code) \(e.out) \(e.err)")
    }

    // MARK: MCP

    @Test func anAgentTalksOverStandardInput() throws {
        try tool("create_project", "Trip")
        let r = try Run(["mcp", "--tools", "basic"], home: home)
        r.write("{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"initialize\", \"params\": {\"protocolVersion\": \"2025-06-18\", \"capabilities\": {}, \"clientInfo\": {\"name\": \"qwen\", \"version\": \"1\"}}}\n")
        #expect(r.hears("\"serverInfo\""))
        r.write("{\"jsonrpc\": \"2.0\", \"method\": \"notifications/initialized\"}\n{\"jsonrpc\": \"2.0\", \"id\": 2, \"method\": \"tools/list\"}\n")
        #expect(r.hears("cut_to_beat"))
        r.write("nonsense\n")
        #expect(r.hears("-32700"))
        // A line in pieces, and two in one go.
        let line = "{\"jsonrpc\": \"2.0\", \"id\": 3, \"method\": \"tools/call\", \"params\": {\"name\": \"add_text\", \"arguments\": {\"project\": \"trip\", \"text\": \"Hello from MCP\"}}}\n"
        r.write(String(line.prefix(40)))
        Thread.sleep(forTimeInterval: 0.05)
        r.write(String(line.dropFirst(40)) + "{\"jsonrpc\": \"2.0\", \"id\": 4, \"method\": \"tools/call\", \"params\": {\"name\": \"render_frame\", \"arguments\": {\"project\": \"trip\", \"at\": 1}}}\n")
        #expect(r.hears("image/jpeg"))
        // The last call has no line end; it is done before the server goes.
        r.write("{\"jsonrpc\": \"2.0\", \"id\": 5, \"method\": \"tools/call\", \"params\": {\"name\": \"add_markers\", \"arguments\": {\"project\": \"trip\", \"at\": 1}}}")
        let e = r.end()
        let lines = e.out.split(separator: "\n").map { try? JSON.parse(Data($0.utf8)) }
        #expect(e.code == 0 && lines.count == 6 && lines.allSatisfy { $0?["jsonrpc"] == "2.0" }, "\(e.err)")
        #expect(lines.compactMap { $0?["id"]?.int } == [1, 2, 3, 4, 5])
        let p = try project
        #expect(p.mainComp.clips.count == 1 && p.mainComp.markers.count == 1 && p.log.last?.who == "qwen")
        #expect(try tool("mcp", "--tools", "nonsense").code == 1)
    }

    /// Asks a server for something, and gives the text of the answer.
    private func ask(_ r: Run, _ id: Int, _ name: String, _ args: String = "{}") -> String {
        r.write("{\"jsonrpc\": \"2.0\", \"id\": \(id), \"method\": \"tools/call\", \"params\": {\"name\": \"\(name)\", \"arguments\": \(args)}}\n")
        for _ in 0..<3000 {
            for l in r.said.split(separator: "\n") { if let j = try? JSON.parse(Data(l.utf8)), j["id"]?.int == id { return j["result"]?["content"]?.array?.first?["text"]?.text ?? l.description } }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return "no answer to \(name)"
    }
    private func megabytes(_ r: Run) -> Int {
        var u = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(r.p.processIdentifier, RUSAGE_INFO_V4, $0) } } == 0
        return ok ? Int(u.ri_phys_footprint) >> 20 : -1
    }

    /// A server that has drawn starts anew in its own place when nobody asks it for anything. Its client doesn't notice: it is the same process, goes on
    /// with the same project and under the same name, and knows its export. What comes in at that moment isn't lost.
    @Test func memoryIsGivenBack() throws {
        let r = try Run(["mcp"], home: home, ["CHIMERAEDIT_REST": "700"]), video = home.appendingPathComponent("x.mp4").path
        r.write("{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"initialize\", \"params\": {\"protocolVersion\": \"2025-06-18\", \"capabilities\": {}, \"clientInfo\": {\"name\": \"qwen\", \"version\": \"1\"}}}\n")
        #expect(ask(r, 2, "create_project", "{\"name\": \"Trip\"}").contains("trip") && ask(r, 3, "add_generator", "{\"generator\": \"aurora\", \"duration\": 1}").contains("Aurora"))
        #expect(ask(r, 4, "render_frame", "{\"at\": 0.5}").contains("0.5 s") && ask(r, 5, "export_video", "{\"file\": \"\(video)\", \"wait\": 60}").contains("Exported"))
        #expect(megabytes(r) > 40)
        // Some clients ask all the time whether it is still there. That is no work.
        var pings = 0
        while megabytes(r) > 40, pings < 200 {
            r.write("{\"jsonrpc\": \"2.0\", \"id\": \"p\(pings)\", \"method\": \"ping\"}\n")
            pings += 1
            Thread.sleep(forTimeInterval: 0.1)
        }
        #expect(r.p.isRunning && (0..<40).contains(megabytes(r)), "\(megabytes(r)) MB after \(pings) pings")
        #expect(ask(r, 6, "add_text", "{\"text\": \"Hello again\"}").contains("Hello again") && ask(r, 7, "export_status").contains(video))
        let e = r.end(), ids = e.out.split(separator: "\n").compactMap { try? JSON.parse(Data($0.utf8))["id"]?.string() }
        #expect(e.code == 0 && ids.count == 7 + pings && Set(ids).count == ids.count, "\(ids)")
        #expect(try project.mainComp.clips.count == 2 && project.log.last?.who == "qwen")
    }

    /// Once the app was replaced, a server of the old one goes on as it is.
    @Test func itStaysTheSameVersion() throws {
        let own = home.appendingPathComponent("chimeraedit"), fm = FileManager.default
        try fm.copyItem(at: Run.tool, to: own)
        let r = try Run(["mcp"], home: home, ["CHIMERAEDIT_REST": "300", "CHIMERAEDIT_RESOURCES": Places.resources.path], start: own)
        #expect(ask(r, 1, "create_project", "{\"name\": \"Trip\"}").contains("trip"))
        try fm.removeItem(at: own)
        try Data("#!/bin/sh\necho another one\n".utf8).write(to: own)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: own.path)
        #expect(ask(r, 2, "add_generator", "{\"generator\": \"aurora\", \"duration\": 1}").contains("Aurora") && ask(r, 3, "render_frame", "{\"at\": 0.5}").contains("0.5 s"))
        Thread.sleep(forTimeInterval: 1.5)
        #expect(ask(r, 4, "add_text", "{\"text\": \"Still here\"}").contains("Still here"))
        let e = r.end()
        #expect(e.code == 0 && !e.out.contains("another one"))
    }

    // MARK: With the web API

    /// The web API without the app rests in the same way, at the same address: who has its token goes on with it.
    @Test func aRestingServerKeepsItsAddress() throws {
        let note = home.appendingPathComponent("agent.json"), s = try Run(["serve"], home: home, ["CHIMERAEDIT_REST": "700"]), out = home.appendingPathComponent("server.mp4").path, picture = home.appendingPathComponent("a.jpg").path
        #expect(s.hears("Serving http://127.0.0.1:"))
        let ours = try JSON.parse(Data(contentsOf: note))
        #expect(try tool("create_project", "Trip").code == 0 && tool("add_generator", "trip", "generator=aurora", "duration=1").code == 0)
        #expect(try tool("render_frame", "trip", "at=0.5", "--picture", picture).code == 0 && tool("export_video", "trip", "file=\(out)").code == 0)
        #expect(megabytes(s) > 40)
        for _ in 0..<200 where megabytes(s) > 40 { Thread.sleep(forTimeInterval: 0.1) }
        #expect(s.p.isRunning && (0..<40).contains(megabytes(s)), "\(megabytes(s)) MB")
        #expect(try tool("export_status").out.contains(out) && tool("render_frame", "trip", "at=0.5", "--picture", picture).code == 0)
        #expect(try JSON.parse(Data(contentsOf: note)) == ours && ours["pid"]?.int == Int(s.p.processIdentifier))
        // The app was opened beside it, and its note is there now. Starting anew would write over that.
        let theirs = Data("{\"port\": 9, \"token\": \"theirs\", \"pid\": \(getpid()), \"version\": \"1\"}".utf8)
        try theirs.write(to: note)
        Thread.sleep(forTimeInterval: 2)
        #expect(try Data(contentsOf: note) == theirs)
        try ours.data(pretty: true).write(to: note)
        // Nothing can be written in this moment, as on a full disk. That is no reason to end.
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: home.path)
        for _ in 0..<200 where megabytes(s) > 40 { Thread.sleep(forTimeInterval: 0.1) }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path)
        #expect(s.p.isRunning && (0..<40).contains(megabytes(s)), "\(megabytes(s)) MB, with a folder it can't write in")
        let more = try tool("add_solid", "trip", "duration=1")
        #expect(more.out.contains("Added c3"), "\(more)")
        kill(s.p.processIdentifier, SIGTERM)
        let e = s.end()
        #expect(e.code == 0 && e.err.components(separatedBy: "Serving").count == 2 && !FileManager.default.fileExists(atPath: note.path), "\(e)")
    }

    /// What another program makes for the library is there at once for one that has run for hours.
    @Test func effectsOfOthers() throws {
        let r = try Run(["mcp"], home: home)
        #expect(ask(r, 1, "create_project", "{\"name\": \"Trip\"}").contains("trip") && ask(r, 2, "add_solid", "{\"duration\": 1}").contains("c1"))
        #expect(try tool("create_effect", #"definition={"name": "Half Red", "shader": "float4 effect(FX fx, P p) { return float4(0.5, 0.0, 0.0, 1.0); }"}"#).code == 0)
        #expect(ask(r, 3, "add_effect", "{\"clip\": \"c1\", \"effect\": \"halfRed\"}").contains("Half Red"))
        // An editor writes into the file that is there: then nothing about the folder changes.
        try Data(#"{"name": "Half Red", "about": "Deeper now", "shader": "float4 effect(FX fx, P p) { return float4(0.4, 0.0, 0.0, 1.0); }"}"#.utf8).write(to: home.appendingPathComponent("Effects/halfRed.json"))
        #expect(ask(r, 4, "describe_effect", "{\"effect\": \"halfRed\"}").contains("Deeper now"))
        #expect(try r.end().code == 0 && project.mainComp.clips.first?.effects.map(\.type) == ["halfRed"])
    }

    /// Pictures that nobody gave a place don't pile up. What the app puts beside them stays.
    @Test func picturesOfYesterdayGo() throws {
        let place = home.appendingPathComponent("shown", isDirectory: true), fm = FileManager.default, old = ["old.jpg", "old.png", "old.txt", "dragged.jpg/old.jpg", "dragged.jpg"]
        try fm.createDirectory(at: place.appendingPathComponent("dragged.jpg"), withIntermediateDirectories: true)
        for n in old.dropLast() + ["new.jpg"] { try Data([1]).write(to: place.appendingPathComponent(n)) }
        for n in old { try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90_000)], ofItemAtPath: place.appendingPathComponent(n).path) }
        CommandLineTool.tidy(place.path + "/")
        #expect(try fm.subpathsOfDirectory(atPath: place.path).sorted() == ["dragged.jpg", "dragged.jpg/old.jpg", "new.jpg", "old.txt"])
    }

    @Test func aRunningServerGetsTheCommands() throws {
        try tool("create_project", "Trip")
        let note = home.appendingPathComponent("agent.json"), s = try Run(["serve"], home: home)
        #expect(s.hears("Serving http://127.0.0.1:"))
        let port = try JSON.parse(Data(contentsOf: note))["port"]?.int ?? 0
        #expect(port >= Int(AgentServer.defaultPort))
        let r = try tool("add_solid", "trip", "duration=1", "--agent", "over there")
        #expect(r.code == 0 && r.out.contains("Added c1"))
        #expect(try project.log.last?.who == "over there")
        #expect(try tool("serve").err.contains("running"))
        // A picture and an export through it.
        let to = home.appendingPathComponent("a.jpg").path
        #expect(try tool("render_frame", "trip", "at=0.5", "--picture", to).code == 0 && FileManager.default.contents(atPath: to)?.starts(with: [0xFF, 0xD8]) == true)
        let out = home.appendingPathComponent("server.mp4").path
        #expect(try tool("export_video", "trip", "file=\(out)").code == 0 && FileManager.default.fileExists(atPath: out))
        kill(s.p.processIdentifier, SIGTERM)
        #expect(s.end().code == 0 && !FileManager.default.fileExists(atPath: note.path))
        // Gone: the files are changed directly again, also when a note was left behind.
        try Data("{\"port\": \(port), \"token\": \"old\", \"pid\": \(s.p.processIdentifier), \"version\": \"1\"}".utf8).write(to: note)
        #expect(try tool("add_solid", "trip", "duration=1").out.contains("Added c2"))
        // Ctrl-C ends it just as well.
        let again = try Run(["serve"], home: home)
        #expect(again.hears("Serving http://127.0.0.1:"))
        kill(again.p.processIdentifier, SIGINT)
        #expect(again.end().code == 0 && !FileManager.default.fileExists(atPath: note.path))
    }
}
