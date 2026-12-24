import AppKit
import EditCore
import EditRender
import SwiftUI

/// What the bars around the picture need to know. It changes when that does, not with every change of the project: during a drag the
/// bars have nothing to do.
@MainActor @Observable
final class StageLook {
    /// How large the picture shows: at 100 % each of its pixels is one of the display's.
    var percent = 100
    var fits = true
    var isOpen = false
    /// The length of the composition, written out.
    var length = ""
    /// What the tool in hand does.
    var hint: String?
    /// The clip that a drawing tool could cut a mask into.
    var maskable: String?
    /// What “Before” shows without effects, in words: “the selected clip”. Nil when there are none.
    var affected: String?
}

/// Above the picture: what the pointer does on it, and how it is shown.
struct ViewerHead: View {
    let view: ViewerView
    let model: AppModel

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 2) {
                tools(all: g.size.width > 480 || model.viewer.tool != .follow)
                Spacer(minLength: 8)
                DrawChoice(look: view.look, viewer: model.viewer, words: g.size.width > 640)
                FollowChoice(model: model, words: g.size.width > 560)
                if g.size.width > 640 { StageHint(look: view.look); Spacer(minLength: 8) }
                ProblemSign(model: model, view: view)
                BeforeButton(model: model, look: view.look, words: g.size.width > 480)
                LookMenu(model: model)
                ZoomButton(view: view)
            }
            .padding(.horizontal, 8).frame(width: g.size.width, height: g.size.height)
        }
        .background(Theme.panel.ui)
        .overlay(alignment: .bottom) { Theme.void.ui.frame(height: 1) }
        .disabled(!view.look.isOpen)
    }

    /// (With little room there is only the arrow beside the choices for following something: it is the way out.)
    private func tools(all: Bool) -> some View {
        HStack(spacing: 2) {
            tool(.select, "cursorarrow", "Select and move (V)")
            if all {
                Line(vertical: true).frame(height: 14).padding(.horizontal, 4)
                tool(.rectangle, "rectangle", "Rectangle (Q): a new shape, or a mask on the selected clip")
                tool(.ellipse, "circle", "Ellipse (Q again): a new shape, or a mask on the selected clip")
                tool(.pen, "scribble.variable", "Pen (W): a new shape, or a mask on the selected clip")
                tool(.text, "character.cursor.ibeam", "Text: click on the picture and write")
                Line(vertical: true).frame(height: 14).padding(.horizontal, 4)
                tool(.crop, "crop", "Crop the selected clip (C)")
            }
        }
    }

    private func tool(_ t: ViewerState.Tool, _ symbol: String, _ help: String) -> some View {
        let v = model.viewer, on = v.tool == t && (t != .select || (model.timeline.tool != .hand && model.timeline.tool != .zoom))
        return IconButton(symbol, help, on: on) {
            v.tool = v.tool == t ? .select : t
            if model.timeline.tool == .hand || model.timeline.tool == .zoom { model.timeline.tool = .select }
        }
    }
}

/// With a drawing tool in hand and a clip selected: what the drawing becomes.
private struct DrawChoice: View {
    let look: StageLook
    let viewer: ViewerState
    let words: Bool
    var body: some View {
        if let n = look.maskable {
            Segments(words: Binding(get: { viewer.cuts }, set: { viewer.draw(masks: $0) }), [
                (false, "New Shape", "What you draw is a clip of its own, over the others"), (true, words ? "Mask on \(n)" : "Mask", "What you draw cuts out a part of the selected clip"),
            ], height: 22)
            .fixedSize().padding(.trailing, 8)
        }
    }
}

/// One line that says what the tool in hand does.
private struct StageHint: View {
    let look: StageLook
    var body: some View {
        if let t = look.hint { Text(t).font(Theme.font(11, 480).ui).foregroundStyle(Theme.text2.ui).lineLimit(1).truncationMode(.middle) }
    }
}

