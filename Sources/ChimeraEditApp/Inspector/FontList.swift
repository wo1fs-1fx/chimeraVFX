import AppKit
import EditCore
import EditRender
import SwiftUI

/// Every font family on this Mac, each written in its own letters. The one under the pointer is tried out in the viewer.
struct FontList: View {
    static let size = CGSize(width: 268, height: 430)
    let desk: Desk
    let ref: PropRef
    let spec: ParamSpec
    let now: String
    @State private var query = ""
    @State private var all: [String] = FontPictures.shared.names
    /// Where the arrow keys went.
    @State private var at: String?
    @State private var over: String?

    static func open(_ now: String, desk: Desk, ref: PropRef, spec: ParamSpec, at r: CGRect, of w: NSWindow?) {
        Flyout.shared.show("font \(ref)", beside: desk.colors.side(), at: r, of: w, size: size, typing: true, closed: { desk.tryOut(ref, nil) }) { FontList(desk: desk, ref: ref, spec: spec, now: now) }
    }

    private var recent: [String] { query.isEmpty ? Recent.fonts.list.filter { all.contains($0) } : [] }
    private var found: [String] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return all }
        // Families that start with what is typed come first.
        let hits = all.filter { $0.localizedCaseInsensitiveContains(q) }
        return hits.filter { $0.lowercased().hasPrefix(q.lowercased()) } + hits.filter { !$0.lowercased().hasPrefix(q.lowercased()) }
    }

    var body: some View {
        let recent = recent, found = found, here = at ?? (query.isEmpty ? nil : found.first)
        VStack(spacing: 0) {
            FindField(prompt: "Find a font", text: $query, move: { step($0, from: here, found) }, enter: { if let n = here { choose(n) } }).padding(10)
            Line()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !recent.isEmpty {
                            Label10("Recent", color: Theme.text3).padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 3)
                            ForEach(recent, id: \.self) { row($0, "recent " + $0, here) }
                            Label10("All", color: Theme.text3).padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 3)
                        }
                        ForEach(found, id: \.self) { row($0, $0, here) }
                    }
                    .padding(.vertical, 4)
                }
                .onAppear { show(scroll) }
                // (The first time, the fonts come a moment later.)
                .onChange(of: all) { show(scroll) }
                .onChange(of: at) { if let at { scroll.scrollTo(at) } }
            }
            .overlay { if found.isEmpty { Text(all.isEmpty ? "Looking at your fonts…" : "No font is called that").font(Theme.font(11.5, 480).ui).foregroundStyle(Theme.text3.ui) } }
        }
        .task { all = await FontPictures.shared.load() }
        .onChange(of: query) { at = nil }
    }

    /// The font there is now, in the middle of the list.
    private func show(_ scroll: ScrollViewProxy) { DispatchQueue.main.async { scroll.scrollTo(now, anchor: .center) } }

    private func row(_ n: String, _ id: String, _ here: String?) -> some View {
        Button { choose(n) } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.accent.ui).opacity(n == now ? 1 : 0).frame(width: 12)
                FontName(name: n)
                Spacer(minLength: 0)
            }
            .padding(.leading, 8).padding(.trailing, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill((n == here ? Theme.wash : (id == over ? Theme.hover.faded(0.6) : .clear)).ui).padding(.horizontal, 5))
            .contentShape(Rectangle())
        }
        .ownButton().id(id)
        .onHover { h in if h { over = id; tryOut(n) } else if over == id { over = nil; desk.tryOut(ref, nil) } }
        .accessibilityLabel(n)
    }

    private func step(_ by: Int, from here: String?, _ found: [String]) {
        guard !found.isEmpty else { return }
        let i = found.firstIndex(of: here ?? now) ?? -1
        at = found[min(max(0, i + by), found.count - 1)]
        if let at { tryOut(at) }
    }
    private func tryOut(_ n: String) { desk.tryOut(ref, .text(n)) }
    private func choose(_ n: String) {
        Recent.fonts.add(n)
        desk.tryOut(ref, nil)
        desk.set(ref, .text(n))
        Flyout.shared.close()
    }
}

