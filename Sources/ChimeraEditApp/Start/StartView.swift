import EditCore
import SwiftUI
import UniformTypeIdentifiers

/// What shows without a project: the family's sign and the quickest way in on the left; new and recent projects on the right.
struct StartView: View {
    let model: AppModel

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                Welcome(model: model).frame(width: min(430, max(320, g.size.width * 0.29)))
                Line(vertical: true)
                VStack(alignment: .leading, spacing: 0) {
                    NewProject(state: model.start, large: g.size.width > 1650)
                    RecentProjects(model: model, state: model.start)
                }
                .padding(.top, 58)
            }
        }
        .background(Theme.window.ui)
        .ignoresSafeArea()
    }
}

/// Holds the start screen and takes files that are dropped on it. (SwiftUI's own way knows nothing of files that other programs promise.)
final class StartBox: NSView {
    private let state: StartState
    private var inside: NSView?

    init(_ model: AppModel) {
        state = model.start
        super.init(frame: .zero)
        registerForDraggedTypes(Dragged.files)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    /// What it shows is made when it shows for the first time. Usually the last project opens by itself, and it doesn't.
    override func layout() {
        super.layout()
        if inside == nil, !isHidden, let model = state.model {
            let host = NSHostingView(rootView: StartView(model: model).tint(Theme.accent.ui))
            host.sizingOptions = []
            addSubview(host)
            inside = host
        }
        inside?.frame = bounds
    }
    override var isHidden: Bool { didSet { if !isHidden { needsLayout = true } } }

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        switch Dragged.load(s) { case .files?, .promised?: state.hovering = true; default: state.hovering = false }
        return draggingUpdated(s)
    }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { state.hovering ? .copy : [] }
    override func draggingExited(_ s: NSDraggingInfo?) { state.hovering = false }
    override func draggingEnded(_ s: NSDraggingInfo) { state.hovering = false }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        state.hovering = false
        switch Dragged.load(s) {
        case .files(let l)?: state.start(from: l)
        case .promised(let p)?: state.start(with: p)
        default: return false
        }
        return true
    }
}

/// The left side: sign, name, the main button, and whether agents can connect.
private struct Welcome: View {
    let model: AppModel

    var body: some View {
        let s = model.start, c = model.conversions.first
        GeometryReader { g in
            let mark = SignBoard.fit(g.size).mark
            ZStack(alignment: .top) {
                SignBoard(shows: s.hovering ? .arrow : .mark, busy: s.looking > 0 || c != nil, seen: model.seen)
                VStack(spacing: 0) {
                    (Text("chimera").foregroundStyle(Theme.text.ui) + Text("EDIT").foregroundStyle(Theme.accent.ui))
                        .font(Theme.font(mark.width * 0.133, 800, width: 125).ui).kerning(-0.4).fixedSize()
                    Group {
                        if let c {
                            // Files have long names, and how far it is must stay in sight.
                            VStack(spacing: 3) { Text("\(c.words)…").lineLimit(1).truncationMode(.middle); Text(c.percent).monospacedDigit() }
                        } else { Text(line).multilineTextAlignment(.center).lineSpacing(3) }
                    }
                    .font(Theme.font(13, 460).ui).foregroundStyle(Theme.text2.ui).frame(height: 40, alignment: .top).padding(.top, 9).padding(.horizontal, 28)
                    MainButton(title: c != nil ? "Stop" : (s.looking > 0 ? "Opening…" : "Start from Files…")) { if let c { c.stop() } else { s.chooseFiles() } }.disabled(s.looking > 0).padding(.top, 22)
                    Text("or drop them anywhere").font(Theme.font(11, 460).ui).foregroundStyle(Theme.text3.ui).padding(.top, 10).opacity(c == nil ? 1 : 0)
                }
                .padding(.top, mark.maxY + 46)
                AgentStrip(model: model).frame(maxHeight: .infinity, alignment: .bottom).padding(16)
            }
            .frame(width: g.size.width)
        }
        .background(Theme.void.ui)
    }

