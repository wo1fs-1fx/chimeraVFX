import EditCore
import SwiftUI

/// The properties in the curve editor: the color of each curve, its value at the playhead, and a switch to hide it.
struct CurveList: View {
    let state: CurveState
    private var model: AppModel { state.model }

    /// Everything a row shows, so rows that stay the same aren't made again while something moves.
    struct Row: Equatable, Identifiable {
        let id: PropRef
        let name: String
        let colors: [NSColor]
        var marks: [String] = []
        var values: [String] = []
        var hidden: Set<Int> = []
        var front = false, keyed = true, locked = false, position = false, split = false
        var expression = false
        var error: String?
    }
    struct Group: Equatable, Identifiable { let id: String; let title: String?; var rows: [Row] }

    var body: some View {
        let all = state.rows
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 1) {
                if !model.timeline.curves.isEmpty { Only(count: model.timeline.curves.count) { model.timeline.curves = [] } }
                ForEach(all) { g in
                    if let t = g.title { Text(t).font(Theme.font(10, 600).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).truncationMode(.middle).padding(.horizontal, 6).padding(.top, g.id == all.first?.id ? 2 : 7).padding(.bottom, 2).help(t) }
                    ForEach(g.rows) { r in RowView(row: r, state: state).equatable() }
                }
            }
            .padding(4)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.panel.ui)
        .overlay(alignment: .trailing) { Line(vertical: true) }
    }

    /// Says that not everything animated shows, and brings the rest back.
    private struct Only: View {
        let count: Int
        let action: () -> Void
        var body: some View {
            HStack(spacing: 4) {
                Text("Chosen only").font(Theme.font(10.5, 520).ui).foregroundStyle(Theme.accentBright.ui).lineLimit(1)
                Spacer(minLength: 0)
                Button("Show All", action: action).buttonStyle(.plain).font(Theme.font(10.5, 600).ui).foregroundStyle(Theme.text.ui).fixedSize()
            }
            .padding(.horizontal, 6).frame(height: 21).background(RoundedRectangle(cornerRadius: 5).fill(Theme.wash.ui)).padding(.bottom, 2)
        }
    }

    private struct RowView: View, Equatable {
        let row: Row
        let state: CurveState
        @State private var over = false
        static func == (a: RowView, b: RowView) -> Bool { a.row == b.row }

        private var off: Bool { row.hidden.count >= max(1, row.marks.isEmpty ? 1 : row.marks.count) }
        private var dims: [Int] { Array(0..<(state.track(row.id)?.dims ?? 1)) }

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Eye(colors: row.colors, off: off, over: over) { state.toggle(row.id, dims, only: (NSApp.currentEvent?.modifierFlags ?? []).contains(.option)) }
                    Text(row.name).font(Theme.font(11, row.front ? 620 : 500).ui).foregroundStyle((row.front ? Theme.text : Theme.text2).ui).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                    if row.expression { Image(systemName: row.error == nil ? "function" : "exclamationmark.triangle.fill").font(.system(size: 8.5, weight: .semibold)).foregroundStyle((row.error == nil ? Theme.text3 : Theme.warn).ui).help(row.error.map { "The expression failed: \($0)" } ?? "An expression changes the value; the thin line shows the result") }
                    if row.locked { Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(Theme.text3.ui) }
                    Spacer(minLength: 2)
                    if row.marks.isEmpty, row.keyed || row.expression, let v = row.values.first { Text(v).font(Theme.digits(10.5).ui).foregroundStyle((row.front ? Theme.text : Theme.text2).ui).lineLimit(1).truncationMode(.tail) }
                }
                .frame(height: 20)
                if !row.keyed {
                    HStack(spacing: 2) {
                        Text("no keyframes yet").font(Theme.font(10, 450).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).allowsTightening(true)
                        Spacer(minLength: 0)
                        Button { state.active = row.id; state.model.toggleKey(row.id) } label: {
                            Text("Add").font(Theme.font(10, 600).ui).foregroundStyle(Theme.accentBright.ui).padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(Theme.wash.ui)).contentShape(Capsule())
                        }
                        .buttonStyle(.plain).disabled(row.locked).help("Adds the first keyframe at the playhead")
                    }
                    .padding(.leading, 17).padding(.bottom, 4)
                } else if !row.marks.isEmpty {
                    HStack(spacing: 3) { ForEach(row.marks.indices, id: \.self) { d in Part(name: row.marks[d], value: row.values[d], color: row.colors.count > d ? row.colors[d] : CurveColor.path, off: row.hidden.contains(d), narrow: row.marks.count > 2) { state.toggle(row.id, [d], only: (NSApp.currentEvent?.modifierFlags ?? []).contains(.option)) } } }
                        .padding(.leading, row.marks.count > 2 ? 2 : 17).padding(.bottom, 4)
                }
            }
            .padding(.leading, 3).padding(.trailing, 5)
            .background(RoundedRectangle(cornerRadius: 5).fill((row.front ? Theme.raised : (over ? Theme.hover.faded(0.35) : .clear)).ui))
            .contentShape(Rectangle())
            .onHover { over = $0 }
            .onTapGesture {
                let f = NSApp.currentEvent?.modifierFlags ?? []
                state.active = row.id
                // (Says so, with a button to unlock it.)
                if row.locked { _ = state.model.comp.clip(row.id.clip).map { state.model.unlocked([$0]) }; return }
                if (NSApp.currentEvent?.clickCount ?? 1) == 2 { state.toggle(row.id, dims, only: true) } else { state.pickAll(row.id, adding: f.contains(.shift) || f.contains(.command)) }
            }
            .help(row.locked ? "Locked" : "Click to select its keyframes, double-click to see only this one")
            .contextMenu { RowMenu(row: row, state: state) }
            .accessibilityElement(children: .combine).accessibilityLabel(row.name).accessibilityValue(said).accessibilityAddTraits(row.front ? .isSelected : [])
        }

        /// What VoiceOver says after the name.
        private var said: String {
            let values = row.keyed || row.expression ? (row.marks.isEmpty ? row.values : zip(row.marks, row.values).map { "\($0) \($1)" }) : ["no keyframes yet"]
            return (values + (off ? ["hidden"] : []) + (row.locked ? ["locked"] : [])).joined(separator: ", ")
        }

    }

    /// What a right-click on a row offers. A view of its own: it looks at the keyframes, and the row would be made again whenever one moves.
    private struct RowMenu: View {
        let row: Row
        let state: CurveState
        var body: some View {
            let m = state.model
            Button("Show Only This") { state.toggle(row.id, Array(0..<(state.track(row.id)?.dims ?? 1)), only: true) }
            Button("Select Its Keyframes") { state.active = row.id; state.pickAll(row.id) }.disabled(!row.keyed || row.locked)
            Button(m.key(row.id) == nil ? "Add Keyframe at the Playhead" : "Remove Keyframe at the Playhead") { m.toggleKey(row.id) }.disabled(row.locked)
            if row.position { Button(row.split ? "Join X and Y" : "Separate X and Y") { m.separate(row.id, !row.split) }.disabled(row.locked) }
            Divider()
            Button("Remove All Keyframes") { m.toggleAnimation(row.id) }.disabled(!row.keyed || row.locked)
        }
    }

    /// The curve's color; under the pointer an eye, to switch the curve off.
    private struct Eye: View {
        let colors: [NSColor], off: Bool, over: Bool
        let action: () -> Void
        @State private var here = false
        var body: some View {
            Button(action: action) {
                ZStack {
                    if here || off { Image(systemName: off ? "eye.slash" : "eye").font(.system(size: 8.5, weight: .semibold)).foregroundStyle((here ? Theme.text : Theme.text3).ui) } else {
                        VStack(spacing: 1.5) { ForEach(colors.prefix(4).indices, id: \.self) { i in RoundedRectangle(cornerRadius: 1).fill(colors[i].ui).frame(width: 9, height: colors.count > 2 ? 1.5 : 2.5) } }
                    }
                }
                .frame(width: 14, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { here = $0 }.help(off ? "Show the curve" : "Hide the curve (Option: hide the others)").accessibilityLabel(off ? "Show" : "Hide")
        }
    }

    /// One dimension: x and its value, in the color of its curve. A click hides or shows it.
    private struct Part: View {
        let name: String, value: String, color: NSColor, off: Bool, narrow: Bool
        let action: () -> Void
        @State private var over = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 3) {
                    Text(name).font(Theme.font(10, 650).ui).foregroundStyle(color.ui)
                    // The unit gives way to the number.
                    if !narrow { ViewThatFits(in: .horizontal) { Text(value); Text(value.prefix { !$0.isWhitespace }) }.font(Theme.digits(10).ui).foregroundStyle((off ? Theme.text3 : Theme.text2).ui).lineLimit(1).minimumScaleFactor(0.8) }
                }
                .padding(.horizontal, 5).frame(maxWidth: .infinity, alignment: narrow ? .center : .leading).frame(height: 16)
                .background(RoundedRectangle(cornerRadius: 4).fill((over ? Theme.hover : Theme.well.faded(0.7)).ui))
                .opacity(off ? 0.4 : 1).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }.help(off ? "Show \(name)" : "\(name): \(value). Click to hide it (Option: only this one)")
        }
    }
}

