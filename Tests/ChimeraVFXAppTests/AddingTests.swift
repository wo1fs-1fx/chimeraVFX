import AppKit
import Foundation
import Testing
import VFXAgent
import VFXCore
@testable import ChimeraVFXApp

/// Files, copy and paste.
@MainActor @Suite(.serialized)
struct AddingTests {
    @Test func pastedPicturesBelongToTheProject() async throws {
        let m = try ModelBench.open(), id = m.project!.id
        AppModel.clipboard.clearContents()
        AppModel.clipboard.setData(try ModelBench.png(), forType: .png)
        m.paste()
        #expect(await ModelBench.until { m.importing == 0 && m.comp.clips.count == 1 })
        m.saveNow()
        let copy = try m.store.duplicate(id, name: "Copy")
        try FileManager.default.removeItem(at: Places.assets(id))
        #expect(Places.file(try #require(copy.media.first), project: copy.id) != nil)
    }

    /// Pasted into another project, it is that project's own as well, once.
    @Test func pastedPicturesComeAlong() async throws {
        let m = try ModelBench.open(), id = m.project!.id
        AppModel.clipboard.clearContents()
        AppModel.clipboard.setData(try ModelBench.png(), forType: .png)
        m.paste()
        #expect(await ModelBench.until { m.importing == 0 && m.comp.clips.count == 1 })
        m.copy()
        let picture = try Data(contentsOf: Places.assets(id).appendingPathComponent("Pasted 1.png"))
        let there = try ModelBench.saved("There", m.store)
        try FileManager.default.createDirectory(at: Places.assets(there.id), withIntermediateDirectories: true)
        try ModelBench.png(9, 9).write(to: Places.assets(there.id).appendingPathComponent("Pasted 1.png"))
        m.open(there.id)
        m.paste(); m.paste()
        #expect(m.comp.clips.count == 2 && m.project?.media.map(\.path) == ["asset:Pasted 1 2.png"])
        try FileManager.default.removeItem(at: Places.assets(id))
        #expect(try Data(contentsOf: #require(Places.file(m.project!.media[0], project: there.id))) == picture)
    }

    @Test func aCompositionDoesntPlayInItself() throws {
        let from = beach(), m = try ModelBench.open { p in p.media = from.media; p.comps = from.comps; p.counter = 20 }
        m.select("c5")
        m.copy()
        m.enter("comp4")
        m.paste()
        #expect(m.comp.clips.count == 1 && m.done.isEmpty && m.toast != nil)
        m.leave(to: 0)
        m.paste()
        #expect(m.clip?.comp == "comp4" && m.project?.comps.count == 2)
    }

    /// Two projects that count their ids from 1, as all do.
    private func beach() -> Project {
        var p = Project(id: "beach", name: "Beach")
        p.media = [MediaItem(id: "m1", name: "beach", kind: .video, path: "/beach.mp4", duration: 60)]
        p.comps.append(Comp(id: "comp4", name: "Nested"))
        p.comps[1].clips = [.plain("c3", 0, 2, .video) { $0.media = "m1" }]
        p.mainComp.clips = [.plain("c5", 0, 2, .comp) { $0.comp = "comp4" }, .plain("c2", 0, 2, .null, lane: 1), .plain("c6", 0, 2, .shape, lane: 2) { $0.parent = "c2"; $0.matte = Matte(clip: "c5") }]
        return p
    }
    private func paste(_ ids: Set<ID>, into change: (inout Project) -> Void) throws -> AppModel {
        let from = beach()
        let m = try ModelBench.open("Beach") { p in p.media = from.media; p.comps = from.comps; p.counter = 20 }
        m.select(ids)
        m.copy()
        m.open(try ModelBench.saved("City", m.store, change))
        m.paste()
        return m
    }

    @Test func pastingFromAnotherProject() throws {
        var m = try paste(["c5"]) { $0.media = [MediaItem(id: "m1", name: "city", kind: .video, path: "/city.mov", duration: 60)] }
        func played(_ m: AppModel) -> String? { m.project?.comp(m.clip?.comp).flatMap { m.project?.item($0.clips.first?.media)?.path } }
        #expect(played(m) == "/beach.mp4")
        // This one has a composition with that id, and another file with that id.
        m = try paste(["c5"]) { p in
            p.media = [MediaItem(id: "m1", name: "city", kind: .video, path: "/city.mov", duration: 60)]
            p.comps.append(Comp(id: "comp4", name: "Mine"))
            p.comps[1].clips = [.plain("c9", 0, 2, .video) { $0.media = "m1" }]
        }
        #expect(played(m) == "/beach.mp4")
        #expect(m.project?.comp("comp4")?.name == "Mine")
    }

    @Test func pastedClipsDontHangOnStrangers() throws {
        let m = try paste(["c6"]) { $0.mainComp.clips = [.plain("c2", 0, 9), .plain("c5", 9, 12)] }
        #expect(m.clip?.parent == nil && m.clip?.matte == nil)
    }

    @Test func severalMainClipsGoInTogether() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 20)] }
        m.insertCopies([.plain("x", 12, 14), .plain("y", 14, 16), .plain("t", 12.5, 13.5, .text, lane: 1)], name: "Paste")
        #expect(Timeline.lane(0, of: m.comp).map(\.name) == ["A", "X", "Y"])
        #expect(Timeline.lane(1, of: m.comp).map(\.start) == [20.5])
    }

    @Test func filesGoIntoTheProjectTheyWereDroppedOn() async throws {
        let m = try ModelBench.open("A"), a = m.project!.id
        m.place(files: [try ModelBench.picture()], at: .playhead)
        m.create("B", width: 1920, height: 1080, fps: 30)
        #expect(await ModelBench.until { m.importing == 0 })
        #expect(m.project?.media.isEmpty ?? false && m.comp.clips.isEmpty)
        #expect(m.project?.id != a && m.toast?.text.contains("A") ?? false)
    }
}
