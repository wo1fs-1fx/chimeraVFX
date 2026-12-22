import AppKit
import SwiftUI
import VFXAgent
import VFXCore

/// All effects in a list with a search field. The one under the pointer or the arrow keys shows on the clip already; Return adds it.
struct EffectFinder: View {
    static let size = CGSize(width: 312, height: 446)
    let desk: Desk
    let clip: Clip
    /// The mask it is to be limited to.
    var inside: ID?
    @State private var query = ""
    /// Where the arrow keys went.
    @State private var at: String?
    @State private var over: String?

    /// A line of the list. The same effect has another id in each group: SwiftUI stops updating rows that change from one to another.
    private struct Entry: Identifiable {
        let id: String; let def: EffectDef
        /// The one that is called what was typed.
        var preset: EffectPreset?
    }
    private struct Group { let title: String; let list: [Entry] }

    static func open(_ desk: Desk, at r: CGRect, of w: NSWindow?, inside: ID? = nil) {
        guard let k = desk.clip else { return }
        Flyout.shared.show("effects", beside: desk.frame, at: r, of: w, size: size, typing: true, closed: { desk.model.player.tryOut(nil) }) { EffectFinder(desk: desk, clip: k, inside: inside) }
    }

    private var kinds: Set<EffectDef.Kind> { inside != nil ? [.filter] : clip.kind.isVisual ? (desk.hasSound(clip) ? [.filter, .audio] : [.filter]) : [.audio] }

    private var groups: [Group] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            let preset = EffectDef.presets(meant: q)
            return [Group(title: "", list: EffectRegistry.shared.search(q, kinds: kinds).map { Entry(id: "found " + $0.id, def: $0, preset: preset($0)) })]
        }
        let all = EffectRegistry.shared.all.filter { kinds.contains($0.kind) }
        let recent = Recent.effects.list.compactMap { id in all.first { $0.id == id } }.map { Entry(id: "recent " + $0.id, def: $0) }
        let byCategory = Dictionary(grouping: all, by: \.category)
        return (recent.isEmpty ? [] : [Group(title: "Recent", list: recent)]) + EffectCategory.allCases.compactMap { c in
            byCategory[c].map { l in Group(title: c.name, list: l.sorted { $0.name < $1.name }.map { Entry(id: $0.id, def: $0) }) }
        }
    }

    var body: some View {
        // While something is searched for, the first one found is what Return adds.
        let groups = groups, flat = groups.flatMap(\.list), here = at ?? (query.isEmpty ? nil : flat.first?.id)
        VStack(spacing: 0) {
            FindField(prompt: kinds == [.audio] ? "Find an effect: echo, radio, noise…" : "Find an effect: blur, glow, VHS…", text: $query, move: { step($0, from: here, flat) }, enter: { if let e = flat.first(where: { $0.id == here }) { add(e) } }).padding(10)
            Line()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.title) { g in
                            if !g.title.isEmpty { Label10(g.title, color: Theme.text3).padding(.horizontal, 14).frame(height: g.title == groups.first?.title ? 18 : 27, alignment: .bottom).padding(.bottom, 4) }
                            ForEach(g.list) { row($0, $0.id == here) }
                        }
                    }
                    .padding(.vertical, 5).background(QuietScroller())
                }
                .onChange(of: at) { if let at { scroll.scrollTo(at) } }
            }
            .overlay { if flat.isEmpty { Text("Nothing is called that. Try a simpler word.").font(Theme.font(11.5, 480).ui).foregroundStyle(Theme.text3.ui) } }
            Line()
            HStack(spacing: 0) {
                Text("Return adds it").font(Theme.font(10.5, 460).ui).foregroundStyle(Theme.text3.ui)
                Spacer()
                Button("Browse the Library") {
                    Flyout.shared.close()
                    desk.model.panels.library = .effects; desk.model.panels.showLibrary = true
                    if kinds == [.audio] { desk.model.library?.go(to: EffectCategory.audio.rawValue) }
                }
                    .ownButton().font(Theme.font(11, 580).ui).foregroundStyle(Theme.accentBright.ui)
            }
            .padding(.horizontal, 14).frame(height: 32)
        }
        .onChange(of: query) { at = nil }
    }

    private func row(_ e: Entry, _ lit: Bool) -> some View {
        let hot = e.id == over
        return Button { add(e) } label: {
            HStack(spacing: 9) {
                Image(systemName: e.def.category.symbol).font(.system(size: 11.5, weight: .medium)).foregroundStyle((lit ? Theme.accentBright : Theme.text2).ui).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(e.def.name).font(Theme.font(12, 560).ui).foregroundStyle(Theme.text.ui)
                        if let p = e.preset { Text(p.name).font(Theme.font(11, 500).ui).foregroundStyle(Theme.accentBright.ui) }
                    }
                    Text(e.def.about).font(Theme.font(10.5, 450).ui).foregroundStyle((lit || hot ? Theme.text2 : Theme.text3).ui)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 6).fill((lit ? Theme.wash : (hot ? Theme.hover.faded(0.55) : .clear)).ui))
            .padding(.horizontal, 5).contentShape(Rectangle())
        }
        .ownButton().id(e.id).help(e.def.about)
        .onHover { h in if h { over = e.id; tryOut(e) } else if over == e.id { over = nil; desk.model.player.tryOut(nil) } }
    }

    private func step(_ by: Int, from here: String?, _ flat: [Entry]) {
        guard !flat.isEmpty else { return }
        let i = flat.firstIndex { $0.id == here } ?? (by > 0 ? -1 : 0)
        let e = flat[min(max(0, i + by), flat.count - 1)]
        at = e.id
        tryOut(e)
    }
    private func tryOut(_ e: Entry) {
        guard e.def.kind != .audio else { return }
        desk.tryOut(alone: inside != nil) { $0.effects.append(Effect(id: "trial", type: e.def.id, params: e.preset?.values.mapValues { Prop($0) } ?? [:], mask: inside)) }
    }
    private func add(_ e: Entry) {
        Recent.effects.add(e.def.id)
        Flyout.shared.close()
        desk.fold(Part.effects.rawValue, true)
        let made = desk.model.addEffect(e.def.id, preset: e.preset, inside: inside, to: desk.model.selection.contains(clip.id) && inside == nil ? nil : [clip.id])
        if let e = made { desk.folded.remove(e) }
    }
}
