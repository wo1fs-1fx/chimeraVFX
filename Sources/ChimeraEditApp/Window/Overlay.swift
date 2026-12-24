import AppKit
import SwiftUI

// What lies over the window: the command palette, the shortcut sheet, questions, and bubbles that hang from the top bar. They are drawn in
// the window itself, so they look like the rest of the app and follow the window when it is moved or resized.

/// Remembers where the things are that bubbles hang from. Put `.background(Anchor("agents"))` behind a button.
struct Anchor: NSViewRepresentable {
    let name: String
    init(_ name: String) { self.name = name }
    /// The same for a view that is made without SwiftUI.
    @MainActor static func mark(_ name: String, _ v: NSView) { views[name] = (views[name] ?? []).filter { $0.view != nil } + [Weak(v)] }

    private final class Weak { weak var view: NSView?; init(_ v: NSView) { view = v } }
    /// The same name can be in several places (the start screen and the top bar): the one that shows counts.
    @MainActor private static var views: [String: [Weak]] = [:]

    func makeNSView(context: Context) -> NSView {
        let v = Spot()
        Anchor.mark(name, v)
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}

    private final class Spot: NSView { override func hitTest(_ p: NSPoint) -> NSView? { nil } }

    /// Where it is in its window, from the top left.
    @MainActor static func frame(_ name: String) -> CGRect? { place(name)?.frame }
    @MainActor static func place(_ name: String) -> (frame: CGRect, window: NSWindow)? {
        guard let v = views[name]?.compactMap(\.view).last(where: { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 0 }), let w = v.window else { return nil }
        let r = v.convert(v.bounds, to: nil), h = w.contentView?.bounds.height ?? w.frame.height
        return (CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height), w)
    }

    /// The text field it lies behind.
    @MainActor static func field(_ name: String) -> NSTextField? {
        guard let v = views[name]?.compactMap(\.view).last(where: { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }), let all = v.window?.contentView else { return nil }
        let r = v.convert(v.bounds, to: nil)
        func look(_ v: NSView) -> NSTextField? {
            if let f = v as? NSTextField, f.isEditable, f.convert(f.bounds, to: nil).intersects(r) { return f }
            for s in v.subviews { if let f = look(s) { return f } }
            return nil
        }
        return look(all)
    }

    /// Opens a menu under it.
    @MainActor static func open(_ items: [Menus.Item], under name: String) {
        guard let v = views[name]?.compactMap(\.view).last(where: { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }) else { return }
        let m = Menus.make(items)
        m.appearance = v.window?.effectiveAppearance
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: v)
    }
}

struct OverlayView: View {
    let model: AppModel
    /// Where the open bubble lies: around it the window can still be worked in.
    let place: (CGRect) -> Void
    /// Goes up when the window has a new size and the top bar has settled in it.
    @State private var settled = 0

    var body: some View {
        let panels = model.panels
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                switch panels.over {
                case .palette: dim { CommandPalette(model: model).padding(.top, max(56, g.size.height * 0.14)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
                case .shortcuts: dim { ShortcutSheet(model: model).frame(maxWidth: .infinity, maxHeight: .infinity) }
                case .captions: dim { CaptionsSheet(model: model).frame(maxWidth: .infinity, maxHeight: .infinity) }
                case .tour: TourView(tour: model.tour, size: g.size)
                case .agents: bubble("agents", 380, g.size) { AgentsView(model: model) }
                case .history: bubble("history", 340, g.size) { HistoryView(model: model) }
                case .exports: bubble("exports", 320, g.size) { ExportsView(model: model) }
                case .custom: bubble("custom", 268, g.size) { CustomFormat(model: model) }
                case nil: EmptyView()
                }
                if let q = panels.question { QuestionView(question: q) { panels.question = nil } }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .onChange(of: g.size) { DispatchQueue.main.async { settled += 1 } }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.13), value: panels.over)
        .animation(.easeOut(duration: 0.13), value: panels.question == nil)
    }

