import Foundation
import VFXAgent
import VFXCore

// `chimeravfx`: the commands of chimeraVFX for the shell, and the MCP server for AI agents.
signal(SIGPIPE, SIG_IGN)
let tool = CommandLineTool(Array(CommandLine.arguments.dropFirst()), environment: ProcessInfo.processInfo.environment)

// Ctrl-C, or whoever started it stops it: a half-written export is taken away first. The server has an end of its own.
let interrupts = [SIGINT, SIGTERM, SIGHUP].map { s in
    signal(s, SIG_IGN)
    let i = DispatchSource.makeSignalSource(signal: s, queue: .global())
    i.setEventHandler { if let stop = tool.stop { stop() } else { tool.router.cancel(); exit(128 + s) } }
    i.resume()
    return i
}

// The main thread stays free for the parts of the system that need it.
let worker = Thread { exit(tool.run()) }
worker.stackSize = 8 << 20
worker.start()
dispatchMain()
