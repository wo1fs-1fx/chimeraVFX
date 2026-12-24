import EditAgent
import EditCore
import Foundation
import Observation
import os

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
    @ObservationIgnored let engine: CommandEngine

    init(_ m: AppModel) {
        model = m
        host = AppHost(m, forPerson: true)
        engine = CommandEngine(host: host)
        engine.stops = { [halt] in halt.withLock { $0 } }
    }

    /// Begins with it, unless something else is still going on. When its project was closed meanwhile it is finished all the same, but `then`
    /// doesn't hear of it: in another project the same ids are other things.
    /// - Parameter stops: it says how far it is, and can be stopped: with its button or Escape. What is done by then stays.
    @discardableResult
    func run(_ name: String, _ words: String, _ command: JSON, stops: Bool = false, then: @escaping @MainActor (CommandResult) -> Void) -> Bool {
        guard let model, let project = model.project else { return false }
        guard doing == nil else { model.say("One moment, please: “\(doing ?? "")” is still going on."); return false }
        doing = name; part = 0
        halt.withLock { $0 = false }
        host.name = name
        let stop: @MainActor () -> Void = { [halt] in halt.withLock { $0 = true } }, buttons: [AppModel.Toast.Button] = stops ? [.init(title: "Stop", run: stop)] : []
        let share: @MainActor () -> Double = { [weak self] in self?.part ?? 0 }
        let tell: @MainActor () -> Void = { model.say(words, busy: true, share: stops ? share : nil, buttons) }
        model.ongoing = ({}, stops ? stop : nil)
        var c = command.object ?? [:]
        c["project"] = .string(project.id)
        c["comp"] = .string(model.compID)
        let engine = engine, order = JSON.object(c), news: CommandEngine.Progress = { [weak self] k, _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.part = k } } }
        // What is done in a blink needs no words.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { MainActor.assumeIsolated { [weak self] in
            if self?.doing == name { model.ongoing?.tell = tell; tell() }
        } }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = engine.run(order, who: name, progress: news)
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                self?.doing = nil
                model.ongoing = nil
                if model.toast?.busy ?? false { model.endToast() }
                if model.project?.id == project.id { then(r) } else { model.say("“\(name)” \(r.ok ? "is done" : "didn’t work") in “\(project.name)”.", bad: !r.ok) }
            } }
        }
        return true
    }
}
