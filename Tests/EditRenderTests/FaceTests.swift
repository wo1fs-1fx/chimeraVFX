import AppKit
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Metal
import Testing
import Vision

/// Faces are found, stayed on and hidden.
@Suite(.serialized) struct FaceTests {
    init() { EffectLibrary.install() }

    /// Knows where the faces are.
    private final class Finder: SubjectSource, @unchecked Sendable {
        var list: [FacePlace] = [], fails = false
        func subject(of frame: SourceFrame, device: MTLDevice) -> MTLTexture? { nil }
        func faces(of frame: SourceFrame, film: FilmPictures?, quick: Bool, device: MTLDevice) throws -> (list: [FacePlace], isSure: Bool) { if fails { throw CommandError("Not now.") }; return (list, true) }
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

    /// A film in which something with a pattern stands at `x(n)` before a plain wall, or nothing. `found` is what Vision would say.
    private static func tracks(_ count: Int = 60, x: (Int) -> Double, y: Double = 0.5, wall: (Int) -> UInt8 = { _ in 90 }, found: (Int) -> [FacePlace]) -> FaceTracks {
        let t = FaceTracks(.init(film: 1, number: 0, count: count, rate: 30), aspect: 16.0 / 9), w = 480, h = 270
        for n in 0..<count {
            var gray = [UInt8](repeating: wall(n), count: w * h)
            let left = Int((x(n) * Double(w)).rounded()) - 30, top = Int(y * Double(h)) - 40
            for j in 0..<80 { for i in 0..<60 where (0..<w).contains(left + i) && (0..<h).contains(top + j) { gray[(top + j) * w + left + i] = UInt8(100 + (i / 6 * 37 + j / 8 * 61 + i * j / 40) % 120) } }
            t.sights[n] = .init(faces: found(n), small: SmallPicture(width: w, height: h, gray: gray, points: [UInt8](repeating: wall(n), count: 300)))
        }
        return t
    }
    private static func at(_ x: Double, _ y: Double = 0.5, _ size: Double = 0.06) -> FacePlace { FacePlace(x: x, y: y, across: size, down: size * 2.2) }

