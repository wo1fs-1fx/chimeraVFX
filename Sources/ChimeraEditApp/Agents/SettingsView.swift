import AppKit
import EditAgent
import EditCore
import EditRender
import SwiftUI

/// The settings window: a few things in five groups. Everything applies at once.
struct SettingsView: View {
    let model: AppModel
    @State private var window = WindowBox()

    var body: some View {
        let p = model.panels
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(PanelState.Settings.allCases, id: \.self) { s in SettingsTab(tab: s, on: p.settings == s) { p.settings = s } }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.top, 48).frame(width: 164).background(Theme.window.ui)
            Line(vertical: true)
            VStack(spacing: 0) {
                Text(p.settings.name).font(Theme.font(14, 660).ui).foregroundStyle(Theme.text.ui).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).frame(height: 47)
                Line()
                ScrollView {
                    Group {
                        switch p.settings {
                        case .general: GeneralSettings(model: model)
                        case .playback: PlaybackSettings(model: model)
                        case .agents: AgentSettings(model: model)
                        case .storage: StorageSettings(model: model)
                        case .about: AboutSettings()
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(p.settings)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.panel.ui).ignoresSafeArea()
        .frame(width: 640, height: 500)
        .background(WindowReader(box: window)).environment(\.hostWindow, window)
    }
}

extension PanelState.Settings {
    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .playback: return "play.rectangle"
        case .agents: return "circle.grid.2x2.fill"
        case .storage: return "internaldrive"
        case .about: return "info.circle"
        }
    }
}

private struct SettingsTab: View {
    let tab: PanelState.Settings
    let on: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: tab.symbol).font(.system(size: tab == .agents ? 10 : 12, weight: .medium)).foregroundStyle((on ? Theme.accent : Theme.text2).ui).frame(width: 18)
                Text(tab.name).font(Theme.font(12.5, on ? 620 : 520).ui).foregroundStyle((on || over ? Theme.text : Theme.text2).ui)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill((on ? Theme.wash : (over ? Theme.hover.faded(0.5) : .clear)).ui))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A line of settings: what it is on the left, with a few words of help, and the control on the right.
private struct Setting<C: View>: View {
    let title: String
    var help = ""
    @ViewBuilder let control: () -> C
    init(_ title: String, _ help: String = "", @ViewBuilder control: @escaping () -> C) { self.title = title; self.help = help; self.control = control }
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.font(12.5, 540).ui).foregroundStyle(Theme.text.ui)
                if !help.isEmpty { Text(help).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control().environment(\.controlName, title)
        }
        .frame(minHeight: 24).padding(.vertical, 7)
    }
}

private struct GeneralSettings: View {
    let model: AppModel
    @State private var pictures = Saved.number("pictureLength", 4)
    @State private var titles = Saved.number("titleLength", 4)

    var body: some View {
        @Bindable var start = model.start
        let t = model.timeline
        VStack(alignment: .leading, spacing: 0) {
            Label10("New Clips").padding(.bottom, 3)
            Setting("Length of Pictures") { NumberField(pictures, range: 0.1...600, step: 0.05, unit: "s", digits: 2, width: 70) { v, _ in pictures = v; Saved.set("pictureLength", v) } }
            Setting("Length of Titles and Shapes") { NumberField(titles, range: 0.1...600, step: 0.05, unit: "s", digits: 2, width: 70) { v, _ in titles = v; Saved.set("titleLength", v) } }
            Label10("Timeline").padding(.top, 16).padding(.bottom, 3)
            Setting("Snapping", "Clips, keyframes and the playhead catch on edges, markers and beats. N\u{00A0}turns it on and off, holding ⌘ pauses it.") { Switch(t.snapping) { t.snapping = $0 } }
            Setting("Skimming", "The viewer shows the frame under the pointer.") { Switch(t.skimming) { t.skimming = $0 } }
            Label10("New Projects").padding(.top, 16).padding(.bottom, 3)
            Setting("Resolution") { Segments($start.lines, [(1080, "1080p"), (2160, "4K")]) }
            Setting("Frame Rate") { Segments($start.fps, start.rates) }
            Setting("Location", Places.short(Places.projects)) { TextButton("Show in Finder", height: 24) { Finder.show([Places.projects]) } }
        }
    }
}