/// A search field for popovers: it has the keyboard at once, and the arrow keys and Return go to the list below it.
struct FindField: View {
    let prompt: String
    @Binding var text: String
    var symbol = "magnifyingglass"
    let move: (Int) -> Void
    let enter: () -> Void
    /// What Escape does. Without it, it empties the field first and then closes the popover.
    var escape: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            if !symbol.isEmpty { Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.text3.ui) }
            Finder(text: $text, prompt: prompt, move: move, enter: enter, escape: escape).fixedSize(horizontal: false, vertical: true)
                // The field's own prompt stands lower than what is typed.
                .background(alignment: .leading) { if text.isEmpty { Text(prompt).font(Theme.font(12, 480).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).fixedSize().padding(.leading, 2) } }
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.text3.ui) }.ownButton().accessibilityLabel("Clear") }
        }
        .padding(.horizontal, 8).frame(height: 26).well(true)
    }

    private struct Finder: NSViewRepresentable {
        @Binding var text: String
        let prompt: String
        let move: (Int) -> Void
        let enter: () -> Void
        let escape: (() -> Void)?
        final class Field: NSTextField {
            override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { [weak self] in guard let self, let w = self.window else { return }; w.makeFirstResponder(self); (self.currentEditor() as? NSTextView)?.inOurColors() } }
        }
        final class Keeper: NSObject, NSTextFieldDelegate {
            var parent: Finder
            init(_ p: Finder) { parent = p }
            func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSTextField { parent.text = f.stringValue } }
            func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
                switch s {
                case #selector(NSResponder.moveDown(_:)): parent.move(1)
                case #selector(NSResponder.moveUp(_:)): parent.move(-1)
                case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): parent.move(10)
                case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): parent.move(-10)
                case #selector(NSResponder.insertNewline(_:)): parent.enter()
                case #selector(NSResponder.cancelOperation(_:)): if let e = parent.escape { e() } else if parent.text.isEmpty { Flyout.shared.close() } else { parent.text = "" }
                default: return false
                }
                return true
            }
        }
        func makeCoordinator() -> Keeper { Keeper(self) }
        func makeNSView(context: Context) -> Field {
            let f = Field()
            f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none; f.usesSingleLineMode = true; f.cell?.isScrollable = true
            f.font = Theme.font(12, 480); f.textColor = Theme.text
            f.setAccessibilityPlaceholderValue(prompt)
            f.delegate = context.coordinator
            return f
        }
        func updateNSView(_ f: Field, context: Context) { context.coordinator.parent = self; if f.stringValue != text { f.stringValue = text } }
    }
}

/// A family's name in its own letters. Until its picture is made, it shows in ours.
struct FontName: View {
    let name: String
    @State private var picture: CGImage?
    var body: some View {
        Group {
            if let i = picture ?? FontPictures.shared.cached(name) { Image(decorative: i, scale: 2).renderingMode(.template).foregroundStyle(Theme.text.ui) } else {
                Text(name).font(Theme.font(12.5, 480).ui).foregroundStyle(Theme.text2.ui).lineLimit(1)
            }
        }
        .task(id: name) { if FontPictures.shared.cached(name) == nil { picture = await FontPictures.shared.make(name) } }
    }
}

/// Names written in their own fonts, drawn away from the main thread: opening hundreds of fonts takes a while.
@MainActor
final class FontPictures {
    static let shared = FontPictures()
    private(set) var names: [String] = []
    private var pictures: [String: CGImage] = [:]
    private let queue = DispatchQueue(label: "chimeraedit.fonts", qos: .userInitiated)

    func cached(_ n: String) -> CGImage? { pictures[n] }

    func load() async -> [String] {
        if names.isEmpty { names = await withCheckedContinuation { c in queue.async { c.resume(returning: TextDrawing.fonts().map(\.name)) } } }
        return names
    }

    func make(_ n: String) async -> CGImage? {
        let i = await withCheckedContinuation { c in queue.async { c.resume(returning: FontPictures.draw(n, size: 14)) } }
        if let i { pictures[n] = i }
        return i
    }

    nonisolated private static func draw(_ name: String, size: Double) -> CGImage? {
        var font = Fonts.font(name, size: size)
        // Fonts of signs can't spell their own names.
        let letters = Array(name.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: letters.count)
        let marks = CTFontCopyTraits(font) as NSDictionary
        let symbolic = (marks[kCTFontSymbolicTrait] as? UInt32).map { CTFontSymbolicTraits(rawValue: $0).contains(.classMaskTrait) && $0 >> 28 == 12 } ?? false
        if symbolic || !CTFontGetGlyphsForCharacters(font, letters, &glyphs, letters.count) { font = Fonts.font("Archivo", size: 12.5, weight: 480) }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: NSColor.black]))
        var up: CGFloat = 0, down: CGFloat = 0
        let w = min(CTLineGetTypographicBounds(line, &up, &down, nil), 210)
        guard w > 0, let c = CGContext(data: nil, width: Int(w * 2 + 8), height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        // Letters of every font stand on the same line and in the middle of the row.
        let x = CTFontGetXHeight(font)
        c.textPosition = CGPoint(x: 1, y: 12 - min(x, 9) / 2)
        CTLineDraw(line, c)
        return c.makeImage()
    }
}

extension Fonts {
    /// A family for showing its name in it; nil while it hasn't been opened, so a row never waits for a font.
    @MainActor static func known(_ name: String) -> CTFont? {
        if let f = opened[name] { return f }
        let f = font(name, size: 12.5)
        opened[name] = f
        return f
    }
    @MainActor private static var opened: [String: CTFont] = [:]
}
