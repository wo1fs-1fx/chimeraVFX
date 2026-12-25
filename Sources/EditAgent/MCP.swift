import EditCore
import EditRender
import Foundation

/// The commands as tools of the Model Context Protocol: JSON lines over standard input and output.
/// Commands run one after the other in the order they were asked for; everything else is answered at once.
public final class MCPServer: @unchecked Sendable {
    /// Which tools a client is shown. Every command works, shown or not.
    public enum Choice: Sendable, Equatable {
        /// For small models: enough to make a whole video.
        case basic
        case full
        /// Every single command.
        case all
        case these([String])

        public init?(_ s: String) {
            switch s.lowercased() {
            case "basic", "small", "min", "simple": self = .basic
            case "full", "default", "standard": self = .full
            case "all", "everything": self = .all
            default:
                let names = s.split(whereSeparator: { ",; ".contains($0) }).map(String.init)
                guard !names.isEmpty, names.allSatisfy({ Op.find($0) != nil }) else { return nil }
                self = .these(names)
            }
        }

        var tools: [ToolLists.Tool] {
            switch self {
            case .basic: return ToolLists.basic
            case .full: return ToolLists.full
            case .all: return Op.all.map { ($0, $0.args) }
            case .these(let names): return names.compactMap(Op.find).map { ($0, $0.args) }
            }
        }
    }

    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    private let run: @Sendable (JSON, String, @escaping CommandEngine.Progress) -> CommandResult
    private let write: @Sendable (Data) -> Void
    private let choice: Choice
    /// A name that was set for this agent; without one it is the client's.
    private let name: String?
    let work = DispatchQueue(label: "chimeraedit.mcp", qos: .userInitiated)
    private let lock = NSLock()
    private var client = ""
    /// Calls that aren't answered yet, by their ids, and those of them nobody wants to hear about any more.
    private var waiting: Set<String> = []
    private var stopped: Set<String> = []
    /// Only touched on `work`.
    private var echo = Echo()
    /// A tool was called since it began or gave its memory back. (Only for the thread that reads.)
    private var hasWorked = false
    /// When the last call was answered.
    private var answered = Date.distantPast

    /// `write` gets whole lines, one at a time.
    public init(tools: Choice = .full, agent: String? = nil, write: @escaping @Sendable (Data) -> Void, run: @escaping @Sendable (JSON, String, @escaping CommandEngine.Progress) -> CommandResult) {
        choice = tools; name = agent; self.write = write; self.run = run
    }

    // MARK: Messages

    /// Takes one line of input. Answers go to `write`, now or when the work is done.
    public func take(_ line: Data) {
        guard line.contains(where: { $0 > 32 }) else { return }
        let j: JSON
        do { j = try JSON.parse(line, levels: 64) } catch {
            // (Somebody waits for the answer to it, if its number can be read.)
            return send(fail(MCPServer.id(in: line), -32700, "That isn't JSON: \(Show.error(error))"))
        }
        // Several at once, as the protocol allowed for a while.
        if case .array(let list) = j {
            guard !list.isEmpty else { return send(fail(.null, -32600, "The list is empty.")) }
            let all = DispatchGroup(), box = Late<[JSON]>()
            box.value = []
            for m in list { all.enter(); handle(m) { r in self.lock.lock(); if let r { box.value?.append(r) }; self.lock.unlock(); all.leave() } }
            all.notify(queue: work) { if let v = box.value, !v.isEmpty { self.send(.array(v)) } }
            return
        }
        handle(j) { if let r = $0 { self.send(r) } }
    }