private struct PlaybackSettings: View {
    let model: AppModel
    @State private var memory = FrameMemory.chosen

    var body: some View {
        @Bindable var p = model.player
        VStack(alignment: .leading, spacing: 0) {
            Setting("Quality", p.quality == .auto ? "Draws in full, and a little coarser while playing when the Mac can’t keep up." : "How finely the viewer draws. Exports are always in full.") {
                Segments($p.quality, Player.Quality.allCases.map { ($0, $0.name) })
            }
            Setting("Loop", "Starts over at the end, or plays the marked range again and again.") { Switch(p.loop) { p.loop = $0 } }
            Setting("Sound While Scrubbing", "A short piece of it is heard wherever the playhead is dragged, to find a word or a beat.") { Switch(p.hearsScrubbing) { p.hearsScrubbing = $0 } }
            Setting("Memory for Frames", "Frames of videos that were just shown, or come next, are kept ready. More makes going back and forth smoother.") {
                MenuField(FrameMemory.name(memory), width: 148) {
                    [.act(FrameMemory.name(0), on: memory == 0) { set(0) }, .line] + FrameMemory.choices.map { m in .act(FrameMemory.name(m), on: memory == m) { set(m) } }
                }
            }
        }
    }

    private func set(_ m: Int) { memory = m; FrameMemory.choose(m) }
}

/// How much memory decoded frames may take, in megabytes; 0 leaves it to the app.
@MainActor
enum FrameMemory {
    static var chosen: Int { Int(Saved.number("frameMemory", 0)) }
    /// Up to a quarter of what the Mac has.
    static let choices: [Int] = [512, 1024, 2048, 4096, 8192, 16384].filter { UInt64($0) << 20 <= ProcessInfo.processInfo.physicalMemory / 4 }
    static func choose(_ m: Int) { Saved.set("frameMemory", Double(m)); apply() }
    static func apply() { MediaPool.memory = chosen > 0 ? chosen << 20 : nil }
    static func name(_ m: Int) -> String { m == 0 ? "Automatic (\(size(MediaPool.usualMemory >> 20)))" : size(m) }
    private static func size(_ m: Int) -> String { m < 1000 ? "\(m) MB" : "\((Double(m) / 1024).formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US")))) GB" }
}

private struct AgentSettings: View {
    let model: AppModel
    @State private var renewed = false
    /// What the port field shows until it is let go.
    @State private var port: Double?

