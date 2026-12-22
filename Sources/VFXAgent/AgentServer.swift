import Foundation
import Network
import VFXCore

/// The local web API of the running app: 127.0.0.1 only, with a token.
public final class AgentServer: @unchecked Sendable {
    public static let defaultPort: UInt16 = 47830
    /// Port and token for the command line tool, readable by this user only.
    static var note: URL { Places.home.appendingPathComponent("agent.json") }

    public let engine: CommandEngine
    /// The port it listens on, once it does.
    public private(set) var port: UInt16?
    /// Called on the main thread with each command that arrives: who sent it, what it was, whether it worked.
    public var activity: (@MainActor @Sendable (_ who: String, _ op: String, _ result: CommandResult) -> Void)?

    private let queue = DispatchQueue(label: "chimeravfx.server")
    /// Commands run side by side, so a long one doesn't hold up the others.
    private let work = DispatchQueue(label: "chimeravfx.commands", qos: .userInitiated, attributes: .concurrent)
    private var listener: NWListener?
    private var token = ""
    private var lines: [ObjectIdentifier: Line] = [:]
    private let lock = NSLock()

    public init(engine: CommandEngine) { self.engine = engine }
    deinit { stop() }

    /// Starts listening (on this port or, when it is taken, one of the next) and writes agent.json (port, token) for the command line tool.
    public func start(from first: UInt16 = AgentServer.defaultPort) throws {
        guard listener == nil else { return }
        let end = first > .max - 39 ? .max : first + 39
        var last: Error?
        for p in first...end {
            do { try listen(on: p); break } catch { last = error }
        }
        guard let port else { throw CommandError("The agent server could not start: no port from \(first) to \(end) is free\(last.map { " (\($0))" } ?? "").") }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { stop(); throw CommandError("The agent server could not make a token.") }
        lock.lock()
        token = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let note: JSON = ["port": .num(Int(port)), "token": .string(token), "pid": .num(Int(getpid())), "version": .string(About.version)]
        lock.unlock()
        do { try Files.write(note.data(pretty: true), to: AgentServer.note, mode: 0o600) } catch { stop(); throw error }
    }

