import CoreVideo
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Metal
import os
import Testing

/// A media file made by the test: every picture is one color, and it counts what it is asked for.
final class TestReel: MediaSource, @unchecked Sendable {
    let lock = NSLock()
    /// The times it was asked for, and how large.
    private(set) var asked: [Double] = [], sides: [Int] = []
    var hasAlpha = false
    var missing = false
    /// It has only got something similar for now.
    var isLate = false
    var transfer = SourceFrame.Transfer.sdr
    /// White lines on black instead, each one pixel wide, across or down: what turns into patterns when pixels are skipped.
    var lines: (across: Bool, width: Int, height: Int)?
    /// Red, green, blue (0…255) at a time.
    var color: @Sendable (Double) -> (UInt8, UInt8, UInt8) = { _ in (255, 255, 255) }

    func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? {
        lock.lock(); defer { lock.unlock() }
        asked.append(time); sides.append(longSide)
        guard !missing else { return nil }
        if let l = lines {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: l.width, height: l.height, mipmapped: false)
            d.usage = .shaderRead
            d.storageMode = .shared
            d.swizzle = MTLTextureSwizzleChannels(red: .red, green: .red, blue: .red, alpha: .one)
            guard let t = GPU.shared.device.makeTexture(descriptor: d) else { return nil }
            let bytes = (0..<(l.width * l.height)).map { UInt8((l.across ? $0 / l.width : $0 % l.width) % 2 * 255) }
            t.replace(region: MTLRegionMake2D(0, 0, l.width, l.height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: l.width)
            return SourceFrame(planes: .rgba(t), width: l.width, height: l.height, identity: l.width &* 7 &+ (l.across ? 1 : 0))
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 20, height: 10, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = GPU.shared.device.makeTexture(descriptor: d) else { return nil }
        let c = color(time)
        t.replace(region: MTLRegionMake2D(0, 0, 20, 10), mipmapLevel: 0, withBytes: [[UInt8]](repeating: [c.2, c.1, c.0, 255], count: 200).flatMap { $0 }, bytesPerRow: 80)
        var f = SourceFrame(planes: .rgba(t), width: 20, height: 10, identity: Int((time * 1000).rounded()) &* 31 &+ Int(c.0) &* 65536 &+ Int(c.1) &* 256 &+ Int(c.2))
        f.hasAlpha = hasAlpha
        f.isStandIn = isLate
        f.transfer = transfer
        return f
    }
    func forget() { lock.lock(); asked = []; sides = []; lock.unlock() }
}

/// The renderer under conditions the other tests don't have: caches that were filled by something else, jumps in time, transitions with
/// mattes, errors half way.
@Suite(.serialized) struct EngineTests {
    let engine: RenderEngine
    init() { EffectLibrary.install(); engine = RenderEngine() }

    /// A 200×100 project with clips built by the test.
    func project(_ clips: [Clip], width: Int = 200, height: Int = 100) -> Project {
        var p = Project(id: "t", name: "T", width: width, height: height, fps: 30)
        p.edit("main") { $0.clips = clips; $0.background = .black }
        return p
    }
    func solid(_ id: ID, _ color: String, lane: Int = 0, start: Double = 0, duration: Double = 4, _ props: [String: Prop] = [:]) -> Clip {
        var c = Clip(id: id, kind: .solid, name: id, lane: lane, start: start, duration: duration)
        c.props = props
        c.props["color"] = Prop(Value(stringLiteral: color))
        return c
    }
    func shot(_ p: Project, _ t: Double = 0, scale: Double = 1, transparent: Bool = false, fresh: Bool = false) throws -> Shot {
        let o = try (fresh ? RenderEngine() : engine).render(p, at: t, scale: scale, transparent: transparent)
        #expect(o.problems.isEmpty, "\(o.problems)")
        return Shot(o.texture)
    }

    // MARK: What clips look like

    @Test func generatorsFillTheirClip() throws {
        // As the library and add_generator make them: the solid that carries it has no color of its own.
        var g = Clip(id: "g", kind: .solid, duration: 4)
        g.props["color"] = Prop(.color(.clear))
        g.effects = [Effect(id: "e", type: "gradient")]
        let whole = try shot(project([g]))
        #expect(whole.at(20, 50) != [0, 0, 0, 255] && whole.at(150, 50) != [0, 0, 0, 255])
        // Its crop and masks give it a shape, whatever its color is.
        for color in [Value.color(.clear), nil, .color(.white)] {
            g.props = ["cropLeft": 50]
            g.props["color"] = color.map { Prop($0) }
            let half = try shot(project([g]))
            #expect(half.near(20, 50, [0, 0, 0, 255]) && half.near(150, 50, whole.at(150, 50)), "\(String(describing: color))")
        }
    }

    @Test func softEdgesOnlyWhereItIsCropped() throws {
        let s = try shot(project([solid("a", "#FFFFFF", ["cropRight": 50, "cropFeather": 50])]))
        #expect(s.near(10, 50, [255, 255, 255, 255]) && s.near(10, 3, [255, 255, 255, 255]), "\(s.at(10, 50))")
        // It fades out over 50 pixels on the side that was cut.
        #expect(s.near(75, 50, [128, 128, 128, 255], 6) && s.near(99, 50, [0, 0, 0, 255], 4))
        // Without a cut it fades all around.
        let all = try shot(project([solid("a", "#FFFFFF", ["cropFeather": 20])]))
        #expect(all.near(100, 50, [255, 255, 255, 255]) && all.at(3, 50)[0] < 60 && all.at(100, 3)[0] < 60)
    }

    @Test func imagesAreAskedForAsLargeAsTheyAreShown() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        func asked(_ w: Int, _ h: Int, _ fit: FitMode, _ props: [String: Prop] = [:]) throws -> Int {
            var k = Clip(id: "i", kind: .image, duration: 4)
            k.media = "m"; k.fit = fit; k.props = props
            var p = project([k])
            p.media = [MediaItem(id: "m", name: "M", kind: .image, path: "/m.png", width: w, height: h)]
            reel.forget()
            _ = try engine.render(p, at: 0)
            return reel.sides.max() ?? 0
        }
        #expect(try asked(4000, 3000, .none) >= 4000)
        // A tall page that fills the width: 200 wide, 2000 high.
        #expect(try (2000...2100).contains(asked(1000, 10000, .fill)))
        #expect(try (200...210).contains(asked(4000, 2000, .fit)))
        #expect(try (100...110).contains(asked(4000, 2000, .fit, ["scale": 50])))
    }

    @Test func stencilsReachPastTheirClip() throws {
        var b = solid("b", "#FFFFFF", lane: 1, ["scale": 50])
        b.blend = .stencil
        let s = try shot(project([solid("a", "#FF0000"), b]))
        #expect(s.near(100, 50, [255, 0, 0, 255]) && s.near(10, 10, [0, 0, 0, 255]) && s.near(55, 27, [255, 0, 0, 255]))
        // One that doesn't show at all keeps nothing.
        b.props["opacity"] = 0
        #expect(try shot(project([solid("a", "#FF0000"), b])).near(100, 50, [0, 0, 0, 255]))
        b.props["opacity"] = 50
        #expect(try shot(project([solid("a", "#FF0000"), b])).near(100, 50, [128, 0, 0, 255]))
    }

