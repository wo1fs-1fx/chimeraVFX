import AppKit
import Foundation
import Metal
import Testing
import Vision
@testable import VFXCore
@testable import VFXEffects
@testable import VFXRender

/// Faces are found, stayed on and hidden.
@Suite(.serialized) struct FaceTests {
    init() { EffectLibrary.install() }

    /// Knows where the faces are.
    private final class Finder: SubjectSource, @unchecked Sendable {
        var list: [FacePlace] = [], fails = false
        func subject(of frame: SourceFrame, device: MTLDevice) -> MTLTexture? { nil }
        func faces(of frame: SourceFrame, device: MTLDevice) throws -> [FacePlace] { if fails { throw CommandError("Not now.") }; return list }
    }
    /// Thin lines, so that everything that is blurred looks different.
    private static func film(_ look: [String: Prop] = [:]) -> Project {
        var p = Project(id: "t", name: "T", width: 640, height: 360, fps: 30), k = Clip(id: "k", kind: .video, duration: 4)
        p.media = [MediaItem(id: "m", name: "m", kind: .video, path: "/m", duration: 9)]
        k.media = "m"
        k.effects = [Effect(id: "e", type: "hideFaces", params: look)]
        p.edit("main") { $0.clips = [k] }
        return p
    }

    /// Only faces are covered, the right ones, whatever covers them, and all of a face is.
    @Test func onlyFacesAreHidden() throws {
        let reel = TestReel(), who = Finder(), engine = RenderEngine(media: reel, subjects: who)
        reel.lines = (across: false, width: 640, height: 360)
        let main = FacePlace(x: 0.25, y: 0.5, across: 0.12, down: 0.3), other = FacePlace(x: 0.8, y: 0.4, across: 0.04, down: 0.1)
        var plain = Self.film()
        plain.edit("main") { $0.clips[0].effects = [] }
        let before = Shot(try engine.render(plain, at: 1).texture)
        /// How much of a part of the picture changed: around a face as large as `k` times its half.
        func changed(_ s: Shot, _ f: FacePlace, _ k: Double = 0.85) -> Double {
            var n = 0, all = 0
            for y in stride(from: 0, to: s.h, by: 2) { for x in stride(from: 0, to: s.w, by: 2) {
                let dx = (Double(x) / Double(s.w) - f.x) / f.across, dy = (Double(y) / Double(s.h) - f.y) / f.down
                guard dx * dx + dy * dy < k * k else { continue }
                all += 1
                if zip(s.at(x, y), before.at(x, y)).contains(where: { abs($0 - $1) > 24 }) { n += 1 }
            } }
            return Double(n) / Double(max(1, all))
        }
        let far = FacePlace(x: 0.53, y: 0.5, across: 0.05, down: 0.4)
        for look in ["blur", "blocks", "oval", "smiley"] {
            for (whose, a, b) in [("all", true, true), ("main", true, false), ("others", false, true)] {
                who.list = [main, other]
                let o = try engine.render(Self.film(["look": Prop(.text(look)), "who": Prop(.text(whose)), "color": Prop(.color(RGBA(hex: 0xFF0000)))]), at: 1), s = Shot(o.texture)
                #expect(o.problems.isEmpty && o.notes.isEmpty)
                #expect(a ? changed(s, main) > 0.97 : changed(s, main) == 0, "\(look), \(whose): \(changed(s, main))")
                #expect(b ? changed(s, other) > 0.97 : changed(s, other) == 0, "\(look), \(whose): \(changed(s, other))")
                #expect(changed(s, far) == 0, "\(look), \(whose)")
            }
        }
        // The bar lies over the eyes, tilted like the face, and leaves the mouth alone.
        who.list = [FacePlace(x: 0.5, y: 0.5, across: 0.15, down: 0.35, tilt: 0.5)]
        let bar = Shot(try engine.render(Self.film(["look": Prop(.text("bar")), "color": Prop(.color(RGBA(hex: 0xFF0000)))]), at: 1).texture)
        // Up from the middle by about a quarter, turned clockwise: that goes to the right.
        #expect(bar.near(320 + Int(0.26 * 139 * sin(0.5)), 180 - Int(0.26 * 139 * cos(0.5)), [255, 0, 0, 255], 12) && !bar.near(320 - 25, 180 + 60, [255, 0, 0, 255], 60))
        #expect(bar.near(320 + 80, 180 - 32 + 38, [255, 0, 0, 255], 12) && !bar.near(320 + 80, 180 - 32 - 30, [255, 0, 0, 255], 60))

        // Without any the picture stays as it is, and that is said.
        who.list = []
        let none = try engine.render(Self.film(), at: 1)
        #expect(Shot(none.texture).data == before.data && none.notes["e"]?.contains("No face") == true, "\(none.notes)")

        // When they can't be looked for, that is said, and the picture isn't kept: as soon as it works again they are hidden.
        who.fails = true
        let lost = try engine.render(Self.film(), at: 2)
        #expect(lost.problems["e"]?.contains("Not now") == true && lost.notes.isEmpty, "\(lost.problems) \(lost.notes)")
        who.fails = false; who.list = [main]
        let again = try engine.render(Self.film(), at: 2)
        #expect(again.problems.isEmpty && changed(Shot(again.texture), main) > 0.97)
    }

