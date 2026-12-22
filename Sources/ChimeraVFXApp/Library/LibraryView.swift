import AppKit
import SwiftUI
import VFXCore
import VFXRender

/// Where everything comes from: the project's files, effects, transitions, titles, motion and looks. Cards that show what they do; the
/// pointer brings them to life, a double-click puts them on the selected clip.
struct LibraryView: NSViewRepresentable {
    let model: AppModel
    func makeNSView(context: Context) -> LibraryBox { LibraryBox(LibraryState(model)) }
    func updateNSView(_ v: LibraryBox, context: Context) {}
}

/// The panel's own view: it takes files that are dropped anywhere on it.
final class LibraryBox: NSView {
    private let state: LibraryState
    private let inside: NSHostingView<LibraryRoot>

    init(_ s: LibraryState) {
        state = s
        inside = Host(rootView: LibraryRoot(state: s))
        super.init(frame: .zero)
        inside.sizingOptions = []
        addSubview(inside)
        registerForDraggedTypes(Dragged.files)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    private final class Host: NSHostingView<LibraryRoot> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

    override func layout() { super.layout(); inside.frame = bounds }

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        switch Dragged.load(s) {
        case .files(let l)?: state.dropping = l.allSatisfy(LibraryState.isLook) ? "Add to Your Looks" : "Add to Your Project"
        case .promised?: state.dropping = "Add to Your Project"
        default: state.dropping = nil
        }
        return draggingUpdated(s)
    }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { state.dropping == nil ? [] : .copy }
    override func draggingExited(_ s: NSDraggingInfo?) { state.dropping = nil }
    override func draggingEnded(_ s: NSDraggingInfo) { state.dropping = nil }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        state.dropping = nil
        switch Dragged.load(s) {
        case .files(let l)?: state.model.bring(l)
        case .promised(let p)?: state.model.wait(for: p) { [state] in state.model.bring($0) }
        default: return false
        }
        return true
    }
}

struct LibraryRoot: View {
    let state: LibraryState

    private var model: AppModel { state.model }
    private var tab: PanelState.Library { state.tab }
    private var bare: Bool { tab == .media && !state.searching && model.gist.media.isEmpty }

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                LibraryTabs(state: state, named: g.size.width >= 312)
                HStack(spacing: 3) { QueryField(state: state).padding(.trailing, 2); LibraryTools(state: state) }.padding(.leading, 10).padding(.trailing, 7).padding(.bottom, 8)
                if tab != .looks || !state.shelves.isEmpty || state.searching { LibraryChips(state: state, most: max(121, g.size.height * 0.34), low: g.size.height < 430) }
                if tab == .looks, !state.searching { LookMaker(state: state) }
                Line()
                if model.importing + model.conversions.count > 0 { WorkNote(state: state) }
                if bare { DropNote(state: state).fixedSize(horizontal: false, vertical: true) }
                let note = state.searching ? CommandWords.missing(state.query) : nil
                if let note { SearchNote(text: note).padding(.horizontal, 13); Line() }
                if !state.commands.isEmpty {
                    VStack(spacing: 0) { ForEach(state.commands) { CommandRow(state: state, command: $0) } }.padding(5)
                    Line()
                }
                ZStack {
                    CardGridHost(state: state)
                    if state.shelves.isEmpty, note == nil { NothingHere(state: state) }
                }
                .frame(maxHeight: .infinity)
                if let c = state.lead, c.id != state.passing { Line(); DetailStrip(state: state, card: c) }
            }
        }
        .background(Theme.panel.ui)
        .overlay { if let d = state.dropping { DropGlow(text: d) } }
        .tint(Theme.accent.ui)
    }
}

/// What was looked for is in the menus: there is no effect for slow motion, but a command. A click does it.
private struct CommandRow: View {
    let state: LibraryState
    let command: CommandList.Entry
    @State private var over = false

    var body: some View {
        Button { state.run(command) } label: {
            HStack(spacing: 7) {
                Image(systemName: command.symbol).font(.system(size: 11)).foregroundStyle((over ? Theme.text : Theme.text2).ui).frame(width: 16)
                Text(command.title).font(Theme.font(12, 560).ui).foregroundStyle(Theme.text.ui).lineLimit(1).layoutPriority(1)
                Text(command.detail).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui).lineLimit(1)
                Spacer(minLength: 0)
                Text(command.keys.joined()).font(Theme.font(11, 520).ui).foregroundStyle(Theme.text2.ui).fixedSize()
            }
            .padding(.horizontal, 7).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 5).fill((over ? Theme.hover : .clear).ui))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help("This is a command, not something in the library. A click does it")
    }
}

/// What is being done with new files. What is over in a moment isn't worth moving everything down for.
private struct WorkNote: View {
    let state: LibraryState
    @State private var lasts = false

