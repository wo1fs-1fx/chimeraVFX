import AppKit
import EditAgent
import EditCore
import SwiftUI

/// Left of the title: back to the projects, the library, undo and redo, import.
struct TopLeft: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 4) {
            // (The toolbar complains about items without a size.)
            Color.clear.frame(width: 1, height: 24).accessibilityHidden(true)
            if model.gist.id != nil {
                IconButton("square.grid.2x2", "All projects (⌘O)") { model.close() }
                IconButton("sidebar.left", "Library (⌥⌘1)", on: model.panels.showLibrary) { model.panels.showLibrary.toggle() }
                Line(vertical: true).frame(height: 14).padding(.horizontal, 4)
                HoldButton("arrow.uturn.backward", tip("Undo", "⌘Z", model.done.last), on: model.panels.over == .history) { model.undo() } hold: { model.panels.toggle(.history) }
                    .disabled(model.done.isEmpty && model.undone.isEmpty).background(Anchor("history"))
                IconButton("arrow.uturn.forward", tip("Redo", "⇧⌘Z", model.undone.last)) { model.redo() }.disabled(model.undone.isEmpty)
                Line(vertical: true).frame(height: 14).padding(.horizontal, 4)
                IconButton("plus", "Import videos, pictures and sound (⌘I)", glyph: 13) { model.chooseFiles() }
            }
        }
        .padding(.horizontal, 4).rests(model.panels.dimmed)
    }

    private func tip(_ word: String, _ key: String, _ s: AppModel.Step?) -> String {
        var what = word
        if let s { what += " \(s.name.gist.typeset)" }
        if let who = s?.who { what += " by \(who)" }
        what += " (\(key))"
        return word == "Undo" ? "\(what)\nHold for the history" : what
    }
}

/// A button that does something else while it is held down, or with a right-click.
struct HoldButton: View {
    let symbol: String
    let help: String
    let on: Bool
    let click: () -> Void
    let hold: () -> Void
    @State private var over = false
    @State private var down = false
    @Environment(\.isEnabled) private var enabled

    init(_ symbol: String, _ help: String, on: Bool = false, click: @escaping () -> Void, hold: @escaping () -> Void) { self.symbol = symbol; self.help = help; self.on = on; self.click = click; self.hold = hold }

    var body: some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .medium))
            .foregroundStyle((on ? Theme.accent : (over ? Theme.text : Theme.text2)).ui)
            .frame(width: 24, height: 24)
            .overlay(alignment: .bottomTrailing) { Image(systemName: "arrowtriangle.down.fill").font(.system(size: 4)).foregroundStyle((over ? Theme.text2 : Theme.text3).ui).padding(3) }
            .background(RoundedRectangle(cornerRadius: 6).fill((on ? Theme.wash : (down ? Theme.hover : (over ? Theme.hover.faded(0.7) : .clear))).ui))
            .opacity(enabled ? 1 : 0.35)
            .overlay { if enabled { Pad(click: click, hold: hold) { down = $0 } } }
            .onHover { over = $0 }
            .help(help).accessibilityElement().accessibilityLabel(help).accessibilityAddTraits(.isButton).accessibilityAction(.default, click)
    }

    private struct Pad: NSViewRepresentable {
        let click: () -> Void, hold: () -> Void, down: (Bool) -> Void
        func makeNSView(context: Context) -> PadView { PadView() }
        func updateNSView(_ v: PadView, context: Context) { v.pad = self }
    }
    private final class PadView: NSView {
        var pad: Pad?
        private var timer: DispatchWorkItem?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) {
            pad?.down(true)
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.timer = nil; self?.pad?.down(false); self?.pad?.hold() } }
            timer = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: w)
        }
        override func mouseUp(with e: NSEvent) {
            guard let t = timer else { return }
            t.cancel(); timer = nil
            pad?.down(false)
            if bounds.contains(convert(e.locationInWindow, from: nil)) { pad?.click() }
        }
        /// The toolbar keeps right-clicks to itself, so they are caught on their way.
        private var watch: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch.map(NSEvent.removeMonitor)
            watch = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] e in
                guard let self, e.window === self.window, self.bounds.contains(self.convert(e.locationInWindow, from: nil)) else { return e }
                self.pad?.hold()
                return nil
            }
        }
    }
}

/// The project's name; inside nested compositions, the way back out.
struct TopTitle: View {
    let model: AppModel

