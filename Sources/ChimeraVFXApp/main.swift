import AppKit

MainActor.assumeIsolated {
    #if DEBUG
    let app = CommandLine.arguments.contains("--drive") ? DriverApplication.shared : NSApplication.shared
    #else
    // Release builds have no test driver. One that is asked to follow a script must not open its window on someone's display instead.
    if CommandLine.arguments.contains("--drive") { print("--drive needs a debug build, or a release build made with -Xswiftc -DDEBUG"); exit(2) }
    let app = NSApplication.shared
    #endif
    let delegate = AppDelegate()
    app.delegate = delegate
    // The delegate is weak: it has to live as long as the app.
    withExtendedLifetime(delegate) { app.run() }
}