    /// Darkens the window and lets a click beside the content close it.
    private func dim<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        ZStack {
            Color.black.opacity(0.42).contentShape(Rectangle()).onTapGesture { model.panels.over = nil }
            content()
        }
        .transition(.opacity)
    }

    private func bubble<V: View>(_ anchor: String, _ width: CGFloat, _ size: CGSize, @ViewBuilder _ content: @escaping () -> V) -> some View {
        ZStack(alignment: .topLeading) { if let from = Anchor.frame(anchor) { Bubble(from: from, width: width, window: size, place: place, content: content).id(settled) } }
            .transition(.opacity)
    }
}

/// A panel that hangs from a button, with an arrow that points at it. It goes above the button when there is more room there.
struct Bubble<Content: View>: View {
    let from: CGRect
    let width: CGFloat
    let window: CGSize
    let place: (CGRect) -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        let below = from.maxY + 330 < window.height || from.midY < window.height / 2
        let x = min(max(10, from.midX - width / 2), max(10, window.width - width - 10))
        let room = below ? window.height - from.maxY - 24 : from.minY - 24
        VStack(spacing: 0) {
            if below { arrow(from.midX - x, up: true) }
            content()
                .frame(width: width)
                .frame(maxHeight: room, alignment: below ? .top : .bottom)
                .fixedSize(horizontal: false, vertical: true)
                .background(shape.fill(Theme.panel.ui))
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.edge.ui, lineWidth: 1))
                .background(GeometryReader { g in Color.clear.onAppear { place(g.frame(in: .global)) }.onChange(of: g.frame(in: .global)) { place(g.frame(in: .global)) } })
            if !below { arrow(from.midX - x, up: false) }
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.5), radius: 22, y: 9)
        .frame(width: width, height: below ? nil : from.minY - 3, alignment: .bottom)
        .offset(x: x, y: below ? from.maxY + 3 : 0)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    private func arrow(_ x: CGFloat, up: Bool) -> some View {
        Arrow().fill(Theme.panel.ui).overlay(Arrow(open: true).stroke(Theme.edge.ui, lineWidth: 1))
            .frame(width: 16, height: 8).rotationEffect(.degrees(up ? 0 : 180))
            .frame(maxWidth: .infinity, alignment: .leading).offset(x: min(max(14, x - 8), width - 30), y: up ? 1 : -1).zIndex(1)
    }

    private struct Arrow: Shape {
        var open = false
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.minX, y: r.maxY))
                p.addLine(to: CGPoint(x: r.midX - 1.5, y: r.minY + 1.2))
                p.addQuadCurve(to: CGPoint(x: r.midX + 1.5, y: r.minY + 1.2), control: CGPoint(x: r.midX, y: r.minY - 0.4))
                p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                if !open { p.closeSubpath() }
            }
        }
    }
}

/// Asks before something that can't be taken back with Undo. Return says yes, Escape no.
struct QuestionView: View {
    let question: Question
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.42).contentShape(Rectangle()).onTapGesture(perform: close)
            VStack(alignment: .leading, spacing: 8) {
                Text(question.title.typeset).font(Theme.font(14, 660).ui).foregroundStyle(Theme.text.ui).fixedSize(horizontal: false, vertical: true)
                Text(question.text.typeset).font(Theme.font(12, 450).ui).foregroundStyle(Theme.text2.ui).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let o = question.other { TextButton(o.button, style: o.danger ? .danger : .plain) { close(); o.action() } }
                    Spacer()
                    if !question.cancel.isEmpty { TextButton(question.cancel, action: close) }
                    TextButton(question.button, style: question.danger ? .danger : .accent) { close(); question.action() }
                }
                .padding(.top, 10)
            }
            .padding(20).frame(width: 372)
            .panelShape()
        }
        .transition(.opacity)
        .onAppear { Aloud.say("\(question.title.typeset) \(question.text.typeset)") }
    }
}

