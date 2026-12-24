import AppKit
import EditCore
import SwiftUI

// Pointing and dragging on the ruler: the playhead, the marked range, markers and beats.
extension RulerView {
    enum Spot: Equatable { case time, marker(ID), beat(ID), start, end, range }

    func spot(at p: CGPoint) -> Spot {
        let comp = pane.scene.comp, t = pane.sight
        if comp.rangeIn != nil || comp.rangeOut != nil, p.y < 12 {
            let a = CGFloat(t.x(comp.rangeIn ?? 0)), b = CGFloat(t.x(comp.rangeOut ?? comp.duration)), near: CGFloat = min(6, max(3, (b - a) / 3))
            if abs(p.x - a) < near { return .start }
            if abs(p.x - b) < near { return .end }
            if p.y < 6, p.x > a, p.x < b { return .range }
        }
        let flags = pane.scene.flags
        // A later flag lies over the one before it.
        for i in flags.indices.reversed() {
            let x = CGFloat(t.x(flags[i].t)), room = i + 1 < flags.count ? CGFloat(t.x(flags[i + 1].t)) - x - 3 : .infinity
            if flag(flags[i], x, room).insetBy(dx: -2, dy: -2).contains(p) { return .marker(flags[i].id) }
        }
        if p.y > bounds.height - 10 {
            let reach = 3.5 / t.perSecond, at = t.time(Double(p.x))
            if let near = pane.scene.beats(from: at - reach, to: at + reach, per: t.perSecond).list.min(by: { abs($0.t - at) < abs($1.t - at) }),
               let b = comp.markers.first(where: { $0.kind == .beat && $0.t == near.t }) { return .beat(b.id) }
        }
        return .time
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(pane.lanes)
        pane.closeCard()
        guard pane.scene.project != nil else { return }
        let p = pane.pointer(e), s = spot(at: convert(e.locationInWindow, from: nil))
        if e.clickCount == 2 {
            switch s {
            case .marker(let id), .beat(let id): pane.start(nil, e); pane.showCard(id); return
            case .range, .start, .end:
                pane.start(nil, e)
                model.timeline.fit(pane.scene.comp.rangeIn ?? 0, pane.scene.comp.rangeOut ?? pane.scene.comp.duration)
                return
            case .time: break
            }
        }
        switch s {
        case .marker(let id): pane.start(MarkerHold(pane, p, id), e)
        case .beat(let id) where p.option: pane.start(MarkerHold(pane, p, id), e)
        case .start: pane.start(RangeHold(pane, p, .start), e)
        case .end: pane.start(RangeHold(pane, p, .end), e)
        case .range: pane.start(RangeHold(pane, p, .all), e)
        default: pane.start(p.shift ? RangeHold(pane, p, .new) : ScrubHold(pane, p), e)
        }
    }
    override func mouseDragged(with e: NSEvent) { pane.dragged(e) }
    override func mouseUp(with e: NSEvent) { pane.released(e) }
    override func scrollWheel(with e: NSEvent) { pane.scrollWheel(with: e) }
    override func magnify(with e: NSEvent) { pane.magnify(with: e) }

    override func mouseMoved(with e: NSEvent) {
        guard pane.press == nil else { return }
        let s = spot(at: convert(e.locationInWindow, from: nil))
        switch s {
        case .start, .end: NSCursor.resizeLeftRight.set()
        default: NSCursor.arrow.set()
        }
        guard s != hover else { return }
        hover = s
        removeAllToolTips()
        addToolTip(bounds, owner: self, userData: nil)
    }

    @objc func view(_ v: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        let c = pane.scene.comp
        switch spot(at: point) {
        case .marker(let id): return c.markers.first { $0.id == id }.map { "\($0.name.isEmpty ? "Marker" : $0.name) at \(c.clock($0.t)). Drag to move it, double-click to edit it" } ?? ""
        case .beat(let id): return c.markers.first { $0.id == id }.map { "Beat at \(c.clock($0.t)). Option-drag to move it, double-click to edit it" } ?? ""
        case .start, .end, .range: return "\(c.clock(c.rangeIn ?? 0)) to \(c.clock(c.rangeOut ?? c.duration)): only this part plays in a loop, and can be exported. Double-click to see all of it"
        case .time: return "Drag to move the playhead. Shift-drag marks a range"
        }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        guard pane.scene.project != nil else { return nil }
        let menus = TimelineMenus(pane)
        switch spot(at: convert(e.locationInWindow, from: nil)) {
        case .marker(let id), .beat(let id): return menus.marker(id)
        default: return menus.ruler(pane.scene.comp.snapToFrame(max(0, pane.pointer(e).time)))
        }
    }
}

/// A small card under a marker's flag: its name, what it is for, its color.
struct MarkerCard: View {
    let model: AppModel
    let id: ID
    let close: () -> Void
    @State private var name = ""
    /// How often typing ended and the card stayed.
    @State private var turn = 0
    static let size = CGSize(width: 292, height: 112)

    private var marker: Marker? { model.comp.markers.first { $0.id == id } }
    private func edit(_ words: String, _ f: @escaping (inout Marker) -> Void) {
        let id = id
        model.editComp(words) { c in if let i = c.markers.firstIndex(where: { $0.id == id }) { f(&c.markers[i]) } }
    }
    private func keep() { if let m = marker, m.name != name { let n = name; edit("Rename Marker") { $0.name = n } } }

    var body: some View {
        if let m = marker {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    TypeLine(text: $name, font: Theme.font(12, 500), align: .left, prompt: "Name") { how in
                        if how == .escape { name = m.name } else { keep() }
                        if how == .enter || how == .escape { close() } else { turn += 1 }
                    }
                    .id(turn).fixedSize(horizontal: false, vertical: true).accessibilityLabel("Name")
                    .padding(.horizontal, 7).frame(height: 24).well(true, radius: 6)
                    Text(model.comp.clock(m.t)).font(Theme.digits(11).ui).foregroundStyle(Theme.text2.ui)
                }
                Segments(Binding(get: { m.kind }, set: { k in edit("Marker Kind") { $0.kind = k } }), [(.marker, "Marker"), (.beat, "Beat"), (.chapter, "Chapter"), (.todo, "To Do")], height: 22, fills: true)
                HStack(spacing: 5) {
                    // The usual color of its kind comes first, and isn't there a second time.
                    let usual = RulerView.color(Marker(id: "", t: 0, kind: m.kind)), now = RulerView.color(m)
                    ForEach([String?.none] + Palette.names.filter { Theme.color(named: $0) != usual }, id: \.self) { n in
                        let color = Theme.color(named: n) ?? usual
                        dot(n, color, on: color == now)
                    }
                    Spacer()
                    IconButton("trash", "Remove the marker", size: 22, glyph: 11) { model.deleteMarker(id); close() }
                }
            }
            .padding(11).frame(width: MarkerCard.size.width, height: MarkerCard.size.height)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel.ui))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.edgeHover.faded(0.8).ui, lineWidth: 1))
            .onAppear { name = m.name }
        }
    }

    private func dot(_ n: String?, _ color: NSColor, on: Bool) -> some View {
        Button { edit("Marker Color") { $0.color = n } } label: {
            Circle().fill(color.ui).frame(width: 12, height: 12).padding(3)
                .overlay(Circle().strokeBorder((on ? Theme.text : .clear).ui, lineWidth: 1.5))
                .contentShape(Rectangle())
        }
        .ownButton().help(n.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "The usual color of its kind")
    }
}
