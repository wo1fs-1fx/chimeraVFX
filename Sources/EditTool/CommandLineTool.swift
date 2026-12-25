import EditAgent
import EditCore
import EditRender
import Foundation

/// What the words after `chimeraedit` mean.
final class CommandLineTool: @unchecked Sendable {
    let router: Router
    private let words: [String]
    private var json = false
    /// Tells how far it is as JSON, a line each time, for a program that started this one.
    private var tells = false
    private var who: String
    private var picture: String?
    private let folder = FileManager.default.currentDirectoryPath
    private let isTerminal = isatty(STDERR_FILENO) == 1
    private var line = 0
    /// Ends the web API, while it is running.
    private let end = DispatchSemaphore(value: 0)
    private var serves: Bool { words.first == "serve" }

    init(_ arguments: [String]) {
        var words: [String] = [], offline = false, who = Env["AGENT"] ?? "", i = 0
        // Options may stand anywhere, but not inside what a later tool gets.
        while i < arguments.count {
            let a = arguments[i], next = i + 1 < arguments.count ? arguments[i + 1] : nil
            i += 1
            switch a {
            case "--json": json = true
            case "--progress": tells = true
            case "--offline", "--local": offline = true
            case "--agent", "--who": who = next ?? who; i += 1
            case "--home": if let next { setenv("CHIMERAEDIT_HOME", (next as NSString).expandingTildeInPath, 1) }; i += 1
            case "--picture": picture = next; i += 1
            case _ where a.hasPrefix("--agent="): who = String(a.dropFirst(8))
            case _ where a.hasPrefix("--home="): setenv("CHIMERAEDIT_HOME", (String(a.dropFirst(7)) as NSString).expandingTildeInPath, 1)
            case _ where a.hasPrefix("--picture="): picture = String(a.dropFirst(10))
            default: words.append(a)
            }
        }
        self.words = words
        self.who = who.isEmpty ? "terminal" : who
        router = Router(offline: offline)
        router.patience = .infinity
        MediaPool.sparing = true
    }

    // MARK: Output

    private func say(_ s: String) { print(s); fflush(stdout) }
    private func note(_ s: String) {
        if line > 0 { FileHandle.standardError.write(Data(("\r" + String(repeating: " ", count: line) + "\r").utf8)); line = 0 }
        FileHandle.standardError.write(Data((s + "\n").utf8))
    }

    /// One line that changes, for people who watch.
    private func news(_ k: Double, _ s: String) {
        if tells { return FileHandle.standardError.write(Data((JSON.object(["event": "progress", "fraction": .number((k * 1000).rounded() / 1000), "message": .string(s)]).string() + "\n").utf8)) }
        guard isTerminal else { return }
        let t = String("\(Int((k * 100).rounded()).formatted())% \(s)".prefix(100))
        FileHandle.standardError.write(Data(("\r" + t + String(repeating: " ", count: max(0, line - t.count))).utf8))
        line = t.count
    }

    private func fail(_ s: String) -> Int32 {
        if json { say((["ok": false, "message": .string(s)] as JSON).string(pretty: true)) } else { note("Error: \(s)") }
        return 1
    }

    static let usage = """
    chimeraedit: edit videos with chimeraEDIT from the command line, or let an AI agent do it.

      chimeraedit <command> [project] name=value …   run a command; chimeraedit ops lists them
      chimeraedit help <command>                     what it takes, with an example
      chimeraedit guide [topic]                      how to make good videos with it
      chimeraedit apply edit.json [project]          a list of commands as one step (- reads standard input)
      chimeraedit '{"op": …}'                        a command as JSON, or a list of them
      chimeraedit mcp [--tools basic|full|all]       MCP server on standard input and output, for AI agents
      chimeraedit serve                              the local web API, without the app
      source <(chimeraedit completion)               the TAB key knows commands, projects and arguments (in ~/.zshrc)
      chimeraedit chimera [add|remove]               lets chats in the Chimera app make videos with it

    Options: --json (answer as JSON), --progress (how far it is, as lines of JSON on standard error),
             --agent NAME (who makes the changes), --offline (don't use the running app), --home FOLDER,
             --picture FILE (where a picture goes), --version
    name=@file puts in what is in a file. CHIMERAEDIT_PROJECT names a project that is used when none is given.

    Example: chimeraedit create_project "Trip to Rome" format=vertical
             chimeraedit cut_to_beat trip-to-rome music='<path of a song>' media='<path of a folder>' duration=30
             chimeraedit export_video trip-to-rome file=rome.mp4
    """

