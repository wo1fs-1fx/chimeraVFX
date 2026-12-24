import AppKit
import EditCore
import EditRender
import Foundation
import Observation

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

    private(set) var playing = false { didSet { if playing != oldValue { stayAwake(playing) } } }
    /// 1 forward, 2 twice as fast, -1 backwards.
    private(set) var speed = 1.0
    var loop = Saved.bool("loop", false) { didSet { Saved.set("loop", loop); if playing { play(speed) } } }
    var quality = Quality(rawValue: Saved.text("quality", "auto")) ?? .auto { didSet { Saved.set("quality", quality.rawValue); refresh() } }
    var volume = Saved.number("volume", 1) { didSet { Saved.set("volume", volume); sound.volume = loudness } }
    /// Test runs are silent. Everything else about their sound works: the meters, and keeping the time.
    private var loudness: Float { Saved.testing ? 0 : Float(volume) }

    /// The playhead, in seconds of the composition on the timeline. Changes with every refresh of the display while playing.
    private(set) var time = 0.0
    /// The playhead for panels that show values: while playing it moves ten times a second only.
    private(set) var calm = 0.0
    /// Pixels per composition pixel that the viewer needs to look sharp. Set by the viewer.
    @ObservationIgnored var density = 1.0 { didSet { if abs(density - oldValue) > 1e-4 { refresh() } } }
    /// Dragging the playhead, going frame by frame and skimming can be heard, to find a word or a beat.
    var hearsScrubbing = Saved.bool("hearsScrubbing", true) { didSet { Saved.set("hearsScrubbing", hearsScrubbing) } }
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
        sound.volume = loudness
        screen.onReport = { [weak self] problems, notes in
            guard let m = self?.model, self?.looking == nil else { return }
            if m.problems != problems { m.problems = problems }
            if m.notes != notes { m.notes = notes }
        }
        screen.onEnd = { [weak self] in self?.reachedEnd() }
        let gate = gate
        screen.onTick = { [weak self] t in
            guard gate.enter() else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { gate.leave(); self?.moved(to: t) } }
        }
        // While scrubbing a picture close by shows until the right one is decoded.
        let door = Gate()
        media.arrived = { [weak self] in
            guard door.enter() else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { door.leave(); if self?.playing == false { self?.refresh() } } }
        }
        // Nobody wants to hear it go on when the Mac is opened again somewhere else.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.pause() } }
    }

    /// The display stays on while something plays: nobody touches the mouse then.
    private func stayAwake(_ on: Bool) {
        if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
        if on { awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Playing “\(model?.project?.name ?? "")”") }
    }
    @ObservationIgnored private var awake: NSObjectProtocol?

    private var comp: Comp { model?.comp ?? AppModel.nothing }
    var duration: Double { comp.duration }
    /// As far as the playhead goes in an empty composition: a day.
    static let farthest = 86400.0

    /// A time that shows instead of the playhead's, for skimming over the timeline and for trimming (the frame at the edge being
    /// dragged). The playhead stays where it is.
    private(set) var peeking: Double?
    func peek(_ t: Double?, heard: Bool = false) {
        guard peeking != t, !playing else { return }
        lookBack()
        peeking = t.map { max(0, comp.snapToFrame($0)) }
        media.scrubbing = t != nil
        refresh()
        if heard, let t = peeking { hear(t) }
    }

    /// A file of the library that shows instead of the composition, while the pointer looks through it.
    private(set) var looking: ID?
    @ObservationIgnored private var sight: (file: MediaItem, time: Double)?
    func look(at m: MediaItem?, _ t: Double = 0) {
        guard !playing, m != nil || sight != nil else { return }
        sight = m.map { ($0, t) }
        if looking != m?.id { looking = m?.id }
        media.scrubbing = m != nil
        refresh()
    }
    /// Whoever moves the playhead or plays wants to see the composition again.
    private func lookBack() { if sight != nil { sight = nil; looking = nil } }

    /// The project with one more composition, in which only that file plays: as large as it goes in the frame that is on the timeline.
    private func screening(_ f: MediaItem, in p: Project) -> (project: Project, comp: Comp) {
        var p = p, c = Comp(id: "look", name: f.name, width: comp.width, height: comp.height, fps: f.fps > 0 ? f.fps : comp.fps), k = Clip(id: "look", kind: f.kind == .image ? .image : .video, duration: max(c.frame, f.duration))
        k.media = f.id
        c.clips = [k]
        p.comps.append(c)
        return (p, c)
    }

    private func moved(to t: Double) {
        guard playing else { return }
        let t = max(0, t)
        time = t
        if abs(t - calm) > 0.1 * max(1, abs(speed)) || t < calm { calm = t }
    }

    // MARK: Moving the playhead

    /// Goes to a time (the nearest frame). While `scrubbing`, speed matters more than quality.
    func seek(_ t: Double, scrubbing s: Bool = false) {
        // Past the last clip is allowed: that is where the next one may go.
        let c = comp, to = c.snapToFrame(t.clamped(0, max(c.duration, Player.farthest)))
        scrubbing = s
        peeking = nil
        model?.timeline.skim = nil
        lookBack()
        media.scrubbing = s
        time = to
        calm = to
        model?.cutIsNew = false
        // A cut that is moved by frames while it is played goes on being the middle.
        if let a = around { around = abs(to - a) < Player.about ? to : nil }
        if playing { play(speed) } else { refresh(); if s { hear(to) } }
    }

    /// A very short piece of the sound at a time.
    private func hear(_ t: Double) {
        if hearsScrubbing, let p = model?.project { sound.scrub(p, comp: comp.id, at: t) }
    }

    func step(_ frames: Int) {
        pause()
        let r = comp.rate
        seek(r.time(ofFrame: r.nearestFrame(here) + frames))
        hear(time)
    }
    /// Where going on starts: at the playhead, or where the pointer looks through the clips.
    private var here: Double { model?.timeline.skim ?? time }

    /// The next or previous cut: of the main lane and of the lanes with something selected, or of all when nothing is on the main lane.
    func jump(_ direction: Int) {
        let c = comp, on = Set(model?.clips.map(\.lane) ?? []).union([0]), some = c.clips.filter { on.contains($0.lane) }
        go(direction, to: (some.contains { $0.lane == 0 } ? some : c.clips).flatMap { [$0.start, $0.end] } + [0, c.duration])
    }
    /// The next or previous marker or beat.
    func jumpMarker(_ direction: Int) { go(direction, to: comp.markers.map(\.t)) }

    private func go(_ direction: Int, to all: [Double]) {
        let e = comp.frame * 0.5
        if let t = direction > 0 ? all.filter({ $0 > here + e }).min() : all.filter({ $0 < here - e }).max() { seek(t) }
    }

    // MARK: Playing

    /// When it was stopped. The key that does it goes on to the next keyframe as well: not for somebody who only presses it twice.
    @ObservationIgnored private(set) var stopped = Date.distantPast

    /// Play or pause what the viewer shows: that can be a file of the library, and while the timeline is empty it is the selected one.
    func toggle() {
        let l = model?.library
        if playing { pause() } else if l?.plays ?? false { l?.play(nil) } else if comp.clips.isEmpty, let f = l?.pickedFiles.last { l?.play(f) } else { play() }
    }
    /// Something plays, on the timeline or from the library.
    var busy: Bool { playing || model?.library?.plays ?? false }

    /// The moment that is played around, until it stops.
    @ObservationIgnored private(set) var around: Double?
    private static let about = 2.0

    /// Plays two seconds before and after a moment and goes back to it, to see how a cut feels. While looping again and again.
    func play(around t: Double) {
        guard comp.duration > 0 else { return }
        pause()
        model?.timeline.skim = nil
        around = comp.snapToFrame(t)
        time = range.lowerBound
        play()
    }

    /// What is played: what is around a moment, the marked range when looping, else everything.
    private var range: ClosedRange<Double> {
        let c = comp, d = max(c.frame, c.duration)
        if let a = around.map({ min($0, d) }) { return max(0, a - Player.about)...min(d, a + Player.about) }
        guard loop, let a = c.rangeIn ?? c.rangeOut.map({ _ in 0 }) else { return 0...d }
        let b = min(d, c.rangeOut ?? d)
        return b - a > c.frame ? a...b : 0...d
    }

    func play(_ s: Double = 1) {
        guard let m = model, let (p, rev) = drawn(m), comp.duration > 0 else { return }
        let c = comp, r = range
        if !playing { time = here; m.timeline.skim = nil }
        speed = s
        if s > 0, time >= r.upperBound - c.frame * 0.5 || time < r.lowerBound { time = r.lowerBound }
        if s < 0, time <= r.lowerBound + c.frame * 0.5 { time = r.upperBound }
        playing = true
        scrubbing = false
        peeking = nil
        lookBack()
        media.scrubbing = false
        played = (c.id, r)
        let from = time, sound = sound
        sound.play(p, comp: c.id, from: from, rate: s, loop: loop ? r : nil)
        // (It has no time only when it doesn't play.)
        screen.play(.init(project: p, comp: c.id, revision: rev, rate: c.rate, speed: s, range: r, loop: loop, scale: scale, adapts: quality == .auto, clock: { sound.time ?? from }))
    }
    /// What the sound was started with: it stays with one composition, and repeats the same part of it.
    @ObservationIgnored private var played: (comp: ID, range: ClosedRange<Double>) = ("", 0...0)

    func pause() {
        guard playing else { return }
        playing = false
        around = nil
        stopped = .now
        screen.stop()
        sound.stop()
        time = comp.snapToFrame(max(0, time))
        calm = time
        refresh()
    }

    private func reachedEnd() {
        guard playing else { return }
        time = around ?? (speed > 0 ? range.upperBound : range.lowerBound)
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

    /// Something shown only in the viewer, without changing the project: an effect tried on the selected clip while the pointer is
    /// over its thumbnail. nil takes it away.
    func tryOut(_ change: ((inout Comp) -> Void)?) {
        guard change != nil || trial != nil else { return }
        trial = change
        trials += 1
        if trying != (change != nil) { trying = change != nil }
        refresh()
    }
    /// True while the viewer shows something that isn't in the project. Handles would stand where things are without it.
    private(set) var trying = false
    @ObservationIgnored private var trial: ((inout Comp) -> Void)?
    @ObservationIgnored private var trials = 0

    /// What is drawn: the project, without the effects that are being compared, with the one that is being tried.
    private func drawn(_ m: AppModel) -> (project: Project, revision: Int)? {
        guard var p = m.project else { return nil }
        let rev = (m.revision + trials) * 2
        if let trial { _ = p.edit(comp.id) { trial(&$0) } }
        let skip = m.viewer.bypass
        guard !skip.isEmpty else { return (p, rev) }
        _ = p.edit(comp.id) { c in
            for i in c.clips.indices {
                let all = skip.contains(c.clips[i].id)
                for j in c.clips[i].effects.indices where all || skip.contains(c.clips[i].effects[j].id) { c.clips[i].effects[j].enabled = false }
            }
        }
        return (p, rev + 1)
    }

    /// The composition changed, or the way it is shown: draws again.
    func refresh() {
        guard let m = model, let (p, rev) = drawn(m) else { return }
        let c = comp
        if playing {
            let r = range
            if c.id != played.comp || c.duration <= 0 { return pause() }
            // What repeats became longer, shorter or another part. (During a drag that can wait: it would stutter.)
            if loop, r != played.range, m.gesture == nil { return play(speed) }
            sound.update(p)
            screen.change { $0.project = p; $0.comp = c.id; $0.revision = rev; $0.rate = c.rate; $0.range = r; $0.scale = scale; $0.adapts = quality == .auto }
            return
        }
        if let s = sight {
            let (p, c) = screening(s.file, in: p)
            screen.show(.init(project: p, comp: c.id, revision: rev, time: s.time.clamped(0, max(0, c.duration - c.frame)), scale: scale, draft: true))
            return
        }
        // At the very end the last frame shows, not the nothing after it.
        let at = peeking ?? time, end = c.duration
        let t = end > 0 && abs(at - end) < c.frame * 0.5 ? max(0, end - c.frame) : at
        screen.show(.init(project: p, comp: c.id, revision: rev, time: t, scale: scale, draft: scrubbing || peeking != nil))
    }
}
