import EditCore

/// What a video shows between its frames, as agents say it: “slowMotion”: “opticalFlow”, and what other programs call that.
public enum SlowMotionWords {
    /// Names of the setting, in small letters, and what each means when it is only switched on.
    static let names: [String: SlowMotion] = {
        var all: [String: SlowMotion] = ["repeatframes": .repeatFrames]
        for n in ["slowmotion", "slowmo", "smoothslowmotion", "smoothslowmo", "opticalflow", "pixelmotion", "inbetween", "inbetweenframes", "interpolate", "interpolateframes", "frameinterpolation", "motioninterpolation", "timeinterpolation"] { all[n] = .opticalFlow }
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
        // (Some effects make a clip drag that plays at its normal speed.)
        if k.effects.contains(where: { $0.enabled && EffectRegistry.shared[$0.type]?.slows == true }) { return true }
        if k.kind == .comp { return k.speed < 1 || k.hasTimeCurve }
        guard k.kind == .video, !k.hasTimeCurve, let fps = p.item(k.media)?.fps, fps > 0 else { return k.kind == .video }
        // (At its own pace in a composition that is played slowly.)
        if p.comps.contains(where: { $0.clips.contains { $0.kind == .comp && $0.comp == c.id && ($0.speed < 1 || $0.hasTimeCurve) } }) { return true }
        let pace = k.speed * fps / c.fps
        return pace < 0.5 || abs(pace - pace.rounded()) > 0.01
    }

    /// Whether a clip got slow and repeats its frames, or those of the videos in it.
    public static func stutters(_ k: Clip, _ p: Project, _ c: Comp) -> Bool {
        k.speed < 1 && k.slowMotion == .repeatFrames && k.playsVideo(in: p) && isBetween(k, p, c)
    }

    /// What makes such a clip smooth.
    static func tip(_ k: Clip, _ p: Project, _ c: Comp) -> String? {
        guard stutters(k, p, c) else { return nil }
        return "“slowMotion”: “opticalFlow” makes new frames where \(k.kind == .comp ? "the videos in it show each of theirs" : "it shows each of its own") several times"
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
            let filled = k.playsVideo(in: q) && s < 1 && k.slowMotion == .repeatFrames ? change(.opticalFlow, &q) : "", slowed = try speed(k, s, in: &q)
            p = q
            return [slowed, filled].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        if k.kind == .comp, !k.playsVideo(in: p) { throw NotFor("\(k.label) is a nested composition without videos: what moves in it is drawn in between by itself, so it is smooth however slow it plays.") }
        guard k.kind == .video || k.kind == .comp else { throw NotFor("\(k.label) is \(k.article) clip: “slowMotion” is for videos.") }
        return change(way, &p)
    }
}
