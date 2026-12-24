import AppKit
import EditAgent
import EditCore
import EditRender
import UniformTypeIdentifiers

// What people do to sound all the time, in one step each: the menu Clip/Sound.

extension AppModel {
    /// Something can be heard on the timeline.
    var sounds: Bool { project?.isHeard(comp) ?? false }
    /// All that is selected can only be heard: nothing that changes pictures fits.
    var onlySounds: Bool { !clips.isEmpty && clips.allSatisfy { $0.kind == .audio } }

    /// The clips a command about sound is for: the selected ones that can be heard. nil means all.
    private var heard: [Clip]? {
        guard let p = project else { return nil }
        let c = comp, l = clips.filter { p.isHeard($0, in: c) }
        return l.isEmpty ? nil : l
    }
    private func named(_ op: String, _ more: [String: JSON] = [:]) -> JSON {
        .object(["op": .string(op)].merging(heard.map { ["clip": .array($0.map { .string($0.id) })] } ?? [:]) { a, _ in a }.merging(more) { $1 })
    }
    /// The clips an answer names. (Another timeline of the project may be open by then.)
    private func clips(_ r: CommandResult, _ key: String) -> [Clip] { let all = project?.comps ?? []; return r.data[key]?.array?.compactMap { x in all.lazy.compactMap { $0.clip((x["clip"] ?? x).text) }.first } ?? [] }
    var undoing: Toast.Button {
        let n = steps
        return .init(title: "Undo", fits: { [weak self] in self?.steps == n && self?.done.isEmpty == false }) { [weak self] in self?.undo() }
    }
    private func words(_ k: [Clip], _ one: String, _ many: String) -> String { k.count == 1 ? "“\(k[0].name)” \(one)" : "\(k.count) clips \(many)" }

    // MARK: Music under a voice

    /// The selected sounds that could make room for a voice. nil: whatever is music.
    private var beds: [Clip]? {
        guard let p = project, let l = heard?.filter({ !Voices.isVoice($0, comp, p) }), !l.isEmpty else { return nil }
        return l
    }
    /// Those that do so already.
    private var ducking: [Clip] { let c = comp; return (beds ?? c.clips).filter { k in k.effects.contains { $0.type == "ducking" && $0.enabled } && project?.isHeard(k, in: c) ?? false } }
    var ducks: Bool { !ducking.isEmpty }

    /// Music goes down while somebody speaks, as far as the two recordings need it, and up again after it. A second time it stays up.
    func duckUnderVoice() {
        guard ducking.isEmpty else {
            let list = unlocked(ducking)
            guard !list.isEmpty else { return }
            editComp("Stop Ducking") { c in for k in list { if let i = c.index(k.id) { c.clips[i].effects.removeAll { $0.type == "ducking" } } } }
            say(words(list, "stays up while somebody speaks.", "stay up while somebody speaks."))
            return
        }
        guard beds != nil || comp.clips.contains(where: { $0.kind == .audio }) else { say("There is no music on the timeline yet. Put it on a lane under the voice."); return }
        helper.run("Duck Under Voice", "Listening to voice and music…", .object(["op": "duck_music"].merging(beds.map { ["clip": .array($0.map { .string($0.id) })] } ?? [:]) { a, _ in a })) { [weak self] r in
            guard let self else { return }
            guard r.ok else { say(r.message.hasPrefix("There is no music") ? "There is no music on the timeline, only voices. Select the clip that should get quieter." : r.message, bad: true); return }
            let done = clips(r, "clips")
            guard clips(r, "over").isEmpty else { say("\(words(done, "gets", "get")) quieter while somebody speaks.", [undoing]); return }
            say("Nobody speaks yet: \(words(done, "gets", "get")) quieter as soon as somebody does. (Is there a voice? Call its clip “Voice”.)", [undoing])
        }
    }

    // MARK: Loudness

    /// Makes clips as loud as videos on the web play, all alike.
    func matchLoudness() {
        helper.run("Match Loudness", "Listening…", named("match_loudness")) { [weak self] r in
            guard let self else { return }
            guard r.ok else { say(r.message.contains("silent") ? "There is nothing but silence in there." : r.message, bad: true); return }
            let done = clips(r, "clips"), lifted = clips(r, "lifted"), left = clips(r, "left"), faint = clips(r, "faint"), short = clips(r, "short"), c = comp
            var text = words(done, "is as loud as videos on the web now.", "are equally loud now, like videos on the web.")
            if short.count == done.count { text = words(done, "is as loud as it gets: 400 %.", "are as loud as they get: 400 %.") }
            else if !lifted.isEmpty { text += " \(words(lifted, "was very faint: Voice Boost lifts it.", "were very faint: Voice Boost lifts them."))" }
            else if !left.isEmpty { text += " \(words(left, "plays behind and stayed as it was.", "play behind and stayed as they were."))" }
            else if !faint.isEmpty { text += " \(words(faint, "is too faint and stayed as it was.", "are too faint and stayed as they were."))" }
            // The usual next step.
            let music = left.contains { $0.kind == .audio }, voice = project.map { p in done.contains { Voices.isVoice($0, c, p) } } ?? false
            say(text, music && voice && !ducks ? [.init(title: "Duck Under Voice") { [weak self] in self?.duckUnderVoice() }, undoing] : [undoing])
        }
    }