    /// The “id” of a message that can't be read as a whole, or null.
    static func id(in line: Data) -> JSON {
        let b = [UInt8](line)
        var depth = 0, i = 0
        while i < b.count {
            switch b[i] {
            case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
            case UInt8(ascii: "\""):
                let start = i + 1
                i = start
                while i < b.count, b[i] != UInt8(ascii: "\"") { i += b[i] == UInt8(ascii: "\\") ? 2 : 1 }
                guard depth == 1, i < b.count, b[start..<i].elementsEqual("id".utf8) else { break }
                let rest = b[(i + 1)...].drop { $0 <= 32 }
                guard rest.first == UInt8(ascii: ":") else { break }
                let value = rest.dropFirst().drop { $0 <= 32 }
                // A name in quotes, or a number.
                if value.first == UInt8(ascii: "\"") {
                    guard let end = value.dropFirst().firstIndex(of: UInt8(ascii: "\"")) else { return .null }
                    return .string(String(decoding: value[(value.startIndex + 1)..<end], as: UTF8.self))
                }
                return Double(String(decoding: value.prefix { "+-.0123456789eE".utf8.contains($0) }, as: UTF8.self)).map(JSON.number) ?? .null
            default: break
            }
            i += 1
        }
        return .null
    }

    /// Waits until everything that was asked for is done.
    public func drain() { work.sync {} }

    private func send(_ j: JSON) {
        lock.lock(); defer { lock.unlock() }
        write(j.data(pretty: false) + Data("\n".utf8))
    }

    private func fail(_ id: JSON, _ code: Int, _ s: String) -> JSON { ["jsonrpc": "2.0", "id": id, "error": ["code": .num(code), "message": .string(s)]] }

