import Foundation
import VFXCore

/// The local web API of the running app: 127.0.0.1 only, with a token.
public final class AgentServer: @unchecked Sendable {
    public static let defaultPort: UInt16 = 47830
    public let engine: CommandEngine
    /// The port it listens on, once it does.
    public private(set) var port: UInt16?
    /// Called on the main thread with each command that arrives: who sent it, what it was, whether it worked.
    public var activity: (@MainActor @Sendable (_ who: String, _ op: String, _ result: CommandResult) -> Void)?

    public init(engine: CommandEngine) { self.engine = engine }
    /// Starts listening and writes agent.json (port, token) for the command line tool.
    public func start() throws {}
    public func stop() {}
}
