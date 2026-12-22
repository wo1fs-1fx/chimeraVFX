import AppKit

MainActor.assumeIsolated {
    #if DEBUG
    let app = CommandLine.arguments.contains("--drive") ? DriverApplication.shared : NSApplication.shared
    #else
    let app = NSApplication.shared
    #endif
    let delegate = AppDelegate()
    app.delegate = delegate
    // The delegate is weak: it has to live as long as the app.
    withExtendedLifetime(delegate) { app.run() }
}