extension View {
    /// The top bar lies above what darkens the window, so its parts step back by themselves.
    func rests(_ on: Bool) -> some View { opacity(on ? 0.4 : 1).allowsHitTesting(!on).animation(.easeOut(duration: 0.13), value: on).unspoken(on) }

    /// Hides it from VoiceOver, or leaves it as it is. (Saying that it isn't hidden would bring out what is hidden inside it, too.)
    @ViewBuilder func unspoken(_ on: Bool) -> some View { if #available(macOS 15, *) { accessibilityHidden(true, isEnabled: on) } else { accessibilityHidden(on) } }

    /// The raised surface things over the window lie on.
    func panelShape(_ radius: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(Theme.panel.ui)).clipShape(shape).overlay(shape.strokeBorder(Theme.edge.ui, lineWidth: 1))
            .compositingGroup().shadow(color: .black.opacity(0.55), radius: 40, y: 18)
    }
}

/// What everything in the window lies on. While something darkens it, VoiceOver only finds what is on top.
final class RootView: NSView {
    weak var model: AppModel?
    override func accessibilityChildren() -> [Any]? {
        guard model?.panels.dimmed ?? false else { return super.accessibilityChildren() }
        return NSAccessibility.unignoredChildren(from: subviews.filter { $0 is OverlayHost || $0 is ToastHost })
    }
}

/// Lies over the whole window and lets everything through where there is nothing on it.
final class OverlayHost: NSHostingView<OverlayView> {
    private final class Spot { var rect = CGRect.zero }
    private let model: AppModel
    private let spot: Spot
    private var clicks: Any?

    init(_ model: AppModel) {
        self.model = model
        let spot = Spot()
        self.spot = spot
        super.init(rootView: OverlayView(model: model) { spot.rect = $0 })
        sizingOptions = []
        // A click beside a bubble closes it, and does what it would have done anyway.
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            if let self, let o = model.panels.over, !o.isModal, e.window === self.window, !self.covers(e.locationInWindow), !(Anchor.frame(o.rawValue)?.contains(self.fromTop(e.locationInWindow)) ?? false) { model.panels.over = nil }
            return e
        }
        Task { [weak model] in
            try? await Task.sleep(for: .seconds(2))
            await model?.palette.prepare()
        }
    }
    @available(*, unavailable) required init(rootView: OverlayView) { fatalError("made with a model") }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    private func fromTop(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x, y: (window?.contentView?.bounds.height ?? 0) - p.y) }
    private func covers(_ p: NSPoint) -> Bool { spot.rect.contains(fromTop(p)) }

    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let up = superview else { return nil }
        if model.panels.question != nil { return super.hitTest(p) }
        guard let o = model.panels.over else { return nil }
        return o.isModal || covers(up.convert(p, to: nil)) ? super.hitTest(p) : nil
    }

    /// Keys that belong to what is open. True when one was used.
    static func handle(_ e: NSEvent, _ m: AppModel) -> Bool {
        let p = m.panels
        if let q = p.question {
            switch Int(e.keyCode) {
            case 53: p.question = nil
            case 36, 76: p.question = nil; q.action()
            default: break
            }
            return e.modifierFlags.isDisjoint(with: .command)
        }
        guard let o = p.over else { return false }
        if o == .palette { return m.palette.handle(e) }
        if o == .tour { return m.tour.handle(e) }
        if o == .captions, [36, 76].contains(Int(e.keyCode)) { m.writeCaptions(); return true }
        let field = e.window?.firstResponder as? NSText, typing = field != nil
        // (In the shortcut sheet the first Escape empties the search, the second closes it.)
        if e.keyCode == 53, !typing || o == .shortcuts && field?.string.isEmpty ?? true { p.over = nil; return true }
        // Single letters mean nothing to the timeline behind it.
        return o.isModal && !typing && e.modifierFlags.isDisjoint(with: .command)
    }
}