    /// Who trembles is held still, who moves is followed, and who isn't found for half a second is still there.
    @Test func staysOnThem() throws {
        func at(_ x: Double, _ y: Double = 0.5, _ size: Double = 0.1) -> FacePlace { FacePlace(x: x, y: y, across: size, down: size * 1.6) }
        func follow(_ a: [FacePlace], _ b: [FacePlace], _ n: Int = 1) -> [FacePlace] { FaceFinder.follow(a, b, frames: n, aspect: 16.0 / 9) }
        let calm = follow([at(0.5)], [at(0.504, 0.5, 0.11)])
        #expect(calm.count == 1 && calm[0].x > 0.5005 && calm[0].x < 0.503 && calm[0].across < 0.105)
        #expect(abs(follow([at(0.5)], [at(0.56)])[0].x - 0.56) < 0.012)
        // Two who pass each other keep apart, and a third one comes in.
        #expect(follow([at(0.3), at(0.7)], [at(0.68), at(0.32), at(0.5, 0.2)]).map { ($0.x * 10).rounded() } == [3, 7, 5])
        // Gone for a moment, then for good.
        var list = [at(0.3), at(0.7, 0.5, 0.08)]
        for _ in 0..<15 { list = follow(list, [at(0.3)]) }
        #expect(list.count == 2 && abs(list[1].x - 0.7) < 1e-9)
        #expect(follow(list, [at(0.3)]).count == 1)
        #expect(follow(list, [at(0.3), at(0.72, 0.5, 0.08)]).allSatisfy { $0.missing == 0 })
        // Somebody new in the place of the lost one takes over from it.
        #expect(follow(list, [at(0.3), at(0.7, 0.5, 0.2)]).count == 2)
        // The largest is the first, and doesn't take turns with one that is about as large.
        #expect(follow([at(0.3, 0.5, 0.1), at(0.7, 0.5, 0.1)], [at(0.3, 0.5, 0.1), at(0.7, 0.5, 0.11)])[0].x < 0.5)
        #expect(follow([at(0.3, 0.5, 0.1), at(0.7, 0.5, 0.16)], [at(0.3, 0.5, 0.1), at(0.7, 0.5, 0.16)])[0].x > 0.5)
    }

    /// Where the joints of a body say its face is.
    @Test func facesOfBodies() throws {
        typealias Joint = VNHumanBodyPoseObservation.JointName
        func head(_ p: [Joint: Vec2]) -> (middle: Vec2, size: Double, tilt: Double?)? { FaceFinder.head { p[$0] } }
        let front: [Joint: Vec2] = [.nose: Vec2(500, 220), .leftEye: Vec2(520, 200), .rightEye: Vec2(480, 200), .leftEar: Vec2(545, 205), .rightEar: Vec2(455, 205), .neck: Vec2(500, 320)]
        let a = try #require(head(front))
        #expect(abs(a.middle.x - 500) < 1 && a.middle.y > 205 && a.middle.y < 225 && a.size > 90 && a.size < 110 && a.tilt == 0)
        // A neck or an ear that belongs to somebody else changes nothing.
        let b = try #require(head(front.merging([.neck: Vec2(1500, 700), .leftEar: Vec2(1300, 200)]) { $1 }))
        #expect(abs(b.middle.x - 490) < 12 && b.size < 110, "\(b)")
        // From the side one eye and one ear are enough, from behind there is no face.
        let c = try #require(head([.nose: Vec2(300, 200), .rightEye: Vec2(310, 185), .rightEar: Vec2(350, 190)]))
        #expect(c.size > 80 && c.size < 100 && c.tilt == nil && c.middle.x > 300 && c.middle.x < 335)
        #expect(head([.leftEar: Vec2(545, 205), .rightEar: Vec2(455, 205), .neck: Vec2(500, 320)]) == nil)
        // Tilted to the right: the left eye, which is on the right in the picture, is lower.
        #expect(try #require(head([.leftEye: Vec2(520, 220), .rightEye: Vec2(480, 180)])?.tilt) > 0.7)
    }

