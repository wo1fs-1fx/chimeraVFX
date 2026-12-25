import EditCore
import EditRender
import Foundation

/// Talks to the running app over its local web API.
public final class AgentClient: @unchecked Sendable {
    let port: UInt16
    let pid: Int32
    public let version: String
    private let token: String

    private init(port: UInt16, pid: Int32, version: String, token: String) { self.port = port; self.pid = pid; self.version = version; self.token = token }

    /// The app, if it is running and answers. A note left behind by a crash is seen through: its process is gone, or someone else has the port.
    public static func find() -> AgentClient? {
        guard let d = try? Data(contentsOf: AgentServer.note), let j = try? JSON.parse(d), let port = j["port"]?.int.flatMap(UInt16.init(exactly:)), let token = j["token"]?.text, let pid = j["pid"]?.int.flatMap(Int32.init(exactly:)), pid > 0 else { return nil }
        guard kill(pid, 0) == 0 || errno == EPERM else { return nil }
        let c = AgentClient(port: port, pid: pid, version: j["version"]?.text ?? "", token: token)
        // The token only goes to a server that says it is this process.
        guard let (_, body) = try? c.talk("GET /v1/health", limit: 2), let h = try? JSON.parse(body), ["chimeraEDIT", OldName.app].contains(h["app"]?.text), h["pid"]?.int == Int(pid) else { return nil }
        return c
    }

    /// The app went away. `sent` tells whether it may have begun with the command.
    struct Gone: Error { let sent: Bool; let reason: String }

    /// Runs a command in the app. Tells its news while it works.
    func run(_ command: JSON, who: String, progress: @escaping CommandEngine.Progress) throws -> CommandResult {
        var result: CommandResult?
        let (status, body) = try talk("POST /v1/command", ["Authorization: Bearer \(token)", "Content-Type: application/json", "Accept: application/x-ndjson", "X-Chimera-Actor: \(who.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "agent")"], command.data(), limit: 24 * 3600) { l in
            guard let j = try? JSON.parse(l) else { return }
            if let x = j["result"] { result = CommandResult(json: x) } else if let k = j["progress"]?.double { progress(k, j["text"]?.text ?? "") }
        }
        if let result { return result }
        guard let j = try? JSON.parse(body) else { throw Gone(sent: true, reason: "status \(status)") }
        return CommandResult(json: j)
    }

    /// Asks the app something over a plain connection inside this Mac, and hands on whole lines as they come. (URLSession has proxies, cookies and a cache
    /// to get ready first: 6 ms and 1 MB of every command.) Waits at most `limit` seconds for the next word of the answer.
    private func talk(_ what: String, _ headers: [String] = [], _ body: Data = Data(), limit: Int, line: ((Data) -> Void)? = nil) throws -> (status: Int, body: Data) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        func gone(_ sent: Bool) -> Gone { Gone(sent: sent, reason: String(cString: strerror(errno == 0 ? ECONNRESET : errno))) }
        guard fd >= 0 else { throw gone(false) }
        defer { close(fd) }
        var on: Int32 = 1, wait = timeval(tv_sec: limit, tv_usec: 0), to = sockaddr_in()
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        (to.sin_len, to.sin_family, to.sin_port, to.sin_addr.s_addr) = (UInt8(MemoryLayout<sockaddr_in>.size), sa_family_t(AF_INET), port.bigEndian, UInt32(0x7f00_0001).bigEndian)
        guard withUnsafePointer(to: &to, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }) == 0 else { throw gone(false) }
        let head = (["\(what) HTTP/1.1", "Host: 127.0.0.1:\(port)", "Connection: close", "Content-Length: \(body.count)"] + headers).joined(separator: "\r\n") + "\r\n\r\n"
        try (Data(head.utf8) + body).withUnsafeBytes { b in
            var at = 0
            while at < b.count {
                let n = write(fd, b.baseAddress?.advanced(by: at), b.count - at)
                if n < 0, errno == EINTR { continue }
                // (When it hangs up on a long command, it says why.)
                if n < 0 { if at > 0 { return }; throw gone(false) }
                at += n
            }
        }
        var got = Data(), piece = [UInt8](repeating: 0, count: 1 << 16)
        /// More of the answer. False at its end.
        func more() throws -> Bool {
            while true {
                errno = 0
                let n = read(fd, &piece, piece.count)
                if n < 0 { if errno == EINTR { continue }; throw gone(true) }
                got.append(contentsOf: piece[0..<n])
                return n > 0
            }
        }
        /// All until this word, which is taken away with it.
        func next(_ word: String) throws -> Data {
            while true {
                if let r = got.range(of: Data(word.utf8)) { defer { got = Data(got[r.upperBound...]) }; return Data(got[..<r.lowerBound]) }
                guard try more() else { throw gone(true) }
            }
        }
        func take(_ n: Int) throws -> Data {
            while got.count < n { guard try more() else { throw gone(true) } }
            defer { got = Data(got.dropFirst(n)) }
            return Data(got.prefix(n))
        }
        let top = String(decoding: try next("\r\n\r\n"), as: UTF8.self).lowercased(), status = top.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
        guard top.contains("transfer-encoding: chunked") else {
            let length = top.components(separatedBy: "\r\n").first { $0.hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }
            if let length { return (status, try take(max(0, length))) }
            while try more() {}
            return (status, got)
        }
        var text = Data()
        while let n = Int(String(decoding: try next("\r\n"), as: UTF8.self), radix: 16), n > 0 {
            text += try take(n)
            _ = try next("\r\n")
            while let line, let i = text.firstIndex(of: 10) { line(Data(text[..<i])); text = Data(text[(i + 1)...]) }
        }
        return (status, text)
    }
}

