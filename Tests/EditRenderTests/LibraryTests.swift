import EditCore
import EditEffects
@testable import EditRender
import Foundation
import Metal
import Testing

/// Mistakes in every effect that ships, and transitions that don't begin and end with one picture alone. Compiling a few hundred shaders takes a
/// while, so there are parts of it, each a suite of its own: scripts/test.sh runs them side by side.
enum LibraryChecks {
    static func inOrder(_ part: Int, of parts: Int = 4) {
        EffectLibrary.install()
        for (i, d) in EffectLibrary.all.enumerated() where i % parts == part {
            let problems = Lab.problems(d)
            #expect(problems.isEmpty, "\(d.id): \(problems)")
        }
    }

    static func cleanEnds(_ part: Int, of parts: Int = 2) throws {
        EffectLibrary.install()
        let preview = EffectPreview(), all = EffectLibrary.all.filter { $0.kind == .transition }.enumerated().filter { $0.offset % parts == part }.map(\.element)
        guard let fade = EffectRegistry.shared["crossfade"] else { Issue.record("no crossfade"); return }
        func bytes(_ d: EffectDef, _ progress: Double, _ values: [String: Value] = [:]) throws -> [UInt8] {
            let i = try preview.image(d, values: values, width: 192, height: 108, at: 2, progress: progress)
            return [UInt8](try #require(i.dataProvider?.data) as Data)
        }
        // At its ends a crossfade is one picture alone.
        let ends = [(0.0, try bytes(fade, 0)), (1.0, try bytes(fade, 1))]
        for d in all { for v in [[:]] + d.presets.map(\.values) { for (at, clean) in ends {
            let far = zip(try bytes(d, at, v), clean).map { abs(Int($0) - Int($1)) }.max() ?? 0
            #expect(far <= 3, "\(d.id) \(v) is not clean at \(at): off by \(far)")
        } } }
    }
}

@Suite struct EffectsInOrder1Tests { @Test func inOrder() { LibraryChecks.inOrder(0) } }
@Suite struct EffectsInOrder2Tests { @Test func inOrder() { LibraryChecks.inOrder(1) } }
@Suite struct EffectsInOrder3Tests { @Test func inOrder() { LibraryChecks.inOrder(2) } }
@Suite struct EffectsInOrder4Tests { @Test func inOrder() { LibraryChecks.inOrder(3) } }
@Suite struct TransitionEnds1Tests { @Test func beginAndEndClean() throws { try LibraryChecks.cleanEnds(0) } }
@Suite struct TransitionEnds2Tests { @Test func beginAndEndClean() throws { try LibraryChecks.cleanEnds(1) } }

@Suite struct LibraryTests {
    init() { EffectLibrary.install() }

    @Test func nothingTwice() {
        let all = EffectLibrary.all
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(Set(all.map(\.name)).count == all.count)
    }

    /// What an effect calls still is drawn once and kept: it has to look the same at any time.
    @Test func whatClaimsToStandStillDoes() throws {
        let preview = EffectPreview(), scene = try preview.image(EffectLibrary.sample, width: 320, height: 180, at: 1), photo = EffectPreview(picture: scene)
        var checked = 0
        for d in EffectLibrary.all { guard let still = d.still else { continue }
            for v in [[:]] + d.presets.map(\.values) where still(d.values(v)) {
                func bytes(_ t: Double) throws -> [UInt8] { [UInt8](try #require(try photo.image(d, values: v, width: 320, height: 180, at: t).dataProvider?.data) as Data) }
                let far = zip(try bytes(1), try bytes(2.37)).map { abs(Int($0) - Int($1)) }.max() ?? 0
                #expect(far <= 1, "\(d.id) \(v) moves: off by \(far)")
                checked += 1
            }
        }
        #expect(checked > 30)
    }

    /// Effects that work on a person take the one in a picture of someone's own, and say when there is nobody in it.
    @Test func ownPicturesHaveSubjects() throws {
        /// Finds what it is told to: whatever is in the left half, or nobody.
        final class Finder: SubjectSource, @unchecked Sendable {
            let someone: Bool
            init(_ s: Bool) { someone = s }
            func subject(of f: SourceFrame, device: MTLDevice) -> MTLTexture? {
                guard someone, let t = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .r8Unorm, width: 64, height: 36, mipmapped: false)) else { return nil }
                t.replace(region: MTLRegionMake2D(0, 0, 64, 36), mipmapLevel: 0, withBytes: (0..<64 * 36).map { UInt8($0 % 64 < 32 ? 255 : 0) }, bytesPerRow: 64)
                return t
            }
        }
        let scene = try EffectPreview().image(EffectLibrary.sample, width: 320, height: 180, at: 1)
        func own(_ someone: Bool) -> EffectPreview { EffectPreview(engine: RenderEngine(subjects: Finder(someone)), picture: scene) }
        let with = own(true), without = own(false)
        for id in ["cutout", "sticker", "dropShadow", "greenScreen"] {
            guard let d = EffectRegistry.shared[id] else { Issue.record("no \(id)"); continue }
            #expect(with.suits(d) && !without.suits(d), "\(id)")
        }
        guard let cutout = EffectRegistry.shared["cutout"], let blur = EffectRegistry.shared["gaussianBlur"] else { return }
        #expect(without.suits(blur))
        let i = try with.image(cutout, width: 320, height: 180, at: 1), bytes = [UInt8](try #require(i.dataProvider?.data) as Data)
        let before = [UInt8](try #require(scene.dataProvider?.data) as Data)
        // The left stays, on the right are the squares that stand for nothing.
        func change(_ x: Range<Int>) -> Int { (60..<120).reduce(0) { n, y in n + x.reduce(0) { let k = (y * 320 + $1) * 4; return $0 + abs(Int(bytes[k]) - Int(before[k])) } } / (60 * x.count) }
        #expect(change(20..<140) < 4)
        #expect(change(180..<300) > 20)
    }
}
