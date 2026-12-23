import VFXCore

/// What a video shows between its frames, as agents say it: “slowMotion”: “opticalFlow”, and what other programs call that.
enum SlowMotionWords {
    /// Names of the setting, in small letters, and what each means when it is only switched on.
    static let names: [String: SlowMotion] = {
        var all: [String: SlowMotion] = ["repeatframes": .repeatFrames]
        for n in ["slowmotion", "slowmo", "smoothslowmotion", "smoothslowmo", "opticalflow", "pixelmotion", "inbetween", "inbetweenframes", "interpolation", "interpolate", "interpolateframes", "frameinterpolation", "motioninterpolation", "timeinterpolation"] { all[n] = .opticalFlow }
        for n in ["frameblending", "frameblend", "blendframes", "framemix"] { all[n] = .blendFrames }
        return all
    }()

    /// The names it has here come first, then those that mean the same. nil for a number: that is how slow.
    static func read(_ v: JSON, on: SlowMotion = .opticalFlow) -> SlowMotion? {
        if case .number(let n) = v, n != 0, n != 1 { return nil }
        if let b = v.bool { return b ? on : .repeatFrames }
        let k = Easing.key(v.text ?? "")
        if let x = SlowMotion.allCases.first(where: { Easing.key($0.rawValue) == k }) ?? names[k] { return x }
        switch k {
        case "flow", "smooth", "smoother", "interpolated", "motion", "machinelearning", "ai", "best", "better": return .opticalFlow
        case "blend", "blended", "blending", "mix", "crossfade", "average": return .blendFrames
        case "repeat", "repeated", "duplicate", "sampling", "framesampling", "nearest", "nearestframe", "hold", "none", "normal", "default": return .repeatFrames
        default: return nil
        }
    }
    static var all: String { Read.list(SlowMotion.allCases.map(\.rawValue), "or") }

    /// Whether some frames of the composition fall between two of the clip's own.
    static func isBetween(_ k: Clip, _ p: Project, _ c: Comp) -> Bool {
        guard k.kind == .video, !k.hasTimeCurve, let fps = p.item(k.media)?.fps, fps > 0 else { return k.kind == .video }
        // (At its own pace in a composition that is played slowly.)
        if p.comps.contains(where: { $0.clips.contains { $0.kind == .comp && $0.comp == c.id && ($0.speed < 1 || $0.hasTimeCurve) } }) { return true }
        let pace = k.speed * fps / c.fps
        return pace < 0.5 || abs(pace - pace.rounded()) > 0.01
    }

    /// What makes the videos in a nested composition smooth when that plays slowly. nil when there are none that repeat their frames.
    static func inside(_ k: Clip, _ p: Project) -> String? {
        guard k.kind == .comp, let c = p.comp(k.comp), c.clips.contains(where: { $0.kind == .video && $0.slowMotion == .repeatFrames }) else { return nil }
        return Show.call("set", ["clip": "videos", "comp": .string(c.id), "slowMotion": .string(SlowMotion.opticalFlow.rawValue)])
    }

    /// What makes a clip smooth that got slow and repeats its frames.
    static func tip(_ k: Clip, _ p: Project, _ c: Comp) -> String? {
        if k.speed < 1, let call = inside(k, p) { return "the videos in it show each of their frames several times until this makes new ones: \(call)" }
        guard k.kind == .video, k.speed < 1, k.slowMotion == .repeatFrames, isBetween(k, p, c) else { return nil }
        return "“slowMotion”: “opticalFlow” makes new frames where it shows each of its own several times"
    }
}

extension Setter {
    /// “slowMotion”: “opticalFlow”. With a speed instead it gets that slow, and smooth.
    func slowMotion(_ k: Clip, _ name: String, _ v: JSON, in p: inout Project) throws -> String {
        let key = Easing.key(name)
        func change(_ way: SlowMotion, _ p: inout Project) -> String {
            if way == k.slowMotion { return "" }
            Edits.change(k.id, comp, in: &p) { $0.slowMotion = way }
            return "slowMotion \(k.slowMotion.rawValue) → \(way.rawValue)"
        }
        guard let way = SlowMotionWords.read(v, on: SlowMotionWords.names[key] ?? .opticalFlow) else {
            guard key.contains("slowmo"), let s = try? Setter.speed(v, note: { _ in }) else { throw CommandError("“\(name)” can be \(SlowMotionWords.all), not \(Read.quoted(v)).") }
            var q = p
            let filled = k.kind == .video && s < 1 && k.slowMotion == .repeatFrames ? change(.opticalFlow, &q) : "", slowed = try speed(k, s, in: &q)
            p = q
            return [slowed, filled].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        if k.kind == .comp {
            guard let call = SlowMotionWords.inside(k, p) else { throw NotFor("\(k.label) is a nested composition: it is drawn in between by itself, so it is smooth however slow it plays.") }
            throw NotFor("\(k.label) is a nested composition: titles and movements in it are smooth however slow it plays. Its videos need the setting themselves: \(call).")
        }
        guard k.kind == .video else { throw NotFor("\(k.label) is \(k.article) clip: “slowMotion” is for videos.") }
        return change(way, &p)
    }
}