    /// For zsh: what may come is asked of the tool itself. Where it knows nothing there are files.
    static let completion = """
    #compdef chimeraedit chimeravfx
    _chimeraedit() {
      local -a found
      found=("${(@f)$(chimeraedit complete "${(@Q)words[2,CURRENT]}" 2>/dev/null)}")
      if [[ -z "${found[1]}" ]]; then
        compset -P '*='
        _files
      elif [[ "${found[1]%%:*}" == *= ]]; then
        _describe -t arguments 'argument' found -S ''
      else
        _describe -t values 'value' found
      fi
    }
    compdef _chimeraedit chimeraedit chimeravfx
    """

    // MARK: Running

    func run() -> Int32 {
        guard let first = words.first else { say(CommandLineTool.usage); return 0 }
        let rest = Array(words.dropFirst())
        // As with other tools, after a command it is about that one.
        if first != "help", let w = rest.last, ["--help", "-h"].contains(w) { return help(first) }
        switch first {
        case "--version", "-v", "-V", "version": say("chimeraedit \(About.version)"); return 0
        case "--help", "-h": say(CommandLineTool.usage); return 0
        case "help" where rest.isEmpty: say(CommandLineTool.usage + "\n\nCommands:\n" + Reference.overview()); return 0
        case "help": return help(rest[0])
        case "ops", "commands": return ops(rest.first)
        case "mcp": return mcp(rest)
        case "serve": return serve(rest)
        case "chimera": return chimera(rest.first)
        case "docs": say(Reference.document()); return 0
        case "apply": return apply(rest)
        case "completion": say(CommandLineTool.completion); return 0
        case "complete":
            for c in Reference.completions(rest, projects: ProjectStore().list().map { (id: $0.id, name: $0.name) }) { say(c.word.replacingOccurrences(of: ":", with: "\\:") + (c.about.isEmpty ? "" : ":" + c.about)) }
            return 0
        default: break
        }
        // '{"op": "add_text", …}' as it goes to MCP and HTTP.
        if first.hasPrefix("{") || first.hasPrefix("[") { return edit(Data(first.utf8), project: rest.first, "The command") }
        if first.hasPrefix("-") { return fail("There is no option “\(first)”. chimeraedit --help shows all.") }
        do {
            let ids = Set(router.store.list().flatMap { [$0.id, $0.name] })
            let named = try words.map { try filled($0) }
            var c = try Line.command(named, project: Env["PROJECT"]) { w in
                ids.contains(w) || ids.contains { Easing.key($0) == Easing.key(w) } || ["open", "last", "current"].contains(w)
            }
            c = Reference.absolute(c, from: folder)
            return show(send(.object(c)), c["op"]?.text ?? first)
        } catch { return fail("\(error)") }
    }

    /// name=@file: the text of a file. @@ is a plain @.
    private func filled(_ w: String) throws -> String {
        guard let eq = w.firstIndex(of: "="), w[w.index(after: eq)...].hasPrefix("@"), w[..<eq].allSatisfy({ $0.isLetter || $0.isNumber || "_-.".contains($0) }) else { return w }
        let v = w[w.index(eq, offsetBy: 2)...]
        if v.hasPrefix("@") { return String(w[...eq] + v) }
        let path = (String(v) as NSString).expandingTildeInPath
        guard let d = FileManager.default.contents(atPath: path.hasPrefix("/") ? path : folder + "/" + path) else { throw CommandError("There is no file “\(v)” to read \(w[..<eq]) from. A text that begins with @ is written @@.") }
        guard let s = String(data: d, encoding: .utf8) else { throw CommandError("“\(v)” isn't a text file.") }
        return w[...eq] + s
    }

