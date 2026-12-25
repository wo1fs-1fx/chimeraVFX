import AppKit
@testable import ChimeraEditApp
import EditCore
@testable import EditRender
import Foundation
import Testing

/// An app that works for agents while its window is hidden or covered: nothing is made for an eye that isn't there, and everything is as it
/// should be once somebody looks.
@MainActor @Suite(.serialized)
struct UnseenTests {
    @Test func onlyTheLastFrameIsDrawn() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 30)] }
        #expect(await ModelBench.until { m.player.screen.takeStills().shown > 0 })
        m.seen = false
        try await Task.sleep(for: .milliseconds(200))
        _ = m.player.screen.takeStills()
        for k in 1...6 { m.player.seek(Double(k)); try await Task.sleep(for: .milliseconds(40)) }
        #expect(m.player.screen.takeStills().shown == 0)
        m.seen = true
        #expect(await ModelBench.until { m.player.screen.takeStills().shown == 1 })
        // From then on as usual.
        m.player.seek(7)
        #expect(await ModelBench.until { m.player.screen.takeStills().shown == 1 })
    }

    @Test func picturesOfProjectsWait() async throws {
        let p = try ModelBench.saved("Unseen") { $0.mainComp.clips = [.plain("a", 0, 5)] }, gone = try ModelBench.saved("Unseen and Gone") { $0.mainComp.clips = [.plain("a", 0, 5)] }
        let m = AppModel(), posters = m.start.posters
        m.seen = false
        let all = m.store.list()
        for id in [p.id, gone.id] { posters.want(try #require(all.first { $0.id == id }), m.store) }
        try await Task.sleep(for: .milliseconds(700))
        #expect(posters.images.isEmpty)
        // Thrown away before anybody saw it: no picture of it is drawn either.
        posters.forget(gone.id)
        m.seen = true
        #expect(await ModelBench.until { posters.images[p.id] != nil })
        try await Task.sleep(for: .milliseconds(300))
        #expect(posters.images[gone.id] == nil)
    }

    /// The editor is only made when it is needed. What is open fills the timeline then, however late it comes.
    @Test func theEditorComesLater() async throws {
        _ = NSApplication.shared
        let m = AppModel()
        m.seen = false
        let w = MainWindow(m)
        w.window.pretends = false
        w.window.setFrame(NSRect(x: -20000, y: -20000, width: 1700, height: 1000), display: false)
        #expect(!w.hasEditor)
        m.open(try ModelBench.saved("Later") { $0.mainComp.clips = [.plain("a", 0, 40)] })
        #expect(await ModelBench.until { w.hasEditor })
        #expect(await ModelBench.until { m.timeline.width > 1200 })
        let wide = m.timeline.perSecond * 40
        #expect(abs(wide - (m.timeline.width - 60)) < 2, "40 s take \(wide) of \(m.timeline.width) points")
        // Without a project it comes with the first look at the window.
        let n = AppModel(), v = MainWindow(n)
        #expect(!v.hasEditor)
        v.window.pretends = true
        v.windowDidChangeOcclusionState(Notification(name: NSWindow.didChangeOcclusionStateNotification))
        #expect(await ModelBench.until { v.hasEditor })
    }

    /// What nobody has looked at for some seconds is let go; what is on the screen stays.
    @Test func whatCanBeMadeAgainIsLetGo() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 30)] }
        #expect(await ModelBench.until { m.player.screen.takeStills().shown > 0 })
        for k in 1...6 { m.player.seek(Double(k)); #expect(await ModelBench.until { m.player.screen.takeStills().shown > 0 }) }
        #expect(m.player.screen.held > 1)
        m.seen = false
        #expect(await ModelBench.until(Screen.restsAfter + 10) { m.player.screen.held == 1 })
        #expect(m.player.screen.picture != nil)
        m.seen = true
        m.player.seek(9)
        #expect(await ModelBench.until { m.player.screen.takeStills().shown > 0 })
    }

    /// An agent has opened another project, or gone on to another composition, while nobody looked. Its first picture takes a moment: meanwhile the one from before isn't shown.
    @Test func thePictureFromBefore() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 30)] }, s = m.player.screen
        #expect(await ModelBench.until { s.takeStills().shown > 0 })
        let first = try #require(s.picture)
        // The same one at another time: that one stays until the next is there.
        m.seen = false
        m.player.seek(3)
        try await Task.sleep(for: .milliseconds(100))
        #expect(s.picture === first)
        m.seen = true
        #expect(s.picture != nil)
        #expect(await ModelBench.until { s.takeStills().shown > 0 })
        let second = try #require(s.picture)
        m.seen = false
        m.open(try ModelBench.saved("Other") { $0.mainComp.clips = [.plain("b", 0, 30)] })
        try await Task.sleep(for: .milliseconds(100))
        #expect(s.picture === second)
        m.seen = true
        #expect(s.picture !== second)
        #expect(await ModelBench.until { s.picture != nil && s.takeStills().shown > 0 })
    }
}
