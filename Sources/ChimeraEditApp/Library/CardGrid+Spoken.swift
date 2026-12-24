import AppKit

// The grid is made of layers. VoiceOver and other helpers find its titles and cards here, those further down as well.

extension CardSheet {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { state.tab.name }

    override func accessibilityChildren() -> [Any]? {
        if let s = spoken { return s }
        var out: [NSAccessibilityElement] = [], last = -1
        for s in slots {
            if s.shelf != last, !shelves[s.shelf].title.isEmpty { out.append(SpokenTitle(shelves[s.shelf].title, over: s.frame, self)) }
            last = s.shelf
            out.append(SpokenCard(s.card, s.frame, self))
        }
        spoken = out
        return out
    }

    override func accessibilitySelectedChildren() -> [Any]? { accessibilityChildren()?.filter { ($0 as? SpokenCard)?.isAccessibilitySelected() ?? false } }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let w = window, let s = slot(at: convert(w.convertPoint(fromScreen: point), from: nil)) else { return self }
        return accessibilityChildren()?.first { ($0 as? SpokenCard)?.id == s.card.id } ?? self
    }
}

private class SpokenPart: NSAccessibilityElement {
    fileprivate weak var sheet: CardSheet?
    private let place: CGRect

    init(_ role: NSAccessibility.Role, _ words: String, _ r: CGRect, _ s: CardSheet) {
        sheet = s
        place = r
        super.init()
        setAccessibilityParent(s)
        setAccessibilityRole(role)
        setAccessibilityLabel(words)
        setAccessibilityEnabled(true)
    }
    /// It moves when the grid scrolls.
    override func accessibilityFrame() -> NSRect { MainActor.assumeIsolated { sheet.map { NSAccessibility.screenRect(fromView: $0, rect: place) } ?? .zero } }
}

private final class SpokenTitle: SpokenPart {
    init(_ words: String, over r: CGRect, _ s: CardSheet) { super.init(.staticText, words, CGRect(x: r.minX, y: r.minY - CardSheet.head, width: 200, height: CardSheet.head), s) }
}

/// Pressing a card selects it, as a click does. What a double-click and the star do are its actions.
private final class SpokenCard: SpokenPart {
    private let card: Card
    var id: String { card.id }

    init(_ c: Card, _ r: CGRect, _ s: CardSheet) {
        card = c
        super.init(.button, c.name, r, s)
        setAccessibilityHelp(c.about.typeset)
    }
    override func accessibilityLabel() -> String? {
        let gone = MainActor.assumeIsolated { if case .media(let id) = card.item { return sheet?.state.missing.contains(id) ?? false } else { return false } }
        return [card.name, card.badge, gone ? "missing" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    override func isAccessibilitySelected() -> Bool { MainActor.assumeIsolated { sheet?.state.picked.contains(card.id) ?? false } }
    override func accessibilityPerformPress() -> Bool {
        MainActor.assumeIsolated {
            guard let s = sheet else { return false }
            s.state.pick([card.id])
            s.reveal(card.id)
            return true
        }
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let c = card, favorite = MainActor.assumeIsolated { sheet?.state.isFavorite(c.item) ?? false }
        func action(_ name: String, _ f: @escaping @MainActor (CardSheet) -> Void) -> NSAccessibilityCustomAction {
            NSAccessibilityCustomAction(name: name) { [weak sheet] in MainActor.assumeIsolated { sheet.map(f) }; return true }
        }
        let use = action(c.item.verb) { $0.use(c) }
        return c.isFile ? [use] : [use, action(favorite ? "Remove from Favorites" : "Add to Favorites") { $0.state.favor(c.item) }]
    }
}
