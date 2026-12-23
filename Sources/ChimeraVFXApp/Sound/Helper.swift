import Foundation
import Observation
import os
import VFXAgent
import VFXCore

/// Does for the person at the Mac what there are commands for that agents use too: it listens to files, away from the main thread, and changes
/// the project. What comes of it counts as the person's own change, under the name of the menu item.
@MainActor @Observable
final class Helper {
    /// What it is doing, in a few words. It does one thing at a time.
    private(set) var doing: String?
    /// How much of it is done, from 0 to 1.
    private(set) var part = 0.0
    @ObservationIgnored private let halt = OSAllocatedUnfairLock(initialState: false)
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let host: AppHost
    /// Says what it is doing, in some words, with how far it is and the button that stops it.
    @ObservationIgnored private var tell: (@MainActor (String) -> Void)?
    @ObservationIgnored let engine: CommandEngine

    init(_ m: AppModel) {
        model = m
        host = AppHost(m, forPerson: true)
        engine = CommandEngine(host: host)
        engine.stops = { [halt] in halt.withLock { $0 } }
    }

    /// Returns whether it has begun. When another project was opened meanwhile, the work is still done in this one, and nobody hears of it (`then`).
    /// - Parameter stops: it says how far it is, and can be stopped: with its button or Escape. What is done by then stays.
    @discardableResult
    func run(_ name: String, _ words: String, _ command: JSON, stops: Bool = false, then: @escaping @MainActor (CommandResult) -> Void) -> Bool {
        guard let model, let id = model.project?.id else { return false }
        guard doing == nil else { tell?("One moment, please: “\(doing ?? "")” is still going on."); return false }
        doing = name; part = 0
        halt.withLock { $0 = false }
        host.name = name
        let stop: @MainActor () -> Void = { [halt] in halt.withLock { $0 = true } }, buttons: [AppModel.Toast.Button] = stops ? [.init(title: "Stop", run: stop)] : []
        let share: @MainActor () -> Double = { [weak self] in self?.part ?? 0 }
        if stops { model.giveUp = stop }
        tell = { model.say($0, busy: true, share: stops ? share : nil, buttons) }
        var c = command.object ?? [:]
        c["project"] = .string(id)
        c["comp"] = .string(model.compID)
        let engine = engine, order = JSON.object(c), news: CommandEngine.Progress = { [weak self] k, _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.part = k } } }
        // What is done in a blink needs no words.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { MainActor.assumeIsolated { [weak self] in
            if self?.doing == name { self?.tell?(words) }
        } }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = engine.run(order, who: name, progress: news)
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                self?.doing = nil; self?.tell = nil
                if stops { model.giveUp = nil }
                if model.toast?.busy ?? false { model.endToast() }
                if model.project?.id == id { then(r) }
            } }
        }
        return true
    }
}