    var body: some View {
        let g = model.gist
        if g.id != nil {
            HStack(spacing: 0) {
                if let why = model.saveProblem {
                    LinkButton("Not saved", symbol: "exclamationmark.triangle.fill", size: 11, warns: true) { model.whenSaved {} }.padding(.trailing, 2).help("\(why.typeset) Click to try again.")
                } else {
                    Circle().fill((model.unsaved ? Theme.warn : .clear).ui).frame(width: 5, height: 5).padding(.trailing, 6).help(model.unsaved ? "Not saved yet. That happens by itself in a moment." : "").accessibilityElement().accessibilityLabel("Not saved yet").accessibilityAddTraits(.isStaticText).accessibilityHidden(!model.unsaved)
                }
                ProjectName(model: model, name: g.name)
                ForEach(Array(g.path.enumerated()), id: \.offset) { i, name in
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.text3.ui).padding(.horizontal, 4)
                    Crumb(name: name, here: i == g.path.count - 1) { model.leave(to: i + 1) }
                }
                FormatNote(text: "\(g.width) × \(g.height)  ·  \(g.rate.name) fps") { model.showFormat() }.padding(.leading, 9)
            }
            .lineLimit(1).padding(.horizontal, 8).rests(model.panels.dimmed)
        } else { Color.clear.frame(width: 1, height: 24).accessibilityHidden(true) }
    }
}

/// The name in the title bar: a click renames it, the arrow opens what can be done with the project.
private struct ProjectName: View {
    let model: AppModel
    let name: String
    @State private var over = false

