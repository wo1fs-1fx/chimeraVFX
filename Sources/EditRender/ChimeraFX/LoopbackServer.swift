import EditCore
import Foundation
import Network

/// A small web server that only this computer can reach, on a port the system picks.
final class LoopbackServer: @unchecked Sendable {
    /// The first part of a request: everything but its body.
    struct Request {
        var method = ""
        /// Percent-encoded, as it was sent.
        var path = ""
        var query: [String: String] = [:]
        /// Names in lower case.
        var headers: [String: String] = [:]
    }

    struct Answer {
        var status = 200
        var type = "application/json"
        var body = Data()
        var headers: [String: String] = [:]
    }

    /// What to do with a request, decided before its body is read: strangers can't make us read anything.
    enum Reply {
        case now(Answer)
        case read((Data, _ done: @escaping @Sendable (Answer) -> Void) -> Void)
    }

    let port: UInt16
    private let listener: NWListener
    private let queue: DispatchQueue
    private var open: [ObjectIdentifier: NWConnection] = [:]
    private static let mostHead = 64 << 10, mostBody = 256 << 20

    /// Returns when the port is open, which takes a few milliseconds. `handle` runs on `queue`.
    init(queue: DispatchQueue, handle: @escaping (Request) -> Reply) throws {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        p.acceptLocalOnly = true
        let l = try NWListener(using: p), ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { s in
            switch s {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        let arrived = Inbox()
        l.newConnectionHandler = { arrived.take($0) }
        l.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, case .ready = l.state, let n = l.port?.rawValue else {
            l.cancel()
            throw CommandError("ChimeraFX Studio could not open a connection on this computer.")
        }
        listener = l
        port = n
        self.queue = queue
        arrived.open(queue) { [weak self] c in self?.serve(c, handle) }
    }

    /// Holds on to connections that arrive before the server is complete.
    private final class Inbox: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [NWConnection] = []
        private var serve: ((NWConnection) -> Void)?
        func take(_ c: NWConnection) { lock.lock(); let s = serve; if s == nil { waiting.append(c) }; lock.unlock(); s?(c) }
        func open(_ q: DispatchQueue, _ s: @escaping (NWConnection) -> Void) { lock.lock(); serve = s; let w = waiting; waiting = []; lock.unlock(); w.forEach { c in q.async { s(c) } } }
    }

    func stop() {
        listener.cancel()
        queue.async { self.open.values.forEach { $0.cancel() }; self.open = [:] }
    }

    private func serve(_ c: NWConnection, _ handle: @escaping (Request) -> Reply) {
        let id = ObjectIdentifier(c)
        open[id] = c
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.open[id] = nil
            default: break
            }
        }
        c.start(queue: queue)
        // Browsers open connections ahead of time and may never use them.
        let idle = DispatchWorkItem { c.cancel() }
        queue.asyncAfter(deadline: .now() + 60, execute: idle)
        head(c, Data(), handle, idle)
    }

    private func head(_ c: NWConnection, _ got: Data, _ handle: @escaping (Request) -> Reply, _ idle: DispatchWorkItem) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, ended, error in
            guard let self, error == nil, let data, !data.isEmpty else { c.cancel(); return }
            let all = got + data
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if all.count > LoopbackServer.mostHead || ended { self.send(c, .error(431, "The request is too long.")) } else { self.head(c, all, handle, idle) }
                return
            }
            guard let r = LoopbackServer.parse(all[..<end.lowerBound]) else { idle.cancel(); self.send(c, .error(400, "Bad request.")); return }
            switch handle(r) {
            case .now(let a): idle.cancel(); self.send(c, a, withBody: r.method != "HEAD")
            case .read(let work):
                guard r.headers["transfer-encoding"] == nil, let n = Int(r.headers["content-length"] ?? "0"), n >= 0 else { idle.cancel(); self.send(c, .error(411, "The request doesn't say how long it is.")); return }
                guard n <= LoopbackServer.mostBody else { idle.cancel(); self.send(c, .error(413, "That is too large to send to chimeraEDIT (\(n >> 20) MB).")); return }
                self.body(c, Data(all[end.upperBound...]), n, idle) { b in work(b) { a in self.queue.async { self.send(c, a) } } }
            }
        }
    }

    private func body(_ c: NWConnection, _ got: Data, _ n: Int, _ idle: DispatchWorkItem, _ done: @escaping (Data) -> Void) {
        if got.count >= n { idle.cancel(); done(got.prefix(n)); return }
        c.receive(minimumIncompleteLength: 1, maximumLength: min(n - got.count, 4 << 20)) { [weak self] data, _, _, error in
            guard let self, error == nil, let data, !data.isEmpty else { c.cancel(); return }
            var all = got
            all.append(data)
            self.body(c, all, n, idle, done)
        }
    }

    private static func parse(_ head: Data) -> Request? {
        guard let text = String(data: head, encoding: .utf8) else { return nil }
        var lines = text.components(separatedBy: "\r\n")[...]
        guard let first = lines.popFirst()?.split(separator: " "), first.count == 3, first[2].hasPrefix("HTTP/1."), first[1].hasPrefix("/"), let u = URLComponents(string: String(first[1])) else { return nil }
        var r = Request(method: String(first[0]), path: u.percentEncodedPath)
        for q in u.queryItems ?? [] { r.query[q.name] = q.value ?? "" }
        for l in lines {
            guard let colon = l.firstIndex(of: ":") else { return nil }
            r.headers[l[..<colon].lowercased()] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return r
    }

    private static let words = [200: "OK", 204: "No Content", 302: "Found", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 409: "Conflict", 411: "Length Required", 413: "Content Too Large", 431: "Request Header Fields Too Large", 500: "Internal Server Error"]

    private func send(_ c: NWConnection, _ a: Answer, withBody: Bool = true) {
        // Nothing may be kept by the browser or guessed about, and no address leaks to other pages.
        let always = ["Content-Type": a.type, "Content-Length": "\(a.body.count)", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer", "Connection": "close"]
        let lines = always.merging(a.headers) { $1 }.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)\r\n" }.joined()
        var out = Data("HTTP/1.1 \(a.status) \(LoopbackServer.words[a.status] ?? "")\r\n\(lines)\r\n".utf8)
        if withBody { out.append(a.body) }
        c.send(content: out, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }
}

extension LoopbackServer.Answer {
    static func json(_ j: JSON) -> Self { Self(body: Data(j.string().utf8)) }
    static func error(_ status: Int, _ message: String) -> Self { Self(status: status, body: Data((["ok": false, "error": .string(message)] as JSON).string().utf8)) }
}
