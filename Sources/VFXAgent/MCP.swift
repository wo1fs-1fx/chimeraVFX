import Foundation
import VFXCore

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

        var ops: [Op] {
            let names: [String]
            switch self {
            case .basic: names = ["guide", "list_projects", "create_project", "read_project", "import_media", "add_clip", "add_text", "set", "delete_clips", "animate", "list_effects", "add_effect", "add_transition", "cut_to_beat", "render_frame", "export_video", "batch"]
            case .full: names = ["guide", "help", "list_projects", "create_project", "read_project", "undo", "import_media", "look_at_media", "analyze_media", "add_clip", "add_text", "add_title", "add_shape", "add_generator", "get_clip", "set", "split", "trim", "move", "delete_clips",
                                 "speed_ramp", "animate", "apply_motion", "list_effects", "describe_effect", "add_effect", "set_effect", "remove_effect", "apply_look", "add_transition", "add_captions", "remove_silence", "match_loudness", "duck_music", "cut_to_beat", "render_frame", "contact_sheet", "check", "export_video", "export_status", "batch"]
            case .all: return Op.all
            case .these(let n): names = n
            }
            return names.compactMap(Op.find)
        }
    }

    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    private let run: @Sendable (JSON, String, @escaping CommandEngine.Progress) -> CommandResult
    private let write: @Sendable (Data) -> Void
    private let choice: Choice
    /// A name that was set for this agent; without one it is the client's.
    private let name: String?
    let work = DispatchQueue(label: "chimeravfx.mcp", qos: .userInitiated)
    private let lock = NSLock()
    private var client = ""
    private var stopped: Set<String> = []

    /// `write` gets whole lines, one at a time.
    public init(tools: Choice = .full, agent: String? = nil, write: @escaping @Sendable (Data) -> Void, run: @escaping @Sendable (JSON, String, @escaping CommandEngine.Progress) -> CommandResult) {
        choice = tools; name = agent; self.write = write; self.run = run
    }

    // MARK: Messages

    /// Takes one line of input. Answers go to `write`, now or when the work is done.
    public func take(_ line: Data) {
        guard line.contains(where: { $0 > 32 }) else { return }
        let j: JSON
        do { j = try JSON.parse(line) } catch { return send(["jsonrpc": "2.0", "id": .null, "error": ["code": -32700, "message": .string("That isn't JSON: \(Show.error(error))")]]) }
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
            if method == "notifications/cancelled", let r = params["requestId"] { lock.lock(); stopped.insert(r.string()); lock.unlock() }
            return done(nil)
        }
        func ok(_ r: JSON) { done(["jsonrpc": "2.0", "id": id, "result": r]) }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.text ?? "", info = params["clientInfo"]
            lock.lock(); client = info?["title"]?.text ?? info?["name"]?.text ?? ""; lock.unlock()
            ok(["protocolVersion": .string(MCPServer.versions.contains(asked) ? asked : MCPServer.versions[0]), "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "chimeravfx", "title": "chimeraVFX", "version": .string(About.version)], "instructions": .string(MCPServer.instructions)])
        case "ping": ok([:])
        case "tools/list": ok(["tools": .array(choice.ops.map(MCPServer.tool))])
        case "tools/call":
            guard let tool = params["name"]?.text else { return done(fail(id, -32602, "“name” says which tool.")) }
            let args = Call.unpacked(params["arguments"] ?? [:])
            guard args.object != nil || args == .null else { return done(fail(id, -32602, "“arguments” is an object.")) }
            let token = params["_meta"]?["progressToken"]
            work.async { [self] in
                let key = id.string()
                guard !isStopped(key) else { return done(nil) }
                let r = call(tool, args.object ?? [:], token)
                // A client that gave up doesn't want to hear about it anymore.
                if isStopped(key) { lock.lock(); stopped.remove(key); lock.unlock(); return done(nil) }
                ok(r)
            }
        case "resources/list": ok(["resources": []])
        case "resources/templates/list": ok(["resourceTemplates": []])
        case "prompts/list": ok(["prompts": []])
        case "logging/setLevel": ok([:])
        case "completion/complete": ok(["completion": ["values": []]])
        default: done(fail(id, -32601, "There is no method “\(method)” here."))
        }
    }

    private func isStopped(_ id: String) -> Bool { lock.lock(); defer { lock.unlock() }; return stopped.contains(id) }

    // MARK: Tools

    static let instructions = """
    chimeraVFX is a video editor on this Mac. Read the guide first. Usual way: create_project, import_media (full paths), add_clip / add_text / cut_to_beat, effects and animation, then look at the result with render_frame and check it, then export_video. \
    Every message names the ids of what was made (c1 is a clip, m1 a file, e1 an effect); use them in later calls. Times are seconds. Every change can be undone.
    """

    static func tool(_ o: Op) -> JSON {
        let reads = o.use == .reads || ["status", "guide", "help", "list_projects", "list_motions", "list_easings", "list_effects", "describe_effect", "list_looks", "list_transitions", "list_titles", "export_status"].contains(o.name)
        let away = ["delete_clips", "delete_range", "delete_project", "remove_media", "delete_custom_effect"].contains(o.name)
        return ["name": .string(o.name), "description": .string(o.about + "."), "inputSchema": o.schema,
                "annotations": ["title": .string(o.name.replacingOccurrences(of: "_", with: " ").capitalized), "readOnlyHint": .bool(reads && o.name != "export_video"), "destructiveHint": .bool(away), "openWorldHint": false]]
    }

    private func call(_ tool: String, _ args: [String: JSON], _ token: JSON?) -> JSON {
        var command = args
        // "command" and "run" are what models try for commands that aren't in the list.
        if Op.find(tool) == nil, ["command", "run", "runcommand", "chimeravfx"].contains(Easing.key(tool)), let inner = args["op"] ?? args["command"] ?? args["name"] {
            command["command"] = nil; command["name"] = nil
            command["op"] = inner
        } else { command["op"] = .string(tool) }
        lock.lock(); let who = name ?? (client.isEmpty ? "agent" : client); lock.unlock()
        let told = Late<(at: Date, k: Double)>()
        told.value = (.distantPast, -1)
        let r = run(.object(command), who) { [self] k, text in
            guard let token, token != .null else { return }
            // Not more than a few a second, and only forwards.
            lock.lock()
            let last = told.value ?? (.distantPast, -1), now = Date(), go = k > last.k && (now.timeIntervalSince(last.at) > 0.3 || k >= 1)
            if go { told.value = (now, k) }
            lock.unlock()
            if go { send(["jsonrpc": "2.0", "method": "notifications/progress", "params": ["progressToken": token, "progress": .number((k * 1000).rounded() / 1000), "total": 1, "message": .string(text)]]) }
        }
        return MCPServer.content(r)
    }

    /// What the model gets to read: the message with its notes, and the picture.
    static func content(_ r: CommandResult) -> JSON {
        let text = ([r.ok ? r.message : "Error: \(r.message)"] + r.warnings.map { "Note: \($0)" }).joined(separator: "\n")
        var parts: [JSON] = [["type": "text", "text": .string(text)]]
        if let p = r.picture { parts.append(["type": "image", "data": .string(p.base64EncodedString()), "mimeType": .string(r.pictureType ?? "image/jpeg")]) }
        return ["content": .array(parts), "isError": .bool(!r.ok)]
    }

    // MARK: Standard input and output

    /// Serves a client until it hangs up, then finishes exports that still run.
    public static func serve(tools: Choice, agent: String?, router: Router) {
        // Only answers may go to standard output. Whatever else prints ends up with the errors.
        let out = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        signal(SIGPIPE, SIG_IGN)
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
        var line = Data(), piece = [UInt8](repeating: 0, count: 1 << 16)
        while true {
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
