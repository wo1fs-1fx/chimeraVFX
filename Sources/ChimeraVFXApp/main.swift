import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // The delegate is weak: it has to live as long as the app.
    withExtendedLifetime(delegate) { app.run() }
}
