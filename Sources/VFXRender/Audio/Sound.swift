import Foundation
import VFXCore

/// Mixes the sound of a composition: volumes, fades, speed, effects, lanes, nested compositions, transitions.
public final class Mixer: SoundSource, SoundMixing, @unchecked Sendable {
    /// Samples per second everywhere in the app.
    public static let rate = 48_000.0
    public init() {}

    /// `count` pairs of left and right samples from `start` seconds on.
    public func mix(_ project: Project, comp: ID, from start: Double, count: Int) -> [Float] { [Float](repeating: 0, count: count * 2) }

    public func loudness(_ project: Project, comp: ID, at t: Double) -> Double { 0 }
    public func spectrum(_ project: Project, comp: ID, at t: Double) -> (bands: [Float], wave: [Float]) { ([], []) }
}

/// Plays a composition's sound and keeps the time while doing so.
public final class SoundPlayer: @unchecked Sendable {
    public init(mixer: Mixer = Mixer()) {}

    /// Starts at `t`. `loop` repeats that part. `rate` 2 is double speed (the pitch stays).
    public func play(_ project: Project, comp: ID, from t: Double, rate: Double = 1, loop: ClosedRange<Double>? = nil) {}
    public func stop() {}
    /// Goes on with an edited project, without a gap.
    public func update(_ project: Project) {}

    public private(set) var isPlaying = false
    /// The moment that is coming out of the speakers now.
    public var time: Double? { nil }
    /// Peak levels of the last moment, 0…1 and above when it clips.
    public var levels: (left: Float, right: Float) { (0, 0) }
    public var volume: Float = 1
}

/// The outline of a sound file.
public struct Waveform: Sendable {
    /// Values per second.
    public static let rate = 200.0
    /// The loudest sample in each step, 0…1.
    public var peaks: [Float]
    /// The average level in each step.
    public var levels: [Float]
    public init(peaks: [Float], levels: [Float]) { self.peaks = peaks; self.levels = levels }
}

public final class Waveforms: @unchecked Sendable {
    public static let shared = Waveforms()
    public func cached(_ item: MediaItem, project: ID) -> Waveform? { nil }
    /// Works it out in the background. `done` runs on the main thread.
    public func request(_ item: MediaItem, project: ID, done: @escaping @MainActor @Sendable () -> Void) {}
    /// Works it out now.
    public func load(_ item: MediaItem, project: ID) throws -> Waveform { throw CommandError("Waveforms are not built yet.") }
}
