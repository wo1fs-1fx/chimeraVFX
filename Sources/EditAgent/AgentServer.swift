import EditCore
import Foundation
import Network

/// The local web API of the running app: 127.0.0.1 only, with a token.
public final class AgentServer: @unchecked Sendable {
    public static let defaultPort: UInt16 = 47830
    /// Port and token for the command line tool, readable by this user only.
    static var note: URL { Places.home.appendingPathComponent("agent.json") }

    private let made: () -> CommandEngine
    public var engine: CommandEngine { made() }
    /// The port it listens on, once it does.
    public private(set) var port: UInt16?
    /// Called on the main thread with each command that arrives: who sent it, what it was, whether it worked.
    public var activity: (@MainActor @Sendable (_ who: String, _ op: String, _ result: CommandResult) -> Void)?

    private let queue = DispatchQueue(label: "chimeraedit.server")
    /// Commands run side by side, so a long one doesn't hold up the others. Not without a limit: macOS has some sixty threads for a program,
    /// and when commands hold them all, what they wait for (looking at a picture needs threads, too) never gets one.
    private let work: OperationQueue = {
        let q = OperationQueue()
        q.name = "chimeraedit.commands"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 24
        return q
    }()
    private var listener: NWListener?
    private var token = ""
    private var lines: [ObjectIdentifier: Line] = [:]
    /// The note of another copy of the app that was running already. It gets it back.
    private var before: Data?
    private let lock = NSLock()

    public init(engine: CommandEngine) { made = { engine } }
    /// For a program without a window. Its engine is made with the first command.
    public init(_ router: Router) { made = { router.local } }
    deinit { stop() }