extension CurveState {
    /// The list, clip by clip and effect by effect.
    func readRows() -> [CurveList.Group] {
        let c = model.comp, front = front, refs = shown, several = Set(refs.map { "\($0.clip) \($0.owner)" }).count > 1, errors = model.evaluator
        var out: [CurveList.Group] = []
        for r in refs {
            guard let k = c.clip(r.clip), let t = track(r) else { continue }
            let v = model.value(r), u = CurveUnits(t.spec, speed: false), path = speed && t.path
            var row = CurveList.Row(id: r, name: t.spec?.name ?? r.id, colors: path ? [CurveColor.path] : t.strands.map { CurveColor.of(r, dims: t.dims, strand: $0) })
            func number(_ x: Double) -> String { u.text(x, step: abs(x * u.factor) < 10 ? 0.1 / u.factor : 1 / u.factor) }
            // (An effect of one's own can lose a setting, or make another kind of it, while its curve shows.)
            if t.nature == .numbers, let n = v.components, n.count == t.dims {
                row.values = (t.strands.count == 1 ? [n[0]] : n).map(number)
                if t.strands.count > 1 { row.marks = CurveColor.names(t.dims) }
            } else if t.nature == .switching { row.values = [t.spec?.describe(v) ?? v.text] }
            row.hidden = Set((0..<t.dims).filter { hidden.contains(CurveID(prop: r, dim: $0)) })
            row.front = r == front
            row.keyed = t.isAnimated
            row.locked = model.isLocked(k)
            row.position = t.spec?.isPosition ?? false
            row.split = t.prop.split
            row.expression = t.prop.expression?.isEmpty == false
            row.error = row.expression ? errors.errors[k.key(r)] : nil
            let key = "\(r.clip) \(r.owner)"
            if out.last?.id != key {
                let clips = Set(refs.map(\.clip)).count > 1, name = [clips ? k.name : nil, k.owner(r)].compactMap { $0 }.joined(separator: " · ")
                out.append(CurveList.Group(id: key, title: several ? (name.isEmpty ? k.name : name) : nil, rows: []))
            }
            out[out.count - 1].rows.append(row)
        }
        return out
    }
}