    private func send(_ c: JSON) -> CommandResult {
        var r = router.run(c, who: who, progress: { [self] k, s in news(k, s) })
        // An export in the app: this end waits and shows how it goes.
        let waits = c["wait"] == nil || c["wait"]?.double ?? 0 > 0
        while r.ok, waits, c["op"]?.text == "export_video", let id = r.data["export"]?.text, ["waiting", "running"].contains(r.data["state"]?.text ?? "") {
            r = router.run(["op": "export_status", "export": .string(id), "wait": 20], who: who, progress: { [self] k, s in news(k, s) })
            r.ok = r.data["state"]?.text != "failed"
        }
        return r
    }

    private func show(_ result: CommandResult, _ op: String) -> Int32 {
        var r = result, file: String?, exports: [JSON] = []
        if r.picture != nil {
            let ending = r.pictureType == "image/png" ? "png" : "jpg"
            if picture == nil { CommandLineTool.tidy(NSTemporaryDirectory() + "chimeraedit/") }
            let to = picture.map { p in let s = (p as NSString).expandingTildeInPath; return s.hasPrefix("/") ? s : folder + "/" + s } ?? NSTemporaryDirectory() + "chimeraedit/\(r.project ?? "picture")-\(op)-\(Int(Date().timeIntervalSince1970 * 1000) % 100_000_000).\(ending)"
            do {
                let p = r.picture(for: to), u = try Exporter.picture(URL(fileURLWithPath: to), keep: { ProjectStore().user(of: $0) != nil }) { if let p { try Files.write(p, to: $0, lasting: false) } }, wanted = (to as NSString).lastPathComponent
                if u.lastPathComponent != wanted { r.warnings.append("There already is a “\(wanted)”, so this one is “\(u.lastPathComponent)”.") }
                file = u.path
            } catch { r.warnings.append("The picture could not be written to \(to): \(error.localizedDescription)") }
        }
        // Exports that are still running here would end with this program.
        if router.isBusy { for x in router.finish(news: { [self] k, s in news(k, s) }) { r.message += "\n" + x.message; r.ok = r.ok && x.ok; r.warnings += x.warnings; exports.append(x.data) } }
        if json {
            var o = r.json().object ?? [:]
            if let file { o["picture"] = .string(file) }
            if !exports.isEmpty { o["exports"] = .array(exports) }
            if line > 0 { note("") }
            say(JSON.object(o).string(pretty: true))
            return r.ok ? 0 : 1
        }
        if r.ok { if line > 0 { note("") }; say(r.message) } else { note("Error: \(r.message)") }
        if let file { say("Picture: \(file)") }
        for w in r.warnings { note("Note: \(w)") }
        return r.ok ? 0 : 1
    }

    /// Pictures that nobody gave a place are only to be looked at once: those from the days before go. (The app puts what is dragged into it beside them, each in
    /// a folder of its own. That stays.)
    static func tidy(_ folder: String) {
        let fm = FileManager.default
        for n in Places.names(in: URL(fileURLWithPath: folder)) where n.hasSuffix(".jpg") || n.hasSuffix(".png") {
            guard let a = try? fm.attributesOfItem(atPath: folder + n), a[.type] as? FileAttributeType == .typeRegular, let d = a[.modificationDate] as? Date, d.timeIntervalSinceNow < -86_400 else { continue }
            try? fm.removeItem(atPath: folder + n)
        }
    }

    private func help(_ name: String) -> Int32 {
        // mcp, serve and the like aren't commands but words of this tool: each has a line above.
        let own = CommandLineTool.usage.split(separator: "\n").first { $0.contains("chimeraedit \(name) ") || $0.contains("chimeraedit \(name))") }
        guard let t = Reference.help(name) ?? own?.trimmingCharacters(in: .whitespaces) else { return show(router.run(["op": "help", "command": .string(name)], who: who), "help") }
        say(t)
        return 0
    }

    private func ops(_ group: String?) -> Int32 {
        // (“ops full --json”: the tools as a model is shown them.)
        if json { say(group.flatMap { ["basic", "full", "all"].contains($0) ? MCPServer.Choice($0) : nil }.map(MCPServer.definitions) ?? Op.table.string(pretty: true)); return 0 }
        if let group { return help(group) }
        say(Reference.overview())
        return 0
    }

