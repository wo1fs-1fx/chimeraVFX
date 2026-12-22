import AppKit
import Combine
import VFXCore
import VFXEffects
import VFXRender

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var model: AppModel!
    private var window: MainWindow!
    private var ends: DispatchSourceSignal?
    private var effects: AnyCancellable?

    func applicationWillFinishLaunching(_ n: Notification) {
        Fonts.register(Places.resources)
        EffectLibrary.install()
        ChimeraFX.install()
        model = AppModel()
        NSApp.mainMenu = MainMenu.build(model, self)
        // Effects that agents write are in its lists too. (Not while a menu is open: the run loop is in another mode then.)
        effects = NotificationCenter.default.publisher(for: EffectRegistry.changed).debounce(for: 0.3, scheduler: RunLoop.main).sink { [weak self] _ in
            if let self { NSApp.mainMenu = MainMenu.build(self.model, self) }
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        window = MainWindow(model)
        // Scripts and agents end programs with kill: what was done in the last second is saved then, too.
        signal(SIGTERM, SIG_IGN)
        ends = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        ends?.setEventHandler { [weak self] in MainActor.assumeIsolated {
            guard let self else { return }
            self.model.saveNow(); self.model.finish(); self.model.agents.stop()
            Exporter.clearAway()
            exit(0)
        } }
        ends?.resume()
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--drive"), i + 1 < CommandLine.arguments.count {
            Driver.start(CommandLine.arguments[i + 1], model, window)
            return
        }
        #endif
        NSApp.setActivationPolicy(.regular)
        model.agents.start(model)
        window.show()
        NSApp.activate(ignoringOtherApps: true)
        let last = Saved.text("lastProject", ""), store = model.store
        if !last.isEmpty, store.exists(last) {
            do { model.open(try store.load(last)) } catch { if let p = store.problems().first(where: { $0.id == last }) { model.start.explain(p) } }
        }
        DispatchQueue.global(qos: .background).async { store.emptyTrash() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// The person knows that an export stops.
    private var leaves = false

    /// Quitting waits for an answer when work can't be saved, or while something is being exported.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        model.player.pause()
        let saved = model.saveNow()
        model.start.settle()
        if saved, leaves || model.exports.running.isEmpty {
            model.agents.stop()
            model.finish()
            return .terminateNow
        }
        window?.window.makeKeyAndOrderFront(nil)
        if !saved { model.askAboutSaving { NSApp.terminate(nil) } } else {
            let all = model.exports.running + model.exports.waiting, one = all.count == 1
            model.panels.showExport = false
            model.panels.question = Question(title: "Quit while \(one ? "“\(all[0].name)” is" : "\(all.count) files are") being exported?", text: one ? "The export stops, and the unfinished file is deleted." : "The exports stop, and what is unfinished is deleted.",
                                             button: "Quit", cancel: "Keep Exporting", danger: true) { [weak self] in self?.leave() }
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ n: Notification) { Exporter.clearAway() }

    /// Gives the export a moment to tidy up behind itself.
    private func leave(_ tries: Int = 20) {
        leaves = true
        model.exports.stopAll()
        if model.exports.running.isEmpty || tries == 0 { NSApp.terminate(nil) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.leave(tries - 1) } }
    }

    /// Files dropped on the app's icon, or opened with it.
    func application(_ app: NSApplication, open urls: [URL]) {
        if model.project == nil { model.start.start(from: urls) } else { model.place(files: urls, at: .playhead) }
    }
}