/// What the graph says when there is nothing to draw, with a way to begin.
struct CurveNote: View {
    let state: CurveState
    private var model: AppModel { state.model }

    var body: some View {
        VStack(spacing: 6) {
            if let k = model.clip {
                let bare = state.shown.filter { state.track($0)?.isAnimated == false }, quick = (bare.isEmpty ? ["position", "scale", "rotation", "opacity", "volume", "pan"].map { PropRef(k.id, $0) } : bare).filter { k.spec($0)?.animatable ?? false }.prefix(4)
                let driven = bare.first { state.track($0)?.prop.expression?.isEmpty == false }
                Text(driven.map { "\(k.title($0)) follows its expression" } ?? (bare.count == 1 ? "\(k.title(bare[0])) has no keyframes yet" : "Nothing in \(k.name.count > 40 ? "this clip" : k.name) moves yet")).font(Theme.font(12.5, 600).ui).foregroundStyle(Theme.text2.ui).lineLimit(1)
                Text(driven == nil ? "A keyframe holds a value at a moment. Two of them make a curve." : "As keyframes it does the same, and has a curve to shape.").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui)
                HStack(spacing: 6) {
                    if let driven { TextButton("Turn into Keyframes", height: 24) { model.bake(driven) } } else {
                        ForEach(Array(quick), id: \.self) { r in
                            TextButton(bare.count == 1 ? "Add the First Keyframe" : (k.spec(r)?.name ?? r.id), symbol: "plus", height: 24) { state.active = r; model.toggleKey(r) }
                        }
                    }
                }
                .padding(.top, 4)
                .disabled(model.isLocked(k))
            } else {
                Text("Select a clip to see its curves").font(Theme.font(12.5, 600).ui).foregroundStyle(Theme.text2.ui)
                Text("Every keyframed property gets one: how it changes, and how fast.").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui)
            }
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas.ui)
    }
}