    @Test func adjustmentClipsHaveMattes() throws {
        var x = Clip(id: "x", kind: .adjustment, lane: 1, duration: 4)
        x.effects = [Effect(id: "e1", type: "invert")]
        x.matte = Matte(clip: "m")
        let below = solid("a", "#FFFFFF"), m = solid("m", "#808080", lane: 2, ["cropRight": 50])
        let s = try shot(project([below, x, m]))
        #expect(s.near(50, 50, [0, 0, 0, 255]) && s.near(150, 50, [255, 255, 255, 255]))
        x.matte = Matte(clip: "m", kind: .luma, inverted: true)
        let i = try shot(project([below, x, m]))
        #expect(i.near(50, 50, [128, 128, 128, 255]) && i.near(150, 50, [0, 0, 0, 255]))
        // Together with a blend mode and an opacity.
        x.matte = Matte(clip: "m"); x.blend = .multiply; x.props["opacity"] = 50
        let b = try shot(project([below, x, m]))
        #expect(b.near(50, 50, [128, 128, 128, 255]) && b.near(150, 50, [255, 255, 255, 255]))
    }

    @Test func nestedClipsThatFillTheFrameBlurLikeOthers() throws {
        var inner = Comp(id: "in", name: "In", width: 200, height: 100, fps: 30)
        inner.clips = [solid("w", "#FFFFFF")]
        var k = Clip(id: "n", kind: .comp, duration: 4)
        k.comp = "in"
        k.effects = [Effect(id: "e", type: "gaussianBlur", params: ["radius": 150])]
        var p = project([k])
        p.comps.append(inner)
        #expect(try shot(p).near(1, 50, [255, 255, 255, 255]))
        // An image that could be see-through, but isn't.
        let reel = TestReel()
        reel.hasAlpha = true
        var i = Clip(id: "i", kind: .image, duration: 4)
        i.media = "m"; i.effects = k.effects
        var q = project([i])
        q.media = [MediaItem(id: "m", name: "M", kind: .image, path: "/m.png", width: 200, height: 100)]
        #expect(Shot(try RenderEngine(media: reel).render(q, at: 0).texture).near(1, 50, [255, 255, 255, 255]))
    }

    @Test func adjustmentClipsLeaveTransparencyAlone() throws {
        var x = Clip(id: "x", kind: .adjustment, lane: 1, duration: 4)
        x.effects = [Effect(id: "e1", type: "invert")]
        x.blend = .multiply
        let s = try shot(project([solid("a", "#FFFFFF80"), x]), transparent: true)
        #expect(s.near(100, 50, [0, 0, 0, 128]), "\(s.at(100, 50))")
    }

    @Test func clipsHangOnClipsWithoutAPlace() throws {
        var b = solid("b", "#00FF00", lane: 1, ["scale": 50])
        b.parent = "x"
        let s = try shot(project([solid("a", "#FF0000"), b, Clip(id: "x", kind: .adjustment, lane: 2, duration: 4)]))
        #expect(s.near(100, 50, [0, 255, 0, 255]) && s.near(10, 10, [255, 0, 0, 255]))
    }

    @Test func masksGoOnAroundTitles() throws {
        // The outline reaches past the title's box. A mask that takes nothing away changes nothing, there either.
        var k = Clip(id: "t", kind: .text, duration: 4)
        k.props = ["text": "I", "size": 40, "strokeWidth": 16, "strokeColor": "#FF0000"]
        let plain = try shot(project([k]))
        k.masks = [Mask(id: "k", shape: .rectangle, inverted: true, props: ["center": Prop(.point(Vec2(-500, -500))), "size": Prop(.point(Vec2(10, 10)))])]
        #expect(zip(plain.data, try shot(project([k])).data).allSatisfy { abs(Int($0) - Int($1)) <= 1 })
        // The same for one that only an effect uses.
        k.effects = [Effect(id: "e", type: "invert")]
        k.effects[0].mask = "k"
        let part = try shot(project([k]))
        k.masks = []; k.effects[0].mask = nil
        #expect(zip(part.data, try shot(project([k])).data).allSatisfy { abs(Int($0) - Int($1)) <= 1 })
    }

