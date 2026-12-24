import EditAgent
import EditCore
import Foundation
import Observation

/// The link to AI agents: whether they can reach the app, and what they did.
@MainActor @Observable
final class AgentState {
    struct Line: Identifiable { let id: Int; let at: Date; let who: String; let op: String; let message: String; let ok: Bool; let project: ID? }
    /// Newest last.
    private(set) var log: [Line] = []
    private(set) var port: UInt16?
    private(set) var failure: String?
    /// When the last command came in: the lamp flickers.
    private(set) var last: Date?
    /// Whether agents may connect at all.
    private(set) var allowed = Saved.bool("agents", true)
    /// The port asked for. When another program has it, one of the next is used.
    private(set) var wanted = Int(Saved.number("agentPort", Double(AgentServer.defaultPort)))
    /// What the projects are called that commands were about.
    private(set) var names: [ID: String] = [:]
    @ObservationIgnored private var server: AgentServer?
    @ObservationIgnored private var engine: CommandEngine?
    @ObservationIgnored private var count = 0

    var lamp: AgentNode.State { port != nil ? .on : (failure != nil ? .trouble : .off) }
    var address: String { "127.0.0.1:\(port ?? AgentServer.defaultPort)" }
    /// Where the token for direct requests is written down.
    static var file: URL { Places.home.appendingPathComponent("agent.json") }

    func start(_ m: AppModel) {
        let e = CommandEngine(host: AppHost(m))
        m.exports.follow(e)
        engine = e
        if allowed { listen() }
    }

    private func listen() {
        guard server == nil, let engine else { return }
        let s = AgentServer(engine: engine)
        s.activity = { [weak self] who, op, r in self?.add(who, op, r) }
        do {
            try s.start(from: UInt16(clamping: wanted))
            server = s
            port = s.port ?? AgentServer.defaultPort
            failure = nil
        } catch { failure = error.localizedDescription }
    }

    func stop() { server?.stop(); server = nil; port = nil }

    func allow(_ on: Bool) {
        allowed = on
        Saved.set("agents", on)
        failure = nil
        if on { listen() } else { stop() }
    }

    func retry() { stop(); listen() }

    func use(port p: Int) {
        guard p != wanted else { return }
        wanted = p
        Saved.set("agentPort", Double(p))
        if allowed { retry() }
    }

    /// Shuts out everyone who knows the old token. Agents that go through the command line tool read the new one by themselves.
    func renewToken() {
        stop()
        try? FileManager.default.removeItem(at: AgentState.file)
        listen()
    }

    func clear() { log = [] }

    #if DEBUG
    /// For pictures: looks connected (or stuck) without opening a port.
    func pretend(_ trouble: String?) { port = trouble == nil ? AgentServer.defaultPort : nil; failure = trouble }
    #endif

    func add(_ who: String, _ op: String, _ r: CommandResult) {
        count += 1
        last = Date()
        log.append(Line(id: count, at: Date(), who: who, op: op, message: r.message, ok: r.ok, project: r.project))
        if log.count > 500 { log.removeFirst(log.count - 500) }
        if let p = r.project, names[p] == nil || Op.find(op)?.group == .projects { learn(p) }
    }

    private func learn(_ p: ID) {
        guard let host = engine?.host else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let n = (try? host.projects())?.first(where: { $0.id == p })?.name else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.names[p] = n } }
        }
    }
}