    private func listen(on p: UInt16) throws {
        guard let at = NWEndpoint.Port(rawValue: p) else { throw CommandError("bad port") }
        let how = NWParameters.tcp
        // Nobody outside this Mac can even knock.
        how.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: at)
        (how.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
        let l = try NWListener(using: how), ready = DispatchSemaphore(value: 0), result = Late<Result<Void, Error>>()
        l.stateUpdateHandler = { s in
            switch s {
            case .ready: result.value = .success(()); ready.signal()
            case .failed(let e): result.value = .failure(e); ready.signal()
            case .waiting(let e): result.value = .failure(e); ready.signal()
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, case .success = result.value else {
            l.cancel()
            if case .failure(let e) = result.value { throw e }
            throw CommandError("no answer from the network system")
        }
        lock.lock(); listener = l; port = p; lock.unlock()
    }

    public func stop() {
        lock.lock()
        let l = listener, open = Array(lines.values), mine = token
        listener = nil; port = nil; lines = [:]; token = ""
        lock.unlock()
        l?.cancel()
        open.forEach { $0.close() }
        // Another copy of the app may have written its own by now.
        if !mine.isEmpty, let d = try? Data(contentsOf: AgentServer.note), (try? JSON.parse(d))?["token"]?.text == mine { try? FileManager.default.removeItem(at: AgentServer.note) }
    }

    private func accept(_ c: NWConnection) {
        lock.lock()
        guard listener != nil, lines.count < 200 else { lock.unlock(); c.cancel(); return }
        let l = Line(c, self, queue)
        lines[ObjectIdentifier(l)] = l
        lock.unlock()
        l.open()
    }

    fileprivate func forget(_ l: Line) { lock.lock(); lines[ObjectIdentifier(l)] = nil; lock.unlock() }

    // MARK: Answers

    enum Answer { case json(Int, JSON), raw(Int, String, Data, [String: String]), /// Lines of news, then the result.
        news((@escaping (JSON) -> Void) -> Void) }

    /// Who may talk to it at all: programs on this Mac that aren't web pages.
    private func refusal(_ r: HTTP.Request) -> HTTP.Refusal? {
        if r.headers["origin"] != nil || r.headers["sec-fetch-site"] != nil { return HTTP.Refusal(status: 403, message: "Web pages can't use this.") }
        let host = (r.headers["host"] ?? "").lowercased(), port = port.map { ":\($0)" } ?? ""
        guard ["127.0.0.1", "localhost", "[::1]"].contains(where: { host == $0 || host == $0 + port }) else { return HTTP.Refusal(status: 403, message: "Only for programs on this Mac, at 127.0.0.1.") }
        return nil
    }

    private func knows(_ r: HTTP.Request) -> Bool {
        lock.lock(); let mine = token; lock.unlock()
        let given = r.headers["authorization"] ?? "", t = given.lowercased().hasPrefix("bearer ") ? given.dropFirst(7).trimmingCharacters(in: .whitespaces) : ""
        return !mine.isEmpty && AgentServer.same(t, mine)
    }

    /// Takes the same time however much of it is right.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = UInt(bitPattern: x.count ^ y.count)
        for i in y.indices { diff |= UInt(y[i] ^ (i < x.count ? x[i] : 0)) }
        return diff == 0
    }

    fileprivate func answer(_ r: HTTP.Request, _ done: @escaping (Answer) -> Void) {
        func no(_ status: Int, _ s: String) { done(.json(status, ["ok": false, "message": .string(s)])) }
        if let e = refusal(r) { return no(e.status, e.message) }
        let paths = ["/v1/health": "GET", "/v1/ops": "GET", "/v1/projects": "GET", "/v1/command": "POST"], path = r.path.hasSuffix("/") && r.path.count > 1 ? String(r.path.dropLast()) : r.path
        guard let method = paths[path] else { return no(404, "There is nothing at \(r.path). There are GET /v1/health, GET /v1/ops, GET /v1/projects and POST /v1/command.") }
        guard r.method == method else { return no(405, "Use \(method) for \(path).") }
        if path == "/v1/health" { return done(.json(200, ["ok": true, "app": "chimeraVFX", "version": .string(About.version), "pid": .num(Int(getpid()))])) }
        guard knows(r) else { return no(401, "Send the token from \(AgentServer.note.path): “Authorization: Bearer <token>”.") }
        work.async { [self] in
            switch path {
            case "/v1/ops": done(.json(200, ["ok": true, "ops": Op.table]))
            case "/v1/projects":
                do { done(.json(200, ["ok": true, "projects": .array(try engine.host.projects().map { JSON.from($0) })])) } catch { no(500, Show.error(error)) }
            default:
                let body: JSON
                do { body = try JSON.parse(r.body) } catch { return no(400, "The body isn't JSON: \(Show.error(error)). A command looks like \(Op.find("add_text")?.exampleJSON ?? "")") }
                let who = r.headers["x-chimera-actor"].map { $0.removingPercentEncoding ?? $0 } ?? "agent", accept = r.headers["accept"]?.lowercased() ?? ""
                if accept.contains("application/x-ndjson") {
                    return done(.news { [self] tell in
                        let result = run(body, who) { k, s in tell(["progress": .number(k), "text": .string(s)]) }
                        tell(["result": result.json(picture: true)])
                    })
                }
                let result = run(body, who) { _, _ in }
                if accept.hasPrefix("image/"), let p = result.picture { return done(.raw(200, result.pictureType ?? "image/jpeg", p, ["X-Chimera-Message": result.message.components(separatedBy: "\n")[0].addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""])) }
                done(.json(200, result.json(picture: true)))
            }
        }
    }

    private func run(_ command: JSON, _ who: String, _ news: @escaping CommandEngine.Progress) -> CommandResult {
        let result = engine.run(command, who: who, progress: news)
        if let activity {
            let op = (try? CommandEngine.understand(command).op.name) ?? "?", who = CommandEngine.author(who)
            Task { @MainActor in activity(who, op, result) }
        }
        return result
    }

    // MARK: One connection

    /// Reads requests one after the other and answers them in that order.
    fileprivate final class Line: @unchecked Sendable {
        private let c: NWConnection
        private weak var server: AgentServer?
        private let queue: DispatchQueue
        private var reader = HTTP.Reader()
        private var busy = false
        private var over = false
        private var ended = false
        private var idle: DispatchWorkItem?

        init(_ c: NWConnection, _ s: AgentServer, _ q: DispatchQueue) { self.c = c; server = s; queue = q }

        func open() {
            c.stateUpdateHandler = { [weak self] s in
                switch s {
                case .failed, .cancelled: self?.finish()
                default: break
                }
            }
            c.start(queue: queue)
            rest()
            receive()
        }

        func close() { queue.async { self.finish() } }

        private func finish() {
            guard !over else { return }
            over = true
            idle?.cancel()
            c.cancel()
            server?.forget(self)
        }

        /// Hangs up when nothing comes for two minutes.
        private func rest() {
            idle?.cancel()
            let i = DispatchWorkItem { [weak self] in guard let self, !busy else { return }; finish() }
            idle = i
            queue.asyncAfter(deadline: .now() + 120, execute: i)
        }

        private func receive() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] d, _, end, e in
                guard let self, !over else { return }
                if let d { reader.add(d) }
                if e != nil { return finish() }
                ended = end
                if !busy { step() }
                if end { if !busy { finish() } } else { receive() }
            }
        }

        private func step() {
            do {
                guard let r = try reader.next() else {
                    if reader.wantsContinue { reader.continued(); send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)) }
                    return
                }
                busy = true
                idle?.cancel()
                server?.answer(r) { [weak self] a in self?.queue.async { self?.reply(a, r) } }
            } catch {
                let x = error as? HTTP.Refusal ?? HTTP.Refusal(status: 400, message: "\(error)"), body = (["ok": false, "message": .string(x.message)] as JSON).data(pretty: false)
                busy = true
                send(HTTP.head(x.status, type: "application/json", length: body.count, keepAlive: false) + body) { [weak self] in self?.finish() }
            }
        }

        private func reply(_ a: Answer, _ r: HTTP.Request) {
            guard !over else { return }
            let keep = r.keepAlive && !ended
            func next() {
                guard keep else { return finish() }
                busy = false
                rest()
                step()
            }
            switch a {
            case .json(let status, let j):
                let body = j.data(pretty: false)
                send(HTTP.head(status, type: "application/json; charset=utf-8", length: body.count, keepAlive: keep) + body, next)
            case .raw(let status, let type, let body, let more): send(HTTP.head(status, type: type, length: body.count, keepAlive: keep, more: more) + body, next)
            case .news(let run):
                send(HTTP.head(200, type: "application/x-ndjson; charset=utf-8", length: nil, keepAlive: keep))
                server?.work.async { [self] in
                    run { j in let line = HTTP.chunk(j.data(pretty: false) + Data("\n".utf8)); self.queue.async { self.send(line) } }
                    queue.async { self.send(HTTP.chunk(Data()), next) }
                }
            }
        }

        private func send(_ d: Data, _ then: (() -> Void)? = nil) {
            guard !over else { return }
            c.send(content: d, completion: .contentProcessed { [weak self] e in
                if e != nil { self?.finish() } else { then?() }
            })
        }
    }
}