    private var line: String {
        let s = model.start
        if s.looking > 0 { return s.looking == 1 ? "Looking at the file…" : "Looking at \(s.looking) files…" }
        return s.hovering ? "Let go to start a project with this.\nIt takes the size of the first video." : "Edit, animate and add effects,\nby hand or together with AI agents."
    }
}

/// The one large button of the start screen.
private struct MainButton: View {
    let title: String
    let action: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Text(title).font(Theme.font(13.5, 660).ui).foregroundStyle(Theme.accentInk.ui).padding(.horizontal, 22).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill((over ? Theme.accentBright : Theme.accent).ui))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).onHover { over = $0 }.opacity(enabled ? 1 : 0.5)
        .help("Makes a project that fits the first video, with the files on its timeline")
    }
}

/// Gives way a little while it is pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.975 : 1).brightness(c.isPressed ? -0.06 : 0).animation(.easeOut(duration: 0.08), value: c.isPressed) }
}

private struct AgentStrip: View {
    let model: AppModel
    @State private var over = false

    var body: some View {
        let a = model.agents
        Button { model.panels.toggle(.agents) } label: {
            HStack(spacing: 10) {
                AgentNode(state: a.lamp, pitch: 5, last: model.seen ? a.last : nil)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(a.port != nil ? "AI agents can join in" : (a.failure != nil ? "AI agents can’t connect" : "AI agents are off")).font(Theme.font(12, 580).ui).foregroundStyle(Theme.text.ui)
                    Text(a.port != nil ? "Claude Code, scripts and local models" : (a.failure != nil ? "Something is in the way" : "No program can edit with you")).font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui)
                }
                Spacer(minLength: 4)
                Text("Set Up").font(Theme.font(11.5, 600).ui).foregroundStyle((over ? Theme.accentBright : Theme.accent).ui)
            }
            .lineLimit(1).padding(.horizontal, 12).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill((over ? Theme.raised : Theme.window).ui))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.edgeSoft.ui, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .background(Anchor("agents"))
        .help("How to let an AI agent edit with you")
    }
}

/// "New Project": frames in their true proportions. A click makes the project at once.
private struct NewProject: View {
    @Bindable var state: StartState
    /// There is room for larger frames.
    let large: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Heading("New Project")
                Spacer(minLength: 8)
                Segments($state.lines, [(1080, "1080p"), (2160, "4K")]).help("How large the frame is").environment(\.controlName, "Resolution")
                Segments($state.fps, state.rates).help("Frames a second").environment(\.controlName, "Frame Rate")
                Text("fps").font(Theme.font(11, 480).ui).foregroundStyle(Theme.text3.ui).padding(.leading, -3).accessibilityHidden(true)
            }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(FrameFormat.all) { f in
                    let s = f.size(lines: state.lines)
                    FormatCard(name: f.name, ratio: f.ratio, size: s, last: state.format == f.id, large: large) { state.create(f.id) }.help(f.use)
                    Spacer(minLength: 6)
                }
                FormatCard(name: "Custom", ratio: nil, size: (state.customWidth, state.customHeight), fresh: state.customWidth == 1920 && state.customHeight == 1080, last: state.format == "custom", large: large, open: state.model?.panels.over == .custom) { state.model?.panels.toggle(.custom) }
                    .background(Anchor("custom")).help("Any width, height and frame rate")
            }
        }
        // On a large display the frames stay together.
        .frame(maxWidth: large ? 1240 : .infinity, alignment: .leading)
        .padding(.horizontal, 36)
    }
}

/// The name of a part of the start screen.
struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Theme.font(15, 680, width: 106).ui).foregroundStyle(Theme.text.ui).lineLimit(1).accessibilityAddTraits(.isHeader) }
}

