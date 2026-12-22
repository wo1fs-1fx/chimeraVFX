import AppKit
import Foundation
import Testing
import VFXCore
@testable import ChimeraVFXApp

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
