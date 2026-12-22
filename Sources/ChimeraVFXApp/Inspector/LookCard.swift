import AppKit
import SwiftUI
import VFXCore
import VFXRender

/// The color grade of a clip: how it looks, which look it is, and the way into ChimeraFX Studio.
struct LookCard: View {
    let desk: Desk
    let columns: Columns
    let clip: Clip
    let effect: Effect
    @State private var over = false

    var body: some View {
        let look = effect.params["look"]?.value.text ?? "", name = desk.lookName(look)
        VStack(alignment: .leading, spacing: 8) {
            ClipPicture(desk: desk, clip: clip, effect: effect)
                .overlay(alignment: .bottomLeading) {
                    Text(name ?? "No look yet").font(Theme.font(12, 640).ui).foregroundStyle(.white).shadow(color: .black.opacity(0.7), radius: 3, y: 1).lineLimit(1).padding(.horizontal, 9).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading).background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                }
                .clipShape(RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder((over ? Theme.edgeHover : Theme.edge).ui))
                .onHover { over = $0 }
                .onTapGesture(count: 2) { desk.openStudio(clip, effect) }
                .help("Double-click to open it in ChimeraFX Studio")
            HStack(spacing: 6) {
                MenuField(name ?? "Choose a Look", symbol: "camera.filters", left: { desk.model.player.tryOut(nil) }) { desk.looks(clip, effect, now: name) }
                WideButton(title: columns.width > 310 ? "Edit in Studio…" : "Edit…", symbol: "slider.horizontal.3", busy: desk.grading == clip.id, low: true) { desk.openStudio(clip, effect) }.frame(width: columns.width > 310 ? 128 : 84).help("Edit this look in ChimeraFX Studio, on this clip’s picture")
            }
        }
        .padding(.top, 2)
    }
}

/// The clip as it is at the playhead, small. It is drawn away from the main thread, and not while playing.
private struct ClipPicture: View {
    let desk: Desk
    let clip: Clip
    let effect: Effect
    @State private var picture: CGImage?

    /// When to draw it again.
    private struct Moment: Equatable { let clip: Clip; let t: Double; let playing: Bool }

    var body: some View {
        let p = desk.model.player
        Color.clear.frame(height: 124).frame(maxWidth: .infinity).background(Theme.void.ui)
            .overlay { if let picture { Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fill) } }
            .clipped()
            .task(id: Moment(clip: clip, t: p.playing ? 0 : p.calm, playing: p.playing)) {
                guard !p.playing else { return }
                // Waits for a pause in dragging and scrubbing.
                if picture != nil { try? await Task.sleep(for: .milliseconds(120)) }
                guard !Task.isCancelled else { return }
                if let i = await desk.draw(clip, without: nil, width: 620) { picture = i }
            }
    }
}