    /// Who trembles is held still, and who moves is followed at once.
    @Test func calmAndQuick() {
        let calm = Self.tracks(x: { _ in 0.5 }) { [Self.at(0.5 + ($0 % 2 == 0 ? 0.002 : -0.002), 0.5, $0 % 3 == 0 ? 0.054 : 0.06)] }
        for n in 10..<50 {
            let f = calm.faces(n), g = calm.faces(n + 1)
            #expect(f.count == 1 && abs(f[0].x - g[0].x) < 0.0012 && abs(f[0].across - g[0].across) < 0.001, "\(n): \(f) \(g)")
        }
        // To the right, and then all at once to the left.
        func way(_ n: Int) -> Double { n < 30 ? 0.2 + Double(n) * 0.015 : 0.65 - Double(n - 30) * 0.015 }
        let quick = Self.tracks(x: way) { [Self.at(way($0))] }
        for n in 0..<60 { #expect(quick.faces(n).count == 1 && abs(quick.faces(n)[0].x - way(n)) < 0.012, "\(n): \(quick.faces(n))") }
        // Two who pass each other stay two.
        let two = Self.tracks(x: { _ in 0.9 }) { [Self.at(0.2 + Double($0) * 0.01), Self.at(0.8 - Double($0) * 0.01, 0.52)] }
        for n in 0..<60 { #expect(two.faces(n).count == 2, "\(n)") }
        // The largest is the first, and two that are about as large don't take turns.
        let pair = Self.tracks(x: { _ in 0.9 }) { [Self.at(0.3, 0.5, 0.06), Self.at(0.7, 0.5, 0.06 + 0.0015 * sin(Double($0) / 5))] }
        for n in 0..<60 { #expect(pair.faces(n)[0].x < 0.5, "\(n)") }
        #expect(Self.tracks(x: { _ in 0.9 }) { _ in [Self.at(0.3, 0.5, 0.06), Self.at(0.7, 0.5, 0.08)] }.faces(20)[0].x > 0.5)
    }

    /// Who isn't found in between is where the picture shows them, before they are found and after it, but not for long and not in another shot.
    @Test func lostFaces() {
        func way(_ n: Int) -> Double { 0.3 + 0.12 * sin(Double(n) / 9) }
        let film = Self.tracks(x: way) { [20, 21, 22, 40].contains($0) ? [Self.at(way($0))] : [] }
        for n in 0..<60 {
            let f = film.faces(n)
            #expect(f.count == 1 && abs(f[0].x - way(n)) < 0.01, "\(n): \(f), \(way(n))")
        }
        // Gone from the picture: some frames more, to be safe, then nothing.
        let gone = Self.tracks(x: { $0 < 30 ? 0.5 : -1 }) { $0 < 30 ? [Self.at(0.5)] : [] }
        #expect(gone.faces(33).count == 1 && gone.faces(40).isEmpty && gone.faces(59).isEmpty)
        // Out at the side, it goes on out.
        func out(_ n: Int) -> Double { 0.85 + Double(n) * 0.01 }
        let side = Self.tracks(x: out) { $0 < 8 ? [Self.at(out($0))] : [] }
        #expect(side.faces(14).count == 1 && side.faces(14)[0].x > 0.98 && side.faces(28).isEmpty, "\(side.faces(14)) \(side.faces(28))")
        // Another shot begins with the 30th, and a flash is none.
        let cut = Self.tracks(x: { _ in 0.5 }, wall: { $0 < 30 ? 90 : 200 }) { $0 < 28 ? [Self.at(0.5)] : [] }
        #expect(cut.faces(29).count == 1 && cut.faces(30).isEmpty)
        let flash = Self.tracks(x: { _ in 0.5 }, wall: { $0 == 30 ? 250 : 90 }) { $0 < 28 ? [Self.at(0.5)] : [] }
        #expect(flash.faces(30).count == 1 && flash.faces(33).count == 1)
        // At the edge only a part of it is seen: it doesn't get smaller there.
        func edge(_ n: Int) -> Double { max(0.03, 0.2 - Double(n) * 0.01) }
        let part = Self.tracks(x: edge) { [Self.at(edge($0), 0.5, edge($0) < 0.06 ? 0.035 : 0.06)] }
        #expect(part.faces(20).count == 1 && part.faces(20)[0].across > 0.055, "\(part.faces(20))")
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
    /// Frame `n` of a film of 70, or a photo.
    private static func frame(_ n: Int, at x: Double?, leaves: Int? = nil, isPhoto: Bool = false) throws -> SourceFrame {
        let b = try scene(at: x, leaves: leaves), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 960, height: 540, mipmapped: false)
        d.storageMode = .shared
        let t = try #require(GPU.shared.device.makeTexture(descriptor: d))
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        t.replace(region: MTLRegionMake2D(0, 0, 960, 540), mipmapLevel: 0, withBytes: try #require(CVPixelBufferGetBaseAddress(b)), bytesPerRow: CVPixelBufferGetBytesPerRow(b))
        var f = SourceFrame(planes: .rgba(t), width: 960, height: 540, identity: 7000 + n)
        if !isPhoto { f.place = .init(film: 1, number: n, count: 70, rate: 30) }
        return f
    }

    /// Vision doesn't always work. Nobody it didn't look for counts as not there: a face would stay visible, in a photo for good.
    @Test func whatVisionMissesIsLookedForAgain() throws {
        final class Eyes: @unchecked Sendable { var isOpen = false, pixels: [CVPixelBuffer] = [] }
        let finder = FaceFinder(), eyes = Eyes(), small = SmallPicture(width: 480, height: 270, gray: [UInt8](repeating: 90, count: 480 * 270), points: [UInt8](repeating: 90, count: 300))
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 960, 540, kCVPixelFormatType_14Bayer_BGGR, nil, &made)
        eyes.pixels = [try #require(made), try Self.scene(at: 300)]
        let photo = try Self.frame(400, at: 300, isPhoto: true)
        func inPhoto() throws -> (list: [FacePlace], isSure: Bool) { try finder.faces(of: photo, film: nil, quick: false) { _ in (eyes.pixels[eyes.isOpen ? 1 : 0], small) } }
        #expect(throws: (any Error).self) { try inPhoto() }
        eyes.isOpen = true
        #expect(try inPhoto().list.count == 1)
        // In a film they are where they were, for as long as it takes, and that isn't taken for certain.
        let frames = try (0..<70).map { try Self.frame($0, at: nil) }
        func inFilm(_ n: Int) throws -> (list: [FacePlace], isSure: Bool) { try finder.faces(of: frames[n], film: { frames[$0] }, quick: false) { f in (eyes.pixels[eyes.isOpen || f.place!.number < 3 ? 1 : 0], small) } }
        eyes.isOpen = false
        for n in [0, 2, 3, 20, 69] { #expect(try inFilm(n).list.count == 1 && !inFilm(n).isSure, "\(n)") }
        eyes.isOpen = true
        #expect(try inFilm(69).isSure && inFilm(20).list.count == 1)
        // When nobody was seen before either, it is said.
        eyes.isOpen = false
        #expect(throws: (any Error).self) { try FaceFinder().faces(of: frames[9], film: { frames[$0] }, quick: true) { _ in (eyes.pixels[0], small) } }
    }

    /// Several clips can show the same film, each at another place in it. What one of them needs next isn't thrown away for the others: no frame is looked at twice.
    @Test func severalPlacesInOneFilm() throws {
        final class Looks: @unchecked Sendable {
            let pixels: CVPixelBuffer, lock = NSLock()
            var times: [Int: Int] = [:]
            init(_ b: CVPixelBuffer) { pixels = b }
        }
        let finder = FaceFinder(), looks = Looks(try Self.scene(at: nil)), small = SmallPicture(width: 48, height: 27, gray: [UInt8](repeating: 90, count: 48 * 27), points: [UInt8](repeating: 90, count: 300)), one = try Self.frame(0, at: nil)
        @Sendable func frame(_ n: Int) -> SourceFrame { var f = one; f.place = .init(film: 1, number: n, count: 900, rate: 30); return f }
        for n in 0..<4 { for start in [100, 300, 500, 700] {
            let r = try finder.faces(of: frame(start + n), film: { frame($0) }, quick: false) { f in
                looks.lock.withLock { looks.times[f.place!.number, default: 0] += 1 }
                return (looks.pixels, small)
            }
            #expect(r.isSure)
        } }
        let twice = looks.lock.withLock { looks.times.filter { $0.value > 1 }.count }
        #expect(twice == 0, "\(twice) frames were looked at again")
    }

    /// A camera that shakes in front of leaves still shows the same shot: who isn't found for a moment stays hidden there, too.
    @Test func shakesInFrontOfLeaves() throws {
        // (A cut comes with the 8th.)
        @Sendable func frame(_ n: Int) -> SourceFrame? { try? Self.frame(n, at: n == 3 || n == 6 || n > 7 ? nil : 300, leaves: n > 7 ? nil : n * 5) }
        let finder = SubjectFinder()
        for n in 0...8 { #expect(try finder.faces(of: try #require(frame(n)), film: frame, quick: false, device: GPU.shared.device).list.count == (n < 8 ? 1 : 0), "\(n)") }
    }

    /// The whole way: somebody walks through a film. Every frame has its faces in the same places, whichever comes first.
    @Test func somebodyWalksThrough() throws {
        /// Hidden in the 20th to the 22nd, gone from the 40th on.
        @Sendable func frame(_ n: Int) -> SourceFrame? { try? Self.frame(n, at: (20...22).contains(n) || n >= 40 ? nil : 100 + Double(n) * 12) }
        func look(_ order: [Int], quick: Bool = false) throws -> [Int: [FacePlace]] {
            let finder = SubjectFinder()
            return try Dictionary(uniqueKeysWithValues: order.map { n in
                let r = try finder.faces(of: try #require(frame(n)), film: frame, quick: quick, device: GPU.shared.device)
                #expect(r.isSure || quick)
                return (n, r.list)
            })
        }
        let all = try look([2, 10, 19, 21, 24, 41, 69]), first = try #require(all[2]?.first)
        #expect(first.x > 0.23 && first.x < 0.39 && first.y > 0.45 && first.y < 0.75 && first.across > 0.08, "\(first)")
        for n in [10, 19, 21, 24] {
            #expect(all[n]?.count == 1 && abs(all[n]![0].x - first.x - Double(n - 2) * 12 / 960) < 0.02, "\(n): \(all[n] ?? [])")
        }
        #expect(all[41]?.count == 1 && all[69]?.isEmpty == true, "\(all)")
        #expect(try look([69, 41, 24, 21, 19, 10, 2]) == all)
        #expect(try look([24]) == [24: all[24]!])
        // While it plays nobody waits: a frame shows its own faces at least.
        #expect(try look([10], quick: true)[10]?.count == 1)
        // A photo has nothing before it.
        #expect(try SubjectFinder().faces(of: Self.frame(41, at: nil, isPhoto: true), film: nil, quick: false, device: GPU.shared.device).list.isEmpty)
    }
}