    var body: some View {
        let inside = !model.gist.path.isEmpty
        if model.panels.renaming {
            NameLine(name, Theme.font(13, 640)) { new in if let new { model.renameProject(new) } else { model.panels.renaming = false } }
                .frame(width: 230).padding(.horizontal, 5).frame(height: 24).well(true, radius: 6)
        } else {
            HStack(spacing: 0) {
                Button { if inside { model.leave(to: 0) } else { model.panels.renaming = true } } label: {
                    Text(name).font(Theme.font(13, 640).ui).foregroundStyle((inside && !over ? Theme.text2 : Theme.text).ui).truncationMode(.middle).frame(maxWidth: 250).fixedSize(horizontal: name.count < 28, vertical: false)
                        .padding(.leading, 7).frame(height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(inside ? "Back to the main timeline" : "Click to rename")
                Button { Anchor.open(menu, under: "project") } label: { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle((over ? Theme.text2 : Theme.text3).ui).frame(width: 20, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Project Menu")
            }
            .background(RoundedRectangle(cornerRadius: 6).fill((over ? Theme.hover.faded(0.6) : .clear).ui)).background(Anchor("project"))
            .onHover { over = $0 }
        }
    }

    private var menu: [Menus.Item] {
        guard let p = model.project else { return [] }
        let clips = p.comps.reduce(0) { $0 + $1.clips.count }, files = p.media.count
        return [
            .title("\(clips == 1 ? "1 clip" : "\(clips) clips"), \(files == 1 ? "1 file" : "\(files) files"), \(lengthText(p.mainComp.duration)) long"),
            .act("Rename") { model.panels.renaming = true },
            .act("Duplicate") { model.duplicateProject() },
            .act("Show in Finder") { model.revealProject() },
            .line,
            .act("Close Project") { model.close() },
        ]
    }
}

/// A name while it is typed. Whatever ends typing, except for Escape, takes it over at once: closing the project or quitting doesn't lose it.
struct NameLine: View {
    private let font: NSFont, align: NSTextAlignment, prompt: String
    private let done: (String?) -> Void
    @State private var text: String
    init(_ name: String, _ font: NSFont, align: NSTextAlignment = .left, prompt: String = "", done: @escaping (String?) -> Void) { self.font = font; self.align = align; self.prompt = prompt; self.done = done; _text = State(initialValue: name) }

    var body: some View {
        TypeLine(text: $text, font: font, align: align, prompt: prompt) { how in done(how == .escape ? nil : text) }.fixedSize(horizontal: false, vertical: true).accessibilityLabel("Name")
    }
}

private struct Crumb: View {
    let name: String
    let here: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) { Text(name).font(Theme.font(13, here ? 640 : 560).ui).foregroundStyle((here || over ? Theme.text : Theme.text2).ui).truncationMode(.middle).frame(maxWidth: 150).fixedSize(horizontal: name.count < 18, vertical: false).frame(height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain).onHover { over = $0 }.allowsHitTesting(!here).help("Back to “\(name)”")
    }
}

private struct FormatNote: View {
    let text: String
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(verbatim: text).font(Theme.digits(11).ui).foregroundStyle((over ? Theme.text2 : Theme.text3).ui).fixedSize().frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help("Size, frame rate and background (⌘J)")
    }
}

/// Right of the title: agents, inspector, export.
struct TopRight: View {
    let model: AppModel

    var body: some View {
        let panels = model.panels, dim = panels.dimmed
        HStack(spacing: 8) {
            Color.clear.frame(width: 1, height: 24).accessibilityHidden(true)
            if model.gist.id != nil {
                // (The tour points at it.)
                AgentPill(model: model).rests(dim && !(panels.over == .tour && model.tour.stop.area == "agents"))
                IconButton("sidebar.right", "Inspector (⌥⌘2)", on: panels.showInspector) { panels.showInspector.toggle() }.rests(dim)
                ExportButton(model: model).rests(dim)
            } else if !model.exports.running.isEmpty { ExportButton(model: model).rests(dim) }
        }
        .padding(.horizontal, 4)
    }
}

private struct AgentPill: View {
    let model: AppModel
    @State private var over = false
    var body: some View {
        let a = model.agents, open = model.panels.over == .agents
        Button { model.panels.toggle(.agents) } label: {
            HStack(spacing: 5) {
                AgentNode(state: a.lamp, pitch: 4.4, last: model.seen ? a.last : nil)
                Text("Agents").font(Theme.font(12, 560).ui).foregroundStyle((over || open ? Theme.text : Theme.text2).ui)
            }
            .padding(.leading, 6).padding(.trailing, 11).frame(height: 24)
            .background(Capsule().fill((over || open ? Theme.hover : Theme.raised).ui)).overlay(Capsule().strokeBorder((open ? Theme.accent.faded(0.6) : Theme.edge).ui))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { over = $0 }.background(Anchor("agents"))
        .help(a.failure ?? (a.port == nil ? "Agents are switched off" : "What AI agents are doing, and how to connect one")).accessibilityValue(a.port == nil ? "Off" : "On")
    }
}

/// "Export"; while something is exported, how far it is. It keeps its width, so nothing around it moves.
private struct ExportButton: View {
    let model: AppModel
    @State private var over = false

    var body: some View {
        let q = model.exports
        ZStack {
            if let j = q.running.first {
                Button { model.panels.toggle(.exports) } label: {
                    HStack(spacing: 7) {
                        Ring(value: j.progress, size: 13)
                        Text("\(Int(j.progress * 100)) %").font(Theme.digits(11.5, .medium).ui).foregroundStyle(Theme.text.ui)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 7).fill((over ? Theme.hover : Theme.raised).ui)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.accent.faded(0.45).ui, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).onHover { over = $0 }.help("Exporting “\(j.name)”").accessibilityLabel("Exporting “\(j.name)”, \(Int(j.progress * 100)) percent")
            } else {
                TextButton("Export", symbol: "square.and.arrow.up", style: .accent, height: 24) { model.panels.showExport = true }.disabled(model.gist.isEmpty)
                    .help(model.gist.isEmpty ? "There is nothing on the timeline yet" : "Make a video of it (⌘E)")
            }
        }
        .frame(width: 84, height: 24).background(Anchor("exports"))
    }
}

/// A ring that fills.
struct Ring: View {
    let value: Double
    var size: CGFloat = 14
    var line: CGFloat = 2.2
    var body: some View {
        ZStack {
            Circle().stroke(Theme.edgeHover.ui, lineWidth: line)
            Circle().trim(from: 0, to: max(0.02, min(1, value))).stroke(Theme.accent.ui, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size).animation(.linear(duration: 0.2), value: value)
    }
}

// MARK: The history

/// The last steps with who made them, newest on top; what was undone lies above, dimmed. A click goes to the project as it was right after that
/// step. Below them, how the project was before it was opened, and at times since then.
struct HistoryView: View {
    let model: AppModel
    /// nil until they have been read.
    @State private var versions: [Version]?

    var body: some View {
        let back = Array(model.done.suffix(40)), ahead = model.undone, first = model.done.count - back.count, steps = ahead.count + back.count + (first == 0 ? 1 : 0)
        // Who asked for them reads when there will be some.
        let old = versions ?? [], none = versions == [] && model.panels.toVersions
        VStack(alignment: .leading, spacing: 0) {
            Label10("History").padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 7)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(ahead.indices, id: \.self) { i in HistoryRow(name: ahead[i].name, who: ahead[i].who, state: .ahead) { model.travel(-(ahead.count - i)) } }
                        ForEach(back.indices.reversed(), id: \.self) { i in HistoryRow(name: back[i].name, who: back[i].who, state: i == back.count - 1 ? .here : .back) { model.travel(back.count - 1 - i) }.id(i == back.count - 1 ? "here" : "\(i)") }
                        if first == 0 { HistoryRow(name: "Opened", who: nil, state: back.isEmpty ? .here : .back) { model.travel(back.count) } }
                        if !old.isEmpty || none {
                            Label10("Earlier Versions").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 5).id("versions")
                            ForEach(old) { v in VersionRow(version: v) { model.goBack(to: v) } }
                            if none { Text("None yet. One is kept every ten minutes while you work.").font(Theme.font(12, 450).ui).foregroundStyle(Theme.text3.ui).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: 25) }
                        }
                    }
                    .padding(.horizontal, 6).padding(.bottom, 6)
                }
                .frame(height: min(364, CGFloat(steps + old.count + (none ? 1 : 0)) * 26 + (old.isEmpty && !none ? 6 : 36)))
                .onAppear { if ahead.count > 6 { scroll.scrollTo("here", anchor: .center) } }
                .onChange(of: versions) { was, _ in if was?.isEmpty ?? true, model.panels.toVersions { scroll.scrollTo("versions", anchor: .top) } }
            }
        }
        // (Again after every step: going back keeps what was there as a version, too.)
        .task(id: model.done.count) {
            guard let id = model.project?.id else { return }
            versions = await Task.detached { [store = model.store] in AppModel.versions(id, store) }.value
        }
        .onDisappear { model.panels.toVersions = false }
    }
}

