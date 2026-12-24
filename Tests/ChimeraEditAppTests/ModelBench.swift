import AppKit
import AVFoundation
@testable import ChimeraEditApp
import EditAgent
import EditCore
import EditEffects
import Foundation
import Testing

/// The app's model for tests: without windows, with a home folder of the run's own.
@MainActor
enum ModelBench {
    /// One home for the whole run, set before anything asks where home is, and taken away at the end.
    nonisolated static let home: URL = {
        let u = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("chimeraedit-model-tests-\(getpid())", isDirectory: true)
        // (A run that was stopped took nothing away, and its number comes again some day.)
        try? FileManager.default.removeItem(at: u)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        setenv("CHIMERAEDIT_HOME", u.path, 1)
        EffectLibrary.install()
        atexit {
            try? FileManager.default.removeItem(at: ModelBench.home)
            NSPasteboard(name: .init("chimeraedit.driver.clipboard.\(getpid())")).releaseGlobally()
        }
        return u
    }()

    /// A model with a project open that is on disk already.
    static func open(_ name: String = "Test", fps: Double = 30, _ change: (inout Project) -> Void = { _ in }) throws -> AppModel {
        _ = home
        let m = AppModel()
        m.open(try saved(name, fps: fps, m.store, change))
        return m
    }

    /// Another project on disk.
    static func saved(_ name: String, fps: Double = 30, _ store: ProjectStore = ProjectStore(), _ change: (inout Project) -> Void = { _ in }) throws -> Project {
        _ = home
        var p = Project(id: store.freeID(name), name: name, width: 1280, height: 720, fps: fps)
        change(&p)
        try store.save(p)
        return p
    }

    /// What the file of a project says now.
    static func file(_ id: ID) throws -> Project { try ProjectStore().load(id) }

    /// Waits for something that happens later. The Mac may be busy, so the limit is generous.
    @discardableResult
    static func until(_ limit: Double = 20, _ met: () -> Bool) async -> Bool {
        let end = Date() + limit
        while !met() { if Date() > end { return false }; try? await Task.sleep(nanoseconds: 4_000_000) }
        return true
    }

    /// Small pictures as files, each in a color of its own.
    static func picture(_ name: String = "Picture") throws -> URL {
        let folder = home.appendingPathComponent("Files/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let u = folder.appendingPathComponent("\(name).png")
        try png().write(to: u)
        return u
    }
    static func png(_ width: Int = 40, _ height: Int = 30) throws -> Data {
        let b = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<height { for x in 0..<width { b.setColor(NSColor(red: CGFloat(x) / CGFloat(width), green: CGFloat(y) / CGFloat(height), blue: 0.5, alpha: 1), atX: x, y: y) } }
        return try #require(b.representation(using: .png, properties: [:]))
    }

    /// A sound as a file, worked out from the time.
    static func sound(_ name: String, _ seconds: Double, _ f: (Double) -> Double) throws -> URL {
        let folder = home.appendingPathComponent("Files/\(UUID().uuidString)", isDirectory: true), u = folder.appendingPathComponent("\(name).caf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)), n = Int(seconds * 48_000)
        let b = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))), x = try #require(b.floatChannelData?[0])
        b.frameLength = AVAudioFrameCount(n)
        for i in 0..<n { x[i] = Float(f(Double(i) / 48_000)) }
        try AVAudioFile(forWriting: u, settings: format.settings).write(from: b)
        return u
    }

    /// The first effect of the library that anything can have.
    static var effect: String { EffectRegistry.shared.all.first { $0.kind == .filter }!.id }
}

extension Clip {
    /// A plain clip for tests.
    static func plain(_ id: ID, _ a: Double, _ z: Double, _ kind: ClipKind = .solid, lane: Int = 0, _ more: (inout Clip) -> Void = { _ in }) -> Clip {
        var k = Clip(id: id, kind: kind, name: id.uppercased(), lane: lane, start: a, duration: z - a)
        more(&k)
        return k
    }
}

/// Numbers that look random and are the same every time.
struct Chance {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func roll(_ n: Int) -> Int {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Int(state >> 1) % max(1, n)
    }
    mutating func roll(_ a: Double, _ b: Double) -> Double { a + (b - a) * Double(roll(1_000_003)) / 1_000_002 }
    mutating func one<T>(of list: [T]) -> T? { list.isEmpty ? nil : list[roll(list.count)] }
    mutating func chance(_ share: Double) -> Bool { roll(0, 1) < share }
}
