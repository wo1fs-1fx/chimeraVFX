import AppKit
import Foundation
import Observation
import VFXCore
import VFXRender

/// The playhead, and playing. Sound keeps the time; the picture follows it.
@MainActor @Observable
final class Player {
    enum Quality: String, CaseIterable {
        case auto, full, half, quarter
        var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored let screen: Screen
    @ObservationIgnored let sound: SoundPlayer
    @ObservationIgnored let media: MediaPool

    private(set) var playing = false
    /// 1 forward, 2 twice as fast, -1 backwards.
    private(set) var speed = 1.0
    var loop = Saved.bool("loop", false) { didSet { Saved.set("loop", loop); if playing { play(speed) } } }
    var quality = Quality(rawValue: Saved.text("quality", "auto")) ?? .auto { didSet { Saved.set("quality", quality.rawValue); refresh() } }
    var volume = Saved.number("volume", 1) { didSet { Saved.set("volume", volume); sound.volume = Float(volume) } }

    /// The playhead, in seconds of the composition on the timeline. Changes with every refresh of the display while playing.
    private(set) var time = 0.0
    /// The playhead for panels that show values: while playing it moves ten times a second only.
    private(set) var calm = 0.0
    /// Pixels per composition pixel that the viewer needs to look sharp. Set by the viewer.
    @ObservationIgnored var density = 1.0 { didSet { if abs(density - oldValue) > 1e-4 { refresh() } } }
    @ObservationIgnored private var scrubbing = false
    @ObservationIgnored private let gate = Gate()

    /// Lets only one update wait for the main thread at a time.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var closed = false
        func enter() -> Bool { lock.lock(); defer { lock.unlock() }; if closed { return false }; closed = true; return true }
        func leave() { lock.lock(); closed = false; lock.unlock() }
    }

    init(media: MediaPool, mixer: Mixer, subjects: SubjectFinder) {
        self.media = media
        screen = Screen(engine: RenderEngine(media: media, sound: mixer, subjects: subjects))
        sound = SoundPlayer(mixer: mixer)
        sound.volume = Float(volume)
        screen.onProblems = { [weak self] p in if self?.model?.problems != p { self?.model?.problems = p } }
        screen.onEnd = { [weak self] in self?.reachedEnd() }
        let gate = gate
        screen.onTick = { [weak self] t in
            guard gate.enter() else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { gate.leave(); self?.moved(to: t) } }
        }
    }

    private var comp: Comp { model?.comp ?? AppModel.nothing }
    var duration: Double { comp.duration }

    private func moved(to t: Double) {
        guard playing else { return }
        time = t
        if abs(t - calm) > 0.1 * max(1, abs(speed)) || t < calm { calm = t }
    }

    // MARK: Moving the playhead

    /// Goes to a time (the nearest frame). While `scrubbing`, speed matters more than quality.
    func seek(_ t: Double, scrubbing s: Bool = false) {
        let c = comp, to = c.snapToFrame(t.clamped(0, max(0, c.duration)))
        scrubbing = s
        media.scrubbing = s
        time = to
        calm = to
        if playing { play(speed) } else { refresh() }
    }

    func step(_ frames: Int) {
        pause()
        let r = comp.rate
        seek(r.time(ofFrame: r.nearestFrame(time) + frames))
    }

    /// The next or previous cut, marker or keyframe-free edit point.
    func jump(_ direction: Int) {
        let c = comp, e = c.frame * 0.5
        let all = Set(c.clips.flatMap { [$0.start, $0.end] } + c.markers.map(\.t) + [0, c.duration]).sorted()
        if let t = direction > 0 ? all.first(where: { $0 > time + e }) : all.last(where: { $0 < time - e }) { seek(t) }
    }

    // MARK: Playing

    func toggle() { if playing { pause() } else { play() } }

    /// What is played: the marked range when looping, else everything.
    private var range: ClosedRange<Double> {
        let c = comp, d = max(c.frame, c.duration)
        guard loop, let a = c.rangeIn ?? c.rangeOut.map({ _ in 0 }) else { return 0...d }
        let b = min(d, c.rangeOut ?? d)
        return b - a > c.frame ? a...b : 0...d
    }

    func play(_ s: Double = 1) {
        guard let p = model?.project, comp.duration > 0 else { return }
        let c = comp, r = range
        speed = s
        if s > 0, time >= r.upperBound - c.frame * 0.5 || time < r.lowerBound { time = r.lowerBound }
        if s < 0, time <= r.lowerBound + c.frame * 0.5 { time = r.upperBound }
        playing = true
        scrubbing = false
        media.scrubbing = false
        let from = time, host = CACurrentMediaTime(), sound = sound, wraps = loop, len = r.upperBound - r.lowerBound
        sound.play(p, comp: c.id, from: from, rate: s, loop: loop ? r : nil)
        let clock: @Sendable () -> Double = {
            if let t = sound.time { return t }
            var t = from + (CACurrentMediaTime() - host) * s
            if wraps, len > 0 {
                t = r.lowerBound + (t - r.lowerBound).truncatingRemainder(dividingBy: len)
                if t < r.lowerBound { t += len }
            }
            return min(max(t, r.lowerBound), r.upperBound)
        }
        screen.play(.init(project: p, comp: c.id, revision: model?.revision ?? 0, rate: c.rate, speed: s, range: r, loop: loop, scale: scale, adapts: quality == .auto, clock: clock))
    }

    func pause() {
        guard playing else { return }
        playing = false
        screen.stop()
        sound.stop()
        let c = comp
        time = c.snapToFrame(time.clamped(0, c.duration))
        calm = time
        refresh()
    }

    private func reachedEnd() {
        guard playing else { return }
        time = speed > 0 ? range.upperBound : range.lowerBound
        pause()
    }

    /// J and L: each press goes faster in that direction; the other one slows down first.
    func shuttle(_ direction: Int) {
        let steps = [1.0, 2, 4, 8]
        guard playing, speed.sign == (direction > 0 ? .plus : .minus) else { play(Double(direction)); return }
        play((steps.first { $0 > abs(speed) } ?? 8) * Double(direction))
    }

    // MARK: Drawing

    /// Pixels per composition pixel, by the quality setting.
    private var scale: Double {
        switch quality {
        case .auto: return min(1, max(0.05, density))
        case .full: return 1
        case .half: return 0.5
        case .quarter: return 0.25
        }
    }

    /// The composition changed, or the way it is shown: draws again.
    func refresh() {
        guard let m = model, let p = m.project else { return }
        let c = comp, rev = m.revision
        if playing {
            sound.update(p)
            let r = range
            screen.change { $0.project = p; $0.comp = c.id; $0.revision = rev; $0.rate = c.rate; $0.range = r; $0.scale = scale; $0.adapts = quality == .auto }
            return
        }
        // At the very end the last frame shows, not the nothing after it.
        let t = c.duration > 0 && time >= c.duration - c.frame * 0.5 ? max(0, c.duration - c.frame) : time
        screen.show(.init(project: p, comp: c.id, revision: rev, time: t, scale: scale, draft: scrubbing))
    }
}
