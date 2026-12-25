import EditAgent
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
    public static let isMeant = isMeant(path: Places.started, words: Array(CommandLine.arguments.dropFirst()))

    static func isMeant(path: String, words: [String]) -> Bool {
        let file = URL(fileURLWithPath: path).standardized
        // (Built from the source it is called ChimeraEditApp, and lies in no bundle.)
        guard file.deletingLastPathComponent().lastPathComponent == "MacOS" || file.lastPathComponent == "ChimeraEditApp" else { return true }
        guard let first = words.first, first != "--drive" else { return false }
        return !first.hasPrefix("-") || first.hasPrefix("--")
    }

    /// macOS keeps what a program has freed at hand for it, some 80 MB after pictures were looked at, unless the program is started with this, as it does with
    /// services of its own. For a server, which waits most of the time, that is more than all the rest. So it starts itself once more: the same process, a few
    /// milliseconds later.
    private static func thrifty() {
        let word = Afresh.thrift
        // (It is read when a program starts. Those that this one starts, to convert a video for example, are to work as usual.)
        guard getenv(word) == nil else { unsetenv(word); return }
        guard CommandLine.arguments.dropFirst().contains(where: { $0 == "mcp" || $0 == "serve" }) else { return }
        setenv(word, "1", 1)
        var words = CommandLine.arguments.map { strdup($0) } + [nil]
        execv(Places.started, &words)
        // (Whoever fenced it in may not allow that. Then it goes on like this.)
        words.forEach { free($0) }
        unsetenv(word)
    }

    /// Does what the words after its name say, and ends the program.
    public static func run() -> Never {
        thrifty()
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
