import AppKit
@testable import ChimeraEditApp
import EditCore
import EditRender
import IOKit.pwr_mgt
import Testing

/// Playing, while the project changes and while nobody sees it.
@MainActor @Suite(.serialized)
struct PlayingTests {
    @Test func playsOnWhenTheEndMovesAway() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 1)] }
        m.player.play()
        #expect(await ModelBench.until { m.player.time > 0.2 })
        m.select("a")
        m.duplicate()
        #expect(await ModelBench.until(8) { !m.player.playing })
        #expect(m.player.time > 1.5)
    }

    /// The loop is what it is now, not what it was when Play was pressed.
    @Test func aLoopThatChanges() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 20)]; $0.mainComp.rangeIn = 1; $0.mainComp.rangeOut = 1.5 }
        m.player.loop = true
        defer { m.player.loop = false }
        m.player.play()
        #expect(await ModelBench.until { m.player.time > 1.2 })
        // Not while it is dragged: that would stutter.
        m.edit("Range", gesture: "g") { p in p.edit("main") { $0.rangeOut = 5 } }
        try await Task.sleep(for: .seconds(0.7))
        #expect(m.player.time < 1.6)
        m.endGesture()
        #expect(await ModelBench.until { m.player.time > 1.8 })
        // The part where the playhead was is gone: from the start of what is left.
        m.edit("Range") { p in p.edit("main") { $0.rangeIn = 0; $0.rangeOut = 0.5 } }
        #expect(await ModelBench.until { m.player.time < 0.5 })
        try await Task.sleep(for: .seconds(0.7))
        #expect(m.player.playing && m.player.time < 0.6)
        m.player.pause()
    }

    /// Two seconds on both sides of a cut, and back to it.
    @Test func aroundACut() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 0.5), .plain("b", 0.5, 1)] }
        m.player.seek(0.9)
        m.select("b")
        m.edge = ClipEdge("b", atStart: true)
        m.playAround()
        #expect(m.player.playing && m.player.around == 0.5 && m.player.time < 0.3)
        // Once more is from the start, not around where it has come to.
        #expect(await ModelBench.until { m.player.time > 0.2 })
        m.playAround()
        #expect(await ModelBench.until { !m.player.playing } && m.player.time == 0.5 && m.player.around == nil)
        // The playhead went somewhere since: that is what counts.
        m.player.seek(0.2)
        m.playAround()
        #expect(m.player.around == 0.2)
        m.player.pause()

        m.edit("Longer") { p in p.edit("main") { $0.clips = [.plain("a", 0, 10), .plain("b", 10, 20)] } }
        m.player.loop = true
        defer { m.player.loop = false }
        m.edge = ClipEdge("b", atStart: true, rolls: true)
        m.playAround()
        #expect(m.player.playing && abs(m.player.time - 8) < 0.3)
        // The cut moves by frames while it is heard again and again.
        m.nudge(-10)
        let cut = try #require(m.comp.clip("b")?.start)
        #expect(m.player.playing && cut < 9.8 && m.player.around == cut)
        // What was around it is gone; and somewhere else it just plays on.
        m.edit("Shorter") { p in p.edit("main") { $0.clips = [.plain("a", 0, 5)] } }
        #expect(m.player.playing && (3...5).contains(m.player.time))
        m.player.seek(1)
        #expect(m.player.playing && m.player.around == nil)
        m.player.pause()
    }

    /// Nothing left to play, or another composition on the timeline (Undo leads there): it stops.
    @Test func stopsWhenThereIsNothingToPlay() async throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 20)]
            p.comps.append(Comp(id: "comp2", name: "Other"))
            p.comps[1].clips = [.plain("b", 0, 20)]
        }
        for loop in [false, true] {
            m.player.loop = loop
            m.player.play()
            m.edit("Clear") { $0.mainComp.clips = [] }
            #expect(await ModelBench.until(3) { !m.player.playing })
            m.undo()
        }
        m.player.loop = false
        m.enter("comp2")
        m.editComp("Rename") { $0.clips[0].name = "B2" }
        m.leave(to: 0)
        m.player.play()
        m.undo()
        #expect(!m.player.playing && m.compID == "comp2")
        #expect(m.player.time <= m.comp.duration)
    }

    @Test func nothingIsDrawnWhileNobodySeesIt() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 60)] }
        m.player.screen.setVisible(false)
        m.player.play()
        #expect(await ModelBench.until { m.player.time > 0.5 })
        #expect(m.player.screen.stats.drawn == 0)
        // It goes on with the picture as soon as it is seen.
        m.player.screen.setVisible(true)
        #expect(await ModelBench.until { m.player.screen.stats.shown > 3 })
        m.player.pause()
    }

    /// When a frame takes longer than there is time for, the picture goes on moving: every other frame or so shows. Drawing fewer pixels
    /// doesn't help here, so the picture doesn't get softer for nothing.
    @Test func whatIsTooSlowGoesOnMoving() async throws {
        EffectRegistry.shared.register([EffectDef("slowTest", "Slow", .stylize, about: "", params: [], animated: true, custom: true)])
        RenderEngine.register("slowTest") { usleep(25_000); return $0.input }
        let m = try ModelBench.open(fps: 60) { $0.mainComp.clips = [.plain("a", 0, 30) { $0.effects = [Effect(id: "e1", type: "slowTest")] }] }
        m.player.play()
        try await Task.sleep(for: .seconds(4))
        let s = m.player.screen.stats, fewer = m.player.screen.fewer
        m.player.pause()
        #expect(s.shown > 40 && s.pace > 1 && m.player.screen.ease == 1, "\(s)")
        #expect((fewer ?? 60) < 60 && m.player.screen.fewer == nil)
    }

    /// While it plays the display doesn't go to sleep, and when the Mac does, it stops.
    @Test func theDisplayStaysOn() throws {
        func held() throws -> Bool {
            var all: Unmanaged<CFDictionary>?
            try #require(IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess)
            let mine = (all?.takeRetainedValue() as? [NSNumber: [[String: Any]]])?[NSNumber(value: getpid())] ?? []
            return mine.contains { $0[kIOPMAssertionTypeKey] as? String == kIOPMAssertPreventUserIdleDisplaySleep }
        }
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 20)] }
        #expect(try !held())
        m.player.play()
        m.player.shuttle(1)
        #expect(try held())
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        #expect(!m.player.playing)
        #expect(try !held())
    }
}
