import AppKit
import VFXAgent
import VFXCore
import VFXRender

// What people do to sound all the time, in one step each: the menu Clip/Sound.

extension AppModel {
    /// Something can be heard on the timeline.
    var sounds: Bool { project?.isHeard(comp) ?? false }

    /// The clips a command about sound is for: the selected ones that can be heard. nil means all.
    private var heard: [Clip]? {
        guard let p = project else { return nil }
        let c = comp, l = clips.filter { p.isHeard($0, in: c) }
        return l.isEmpty ? nil : l
    }
    private func named(_ op: String, _ more: [String: JSON] = [:]) -> JSON {
        .object(["op": .string(op)].merging(heard.map { ["clip": .array($0.map { .string($0.id) })] } ?? [:]) { a, _ in a }.merging(more) { $1 })
    }
    private var undoing: Toast.Button { .init(title: "Undo") { [weak self] in self?.undo() } }
    private func words(_ k: [Clip], _ one: String, _ many: String) -> String { k.count == 1 ? "“\(k[0].name)” \(one)" : "\(k.count) clips \(many)" }

    // MARK: Music under a voice

    /// What makes room for voices: the selected sounds, or the music. Voices don't.
    private var beds: [Clip] {
        guard let p = project else { return [] }
        let c = comp, all = c.clips.filter { p.isHeard($0, in: c) && !Voices.isVoice($0, c, p) }, mine = all.filter { selection.contains($0.id) }
        return mine.isEmpty ? all.filter { $0.kind == .audio } : mine
    }
    private func isDucking(_ e: Effect) -> Bool { e.type == "ducking" && e.enabled }
    var ducks: Bool { let l = beds.filter { $0.effects.contains(where: isDucking) }; return !l.isEmpty && (selection.isDisjoint(with: beds.map(\.id)) || l.count == beds.count) }

    /// Music goes down while somebody speaks, as far as the two recordings need it, and up again after it. A second time it stays up.
    func duckUnderVoice() {
        let list = beds
        guard !list.isEmpty else { say("There is no music on the timeline yet. Put it on a lane under the voice."); return }
        let free = unlocked(list)
        guard !free.isEmpty else { return }
        if ducks {
            editComp("Stop Ducking") { c in for k in free { if let i = c.index(k.id) { c.clips[i].effects.removeAll { $0.type == "ducking" } } } }
            say(words(free, "stays as loud as it is.", "stay as loud as they are."))
            return
        }
        let mine = !selection.isDisjoint(with: free.map(\.id))
        helper.run("Duck Under Voice", "Listening to the voice and the music…", .object(["op": "duck_music"].merging(mine ? ["clip": .array(free.map { .string($0.id) })] : [:]) { a, _ in a })) { [weak self] r in
            guard let self else { return }
            guard r.ok else { say(r.message, bad: true); return }
            let c = comp, done = r.data["clips"]?.array?.compactMap { c.clip($0["clip"]?.text) } ?? [], over = r.data["over"]?.strings?.compactMap { c.clip($0) } ?? []
            let speaks = over.isEmpty || project.map { p in over.contains { Voices.isVoice($0, c, p) } } ?? false
            let who = speaks ? "somebody speaks" : (over.count == 1 ? "“\(over[0].name)” can be heard" : "other clips can be heard")
            say(over.isEmpty ? "\(words(done, "gets", "get")) quieter as soon as there is a voice." : "\(words(done, "gets", "get")) quieter while \(who).", [undoing])
        }
    }

    // MARK: Loudness

    /// Makes clips as loud as videos on the web play, all alike.
    func matchLoudness() {
        helper.run("Match Loudness", "Listening…", named("match_loudness")) { [weak self] r in
            guard let self else { return }
            guard r.ok else { say(r.message.contains("silent") ? "There is nothing but silence in there." : r.message, bad: true); return }
            let c = comp, list = { (k: String) in r.data[k]?.strings?.compactMap { c.clip($0) } ?? [] }, done = r.data["clips"]?.array?.compactMap { c.clip($0["clip"]?.text) } ?? []
            let short = list("short"), left = list("left")
            var text = done.count == 1 ? "\(words(done, "", "")) is as loud as videos on the web now.".replacingOccurrences(of: "  ", with: " ") : "\(done.count) clips are equally loud now, like videos on the web."
            if !short.isEmpty {
                say("\(words(short, "is", "are")) too faint for that, even at 400 %. Voice Boost lifts a voice further.", [.init(title: "Add Voice Boost") { [weak self] in _ = self?.addEffect("voiceBoost", to: short.map(\.id)) }, undoing])
                return
            }
            if !left.isEmpty { text += " \(words(left, "plays", "play")) under them and stayed as \(left.count == 1 ? "it was" : "they were")." }
            say(text, left.isEmpty ? [undoing] : [.init(title: "Duck Under Voice") { [weak self] in self?.duckUnderVoice() }, undoing])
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
        let before = comp.duration
        helper.run("Cut Out Pauses", "Listening for pauses…", named("remove_silence")) { [weak self] r in
            guard let self else { return }
            guard r.ok else { say(r.message.contains("“clip”") ? "Select a clip somebody speaks in." : r.message, bad: true); return }
            let n = r.data["cuts"]?.int ?? 0
            say(n == 0 ? "There are no pauses of half a second or more in there." : "\(n) pause\(n == 1 ? "" : "s") cut out: \(shortText(max(0, before - comp.duration))) less.", n == 0 ? [] : [undoing])
        }
    }

    // MARK: Beats

    /// Finds the beats of the selected sound, or of the music.
    func findBeats() {
        guard let id = heard?.first(where: { $0.media != nil })?.media ?? music else { say("There is no music on the timeline yet."); return }
        findBeats(id)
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
            Analysis.askToTranscribe { [weak self] yes in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self else { return }
                    if yes { self.writeCaptions() } else { self.say("Captions need speech recognition, and macOS doesn’t allow it for chimeraVFX.", bad: true, [.init(title: "Open System Settings") { CaptionsForm.openSettings(.refused) }]) }
                } }
            }
        case .refused, .languageMissing: CaptionsForm.openSettings(f.state)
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
}
