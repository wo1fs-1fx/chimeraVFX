import SwiftUI
import UniformTypeIdentifiers
import VFXCore
import VFXRender

/// Where everything comes from: the project's files, effects, transitions, titles, motion and looks. Cards that show what they do; the
/// pointer brings them to life, a double-click puts them on the selected clip.
struct LibraryView: View {
    let model: AppModel
    @State private var state: LibraryState
    @State private var dropping = false

    init(model: AppModel) { self.model = model; _state = State(initialValue: LibraryState(model)) }

    private var tab: PanelState.Library { state.tab }
    private var bare: Bool { tab == .media && !state.searching && model.project?.media.isEmpty ?? true }

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                LibraryTabs(state: state, named: g.size.width >= 312)
                HStack(spacing: 3) { QueryField(state: state).padding(.trailing, 2); LibraryTools(state: state) }.padding(.leading, 10).padding(.trailing, 7).padding(.bottom, 8)
                if tab != .looks || !state.shelves.isEmpty || state.searching { LibraryChips(state: state) }
                Line()
                if model.importing > 0 { ImportNote(count: model.importing) }
                if tab == .looks, !state.searching { LookMaker(state: state) }
                if bare { DropNote(state: state) }
                ZStack {
                    CardGridHost(state: state)
                    if state.shelves.isEmpty { NothingHere(state: state) }
                }
                .frame(maxHeight: .infinity)
                if let c = state.lead { Line(); DetailStrip(state: state, card: c) }
            }
        }
        .background(Theme.panel.ui)
        .overlay { if dropping { DropGlow() } }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { list in
            LibraryDrop.urls(list) { model.bring($0, state) }
            return true
        }
    }
}

/// Files that are being looked at.
private struct ImportNote: View {
    let count: Int
    var body: some View {
        HStack(spacing: 7) {
            ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
            Text("Looking at \(count) file\(count == 1 ? "" : "s")…").font(Theme.font(11, 520).ui).foregroundStyle(Theme.text2.ui)
            Spacer()
        }
        .padding(.horizontal, 12).frame(height: 28).background(Theme.wash.ui)
    }
}

/// An empty project: what to do first.
private struct DropNote: View {
    let state: LibraryState
    @State private var over = false
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 22, weight: .light)).foregroundStyle((over ? Theme.accent : Theme.text2).ui).padding(.bottom, 2)
            Text("Start with your files").font(Theme.font(13, 620).ui).foregroundStyle(Theme.text.ui)
            Text("Drop videos, pictures and sound here,\nor a whole folder.").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui).multilineTextAlignment(.center).lineSpacing(2)
            TextButton("Import Files…", style: .accent) { state.model.chooseMedia(state) }.padding(.top, 6)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 20)
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.well.faded(over ? 0.8 : 0.5).ui))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder((over ? Theme.accent.faded(0.6) : Theme.edge).ui, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.model.chooseMedia(state) }
        .onHover { over = $0 }
        .padding(10)
    }
}

/// Files are over the library: letting go adds them.
private struct DropGlow: View {
    var body: some View {
        ZStack {
            Theme.panel.faded(0.82).ui
            RoundedRectangle(cornerRadius: 9).fill(Theme.wash.ui).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.accent.ui, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))).padding(8)
            VStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 24, weight: .light)).foregroundStyle(Theme.accentBright.ui)
                Text("Add to Your Project").font(Theme.font(13, 640).ui).foregroundStyle(Theme.text.ui)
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
                    Text("Make a Look in ChimeraFX Studio").font(Theme.font(12, 600).ui).foregroundStyle(Theme.text.ui).lineLimit(1)
                    Text("Grades from ChimeraFX, the same in both apps.").font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text2.ui).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .bold)).foregroundStyle((over ? Theme.accentBright : Theme.text3).ui)
            }
            .padding(.horizontal, 10).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 7).fill((over ? Theme.hover : Theme.raised).ui))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder((over ? Theme.accent.faded(0.6) : Theme.edge).ui, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help("Grade the picture at the playhead. The look is kept here and put on the clip.")
        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
    }
}

/// Why the grid is empty, and where to go from there.
private struct NothingHere: View {
    let state: LibraryState
    var body: some View {
        if state.searching {
            let others = PanelState.Library.allCases.filter { state.hits[$0] ?? 0 > 0 }
            EmptyNote(symbol: "magnifyingglass", title: "Nothing like “\(state.query)” in \(state.tab.name)", text: others.isEmpty ? "Try another word: search looks at names, descriptions and what things are good for." : "There is something in \(others.map(\.name).joined(separator: ", ")).")
        } else {
            switch state.tab {
            case .looks: EmptyNote(symbol: "camera.filters", title: "No looks yet", text: "Make one in ChimeraFX Studio, or drop look files here.")
            default: EmptyNote(symbol: state.tab.symbol, title: "Nothing here", text: "This version comes without \(state.tab.name.lowercased()).")
            }
        }
    }
}

/// Files out of a drop, in the order they came.
enum LibraryDrop {
    static func urls(_ list: [NSItemProvider], _ done: @escaping @MainActor ([URL]) -> Void) {
        let all = DispatchGroup(), lock = NSLock()
        nonisolated(unsafe) var found: [Int: URL] = [:]
        for (i, p) in list.enumerated() where p.canLoadObject(ofClass: URL.self) {
            all.enter()
            _ = p.loadObject(ofClass: URL.self) { u, _ in
                if let u { lock.lock(); found[i] = u; lock.unlock() }
                all.leave()
            }
        }
        all.notify(queue: .main) { MainActor.assumeIsolated { let urls = found.sorted { $0.key < $1.key }.map(\.value); if !urls.isEmpty { done(urls) } } }
    }
}
