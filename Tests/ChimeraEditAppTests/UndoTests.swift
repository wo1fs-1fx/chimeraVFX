@testable import ChimeraEditApp
import EditAgent
import EditCore
import Foundation
import Testing

/// Undo, redo, drags, and what is selected afterwards.
@MainActor @Suite(.serialized)
struct UndoTests {
    @Test func undoneIDsAreNotGivenOutAgain() throws {
        let m = try ModelBench.open()
        m.use(.element("text"))
        let a = try #require(m.lead)
        m.undo()
        m.use(.element("solid"))
        #expect(m.lead != a)
        // The same with a drag that is given up.
        var made: ID?
        m.drag("Copy", "g") { p in made = p.newID("c"); p.notes = "x" }
        m.cancelGesture()
        m.use(.element("solid"))
        #expect(m.lead != made)
    }

    /// A message goes away when its button would do something else by now: "Undo" with the next step, "Unlock" when nothing is locked any more.
    @Test func messagesGoWhenTheirButtonDoesNotFitAnyMore() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 4) { $0.locked = true }, .plain("b", 4, 8)] }
        m.select("a")
        m.deleteSelection()
        #expect(m.toast?.buttons.first?.title == "Unlock")
        m.editClip("b", "Rename") { $0.name = "One" }
        #expect(m.toast != nil)
        m.toggle(\.locked, "Lock", "Unlock")
        #expect(m.toast == nil && m.done.last?.name == "Unlock")
        m.say("Unlocked.", [m.undoing])
        #expect(m.toast != nil)
        m.editClip("b", "Rename") { $0.name = "Two" }
        #expect(m.toast == nil)
    }

    @Test func deleteTakesTheClipThatWasClicked() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8)] }
        m.select("a")
        m.addEffect(ModelBench.effect)
        m.select("a")
        m.deleteSelection()
        #expect(m.comp.clip("a") == nil)
        // All of them.
        m.undo()
        m.select("a")
        m.addEffect(ModelBench.effect)
        m.select(["a", "b"], lead: "a")
        m.deleteSelection()
        #expect(m.comp.clips.isEmpty)
    }

    @Test func deleteAfterUndoTakesTheClip() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8)]
            p.mainComp.markers = [Marker(id: "m9", t: 1)]
        }
        m.select("b")
        m.editComp("Blend") { $0.clips[1].blend = .screen }
        m.select(marker: "m9")
        m.undo()
        #expect(m.selection == ["b"])
        m.deleteSelection()
        #expect(m.comp.clip("b") == nil && m.comp.markers.count == 1)
        // And back to a marker that was selected.
        m.select(marker: "m9")
        m.editComp("Rename") { $0.markers[0].name = "Drop" }
        m.select("a")
        m.undo()
        #expect(m.marker == "m9" && m.selection.isEmpty)
    }

    /// A shape that is made larger and larger, `k` times what it was when the drag began.
    private func shape() throws -> AppModel {
        try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4, .shape) { $0.props["shapeSize"] = Prop(.point(Vec2(400, 400))) }] }
    }
    private func resize(_ m: AppModel, _ k: Double) {
        m.drag("Resize", "g") { p in p.edit("main") { c in let v = c.clips[0].prop("shapeSize").value.point; c.clips[0].props["shapeSize"] = Prop(.point(v * k)) } }
    }
    private func width(_ m: AppModel) -> Double { m.comp.clips[0].prop("shapeSize").value.point.x }

    /// Files that are ready and agents don't disturb a drag, and the drag doesn't disturb them.
    @Test func aChangeInTheMiddleOfADrag() throws {
        let m = try shape(), first = try #require(m.project)
        resize(m, 1.5)
        let id = m.meanwhile { p in let id = p.newID("m"); p.media.append(MediaItem(id: id, name: "x", kind: .image, path: "/x.png")); return (id, "Import x") }
        #expect(width(m) == 600 && m.project?.item(id) != nil)
        m.meanwhile(who: "Robot") { p in p.edit("main") { $0.clips[0].blend = .screen }; return ((), "Blend") }
        resize(m, 2)
        m.endGesture()
        #expect(width(m) == 800 && m.project?.item(id) != nil && m.comp.clips[0].blend == .screen)
        #expect(m.done.map(\.name) == ["Import x", "Blend", "Resize"])
        m.undo()
        #expect(width(m) == 400 && m.comp.clips[0].blend == .screen)
        m.undo(); m.undo()
        #expect(m.project?.same(as: first) ?? false)
        // Given up, it leaves the other change alone.
        resize(m, 1.5)
        m.meanwhile { $0.name = "New"; return ((), "Rename") }
        m.cancelGesture()
        #expect(width(m) == 400 && m.project?.name == "New" && m.done.map(\.name) == ["Rename"])
    }

    /// What can't be done without the drag ends it, and so does Undo. What is left of the drag does nothing.
    @Test func aDragThatIsInterrupted() throws {
        struct Gone: Error {}
        let m = try shape()
        resize(m, 1.5)
        try m.meanwhile { p in
            guard p.mainComp.clips[0].prop("shapeSize").value.point.x == 600 else { throw Gone() }
            p.name = "Wide"
            return ((), "Rename")
        }
        resize(m, 2)
        #expect(width(m) == 600 && m.done.map(\.name) == ["Resize", "Rename"])
        m.endGesture()
        // The next one is a new one, also with the same name.
        resize(m, 2)
        #expect(width(m) == 1200)
        m.undo()
        resize(m, 3)
        #expect(width(m) == 600)
        m.endGesture()
        m.undo()
        #expect(m.project?.name == "Test" && width(m) == 600)
    }

    @Test func givingUpADragBringsRedoBack() throws {
        let m = try ModelBench.open()
        for n in ["A", "B", "C"] { m.edit(n) { $0.name = n } }
        m.undo(); m.undo()
        m.edit("Move", gesture: "g") { $0.name += "x" }
        m.cancelGesture()
        #expect(m.project?.name == "A" && m.undone.count == 2)
        m.redo(); m.redo()
        #expect(m.project?.name == "C")
    }

    /// Undo shows where the change was made.
    @Test func undoGoesBackToTheComposition() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 60)]
            p.comps.append(Comp(id: "comp2", name: "Other"))
            p.comps[1].clips = [.plain("b", 0, 4)]
        }
        m.enter("comp2")
        m.player.seek(3)
        m.select("b")
        m.deleteSelection()
        m.leave(to: 0)
        m.player.seek(50)
        m.undo()
        #expect(m.compID == "comp2" && m.player.time == 3 && m.selection == ["b"])
        m.redo()
        #expect(m.comp.clips.isEmpty && m.selection.isEmpty)
        // One that is gone after it isn't on the timeline any more.
        m.leave(to: 0)
        m.edit("New") { $0.comps.append(Comp(id: "comp3", name: "New")) }
        m.enter("comp3")
        m.undo()
        #expect(m.trail.isEmpty && m.comp.id == "main")
    }

    /// An agent changes a project that isn't open, and the person opens it at that very moment.
    @Test func openedWhileAnAgentChangesIt() async throws {
        let m = try ModelBench.open("First"), other = try ModelBench.saved("Second", m.store) { $0.mainComp.clips = [.plain("a", 0, 2)] }.id, host = AppHost(m)
        try await Task.detached {
            try host.edit(other, who: "Robot") { p in
                DispatchQueue.main.sync { MainActor.assumeIsolated { m.open(other) } }
                p.edit("main") { $0.clips[0].name = "New" }
                return ((), "Set a name")
            }
        }.value
        #expect(m.project?.id == other && m.comp.clip("a")?.name == "New" && m.done.map(\.who) == ["Robot"])
        m.editClip("a", "Hide") { $0.enabled = false }
        #expect(m.saveNow())
        #expect(try ModelBench.file(other).mainComp.clips[0].name == "New")
        m.undo(); m.undo()
        #expect(m.comp.clip("a")?.name == "A")
    }

    /// Two agents and a person: an agent is told when it took back what the other one did, and the person's steps stay.
    @Test func agentsUndoAgents() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 4)] }, host = AppHost(m), id = try #require(m.project?.id)
        m.editClip("a", "Hide") { $0.enabled = false }
        try await Task.detached {
            for who in ["Ada", "Bob"] { try host.edit(id, who: who) { p in p.edit("main") { $0.clips[0].name = who }; return ((), "Name \(who)") } }
            #expect(try host.undo(id, redo: false, who: "Ada") == "Name Bob (by Bob)")
            #expect(try host.undo(id, redo: false, who: "Ada") == "Name Ada")
            #expect(throws: CommandError.self) { try host.undo(id, redo: false, who: "Ada") }
        }.value
        #expect(m.done.map(\.name) == ["Hide"] && m.comp.clip("a")?.enabled == false)
    }

    @Test func whatChangesNothingLeavesNoStep() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 4, .video)] }
        m.edit("A") { $0.name = "A" }
        m.undo()
        m.player.seek(0)
        m.split()
        #expect(m.done.isEmpty && m.undone.count == 1, "split where nothing can be cut")
        m.trimToPlayhead(atStart: true)
        #expect(m.done.isEmpty && m.undone.count == 1, "trim the start to where it is")
        let host = AppHost(m), id = try #require(m.project?.id)
        try await Task.detached { try host.edit(id, who: "Robot") { p in p.edit("main") { $0.clips[0].name = "A" }; return ((), "Set a name") } }.value
        #expect(m.done.isEmpty && m.undone.count == 1, "a command that sets what is there already")
        try m.meanwhile(who: "Robot") { p in p.edit("main") { $0.markers = [Marker(id: "m8", t: 1, kind: .beat)] }; return ((), "Find the beats") }
        let beats = m.done.count
        try await Task.detached { try host.edit(id, who: "Robot") { p in p.edit("main") { $0.markers = [Marker(id: "m9", t: 1, kind: .beat)] }; return ((), "Find the beats") } }.value
        #expect(beats == 1 && m.done.count == 1, "beats that are looked for once more")
        m.undo()
        m.edit("Move", gesture: "g") { $0.name = "Elsewhere" }
        m.edit("Move", gesture: "g") { $0.name = "Test" }
        m.endGesture()
        #expect(m.done.isEmpty && m.undone.count == 1, "a drag that ends where it began")
        // The numbers of a countdown are made from the first one. Words don't change them.
        let t = try ModelBench.open()
        t.addTitle(try #require(PresetRegistry.shared.title("countdownNumber")))
        t.player.seek(0)
        let number = try #require(t.comp.clips.first { $0.kind == .text }), steps = t.done.count
        t.edit("B") { $0.name = "B" }
        t.undo()
        t.select(number.id)
        t.set(PropRef(number.id, "text"), .text("Not a number"))
        #expect(t.comp.clip(number.id) == number && t.done.count == steps && t.undone.count == 1, "\(t.done.map(\.name))")
    }
}
