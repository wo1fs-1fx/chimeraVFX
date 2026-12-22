import CoreGraphics
import Foundation
import VFXCore

/// Serves ChimeraFX Studio's pages to a window of ours, with a frame of the video to grade, and takes the finished look back.
/// Only this computer can reach it, and only with the session's token. It speaks the protocol of the ChimeraFX bridge for Craft apps.
public final class StudioSession: @unchecked Sendable {
    /// Our folder among those of the programs ChimeraFX works in.
    static let program = "chimeraVFX"
    private static let app = "chimeravfx", longest = 1600
    /// Where the Studio keeps My Looks, and the look being worked on, a moment after every change.
    static let mine = "gfxr.userLooks"
    private static let work = "gfxr.session"
    private static let types = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8", "json": "application/json", "woff2": "font/woff2",
                                "woff": "font/woff", "ttf": "font/ttf", "otf": "font/otf", "png": "image/png", "svg": "image/svg+xml", "txt": "text/plain; charset=utf-8"]

    private let queue = DispatchQueue(label: "chimerafx.studio", qos: .userInitiated)
    private var server: LoopbackServer?
    /// 24 random bytes. Other pages in a browser can't read it, and so can't reach this server.
    private let token = (0..<24).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    private let storage: URL
    private let name: String
    private let apply: @MainActor @Sendable (String) throws -> Void
    private let closed: @MainActor @Sendable () -> Void

    // Used on `queue` only.
    /// What the page starts with: the clip's look, then whatever the user makes of it, so a page that has to load again goes on from there.
    private var look: JSON?
    private var picture: CGImage
    private var preview: (width: Int, height: Int, bytes: Data)?
    private var refresh: (@MainActor @Sendable () async -> CGImage?)?
    private var serial = 0
    private var requests = 0
    private var applying = false

    private let lock = NSLock()
    private var over = false
    /// Once stopped, nobody is called any more.
    private var stopped: Bool {
        get { lock.lock(); defer { lock.unlock() }; return over }
        set { lock.lock(); over = newValue; lock.unlock() }
    }

    /// - Parameters:
    ///   - picture: the frame without the look on it.
    ///   - look: the look to start from (JSON, or the name of one), or nil to go on with what was made in the Studio last.
    ///   - name: what is being graded, shown in the Studio.
    ///   - apply: called on the main thread when the user applies a look (JSON). What it throws is shown in the Studio.
    ///   - closed: called on the main thread when the page says goodbye.
    public convenience init(picture: CGImage, look: String?, name: String, apply: @escaping @MainActor @Sendable (String) throws -> Void, closed: @escaping @MainActor @Sendable () -> Void) throws {
        try self.init(picture: picture, look: look, name: name, storage: ChimeraFX.home.appendingPathComponent(StudioSession.program, isDirectory: true), apply: apply, closed: closed)
    }

    init(picture: CGImage, look: String?, name: String, storage: URL, apply: @escaping @MainActor @Sendable (String) throws -> Void, closed: @escaping @MainActor @Sendable () -> Void) throws {
        guard FileManager.default.fileExists(atPath: StudioSession.pages.appendingPathComponent("index.html").path) else { throw CommandError("ChimeraFX Studio is missing from this copy of the app: there is no \(StudioSession.pages.path).") }
        self.picture = picture
        let text = look.flatMap { l in l.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") ? l : LookStore.shared.find(l)?.json }
        self.look = text.flatMap { try? JSON.parse($0) }
        self.name = name
        self.storage = storage
        self.apply = apply
        self.closed = closed
        server = try LoopbackServer(queue: queue) { [weak self] r in self?.route(r) ?? .now(.error(404, "Not found.")) }
    }

    deinit { server?.stop() }

    /// The page to open.
    public var url: URL { URL(string: "http://127.0.0.1:\(server?.port ?? 0)/studio/index.html?host=craft&app=\(StudioSession.app)&session=\(token)") ?? URL(fileURLWithPath: "/") }

    /// Another frame, for when the playhead moved. The page shows it at its next Reload.
    public func update(picture: CGImage) { queue.async { self.picture = picture; self.preview = nil } }

    /// Asked for the frame to show when the user presses Reload. Without it, the page gets the last one again.
    public func onReload(_ frame: @escaping @MainActor @Sendable () async -> CGImage?) { queue.async { self.refresh = frame } }

    public func stop() {
        stopped = true
        server?.stop()
    }

    // MARK: Requests

    private static var pages: URL { LookScript.folder.appendingPathComponent("studio", isDirectory: true) }

    private func route(_ r: LoopbackServer.Request) -> LoopbackServer.Reply {
        requests += 1
        // A page elsewhere could point a name of its own at this computer; then the name gives it away.
        let host = r.headers["host"]?.lowercased() ?? "", port = server?.port ?? 0
        guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else { return .now(.error(403, "Wrong host.")) }
        if r.method == "OPTIONS" { return .now(.error(403, "Cross-origin requests aren’t allowed.")) }
        if ["/", "/studio", "/studio/"].contains(r.path) { return .now(.init(status: 302, type: "text/plain", headers: ["Location": "/studio/index.html"])) }
        if r.path.hasPrefix("/studio/"), r.method == "GET" || r.method == "HEAD" { return .now(page(String(r.path.dropFirst(8)))) }
        guard r.path.hasPrefix("/api/") else { return .now(.error(404, "Not found.")) }
        let nothing = LoopbackServer.Answer(status: 204, type: "text/plain")
        // The goodbye of a page that closes can't carry a header.
        if r.path == "/api/bye", r.method == "POST" {
            if same(r.query["session"]) { leave() }
            return .now(nothing)
        }
        guard same(r.headers["x-chimerafx-session"]) else {
            return .now(.error(403, "This ChimeraFX Studio window is no longer connected to chimeraVFX. Close this window and open ChimeraFX Studio again."))
        }
        switch r.method + " " + r.path.dropFirst(5) {
        case "GET ping": return .now(nothing)
        case "GET init": return .now(start())
        case "GET image":
            guard let p = preview else { return .now(.error(404, "chimeraVFX sent no image.")) }
            return .now(.init(type: "application/octet-stream", body: p.bytes))
        case "GET storage": return .now(answer { ["value": try self.stored(r.query["key"]) ?? .null] })
        case "PUT storage": return .read { body, done in done(self.answer { try self.store(r.query["key"], try self.object(body)["value"] ?? .null); return ["ok": true] }) }
        case "POST apply": return .read { body, done in self.take(body, done) }
        case "POST render": return .read { _, done in self.reload(done) }
        default: return .now(.error(404, "Not found."))
        }
    }

    /// Takes as long for a wrong token as for the right one, so it can't be guessed bit by bit.
    private func same(_ other: String?) -> Bool {
        let a = Array(token.utf8), b = Array((other ?? "").utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private struct Refusal: Error { let status: Int, message: String }

    private func answer(_ work: () throws -> JSON) -> LoopbackServer.Answer {
        do { return .json(try work()) } catch let e as Refusal { return .error(e.status, e.message) } catch { return .error(500, "chimeraVFX: \(error)") }
    }

    private func object(_ body: Data) throws -> JSON {
        if body.isEmpty { return [:] }
        guard let j = try? JSON.parse(String(decoding: body, as: UTF8.self)) else { throw Refusal(status: 400, message: "The request isn’t JSON.") }
        return j
    }

    /// A file of the Studio, or the engine the renderer uses.
    private func page(_ path: String) -> LoopbackServer.Answer {
        guard let rel = path.removingPercentEncoding else { return .error(400, "Bad path.") }
        if rel == LookScript.engine[0], let parts = try? LookScript.engine.map({ try Data(contentsOf: LookScript.folder.appendingPathComponent($0)) }) {
            return .init(type: StudioSession.types["js"] ?? "", body: Data(parts.joined(separator: [10])))
        }
        let base = StudioSession.pages.resolvingSymlinksInPath().standardizedFileURL
        let file = base.appendingPathComponent(rel).resolvingSymlinksInPath().standardizedFileURL
        var folder: ObjCBool = false
        guard file.path.hasPrefix(base.path + "/"), FileManager.default.fileExists(atPath: file.path, isDirectory: &folder), !folder.boolValue, let data = try? Data(contentsOf: file) else { return .error(404, "Not found.") }
        return .init(type: StudioSession.types[file.pathExtension.lowercased()] ?? "application/octet-stream", body: data, headers: ["Content-Security-Policy": StudioSession.policy])
    }

    /// The page needs nothing but its own files. Whatever the name of a stranger's look may contain, it runs no code and sends nothing anywhere.
    static let policy = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'"

    /// What the page starts with: the picture, the look and the Studio's settings.
    private func start() -> LoopbackServer.Answer {
        answer {
            if self.preview == nil { self.preview = StudioSession.preview(self.picture); self.serial += 1 }
            var image = JSON.null
            if let p = self.preview { image = ["width": .number(Double(p.width)), "height": .number(Double(p.height)), "url": .string("/api/image?v=\(self.serial)")] }
            let info: [String: JSON] = ["app": .string(StudioSession.app), "appName": .string(StudioSession.program), "docName": .string(self.name), "width": .number(Double(self.picture.width)), "height": .number(Double(self.picture.height))]
            let last = (try? self.stored(StudioSession.work))?["look"], look = self.look ?? last ?? .null, settings = (try? self.stored("gfxr.settings")) ?? .null
            return ["info": .object(info), "look": look.object == nil ? .null : look, "settings": settings.object == nil ? [:] : settings, "image": image]
        }
    }

    private func reload(_ done: @escaping @Sendable (LoopbackServer.Answer) -> Void) {
        guard let refresh else { done(start()); return }
        Task { @MainActor in
            let p = await refresh()
            self.queue.async {
                if let p { self.picture = p; self.preview = nil }
                done(self.start())
            }
        }
    }

    /// The user pressed Apply.
    private func take(_ body: Data, _ done: @escaping @Sendable (LoopbackServer.Answer) -> Void) {
        do {
            guard let l = try object(body)["look"], l.object != nil else { throw Refusal(status: 400, message: "No look was sent.") }
            let look = try ChimeraFX.check(l.string())
            guard !applying else { throw Refusal(status: 409, message: "ChimeraFX is still talking to chimeraVFX. Try again in a moment.") }
            applying = true
            let apply = apply, to = name
            Task { @MainActor in
                var answer = LoopbackServer.Answer.json(["ok": true, "message": .string("Applied “\(look.name)” to \(to).")])
                if !self.stopped { do { try apply(look.json) } catch { answer = .error(409, error.localizedDescription) } }
                self.queue.async { self.applying = false }
                done(answer)
            }
        } catch let e as Refusal { done(.error(e.status, e.message)) } catch { done(.error(400, "\(error)")) }
    }

    /// The page is closing, or loading again: then it asks for something right away.
    private func leave() {
        let n = requests
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.requests == n, !self.stopped else { return }
            let closed = self.closed
            Task { @MainActor in closed() }
        }
    }

    // MARK: What the Studio keeps: My Looks, its settings

    private func file(_ key: String?) throws -> URL {
        let k = key ?? ""
        guard (1...80).contains(k.utf8.count), k.utf8.allSatisfy({ c in (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 46 || c == 95 || c == 45 }) else { throw Refusal(status: 400, message: "Bad storage key.") }
        return storage.appendingPathComponent(k + ".json")
    }

    private func stored(_ key: String?) throws -> JSON? {
        let u = try file(key)
        guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        do { return try JSON.parse(String(contentsOf: u, encoding: .utf8)) } catch { throw Refusal(status: 500, message: "The stored \(key ?? "") can’t be read (\(error)).") }
    }

    private func store(_ key: String?, _ value: JSON) throws {
        let u = try file(key)
        do {
            try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
            // Whole or not at all: a crash never leaves half a My Looks behind.
            try Data(value.string().utf8).write(to: u, options: .atomic)
        } catch { throw Refusal(status: 500, message: "The Studio could not save in \(storage.path): \(error.localizedDescription)") }
        if key == StudioSession.work { look = value["look"] }
        if key == StudioSession.mine { LookStore.shared.forget(self) }
    }

    // MARK: The picture

    /// The frame as the page wants it: at most 1600 pixels a side, 8 bits, sRGB, not multiplied by alpha, top row first.
    static func preview(_ i: CGImage) -> (width: Int, height: Int, bytes: Data)? {
        let k = min(1, Double(longest) / Double(max(i.width, i.height, 1)))
        let w = max(1, Int((Double(i.width) * k).rounded())), h = max(1, Int((Double(i.height) * k).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = c.data else { return nil }
        let bytes = p.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for n in stride(from: 0, to: w * h * 4, by: 4) {
            let a = Int(bytes[n + 3])
            guard a > 0, a < 255 else { continue }
            for c in n..<n + 3 { bytes[c] = UInt8(min(255, (Int(bytes[c]) * 255 + a / 2) / a)) }
        }
        return (w, h, Data(bytes: p, count: w * h * 4))
    }
}
