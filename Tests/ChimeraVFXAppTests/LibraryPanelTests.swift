import AppKit
import Foundation
import Testing
import VFXAgent
import VFXCore
import VFXRender
@testable import ChimeraVFXApp

/// The library: what lies on its shelves, what a search finds, and what stays selected.
@MainActor @Suite(.serialized)
struct LibraryPanelTests {
    private func library(_ tab: PanelState.Library = .effects) async throws -> LibraryState {
        let m = try ModelBench.open()
        m.panels.library = tab
        let s = LibraryState(m)
        #expect(await ModelBench.until { s.tab == tab && !s.shelves.isEmpty })
        return s
    }

    @Test func everythingLiesOnOneShelf() {
        _ = ModelBench.home
        for tab in PanelState.Library.allCases {
            let keys = Catalog.shelves(tab).flatMap(\.cards).map(\.item.key)
            #expect(Set(keys).count == keys.count, "\(tab) shows something twice")
        }
        let shown = Set([PanelState.Library.media, .effects, .transitions].flatMap { Catalog.shelves($0).flatMap(\.cards).map(\.item.name) })
        for d in EffectRegistry.shared.all where d.id != ChimeraFX.effect { #expect(shown.contains(d.id), "\(d.id) is on no shelf") }
        let r = PresetRegistry.shared
        #expect(Catalog.shelves(.titles).flatMap(\.cards).count == r.titles.count)
        #expect(Catalog.shelves(.motion).flatMap(\.cards).count == r.motions.count)
        #expect(Catalog.shelves(.looks).flatMap(\.cards).count == LookStore.shared.all.count)
    }

    @Test func searchUnderstandsPeople() async throws {
        let s = try await library()
        for (words, tab, wanted) in [("soft glow", PanelState.Library.effects, "glow"), ("make it look like vhs", .effects, "vhs"), ("GAUSS", .effects, "gaussianBlur"), ("wipe", .transitions, "wipe"), ("bounce", .motion, "bounceDrop")] {
            s.model.panels.library = tab
            s.query = words
            #expect(await ModelBench.until { s.tab == tab && s.searching && s.shelves.first?.cards.contains { $0.item.name == wanted } ?? false }, "“\(words)” doesn't find \(wanted)")
        }
        // What other tabs have is offered.
        #expect(s.hits.filter { $0.value > 0 }.count > 1)
        s.query = "qqqq"
        #expect(await ModelBench.until { s.searching && s.shelves.isEmpty })
    }

    /// The best hit is selected by itself. Back in the shelves everything is as before, or what was picked is shown where it belongs.
    @Test func selectionAfterASearch() async throws {
        let s = try await library()
        let first = try #require(s.shelves.first { $0.id == "color" }?.cards.first?.id)
        s.pick([first])
        s.query = "twirl"
        #expect(await ModelBench.until { s.picked == ["found/effect:twirl"] })
        s.query = ""
        #expect(await ModelBench.until { s.picked == [first] })
        s.query = "twirl"
        #expect(await ModelBench.until { s.picked == ["found/effect:twirl"] })
        s.pick(["found/effect:twirl"])
        s.query = ""
        #expect(await ModelBench.until { s.picked == ["distort/effect:twirl"] })
    }

    /// What an agent writes is there at once, changes when it is written again, and goes when it is deleted.
    @Test func ownEffects() async throws {
        let s = try await library(), e = CommandEngine(host: AppHost(s.model))
        func write(_ about: String) async {
            let c: JSON = ["op": "create_effect", "definition": ["id": "shelfTest", "name": "Shelf Test", "about": .string(about), "shader": "float4 effect(FX fx, P p) { return fx.src(fx.uv) * \(about.count % 2 == 0 ? "0.5" : "0.7"); }"]]
            let r = await Task.detached { e.run(c, who: "Test") }.value
            #expect(r.ok, "\(r.message)")
        }
        #expect(!s.shelves.contains { $0.id == "mine" })
        await write("One")
        #expect(await ModelBench.until { s.shelves.first?.id == "mine" })
        let card = try #require(s.card("mine/effect:shelfTest"))
        await write("Another")
        #expect(await ModelBench.until { s.card("mine/effect:shelfTest").map { $0.about == "Another" && $0.stamp != card.stamp } ?? false })
        s.query = "shelf test"
        #expect(await ModelBench.until { s.picked == ["found/effect:shelfTest"] })
        s.query = ""
        try CustomEffects.delete("shelfTest")
        #expect(await ModelBench.until { !s.searching && !s.shelves.contains { $0.id == "mine" } })
        // Clips that have it keep it for now, and its name is free again.
        #expect(EffectRegistry.shared["shelfTest"] != nil && !EffectRegistry.shared.all.contains { $0.id == "shelfTest" })
        await write("Again")
        #expect(await ModelBench.until { s.shelves.first?.id == "mine" })
        try CustomEffects.delete("shelfTest")
    }

    /// VoiceOver finds titles and cards, those out of sight too, and can use them.
    @Test func cardsCanBeHeard() async throws {
        let s = try await library()
        let grid = CardGrid(s), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 330, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentView = grid
        grid.layoutSubtreeIfNeeded()
        grid.sheet.widthChanged()
        defer { grid.sheet.close(); w.close() }
        let parts = try #require(grid.sheet.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(parts.filter { $0.accessibilityRole() == .staticText }.map { $0.accessibilityLabel() } == s.shelves.map(\.title))
        let glow = try #require(parts.first { $0.accessibilityRole() == .button && $0.accessibilityLabel() == "Glow" })
        #expect(!glow.isAccessibilitySelected() && glow.accessibilityPerformPress() && glow.isAccessibilitySelected())
        #expect(s.lead?.item == .effect("glow", preset: nil))
        #expect(glow.accessibilityCustomActions()?.map(\.name) == ["Apply", "Add to Favorites"])
        // It scrolled into view, and what lies under a point is found.
        let r = glow.accessibilityFrame()
        #expect(w.frame.contains(r))
        #expect(grid.sheet.accessibilityHitTest(NSPoint(x: r.midX, y: r.midY)) as? NSAccessibilityElement === glow)
        #expect((grid.sheet.accessibilitySelectedChildren() as? [NSAccessibilityElement])?.map { $0.accessibilityLabel() } == ["Glow"])
    }
}
