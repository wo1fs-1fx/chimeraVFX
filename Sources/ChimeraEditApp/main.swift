import AppKit
import EditCore
import EditTool

// Contents/Helpers/chimeraedit is a link to this program.
if Tool.isMeant { Tool.run() }

MainActor.assumeIsolated {
    #if DEBUG
    let app = CommandLine.arguments.contains("--drive") ? DriverApplication.shared : NSApplication.shared
    #else
    // Only debug builds have the driver. Without it the script would be ignored, and a window would open in front of the person.
    if CommandLine.arguments.contains("--drive") {
        FileHandle.standardError.write(Data("This build has no driver: build it with -Xswiftc -DDEBUG.\n".utf8))
        exit(2)
    }
    let app = NSApplication.shared
    #endif
    if !Saved.testing, Places.own == nil { Saved.carryOver() }
    let delegate = AppDelegate()
    app.delegate = delegate
    // The delegate is weak: it has to live as long as the app.
    withExtendedLifetime(delegate) { app.run() }
}