    var body: some View {
        let m = state.model, c = m.conversions.first, n = m.importing
        if lasts || c != nil {
            HStack(spacing: 7) {
                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                Text(c?.words ?? "Looking at \(n) file\(n == 1 ? "" : "s")…").font(Theme.font(11, 520).ui).foregroundStyle(Theme.text2.ui).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let c {
                    Text(c.percent).font(Theme.digits(11, .medium).ui).foregroundStyle(Theme.text2.ui)
                    IconButton("xmark", "Stop converting", size: 20, glyph: 9) { c.stop() }.padding(.trailing, -5)
                }
            }
            .padding(.horizontal, 12).frame(height: 28).background(Theme.wash.ui)
            .overlay(alignment: .bottomLeading) { if let c { GeometryReader { g in Theme.accent.ui.frame(width: g.size.width * c.whole) }.frame(height: 2) } }
        } else { Color.clear.frame(height: 0).task { try? await Task.sleep(nanoseconds: 350_000_000); lasts = true } }
    }
}

/// An empty project: what to do first.
private struct DropNote: View {
    let state: LibraryState
    @State private var over = false
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down.on.square").accessibilityHidden(true).font(.system(size: 22, weight: .light)).foregroundStyle((over ? Theme.accent : Theme.text2).ui).padding(.bottom, 2)
            Text("Start with your files").font(Theme.font(13, 620).ui).foregroundStyle(Theme.text.ui)
            Text("Drop videos, pictures and sound here,\nor a whole folder.").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui).multilineTextAlignment(.center).lineSpacing(2)
            TextButton("Import Files…", style: .accent) { state.model.chooseFiles() }.padding(.top, 6)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 20)
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.well.faded(over ? 0.8 : 0.5).ui))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder((over ? Theme.accent.faded(0.6) : Theme.edge).ui, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.model.chooseFiles() }
        .onHover { over = $0 }
        .padding(10)
    }
}

/// Files are over the library: letting go adds them.
private struct DropGlow: View {
    let text: String
    var body: some View {
        ZStack {
            Theme.panel.faded(0.82).ui
            RoundedRectangle(cornerRadius: 9).fill(Theme.wash.ui).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.accent.ui, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))).padding(8)
            VStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down.on.square").accessibilityHidden(true).font(.system(size: 24, weight: .light)).foregroundStyle(Theme.accentBright.ui)
                Text(text).font(Theme.font(13, 640).ui).foregroundStyle(Theme.text.ui)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The way into ChimeraFX Studio, over the looks.
private struct LookMaker: View {
    let state: LibraryState
    @State private var over = false
    var body: some View {
        Button { state.openStudio(nil) } label: {
            HStack(spacing: 9) {
                Image(systemName: "camera.filters").font(.system(size: 15, weight: .regular)).foregroundStyle(Theme.accentBright.ui).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    first("Make a Look in ChimeraFX Studio", or: "Make a Look").font(Theme.font(12, 600).ui).foregroundStyle(Theme.text.ui)
                    first("Grades from ChimeraFX, the same in both apps.", or: "in ChimeraFX Studio").font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text2.ui)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .bold)).foregroundStyle((over ? Theme.accentBright : Theme.text3).ui)
            }
            .padding(.horizontal, 10).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 7).fill((over ? Theme.hover : Theme.raised).ui))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder((over ? Theme.accent.faded(0.6) : Theme.edge).ui, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help("Grade the picture at the playhead. Apply puts the look on the clip, Save keeps it here.")
        .padding(.horizontal, 10).padding(.top, 1).padding(.bottom, 9)
    }

    /// The long words where there is room for them.
    private func first(_ long: String, or short: String) -> some View { ViewThatFits(in: .horizontal) { Text(long).lineLimit(1); Text(short).lineLimit(1) } }
}

/// Why the grid is empty, and where to go from there.
private struct NothingHere: View {
    let state: LibraryState
    var body: some View {
        if state.searching {
            let others = PanelState.Library.allCases.filter { state.hits[$0] ?? 0 > 0 }.map(\.name), some = others.dropLast().joined(separator: ", ")
            VStack(spacing: 0) {
                EmptyNote(symbol: "magnifyingglass", title: "Nothing like “\(state.query)” in \(state.tab.name)",
                          text: others.isEmpty ? (state.commands.isEmpty ? "Try another word: search looks at names, descriptions and what things are good for." : "But the menus have something: see above.") : "There is something in \(some.isEmpty ? "" : some + " and ")\(others.last ?? "").")
                    .fixedSize(horizontal: false, vertical: true)
                if state.commands.isEmpty, state.tab == .effects || state.tab == .transitions {
                    TextButton("Ask an Agent to Make It", symbol: "sparkles") { state.askForIt() }
                        .help("Copies a request for your AI agent. What it writes shows up here")
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            switch state.tab {
            case .looks: EmptyNote(symbol: "camera.filters", title: "No looks yet", text: "Make one in ChimeraFX Studio, or drop look files here.")
            default: EmptyNote(symbol: state.tab.symbol, title: "Nothing here", text: "This version comes without \(state.tab.name.lowercased()).")
            }
        }
    }
}