    /// macOS lets an app nap that nobody sees. It hardly gets a turn then while other programs keep the Mac busy: a command that takes 10 ms took
    /// seconds. So it is awake from when one arrives until half a minute after the last. (The Mac itself may go to sleep.)
    private final class Awake: @unchecked Sendable {
        private let lock = NSLock()
        private var activity: NSObjectProtocol?, busy = 0, turns = 0, worked: Date?
        /// Seconds since the last command. nil while one runs, and when there was none.
        var rested: Double? { lock.withLock { busy > 0 ? nil : worked.map { Date().timeIntervalSince($0) } } }
        func forget() { lock.withLock { worked = nil } }
        func begin() {
            lock.lock(); defer { lock.unlock() }
            busy += 1; turns += 1
            if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Working for an agent") }
        }
        /// - Parameter isWork: a command, and not somebody who only asks whether we are here.
        func end(_ isWork: Bool = true) {
            lock.lock(); defer { lock.unlock() }
            busy -= 1
            if isWork { worked = Date() }
            guard busy == 0 else { return }
            let mine = turns
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30) { [self] in
                lock.lock(); defer { lock.unlock() }
                guard turns == mine, let a = activity else { return }
                activity = nil
                ProcessInfo.processInfo.endActivity(a)
            }
        }
    }
    private let awake = Awake()

    // MARK: Memory is given back

    private struct Bag: Luggage { let port: UInt16, token: String; var notes: CommandEngine.Notes? }

    /// Whether agent.json is ours. An app that was opened beside us puts in its own, and gives ours back when it quits: until then nobody would find us again.
    private var isNoted: Bool { (try? Data(contentsOf: AgentServer.note)).flatMap { try? JSON.parse($0) }?["pid"]?.int == Int(getpid()) }
    /// Nobody is in the middle of saying something.
    private var isQuiet: Bool { let all = lock.withLock { Array(lines.values) }; return queue.sync { all.allSatisfy(\.isQuiet) } }

    /// For a program without a window, to be asked now and then: when no command came for two minutes, this starts anew (see `Afresh`), at the same address
    /// and with the same token. (Who knocks in those thirty milliseconds finds nobody.)
    public func rest(_ router: Router) {
        guard let s = awake.rested, s > Afresh.pause, !router.isBusy, Afresh.isDue, isNoted, isQuiet else { return }
        lock.lock(); let at = port ?? AgentServer.defaultPort, mine = token; lock.unlock()
        Afresh.begin(Bag(port: at, token: mine, notes: router.notes))
        // (It may not. That is asked again after the next command.)
        awake.forget()
    }

    /// Starts listening, where the one before it stopped if this one goes on in its place.
    /// - Returns: whether it does.
    public func goOn(_ router: Router) throws -> Bool {
        let bag = Afresh.bag(Bag.self)
        router.notes = bag?.notes
        try start(from: bag?.port ?? AgentServer.defaultPort, token: bag?.token)
        return bag != nil
    }

    /// Starts listening (on this port or, when it is taken, one of the next) and writes agent.json (port, token) for the command line tool.
    public func start(from first: UInt16 = AgentServer.defaultPort, token kept: String? = nil) throws {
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
        token = kept ?? Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let note: JSON = ["port": .num(Int(port)), "token": .string(token), "pid": .num(Int(getpid())), "version": .string(About.version)]
        lock.unlock()
        let ours = note.data(pretty: true), there = try? Data(contentsOf: AgentServer.note)
        before = there.flatMap { AgentServer.isRunning($0) ? $0 : nil }
        // (Who goes on in its own place finds its own note. To write the same again could fail, on a full disk, and end it. An app may also have been opened in
        // this very moment: then its note stays.)
        guard there != ours, kept == nil || before == nil else { return }
        do { try Files.write(ours, to: AgentServer.note, mode: 0o600) } catch { stop(); throw error }
    }

    /// Whether a note is from another program that is still there.
    private static func isRunning(_ note: Data) -> Bool {
        guard let pid = (try? JSON.parse(note))?["pid"]?.int, pid > 0, pid != Int(getpid()), let p = pid_t(exactly: pid) else { return false }
        return kill(p, 0) == 0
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
        guard !mine.isEmpty, let d = try? Data(contentsOf: AgentServer.note), (try? JSON.parse(d))?["token"]?.text == mine else { return }
        if let before, AgentServer.isRunning(before) { try? Files.write(before, to: AgentServer.note, mode: 0o600) } else { try? FileManager.default.removeItem(at: AgentServer.note) }
    }

    private static let most = 200

    private func accept(_ c: NWConnection) {
        // (The tool first asks whether somebody is here. By the time its command comes, this app is wide awake.)
        awake.begin(); awake.end(false)
        lock.lock()
        // Somebody who only holds connections open doesn't keep the agents out.
        if lines.count >= AgentServer.most, let old = lines.values.filter({ !$0.isKnown }).min(by: { $0.since < $1.since }) {
            lines[ObjectIdentifier(old)] = nil
            old.close()
        }
        guard listener != nil, lines.count < AgentServer.most else { lock.unlock(); c.cancel(); return }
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

    /// What only those may do who can read our note: everything but asking whether we are here, and sending more than a line.
    private static let stranger = HTTP.Refusal(status: 401, message: "Send the token from \(AgentServer.note.path): “Authorization: Bearer <token>”.")
    fileprivate func gate(_ r: HTTP.Request) -> HTTP.Refusal? { refusal(r) ?? (knows(r) ? nil : AgentServer.stranger) }

    fileprivate func knows(_ r: HTTP.Request) -> Bool {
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
        if path == "/v1/health" {
            // (A command from before the new name knows the app by the old one only. It would take it for closed, and work on the files behind it.)
            let isOld = r.headers["user-agent"]?.lowercased().hasPrefix(OldName.tool) == true
            return done(.json(200, ["ok": true, "app": .string(isOld ? OldName.app : "chimeraEDIT"), "version": .string(About.version), "pid": .num(Int(getpid()))]))
        }
        guard knows(r) else { return no(AgentServer.stranger.status, AgentServer.stranger.message) }
        awake.begin()
        work.addOperation { [self] in
            defer { awake.end() }
            switch path {
            case "/v1/ops": done(.json(200, ["ok": true, "ops": Op.table]))
            case "/v1/projects":
                do { done(.json(200, ["ok": true, "projects": .array(try engine.host.projects().map { JSON.from($0) })])) } catch { no(500, Show.error(error)) }
            default:
                let body: JSON
                do { body = try JSON.parse(r.body) } catch { return no(400, "The body isn't JSON: \(Show.error(error)). A command looks like \(Op.sample)") }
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
        awake.begin()
        defer { awake.end() }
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
        /// Nothing more is taken from it.
        private var refused = false
        /// Nothing is read from it until the request before is answered, so whoever only sends has to wait instead of filling the memory.
        private var waits = false
        private var idle: DispatchWorkItem?
        let since = DispatchTime.now()
        /// It has shown the token.
        private(set) var isKnown = false
        /// Nothing was said that isn't answered. (To be asked on the queue.)
        var isQuiet: Bool { !busy && reader.isEmpty }

        init(_ c: NWConnection, _ s: AgentServer, _ q: DispatchQueue) {
            self.c = c; server = s; queue = q
            reader.gate = { [weak s] r in s?.gate(r) }
        }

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
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { [weak self] d, _, end, e in
                guard let self, !over else { return }
                if let d, !refused { reader.add(d) }
                if e != nil { return finish() }
                ended = end
                if !busy { step() }
                if end { if !busy || refused { finish() } } else if busy, !refused { waits = true } else { receive() }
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
                isKnown = isKnown || server?.knows(r) ?? false
                server?.answer(r) { [weak self] a in self?.queue.async { self?.reply(a, r) } }
            } catch {
                let x = error as? HTTP.Refusal ?? HTTP.Refusal(status: 400, message: "\(error)"), body = (["ok": false, "message": .string(x.message)] as JSON).data(pretty: false)
                busy = true; refused = true
                send(HTTP.head(x.status, type: "application/json", length: body.count, keepAlive: false) + body) { [weak self] in
                    // Hanging up on somebody who is still sending would take the answer from them.
                    self?.queue.asyncAfter(deadline: .now() + ([401, 403, 413].contains(x.status) ? 0.5 : 0)) { self?.finish() }
                }
            }
        }

        private func reply(_ a: Answer, _ r: HTTP.Request) {
            guard !over else { return }
            let keep = r.keepAlive && !(ended && reader.isEmpty)
            func next() {
                guard keep else { return finish() }
                busy = false
                rest()
                step()
                guard !busy || refused else { return }
                if ended { finish() } else if waits { waits = false; receive() }
            }
            switch a {
            case .json(let status, let j):
                let body = j.data(pretty: false)
                send(HTTP.head(status, type: "application/json; charset=utf-8", length: body.count, keepAlive: keep) + body, next)
            case .raw(let status, let type, let body, let more): send(HTTP.head(status, type: type, length: body.count, keepAlive: keep, more: more) + body, next)
            case .news(let run):
                send(HTTP.head(200, type: "application/x-ndjson; charset=utf-8", length: nil, keepAlive: keep))
                server?.work.addOperation { [self] in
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
