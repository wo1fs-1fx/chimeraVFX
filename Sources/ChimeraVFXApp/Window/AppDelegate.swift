import AppKit
import VFXAgent
import VFXCore
import VFXEffects
import VFXRender

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var model: AppModel!
    private var window: MainWindow!
    private var keys: Any?

    func applicationWillFinishLaunching(_ n: Notification) {
        Fonts.register(Places.resources)
        EffectLibrary.install()
        ChimeraFX.install()
        model = AppModel()
        NSApp.mainMenu = MainMenu.build(model, self)
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        window = MainWindow(model)
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--drive"), i + 1 < CommandLine.arguments.count {
            Driver.start(CommandLine.arguments[i + 1], model, window)
            return
        }
        #endif
        NSApp.setActivationPolicy(.regular)
        model.agents.start(CommandEngine(host: AppHost(model)))
        window.show()
        NSApp.activate(ignoringOtherApps: true)
        let last = Saved.text("lastProject", "")
        if !last.isEmpty, let p = try? model.store.load(last) { model.open(p) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// The person knows that an export stops.
    private var leaves = false

    /// Quitting waits for an answer when work can't be saved, or while something is being exported.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        model.player.pause()
        let saved = model.saveNow()
        if saved, leaves || model.exports.running == nil {
            model.agents.stop()
            return .terminateNow
        }
        window?.window.makeKeyAndOrderFront(nil)
        if !saved { model.askAboutSaving { NSApp.terminate(nil) } } else if let x = model.exports.running {
            model.panels.showExport = false
            model.panels.question = Question(title: "Quit while “\(x.name)” is being exported?", text: "The export stops, and the unfinished file is deleted.", button: "Quit Anyway", danger: true) { [weak self] in self?.leave() }
        }
        return .terminateCancel
    }

    /// Gives the export a moment to tidy up behind itself.
    private func leave(_ tries: Int = 20) {
        leaves = true
        model.exports.stopAll()
        if model.exports.running == nil || tries == 0 { NSApp.terminate(nil) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.leave(tries - 1) } }
    }

    /// Files dropped on the app's icon, or opened with it.
    func application(_ app: NSApplication, open urls: [URL]) {
        if model.project == nil { model.start.start(from: urls) } else { model.place(files: urls, at: .playhead) }
    }
}
