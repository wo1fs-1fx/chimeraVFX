import Foundation
import VFXCore
import VFXRender

/// The answer to a command.
public struct CommandResult: Sendable {
    public var ok: Bool
    /// What happened, or what is wrong and how to fix it, written to be read by people and agents.
    public var message: String
    public var project: ID?
    public var data: JSON
    public var warnings: [String]
    /// A picture that goes with it (PNG or JPEG): rendered frames, contact sheets.
    public var picture: Data?
    public init(ok: Bool = true, _ message: String, project: ID? = nil, data: JSON = .null, warnings: [String] = [], picture: Data? = nil) {
        self.ok = ok; self.message = message; self.project = project; self.data = data; self.warnings = warnings; self.picture = picture
    }
}

/// Runs the commands that people's scripts and AI agents send, over any of the ways in (command line, MCP, HTTP, the app).
public final class CommandEngine: @unchecked Sendable {
    public let host: CommandHost
    public init(host: CommandHost) { self.host = host }

    /// One command: `{"op": "add_text", "project": "…", …}`. Never throws: errors come back as results.
    public func run(_ command: JSON, who: String) -> CommandResult { CommandResult(ok: false, "Commands are not built yet.") }
}