    /// A file with one command, a list of them, or {"project", "ops"}.
    private func apply(_ rest: [String]) -> Int32 {
        guard let path = rest.first else { return fail("Say which file: chimeraedit apply edit.json [project], or - for standard input.") }
        let full = (path as NSString).expandingTildeInPath
        guard let d = path == "-" ? FileHandle.standardInput.readDataToEndOfFile() : FileManager.default.contents(atPath: full.hasPrefix("/") ? full : folder + "/" + full) else { return fail("There is no file “\(path)”.") }
        return edit(d, project: rest.dropFirst().first, "“\(path)”")
    }

    /// Commands as JSON: one, a list, or {"project", "ops"}.
    private func edit(_ d: Data, project word: String?, _ what: String) -> Int32 {
        do {
            var j = try Reference.commands(d)
            let project = word.map { $0.hasPrefix("project=") ? String($0.dropFirst(8)) : $0 } ?? Env["PROJECT"]
            if case .array(let list) = j { j = ["op": "batch", "ops": .array(list)] }
            guard var o = j.object else { return fail("\(what) has no commands in it.") }
            if let project, o["project"] == nil { o["project"] = .string(project) }
            o = Reference.absolute(o, from: folder)
            return show(send(.object(o)), "apply")
        } catch { return fail("\(what) can't be read: \(error)") }
    }

    private func mcp(_ rest: [String]) -> Int32 {
        var tools = MCPServer.Choice.full, i = 0
        while i < rest.count {
            let w = rest[i], v = w.hasPrefix("--tools=") ? String(w.dropFirst(8)) : (w == "--tools" && i + 1 < rest.count ? rest[i + 1] : nil)
            guard let v else { return fail("mcp doesn't know “\(w)”. It takes --tools basic, full, all, or names of commands with commas.") }
            guard let c = MCPServer.Choice(v) else { return fail("--tools can be basic, full, all, or names of commands with commas, not “\(v)”.") }
            tools = c
            i += w == "--tools" ? 2 : 1
        }
        router.patience = 20
        MCPServer.serve(tools: tools, agent: who == "terminal" ? nil : who, router: router)
        return 0
    }

    /// The web API for programs that speak HTTP, when no window is wanted.
    private func serve(_ rest: [String]) -> Int32 {
        if let w = rest.first { return fail("serve doesn't take “\(w)”.") }
        if let app = AgentClient.find() { return fail("The app is running and serves the API already (version \(app.version)).") }
        router.patience = 20
        let server = AgentServer(router)
        do {
            // (Whoever reads this has read it when it goes on in its own place.)
            if try !server.goOn(router) { note("Serving http://127.0.0.1:\(server.port ?? 0)/v1/ (port and token are in \(Places.home.appendingPathComponent("agent.json").path)). Ctrl-C ends it.") }
        } catch { return fail("\(error)") }
        while end.wait(timeout: .now() + min(15, max(0.1, Afresh.pause / 4))) == .timedOut { server.rest(router) }
        server.stop()
        router.cancel()
        return 0
    }

    /// The Head that lets chats in the Chimera app make videos.
    private func chimera(_ what: String?) -> Int32 {
        let head = ChimeraHead()
        do {
            switch what {
            case nil: break
            case "add": try head.add()
            case "remove": try head.remove()
            case .some(let w): return fail("chimera takes add or remove, not “\(w)”.")
            }
        } catch { return fail(error.localizedDescription) }
        switch head.state {
        case .missing: return show(CommandResult(head.hasChimera ? "It isn't in Chimera. “chimeraedit chimera add” puts it there." : "Chimera isn't on this Mac."), "chimera")
        case .other(let name): return show(CommandResult("It isn't in Chimera, which has another Head of the same name there: “\(name)”, in \(head.folder.path)."), "chimera")
        case .older: return show(CommandResult("Chimera has an older version of it. “chimeraedit chimera add” brings it up to date."), "chimera")
        case .ready: return show(CommandResult("It is in Chimera: ask for a video in any chat. Chimera lists it under Settings → Heads. The folders with your clips and songs are in \(head.mediaFolders.path)."), "chimera")
        }
    }

    /// The signal that ended a command. Whichever thread is first to leave says so to the shell.
    private(set) var stopped: Int32?

    /// Gives up what is going on, because someone wants the program to end. False for a server: it ends by itself.
    func stop(_ signal: Int32) -> Bool {
        if serves { end.signal(); return false }
        stopped = signal
        router.cancel()
        return true
    }
}