extension ViewerView {
    /// What the tool in hand does with what is selected.
    var hint: String? {
        let k = model.clip.flatMap { $0.kind.isVisual && !$0.locked ? $0 : nil }, name = k.map(short)
        if model.viewer.picking { return "Click a color, Esc to cancel" }
        if let f = model.player.looking.flatMap({ i in model.gist.media.first { $0.id == i } }) {
            let n = model.library?.together(f.id) ?? 1, e = "E puts \(n > 2 ? "all \(n)" : n == 2 ? "both" : "it") at the end"
            return "“\(f.name)”: " + (f.kind == .image ? "\(e), W at the playhead" : "I and O mark the part to use, \(e)")
        }
        if model.viewer.typing != nil { return "⌘↩ or a click elsewhere when you are done" }
        switch model.viewer.tool {
        case .select:
            if box.onAnchor { return "⌥-drag moves the anchor: what it scales and turns around" }
            let m = model.mask.flatMap { k?.mask($0) }
            guard m != nil || model.viewer.shaping != nil else { return nil }
            return m == nil || m?.shape == .path ? "Click the line to add a point, ⌥-click a point to curve it, Esc to finish" : "Drag the mask by its handles, Esc to finish"
        case .rectangle, .ellipse: return maskable == nil ? "Drag to draw a shape" : nil
        case .pen: return (maskable != nil ? "Click" : k?.isBlankShape ?? false ? "Draw the shape: click" : "New shape: click") + " for corners, drag for curves"
        case .text: return "Click where the text should go, or drag to set its width"
        case .crop: return name.map { "Crop \($0), then press ↩" }
        // (It stands on the picture.)
        case .follow: return nil
        }
    }
    var followHint: String? {
        guard let f = model.viewer.following else { return nil }
        if f.goesOn { return "Where it shows again, put the box around it, then press ↩" }
        return "Put the box around what \(f.spot.map { "“\($0.name)” should follow" } ?? "should be followed"), then press ↩"
    }
    private func short(_ k: Clip) -> String { "“\(k.name.count > 24 ? k.name.prefix(23) + "…" : k.name)”" }

    /// The clip the tool in hand could draw a mask on. (A shape that is still to be drawn gets no mask, but its outline.)
    var maskable: String? { [.rectangle, .ellipse, .pen].contains(model.viewer.tool) ? StageSheet.maskable(scene).flatMap { $0.clip.isBlankShape ? nil : short($0.clip) } : nil }
}

// MARK: What went wrong

/// Shows up when something couldn't be drawn, and says what.
private struct ProblemSign: View {
    let model: AppModel
    let view: ViewerView

    var body: some View {
        if !model.problems.isEmpty {
            IconButton("exclamationmark.triangle.fill", "Something couldn’t be drawn as it should. Click to see what.", glyph: 11, tint: Theme.warn) { show() }.background(Anchor("problems"))
        }
    }

    private func show() {
        guard let r = Anchor.frame("problems") else { return }
        let wide = 290.0, high = Problem.all(model).reduce(13.0) { sum, p in
            let text = NSAttributedString(string: p.text, attributes: [.font: Theme.font(11, 460)]).boundingRect(with: NSSize(width: wide - 28, height: 900), options: .usesLineFragmentOrigin)
            return sum + 28 + Double(text.height).rounded(.up)
        }
        // Right under the sign.
        Flyout.shared.show("problems", beside: CGRect(x: r.maxX + 6, y: r.minY, width: 0, height: 0), at: CGRect(x: r.minX, y: r.maxY + 45, width: 0, height: 0), of: view.window, size: CGSize(width: wide, height: min(high, 320))) { ProblemList(model: model) }
    }
}

private struct Problem: Identifiable {
    let id: ID, name: String, text: String
    let clip: ID?

    @MainActor static func all(_ m: AppModel) -> [Problem] {
        m.problems.sorted { $0.key < $1.key }.map { id, text in
            let text = text.prefix(1).uppercased() + text.dropFirst()
            // By clip, or by the effect of a clip.
            if let k = m.comp.clip(id) { return Problem(id: id, name: k.name, text: text, clip: id) }
            for k in m.comp.clips { if let e = k.effect(id) { return Problem(id: id, name: "\(k.called(e)) on \(k.name)", text: text, clip: k.id) } }
            return Problem(id: id, name: m.project?.comps.lazy.compactMap { $0.clip(id)?.name }.first ?? m.comp.name, text: text, clip: nil)
        }
    }
}

private struct ProblemList: View {
    let model: AppModel
    @State private var over: ID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Problem.all(model)) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).font(Theme.font(12, 600).ui).foregroundStyle(Theme.text.ui).lineLimit(1).truncationMode(.middle)
                        Text(p.text).font(Theme.font(11, 460).ui).foregroundStyle(Theme.text2.ui).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill((over == p.id && p.clip != nil ? Theme.hover : .clear).ui)).contentShape(Rectangle())
                    .onHover { over = $0 ? p.id : nil }
                    .onTapGesture { choose(p) }
                    .help(p.clip == nil ? "" : "Select this clip")
                    .accessibilityElement(children: .combine).accessibilityAddTraits(p.clip == nil ? [] : .isButton).accessibilityAction { choose(p) }
                }
            }
            .padding(6)
        }
    }

    private func choose(_ p: Problem) { if let id = p.clip { model.select(id); Flyout.shared.close() } }
}

// MARK: Before and after

/// While it is held, the picture shows without the effects of what is selected, or without any.
private struct BeforeButton: View {
    let model: AppModel
    let look: StageLook
    let words: Bool
    @State private var down = false
    @State private var over = false

