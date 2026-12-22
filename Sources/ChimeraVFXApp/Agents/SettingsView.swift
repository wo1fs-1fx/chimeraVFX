import AppKit
import SwiftUI
import VFXAgent
import VFXCore
import VFXRender

/// The settings window: a few things in five groups. Everything applies at once.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        let p = model.panels
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(PanelState.Settings.allCases, id: \.self) { s in SettingsTab(tab: s, on: p.settings == s) { p.settings = s } }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.top, 48).frame(width: 164).background(Theme.window.ui)
            Line(vertical: true)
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
                .padding(.horizontal, 24).padding(.top, 48).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(p.settings)
        }
        .frame(width: 640, height: 470).background(Theme.panel.ui).ignoresSafeArea()
    }
}

extension PanelState.Settings {
    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .playback: return "play.rectangle"
        case .agents: return "cpu"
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
                Image(systemName: tab.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle((on ? Theme.accent : Theme.text2).ui).frame(width: 18)
                Text(tab.name).font(Theme.font(12.5, on ? 620 : 520).ui).foregroundStyle((on || over ? Theme.text : Theme.text2).ui)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill((on ? Theme.wash : (over ? Theme.hover.faded(0.5) : .clear)).ui))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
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
                if !help.isEmpty { Text(help).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control()
        }
        .padding(.vertical, 9)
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
            Setting("Length of pictures") { NumberField(pictures, range: 0.1...600, step: 0.05, unit: "s", digits: 2, width: 70) { v, _ in pictures = v; Saved.set("pictureLength", v) } }
            Setting("Length of titles and shapes") { NumberField(titles, range: 0.1...600, step: 0.05, unit: "s", digits: 2, width: 70) { v, _ in titles = v; Saved.set("titleLength", v) } }
            Label10("Timeline").padding(.top, 16).padding(.bottom, 3)
            Setting("Snapping", "Clips, keyframes and the playhead catch on edges, markers and beats. N turns it on and off, holding ⌘ pauses it.") { Switch(t.snapping) { t.snapping = $0 } }
            Setting("Skimming", "The viewer shows the frame under the pointer.") { Switch(t.skimming) { t.skimming = $0 } }
            Label10("New Projects").padding(.top, 16).padding(.bottom, 3)
            Setting("Resolution") { Segments($start.lines, [(1080, "1080p"), (2160, "4K")]) }
            Setting("Frame rate") { Segments($start.fps, start.rates) }
            Setting("Kept in", Places.projects.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) { TextButton("Show in Finder", height: 24) { Finder.show([Places.projects]) } }
        }
    }
}

private struct PlaybackSettings: View {
    let model: AppModel
    var body: some View {
        @Bindable var p = model.player
        VStack(alignment: .leading, spacing: 0) {
            Setting("Quality", p.quality == .auto ? "Draws in full, and a little coarser while playing when the Mac can't keep up." : "How finely the viewer draws. Exports are always in full.") {
                Segments($p.quality, Player.Quality.allCases.map { ($0, $0.name) })
            }
            Setting("Loop", "Starts over at the end, or plays the marked range again and again.") { Switch(p.loop) { p.loop = $0 } }
        }
    }
}

private struct AgentSettings: View {
    let model: AppModel
    @State private var renewed = false
    var body: some View {
        let a = model.agents
        VStack(alignment: .leading, spacing: 18) {
            AgentHeader(model: model)
            if a.port != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Label10("Connect an Agent")
                    ConnectAgent(model: model)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Label10("Token")
                    Setting("New token", "Shuts out programs that send web requests with the old one. Claude Code and the command line tool find the new one by themselves.") {
                        TextButton(renewed ? "Done" : "Make a New One", height: 24) { a.renewToken(); renewed = true; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { renewed = false } }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Label10("Activity")
                if a.log.isEmpty { Text("Nothing yet. Every change an agent makes will be listed here, and can be undone.").font(Theme.font(12, 450).ui).foregroundStyle(Theme.text3.ui) } else { AgentLog(model: model, height: 240).well() }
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
            Setting("Projects", "Edits and the files agents put into them. Videos and pictures stay where they are.") { size(projects) }
            Label10("Caches").padding(.top, 16).padding(.bottom, 3)
            if let parts {
                if parts.isEmpty { Text("Empty.").font(Theme.font(12, 450).ui).foregroundStyle(Theme.text3.ui).padding(.vertical, 9) }
                ForEach(parts, id: \.name) { p in Setting(p.name) { size(p.bytes) } }
            }
            HStack(spacing: 14) {
                TextButton("Clear Caches") { clear() }.disabled(parts?.isEmpty ?? true)
                Text("Thumbnails, waveforms and the like. They are made again when they are needed.").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui).fixedSize(horizontal: false, vertical: true)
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
    @State private var license = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                SignMark(pitch: 5)
                VStack(alignment: .leading, spacing: 4) {
                    (Text("chimera").foregroundStyle(Theme.text.ui) + Text("VFX").foregroundStyle(Theme.accent.ui)).font(Theme.font(24, 800, width: 125).ui)
                    Text("Version \(version)").font(Theme.font(12, 460).ui).foregroundStyle(Theme.text2.ui).textSelection(.enabled)
                }
            }
            .padding(.vertical, 8)
            Text("Part of the Chimera family.\nEverything it does happens on this Mac. It never connects to the internet.").font(Theme.font(12.5, 460).ui).foregroundStyle(Theme.text2.ui).lineSpacing(4).padding(.top, 14)
            Label10("Built With").padding(.top, 24).padding(.bottom, 3)
            Setting("ChimeraFX", "The family's own looks, from ChimeraFX Studio.") { EmptyView() }
            Setting("Archivo", "Typeface by Omnibus-Type, under the SIL Open Font License.") { TextButton(license ? "Hide License" : "License", height: 24) { license.toggle() } }
            if license {
                ScrollView { Text((try? String(contentsOf: Places.resources.appendingPathComponent("Archivo-OFL.txt"), encoding: .utf8)) ?? "The license is at openfontlicense.org.").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.text2.ui).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 150).well().padding(.top, 4)
            }
        }
    }

    private var version: String {
        let i = Bundle.main.infoDictionary
        return (i?["CFBundleShortVersionString"] as? String) ?? "0.1 (built from source)"
    }
}
