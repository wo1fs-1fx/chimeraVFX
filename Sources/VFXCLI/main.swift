import Foundation
import VFXAgent
import VFXCore

// `chimeravfx`: the commands of chimeraVFX for the shell, and the MCP server for AI agents.
signal(SIGPIPE, SIG_IGN)
let tool = CommandLineTool(Array(CommandLine.arguments.dropFirst()), environment: ProcessInfo.processInfo.environment)

// Ctrl-C takes away a half-written export before it goes.
signal(SIGINT, SIG_IGN)
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
interrupt.setEventHandler { tool.router.cancel(); exit(130) }
interrupt.resume()

// The main thread stays free for the parts of the system that need it.
let worker = Thread { exit(tool.run()) }
worker.stackSize = 8 << 20
worker.start()
dispatchMain()
