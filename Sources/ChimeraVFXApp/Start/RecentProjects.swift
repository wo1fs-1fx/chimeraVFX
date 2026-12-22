import SwiftUI
import VFXAgent
import VFXCore

/// The projects on this Mac.
struct RecentProjects: View {
    let model: AppModel
    @Bindable var state: StartState
    @FocusState private var searching: Bool
    @State private var window = WindowBox()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Heading("Projects")
                if let n = state.all?.count, n > 0 { Text(verbatim: state.search.isEmpty ? "\(n)" : "\(state.shown.count) of \(n)").font(Theme.digits(12).ui).foregroundStyle(Theme.text3.ui) }
                Spacer(minLength: 8)
                if let n = state.all?.count, n > 1 {
                    // With few projects it only shows once letters are typed.
                    let shows = n > 6 || searching || !state.search.isEmpty
                    MenuButton("arrow.up.arrow.down", "Sort projects", size: 26) { [.title("Sort By")] + StartState.Order.allCases.map { o in .act(o.title, on: state.order == o) { state.order = o } } }
                        .opacity(shows ? 1 : 0).allowsHitTesting(shows).accessibilityHidden(!shows)
                    SearchField("Search projects", text: $state.search).frame(width: 210).focused($searching).background(Anchor("projects"))
                        .onSubmit { if let p = state.picked ?? state.shown.first?.id { state.open(p) } }
                        .opacity(shows ? 1 : 0).allowsHitTesting(shows).accessibilityHidden(!shows)
                }
            }
            .frame(height: 26).padding(.horizontal, 36).padding(.top, 30)
            content
        }
        .background(WindowReader(box: window)).environment(\.hostWindow, window)
    }

    @ViewBuilder private var content: some View {
        let list = state.shown
        if state.all?.isEmpty ?? false, state.broken.isEmpty {
            FirstTime(state: state).padding(.horizontal, 36).padding(.top, 18).padding(.bottom, 36)
        } else if list.isEmpty, !state.search.isEmpty {
            EmptyNote(symbol: "magnifyingglass", title: "No project is called “\(state.search)”", text: "Press Escape to see all of them.")
        } else {
            ProjectGrid(list: list, model: model, state: state)
        }
    }
}

private struct ProjectGrid: View {
    let list: [ProjectInfo]
    let model: AppModel
    let state: StartState

    var body: some View {
        GeometryReader { g in
            let n = max(2, Int((g.size.width - 72 + 20) / 226))
            ScrollViewReader { scroll in
                // (As margins, so that a card that is scrolled to keeps clear of the edge.)
                ScrollView { cards(n) }.contentMargins(.top, 18, for: .scrollContent).contentMargins(.bottom, 36, for: .scrollContent)
                    .mask(VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14); Color.black })
                    // The arrow keys glide along. What is typed starts over at the top.
                    .onChange(of: [state.search, state.picked ?? ""]) { was, now in
                        guard let p = state.picked else { return }
                        withAnimation(was[0] == now[0] ? .easeOut(duration: 0.15) : nil) { scroll.scrollTo(p) }
                    }
                    .onChange(of: n, initial: true) { state.columns = n }
            }
        }
    }

    private func cards(_ n: Int) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 20), count: n), picked = state.picked, renaming = state.renaming
        return TimelineView(.everyMinute) { t in
            LazyVGrid(columns: columns, spacing: 22) {
                // What can't be opened comes first: it was somebody's work.
                if state.search.isEmpty { ForEach(state.broken) { p in BrokenCard(project: p, now: t.date, state: state) } }
                ForEach(list) { p in ProjectCard(project: p, picked: picked == p.id, renaming: renaming == p.id, now: t.date, model: model, state: state).id(p.id) }
            }
        }
            .padding(.horizontal, 36)
            // A click beside the cards lets go of the picked one.
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { state.picked = nil; state.renaming = nil })
    }
}