private struct FormatCard: View {
    let name: String
    /// nil for the custom format, which has a sign for its settings instead.
    let ratio: String?
    let size: (width: Int, height: Int)
    /// Nobody has set a size of their own yet.
    var fresh = false
    /// ⌘N makes this one.
    let last: Bool
    let large: Bool
    /// Its bubble is open.
    var open = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let f = frame, over = hovered || open
        Button(action: action) {
            VStack(spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LinearGradient(colors: [(over ? Theme.accentDeep.faded(0.55) : Theme.raised).ui, (over ? Theme.accentDeep.faded(0.3) : Theme.panel).ui], startPoint: .top, endPoint: .bottom))
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder((over ? Theme.accent : Theme.edge).ui, style: StrokeStyle(lineWidth: over ? 1.5 : 1, dash: ratio == nil && !over ? [4, 3] : []))
                    if let ratio { Text(ratio).font(Theme.font(12, 640, width: 104).ui).foregroundStyle((over ? Theme.text : Theme.text2).ui) } else {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 13, weight: .medium)).foregroundStyle((over ? Theme.text : Theme.text2).ui)
                    }
                }
                .frame(width: f.width, height: f.height)
                .frame(height: tallest, alignment: .bottom)
                HStack(spacing: 5) {
                    Text(name).font(Theme.font(12, 580).ui).foregroundStyle(Theme.text.ui)
                    if last { Text("⌘N").font(Theme.font(9.5, 560).ui).foregroundStyle(Theme.text3.ui) }
                }
                .padding(.top, 11)
                Text(verbatim: fresh ? "Any size" : "\(size.width) × \(size.height)").font((fresh ? Theme.font(10.5, 480) : Theme.digits(10.5)).ui).foregroundStyle(Theme.text3.ui).frame(height: 13).padding(.top, 3)
            }
            .lineLimit(1).fixedSize().contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).onHover { hovered = $0 }
        .accessibilityLabel(Text(verbatim: "New project, \(name), " + (fresh ? "any size" : "\(size.width) by \(size.height)")))
    }

    private var tallest: CGFloat { large ? 144 : 116 }

    /// All frames cover the same area, so none looks more important than another.
    private var frame: CGSize {
        let r = min(3.2, max(0.4, Double(max(1, size.width)) / Double(max(1, size.height)))), area = large ? 12600.0 : 8200
        var w = (area * r).squareRoot(), h = (area / r).squareRoot()
        let k = min(1, min((large ? 186 : 150) / w, Double(tallest) / h))
        w *= k; h *= k
        return CGSize(width: w.rounded(), height: h.rounded())
    }
}

/// Any width, height and frame rate.
struct CustomFormat: View {
    let model: AppModel
    @State private var window = WindowBox()

    var body: some View {
        let s = model.start
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom Format").font(Theme.font(13, 650).ui).foregroundStyle(Theme.text.ui)
            HStack(spacing: 8) {
                NumberField(Double(s.customWidth), range: 16...8192, step: 2, integer: true, width: 66) { v, _ in s.customWidth = Int(v) }.environment(\.controlName, "Width")
                Text("×").font(Theme.font(11, 500).ui).foregroundStyle(Theme.text3.ui)
                NumberField(Double(s.customHeight), range: 16...8192, step: 2, integer: true, width: 66) { v, _ in s.customHeight = Int(v) }.environment(\.controlName, "Height")
                IconButton("arrow.left.arrow.right", "Swap width and height") { (s.customWidth, s.customHeight) = (s.customHeight, s.customWidth) }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                NumberField(s.fps, range: 1...240, step: 0.25, unit: "fps", digits: 2, width: 66) { v, _ in s.fps = FrameRate(v).value }.environment(\.controlName, "Frame Rate")
                MenuField(width: 118) {
                    [23.976, 24, 25, 29.97, 30, 50, 59.94, 60, 120].map { f in .act("\(FrameRate(f).name) fps", on: FrameRate(f) == FrameRate(s.fps)) { s.fps = FrameRate(f).value } }
                } label: { Text("Common Rates").font(Theme.font(11, 520).ui).foregroundStyle(Theme.text.ui) }
                Spacer(minLength: 0)
            }
            if s.customWidth % 2 != 0 || s.customHeight % 2 != 0 {
                Text("Videos need even numbers: a pixel will be added when you export.").font(Theme.font(11, 450).ui).foregroundStyle(Theme.warn.ui).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                TextButton("Create Project", style: .accent) { s.create("custom") }
            }
            .padding(.top, 2)
        }
        .padding(16).background(WindowReader(box: window)).environment(\.hostWindow, window)
    }
}