    /// Somebody (of the system's emoji, which Vision takes for a person), or nobody. `leaves`: fine detail behind, that far to the side.
    private static func scene(at x: Double?, leaves: Int? = nil) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 960, 540, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &made)
        let b = try #require(made)
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let c = try #require(CGContext(data: CVPixelBufferGetBaseAddress(b), width: 960, height: 540, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.itur_709)!,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        c.setFillColor(CGColor(red: 0.45, green: 0.6, blue: 0.5, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 960, height: 540))
        if let leaves {
            for i in 0..<140 { for j in 0..<68 where (i &* 7919 ^ j &* 104_729) &* 2_654_435_761 >> 16 & 1 == 0 {
                c.setFillColor(CGColor(red: 0.2, green: 0.25, blue: 0.2, alpha: 1))
                c.fill(CGRect(x: i * 8 - leaves, y: j * 8, width: 8, height: 8))
            } }
        }
        if let x {
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            ("\u{1F469}\u{1F3FD}" as NSString).draw(at: NSPoint(x: x, y: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 330)])
            NSGraphicsContext.current = nil
        }
        return b
    }
    private static func frame(_ n: Int, at x: Double?, leaves: Int? = nil) throws -> SourceFrame {
        let b = try scene(at: x, leaves: leaves), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 960, height: 540, mipmapped: false)
        d.storageMode = .shared
        let t = try #require(GPU.shared.device.makeTexture(descriptor: d))
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        t.replace(region: MTLRegionMake2D(0, 0, 960, 540), mipmapLevel: 0, withBytes: try #require(CVPixelBufferGetBaseAddress(b)), bytesPerRow: CVPixelBufferGetBytesPerRow(b))
        var f = SourceFrame(planes: .rgba(t), width: 960, height: 540, identity: 7000 + n)
        f.place = (1, n)
        return f
    }

    /// Vision doesn't always work. Nobody it didn't look for counts as not there: a face would stay visible, in a photo for good.
    @Test func whatVisionMissesIsLookedForAgain() throws {
        let finder = FaceFinder(), points = [UInt8](repeating: 90, count: 64)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 960, 540, kCVPixelFormatType_14Bayer_BGGR, nil, &made)
        let odd = try #require(made), there = try Self.scene(at: 300)
        var photo = try Self.frame(400, at: 300)
        photo.place = nil
        #expect(throws: (any Error).self) { try finder.faces(of: photo) { (odd, points) } }
        #expect(try finder.faces(of: photo) { (there, points) }.count == 1)
        // In a film they are where they were, for as long as it takes.
        #expect(try finder.faces(of: Self.frame(0, at: 300)) { (there, points) }.count == 1)
        for n in 1...40 { #expect(try finder.faces(of: Self.frame(n, at: 300)) { (odd, points) }.count == 1, "\(n)") }
        #expect(try finder.faces(of: Self.frame(20, at: nil)) { (there, points) }.count == 1)
    }

    /// A camera that shakes in front of leaves still shows the same shot: who isn't found for a moment stays hidden there, too.
    @Test func shakesInFrontOfLeaves() throws {
        let finder = SubjectFinder(), device = GPU.shared.device
        for n in 0..<8 {
            let there = n != 3 && n != 6
            #expect(try finder.faces(of: Self.frame(n, at: there ? 300 : nil, leaves: n * 5), device: device).count == 1, "\(n)")
        }
        // A cut isn't taken for that.
        #expect(try finder.faces(of: Self.frame(8, at: nil), device: device).isEmpty)
    }

    /// The whole way: somebody walks through a film.
    @Test func somebodyWalksThrough() throws {
        let finder = SubjectFinder(), device = GPU.shared.device
        let first = try #require(try finder.faces(of: Self.frame(0, at: 300), device: device).first)
        #expect(first.x > 0.42 && first.x < 0.58 && first.y > 0.45 && first.y < 0.75 && first.across > 0.08, "\(first)")
        for n in 1...5 {
            let f = try #require(try finder.faces(of: Self.frame(n, at: 300 + Double(n) * 20), device: device).first)
            #expect(abs(f.x - first.x - Double(n) * 20 / 960) < 0.02, "\(n): \(f)")
        }
        // Hidden for a moment they are where they were; a jump in the film shows what is there.
        #expect(try finder.faces(of: Self.frame(6, at: nil), device: device).count == 1)
        #expect(try finder.faces(of: Self.frame(300, at: nil), device: device).isEmpty)
        // A photo has nothing before it.
        var photo = try Self.frame(301, at: nil)
        photo.place = nil
        #expect(try finder.faces(of: photo, device: device).isEmpty)
    }
}