/// What the projects' place says before there are any.
private struct FirstTime: View {
    let state: StartState
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "film.stack").accessibilityHidden(true).font(.system(size: 26, weight: .light)).foregroundStyle(Theme.text3.ui).padding(.bottom, 4)
            Text("Your projects will be here").font(Theme.font(14, 620).ui).foregroundStyle(Theme.text2.ui)
            Text("Pick a format above, or drop videos, pictures and music anywhere in this window.\nEverything is saved by itself, on this Mac.")
                .font(Theme.font(12, 450).ui).foregroundStyle(Theme.text3.ui).multilineTextAlignment(.center).lineSpacing(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill((state.hovering ? Theme.wash : .clear).ui))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder((state.hovering ? Theme.accent : Theme.edge).ui, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .frame(maxHeight: 280).frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ProjectCard: View {
    let project: ProjectInfo
    // (Handed over: a card that looked it up would be drawn again with every letter that is typed.)
    let picked: Bool, renaming: Bool
    let now: Date
    let model: AppModel
    let state: StartState
    @State private var over = false
    @State private var tapped = Date.distantPast

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Poster(posters: state.posters, project: project)
                .overlay(alignment: .bottomTrailing) { if project.duration > 0 { Text(lengthText(project.duration)).font(Theme.digits(10, .medium).ui).foregroundStyle(.white).padding(.horizontal, 5).frame(height: 16).background(RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.62))).padding(7) } }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder((picked ? Theme.accent : (over ? Theme.accent.faded(0.55) : Theme.edgeSoft)).ui, lineWidth: picked ? 2 : 1))
            HStack(spacing: 5) {
                if renaming { field } else { Text(project.name).font(Theme.font(12.5, 590).ui).foregroundStyle((picked ? Theme.accentBright : Theme.text).ui).truncationMode(.middle) }
                Spacer(minLength: 0)
                if let who = state.posters.agents[project.id] { AgentNode(pitch: 3.4).help("\(who) worked on it last") }
                if over || picked, !renaming { MenuButton("ellipsis", "Rename, duplicate and more") { choices } }
            }
            .frame(height: 20).padding(.top, 8)
            Text(verbatim: "\(Ago.text(project.modified, now: now))  ·  \(project.width) × \(project.height)").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
        .help("Double-click to open")
        .onHover { over = $0 }
        .onTapGesture {
            // Two taps in a row open it; the first one shows at once.
            if Date().timeIntervalSince(tapped) < NSEvent.doubleClickInterval, picked { state.open(project.id) } else { state.pick(project.id); tapped = Date() }
        }
        .contextMenu { ForEach(Array(choices.enumerated()), id: \.offset) { _, c in if c.line { Divider() } else { Button(c.title) { c.run?() } } } }
        .onAppear { state.posters.want(project, model.store) }
        .onChange(of: project.modified) { state.posters.want(project, model.store) }
        .accessibilityElement(children: renaming ? .contain : .ignore).accessibilityLabel(renaming ? "" : spoken).accessibilityAddTraits(renaming ? [] : (picked ? [.isButton, .isSelected] : .isButton))
        .accessibilityAction { state.open(project.id) }
    }

    /// What can be done with it: on a right-click and behind the three dots.
    private var choices: [Menus.Item] {
        [.act("Open") { state.open(project.id) }, .line,
         .act("Rename") { state.picked = project.id; state.renaming = project.id }, .act("Duplicate") { state.duplicate(project.id) }, .act("Show in Finder") { state.reveal(project.id) }, .line,
         .act("Move to Trash…") { state.askToTrash(project.id) }]
    }

    private var spoken: String {
        let length = project.duration > 0 ? "\(lengthText(project.duration)) long" : "empty"
        return [project.name, length, "\(project.width) by \(project.height)", Ago.text(project.modified), state.posters.agents[project.id].map { "\($0) worked on it last" }].compactMap { $0 }.joined(separator: ", ")
    }

    private var field: some View {
        NameLine(project.name, Theme.font(12.5, 590)) { new in if let new { state.rename(project.id, new) } else { state.renaming = nil } }
            .padding(.horizontal, 5).frame(height: 20).well(true, radius: 5).padding(.leading, -5)
    }
}

/// A project that can't be opened. A click says why, and what can be done.
private struct BrokenCard: View {
    let project: ProjectProblem
    let now: Date
    let state: StartState
    @State private var over = false

    var body: some View {
        Button { state.explain(project) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Theme.well.ui.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 7) {
                            Image(systemName: project.isNewer ? "arrow.up.circle" : "exclamationmark.triangle").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.warn.ui)
                            Text("What Happened?").font(Theme.font(11, 560).ui).foregroundStyle((over ? Theme.text : Theme.text2).ui)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder((over ? Theme.warn : Theme.edgeSoft).ui, lineWidth: 1))
                Text(project.name).font(Theme.font(12.5, 590).ui).foregroundStyle(Theme.text.ui).truncationMode(.middle).frame(height: 20).padding(.top, 8)
                Text(verbatim: "\(project.isNewer ? "Needs a newer chimeraVFX" : "Can’t be opened")  ·  \(Ago.text(project.modified, now: now))").font(Theme.font(11, 450).ui).foregroundStyle(Theme.warn.ui)
            }
            .lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .contextMenu {
            Button("What Happened?") { state.explain(project) }
            Button("Show in Finder") { state.reveal(project.id) }
            Divider()
            Button("Move to Trash…") { state.askToTrash(project.id) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(project.name), \(project.isNewer ? "needs a newer chimeraVFX" : "can’t be opened")").accessibilityAddTraits(.isButton)
        .accessibilityAction { state.explain(project) }
    }
}

/// A project's picture in a wide frame. Pictures of other proportions lie on a soft copy of themselves.
private struct Poster: View {
    let posters: Posters
    let project: ProjectInfo

    var body: some View {
        let image = posters.images[project.id], shape = Double(max(1, project.width)) / Double(max(1, project.height))
        Color.clear.aspectRatio(16 / 9, contentMode: .fit)
            .background { if let image, abs(shape - 16 / 9) > 0.05 { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).blur(radius: 16, opaque: true).overlay(Color.black.opacity(0.5)) } else { Theme.well.ui } }
            .overlay {
                if let image { Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit) } else {
                    // Nothing to see in it yet: only its shape.
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.edge.ui, lineWidth: 1).aspectRatio(min(3, max(0.4, shape)), contentMode: .fit).padding(26)
                }
            }
            .clipped()
    }
}
