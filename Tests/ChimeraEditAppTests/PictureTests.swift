import AppKit
@testable import ChimeraEditApp
import EditCore
import Foundation
import Testing

/// Saving and copying the frame that shows.
@MainActor @Suite(.serialized)
struct PictureTests {
    /// Red for a second, then a small green square on nothing.
    private func model() throws -> AppModel {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [
                .plain("red", 0, 1) { $0.props["color"] = Prop(.color(RGBA(hex: 0xFF0000))) },
                .plain("green", 1, 2) { $0.props["color"] = Prop(.color(RGBA(hex: 0x00FF00))); $0.props["scale"] = Prop(.point(Vec2(50, 50))) },
            ]
        }
        m.player.seek(1.5)
        return m
    }
    /// The numbers as they are in the file: they mean colors of HD video there, as everywhere in the app.
    private func color(_ b: NSBitmapImageRep, _ x: Int, _ y: Int) -> [Int] {
        var c = [Int](repeating: 255, count: max(4, b.samplesPerPixel))
        b.getPixel(&c, atX: x, y: y)
        return c
    }

    @Test func savesTheFrameAtItsFullSize() async throws {
        let m = try model(), u = ModelBench.home.appendingPathComponent("Frame \(UUID().uuidString).png")
        m.savePicture(to: u)
        #expect(await ModelBench.until { m.toast?.text == "Saved \(u.lastPathComponent)" })
        let b = try #require(NSBitmapImageRep(data: Data(contentsOf: u)))
        #expect(b.pixelsWide == 1280 && b.pixelsHigh == 720)
        #expect(color(b, 640, 360) == [0, 255, 0, 255])
        #expect(color(b, 20, 20) == [0, 0, 0, 255])
    }

    @Test func copiesWithoutAGroundWhenTheSquaresShow() async throws {
        let m = try model()
        m.viewer.checker = true
        var copied: NSBitmapImageRep?
        // (All suites have one clipboard, and another one may copy something right now: then once more.)
        for _ in 0..<20 where copied == nil {
            AppModel.clipboard.clearContents()
            m.endToast()
            m.copyPicture()
            #expect(await ModelBench.until { m.toast?.text == "Copied this frame, 1280 × 720" })
            copied = AppModel.clipboard.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }
        }
        let b = try #require(copied)
        #expect(color(b, 640, 360) == [0, 255, 0, 255])
        #expect(color(b, 20, 20).last == 0)
    }

    @Test func saysWhenItCannotBeSaved() async throws {
        let m = try model()
        m.savePicture(to: URL(fileURLWithPath: "/nowhere/at/all/Frame.png"))
        #expect(await ModelBench.until { m.toast?.bad == true })
    }

    /// Clips that play at the same time share the frame, for as long as they do; a small picture lies in the corner.
    @Test func severalPicturesInOneFrame() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("below", 0, 10, .video), .plain("above", 3, 6, .video, lane: 1)] }
        m.player.seek(4)
        func box(_ id: ID) -> StageBox? { m.comp.clip(id).flatMap { Rig($0, m.evaluator, time: 4)?.corners }.flatMap { StageBox($0) } }
        func isClose(_ b: StageBox?, _ low: Vec2, _ high: Vec2) -> Bool { b.map { ($0.low - low).length < 0.01 && ($0.high - high).length < 0.01 } ?? false }
        m.select("above")
        m.splitScreen()
        let main = m.comp.clips.filter { $0.lane == 0 }.sorted { $0.start < $1.start }
        #expect(main.map(\.start) == [0, 3, 6] && m.selection == [main[1].id, "above"])
        #expect(isClose(box(main[1].id), Vec2(-640, -360), Vec2(0, 360)) && isClose(box("above"), Vec2(0, -360), Vec2(640, 360)))
        #expect(main[0].props.isEmpty && main[2].props.isEmpty)
        m.undo()
        #expect(m.comp.clips.count == 2)

        m.editComp("Upright") { $0.width = 720; $0.height = 1280 }
        m.select(["above", "below"])
        m.splitScreen()
        #expect(isClose(box("above"), Vec2(-360, 0), Vec2(360, 640)))
        m.undo(); m.undo()

        m.select("above")
        m.pictureInPicture()
        let small = try #require(box("above"))
        #expect(small.low.x > 100 && small.low.y > 50 && small.high.x < 630 && small.high.y < 350)
        m.select("below")
        m.pictureInPicture()
        #expect(m.comp.clip("below")?.props.isEmpty == true && m.toast != nil)
    }

    /// The crop tool shows the clip whole, with a frame on it that can be dragged. Return is done with it.
    @Test func croppingOnThePicture() async throws {
        let m = try model(), v = ViewerView(m), w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 640 + 36, height: 360 + 32), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        m.select("green")
        m.viewer.tool = .crop
        #expect(await ModelBench.until { m.player.trying })
        // The clip is half as large as the frame, and that shows at half its size: its left side is at 178, and a quarter of it is 80 points.
        v.mouseDown(with: try mouse(.leftMouseDown, 178, 196))
        for x in [190.0, 230, 258] { v.mouseDragged(with: try mouse(.leftMouseDragged, x, 196)) }
        v.mouseUp(with: try mouse(.leftMouseUp, 258, 196))
        #expect(abs((m.comp.clip("green")?.prop("cropLeft").value.number ?? 0) - 25) < 1 && m.done.last?.name == "Crop")
        // What the library tries out takes the place of the whole clip only for as long as it lasts.
        m.player.tryOut { _ in }
        m.player.tryOut(nil)
        #expect(await ModelBench.until { m.player.trying })
        let enter = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(v.take(enter) && m.viewer.tool == .select)
        #expect(await ModelBench.until { !m.player.trying })
    }

    /// What VoiceOver finds on the picture.
    @Test func theClipsAreFoundWithoutLooking() async throws {
        let m = try model()
        m.editComp("More") { c in
            c.clips.append(.plain("late", 5, 1))
            c.clips.append(.plain("top", 1, 2, lane: 1) { $0.props["position"] = Prop(.point(Vec2(-400, 0))); $0.props["scale"] = Prop(.point(Vec2(10, 10))) })
        }
        let v = ViewerView(m)
        v.frame = CGRect(x: 0, y: 0, width: 640 + 36, height: 360 + 32)
        v.layoutSubtreeIfNeeded()
        func parts() -> [StagePart] { (v.accessibilityChildren() ?? []).compactMap { $0 as? StagePart } }
        let before = parts()
        #expect(before.map { $0.accessibilityLabel() } == ["TOP", "GREEN"])
        #expect(before.allSatisfy { !$0.isAccessibilitySelected() })
        // Half the frame, in the middle of a view that shows it at half its size.
        #expect(before.last?.rect == CGRect(x: 18 + 160, y: 16 + 90, width: 320, height: 180))
        #expect(before.last?.accessibilityPerformPress() == true)
        #expect(m.selection == ["green"])
        let after = parts()
        #expect(after.map { $0.isAccessibilitySelected() } == [false, true])
        #expect(zip(before, after).allSatisfy { $0 === $1 })
    }
}