private struct VersionRow: View {
    let version: Version
    let action: () -> Void
    @State private var over = false

    var body: some View {
        let h = version.head, by = h.who.isEmpty ? "" : " by \(h.who)"
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "clock").font(.system(size: 9.5, weight: .medium)).foregroundStyle((over ? Theme.accent : Theme.text3).ui).frame(width: 10)
                Text(Ago.moment(h.at)).font(Theme.font(12, 500).ui).foregroundStyle((over ? Theme.text : Theme.text2).ui)
                Spacer(minLength: 6)
                if !h.who.isEmpty { Text(h.who).font(Theme.font(10.5, 540).ui).foregroundStyle(Theme.accent.ui) }
                Text(verbatim: "\(clipsText(h.clips))  ·  \(lengthText(h.duration))").font(Theme.font(10.5, 480).ui).monospacedDigit().foregroundStyle(Theme.text3.ui)
            }
            .lineLimit(1).padding(.horizontal, 7).frame(height: 25)
            .background(RoundedRectangle(cornerRadius: 6).fill((over ? Theme.hover.faded(0.7) : .clear).ui))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .help("Goes back to how it was then\(h.what.isEmpty ? "" : ", after “\(h.what.gist.typeset)”\(by)"). Undo brings back what is there now.")
    }
}

private struct HistoryRow: View {
    enum State { case ahead, here, back }
    let name: String
    let who: String?
    let state: HistoryRow.State
    let action: () -> Void
    @SwiftUI.State private var over = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill((state == .here ? Theme.accent : (over ? Theme.edgeHover : Theme.edge)).ui).frame(width: 6, height: 6)
                Text(name.gist.typeset).font(Theme.font(12, state == .here ? 620 : 500).ui).foregroundStyle((state == .here ? Theme.text : (state == .ahead ? Theme.text3 : (over ? Theme.text : Theme.text2))).ui)
                Spacer(minLength: 6)
                if let who { Text(who).font(Theme.font(10.5, 540).ui).foregroundStyle(Theme.accent.faded(state == .ahead ? 0.5 : 1).ui) }
            }
            .lineLimit(1).truncationMode(.tail).padding(.horizontal, 9).frame(height: 25)
            .background(RoundedRectangle(cornerRadius: 6).fill((state == .here ? Theme.wash : (over ? Theme.hover.faded(0.7) : .clear)).ui))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help(who.map { "\(name.typeset)\nBy \($0)" } ?? name.typeset)
    }
}

extension AppModel {
    /// Several steps back (or ahead, when less than 0) in one go.
    func travel(_ steps: Int) {
        guard steps != 0 else { return }
        for _ in 0..<abs(steps) { if steps > 0 { undo() } else { redo() } }
        // (What agents did is a sentence, often with names in quotes.)
        say(done.last.map { let n = $0.name.gist.typeset; return n.contains("“") ? "Now at: \(n)" : "Now at “\(n)”" } ?? "Back to how it was opened")
    }
}
