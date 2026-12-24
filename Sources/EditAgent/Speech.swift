import EditCore
import EditRender
import Foundation

/// What is said in files and on the timeline.
enum Speech {
    /// The words in a file. When they can't be written down, it says what has to be done first.
    static func words(in m: MediaItem, _ call: Call, _ project: ID) throws -> [Captions.Word] {
        let language = try call.text("language")
        do { return try call.engine.tools.words(in: m, project: project, language: language) } catch let e as CommandError where call.engine.host is FileHost && [.notAsked, .refused].contains(Analysis.canTranscribe(language)) {
            throw CommandError("\(e) Then keep the app open: it listens for this tool, which can't get the permission itself. If you know the words, none of that is needed: give them as “captions”, a list with “start”, “end” and “text” for each.")
        }
    }

    /// Who can be heard: clips with a sound of their own that nobody has turned off.
    static func voices(_ clips: [Clip], _ p: Project) -> [Clip] {
        clips.filter { k in !k.muted && k.enabled && (k.kind == .audio || k.kind == .video && p.item(k.media)?.hasAudio ?? false) && k.props["timeRemap"]?.keys.isEmpty ?? true }
    }

    /// The clips somebody speaks in. What was found out about their files is in the project then.
    static func speakers(_ all: [Clip], in c: Comp, _ p: inout Project, _ call: Call) -> [Clip] {
        Loud.listen(all, in: c, &p, call)
        return all.filter { p.item($0.media)?.spoken ?? false }
    }
    /// What is heard but can't be listened to from here, with the calls for it: a group is listened to inside, and where the speed changes no time fits.
    /// - Parameters:
    ///   - named: these were asked for. If not, only those count in which somebody talks.
    ///   - alone: there is nothing else to listen to.
    ///   - work: what was to be done, like "cut the pauses".
    static func elsewhere(_ clips: [Clip], in c: Comp, _ p: inout Project, _ call: Call, named: Bool, alone: Bool, _ work: String) -> String? {
        func ramps(_ all: [Clip], _ c: Comp) -> [Clip] {
            let list = all.filter { !($0.props["timeRemap"]?.keys.isEmpty ?? true) && !Edits.shown($0).isStill && p.isHeard($0, in: c) }
            return named ? list : speakers(list, in: c, &p, call)
        }
        var groups: [Clip] = [], calls: [String] = [], seen: Set<ID> = [], open: [(clip: Clip, comp: Comp, of: Clip)] = clips.filter { $0.kind == .comp }.map { ($0, c, $0) }, fast = ramps(clips, c), group: Clip?
        while let (k, around, of) = open.popLast() {
            guard p.isHeard(k, in: around), let i = p.comp(k.comp), seen.insert(i.id).inserted else { continue }
            if fast.isEmpty { fast = ramps(i.clips, i); group = fast.isEmpty ? nil : of }
            let own = voices(i.clips, p), talk = speakers(own, in: i, &p, call), list = talk.isEmpty && named ? own : talk
            if !list.isEmpty {
                if !groups.contains(where: { $0.id == of.id }) { groups.append(of) }
                calls.append(call.again(["clip": .string(list.map(\.id).joined(separator: ", "))]))
            }
            open += i.clips.filter { $0.kind == .comp }.map { ($0, i, of) }
        }
        if !groups.isEmpty { return "\(named ? "\(Finder.some(groups)) \(groups.count == 1 ? "is a group" : "are groups")" : "Somebody talks inside \(groups.count == 1 ? "the group" : "the groups") \(Finder.some(groups))"). To \(work) in \(groups.count == 1 ? "it" : "them"): \(Read.list(calls))." }
        guard !fast.isEmpty else { return nil }
        let one = fast.count == 1, ids = JSON.string(fast.map(\.id).joined(separator: ", ")), who = "\(Finder.some(fast))\(group.map { " in the group \($0.label)" } ?? "") \(one ? "has a speed ramp" : "have speed ramps")"
        if !alone { return "\(who), so \(one ? "it was" : "they were") left out." }
        let even = Show.call("set", ["project": .string(p.id), "clip": ids, "set": ["speed": 1]])
        return "\(who). To \(work) in \(one ? "it, it has" : "them, they have") to play at one speed: \(even), then \(call.again(group == nil ? [:] : ["clip": ids])). That takes the \(one ? "ramp" : "ramps") away."
    }
    /// It needn't be found out again.
    static func remember(_ known: Project, in p: inout Project) { for i in p.media.indices { p.media[i].spoken = known.item(p.media[i].id)?.spoken ?? p.media[i].spoken } }

