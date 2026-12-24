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
        var r = c.request("/v1/health")
        r.timeoutInterval = 2
        // The token only goes to a server that says it is this process.
        r.setValue(nil, forHTTPHeaderField: "Authorization")
        guard case .success(let (_, body)) = c.send(r), let h = try? JSON.parse(body), ["chimeraEDIT", OldName.app].contains(h["app"]?.text), h["pid"]?.int == Int(pid) else { return nil }
        return c
    }

    private func request(_ path: String) -> URLRequest {
        var u = URLComponents()
        u.scheme = "http"; u.host = "127.0.0.1"; u.port = Int(port); u.path = path
        var r = URLRequest(url: u.url ?? URL(fileURLWithPath: "/"))
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return r
    }

    /// The app went away. `sent` tells whether it may have begun with the command.
    struct Gone: Error { let sent: Bool; let reason: String }

    /// Runs a command in the app. Tells its news while it works.
    func run(_ command: JSON, who: String, progress: @escaping CommandEngine.Progress) throws -> CommandResult {
        var r = request("/v1/command")
        r.httpMethod = "POST"
        r.httpBody = command.data(pretty: false)
        r.timeoutInterval = 24 * 3600
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")
        r.setValue(who.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), forHTTPHeaderField: "X-Chimera-Actor")
        let result = Late<CommandResult>()
        switch send(r, line: { l in
            guard let j = try? JSON.parse(l) else { return }
            if let x = j["result"] { result.value = CommandResult(json: x) } else if let k = j["progress"]?.double { progress(k, j["text"]?.text ?? "") }
        }) {
        case .failure(let e):
            let code = (e as? URLError)?.code
            throw Gone(sent: ![.cannotConnectToHost, .cannotFindHost, .timedOut, .notConnectedToInternet].contains(code ?? .unknown), reason: e.localizedDescription)
        case .success(let (status, body)):
            if let v = result.value { return v }
            guard let j = try? JSON.parse(body) else { throw Gone(sent: true, reason: "status \(status)") }
            return CommandResult(json: j)
        }
    }

    // MARK: Waiting for answers

    /// Collects an answer, and hands on whole lines as they come.
    private final class Collector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        let line: ((Data) -> Void)?
        var body = Data()
        var status = 0
        var error: Error?
        private var stream = false
        init(line: ((Data) -> Void)?) { self.line = line }

        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            status = (r as? HTTPURLResponse)?.statusCode ?? 0
            stream = line != nil && r.mimeType == "application/x-ndjson"
            completionHandler(.allow)
        }
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
            body.append(d)
            guard stream else { return }
            while let i = body.firstIndex(of: 10) { line?(Data(body[body.startIndex..<i])); body = Data(body[(i + 1)...]) }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { error = e; done.signal() }
        // It never sends anyone elsewhere, so whoever does isn't it.
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private func send(_ r: URLRequest, line: ((Data) -> Void)? = nil) -> Result<(Int, Data), Error> {
        let how = URLSessionConfiguration.ephemeral
        // Straight to this Mac, whatever proxy the network has.
        how.connectionProxyDictionary = [:]
        how.httpCookieStorage = nil
        how.timeoutIntervalForRequest = r.timeoutInterval
        how.timeoutIntervalForResource = max(60, r.timeoutInterval)
        how.waitsForConnectivity = false
        let c = Collector(line: line), s = URLSession(configuration: how, delegate: c, delegateQueue: nil)
        s.dataTask(with: r).resume()
        c.done.wait()
        s.finishTasksAndInvalidate()
        if let e = c.error { return .failure(e) }
        return .success((c.status, c.body))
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

    public init(offline: Bool = false) { self.offline = offline }

    /// The engine of this process, made when it is needed.
    public var local: CommandEngine {
        lock.lock(); defer { lock.unlock() }
        if let engine { return engine }
        let e = CommandEngine(host: FileHost())
        e.patience = patience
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

    private var hasExports: Bool { lock.lock(); defer { lock.unlock() }; return engine?.exports.all.isEmpty == false }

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
