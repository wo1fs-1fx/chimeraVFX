import EditCore
import Foundation

/// `chimeraedit`: the commands of chimeraEDIT for the shell, and the MCP server for AI agents.
///
/// In the app bundle it is no program of its own: Contents/Helpers/chimeraedit is a link to the app's. Both need the whole engine, and it is there once this way.
public enum Tool {
    /// Whether this program was started as the tool, and is not to open a window.
    ///
    /// As the app it is started by its own name in Contents/MacOS, with nothing said to it, or only options for the system (-AppleLanguages …). Under any
    /// other name it is the tool. With a command it is, too: whoever follows links before starting something gets what they meant.
    public static let isMeant: Bool = {
        var n: UInt32 = 0
        _NSGetExecutablePath(nil, &n)
        var path = [CChar](repeating: 0, count: Int(n) + 1)
        // (As it was called, not where the link leads.)
        guard _NSGetExecutablePath(&path, &n) == 0 else { return false }
        return isMeant(path: String(cString: path), words: Array(CommandLine.arguments.dropFirst()))
    }()

    static func isMeant(path: String, words: [String]) -> Bool {
        let file = URL(fileURLWithPath: path).standardized
        // (Built from the source it is called ChimeraEditApp, and lies in no bundle.)
        guard file.deletingLastPathComponent().lastPathComponent == "MacOS" || file.lastPathComponent == "ChimeraEditApp" else { return true }
        guard let first = words.first, first != "--drive" else { return false }
        return !first.hasPrefix("-") || first.hasPrefix("--")
    }

    /// Does what the words after its name say, and ends the program.
    public static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let tool = CommandLineTool(Array(CommandLine.arguments.dropFirst()))
        // Ctrl-C, or whoever started it stops it: a half-written export is taken away first. A server ends by itself.
        let interrupts = [SIGINT, SIGTERM, SIGHUP].map { s in
            signal(s, SIG_IGN)
            let i = DispatchSource.makeSignalSource(signal: s, queue: .global())
            i.setEventHandler { if tool.stop(s) { exit(128 + s) } }
            i.resume()
            return i
        }
        // The main thread stays free for the parts of the system that need it.
        let worker = Thread { let code = tool.run(); exit(tool.stopped.map { 128 + $0 } ?? code) }
        worker.stackSize = 8 << 20
        worker.start()
        withExtendedLifetime(interrupts) { dispatchMain() }
    }
}