    var body: some View {
        let on = look.affected != nil
        HStack(spacing: 5) {
            Image(systemName: "circle.lefthalf.filled").font(.system(size: 11, weight: .medium))
            if words { Text("Before").font(Theme.font(11, 540).ui) }
        }
        .foregroundStyle((down ? Theme.accentBright : (over && on ? Theme.text : Theme.text2)).ui)
        .padding(.horizontal, 7).frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 6).fill((down ? Theme.wash : (over && on ? Theme.hover.faded(0.7) : .clear)).ui))
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !down, on { down = true; model.compare(true) } }.onEnded { _ in down = false; model.compare(false) })
        .onDisappear { if down { model.compare(false) } }
        .opacity(on ? 1 : 0.35)
        .help(look.affected.map { "Hold to see \($0) without effects" } ?? "Hold to see clips without their effects (there are none)")
        // Where nothing can be held, it stays until the next press.
        .accessibilityElement().accessibilityLabel("Before: \(look.affected ?? "clips") without effects").accessibilityAddTraits(down ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { down = !down && on; model.compare(down) }
    }
}

// MARK: How it is shown

private struct LookMenu: View {
    let model: AppModel

    var body: some View {
        let v = model.viewer
        GlyphMenu(symbol: "viewfinder", name: "Handles, safe areas, grid, checkerboard", on: v.guides || v.grid || v.checker || !v.handles) {
            [
                ActionItem("Handles", "h", .shift, on: { v.handles }) { v.handles.toggle() },
                ActionItem("Snapping", on: { v.snapping }) { v.snapping.toggle() },
                .separator(),
                ActionItem("Safe Areas", "'", on: { v.guides }) { v.guides.toggle() },
                ActionItem("Grid", "'", [.command, .option], on: { v.grid }) { v.grid.toggle() },
                ActionItem("Checkerboard", on: { v.checker }) { v.checker.toggle() },
                .separator(),
                ActionItem("Picture Only", "f", [.command, .shift]) { v.fullScreen = true },
            ]
        }
    }
}

/// How large the picture is. A click opens the choices, a double-click fits it.
private struct ZoomButton: NSViewRepresentable {
    let view: ViewerView
    func makeNSView(context: Context) -> ZoomLabel { ZoomLabel(view) }
    func updateNSView(_ v: ZoomLabel, context: Context) {}
    func sizeThatFits(_ p: ProposedViewSize, nsView: ZoomLabel, context: Context) -> CGSize? { CGSize(width: 62, height: 24) }
}

private final class ZoomLabel: NSView {
    private unowned let view: ViewerView
    private var watcher: Watcher?
    private var over = false { didSet { needsDisplay = true } }

    init(_ view: ViewerView) {
        self.view = view
        super.init(frame: .zero)
        toolTip = "How large the picture is. Double-click to fit it, pinch or ⌘-scroll to zoom."
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel("Zoom")
        watcher = Watcher { [weak self] in
            guard let self else { return }
            let l = self.view.look
            self.setAccessibilityValue(l.fits ? "Fit, \(l.percent) %" : "\(l.percent) %")
            self.needsDisplay = true
        }
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { over = true }
    override func mouseExited(with e: NSEvent) { over = false }

    override func draw(_ r: NSRect) {
        if over { Theme.hover.faded(0.7).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill() }
        let l = view.look, ink = over ? Theme.text : (l.fits ? Theme.text2 : Theme.accentBright)
        let t = NSAttributedString(string: "\(l.percent) %", attributes: [.font: Theme.digits(11, .medium), .foregroundColor: ink]), s = t.size()
        t.draw(at: NSPoint(x: bounds.width - 18 - s.width, y: ((bounds.height - s.height) / 2).rounded()))
        // A small arrow: there is more to choose from.
        let p = NSBezierPath(), x = bounds.width - 12, y = (bounds.height / 2).rounded() - 1.5
        p.move(to: NSPoint(x: x, y: y)); p.line(to: NSPoint(x: x + 3, y: y + 3)); p.line(to: NSPoint(x: x + 6, y: y))
        p.lineWidth = 1.3; p.lineCapStyle = .round; p.lineJoinStyle = .round
        (over ? Theme.text2 : Theme.text3).setStroke()
        p.stroke()
    }

    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { view.fitView(); return }
        let menu = NSMenu(), v = view, l = view.look
        menu.addItem(ActionItem("Fit", on: { l.fits }) { v.fitView() })
        menu.addItem(.separator())
        for s in ViewerView.steps { menu.addItem(ActionItem("\(Int(s)) %", on: { !l.fits && l.percent == Int(s) }) { v.show(percent: s) }) }
        menu.minimumWidth = 90
        let start = ProcessInfo.processInfo.systemUptime
        let chosen = menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
        // The second click of a double-click only closes the menu that the first one opened.
        if !chosen, ProcessInfo.processInfo.systemUptime - start < NSEvent.doubleClickInterval, let w = window, bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) { view.fitView() }
        over = false
    }
}