    private func handle(_ m: JSON, _ done: @escaping (JSON?) -> Void) {
        guard let o = m.object, let method = o["method"]?.text else {
            // An answer to something: this server never asks.
            if m["result"] != nil || m["error"] != nil { return done(nil) }
            return done(fail(m["id"] ?? .null, -32600, "That isn't a request: it has no “method”."))
        }
        let params = o["params"] ?? .null
        // Without an id nobody waits for an answer.
        guard let id = o["id"], id != .null else {
            // (One that was answered in the meantime has nothing to stop, and its id may come again.)
            if method == "notifications/cancelled", let r = params["requestId"]?.string() { lock.withLock { if waiting.contains(r) { stopped.insert(r) } } }
            return done(nil)
        }
        func ok(_ r: JSON) { done(["jsonrpc": "2.0", "id": id, "result": r]) }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.text ?? "", info = params["clientInfo"]
            lock.lock(); client = info?["title"]?.text ?? info?["name"]?.text ?? ""; lock.unlock()
            ok(["protocolVersion": .string(MCPServer.versions.contains(asked) ? asked : MCPServer.versions[0]), "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "chimeraedit", "title": "chimeraEDIT", "version": .string(About.version)], "instructions": .string(MCPServer.instructions)])
        case "ping": ok([:])
        case "tools/list": ok(["tools": .array(choice.tools.map(MCPServer.tool))])
        case "tools/call":
            guard let tool = params["name"]?.text else { return done(fail(id, -32602, "“name” says which tool.")) }
            let args = Call.unpacked(params["arguments"] ?? [:])
            guard args.object != nil || args == .null else { return done(fail(id, -32602, "“arguments” is an object.")) }
            let token = params["_meta"]?["progressToken"], key = id.string()
            hasWorked = true
            lock.withLock { _ = waiting.insert(key) }
            work.async { [self] in
                let r: JSON? = lock.withLock { stopped.contains(key) } ? .none : .some(call(tool, args.object ?? [:], token))
                let gone = lock.withLock { waiting.remove(key); answered = Date(); return stopped.remove(key) != nil }
                if let r, !gone { ok(r) } else { done(nil as JSON?) }
            }
        case "resources/list": ok(["resources": []])
        case "resources/templates/list": ok(["resourceTemplates": []])
        case "prompts/list": ok(["prompts": []])
        case "logging/setLevel": ok([:])
        case "completion/complete": ok(["completion": ["values": []]])
        default: done(fail(id, -32601, "There is no method “\(method)” here."))
        }
    }

    // MARK: Tools

    static let instructions = """
    chimeraEDIT is a video editor on this Mac. Usual way for a new video: create_project, import_media (full paths), add_clip / add_text / cut_to_beat, effects and animation, then look at the result with render_frame and check it, then export_video. For a project that is there: read_project first. The guide says how to make it good, with whole edits to copy.
    - The main lane is the story: its clips follow each other by themselves, so add them in their order without “at”. Texts and overlays lie above it, music below.
    - Every message names the ids of what was made (c1 is a clip, m1 a file, e1 an effect); use them in later calls. Times are seconds; "end", "end of c3" and "beat 8" (of the music) work too.
    - Pictures of another shape than the video: "fit": "fill", or fit_media. Music that ends with the video: add_clip with "end": "end" and "fadeOut": 2. To take a part out: delete_range.
    - An error says what to send instead: change the call, never repeat it. Every change can be undone.
    """

    static func tool(_ t: ToolLists.Tool) -> JSON {
        let o = t.op
        let away = ["delete_clips", "delete_range", "delete_project", "remove_media", "delete_custom_effect"].contains(o.name)
        return ["name": .string(o.name), "description": .string(o.about + "."), "inputSchema": o.schema(t.args),
                "annotations": ["title": .string(o.name.replacingOccurrences(of: "_", with: " ").capitalized), "readOnlyHint": .bool(o.onlyLooks), "destructiveHint": .bool(away), "openWorldHint": false]]
    }

    /// What a client is shown before it calls anything, a line for each tool. docs/tools has it for those who can't run this.
    public static func definitions(_ c: Choice) -> String {
        "{\"instructions\": \(JSON.string(instructions).string()),\n\"tools\": [\n\(c.tools.map { tool($0).string() }.joined(separator: ",\n"))\n]}"
    }

    private func call(_ tool: String, _ args: [String: JSON], _ token: JSON?) -> JSON {
        var command = args
        // "command" and "run" are what models try for commands that aren't in the list.
        if Op.find(tool) == nil, ["command", "run", "runcommand", "chimeraedit", OldName.tool].contains(Easing.key(tool)), let inner = args["op"] ?? args["command"] ?? args["name"] {
            command["command"] = nil; command["name"] = nil
            command["op"] = inner
        } else {
            // (Which command `help` is to be about.)
            if Easing.key(tool) == "help", command["command"] == nil, let about = args["op"] ?? args["tool"] { command["command"] = about; command["tool"] = nil }
            command["op"] = .string(tool)
        }
        lock.lock(); let who = name ?? (client.isEmpty ? "agent" : client); lock.unlock()
        // (Also by the name another program has for it: “ripple_delete” is delete_range here, and is remembered as that.)
        let read = try? CommandEngine.understand(.object(command)), op = read?.op, said = read?.args ?? args
        // Who names no project goes on with the one of the last call, whatever is open in the app.
        let forgot = op.map { ($0.use != .none && $0.name != "delete_project" || $0.name == "batch") && !Missing.project(in: said) } ?? false
        if let op { command = echo.patient(op, Call.opened(command, op)) }
        if forgot, let op, let p = echo.project { command = MCPServer.goingOn(command, op, p) }
        // (Not in a batch: that is one step, and has its own order.)
        func look(_ id: ID) -> CommandResult { run(["op": "read_project", "project": .string(id)], who) { _, _ in } }
        func changed(_ id: ID) -> Double? { look(id).data["modified"]?.double }
        let undone = op.flatMap { echo.forgotUndo($0, said, changed: changed) }.map { takeBack("Trim", .string($0), who) } ?? false
        let told = Late<(at: Date, k: Double)>(), left = op.flatMap { echo.again($0, said) }.flatMap(changed), from = Date()
        told.value = (.distantPast, -1)
        func send() -> CommandResult { run(.object(command), who) { [self] k, text in
            guard let token, token != .null else { return }
            // Not more than a few a second, and only forwards.
            lock.lock()
            let last = told.value ?? (.distantPast, -1), now = Date(), go = k > last.k && (now.timeIntervalSince(last.at) > 0.3 || k >= 1)
            if go { told.value = (now, k) }
            lock.unlock()
            if go { self.send(["jsonrpc": "2.0", "method": "notifications/progress", "params": ["progressToken": token, "progress": .number((k * 1000).rounded() / 1000), "total": 1, "message": .string(text)]]) }
        } }
        var r = send()
        // A name that several projects have means the one this conversation was about last.
        if !r.ok, let ids = r.data["projects"]?.strings, let p = echo.last(of: ids), let word = r.data["called"]?.text {
            // (The steps of a batch say it as well.)
            func meant(_ c: [String: JSON]) -> [String: JSON] { Dictionary(uniqueKeysWithValues: c.map { ($0, Missing.project(in: [$0: $1]) && $1.text?.trimmingCharacters(in: .whitespaces) == word ? .string(p) : $1.object.map { .object(meant($0)) } ?? $1) }) }
            command = meant(command)
            if let k = command.keys.first(where: { op?.arg($0)?.name == "ops" }), let ops = Call.unpacked(command[k] ?? .null).array { command[k] = .array(ops.map { $0.object.map { .object(meant($0)) } ?? $0 }) }
            r = send()
            // (Once. After that it is what the name means here.)
            if echo.isNew(word, for: p) { r.warnings.insert("“\(word)” was taken as \(p), the one you worked on last. \(Read.list(ids.filter { $0 != p })) \(ids.count == 2 ? "is" : "are") called that too.", at: 0) }
        }
        if let op {
            echo.who = CommandEngine.author(who)
            r = echo.hear(op, said, r, from: from, left: left, read: look)
            r.message = echo.home(r.message)
            if undone { r.warnings.insert("The trim before was taken back first: it had kept only this part.", at: 0) }
            if forgot, !echo.told, r.ok, op.use == .changes, let p = r.project { r.warnings.append("Without “project” it goes on with “\(p)”."); echo.told = true }
        }
        return MCPServer.content(r)
    }

    /// The call with the project of the last one. Where a step of a batch names another, only those before it get that: the ones after it go on with the other.
    private static func goingOn(_ command: [String: JSON], _ op: Op, _ p: ID) -> [String: JSON] {
        func read(_ j: JSON) -> (op: Op, names: Bool)? { (try? CommandEngine.understand(j)).map { ($0.op, Missing.project(in: $0.args)) } }
        guard op.name == "batch", let k = command.keys.first(where: { op.arg($0)?.name == "ops" }), var ops = Call.unpacked(command[k] ?? .null).array, let i = ops.firstIndex(where: { read($0)?.names ?? false }) else {
            return command.merging(["project": .string(p)]) { $1 }
        }
        for n in 0..<i { if let o = ops[n].object, let use = read(ops[n])?.op.use, use != .none { ops[n] = .object(o.merging(["project": .string(p)]) { $1 }) } }
        return command.merging([k: .array(ops)]) { $1 }
    }

    /// Undoes the last change if it is this one. Another agent may have done something since, perhaps the same kind of thing, which stays.
    private func takeBack(_ what: String, _ project: JSON, _ who: String) -> Bool {
        func send(_ op: JSON) -> CommandResult { run(["op": op, "project": project], who) { _, _ in } }
        let r = send("undo")
        if r.ok, !r.message.hasPrefix("Undid: \(what)") || Echo.others(r.message) { _ = send("redo"); return false }
        return r.ok
    }

    /// What the model gets to read: the message with its notes, and the picture.
    static func content(_ r: CommandResult) -> JSON {
        let text = ([r.ok ? r.message : "Error: \(r.message)"] + r.warnings.map { "Note: \($0)" }).joined(separator: "\n")
        var parts: [JSON] = [["type": "text", "text": .string(text)]]
        if let p = r.picture { parts.append(["type": "image", "data": .string(p.base64EncodedString()), "mimeType": .string(r.pictureType ?? "image/jpeg")]) }
        return ["content": .array(parts), "isError": .bool(!r.ok)]
    }

    // MARK: Memory is given back

    /// What a server that starts anew takes along.
    private struct Luggage: Codable { let client: String, echo: Echo, exports: [Exports.Job] }
    private static let luggage = "CHIMERAEDIT_GO_ON"
    /// Milliseconds without a call until then. (CHIMERAEDIT_REST is for tests.)
    private static let pause = Env["REST"].flatMap(Int32.init) ?? 120_000

    /// A server lives as long as its client, and waits most of the time. Once it has drawn something it keeps some hundred megabytes for that, which no
    /// call gives back: the system's models for looking at pictures, compiled shaders, and what the allocator holds on to. So when nothing was asked for two
    /// minutes it starts anew in its own place. It stays the same process for its client, knows what it knew, and takes five megabytes.
    private func rest(_ out: Int32, _ router: Router, _ program: ProjectStore.Stamp?) {
        guard hasWorked else { return }
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        while true {
            // (Counted from the last answer: some clients ask every now and then whether it is still there.)
            let left = lock.withLock { waiting.isEmpty ? Double(MCPServer.pause) - Date().timeIntervalSince(answered) * 1000 : Double(MCPServer.pause) }
            let n = poll(&input, 1, Int32(left.clamped(0, Double(MCPServer.pause)).rounded(.up)))
            if n < 0, errno == EINTR { continue }
            guard n == 0 else { return }
            guard left <= 0 else { continue }
            // (An export still runs. Its end isn't heard here, so it is looked at again.)
            guard !router.isBusy else { lock.withLock { answered = Date() }; continue }
            hasWorked = false
            MediaPool.closeFiles()
            // (When the app was replaced, this one goes on as it is: the new one may be another version, or one that macOS still asks about.)
            guard MCPServer.footprint > 40 << 20, let program, program == ProjectStore.Stamp(URL(fileURLWithPath: Places.started)) else { return }
            let bag = Luggage(client: lock.withLock { client }, echo: work.sync { echo }, exports: Array(router.past.suffix(20)))
            guard let d = try? JSONEncoder().encode(bag) else { return }
            setenv(MCPServer.luggage, String(decoding: d, as: UTF8.self), 1)
            // Of what is open only the three go along.
            for f in 3..<min(10_240, max(4, getdtablesize())) { _ = fcntl(f, F_SETFD, FD_CLOEXEC) }
            dup2(out, STDOUT_FILENO)
            var words = CommandLine.arguments.map { strdup($0) } + [nil]
            execv(Places.started, &words)
            // (Whoever fenced it in may not allow that. Then it goes on like this.)
            dup2(STDERR_FILENO, STDOUT_FILENO)
            words.forEach { free($0) }
            unsetenv(MCPServer.luggage)
            return
        }
    }

    /// Where the one before it stopped.
    private func goOn(_ router: Router) {
        guard let s = getenv(MCPServer.luggage).map({ String(cString: $0) }) else { return }
        unsetenv(MCPServer.luggage)
        guard let bag = try? JSONDecoder().decode(Luggage.self, from: Data(s.utf8)) else { return }
        client = bag.client; echo = bag.echo; router.past = bag.exports
    }

    /// The memory macOS counts for this process, in bytes.
    private static var footprint: Int {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return r == KERN_SUCCESS ? Int(i.phys_footprint) : 0
    }

    // MARK: Standard input and output

    /// Serves a client until it hangs up, then finishes exports that still run.
    public static func serve(tools: Choice, agent: String?, router: Router) {
        // Only answers may go to standard output. Whatever else prints ends up with the errors.
        let out = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        signal(SIGPIPE, SIG_IGN)
        let program = ProjectStore.Stamp(URL(fileURLWithPath: Places.started))
        let server = MCPServer(tools: tools, agent: agent, write: { d in
            d.withUnsafeBytes { b in
                var at = 0
                while at < b.count {
                    let n = Darwin.write(out, b.baseAddress?.advanced(by: at), b.count - at)
                    if n < 0, errno == EINTR { continue }
                    if n <= 0 { return }
                    at += n
                }
            }
        }, run: { router.run($0, who: $1, progress: $2) })
        server.goOn(router)
        var line = Data(), piece = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            if line.isEmpty { server.rest(out, router, program) }
            let n = read(STDIN_FILENO, &piece, piece.count)
            if n < 0, errno == EINTR { continue }
            if n <= 0 { break }
            var rest = piece[0..<n]
            while let i = rest.firstIndex(of: 10) {
                line.append(contentsOf: rest[rest.startIndex..<i])
                server.take(line)
                line = Data()
                rest = rest[(i + 1)...]
            }
            line.append(contentsOf: rest)
            if line.count > HTTP.bodyLimit { line = Data(); server.send(server.fail(.null, -32600, "That line is too long.")) }
        }
        if !line.isEmpty { server.take(line) }
        server.drain()
        _ = router.finish()
    }
}
