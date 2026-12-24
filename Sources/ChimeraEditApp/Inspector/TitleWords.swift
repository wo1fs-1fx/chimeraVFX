import EditCore
import EditEffects
import SwiftUI

// MARK: Several texts

extension Desk {
    /// The selected texts when there are several, captions for instance: each is written in a field of its own, in the order they come.
    var texts: [Clip] {
        guard !others.isEmpty, title == nil else { return [] }
        return ([clip].compactMap { $0 } + others).filter { $0.kind == .text && !isLocked($0) }.sorted { ($0.start, $1.lane) < ($1.start, $0.lane) }
    }

    fileprivate func type(_ s: String, in id: ID, _ done: Bool) {
        move("text \(id)", done) { g in model.write(s, in: id, gesture: g) }
    }

    /// Shows a text on the picture, unless it can be seen there already.
    fileprivate func show(_ id: ID) {
        guard let k = comp.clip(id), case let now = model.player.time, !k.contains(now) || !k.settled(frame: comp.frame).contains(now - k.start) else { return }
        model.player.seek(comp.snapToFrame(k.showing))
    }
}

extension AppModel {
    /// Other words for one text, whatever else is selected.
    func write(_ s: String, in id: ID, gesture: String? = nil) {
        let near = tolerance
        editClip(id, "Change Text", gesture: gesture) { k in
            var p = k.prop("text")
            let t = localTime(k), was = p.keyed(at: t, path: false).text
            if p.keys.isEmpty { p.value = .text(s) } else { p.setKey(t, .text(s), path: false, tolerance: near) }
            k.props["text"] = p
            k.says(s, before: was)
        }
    }
}

struct TextOfRow: View {
    let desk: Desk
    let columns: Columns
    let id: ID

    var body: some View {
        if let k = desk.comp.clip(id) {
            let p = k.prop("text")
            // (A time needs less room than a name, and words need more.)
            Row(columns: columns, label: Times.show(k.start, desk.comp.rate), small: columns.wide + columns.label - 52, grows: true, mark: { EmptyView() }) {
                WordsField(desk: desk, text: p.keys.isEmpty ? p.value.text : p.keyed(at: desk.model.localTime(k), path: false).text, prompt: "", place: "text \(id)", begins: { desk.show(id) }) { desk.type($0, in: id, $1) }
            }
        }
    }
}

// MARK: Ready-made titles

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

    /// Puts the cursor into the first line of a title that was just added.
    func beginTitle() {
        model.panels.writes = false
        fold(Part.text.rawValue, true)
        // All rows have to be about it by then: what is typed in one that still shows the text selected before would go into that text.
        DispatchQueue.main.async { [self] in
            hurry()
            ring.wanted = title == nil ? "clip text" : "words 0"
        }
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
