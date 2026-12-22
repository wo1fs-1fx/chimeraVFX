import Foundation
import Observation
import VFXAgent
import VFXCore

/// Does for the person at the Mac what there are commands for that agents use too: it listens to files, away from the main thread, and changes
/// the project. What comes of it counts as the person's own change, under the name of the menu item.
@MainActor @Observable
final class Helper {
    /// What it is doing, in a few words. It does one thing at a time.
    private(set) var doing: String?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let host: AppHost
    @ObservationIgnored let engine: CommandEngine

    init(_ m: AppModel) {
        model = m
        host = AppHost(m, forPerson: true)
        engine = CommandEngine(host: host)
    }

    func run(_ name: String, _ words: String, _ command: JSON, then: @escaping @MainActor (CommandResult) -> Void) {
        guard let model, let id = model.project?.id else { return }
        guard doing == nil else { model.say("One moment, please: “\(doing ?? "")” is still going on."); return }
        doing = name
        host.name = name
        var c = command.object ?? [:]
        c["project"] = .string(id)
        c["comp"] = .string(model.compID)
        let engine = engine, order = JSON.object(c)
        // What is done in a blink needs no words.
        let wait = DispatchWorkItem { MainActor.assumeIsolated { model.say(words, busy: true) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: wait)
        DispatchQueue.global(qos: .userInitiated).async {
            let r = engine.run(order, who: name)
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                wait.cancel()
                self?.doing = nil
                if model.toast?.busy ?? false { model.endToast() }
                then(r)
            } }
        }
    }
}
