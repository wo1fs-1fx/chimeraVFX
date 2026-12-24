import AppKit
import EditAgent
import EditCore

/// One's own stacks: the effects of a clip, kept for other clips and other videos.
extension AppModel {
    /// The clip whose effects can be kept together: with one alone, that is a preset.
    var stackable: Clip? { clip.flatMap { $0.effects.filter(\.enabled).count > 1 ? $0 : nil } }

    /// Its effects that are on, as they are at the playhead.
    func still(_ k: Clip) -> [Effect] {
        k.effects.filter(\.enabled).map { e in
            var e = e
            for (id, p) in e.params where p.isAnimated { e.params[id] = Prop(value(PropRef(k.id, id, .effect(e.id)))) }
            return e
        }
    }

    /// Asks for a name beside the inspector and keeps them.
    func saveStack() {
        guard let k = stackable, let (r, w) = Anchor.place("inspector") ?? Anchor.place("viewer") else { return }
        let list = still(k), moves = k.effects.contains { $0.enabled && $0.params.values.contains(where: \.isAnimated) }
        Flyout.shared.show("name stack", beside: r, at: r, of: w, size: NamePanel.size, typing: true) {
            NamePanel(title: "Save \(list.count) Effects as a Stack", used: CustomStacks.all.map(\.name)) { [weak self] n in
                self?.attempt {
                    try CustomStacks.save(n, list)
                    self?.say("Saved “\(n)”\(moves ? " as it looks here, without its keyframes" : ""). You find it in the library under My Stacks", [.init(title: "Show") { self?.show(stack: n) }])
                }
            }
        }
    }

    private func show(stack name: String) {
        guard let s = CustomStacks.all.first(where: { $0.name == name }) else { return }
        panels.showLibrary = true
        panels.library = .effects
        library?.show(cards: ["mystacks/" + LibraryItem.stack(s.id).key])
    }
}

extension LibraryState {
    func delete(stack c: Card) {
        guard case .stack(let id) = c.item else { return }
        model.panels.question = Question(title: "Delete “\(c.name)”?", text: "Clips keep the effects it gave them. The file goes to the Trash.", button: "Delete Stack") { [weak self] in
            self?.model.attempt { try CustomStacks.delete(id) }
        }
    }
}
