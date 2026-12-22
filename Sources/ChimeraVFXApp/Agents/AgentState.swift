import Foundation
import Observation
import VFXAgent
import VFXCore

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
    @ObservationIgnored private var server: AgentServer?
    @ObservationIgnored private var count = 0

    func start(_ engine: CommandEngine) {
        let s = AgentServer(engine: engine)
        s.activity = { [weak self] who, op, r in self?.add(who, op, r) }
        do {
            try s.start()
            server = s
            port = s.port ?? AgentServer.defaultPort
            failure = nil
        } catch { failure = error.localizedDescription }
    }

    func stop() { server?.stop(); server = nil; port = nil }

    private func add(_ who: String, _ op: String, _ r: CommandResult) {
        count += 1
        last = Date()
        log.append(Line(id: count, at: Date(), who: who, op: op, message: r.message, ok: r.ok, project: r.project))
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }
}
