import SwiftUI
import VFXCore
import VFXEffects

// What a ready-made title says, line by line, while all its parts are selected. Its texts, lines and boxes are clips of their own, but nobody
// who only wants other words in it has to know that.

extension Desk {
    /// The title whose parts are selected together.
    var title: TitleUse? {
        guard let k = clip, k.kind == .text, let l = k.link, !others.isEmpty, others.allSatisfy({ $0.link == l }) else { return nil }
        // It stays the same one until its parts or their words change, wherever they are moved.
        let group = comp.clips.filter { $0.link == l }, parts = group.flatMap { [$0.id, $0.prop("text").value.text] }
        if parts != found.parts { found = (parts, TitleUse.find(k.id, in: comp)) }
        return found.title
    }

    /// Other words for one of its lines. The rest of the title makes room for them.
    func type(_ s: String, field n: Int, _ done: Bool) {
        guard let t = title else { return }
        let c = model.compID
        move("words \(n)", done) { g in
            model.edit("Change \(t.preset.fields[n].name)", gesture: g) { p in
                if let id = t.clip(of: n) { p.edit(c) { c in if let i = c.index(id) { c.clips[i].props["text"] = Prop(.text(s)) } } } else {
                    var all = t.texts
                    all[n] = s
                    t.rewrite(all, in: &p, comp: c)
                }
            }
        }
        // Words that are clips of their own come and go.
        guard done, let l = clip?.link, case let all = Set(model.comp.clips.filter({ $0.link == l }).map(\.id)), all != model.selection else { return }
        model.select(all, lead: model.lead)
    }
}

struct TitleWordsRow: View {
    let desk: Desk
    let columns: Columns
    let field: Int

    var body: some View {
        if let t = desk.title, field < t.preset.fields.count {
            let f = t.preset.fields[field]
            Row(columns: columns, label: f.name, changed: true, grows: true, mark: { EmptyView() }) {
                WordsField(desk: desk, text: t.texts[field] ?? "", prompt: f.example, place: "words \(field)") { desk.type($0, field: field, $1) }
            }
        }
    }
}