/// Runs commands in the app when it is open, so people see them happen, and here on the project files when it is closed.
public final class Router: @unchecked Sendable {
    private let offline: Bool
    private let lock = NSLock()
    private var engine: CommandEngine?
    private var app: AgentClient?
    private var looked = Date.distantPast
    /// Seconds this process waits for an export of its own.
    public var patience = 20.0

    /// The projects, for whoever asks this process about them. They are looked for when somebody does: whoever only wants to know the version, or what
    /// a command takes, has nothing of theirs opened or moved for that.
    public var store: ProjectStore { lock.withLock { projects } }
    private lazy var projects = ProjectStore()
    public init(offline: Bool = false) { self.offline = offline }

    /// The engine of this process, made when it is needed.
    public var local: CommandEngine {
        lock.lock(); defer { lock.unlock() }
        if let engine { return engine }
        let e = CommandEngine(host: FileHost(store: projects))
        e.patience = patience
        if let brought { e.notes = brought }
        engine = e
        return e
    }

    /// The app, looked for again every other second.
    public var remote: AgentClient? {
        if offline { return nil }
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince(looked) > 2 { app = AgentClient.find(); looked = Date() }
        return app
    }

    private var hasExports: Bool { lock.withLock { (engine?.exports.all ?? brought?.exports)?.isEmpty == false } }

    public func run(_ command: JSON, who: String, progress: @escaping CommandEngine.Progress = { _, _ in }) -> CommandResult {
        // Exports that began here go on here, also when the app was opened since.
        if hasExports, let (op, args, _) = try? CommandEngine.understand(command), ["export_status", "cancel_export"].contains(op.name) {
            let id = args.first { op.arg($0.key)?.name == "export" }?.value.text
            if id.map({ local.exports[$0] != nil }) ?? true { return local.run(command, who: who, progress: progress) }
        }
        guard let app = remote else { return local.run(command, who: who, progress: progress) }
        do { return try app.run(command, who: who, progress: progress) } catch {
            lock.lock(); self.app = nil; looked = .distantPast; lock.unlock()
            // It was closed before it got the command: then it is done here.
            guard let g = error as? AgentClient.Gone, g.sent else { return local.run(command, who: who, progress: progress) }
            return CommandResult(ok: false, "The app closed or stopped answering while it worked on this (\(g.reason)). Look with read_project whether it was done before trying again.")
        }
    }

    /// Exports that still run in this process.
    public var isBusy: Bool { lock.lock(); let e = engine; lock.unlock(); return e?.exports.busy ?? false }

    /// What the engine of this process knows, for a server that starts anew. The new one makes its own with the first command, which gets it then.
    var notes: CommandEngine.Notes? {
        get { lock.withLock { engine?.notes ?? brought } }
        set { lock.withLock { brought = newValue; if let engine, let newValue { engine.notes = newValue } } }
    }
    private var brought: CommandEngine.Notes?

    /// Waits for them, telling how far they are.
    public func finish(news: @escaping (Double, String) -> Void = { _, _ in }) -> [CommandResult] {
        lock.lock(); let e = engine; lock.unlock()
        guard let e else { return [] }
        return e.exports.all.filter { !$0.isOver }.compactMap { j in e.exports.wait(j.id, .infinity, news: news).map { CommandResult(ok: $0.state == .done, $0.text, project: $0.project, data: $0.json, warnings: $0.state == .done ? $0.problems : []) } }
    }

    /// Stops them and takes away what was half written.
    public func cancel() {
        lock.lock(); let e = engine; lock.unlock()
        let some = e?.exports.all.filter { !$0.isOver } ?? []
        for j in some { e?.exports.stop(j.id) }
        // Not for long: the first frame of a video can take seconds, and who ends a program doesn't wait for that.
        for j in some { e?.exports.wait(j.id, 0.5) }
        Exporter.clearAway()
    }
}