    /// The words of clips at the moments they are said on the timeline. A word that is cut through belongs to the side with more of it.
    static func words(on clips: [Clip], _ said: [ID: [Captions.Word]]) -> [Captions.Word] {
        clips.filter { !$0.reversed }.flatMap { k -> [Captions.Word] in
            (said[k.media ?? ""] ?? []).compactMap { w in
                let a = k.start + (w.start - k.sourceIn) / k.speed, b = k.start + (w.end - k.sourceIn) / k.speed, middle = (a + b) / 2
                return middle >= k.start && middle < k.end ? Captions.Word(start: max(k.start, a), end: min(k.end, b), text: w.text) : nil
            }
        }.sorted { $0.start < $1.start }
    }

    // MARK: Pauses

    typealias Span = ClosedRange<Double>
    struct Pauses {
        /// Seconds into the file.
        var silent: [Span] = []
        /// Whether somebody talks in it. nil when it didn't matter.
        var talk: Bool?
        /// Why it was done in another way than usual.
        var note: String?
    }

    /// Where a recording pauses. Mostly −38 decibels tell words from silence. But in a noisy room nothing is that quiet, and in a faint recording everything is:
    /// then a line between the two decides, and where that leaves a doubt or `talk` matters, the places where somebody is heard talking. That takes longer.
    static func pauses(in m: MediaItem, _ project: ID, minimum: Double, talk needed: Bool = false) throws -> Pauses {
        let usual = try Analysis.silences(m, project: project, minimum: minimum), part = share(usual, of: [0...max(0.01, m.duration)])
        if !needed, part > 0.01, part < 0.6 {
            let (room, voice) = try Analysis.contrast(m, project: project)
            if room < -43 { return Pauses(silent: usual) }
            if voice - room > 14 {
                let line = try Analysis.quietThreshold(m, project: project), mine = try Analysis.silences(m, project: project, threshold: line, minimum: minimum)
                if (0.01...0.6).contains(share(mine, of: [0...max(0.01, m.duration)])) { return Pauses(silent: mine, note: noisy(line)) }
            }
        }
        return try pick(usual, talk: try Analysis.speech(m, project: project), length: m.duration, minimum: minimum) {
            let line = try Analysis.quietThreshold(m, project: project)
            return (line, try Analysis.silences(m, project: project, threshold: line, minimum: minimum))
        }
    }

    private static func noisy(_ line: Double) -> String { "is recorded \(line > -38 ? "in a noisy place" : "very quietly"), so silence is what lies below \(Int(line)) dB there" }

    /// `own` finds the pauses with the threshold that suits the recording.
    static func pick(_ usual: [Span], talk: [Span], length: Double, minimum: Double, own: () throws -> (line: Double, silent: [Span])) rethrows -> Pauses {
        // Music, or pictures with a quiet sound. One that is silent all through has no pauses.
        guard !talk.isEmpty else { return Pauses(silent: share(usual, of: [0...max(0.01, length)]) < 0.98 ? usual : [], talk: false) }
        var between: [Span] = [], t = 0.0
        for r in talk { if r.lowerBound - t >= minimum { between.append(t...r.lowerBound) }; t = max(t, r.upperBound) }
        if length - t >= minimum { between.append(t...length) }
        let long = between.filter { $0.upperBound - $0.lowerBound >= 1 }
        // Pauses of less than a second count as talking there, so a part of it may be silent.
        func keepsWords(_ r: [Span]) -> Bool { share(r, of: talk) < 0.4 }
        func fits(_ r: [Span]) -> Bool { keepsWords(r) && (long.isEmpty || share(r, of: long) > 0.5) }
        if fits(usual) { return Pauses(silent: usual, talk: true) }
        let mine = try own()
        // −55 is where that scale ends: words can be as quiet.
        if mine.line > -55, !mine.silent.isEmpty, fits(mine.silent) { return Pauses(silent: mine.silent, talk: true, note: noisy(mine.line)) }
        if !usual.isEmpty, keepsWords(usual) { return Pauses(silent: usual, talk: true) }
        return Pauses(silent: between, talk: true, note: "isn't silent between the words, or the words are as quiet as the rest, so pauses are where nobody is heard talking")
    }

    /// How much of some spans others cover, 0…1.
    private static func share(_ a: [Span], of b: [Span]) -> Double {
        var all = 0.0, both = 0.0
        for y in b {
            all += y.upperBound - y.lowerBound
            for x in a { both += max(0, min(x.upperBound, y.upperBound) - max(x.lowerBound, y.lowerBound)) }
        }
        return all > 0 ? both / all : 0
    }
}
