import AppKit
import SwiftUI

/// Short messages over the bottom of the window. A new one takes the place of the one before; the pointer on it keeps it there.
struct ToastView: View {
    let model: AppModel
    /// Where the message lies, so that everything around it can still be clicked.
    let place: (CGRect) -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if let t = model.toast {
                ToastCard(toast: t, close: { model.endToast() }, held: { model.toastHeld = $0 })
                    .background(GeometryReader { g in Color.clear.onAppear { place(g.frame(in: .global)) }.onChange(of: g.size) { place(g.frame(in: .global)) } })
                    .frame(maxWidth: 640)
                    .transition(.asymmetric(insertion: .offset(y: 10).combined(with: .opacity), removal: .scale(scale: 0.97).combined(with: .opacity)))
                    .id(t.id)
                    .onAppear { Aloud.say(t.text.typeset) }
            }
        }
        // (In Picture Only the transport lies there.)
        .padding(.bottom, model.viewer.fullScreen ? 66 : 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.18), value: model.toast)
    }
}

private struct ToastCard: View {
    let toast: AppModel.Toast
    let close: () -> Void
    let held: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                if toast.busy { ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 14, height: 14) }
                if toast.bad { Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true).font(.system(size: 11.5)).foregroundStyle(Theme.warn.ui) }
                Text(toast.text.typeset).font(Theme.font(12, 540).ui).foregroundStyle(Theme.text.ui).lineLimit(3).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                if let share = toast.share { Text("\(Int((share() * 100).rounded())) %").font(Theme.font(12, 540).ui).monospacedDigit().foregroundStyle(Theme.text2.ui).frame(minWidth: 38, alignment: .trailing) }
            }
            .allowsHitTesting(false)
            if !toast.buttons.isEmpty {
                HStack(spacing: 2) { ForEach(toast.buttons.indices, id: \.self) { i in LinkButton(toast.buttons[i].title) { close(); toast.buttons[i].run() } } }.padding(.trailing, -6)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, toast.buttons.isEmpty ? 9 : 5).frame(minHeight: 34)
        // A click on the message takes it away, but not beside its buttons.
        .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Theme.raised.ui).shadow(color: .black.opacity(0.5), radius: 14, y: 5).onTapGesture { if toast.buttons.isEmpty { close() } })
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Theme.edgeHover.faded(0.8).ui, lineWidth: 1).allowsHitTesting(false))
        .onHover(perform: held)
        .accessibilityElement(children: .contain)
    }
}

/// Tells people who work with VoiceOver what comes up without the keyboard going there: messages, questions, what the palette found.
@MainActor enum Aloud {
    static func say(_ s: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let w = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        NSAccessibility.post(element: w, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

extension String {
    /// With the apostrophes of print. The engine's messages have plain ones, which agents and scripts prefer.
    var typeset: String { contains("'") ? replacingOccurrences(of: "(?<=\\p{L})'(?=\\p{L})", with: "’", options: .regularExpression) : self }

    /// Without empty lines at the end. Return is how many finish what they type, and an empty last line pushes the others about.
    var withoutEmptyEnd: String { var s = self[...]; while s.last?.isNewline ?? false { s.removeLast() }; return String(s) }

    /// The first sentence, for lists with one line for each. The rest shows while the pointer rests on it.
    var gist: String {
        let l = split(whereSeparator: \.isNewline).first.map(String.init) ?? self
        let s = l.range(of: ". ").map { String(l[..<$0.lowerBound]) } ?? l
        return s.hasSuffix(".") || s.hasSuffix(":") ? String(s.dropLast()) : s
    }
}

/// Words that do something, without a box around them.
struct LinkButton: View {
    let title: String
    var symbol: String?
    var size: CGFloat = 12
    /// For what is rarely wanted.
    var quiet = false
    /// For what isn't as it should be.
    var warns = false
    let action: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    init(_ title: String, symbol: String? = nil, size: CGFloat = 12, quiet: Bool = false, warns: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.size = size; self.quiet = quiet; self.warns = warns; self.action = action
    }
    private var color: NSColor { quiet ? (over ? Theme.text : Theme.text2) : (warns ? (over ? Theme.text : Theme.warn) : (over ? Theme.accentBright : Theme.accent)) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: size - 1.5, weight: .semibold)) }
                Text(title).font(Theme.font(size, 620).ui).lineLimit(1).fixedSize()
            }
            .foregroundStyle(color.ui)
            .padding(.horizontal, 7).frame(height: size + 12)
            .background(RoundedRectangle(cornerRadius: 6).fill((over ? (quiet || warns ? Theme.hover.faded(0.7) : Theme.wash) : .clear).ui))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.opacity(enabled ? 1 : 0.4)
    }
}

/// Lies over the bottom of the window and takes clicks only on the message itself.
final class ToastHost: NSHostingView<ToastView> {
    private final class Spot { var rect = CGRect.zero }
    private let model: AppModel
    private let spot: Spot

    init(_ model: AppModel) {
        self.model = model
        let spot = Spot()
        self.spot = spot
        super.init(rootView: ToastView(model: model) { spot.rect = $0 })
        sizingOptions = []
    }
    @available(*, unavailable) required init(rootView: ToastView) { fatalError("made with a model") }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    override func hitTest(_ p: NSPoint) -> NSView? {
        guard model.toast != nil, let up = superview, let all = window?.contentView else { return nil }
        // SwiftUI counts from the window's top left corner.
        let q = up.convert(p, to: nil)
        return spot.rect.contains(CGPoint(x: q.x, y: all.bounds.height - q.y)) ? super.hitTest(p) : nil
    }
}
