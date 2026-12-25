@testable import EditAgent
import EditCore
import Foundation
import Testing

/// Requests as they come over the wire: in pieces, several at once, broken.
@Lane4 struct HTTPTests {
    private func read(_ s: String, step: Int = 1 << 20) throws -> [HTTP.Request] {
        var r = HTTP.Reader(), out: [HTTP.Request] = [], d = Data(s.utf8)
        while !d.isEmpty {
            r.add(d.prefix(step))
            d = Data(d.dropFirst(step))
            while let x = try r.next() { out.append(x) }
        }
        return out
    }
    private func status(_ s: String) -> Int { do { _ = try read(s); return 200 } catch { return (error as? HTTP.Refusal)?.status ?? 0 } }

    @Test func piecesMakeRequests() throws {
        let two = "POST /v1/command?a=1&b=x%20y+z HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 5\r\nX-Two: a\r\nx-two: b\r\n\r\nhelloGET / HTTP/1.1\r\nConnection: close\r\n\r\n"
        for step in [1, 2, 3, 7, 64, 9999] {
            let r = try read(two, step: step)
            #expect(r.count == 2)
            #expect(r[0].method == "POST" && r[0].path == "/v1/command" && r[0].query == ["a": "1", "b": "x y z"] && String(decoding: r[0].body, as: UTF8.self) == "hello" && r[0].headers["x-two"] == "a, b" && r[0].keepAlive)
            #expect(r[1].path == "/" && !r[1].keepAlive)
        }
        #expect(try read("GET / HTTP/1.0\r\n\r\n")[0].keepAlive == false)
        #expect(try read("GET / HTTP/1.0\r\nConnection: Keep-Alive\r\n\r\n")[0].keepAlive)
        #expect(try read("\r\n\r\nGET / HTTP/1.1\r\n\r\n").count == 1)
    }

    @Test func chunksArePutTogether() throws {
        let s = "POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6;x=y\r\n world\r\n0\r\nX-Trailer: 1\r\n\r\nGET /next HTTP/1.1\r\n\r\n"
        for step in [1, 5, 9999] {
            let r = try read(s, step: step)
            #expect(r.count == 2 && String(decoding: r[0].body, as: UTF8.self) == "hello world" && r[1].path == "/next")
        }
        #expect(status("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n") == 400)
        #expect(status("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\nfffffff\r\n") == 413)
        #expect(status("POST / HTTP/1.1\r\nTransfer-Encoding: gzip\r\n\r\n") == 501)
        // Two hundred thousand letters, each in a chunk of its own.
        let from = Date(), many = try read("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n" + String(repeating: "1\r\nx\r\n", count: 200_000) + "0\r\n\r\n")
        #expect(many.first?.body.count == 200_000 && Date().timeIntervalSince(from) < 10)
    }

    @Test func nonsenseIsRefused() {
        #expect(status("hello there\r\n\r\n") == 400)
        #expect(status("GET / SPDY/3\r\n\r\n") == 400)
        #expect(status("GET http://evil/ HTTP/1.1\r\n\r\n") == 400)
        #expect(status("GET / HTTP/1.1\r\nno colon\r\n\r\n") == 400)
        #expect(status("GET / HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\n") == 400)
        #expect(status("GET / HTTP/1.1\r\nContent-Length: -5\r\n\r\n") == 400)
        #expect(status("GET / HTTP/1.1\r\nContent-Length: 99999999999\r\n\r\n") == 413)
        #expect(status("GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: 70_000) + "\r\n\r\n") == 431)
        #expect(status("GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: 70_000)) == 431)
    }
}

