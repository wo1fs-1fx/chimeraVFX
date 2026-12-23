import AppKit
import AVFoundation
import Foundation
import Testing
import VFXCore
import VFXRender
@testable import ChimeraVFXApp
import VideoToolbox

/// A box over the picture says what is to be followed in a video, and a title sticks to it.
@MainActor @Suite(.serialized)
struct FollowTests {
    /// A thing in many colors, 60 × 50 pixels, goes three pixels a picture to the right from (160, 180). After 40 pictures comes another shot without it.
    private static let film = Result { try movie(60) { g, i in
        func boxes(_ seed: UInt64, _ r: CGRect, _ n: Int, _ size: Double) {
            var s = seed
            func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 40) / Double(1 << 24) }
            for _ in 0..<n {
                g.setFillColor(CGColor(srgbRed: next(), green: next(), blue: next(), alpha: 1))
                let w = size * (0.4 + next()), h = size * (0.4 + next())
                g.fill(CGRect(x: r.minX + next() * (r.width - w), y: r.minY + next() * (r.height - h), width: w, height: h))
            }
        }
        let all = CGRect(x: 0, y: 0, width: 640, height: 360), r = CGRect(x: 130 + 3 * Double(i), y: 155, width: 60, height: 50)
        g.setFillColor(CGColor(gray: i < 40 ? 0.3 : 0.8, alpha: 1)); g.fill(all)
        boxes(i < 40 ? 5 : 99, all, 50, 60)
        guard i < 40 else { return }
        g.setFillColor(CGColor(gray: 0.95, alpha: 1)); g.fill(r)
        boxes(21, r, 24, 13)
    } }

    private static func movie(_ frames: Int, _ draw: (CGContext, Int) -> Void) throws -> URL {
        let u = ModelBench.home.appendingPathComponent("moving-\(UUID().uuidString).mov"), w = try AVAssetWriter(url: u, fileType: .mov)
        // (The video hardware breaks down now and then when many programs want it.)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360, AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false]])
        let to = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360])
        w.add(v)
        guard w.startWriting(), let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw w.error ?? CommandError("not started") }
        w.startSession(atSourceTime: .zero)
        for i in 0..<frames {
            var b: CVPixelBuffer?
            if let pool = to.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b) }
            guard let b else { throw CommandError("no picture") }
            CVPixelBufferLockBaseAddress(b, [])
            if let g = CGContext(data: CVPixelBufferGetBaseAddress(b), width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) { draw(g, i) }
            CVPixelBufferUnlockBaseAddress(b, [])
            while !v.isReadyForMoreMediaData, w.status == .writing { usleep(500) }
            to.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        v.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 30))
        let done = DispatchSemaphore(value: 0)
        w.finishWriting { done.signal() }
        done.wait()
        return u
    }

    /// The film for two seconds, twice as large, and a text over it from the first second on.
    private func model() throws -> AppModel {
        let u = try Self.film.get()
        return try ModelBench.open("Following") { p in
            p.media = [MediaItem(id: "m1", name: "film", kind: .video, path: u.path, duration: 2, width: 640, height: 360, fps: 30)]
            p.mainComp.clips = [.plain("film", 0, 2, .video) { $0.media = "m1" }, .plain("words", 0.5, 1.5, .text, lane: 1) { $0.props["position"] = Prop(.point(Vec2(-100, -200))) }]
        }
    }
    /// Where the middle of a clip is, from the middle of the frame.
    private func place(_ id: ID, _ m: AppModel, _ t: Double) -> Vec2 {
        guard let k = m.comp.clip(id) else { return Vec2(.infinity, 0) }
        let v = Geometry.world(k, m.evaluator, time: t) * SIMD4(0, 0, 0, 1)
        return Vec2(v.x, v.y)
    }
    private func view(_ m: AppModel) -> (view: ViewerView, window: NSWindow) {
        let v = ViewerView(m), w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1280 / 2 + 36, height: 720 / 2 + 32), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        return (v, w)
    }
    private func key(_ code: UInt16, _ w: NSWindow, again: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: again, keyCode: code))
    }

    @Test func aTitleSticksToWhatIsInTheBox() async throws {
        let m = try model(), (v, w) = view(m)
        m.select("words")
        #expect(m.canFollowInVideo)
        // The playhead goes to where both can be seen.
        m.openFollowing()
        #expect(m.viewer.tool == .follow && abs(m.player.time - 0.5) < 0.01 && m.viewer.following?.hung == ["words"] && m.viewer.following?.clip == "film")
        m.player.seek(1)
        // At one second its middle is at (250, 180) of 640 × 360: 70 points left of the middle of a view that shows the film at its size. A click puts the box there, a corner makes it fit.
        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        #expect(await ModelBench.until { abs(StageScene.shown(m) - 1) < 0.01 })
        v.changed()
        v.mouseDown(with: try mouse(.leftMouseDown, 268, 196)); v.mouseUp(with: try mouse(.leftMouseUp, 268, 196))
        let b = try #require(m.viewer.following?.box), c = b.size.x / 4
        #expect((b.middle - Vec2(-140, 0)).length < 1.5, "\(b)")
        v.mouseDown(with: try mouse(.leftMouseDown, 268 + c, 196 - c))
        for k in [0.5, 1] { v.mouseDragged(with: try mouse(.leftMouseDragged, 268 + c + (32 - c) * k, 196 - c - (27 - c) * k)) }
        v.mouseUp(with: try mouse(.leftMouseUp, 268 + 32, 196 - 27))
        let now = try #require(m.viewer.following?.box)
        #expect(abs(now.high.x + 76) < 2 && abs(now.high.y - 54) < 2 && now.low == b.low && m.done.isEmpty, "\(now)")
        m.viewer.following?.box = StageBox(Vec2(-204, -54), Vec2(-76, 54))

        let before = place("words", m, 1)
        // Return starts, wherever the focus is.
        #expect(w.firstResponder === v)
        w.makeFirstResponder(nil)
        #expect(Shortcuts.handle(try key(36, w), m) && m.viewer.tool == .select && m.viewer.following == nil)
        // Held a little longer it doesn't rename the clip as well.
        #expect(Shortcuts.handle(try key(36, w, again: true), m))
        #expect(await ModelBench.until { m.helper.doing == nil })
        let null = try #require(m.comp.clips.first { $0.kind == .null })
        #expect(m.comp.clip("words")?.parent == null.id && null.name == "Spot in FILM" && m.done.count == 1 && m.done.last?.name == "Follow Something in the Video" && m.selection == ["words"])
        #expect((place("words", m, 1) - before).length < 0.05)
        // Three pixels a picture, twice as large.
        for t in [0.6, 1.2] { let q = place("words", m, t) - before; #expect(abs(q.x - 180 * (t - 1)) < 1.5 && abs(q.y) < 1.5, "\(t): \(q)") }
        // Without the null it stays where it is at this moment.
        m.player.seek(1.2)
        #expect(await ModelBench.until { abs(StageScene.shown(m) - 1.2) < 0.01 })
        let there = place("words", m, 1.2)
        m.select(null.id)
        m.deleteSelection()
        let left = m.comp.clip("words")?.parent == nil && m.comp.clips.count == 2
        #expect(left && (place("words", m, 1.2) - there).length < 0.05 && (place("words", m, 0.6) - there).length < 0.05)
        m.undo(); m.undo()
        #expect(m.comp.clips.count == 2 && m.comp.clip("words")?.parent == nil && m.done.isEmpty)
    }

    /// While it follows one thing the box for the next one waits, and what is being done can still be stopped.
    @Test func oneAfterTheOther() async throws {
        let m = try model(), box = StageBox(Vec2(-204, -54), Vec2(-76, 54))
        m.player.seek(1)
        m.follow(Following(clip: "film", box: box))
        #expect(m.helper.doing != nil && m.viewer.tool == .select)
        m.viewer.follow(Following(clip: "film", hung: ["words"], box: box))
        m.follow(try #require(m.viewer.following))
        #expect(m.viewer.tool == .follow && m.toast?.busy == true && m.toast?.buttons.first?.title == "Stop" && m.toast?.text.hasPrefix("One moment") == true, "\(m.toast?.text ?? "")")
        #expect(await ModelBench.until { m.helper.doing == nil })
        #expect(m.viewer.tool == .follow && m.toast?.busy != true && m.done.count == 1)
    }

    /// In another project the same ids are other things: no box goes along, and nothing is said there about the first one.
    @Test func itStaysInItsProject() async throws {
        let m = try model(), other = try ModelBench.saved("Another", m.store) { p in p.mainComp.clips = [.plain("film", 0, 2)] }, first = try #require(m.project?.id)
        m.player.seek(1)
        m.openFollowing()
        m.open(other.id)
        #expect(m.project?.id == other.id && m.viewer.tool == .select && m.viewer.following == nil)
        m.open(first)
        m.player.seek(1)
        m.follow(Following(clip: "film", box: StageBox(Vec2(-204, -54), Vec2(-76, 54))))
        m.open(other.id)
        #expect(await ModelBench.until { m.helper.doing == nil })
        #expect(m.project?.id == other.id && m.selection.isEmpty && m.done.isEmpty && m.toast?.text.contains("Spot in") != true, "\(m.toast?.text ?? "")")
        // The work is done all the same.
        #expect(try ModelBench.file(first).comps[0].clips.contains { $0.kind == .null })
    }

    @Test func whereItIsLostItCanGoOn() async throws {
        let m = try model()
        m.select("film")
        m.player.seek(1)
        m.openFollowing()
        m.viewer.following?.box = StageBox(Vec2(-204, -54), Vec2(-76, 54))
        m.follow(try #require(m.viewer.following))
        #expect(await ModelBench.until { m.helper.doing == nil })
        let id = try #require(m.comp.clips.first { $0.kind == .null }?.id), said = try #require(m.toast)
        #expect(m.selection == [id] && said.text.contains("At 0:01:09 it was lost: another shot begins."), "\(said.text)")
        try #require(said.buttons.first { $0.title == "Go On from There" }).run()
        // The box lies where it was seen last, one frame later, and what comes goes on the same null.
        let f = try #require(m.viewer.following)
        #expect(m.viewer.tool == .follow && f.null == id && f.hung.isEmpty && abs(m.player.time - 40.0 / 30) < 0.01 && abs(f.box.middle.x - (160 + 3 * 39 - 320) * 2) < 3, "\(f), \(m.player.time)")
        // Escape gives it up.
        m.viewer.tool = .select
        #expect(m.viewer.following == nil && m.done.count == 1)

        // Put right on the next shot, it goes on with the same null, and what it did before stays.
        m.player.seek(1.5)
        let before = place(id, m, 1)
        m.follow(Following(clip: "film", null: id, goesOn: true, box: StageBox(Vec2(-300, -150), Vec2(-100, 50))))
        #expect(await ModelBench.until { m.helper.doing == nil })
        #expect(m.comp.clips.filter { $0.kind == .null }.count == 1 && m.done.count == 2 && m.toast?.text == "“Spot in FILM” goes on with it.", "\(m.toast?.text ?? "")")
        #expect((place(id, m, 1.5) - Vec2(-200, -50)).length < 0.5 && (place(id, m, 1) - before).length < 0.05)
        m.undo()

        // Nothing to hold on to: it says so, nothing has changed, and the box is there again.
        m.player.seek(1)
        m.follow(Following(clip: "film", box: StageBox(Vec2(-1200, -900), Vec2(-1100, -800))))
        #expect(await ModelBench.until { m.helper.doing == nil })
        #expect(m.toast?.bad == true && m.done.count == 1 && m.viewer.tool == .follow)
    }

    /// The center of an effect or a mask goes along by itself, without a null.
    @Test func theCenterOfAnEffectGoesAlong() async throws {
        let m = try model()
        m.editComp("Censor") { c in
            guard let i = c.index("film") else { return }
            c.clips[i].effects = [Effect(id: "e1", type: "censor")]
            c.clips[i].masks = [Mask(id: "k1", name: "Hole", shape: .ellipse)]
        }
        let def = try #require(EffectRegistry.shared["censor"]), at = try #require(def.params.first { $0.id == "at" }), size = try #require(ClipProps.mask.first { $0.id == "size" }), middle = try #require(ClipProps.mask.first { $0.id == "center" })
        let spot = PropRef("film", "at", .effect("e1"))
        #expect(m.canFollow(spot, at) && m.canFollow(PropRef("film", "center", .mask("k1")), middle))
        #expect(!m.canFollow(PropRef("film", "size", .mask("k1")), size) && !m.canFollow(PropRef("words", "at", .effect("e1")), at))
        m.player.seek(1)
        // The menu means what is picked: with the effect that is its center, else it is a null for others, and the message says how the effect gets there.
        m.select("film"); m.effect = "e1"
        m.openFollowing()
        #expect(m.viewer.following?.spot?.ref == spot)
        m.effect = nil; m.mask = "k1"
        m.openFollowing()
        #expect(m.viewer.following?.spot?.name == "Hole")
        m.mask = nil
        m.openFollowing()
        let plain = m.viewer.tool == .follow && m.viewer.following?.spot == nil
        #expect(plain)
        m.openFollowing(spot, at)
        // The box begins where the center is.
        #expect(m.viewer.tool == .follow && (m.viewer.following?.box.middle.length ?? 99) < 0.5 && m.viewer.following?.spot?.name == "Censor")
        m.viewer.following?.box = StageBox(Vec2(-204, -54), Vec2(-76, 54))
        m.follow(try #require(m.viewer.following))
        #expect(await ModelBench.until { m.helper.doing == nil })
        func center(_ t: Double) -> Vec2 { m.value(spot, at: t).point }
        #expect(m.comp.clips.count == 2 && m.done.count == 2 && m.done.last?.name == "Follow Something in the Video")
        // At (250, 180) of 640 × 360 after a second, and three pixels further with every picture.
        for t in [0.2, 1, 1.25] { #expect((center(t) - Vec2((160 + 90 * t) / 6.4, 50)).length < 0.15, "\(t): \(center(t))") }
        #expect(m.toast?.text.hasPrefix("“Censor” goes along with it now. At 0:01:09 it was lost") == true, "\(m.toast?.text ?? "")")

        // Going on in the next shot leaves what was there before.
        let before = center(1)
        try #require(m.toast?.buttons.first { $0.title == "Go On from There" }).run()
        m.player.seek(1.5)
        m.viewer.following?.box = StageBox(Vec2(-300, -150), Vec2(-100, 50))
        m.follow(try #require(m.viewer.following))
        #expect(await ModelBench.until { m.helper.doing == nil })
        #expect((center(1) - before).length < 1e-9 && (center(1.6) - Vec2(50 - 200 / 12.8, 50 - 50 / 7.2)).length < 0.2 && m.toast?.text == "“Censor” goes on with it.", "\(center(1.6)), \(m.toast?.text ?? "")")
        m.undo(); m.undo()
        #expect(center(0.2) == Vec2(50, 50) && m.done.count == 1)
    }

    /// Without a video there is nothing to follow.
    @Test func itNeedsAVideo() throws {
        let m = try ModelBench.open("Nothing Filmed") { p in p.mainComp.clips = [.plain("a", 0, 2), .plain("late", 5, 7, .video)] }
        m.select("a")
        #expect(!m.canFollowInVideo)
        m.openFollowing()
        #expect(m.viewer.tool == .select && m.toast != nil)
        m.clearSelection()
        m.player.seek(6)
        #expect(m.canFollowInVideo)
    }
}