extension Desk {
    /// What a look is called: it says so itself. nil for no look.
    func lookName(_ look: String) -> String? {
        guard !look.isEmpty else { return nil }
        guard look.hasPrefix("{") else { return look }
        if let n = names[look] { return n }
        let j = (try? JSONSerialization.jsonObject(with: Data(look.utf8))) as? [String: Any]
        let n = (j?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled Look"
        names[look] = n
        return n
    }

    func looks(_ k: Clip, _ e: Effect, now: String?) -> [Menus.Item] {
        func item(_ l: Look) -> Menus.Item {
            var i = Menus.Item.act(l.name, on: l.name == now) { self.model.apply(look: l, to: self.model.selection.count > 1 ? nil : [k.id]) }
            i.over = { self.tryOut { k in if let j = k.effects.firstIndex(where: { $0.id == e.id }) { k.effects[j].params["look"] = Prop(.text(l.json)) } } }
            return i
        }
        let groups = LookStore.shared.categories
        guard !groups.isEmpty else { return [.act("No looks were found", enabled: false) {}] }
        let own = e.params["look"]?.value.text ?? ""
        return groups.map { g in .more(g.name, g.looks.map(item)) } + [.line, .act("Save This Look…", enabled: own.hasPrefix("{")) { self.saveLook(own, now ?? "Look") }, .act("Show All Looks in the Library") { self.model.panels.library = .looks; self.model.panels.showLibrary = true }]
    }

    private func saveLook(_ json: String, _ name: String) {
        Flyout.shared.show("name look", beside: frame, at: frame, of: window.window, size: NamePanel.size, typing: true) {
            NamePanel(title: "Save This Look with Yours", name: name, used: LookStore.shared.all.filter { $0.origin == .mine }.map(\.name)) { n in
                self.model.attempt { let l = try LookStore.shared.save(json, name: n); self.model.say("Saved “\(l.name)”. You find it in the library under Looks.") }
            }
        }
    }

    /// Opens ChimeraFX Studio on a clip's picture, without the look it has. What comes back is one undo step.
    func openStudio(_ k: Clip, _ e: Effect?) {
        guard grading == nil else { return }
        grading = k.id
        let json = e?.params["look"]?.value.text ?? "", known = json.isEmpty ? nil : (json.hasPrefix("{") ? Look(id: "clip", name: lookName(json) ?? "Look", category: "", origin: .mine, json: json) : LookStore.shared.find(json))
        let id = k.id, title = k.title, comp = model.compID, project = model.project?.id
        Task { @MainActor in
            let i = await draw(k, without: e?.id, width: nil)
            grading = nil
            guard let i else { model.say("The clip’s picture could not be drawn. Is its file still there?", bad: true); return }
            StudioWindow.open(picture: i, look: known?.json, name: title, key: id, frame: { [weak self] in
                guard let self, self.model.project?.id == project, self.model.compID == comp, let k = self.model.comp.clip(id) else { return nil }
                return await self.draw(k, without: k.effects.first { $0.type == ChimeraFX.effect }?.id, width: nil)
            }) { [weak self] json in
                // The person may have gone on working somewhere else in the meantime. (In another project the same id is another clip.)
                guard let self, self.model.project?.id == project, self.model.project?.comp(comp)?.clip(id) != nil else {
                    throw CommandError("“\(title)” isn’t in the open project any more. Save the look to My Looks to keep it.")
                }
                self.model.apply(look: Look(id: "clip", name: self.lookName(json) ?? title, category: "", origin: .mine, json: json), to: [id], in: comp)
            }
        }
    }

    /// A clip by itself at the playhead (or its nearest moment), as large as the frame and nowhere cut, drawn in the background. `width`: pixels, or as large as it is.
    func draw(_ k: Clip, without skip: ID?, width: Int?) async -> CGImage? {
        guard var p = model.project else { return nil }
        let id = model.compID, c = model.comp, t = (k.start + model.localTime(k)).clamped(k.start, max(k.start, k.end - c.frame))
        var bare = k, size = c.size
        for s in ClipProps.transform + ClipProps.crop { bare.props[s.id] = nil }
        bare.parent = nil; bare.matte = nil; bare.transitionIn = nil; bare.transitionOut = nil
        bare.blend = .normal; bare.enabled = true; bare.motionBlur = false
        if let skip { bare.effects.removeAll { $0.id == skip } }
        // Masks that cut the clip go, the ones that limit an effect stay.
        let used = Set(bare.effects.compactMap(\.mask))
        bare.masks.removeAll { !used.contains($0.id) }
        // A picture of another shape than the composition's shows without bars.
        if let m = p.item(k.media), m.width > 0, m.height > 0 { let f = min(1, 1920 / Double(max(m.width, m.height))); size = Vec2((Double(m.width) * f).rounded(), (Double(m.height) * f).rounded()) }
        _ = p.edit(id) { c in c.width = Int(size.x); c.height = Int(size.y); c.clips = [bare]; c.lanes = [:]; c.background = .black }
        let e = painter ?? RenderEngine(media: model.media, sound: model.mixer, subjects: model.subjects), q = drawing, project = p
        painter = e
        let scale = width.map { min(1, Double($0) / max(1, size.x)) } ?? 1
        return await withCheckedContinuation { done in q.async { done.resume(returning: try? e.image(project, comp: id, at: t, scale: scale).image) } }
    }
}