    var body: some View {
        let a = model.agents
        VStack(alignment: .leading, spacing: 18) {
            AgentHeader(model: model).padding(.top, 4)
            if a.port != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Label10("Connect an Agent")
                    ConnectAgent(model: model)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Label10("Connection").padding(.bottom, 3)
                Setting("Port", a.port.map { Int($0) != a.wanted } ?? false ? "Another program has \(a.wanted.formatted(.number.grouping(.never))), so \(a.port.map { Int($0) }?.formatted(.number.grouping(.never)) ?? "the next one") is used." : "When another program has it, one of the next is used.") {
                    NumberField(port ?? Double(a.wanted), range: 1024...65535, step: 0.25, digits: 0, integer: true, width: 70) { v, done in port = done ? nil : v; if done { a.use(port: Int(v)) } }
                }
                if a.port != nil {
                    Setting("Token", "Programs that send web requests need it. A new one shuts them out; Claude Code and the command line tool find it by themselves.") {
                        TextButton(renewed ? "Done" : "New Token", height: 24) { a.renewToken(); renewed = true; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { renewed = false } }
                            .fixedSize().frame(width: 92, alignment: .trailing)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Label10("Activity")
                if a.log.isEmpty { Text("Nothing yet. Every change an agent makes is listed here, and can be undone.").font(Theme.font(11.5, 450).ui).foregroundStyle(Theme.text2.ui) } else { AgentLog(model: model, height: 240).well() }
            }
        }
    }
}

/// What the app keeps to be quick, and how much of the disk it takes.
private struct StorageSettings: View {
    let model: AppModel
    @State private var parts: [(name: String, bytes: Int)]?
    @State private var projects = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Setting("Projects", "Edits, and files that are kept with them, like converted videos. All others stay where they are.") { size(projects) }
            Label10("Caches").padding(.top, 16).padding(.bottom, 3)
            if let parts {
                if parts.isEmpty { Text("Empty.").font(Theme.font(11.5, 450).ui).foregroundStyle(Theme.text2.ui).padding(.vertical, 9) }
                ForEach(parts, id: \.name) { p in Setting(p.name) { size(p.bytes) } }
            }
            HStack(spacing: 14) {
                TextButton("Clear Caches") { clear() }.disabled(parts?.isEmpty ?? true)
                Text("Thumbnails, waveforms and the like. They are made again when they are needed.").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 10)
        }
        .task { await measure() }
    }

    private func size(_ b: Int) -> some View { Text(ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)).font(Theme.digits(12).ui).foregroundStyle(Theme.text2.ui) }

    private func measure() async {
        let r = await Task.detached { () -> ([(String, Int)], Int) in
            let all = (try? FileManager.default.contentsOfDirectory(at: Places.caches, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            return (all.map { ($0.lastPathComponent, StorageSettings.bytes($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }, StorageSettings.bytes(Places.projects))
        }.value
        parts = r.0
        projects = r.1
    }

    private func clear() {
        Task {
            await Task.detached { for u in (try? FileManager.default.contentsOfDirectory(at: Places.caches, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) } }.value
            model.start.posters.empty()
            await measure()
            model.say("The caches are empty.")
        }
    }

    nonisolated private static func bytes(_ u: URL) -> Int {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        func own(_ u: URL) -> Int { (try? u.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0 }
        guard let all = FileManager.default.enumerator(at: u, includingPropertiesForKeys: Array(keys)) else { return own(u) }
        return own(u) + all.reduce(0) { $0 + (($1 as? URL).map(own) ?? 0) }
    }
}

private struct AboutSettings: View {
    /// The text that is open, by its file.
    @State private var open: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                SignMark(pitch: 5)
                VStack(alignment: .leading, spacing: 4) {
                    (Text("chimera").foregroundStyle(Theme.text.ui) + Text("EDIT").foregroundStyle(Theme.accent.ui)).font(Theme.font(24, 800, width: 125).ui)
                    Text("Version \(About.version)").font(Theme.font(12, 460).ui).foregroundStyle(Theme.text2.ui).textSelection(.enabled)
                }
            }
            .padding(.vertical, 8)
            Text("Part of the Chimera family.\nEverything it does happens on this Mac. It never connects to the internet.").font(Theme.font(12.5, 460).ui).foregroundStyle(Theme.text2.ui).lineSpacing(4).padding(.top, 14)
            Label10("Built With").padding(.top, 24).padding(.bottom, 3)
            Setting("ChimeraFX", "The family’s own looks, from ChimeraFX Studio.") { EmptyView() }
            Setting("Archivo", "Typeface by Omnibus-Type, under the SIL Open Font License.") { button("License", "Archivo-OFL.txt") }
            text("Archivo-OFL.txt")
            Setting("Code by Others", "Published code and icons, with their licenses.") { button("Notices", "THIRD-PARTY.txt") }
            text("THIRD-PARTY.txt")
        }
    }

    private func button(_ name: String, _ file: String) -> some View { TextButton(open == file ? "Hide \(name)" : name, height: 24) { open = open == file ? nil : file } }
    @ViewBuilder private func text(_ file: String) -> some View {
        if open == file {
            ScrollView { Text((try? String(contentsOf: Places.resources.appendingPathComponent(file), encoding: .utf8)) ?? "\(file) is missing in this copy of the app.").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.text2.ui).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(height: 150).well().padding(.top, 4)
        }
    }
}

extension Places {
    /// A path as people write it: ~/Movies.
    static func short(_ u: URL) -> String { (u.path as NSString).abbreviatingWithTildeInPath }
}