    // MARK: The end

    /// Whether sound goes on after the last picture.
    var outlasts: Bool { let c = comp, end = Timeline.pictureEnd(c); return end > 0 && c.clips.contains { $0.kind == .audio && $0.start < end - c.frame && $0.end > end + c.frame / 2 } }

    /// The music ends with the last picture, fading out.
    func endWithPicture() {
        let id = compID, c = comp
        guard outlasts else { say(Timeline.pictureEnd(c) > 0 ? "No sound goes on after the last picture." : "There is no picture on the timeline yet."); return }
        let done = edit("End with the Picture") { p in Timeline.endWithPicture(comp: id, in: &p) } ?? []
        guard !done.isEmpty else { say("The sound that goes on after the picture is locked."); return }
        say("\(words(done.compactMap { c.clip($0) }, "ends with the picture now and fades", "end with the picture now and fade")) out.", [undoing])
    }

    // MARK: Pauses

    /// Takes the pauses out of speech, on all lanes. Music under it stays whole.
    func cutPauses() {
        helper.run("Cut Out Pauses", "Listening for pauses…", named("remove_silence")) { [weak self] r in
            guard let self else { return }
            guard r.ok else { say(r.message.contains("“clip”") ? "Select a clip somebody speaks in." : r.message, bad: true); return }
            let n = r.data["cuts"]?.int ?? 0, ends = clips(r, "ends")
            guard n > 0 else { say("There are no pauses of half a second or more in there."); return }
            say("\(n) pause\(n == 1 ? "" : "s") cut out: \(shortText(r.data["seconds"]?.double ?? 0)) less." + (ends.isEmpty ? "" : " \(words(ends, "ends with the picture now.", "end with the picture now."))"), [undoing])
        }
    }

    // MARK: Captions

    func askForCaptions() {
        guard sounds else { say("Nothing on the timeline can be heard yet."); return }
        captions.look(self, of: heard)
        panels.over = .captions
    }

    /// Writes captions, from what is said or from a file with subtitles.
    func writeCaptions(from file: URL? = nil) {
        let f = captions
        panels.over = nil
        guard file == nil else { return write(["captions": .string(file?.path ?? "")]) }
        switch f.state {
        case .ready: write(["language": .string(f.language)])
        case .notAsked:
            CaptionsForm.ask { [weak self] yes in
                if yes { write(["language": .string(f.language)]) } else { self?.say("Captions need speech recognition, and macOS doesn’t allow it for chimeraEDIT.", bad: true, [.init(title: "Open System Settings") { CaptionsForm.openSettings(.refused) }]) }
            }
        case .refused, .languageMissing: CaptionsForm.openSettings(f.state)
        case .languageUnknown: panels.over = .captions
        }

        func write(_ what: [String: JSON]) {
            var order = what
            if what["captions"] == nil, let l = f.clips { order["clip"] = .array(l.map { .string($0) }) }
            if f.style != "plain" { order["style"] = .string(f.style) }
            if f.words > 0 { order["words"] = .number(Double(f.words)) }
            if f.replaces { order["replace"] = true }
            order["op"] = "add_captions"
            helper.run("Add Captions", what["captions"] == nil ? "Writing down what is said…" : "Reading the captions…", .object(order)) { [weak self] r in
                guard let self else { return }
                guard r.ok else { say(r.message.hasPrefix("No words") ? "No words could be understood. Is it another language?" : r.message, bad: true, r.message.hasPrefix("No words") ? [.init(title: "Choose the Language") { [weak self] in self?.askForCaptions() }] : []); return }
                let ids = Set(r.data["clips"]?.strings ?? [])
                select(ids)
                let n = r.data["captions"]?.int ?? ids.count
                say(n == 1 ? "1 caption was added." : "\(n) captions, all selected: change their font, size or color together.", [undoing])
            }
        }
    }

    var hasCaptions: Bool { comp.clips.contains { $0.notes == "caption" && $0.enabled } || !typedCaptions.isEmpty }
    /// Selected texts that aren't captions by themselves: somebody wrote them one by one.
    private var typedCaptions: [Clip] { let list = clips.filter { $0.kind == .text && $0.enabled }; return list.contains { $0.notes != "caption" } ? list : [] }

    /// Captions as a file of their own: video sites take them beside the video, and people can switch them off there.
    func saveCaptions() {
        guard let p = project else { return }
        if let u = Finder.save("\(p.name.replacingOccurrences(of: "/", with: "-")).srt", "Captions as a file of their own, for video sites and players", UTType(filenameExtension: "srt") ?? .text) { saveCaptions(to: u) }
    }

    func saveCaptions(to u: URL) {
        var order: [String: JSON] = ["op": "export_video", "format": "srt", "file": .string(u.path), "overwrite": true]
        if case let list = typedCaptions, !list.isEmpty { order["clip"] = .list(list.map(\.id)) }
        helper.run("Save Captions", "Writing the captions…", .object(order)) { [weak self] r in
            self?.say(r.ok ? "Saved \(u.lastPathComponent)" : r.message, bad: !r.ok, r.ok ? [.init(title: "Show in Finder") { Finder.show([u]) }] : [])
        }
    }
}
