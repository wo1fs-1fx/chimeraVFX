import SwiftUI
import VFXCore

/// One mask of the clip. Clicking it selects it: its settings open below, and the viewer shows its handles.
struct MaskHead: View {
    let desk: Desk
    let columns: Columns
    let id: ID
    @State private var over = false

    var body: some View {
        if let k = desk.clip, let i = k.masks.firstIndex(where: { $0.id == id }) {
            let m = k.masks[i], on = desk.model.mask == id, uses = k.effects.filter { $0.mask == id }.count
            HStack(spacing: 0) {
                // Rose is the color of masks in the viewer too.
                Button { desk.pick(mask: on ? nil : id) } label: {
                    Image(systemName: m.shape.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle((m.enabled ? (on || over ? Theme.rose : Theme.rose.faded(0.75)) : Theme.text3).ui).frame(width: 19, height: 24).contentShape(Rectangle())
                }
                .ownButton().padding(.leading, 6).help(on ? "Close its settings" : "Open its settings, and show its handles").accessibilityLabel("\(on ? "Fold" : "Open") \(m.name)")
                Tick(on: m.enabled, help: m.enabled ? "Switch it off" : "Switch it on") { on in desk.model.editMask(id, on ? "Switch On Mask" : "Switch Off Mask") { $0.enabled = on } }
                    .environment(\.controlName, m.name)
                NameField(m.name, prompt: "Mask", size: 12, weight: 580, ready: on) { n in desk.model.editMask(id, "Rename Mask") { $0.name = n } }.opacity(m.enabled ? 1 : 0.5)
                if uses > 0 { Image(systemName: "wand.and.stars").font(.system(size: 9.5)).foregroundStyle(Theme.text3.ui).padding(.horizontal, 4).help(uses == 1 ? "An effect works only inside it" : "\(uses) effects work only inside it") }
                MenuField(m.mode.name, width: 78, left: { desk.tryOut(nil) }) {
                    Mask.Mode.allCases.map { x in
                        var i = Menus.Item.act(x.name, on: x == m.mode) { desk.model.editMask(id, "\(x.name) Mask") { $0.mode = x } }
                        i.over = { desk.tryOut { k in if let j = k.masks.firstIndex(where: { $0.id == id }) { k.masks[j].mode = x } } }
                        return i
                    }
                }
                .environment(\.controlName, "Mode").help("How it goes together with the masks above it")
                IconButton("circle.lefthalf.filled.inverse", m.inverted ? "Inverted: outside shows. Click for inside" : "Invert it: show what is outside", on: m.inverted, size: 20, glyph: 10.5, tint: Theme.text3) { desk.model.editMask(id, "Invert Mask") { $0.inverted.toggle() } }.padding(.leading, 3)
                MenuButton("ellipsis", "More", size: 20, glyph: 11, tint: Theme.text3) { menu(m, i, k) }
            }
            .accessibilityElement(children: .contain).accessibilityLabel(m.name)
            .padding(.trailing, 10)
            .frame(width: columns.width, height: 30)
            .background { CardPiece(place: on ? .top : .whole, on: on) }
            .contentShape(Rectangle())
            .onHover { over = $0 }
            .onTapGesture { desk.pick(mask: id) }
            .contextMenu { MenuItems { menu(m, i, k) } }
            .padding(.bottom, on ? 0 : 5)
        }
    }

    private func menu(_ m: Mask, _ i: Int, _ k: Clip) -> [Menus.Item] {
        let a = desk.model
        func move(_ to: Int) { a.editClip(k.id, "Reorder Masks") { k in guard k.masks.indices.contains(to), let i = k.masks.firstIndex(where: { $0.id == id }) else { return }; let x = k.masks.remove(at: i); k.masks.insert(x, at: to) } }
        return [
            desk.model.mask == id ? .act("Close Its Settings") { desk.pick(mask: nil) } : .act("Show Its Settings") { desk.pick(mask: id) }, .line,
            .act("Duplicate") { a.duplicateMask(id) },
            .act("Move Up", enabled: i > 0) { move(i - 1) }, .act("Move Down", enabled: i < k.masks.count - 1) { move(i + 1) }, .line,
            .act("Reset", enabled: m.props.keys.contains { $0 != "path" }) { a.editMask(id, "Reset Mask") { $0.props = $0.props.filter { $0.key == "path" } } },
            .act("Limit a New Effect to It…") { desk.pick(mask: id); EffectFinder.open(desk, at: desk.frame, of: desk.window.window, inside: id) }, .line,
            .act("Remove") { a.removeMask(id, on: k.id) },
        ]
    }
}

extension Mask.Mode {
    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

extension Desk {
    /// Lets the viewer draw a mask on the clip, or stops it.
    func arm(_ t: ViewerState.Tool, _ k: Clip) {
        let on = arms(t)
        model.viewer.arm(on ? .select : t, cutting: true)
        guard !on else { return }
        model.viewer.handles = true
        fold(Part.masks.rawValue, true)
        // Drawn over what is on screen: the clip has to be there.
        if !k.contains(model.player.time) { model.player.seek(k.start + min(k.duration / 2, 1)) }
    }
    func arms(_ t: ViewerState.Tool) -> Bool { model.viewer.tool == t && model.viewer.cuts && clip != nil }
}

extension AppModel {
    func duplicateMask(_ m: ID) {
        guard let k = clip else { return }
        var made: ID?
        edit("Duplicate Mask") { p in
            let id = p.newID("k")
            made = id
            _ = p.edit(compID) { c in
                guard let i = c.index(k.id), let j = c.clips[i].masks.firstIndex(where: { $0.id == m }) else { return }
                var x = c.clips[i].masks[j]
                x.id = id
                x.name += " copy"
                c.clips[i].masks.insert(x, at: j + 1)
            }
        }
        mask = made
    }
}