/// The local web API, over real connections.
@Lane4 struct ServerTests {
    /// Projects behind a door: whoever asks for them waits until it is opened.
    private final class SlowHost: CommandHost, @unchecked Sendable {
        let inner: FileHost, door = DispatchSemaphore(value: 0), waiting = DispatchSemaphore(value: 0)
        init(_ h: FileHost) { inner = h }
        func projects() throws -> [ProjectInfo] { try inner.projects() }
        func load(_ id: ID) throws -> Project { if id == "slow" { waiting.signal(); door.wait() }; return try inner.load(id) }
        func edit<R>(_ id: ID, who: String, _ change: (inout Project) throws -> (R, String)) throws -> R { try inner.edit(id, who: who, change) }
        func create(_ p: Project, who: String) throws { try inner.create(p, who: who) }
        func remove(_ id: ID, who: String) throws -> ProjectStore.Removed { try inner.remove(id, who: who) }
        func undo(_ id: ID, redo: Bool, who: String) throws -> String? { try inner.undo(id, redo: redo, who: who) }
        var open: OpenState? { nil }
        func show(project: ID?, comp: ID?, time: Double?, select: [ID]?) throws {}
    }

    /// Sends bytes as they are, and gives what comes back until `until` is in it or the other end hangs up.
    nonisolated private func raw(_ port: UInt16, _ s: String, until: String? = nil) throws -> String {
        let f = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(f) }
        var a = sockaddr_in(), wait = timeval(tv_sec: 10, tv_usec: 0)
        a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        setsockopt(f, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        let c = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(f, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard c == 0 else { throw CommandError("no connection: \(errno)") }
        let bytes = Array(s.utf8)
        var at = 0
        while at < bytes.count { let n = bytes.withUnsafeBytes { write(f, $0.baseAddress?.advanced(by: at), bytes.count - at) }; if n <= 0 { break }; at += n }
        var out = Data(), piece = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(f, &piece, piece.count)
            if n <= 0 { break }
            out.append(contentsOf: piece[0..<n])
            if let u = until, String(decoding: out, as: UTF8.self).contains(u) { break }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private func served(_ e: CommandEngine, _ work: (UInt16, String) throws -> Void) throws {
        let s = AgentServer(engine: e)
        try s.start(from: 48210)
        defer { s.stop() }
        let port = try #require(s.port), note = try JSON.parse(Data(contentsOf: AgentServer.note))
        try work(port, try #require(note["token"]?.text))
    }
    nonisolated private func post(_ body: String, _ token: String?, _ more: String = "", host: String = "127.0.0.1") -> String {
        "POST /v1/command HTTP/1.1\r\nHost: \(host)\r\n\(token.map { "Authorization: Bearer \($0)\r\n" } ?? "")\(more)Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
    }

    @Test func onlyThoseWhoMayGetIn() throws {
        let b = try Bench.colors(), list = "{\"op\": \"read_project\", \"project\": \"trip\"}"
        try served(b.engine) { port, token in
            let mode = try FileManager.default.attributesOfItem(atPath: AgentServer.note.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            #expect(token.count >= 40)
            let health = try raw(port, "GET /v1/health HTTP/1.1\r\nHost: localhost:\(port)\r\nConnection: close\r\n\r\n")
            #expect(health.hasPrefix("HTTP/1.1 200") && health.contains("\"chimeraEDIT\"") && !health.contains(token))
            // The command of version 0.1, in a server that an agent has kept open since before an update, looks for the app by its old name.
            let old = try raw(port, "GET /v1/health HTTP/1.1\r\nHost: localhost:\(port)\r\nUser-Agent: chimeravfx (unknown version) CFNetwork/3860.500.112 Darwin/25.5.0\r\nConnection: close\r\n\r\n")
            #expect(old.hasPrefix("HTTP/1.1 200") && old.contains("\"chimeraVFX\""), "\(old)")
            #expect(try raw(port, post(list, token)).hasPrefix("HTTP/1.1 200"))
            #expect(try raw(port, post(list, nil)).hasPrefix("HTTP/1.1 401"))
            #expect(try raw(port, post(list, token + "x")).hasPrefix("HTTP/1.1 401"))
            #expect(try raw(port, post(list, String(token.dropLast()))).hasPrefix("HTTP/1.1 401"))
            #expect(try raw(port, "GET /v1/projects HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n").hasPrefix("HTTP/1.1 401"))
            // Web pages, whatever they know, and names that only lead here.
            #expect(try raw(port, post(list, token, "Origin: https://example.com\r\n")).hasPrefix("HTTP/1.1 403"))
            #expect(try raw(port, post(list, token, "Origin: null\r\n")).hasPrefix("HTTP/1.1 403"))
            #expect(try raw(port, post(list, token, "Sec-Fetch-Site: same-origin\r\n")).hasPrefix("HTTP/1.1 403"))
            #expect(try raw(port, post(list, token, host: "evil.example")).hasPrefix("HTTP/1.1 403"))
            #expect(try raw(port, post(list, token, host: "127.0.0.1.evil.example:\(port)")).hasPrefix("HTTP/1.1 403"))
            #expect(try raw(port, "GET /v1/health HTTP/1.1\r\nHost: evil.example\r\nConnection: close\r\n\r\n").hasPrefix("HTTP/1.1 403"))
            #expect(try raw(port, "GET /v1/health HTTP/1.1\r\nConnection: close\r\n\r\n").hasPrefix("HTTP/1.1 403"))
        }
        #expect(!FileManager.default.fileExists(atPath: AgentServer.note.path))
    }

    @Test func wrongRequestsGetAnAnswer() throws {
        let b = try Bench.colors()
        try served(b.engine) { port, token in
            func get(_ path: String, _ method: String = "GET") throws -> String { try raw(port, "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(token)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") }
            #expect(try get("/v2/command").hasPrefix("HTTP/1.1 404") && get("/").contains("POST /v1/command"))
            #expect(try get("/v1/command").hasPrefix("HTTP/1.1 405") && get("/v1/projects", "DELETE").hasPrefix("HTTP/1.1 405"))
            #expect(try raw(port, post("{\"op\": ", token)).hasPrefix("HTTP/1.1 400"))
            #expect(try raw(port, "POST /v1/command HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 999999999\r\n\r\n").hasPrefix("HTTP/1.1 413"))
            #expect(try raw(port, "what is this\r\n\r\n").hasPrefix("HTTP/1.1 400"))
            // A command that fails is still an answer.
            let bad = try raw(port, post("{\"op\": \"set\", \"project\": \"trip\", \"clip\": \"c99\", \"opacity\": 3}", token))
            #expect(bad.hasPrefix("HTTP/1.1 200") && bad.contains("\"ok\":false") && bad.contains("no clip “c99”"))
            #expect(try get("/v1/projects/").contains("\"trip\"") && get("/v1/ops").contains("cut_to_beat"))
            // Still alive after all that.
            #expect(try get("/v1/health").hasPrefix("HTTP/1.1 200"))
        }
    }

    @Test func oneConnectionCarriesManyRequests() throws {
        let b = try Bench.colors()
        try served(b.engine) { port, token in
            func mark(_ t: Int, _ last: Bool = false) -> String {
                let body = "{\"op\": \"add_markers\", \"project\": \"trip\", \"at\": \(t), \"name\": \"n\(t)\"}"
                return "POST /v1/command HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(token)\r\nContent-Length: \(body.utf8.count)\r\n\(last ? "Connection: close\r\n" : "")\r\n\(body)"
            }
            // Sent all at once; answered in their order.
            let all = try raw(port, mark(1) + mark(2) + mark(3, true))
            #expect(all.components(separatedBy: "HTTP/1.1 200").count == 4)
            let order = ["n1", "n2", "n3"].compactMap { all.range(of: "“\($0)”")?.lowerBound }
            #expect(order.count == 3 && order == order.sorted())
            #expect(try b.comp.markers.map(\.name) == ["n1", "n2", "n3"])
            // The client asks before it sends a body.
            let body = "{\"op\": \"status\"}"
            let r = try raw(port, "POST /v1/command HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(token)\r\nExpect: 100-continue\r\nContent-Length: \(body.utf8.count)\r\n\r\n", until: "Continue\r\n\r\n")
            #expect(r.hasPrefix("HTTP/1.1 100"))
            // Far more than it takes in at once.
            let health = "GET /v1/health HTTP/1.1\r\nHost: 127.0.0.1\r\nX: \(String(repeating: "x", count: 900))\r\n"
            let many = try raw(port, String(repeating: health + "\r\n", count: 700) + health + "Connection: close\r\n\r\n")
            #expect(many.components(separatedBy: "HTTP/1.1 200").count == 702)
        }
    }

    /// Who has no token can neither fill the memory nor stand in the door.
    @Test func strangersDontGetFar() throws {
        let b = try Bench.colors(), ask = "{\"op\": \"status\"}"
        try served(b.engine) { port, token throws in
            // The answer comes before anything of what it wants to send.
            let long = "Content-Length: 60000000\r\n\r\n", from = Date()
            for head in ["Authorization: Bearer nonsense\r\n", "", "Transfer-Encoding: chunked\r\n"] {
                #expect(try raw(port, "POST /v1/command HTTP/1.1\r\nHost: 127.0.0.1\r\n\(head)\(head.contains("chunked") ? "\r\n5\r\nhello" : long)", until: "\r\n\r\n").hasPrefix("HTTP/1.1 401"))
            }
            #expect(try raw(port, "POST /v1/command HTTP/1.1\r\nHost: evil.example\r\nAuthorization: Bearer \(token)\r\n\(long)", until: "\r\n\r\n").hasPrefix("HTTP/1.1 403"))
            #expect(Date().timeIntervalSince(from) < 5)
            // Three hundred that only hold their line open: the agent gets through.
            var open: [Int32] = []
            defer { open.forEach { close($0) } }
            for _ in 0..<300 {
                let f = socket(AF_INET, SOCK_STREAM, 0)
                var a = sockaddr_in()
                a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
                _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(f, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                _ = write(f, "POST ", 5)
                open.append(f)
            }
            for _ in 0..<5 { #expect(try raw(port, post(ask, token)).hasPrefix("HTTP/1.1 200")) }
        }
    }

    /// With two copies of the app the agents talk to the newer one, and to the older one again when that is gone.
    @Test func theNoteComesBack() throws {
        let b = try Bench.colors(), s = AgentServer(engine: b.engine), note = AgentServer.note
        func other(_ pid: Int32) -> Data { Data("{\"port\": 4, \"token\": \"x\", \"pid\": \(pid)}".utf8) }
        for (pid, stays) in [(getppid(), true), (0, false), (Int32.max, false)] {
            try Files.write(other(pid), to: note, mode: 0o600)
            try s.start(from: 48210)
            #expect(try Data(contentsOf: note) != other(pid))
            s.stop()
            #expect((try? Data(contentsOf: note)) == (stays ? other(pid) : nil))
            try? FileManager.default.removeItem(at: note)
            // One that goes on in its own place wrote its note long ago. What is there now is from an app that was opened in between.
            try Files.write(other(pid), to: note, mode: 0o600)
            try s.start(from: 48210, token: "kept")
            #expect(try (Data(contentsOf: note) == other(pid)) == stays)
            s.stop()
            #expect((try? Data(contentsOf: note)) == (stays ? other(pid) : nil))
            try? FileManager.default.removeItem(at: note)
        }
    }

    @Test func aLongCommandDoesntHoldUpOthers() throws {
        let b = try Bench.colors()
        try b.store.create(Project(id: "slow", name: "Slow", width: 100, height: 100, fps: 30))
        let host = SlowHost(FileHost(store: b.store)), slow = DispatchGroup(), first = Late<String>()
        try served(CommandEngine(host: host)) { port, token in
            let ask = post("{\"op\": \"read_project\", \"project\": \"slow\"}", token)
            slow.enter()
            Thread { first.value = try? self.raw(port, ask); slow.leave() }.start()
            host.waiting.wait()
            // The first one is stuck now.
            for i in 0..<5 {
                let r = try raw(port, post("{\"op\": \"add_markers\", \"project\": \"trip\", \"at\": \(i)}", token))
                #expect(r.hasPrefix("HTTP/1.1 200"))
            }
            #expect(first.value == nil)
            for _ in 0..<4 { host.door.signal() }
            #expect(slow.wait(timeout: .now() + 10) == .success)
            #expect(first.value?.contains("project slow") == true)
        }
    }

    /// Numbers and lists beyond all reason are refused. They don't take the app down, with somebody's work in it.
    @Test func oddJSONIsNoCrash() throws {
        let b = try Bench.colors(), deep = String(repeating: "{\"a\":", count: 400) + "1" + String(repeating: "}", count: 400)
        try served(b.engine) { port, token in
            func send(_ op: String, _ more: String) throws -> String { try raw(port, post("{\"op\": \"\(op)\", \"project\": \"trip\", \(more)}", token)) }
            let nested = try send("set", "\"clip\": \"c1\", \"set\": \(deep)"), inText = try send("set", "\"clip\": \"c1\", \"set\": \(JSON.string(deep).string())")
            #expect(nested.hasPrefix("HTTP/1.1 400") && inText.hasPrefix("HTTP/1.1"))
            for size in ["\"width\": 1e30", "\"height\": 1e30", "\"size\": 1e30", "\"size\": \"99999999999999999999999p\""] {
                let r = try send("export_video", "\"wait\": 20, \"file\": \"\(b.folder.path)/a.mp4\", \(size)")
                #expect(r.contains("too large"), "\(r)")
            }
        }
        // (Brackets in a text are no lists.)
        #expect(try JSON.parse("\"" + String(repeating: "[\\\"", count: 300) + "\"").text?.count == 600)
    }

    @Test func picturesComeRawOrInJSON() throws {
        let b = try Bench.colors(), body = "{\"op\": \"render_frame\", \"project\": \"trip\", \"at\": 1}"
        try served(b.engine) { port, token in
            var r = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)/v1/command")))
            r.httpMethod = "POST"
            r.httpBody = Data(body.utf8)
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            func send(_ r: URLRequest) throws -> (HTTPURLResponse, Data) {
                let done = DispatchSemaphore(value: 0), out = Late<(HTTPURLResponse, Data)>()
                URLSession.shared.dataTask(with: r) { d, h, _ in if let d, let h = h as? HTTPURLResponse { out.value = (h, d) }; done.signal() }.resume()
                done.wait()
                return try #require(out.value)
            }
            let (_, j) = try send(r), json = try JSON.parse(j)
            #expect(json["ok"] == true && json["picture"]?["type"] == "image/jpeg")
            #expect(Data(base64Encoded: json["picture"]?["base64"]?.text ?? "")?.starts(with: [0xFF, 0xD8]) == true)
            r.setValue("image/png", forHTTPHeaderField: "Accept")
            let (h, p) = try send(r)
            #expect(p.starts(with: [0xFF, 0xD8]) && h.mimeType == "image/jpeg" && h.value(forHTTPHeaderField: "X-Chimera-Message")?.isEmpty == false)
            // News while it works, then the result.
            r.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")
            r.httpBody = Data("{\"op\": \"contact_sheet\", \"project\": \"trip\"}".utf8)
            let lines = String(decoding: try send(r).1, as: UTF8.self).split(separator: "\n").map(String.init)
            #expect(lines.count > 1 && lines.dropLast().allSatisfy { $0.contains("\"progress\"") } && lines.last?.contains("\"result\"") == true)
        }
    }

    // MARK: The other end

    @Test func theClientFindsTheAppAndSeesThroughOldNotes() throws {
        let b = try Bench.colors(), quiet: CommandEngine.Progress = { _, _ in }
        #expect(AgentClient.find() == nil)
        let s = AgentServer(engine: b.engine), seen = Late<String>()
        s.activity = { who, op, r in seen.value = "\(who) \(op) \(r.ok)" }
        try s.start(from: 48210)
        let note = try Data(contentsOf: AgentServer.note), app = try #require(AgentClient.find())
        #expect(app.version == About.version && app.port == s.port)
        let news = Late<Int>()
        news.value = 0
        let r = try app.run(["op": "contact_sheet", "project": "trip"], who: "Zoë’s agent") { _, _ in news.value = (news.value ?? 0) + 1 }
        #expect(r.ok && r.picture?.isEmpty == false && r.project == "trip" && (news.value ?? 0) > 0)
        #expect(try app.run(["op": "add_markers", "project": "trip", "at": 1], who: "Zoë’s agent", progress: quiet).ok)
        #expect(try b.project.log.last?.who == "Zoë’s agent")
        for _ in 0..<100 where seen.value?.contains("add_markers") != true { Thread.sleep(forTimeInterval: 0.02) }
        #expect(seen.value == "Zoë’s agent add_markers true")
        // A second one takes the next port, and its note.
        let two = AgentServer(engine: b.engine)
        try two.start(from: 48210)
        #expect(two.port != s.port)
        s.stop()
        #expect(AgentClient.find()?.port == two.port)
        two.stop()
        #expect(AgentClient.find() == nil && !FileManager.default.fileExists(atPath: AgentServer.note.path))
        // Left behind by a crash: the port is closed; or the process is gone.
        try note.write(to: AgentServer.note)
        #expect(AgentClient.find() == nil)
        try Data("{\"port\": 48210, \"token\": \"x\", \"pid\": 999999, \"version\": \"1\"}".utf8).write(to: AgentServer.note)
        #expect(AgentClient.find() == nil)
        try Data("nonsense".utf8).write(to: AgentServer.note)
        #expect(AgentClient.find() == nil)
        try FileManager.default.removeItem(at: AgentServer.note)
        // It went away in between: the command comes back unsent.
        #expect(throws: AgentClient.Gone.self) { try app.run(["op": "status"], who: "x", progress: quiet) }
        do { _ = try app.run(["op": "status"], who: "x", progress: quiet) } catch { #expect((error as? AgentClient.Gone)?.sent == false) }
    }

    /// The other end of a connection as a script: what comes back for each request, in how many pieces, and whether it hangs up then.
    private final class Script: @unchecked Sendable {
        let port: UInt16
        private let fd: Int32
        /// For everything but the question whether somebody is here.
        var answer: (bytes: String, step: Int, hangsUp: Bool) = ("", 1 << 20, true)
        init() throws {
            let f = socket(AF_INET, SOCK_STREAM, 0)
            var at = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
            (at.sin_len, at.sin_family, at.sin_addr.s_addr) = (UInt8(n), sa_family_t(AF_INET), UInt32(0x7f00_0001).bigEndian)
            let ok = withUnsafeMutablePointer(to: &at) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(f, $0, n) == 0 && listen(f, 9) == 0 && getsockname(f, $0, &n) == 0 } }
            guard ok else { throw CommandError("no port") }
            (fd, port) = (f, UInt16(bigEndian: at.sin_port))
            Thread { [self] in while case let c = accept(f, nil, nil), c >= 0 { Thread { self.serve(c) }.start() } }.start()
        }
        func end() { close(fd) }
        private func serve(_ c: Int32) {
            var got = Data(), piece = [UInt8](repeating: 0, count: 1 << 16), on: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
            setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &on, 4)
            func whole() -> Bool {
                guard let r = got.range(of: Data("\r\n\r\n".utf8)) else { return false }
                let n = String(decoding: got[..<r.lowerBound], as: UTF8.self).components(separatedBy: "\r\n").first { $0.hasPrefix("Content-Length: ") }.flatMap { Int($0.dropFirst(16)) } ?? 0
                return got.count - r.upperBound >= n
            }
            while !whole(), case let n = read(c, &piece, piece.count), n > 0 { got += piece[0..<n] }
            let here = "{\"app\": \"chimeraEDIT\", \"pid\": \(getpid())}", a = got.starts(with: Data("GET /v1/health".utf8)) ? ("HTTP/1.1 200 OK\r\nContent-Length: \(here.utf8.count)\r\n\r\n\(here)", 1 << 20, false) : answer
            var left = Data(a.0.utf8)
            while !left.isEmpty {
                _ = left.prefix(a.1).withUnsafeBytes { write(c, $0.baseAddress, $0.count) }
                left = Data(left.dropFirst(a.1))
                if !left.isEmpty { usleep(300) }
            }
            // (Otherwise the line stays open: whoever waits for its end waits for long.)
            if !a.2 { _ = read(c, &piece, 1) }
            close(c)
        }
    }

    /// What the app says arrives however it comes: with its length, in chunks and little pieces, or until it hangs up. When it breaks off, that is known.
    @Test func answersInEveryForm() throws {
        let s = try Script()
        defer { s.end(); try? FileManager.default.removeItem(at: AgentServer.note) }
        try Data("{\"port\": \(s.port), \"token\": \"x\", \"pid\": \(getpid()), \"version\": \"1\"}".utf8).write(to: AgentServer.note)
        let from = Date(), app = try #require(AgentClient.find()), result = "{\"ok\": true, \"message\": \"Zoë’s film\", \"data\": {}}", news = Late<[Double]>()
        func ask(_ bytes: String, step: Int = 1 << 20, hangsUp: Bool = false) throws -> CommandResult {
            s.answer = (bytes, step, hangsUp); news.value = []
            return try app.run(["op": "status"], who: "x") { k, _ in news.value?.append(k) }
        }
        func chunk(_ t: String) -> String { "\(String(t.utf8.count, radix: 16))\r\n\(t)\r\n" }
        let head = "HTTP/1.1 200 OK\r\n", lines = "Transfer-Encoding: chunked\r\nContent-Type: application/x-ndjson\r\n\r\n", all = ["{\"progress\": 0.25, \"text\": \"a\"}\n", "{\"progress\": 0.5, \"text\": \"b\"}\n", "{\"result\": \(result)}\n"]
        #expect(try ask(head + "Content-Length: \(result.utf8.count)\r\n\r\n" + result).message == "Zoë’s film")
        #expect(try ask(head + "content-length:\(result.utf8.count)\r\n\r\n" + result, step: 1).message == "Zoë’s film")
        #expect(try ask(head + "\r\n" + result, hangsUp: true).message == "Zoë’s film")
        for step in [1, 7, 1 << 20] {
            #expect(try ask(head + lines + all.map(chunk).joined() + "0\r\n\r\n", step: step).message == "Zoë’s film" && news.value == [0.25, 0.5])
        }
        // The lines needn't end where the chunks do.
        #expect(try ask(head + lines + chunk(String(all.joined().prefix(20))) + chunk(String(all.joined().dropFirst(20))) + "0\r\n\r\n").ok && news.value == [0.25, 0.5])
        #expect(Date().timeIntervalSince(from) < 30, "it waited for the end of a line that stays open")
        for broken in ["", "HTTP/1.1 200", head + "Content-Length: 500\r\n\r\n" + result, head + lines + chunk(all[0]) + "ff\r\n{\"res", head + lines + "nonsense\r\n\r\n"] {
            do { _ = try ask(broken, hangsUp: true); Issue.record("no error: \(broken)") } catch { #expect((error as? AgentClient.Gone)?.sent == true, "\(error)") }
        }
    }

    /// Too much at once: it hangs up on it, and what it said about that still arrives.
    @Test func aCommandThatIsTooLarge() throws {
        let b = try Bench.colors(), s = AgentServer(engine: b.engine)
        try s.start(from: 48210)
        defer { s.stop() }
        let r = try #require(AgentClient.find()).run(["op": "status", "more": .string(String(repeating: "a", count: HTTP.bodyLimit + 1000))], who: "x") { _, _ in }
        #expect(!r.ok && r.message.contains("larger than 64 MB"), "\(r)")
    }

    @Test func theRouterUsesTheAppWhileItIsThere() throws {
        let b = try Bench.colors(), router = Router()
        // Closed: the files in this process's own home, where there is no “trip”.
        #expect(!router.run(["op": "read_project", "project": "trip"], who: "x").ok)
        let s = AgentServer(engine: b.engine)
        try s.start(from: 48210)
        let open = Router()
        #expect(open.run(["op": "read_project", "project": "trip"], who: "x").ok)
        #expect(!Router(offline: true).run(["op": "read_project", "project": "trip"], who: "x").ok)
        s.stop()
        // It was open a moment ago; the command is done here instead.
        #expect(open.run(["op": "list_projects"], who: "x").ok)
        #expect(!open.isBusy)
    }

    @Test func secretsAreComparedWhole() {
        #expect(AgentServer.same("abc", "abc") && !AgentServer.same("abd", "abc") && !AgentServer.same("ab", "abc") && !AgentServer.same("abcd", "abc") && !AgentServer.same("", "abc"))
    }
}