    @Test func motionBlurStaysInPlace() throws {
        // 60 pixels in every frame, and the shutter is open all the time.
        var c = solid("a", "#FFFFFF", ["scale": 10])
        c.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-60, 0))), Keyframe(2.0 / 30, .point(Vec2(60, 0)))])
        c.motionBlur = true
        var p = project([c])
        p.edit("main") { $0.shutter = 360 }
        for draft in [false, true] {
            let s = Shot(try engine.render(p, at: 1.0 / 30, draft: draft).texture)
            var light = 0.0, sum = 0.0
            for y in 46..<54 { for x in 0..<200 { let v = Double(s.at(x, y)[0]); light += v; sum += v * (Double(x) + 0.5) } }
            #expect(abs(sum / light - 100) < 1, "\(sum / light)")
        }
    }

    @Test func nothingShowsAboveTheHorizon() throws {
        // A huge floor: the upper part of the frame looks over it, so it doesn't fill the frame.
        let c = solid("a", "#FFFFFF", ["scale": 5000, "rotationX": 80]), p = project([c]), e = Evaluator(project: p, comp: p.mainComp)
        let s = try shot(p), place = Geometry.placement(c, size: Vec2(200, 100), e, time: 0)
        #expect(s.near(100, 99, [255, 255, 255, 255]) != s.near(100, 0, [255, 255, 255, 255]))
        let sky = s.near(100, 0, [0, 0, 0, 255]) ? Vec2(0, -49) : Vec2(0, 49)
        #expect(place.unproject(sky) == nil && !place.covers(Vec2(200, 100)))
        #expect(!Stage.hits(sky, e, time: 0).contains("a") && Stage.hits(sky * -1, e, time: 0).contains("a"))
    }

    /// Video has one sample of color for four pixels, and it belongs to the left ones. Read as if it sat in the middle, colors would move
    /// half a pixel to the right with every export.
    @Test func colorSamplesSitWhereTheVideoSays() throws {
        /// Gray, with the red difference at 128 in the left half and 168 in the right half.
        func frame(_ place: CFString?, _ format: OSType) throws -> SourceFrame {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 40, 20, format, [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
            let b = try #require(made)
            CVPixelBufferLockBaseAddress(b, [])
            for plane in 0..<2 {
                let row = CVPixelBufferGetBytesPerRowOfPlane(b, plane), base = try #require(CVPixelBufferGetBaseAddressOfPlane(b, plane)).assumingMemoryBound(to: UInt8.self)
                let w = CVPixelBufferGetWidthOfPlane(b, plane)
                for y in 0..<CVPixelBufferGetHeightOfPlane(b, plane) { for x in 0..<w {
                    if plane == 0 { base[y * row + x] = 126 } else { base[y * row + 2 * x] = 128; base[y * row + 2 * x + 1] = x < w / 2 ? 128 : 168 }
                } }
            }
            CVPixelBufferUnlockBaseAddress(b, [])
            if let place { CVBufferSetAttachment(b, kCVImageBufferChromaLocationTopFieldKey, place, .shouldPropagate) }
            let colors = try #require(ColorInfo([kCVImageBufferYCbCrMatrixKey as String: kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String]))
            return try #require(DecodedFrame(b).source(colors, identity: 1))
        }
        /// How red the pixels around the edge are, from 0 (as on the left) to 1 (as on the right).
        func edge(_ f: SourceFrame) throws -> [Double] {
            let s = try shown(f), l = Double(s.at(5, 10)[0]), r = Double(s.at(35, 10)[0])
            #expect(r - l > 50)
            return (18...21).map { (Double(s.at($0, 10)[0]) - l) / (r - l) }
        }
        let subsampled = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        for (place, format, wanted) in [(nil, subsampled, [0, 0.5, 1, 1]), (kCVImageBufferChromaLocation_Left, subsampled, [0, 0.5, 1, 1]), (kCVImageBufferChromaLocation_TopLeft, subsampled, [0, 0.5, 1, 1]),
                                        (kCVImageBufferChromaLocation_Center, subsampled, [0, 0.25, 0.75, 1]), (nil, kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, [0, 0.5, 1, 1]),
                                        (nil, kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange, [0, 0, 1, 1])] as [(CFString?, OSType, [Double])] {
            let found = try edge(try frame(place, format))
            #expect(zip(found, wanted).allSatisfy { abs($0 - $1) < 0.05 }, "\(place as String? ?? "nothing said") \(format): \(found), not \(wanted)")
        }
    }

    /// A small frame of video as the engine shows it.
    private func shown(_ f: SourceFrame) throws -> Shot {
        final class Reel: MediaSource, @unchecked Sendable { let it: SourceFrame; init(it: SourceFrame) { self.it = it }; func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? { it } }
        let e = RenderEngine()
        e.media = Reel(it: f)
        var p = project([Clip(id: "v", kind: .video, name: "v", duration: 2)], width: 40, height: 20)
        p.media = [MediaItem(id: "m", name: "m", kind: .video, path: "m.mov", duration: 2, width: 40, height: 20)]
        p.edit("main") { $0.clips[0].media = "m" }
        return Shot(try e.render(p, at: 0).texture)
    }

    @Test func interlacedVideoHasNoTeeth() throws {
        /// Dark on the left and bright on the right. The edge has moved on by 8 pixels in every other line; and there is a thin line at rest.
        func frame(_ isInterlaced: Bool) throws -> Shot {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 40, 20, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
            let b = try #require(made)
            CVPixelBufferLockBaseAddress(b, [])
            for plane in 0..<2 {
                let row = CVPixelBufferGetBytesPerRowOfPlane(b, plane), base = try #require(CVPixelBufferGetBaseAddressOfPlane(b, plane)).assumingMemoryBound(to: UInt8.self)
                for y in 0..<CVPixelBufferGetHeightOfPlane(b, plane) { for x in 0..<40 { base[y * row + x] = plane == 1 ? 128 : y == 7 && x < 10 ? 200 : x < (y % 2 == 0 ? 16 : 24) ? 40 : 200 } }
            }
            CVPixelBufferUnlockBaseAddress(b, [])
            if isInterlaced { CVBufferSetAttachment(b, kCVImageBufferFieldCountKey, 2 as CFNumber, .shouldPropagate) }
            let colors = try #require(ColorInfo([kCVImageBufferYCbCrMatrixKey as String: kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String]))
            return try shown(try #require(DecodedFrame(b).source(colors, identity: 1)))
        }
        let plain = try frame(false), smooth = try frame(true)
        #expect(plain.at(20, 12)[0] > 200 && plain.at(20, 13)[0] < 50)
        for y in 2..<18 { #expect(smooth.at(20, y)[0] > 200 && smooth.at(12, y)[0] < 50, "line \(y)") }
        #expect(smooth.at(5, 7) == plain.at(5, 7) && smooth.at(5, 7)[0] > 200 && smooth.at(5, 6)[0] < 50)
    }

    // MARK: Transitions and other times

    @Test func mattesLastThroughTransitions() throws {
        var a = solid("a", "#FFFFFF", duration: 2)
        a.matte = Matte(clip: "m")
        var b = solid("b", "#0000FF", start: 2, duration: 2)
        b.transitionIn = Transition(type: "crossfade", duration: 1, align: .center, ease: "linear")
        let p = project([a, b, solid("m", "#FFFFFF", lane: 1, duration: 2)])
        #expect(try shot(p, 1.75).near(100, 50, [191, 191, 255, 255], 5))
        #expect(try shot(p, 2.25).near(100, 50, [64, 64, 255, 255], 5))
    }

    @Test func mattesHaveMattes() throws {
        var a = solid("a", "#FFFFFF"), b = solid("b", "#FFFFFF", lane: 1, ["cropRight": 50]), c = solid("c", "#FFFFFF", lane: 2, ["cropBottom": 50])
        a.matte = Matte(clip: "b"); b.matte = Matte(clip: "c")
        func corners(_ clips: [Clip]) throws -> [Bool] { let s = try shot(project(clips)); return [(20, 20), (180, 20), (20, 80), (180, 80)].map { s.at($0.0, $0.1)[0] > 128 } }
        #expect(try corners([a, b, c]) == [true, false, false, false])
        // In a circle there is no end: the one that is reached again has none.
        c.matte = Matte(clip: "a")
        #expect(try corners([a, b, c, solid("d", "#FFFFFF", lane: 3, ["scale": 10])]).count == 4)
        a.matte = Matte(clip: "b"); b.matte = Matte(clip: "a")
        #expect(try corners([a, b]).count == 4)
    }

    @Test func mattesHaveTransitionsToo() throws {
        var a = solid("a", "#FFFFFF"), m = solid("m", "#FFFFFF", lane: 1, start: 1, duration: 2)
        a.matte = Matte(clip: "m")
        m.transitionIn = Transition(type: "crossfade", duration: 1, align: .start, ease: "linear")
        m.transitionOut = Transition(type: "crossfade", duration: 1, ease: "linear")
        // A clip that ends where the matte begins goes away with the same transition, but doesn't get into the matte.
        let p = project([a, m, solid("b", "#FF0000", lane: 1, duration: 1, ["scale": 20])])
        let half = try shot(p, 1.5), late = try shot(p, 2.75)
        #expect(half.near(20, 20, [128, 128, 128, 255], 5), "\(half.at(20, 20))")
        #expect(late.near(20, 20, [64, 64, 64, 255], 5), "\(late.at(20, 20))")
    }

    @Test func clipsKeepTheirBlendModesInTransitions() throws {
        // Black over something with Screen can't be seen.
        var a = solid("a", "#000000", lane: 1, duration: 2)
        a.blend = .screen
        var b = solid("b", "#00FF00", lane: 1, start: 2, duration: 2)
        b.transitionIn = Transition(type: "crossfade", duration: 1, align: .center, ease: "linear")
        let p = project([solid("w", "#FF0000"), a, b])
        #expect(try shot(p, 1.4).near(100, 50, [255, 0, 0, 255]))
        #expect(try shot(p, 1.75).near(100, 50, [191, 64, 0, 255], 5))
        #expect(try shot(p, 2.4).near(100, 50, [26, 230, 0, 255], 5))
    }

    @Test func shortAdjustmentClipsComeAndGoAtOnce() throws {
        // It fades in and out over the same second, so half way a quarter of it shows, as with other clips.
        var x = Clip(id: "x", kind: .adjustment, lane: 1, duration: 1)
        x.effects = [Effect(id: "e1", type: "invert")]
        x.transitionIn = Transition(type: "crossfade", duration: 1, ease: "linear")
        x.transitionOut = Transition(type: "crossfade", duration: 1, ease: "linear")
        #expect(try shot(project([solid("a", "#FFFFFF"), x]), 0.5).near(100, 50, [191, 191, 191, 255], 5))
    }

    @Test func echoesUnderAnAdjustmentClipOnlyShowWhatIsBelow() throws {
        var x = Clip(id: "x", kind: .adjustment, lane: 1, start: 1, duration: 2)
        x.effects = [Effect(id: "e1", type: "gridRepeat", params: ["gap": 0])]
        let p = project([solid("a", "#000000"), x, solid("c", "#FFFFFF", lane: 2, duration: 1)])
        #expect(try shot(p, 1).near(100, 16, [0, 0, 0, 255]))
        // In the same lane from the same time on, what comes first in the list is below.
        x.lane = 0; x.start = 0
        x.effects = [Effect(id: "e1", type: "ghostFrames")]
        #expect(try shot(project([solid("a", "#FFFFFF"), x]), 1).near(100, 50, [255, 255, 255, 255]))
    }

    @Test func fineLinesTurnGrayWhenSmall() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        /// How far the picture is from even gray, in the middle of some rows.
        func uneven(_ across: Bool, _ width: Int, _ height: Int, _ props: [String: Prop], effect: Bool = true, rows: ClosedRange<Int>) throws -> Int {
            reel.lines = (across, width, height)
            var v = Clip(id: "v", kind: .video, duration: 4)
            v.media = "m"; v.props = props
            if effect { v.effects = [Effect(id: "e", type: "colorAdjust")] }
            var p = project([v])
            p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 8, width: width, height: height)]
            let s = Shot(try engine.render(p, at: 0).texture)
            return rows.flatMap { y in (90...110).map { abs(s.at($0, y)[0] - 128) } }.max()!
        }
        // As a whole, only its height, and where a tilted one is far away, at the top or at the bottom.
        #expect(try uneven(true, 200, 100, ["scale": 21], rows: 45...55) < 20)
        #expect(try uneven(true, 200, 100, ["scale": Prop(.point(Vec2(100, 11)))], rows: 47...53) < 20)
        #expect(try uneven(false, 200, 100, ["rotationX": 75, "depth": -200], rows: 44...50) < 30)
        #expect(try uneven(false, 200, 100, ["rotationX": -75, "depth": -200], rows: 50...56) < 30)
        // A large video in a small place.
        #expect(try uneven(false, 2600, 1300, ["scale": 50], effect: false, rows: 30...70) < 20)
    }

    // MARK: Which picture

    /// Which picture of its source a clip shows: along its time remap with its expression, and backwards from the last one of its part.
    @Test func picturesFollowTheTime() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        // The color says which one it is.
        reel.color = { t in let n = Int((t * 30 + 0.01).rounded(.down)); return (UInt8(n % 16 * 16 + 8), UInt8(n / 16 % 16 * 16 + 8), 0) }
        /// The numbers of the pictures in ten frames.
        func shown(nested: Bool, _ change: (inout Clip) -> Void) throws -> [Int] {
            var c = Clip(id: "v", kind: .video, start: 1, duration: 1.0 / 3), p = project([])
            c.media = "m"; c.fit = .fill
            p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 8, width: 20, height: 10, fps: 30)]
            if nested {
                var inner = Comp(id: "in", name: "In", width: 200, height: 100, fps: 30)
                c.start = 0; c.duration = 8
                inner.clips = [c]
                p.comps.append(inner)
                c = Clip(id: "n", kind: .comp, start: 1, duration: 1.0 / 3)
                c.comp = "in"
            }
            change(&c)
            p.edit("main") { $0.clips = [c] }
            return try (0..<10).map { i in
                let o = try engine.render(p, at: FrameRate(30).time(ofFrame: 30 + i))
                #expect(o.problems.isEmpty)
                let x = Shot(o.texture).at(100, 50)
                return Int(x[0]) / 16 + Int(x[1]) / 16 * 16
            }
        }
        for nested in [false, true] {
            #expect(try shown(nested: nested) { $0.sourceIn = 2 } == Array(60..<70))
            #expect(try shown(nested: nested) { $0.sourceIn = 2; $0.reversed = true } == (60..<70).reversed())
            let loop = Prop(0, keys: [Keyframe(0, 1), Keyframe(0.1, 1.1)], expression: "loopOut('cycle')")
            #expect(try shown(nested: nested) { $0.props["timeRemap"] = loop } == [30, 31, 32, 30, 31, 32, 30, 31, 32, 30])
            #expect(try shown(nested: nested) { $0.props["timeRemap"] = Prop(0, expression: "value + 5"); $0.sourceIn = 1 } == Array(180..<190))
        }
    }

    /// A composition shows its own frames, however many the timeline has. Slowed down it is drawn in between: twice the same one would stutter.
    @Test func slowedCompositionsAreDrawnInBetween() throws {
        // It gets brighter with every moment.
        func shown(fps: Double, own: Double, _ change: (inout Clip) -> Void) throws -> [Int] {
            var inner = Comp(id: "in", name: "In", width: 200, height: 100, fps: own), s = solid("s", "#000000", duration: 2)
            s.props["color"] = Prop(.color(.black), keys: [Keyframe(0, .color(.black)), Keyframe(0.6, .color(.white))])
            inner.clips = [s]
            var k = Clip(id: "n", kind: .comp, duration: 1), p = project([])
            k.comp = "in"
            change(&k)
            p.comps.append(inner)
            p.edit("main") { $0.clips = [k]; $0.fps = fps }
            return try (0..<12).map { try shot(p, FrameRate(fps).time(ofFrame: $0)).at(100, 50)[0] }
        }
        // (The same picture can be one step apart: it has a hair of noise.)
        func different(_ a: [Int]) -> Int { zip(a, a.dropFirst()).reduce(1) { $0 + (abs($1.0 - $1.1) > 2 ? 1 : 0) } }
        let still = try shown(fps: 30, own: 30) { _ in }
        #expect(different(still) == 12)
        #expect(try different(shown(fps: 60, own: 15) { _ in }) == 3)
        #expect(try different(shown(fps: 30, own: 30) { $0.speed = 0.5 }) == 12)
        #expect(try different(shown(fps: 30, own: 30) { $0.props["timeRemap"] = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 0.5)]) }) == 12)
        #expect(try different(shown(fps: 60, own: 15) { $0.speed = 2 }) == 6)
        // Held it stands still.
        #expect(try different(shown(fps: 30, own: 30) { $0.props["timeRemap"] = Prop(0, keys: [Keyframe(0, 0.31, out: .hold)]) }) == 1)
    }

    /// Recordings of the screen have other numbers for the same light. They look like a picture file with these colors.
    @Test func screenRecordingsKeepTheirColors() throws {
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        for (r, g, b) in [(128, 128, 128), (32, 200, 5), (255, 0, 90)] as [(UInt8, UInt8, UInt8)] {
            let reel = TestReel(), engine = RenderEngine(media: reel)
            reel.color = { _ in (r, g, b) }
            reel.transfer = .srgb
            var c = Clip(id: "v", kind: .video, start: 0, duration: 1), p = project([])
            c.media = "m"; c.fit = .fill
            p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 8, width: 20, height: 10, fps: 30)]
            p.edit("main") { $0.clips = [c] }
            let got = Shot(try engine.render(p, at: 0).texture).at(100, 50), color = try #require(CGColor(colorSpace: sRGB, components: [Double(r) / 255, Double(g) / 255, Double(b) / 255, 1]))
            let want = try #require(color.converted(to: RenderEngine.colorSpace, intent: .relativeColorimetric, options: nil)?.components)
            for i in 0..<3 { #expect(abs(Double(got[i]) - Double(want[i]) * 255) < 1.6, "\(got) \(want.map { $0 * 255 })") }
        }
    }

    /// Phones record in HDR: gray stays gray, and what is brighter than paper still has shapes, up to the brightest there is.
    @Test func brightLightKeepsItsShapes() throws {
        func shown(_ r: UInt8, _ g: UInt8, _ b: UInt8) throws -> [Int] {
            let reel = TestReel(), engine = RenderEngine(media: reel)
            reel.color = { _ in (r, g, b) }
            reel.transfer = .hlg
            var c = Clip(id: "v", kind: .video, start: 0, duration: 1), p = project([])
            c.media = "m"; c.fit = .fill
            p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 8, width: 20, height: 10, fps: 30)]
            p.edit("main") { $0.clips = [c] }
            return Shot(try engine.render(p, at: 0).texture).at(100, 50).map { Int($0) }
        }
        // Mid gray (26 nits), paper (203), a bright cloud (400), a brighter one (600), a lamp (1000).
        let light = try [97, 191, 219, 235, 255].map { try shown($0, $0, $0)[1] }
        #expect(abs(light[0] - 100) < 3 && abs(light[1] - 217) < 3 && light[4] > 253, "\(light)")
        #expect(zip(light.dropFirst(), light.dropFirst(2)).allSatisfy { $1 - $0 >= 7 }, "\(light)")
        // A sky in the sun is blue, not white.
        let sky = try shown(175, 202, 227)
        #expect(sky[2] - sky[1] > 25 && sky[1] - sky[0] > 25, "\(sky)")
    }

    // MARK: Caches

    @Test func roomForEffectsFollowsTheScale() throws {
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e1", type: "dropShadow", params: ["distance": 216, "angle": 90, "soft": 0, "opacity": 100, "color": "#FF0000"])]
        _ = try shot(project([k]))
        k.props["scale"] = 50
        #expect(try shot(project([k])).near(100, 80, [255, 0, 0, 255]))
    }

    @Test func problemsAreReportedEveryTime() throws {
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e1", type: "lut", params: ["file": "/nope.cube"])]
        let p = project([k]), a = try engine.render(p, at: 0).problems, b = try engine.render(p, at: 0.1).problems
        #expect(a["e1"] != nil && b["e1"] != nil)
    }

    @Test func aChangedEffectIsDrawnAnew() throws {
        func define(_ passes: [Pass], _ shader: String) { EffectRegistry.shared.register([EffectDef("t1", "T1", .stylize, about: "", params: [], passes: passes, shader: shader)]) }
        // Also inside a composition that is kept as a whole.
        var k = solid("a", "#FFFFFF"), n = Clip(id: "n", kind: .comp, lane: 1, duration: 4)
        k.effects = [Effect(id: "e", type: "t1")]
        n.comp = "inner"; n.props["cropLeft"] = 50
        var p = project([k, n]), inner = Comp(id: "inner", name: "I", width: 200, height: 100, fps: 30)
        inner.clips = [k]
        p.comps.append(inner)
        define([.run("effect")], "float4 effect(FX fx, P p) { return float4(1.0, 0.0, 0.0, 1.0); }")
        let red = try shot(p)
        #expect(red.near(50, 50, [255, 0, 0, 255]) && red.near(150, 50, [255, 0, 0, 255]))
        define([.run("one"), .run("effect")], "float4 one(FX fx, P p) { return float4(0.0, 1.0, 0.0, 1.0); } float4 effect(FX fx, P p) { return fx.prev(); }")
        for t in [0, 1.0] {
            let green = try shot(p, t)
            #expect(green.near(50, 50, [0, 255, 0, 255]) && green.near(150, 50, [0, 255, 0, 255]), "\(t)")
        }
    }

    /// Twenty effects that take back what the one before did give the picture back. The GPU cuts numbers off when it stores halves as they
    /// are, and every effect would make the picture a little darker.
    @Test func manyEffectsDontDarken() throws {
        func define(_ id: String, _ shader: String) { EffectRegistry.shared.register([EffectDef(id, id.uppercased(), .stylize, about: "", params: [.number("by", "By", 1, 0...10)], passes: [.run("effect")], shader: shader)]) }
        define("round1", "float4 effect(FX fx, P p) { return float4(float3(0.2 + 0.6 * fx.uv.x), 1.0); }")
        define("round2", "float4 effect(FX fx, P p) { return float4(fx.src().rgb * p.by, 1.0); }")
        // A tenth of the brightness for every 255th it is too bright or too dark.
        define("round3", "float4 effect(FX fx, P p) { return float4(0.5 + 25.5 * (fx.src().rgb - (0.2 + 0.6 * fx.uv.x)), 1.0); }")
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "start", type: "round1")] + (0..<20).map { Effect(id: "e\($0)", type: "round2", params: ["by": Prop(.number($0 % 2 == 0 ? 1.0173 : 1 / 1.0173))]) } + [Effect(id: "end", type: "round3")]
        let s = try shot(project([k]))
        let all = (0..<200).flatMap { x in (0..<100).map { y in Double(s.at(x, y)[0]) } }, off = (all.reduce(0, +) / Double(all.count) / 255 - 0.5) * 10
        #expect(abs(off) < 0.1, "\(off) of 255 levels")
    }

    @Test func shadersAreReadyBeforeTheyShow() throws {
        // Text that no Mac has compiled before.
        let d = EffectDef("t4", "T4", .stylize, about: "", params: [], passes: [.run("effect")], shader: "float4 effect(FX fx, P p) { return fx.src(); } // \(UUID())")
        EffectRegistry.shared.register([d])
        let now = try #require(EffectRegistry.shared["t4"])
        var late = solid("b", "#FFFFFF", start: 2, duration: 2)
        late.effects = [Effect(id: "e", type: "t4")]
        let p = project([solid("a", "#FF0000", duration: 2), late])
        _ = try engine.render(p, at: 0)
        #expect(!GPU.shared.isReady(now))
        // It is played.
        _ = try engine.render(p, at: 0, draft: true)
        func soon(_ d: EffectDef) -> Bool { let end = Date() + 30; while !GPU.shared.isReady(d), Date() < end { usleep(5000) }; return GPU.shared.isReady(d) }
        #expect(soon(now))
        // Or it is opened in the app.
        EffectRegistry.shared.register([EffectDef("t4", "T4", .stylize, about: "", params: [], passes: [.run("effect")], shader: "float4 effect(FX fx, P p) { return fx.src(); } // \(UUID())")])
        let next = try #require(EffectRegistry.shared["t4"])
        #expect(!GPU.shared.isReady(next))
        ChimeraFX.prepare(p)
        #expect(soon(next))
    }

    @Test func dissolvedClipsDontHideEachOther() throws {
        // Half of the points of each: a quarter of the frame is left for the lower one, a quarter for the background.
        var low = solid("a", "#FF0000", ["opacity": 50]), top = solid("b", "#00FF00", lane: 1, ["opacity": 50])
        low.blend = .dissolve; top.blend = .dissolve
        let s = try shot(project([low, top]))
        var red = 0.0, green = 0.0
        for y in 0..<100 { for x in 0..<200 { let c = s.at(x, y); if c[1] > 128 { green += 1 } else if c[0] > 128 { red += 1 } } }
        #expect(abs(green / 20000 - 0.5) < 0.03 && abs(red / 20000 - 0.25) < 0.03, "\(green / 200) % and \(red / 200) %")
    }

    @Test func effectsKnowHowLongTheirClipIs() throws {
        EffectRegistry.shared.register([EffectDef("t3", "T3", .stylize, about: "", params: [], passes: [.run("effect")], shader: "float4 effect(FX fx, P p) { return float4(float3(fx.duration / 8.0), 1.0); }")])
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e", type: "t3")]
        #expect(try shot(project([k])).near(100, 50, [128, 128, 128, 255]))
        // And how much of it was cut off before.
        k.effects[0].ahead = 2
        #expect(try shot(project([k])).near(100, 50, [191, 191, 191, 255]))
        k.effects[0].ahead = 0
        k.duration = 8
        #expect(try shot(project([k])).near(100, 50, [255, 255, 255, 255]))
    }

    @Test func picturesFollowTheSoundTheyHear() throws {
        // Sound may still be on its way when a frame is drawn: the picture without it isn't the one to show later.
        final class Ear: SoundSource, @unchecked Sendable {
            var level: Float = 0
            func loudness(_ project: Project, comp: ID, at t: Double) -> Double { 0 }
            func spectrum(_ project: Project, comp: ID, at t: Double) -> (bands: [Float], wave: [Float]) { ([Float](repeating: level, count: 64), [Float](repeating: 0, count: 64)) }
        }
        EffectRegistry.shared.register([EffectDef("t7", "T7", .stylize, about: "", params: [], passes: [.run("effect")], assets: [.sound], shader: "float4 effect(FX fx, P p) { return float4(float3(fx.auxT[0].read(uint2(20, 0)).r), 1.0); }")])
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e", type: "t7")]
        let ear = Ear(), hearing = RenderEngine(sound: ear), p = project([k])
        func gray() throws -> UInt8? { let (o, _) = try hearing.image(p, at: 1); return (o.dataProvider?.data as Data?)?[(o.height / 2) * o.bytesPerRow + (o.width / 2) * 4] }
        let quiet = try gray()
        ear.level = 1
        let loud = try gray()
        #expect(quiet == 0 && loud == 255)
    }

    @Test func aFrameThatFailsLeavesNothingBehind() throws {
        let p = project([solid("a", "#FF0000")])
        #expect(throws: CommandError.self) {
            // Everything was planned, nothing drawn.
            try engine.draw(p) { ctx in _ = try ctx.compose(p.mainComp, at: 0, scale: 1); throw CommandError("no") }
        }
        #expect(try shot(p).near(100, 50, [255, 0, 0, 255]))
    }

    /// When any program brings the graphics processor down, everybody's frames are gone.
    @Test func lostFramesAreDrawnAgain() throws {
        func error(_ s: String) -> Error { NSError(domain: MTLCommandBufferErrorDomain, code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
        let theirs = error("Discarded (victim of GPU error/recovery) (00000005:kIOGPUCommandBufferCallbackErrorInnocentVictim)")
        let ours = error("Caused GPU Timeout Error (00000002:kIOGPUCommandBufferCallbackErrorTimeout)")
        var tries = 0
        #expect(try LostFrame.again(0.001) { tries += 1; if tries < 5 { throw LostFrame(theirs) }; return tries } == 5)
        // Nor is it the frame's fault when others have all the memory.
        let full = NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.outOfMemory.rawValue))
        tries = 0
        #expect(try LostFrame.again(0.001) { tries += 1; if tries < 5 { throw LostFrame(full) }; return tries } == 5)
        #expect(LostFrame.GaveUp(last: LostFrame(full)).description.contains("no memory left for this frame"))
        let fault = NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.pageFault.rawValue))
        #expect(LostFrame(fault).isFault && !LostFrame(full).isFault && !LostFrame(ours).isFault)
        for (e, most) in [(theirs, 6), (ours, 3), (fault, 5)] {
            tries = 0
            #expect { try LostFrame.again(0.001) { tries += 1; throw LostFrame(e) } } throws: { $0 is LostFrame.GaveUp }
            #expect(tries == most)
        }
    }

    /// The queue that was blamed is of no use any more.
    @Test func afterAFaultThereIsANewQueue() throws {
        let p = project([solid("a", "#FF0000")]), before = try shot(p), old = engine.queue
        engine.failed.withLock { $0 = true }
        #expect(try shot(p).data == before.data && engine.queue !== old)
        let queue = GPUQueue(), first = try #require(queue.now)
        queue.leave(first)
        let second = try #require(queue.now)
        #expect(second !== first)
        // Two pieces of work were lost at once.
        queue.leave(first)
        #expect(queue.now === second)
    }

    @Test func oneBadClipDoesntSpoilTheFrame() throws {
        // Compositions that play each other can't be drawn, those that are only nested deeply can.
        func nested(_ n: Int, last: ID?) -> Project {
            var p = project([solid("a", "#FF0000", ["cropLeft": 50])])
            for i in 0..<n {
                var c = Comp(id: "n\(i)", name: "N\(i)", width: 200, height: 100, fps: 30), k = Clip(id: "k\(i)", kind: .comp, duration: 4)
                k.comp = i < n - 1 ? "n\(i + 1)" : last
                c.clips = i == n - 1 && last == nil ? [solid("w", "#00FF00")] : [k, k]
                p.comps.append(c)
            }
            var k = Clip(id: "k", kind: .comp, lane: -1, duration: 4)
            k.comp = "n0"
            p.edit("main") { $0.clips.insert(k, at: 0); $0.clips[1].lane = 2; $0.clips[0].lane = 1 }
            return p
        }
        let deep = try shot(nested(7, last: nil))
        #expect(deep.near(150, 50, [255, 0, 0, 255]) && deep.near(50, 50, [0, 255, 0, 255]))
        for (n, last) in [(2, "n0"), (2, "main"), (9, nil)] as [(Int, ID?)] {
            let o = try engine.render(nested(n, last: last), at: 0)
            #expect(Shot(o.texture).near(150, 50, [255, 0, 0, 255]) && !o.problems.isEmpty)
        }
    }

    /// The project's composition as the only clip of another one.
    func nested(_ p: Project) -> Project {
        var p = p, k = Clip(id: "k", kind: .comp, duration: 4), outer = Comp(id: "outer", name: "O", width: 200, height: 100, fps: 30)
        k.comp = "main"
        outer.clips = [k]
        p.comps.append(outer)
        p.main = "outer"
        return p
    }

    @Test func lookUpTablesCanBeSavedAgain() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rv-\(UUID().uuidString).cube")
        defer { try? FileManager.default.removeItem(at: file) }
        func write(_ color: String) throws { try ("LUT_3D_SIZE 2\n" + String(repeating: color + "\n", count: 8)).write(to: file, atomically: true, encoding: .utf8) }
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e", type: "lut", params: ["file": Prop(.text(file.path))])]
        let p = project([k]), q = nested(p)
        try write("1 0 0")
        #expect(try shot(p).near(100, 50, [255, 0, 0, 255]) && shot(q).near(100, 50, [255, 0, 0, 255]))
        try write("0 1 0")
        #expect(try shot(p).near(100, 50, [0, 255, 0, 255]) && shot(q).near(100, 50, [0, 255, 0, 255]))
        // Gone, and there again.
        try FileManager.default.removeItem(at: file)
        #expect(try engine.render(p, at: 0).problems["e"] != nil)
        try write("0 0 1")
        #expect(try shot(p).near(100, 50, [0, 0, 255, 255]) && shot(q).near(100, 50, [0, 0, 255, 255]))
    }

    @Test func picturesThatAreOnlySimilarArentKept() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        var v = Clip(id: "v", kind: .video, duration: 4)
        v.media = "m"
        v.effects = [Effect(id: "e", type: "trails")]
        var p = project([v])
        p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 8, width: 200, height: 100)]
        // As it is while the playhead is dragged; then the right picture comes.
        for p in [p, nested(p)] {
            reel.isLate = true
            reel.color = { _ in (255, 0, 0) }
            #expect(Shot(try engine.render(p, at: 0.5).texture).near(100, 50, [255, 0, 0, 255]))
            reel.isLate = false
            reel.color = { _ in (0, 255, 0) }
            #expect(Shot(try engine.render(p, at: 0.5).texture).near(100, 50, [0, 255, 0, 255]))
        }
        // The same for a file that comes back.
        reel.missing = true
        #expect(try !engine.render(nested(p), at: 1).problems.isEmpty)
        reel.missing = false
        #expect(try engine.render(nested(p), at: 1).problems.isEmpty)
        #expect(Shot(try engine.render(nested(p), at: 1).texture).near(100, 50, [0, 255, 0, 255]))
    }

    @Test func quickPicturesArentKeptForStills() throws {
        EffectRegistry.shared.register([EffectDef("t2", "T2", .stylize, about: "", params: [], custom: true)])
        RenderEngine.register("t2") { c in
            c.ctx.clear(c.input.tex.mtl, c.ctx.draft ? MTLClearColor(red: 1, green: 0, blue: 0, alpha: 1) : MTLClearColor(red: 0, green: 1, blue: 0, alpha: 1))
            return c.input
        }
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e", type: "t2")]
        let p = project([k])
        #expect(Shot(try engine.render(p, at: 0, draft: true).texture).near(100, 50, [255, 0, 0, 255]))
        #expect(try shot(p).near(100, 50, [0, 255, 0, 255]))
        #expect(Shot(try engine.render(p, at: 0, draft: true).texture).near(100, 50, [0, 255, 0, 255]))
    }

    @Test func masksThatLimitEffectsCanBeSwitched() throws {
        var k = solid("a", "#FFFFFF")
        k.masks = [Mask(id: "m", shape: .rectangle, props: ["size": Prop(.point(Vec2(50, 100)))])]
        k.effects = [Effect(id: "e", type: "invert", mask: "m")]
        #expect(try shot(project([k])).near(10, 50, [255, 255, 255, 255]) && shot(project([k])).near(100, 50, [0, 0, 0, 255]))
        k.masks[0].enabled = false
        #expect(try shot(project([k])).near(10, 50, [0, 0, 0, 255]))
        k.masks[0].enabled = true; k.masks[0].inverted = true
        #expect(try shot(project([k])).near(10, 50, [0, 0, 0, 255]) && shot(project([k])).near(100, 50, [255, 255, 255, 255]))
    }

    @Test func problemsInsideNestedOnesAreReportedToo() throws {
        var k = solid("a", "#FFFFFF")
        k.props["rotation"] = Prop(0, expression: "nonsense(")
        k.effects = [Effect(id: "e", type: "lut", params: ["file": "/nope.cube"])]
        let p = nested(project([k])), a = try engine.render(p, at: 0).problems, b = try engine.render(p, at: 0).problems
        #expect(a.count == 2 && a == b, "\(a) \(b)")
    }

    // MARK: Many at once

    @Test func anyThreadCanDraw() throws {
        var a = solid("a", "#336699", ["scale": 60]), n = Clip(id: "n", kind: .comp, lane: 1, duration: 4), inner = Comp(id: "i", name: "I", width: 200, height: 100, fps: 30)
        a.props["rotation"] = Prop(.number(0), keys: [Keyframe(0, 0), Keyframe(4, 360)])
        a.effects = [Effect(id: "e", type: "trails"), Effect(id: "g", type: "glow")]
        n.comp = "i"; n.props = ["scale": 30]
        inner.clips = [a]
        var p = project([a, n])
        p.comps.append(inner)
        let right = try (0..<8).map { try shot(p, Double($0) / 8, fresh: true).data }
        let wrong = OSAllocatedUnfairLock(initialState: 0), own = (0..<3).map { _ in RenderEngine() }
        DispatchQueue.concurrentPerform(iterations: 32) { i in
            // One engine for all of them, and some with their own.
            let e = i % 2 == 0 ? engine : own[i % 3], k = i % 8
            let s = try? Shot(e.render(p, at: Double(k) / 8).texture).data
            if s.map({ zip($0, right[k]).allSatisfy { abs(Int($0) - Int($1)) <= 2 } }) != true { wrong.withLock { $0 += 1 } }
        }
        #expect(wrong.withLock { $0 } == 0)
    }

    // MARK: Effects with memory

    @Test func trailsGoOnAfterASkippedFrame() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        var v = Clip(id: "v", kind: .video, duration: 8)
        v.media = "m"
        v.effects = [Effect(id: "e", type: "trails")]
        var p = project([v])
        p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 8, width: 200, height: 100)]
        _ = try engine.render(p, at: 60.0 / 30)
        reel.forget()
        _ = try engine.render(p, at: 62.0 / 30)
        #expect(reel.asked.count < 10, "\(reel.asked.count)")
    }

    /// What is printed or drawn picture by picture stands still in between, and only where the effect is.
    @Test func heldPicturesWaitForTheNext() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        reel.color = { let g = UInt8(($0 * 100).rounded()); return (g, g, g) }
        EffectRegistry.shared.register([EffectDef("t4", "T4", .stylize, about: "", params: [.number("rate", "Rate", 4, 0...30)], passes: [.run("effect")], memory: .held { $0["rate"] }, shader: "float4 effect(FX fx, P p) { return fx.src(); }")])
        var v = Clip(id: "v", kind: .video, duration: 2)
        v.media = "m"
        v.effects = [Effect(id: "e", type: "t4")]
        func gray(_ t: Double, _ x: Int = 100) throws -> Int {
            var p = project([v])
            p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 2, width: 200, height: 100)]
            return Int(Shot(try engine.render(p, at: t).texture).at(x, 50)[0])
        }
        #expect(try [1, 1.2, 1.25, 1.4].map { try gray($0) } == [100, 100, 125, 125])
        v.masks = [Mask(id: "k", shape: .rectangle, props: ["size": Prop(.point(Vec2(50, 100)))])]
        v.effects[0].mask = "k"
        #expect(try gray(1.2) == 100 && gray(1.2, 10) == 120)
        // Where a clip was cut, the pictures go on as before.
        v.effects[0].mask = nil; v.effects[0].ahead = 0.1
        #expect(try [1, 1.1, 1.15, 1.35].map { try gray($0) } == [90, 90, 115, 115])
        v.effects[0].params["rate"] = 0
        #expect(try gray(1.2) == 120)
    }

    @Test func trailsStayBehindCutouts() throws {
        // A gray box that goes over nothing to the right and back.
        var box = Clip(id: "b", kind: .shape, duration: 4), k = Clip(id: "k", kind: .comp, duration: 4), p = project([])
        box.props = ["shapeSize": Prop(.point(Vec2(60, 60))), "fill": "#404040", "position": Prop(.point(Vec2(0, 0)), keys: [Keyframe(0, .point(Vec2(-60, 0))), Keyframe(0.5, .point(Vec2(60, 0))), Keyframe(1, .point(Vec2(-60, 0)))])]
        var inner = p.mainComp
        inner.id = "in"; inner.clips = [box]
        p.comps.append(inner)
        k.comp = "in"
        k.effects = [Effect(id: "e", type: "trails", params: ["drift": 60, "angle": 90])]
        p.edit("main") { $0.clips = [k]; $0.background = RGBA(1, 1, 1) }
        let s = try shot(p, 0.75)
        // It is in the middle now, and all of it is as gray as without the trail.
        for (x, y) in [(75, 25), (75, 50), (75, 75), (100, 25), (100, 75), (125, 25), (125, 50), (125, 75)] { #expect(s.near(x, y, [64, 64, 64, 255], 3), "\(x), \(y): \(s.at(x, y))") }
        #expect(s.at(150, 50)[0] < 235, "\(s.at(150, 50))")
    }

    @Test func previewsDontMixUpTheirPictures() throws {
        // One picture after the other, each at the place in memory where the one before was.
        let def = try #require(EffectRegistry.shared["trails"]), engine = RenderEngine()
        for n in 0..<12 {
            try autoreleasepool {
                let c = try #require(CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)), v = n % 2 == 0 ? 0.2 : 0.8
                c.setFillColor(CGColor(colorSpace: RenderEngine.colorSpace, components: [v, v, v, 1]) ?? CGColor(gray: v, alpha: 1))
                c.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
                let p = EffectPreview(engine: engine, picture: try #require(c.makeImage()))
                p.draft = true
                let target = RenderEngine.target(engine.gpu.device, 64, 36)
                try p.draw(def, into: target, at: 1)
                #expect(abs(Shot(target).at(32, 18)[0] - Int(v * 255)) < 4, "\(n)")
            }
        }
    }

    @Test func largePicturesDontGoOnFromTinyOnes() throws {
        // The library draws an effect tiny first, to see whether it changes anything, and then its thumbnail.
        let def = try #require(EffectRegistry.shared["trails"]), used = EffectPreview(), new = EffectPreview()
        used.draft = true; new.draft = true
        func picture(_ p: EffectPreview, _ w: Int, _ h: Int, _ t: Double) throws -> [UInt8] {
            let target = RenderEngine.target(GPU.shared.device, w, h)
            try p.draw(def, into: target, at: t)
            return Shot(target).data
        }
        _ = try picture(used, 64, 36, 1)
        for t in [1, 1 + 1.0 / 30] { #expect(try zip(picture(used, 352, 198, t), picture(new, 352, 198, t)).allSatisfy { abs(Int($0) - Int($1)) <= 3 }, "\(t)") }
    }

    @Test func memoryStaysSmall() throws {
        // An animated radius changes the room around the picture in every frame.
        var k = solid("a", "#FFFFFF", ["scale": 60])
        k.effects = [Effect(id: "e", type: "gaussianBlur", params: ["radius": Prop(.number(0), keys: [Keyframe(0, 0), Keyframe(2, 100)])])]
        let p = project([k], width: 1920, height: 1080)
        for i in 0..<60 { _ = try engine.render(p, at: Double(i) / 30, scale: 0.5) }
        let kept = engine.pool.idle + engine.pictures.bytes
        #expect(kept < 200 << 20, "\(kept >> 20) MB")
    }

    /// While a viewer stands still for long, finished pictures are let go. What effects remember of earlier frames stays, and the next frame is the same.
    @Test func whatStandsStillTakesLittle() throws {
        var k = solid("a", "#FF8000", ["scale": 60])
        k.effects = [Effect(id: "e", type: "trails")]
        let p = project([k, solid("b", "#2040FF", lane: 1, ["scale": 30, "blur": 4])], width: 960, height: 540), before = try shot(p, 0.5).data
        #expect(engine.pictures.bytes > 0 && engine.memory.bytes > 0)
        let memory = engine.memory.bytes
        engine.calm()
        #expect(engine.pictures.bytes == 0 && engine.pool.idle == 0 && engine.memory.bytes == memory)
        #expect(try shot(p, 0.5).data == before)
    }

    @Test func editsDontPileUpTrails() throws {
        var k = solid("a", "#FFFFFF", ["scale": 60])
        k.effects = [Effect(id: "e", type: "trails")]
        var p = project([k], width: 1920, height: 1080)
        for i in 0..<10 {
            p.edit("main") { $0.markers = [Marker(id: "m", t: 1, name: "\(i)")] }
            _ = try engine.render(p, at: 0.2)
        }
        let kept = engine.memory.bytes
        #expect(kept < 100 << 20, "\(kept >> 20) MB")
    }

    // MARK: Too much

    /// Compositions that each show ten others, seven levels deep, and rows of effects that each look at eight other times: the frame is given up
    /// with words, and the next one is drawn as always.
    @Test(.timeLimit(.minutes(2))) func tooMuchIsGivenUp() throws {
        var p = project([])
        func inner(_ i: Int) -> [Clip] {
            (0..<10).map { j in
                var k = i == 6 ? solid("s\(i)_\(j)", "#FFFFFF", lane: j, ["scale": 10]) : Clip(id: "k\(i)_\(j)", kind: .comp, lane: j, duration: 4)
                k.comp = i == 6 ? nil : "n\(i + 1)"
                k.props["rotation"] = Prop(.number(Double(i * 10 + j)))
                return k
            }
        }
        p.edit("main") { $0.clips = inner(0) }
        for i in 1...6 { var c = Comp(id: "n\(i)", name: "N", width: 200, height: 100, fps: 30); c.clips = inner(i); p.comps.append(c) }
        #expect { try engine.render(p, at: 1) } throws: { "\($0)".contains("takes too long to draw") }

        var many = Clip(id: "t", kind: .text, duration: 4)
        many.effects = (0..<12).map { Effect(id: "e\($0)", type: "trails") }
        #expect { try engine.render(project([many]), at: 1) } throws: { "\($0)".contains("takes too long to draw") }
        #expect(try shot(project([solid("a", "#FF0000")])).near(100, 50, [255, 0, 0, 255]))
    }

    /// What cameras and recorders write on the picture is all there, and nothing lies on something else, whatever shape the picture has.
    @Test func lettersFindTheirPlace() throws {
        EffectLibrary.install()
        func ink(_ l: EffectAsset.Line, _ w: Int, _ h: Int) throws -> CGRect {
            let c = try #require(Drawing.lines([l], width: w, height: h, px: 1)), p = try #require(c.data).assumingMemoryBound(to: UInt8.self), row = c.bytesPerRow
            var box = CGRect.null
            for y in 0..<h { for x in 0..<w where p[y * row + x * 4 + 3] > 40 { box = box.union(CGRect(x: x, y: y, width: 1, height: 1)) } }
            return box
        }
        for id in ["camcorder", "vhs", "tapePause", "tapeRewind", "securityCam"] {
            let d = try #require(EffectRegistry.shared[id]), v = d.values(id == "vhs" ? ["display": "record"] : [:])
            let lines = try #require(d.assets.lazy.compactMap { a -> [EffectAsset.Line]? in if case .lines(let f) = a { f(v, 1.2) } else { nil } }.first)
            for (w, h) in [(1920, 1080), (1080, 1920), (1080, 1080), (1080, 608), (1080, 463), (608, 1080), (420, 900)] {
                // (The red dot sits in the room that “  REC” leaves for it.)
                let boxes = try lines.filter { $0.text != "●" }.map { ($0.text, try ink($0, w, h)) }
                for (i, a) in boxes.enumerated() {
                    #expect(CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: 2, dy: 2).contains(a.1), "\(id) \(w)×\(h): “\(a.0)” is cut off, \(a.1)")
                    for b in boxes[..<i] { #expect(!a.1.intersects(b.1), "\(id) \(w)×\(h): “\(a.0)” lies on “\(b.0)”") }
                }
            }
        }
    }

    /// Hundreds of clips that each show through the next: more than the small stack of a queue's thread has room for.
    @Test(.timeLimit(.minutes(1))) func mattesOfMattes() throws {
        let n = 400, o = try shot(project((0..<n).map { i in
            var k = solid("c\(i)", "#FF0000", lane: i, i == n - 1 ? ["cropLeft": 50] : [:])
            if i + 1 < n { k.matte = Matte(clip: "c\(i + 1)") }
            return k
        }))
        #expect(o.near(150, 50, [255, 0, 0, 255]) && o.near(50, 50, [0, 0, 0, 255]))
    }

    /// A book in one title shows how it begins, and says so.
    @Test(.timeLimit(.minutes(1))) func giganticTexts() throws {
        for s in [String(repeating: "word ", count: 200_000), "e" + String(repeating: "\u{301}", count: 100_000), String(repeating: "\n", count: 100_000)] {
            var k = Clip(id: "t", kind: .text, duration: 4)
            k.props["text"] = Prop(.text(s))
            let o = try engine.render(project([k]), at: 1)
            #expect((o.problems["t"]?.contains("first 20,000 letters") ?? false) == (s.count > 20_000), "\(o.problems)")
            _ = TextDrawing.caret(ParamValues(["text": .text(s)]), at: (s as NSString).length)
        }
    }
}
