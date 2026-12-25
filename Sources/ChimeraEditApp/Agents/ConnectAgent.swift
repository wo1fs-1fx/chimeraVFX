import EditAgent
import EditCore
import SwiftUI

/// How to let an agent in: a few ways. Chimera's chats take a click, all others something to copy.
struct ConnectAgent: View {
    let model: AppModel
    private let head = ChimeraHead()
    @State private var way = Way(rawValue: Saved.text("agentWay", "")) ?? .chimera

    enum Way: String, CaseIterable { case chimera, claude, apps, terminal, local
        var name: String {
            switch self { case .chimera: return "Chimera"; case .claude: return "Claude Code"; case .apps: return "Other Apps"; case .terminal: return "Terminal"; case .local: return "Web" }
        }
    }

    var body: some View {
        // Who doesn't have Chimera doesn't hear of it.
        let ways = Way.allCases.filter { $0 != .chimera || head.hasChimera }, way = ways.contains(way) ? way : .claude
        VStack(alignment: .leading, spacing: 10) {
            Segments(Binding { way } set: { self.way = $0; Saved.set("agentWay", $0.rawValue) }, ways.map { ($0, $0.name) }, fills: true)
            if let r = recipe(way) {
                Remark(r.intro, 12)
                CodeBox(r.code)
                Remark(r.note, 11).textSelection(.enabled)
            } else { AddToChimera(head, model) }
        }
    }

    /// What it is for, what to copy, and what else to know.
    private func recipe(_ way: Way) -> (intro: String, code: String, note: String)? {
        let tool = Connect.quoted(Places.tool.path)
        switch way {
        case .chimera: return nil
        case .claude: return ("Paste this into Terminal once. Then ask Claude Code to edit your project.", "claude mcp add chimeraedit -- \(tool) mcp",
            "It is then known in the folder you are in. With “--scope user” after “add” it is known everywhere.")
        case .apps: return ("For any app that speaks MCP: add this to its settings.", Connect.mcp,
            "Claude Desktop, Cursor, LM Studio and others have a place for this, often a file called mcp.json. For a small model, make it [\"mcp\", \"--tools\", \"basic\"].")
        case .terminal: return ("Everything agents can do works in Terminal and in scripts too.", """
            alias chimeraedit=\(tool)
            chimeraedit help
            chimeraedit read_project open
            chimeraedit add_text open "Hello" start=2
            """, "“open” is the project on screen. “chimeraedit help add_text” tells all about one command.")
        case .local: return ("A model on this Mac can send its commands as web requests.", """
            TOKEN=$(plutil -extract token raw \(Connect.quoted(AgentState.file.path)))
            curl http://\(model.agents.address)/v1/command \\
              -H "Authorization: Bearer $TOKEN" \\
              -d '{"op": "list_projects"}'
            """, "The token is new each time the app starts; it is kept in the file named here. /v1/ops lists all commands. Other computers get no answer.")
        }
    }
}

/// Lines that explain something.
private struct Remark: View {
    let text: String, size: CGFloat
    init(_ text: String, _ size: CGFloat) { self.text = text; self.size = size }
    var body: some View { Text(text).font(Theme.font(size, 455).ui).foregroundStyle(Theme.text2.ui).lineSpacing(size - 9.3).fixedSize(horizontal: false, vertical: true) }
}

/// Puts the Head into the Chimera app and takes it out again. Nothing is copied without a click here.
private struct AddToChimera: View {
    let head: ChimeraHead, model: AppModel
    @State private var state: ChimeraHead.State
    @State private var videos: [ProjectInfo] = []
    @State private var failure: String?
    init(_ head: ChimeraHead, _ model: AppModel) { self.head = head; self.model = model; _state = State(initialValue: head.state) }

    var body: some View {
        Remark("Any chat in Chimera can then make videos with this app: from words, an attached picture, or your own clips and songs. Just ask, for example:", 12)
            .onAppear { look() }
            // Back from a chat, perhaps with a new one.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
        VStack(alignment: .leading, spacing: 7) {
            ForEach(["Make this picture a 6 second clip with a slow push in and a VHS look", "A 30 second montage of my beach clips to my song, with quick cuts"], id: \.self) {
                Text("“\($0)”").font(Theme.font(12, 500).ui).foregroundStyle(Theme.text.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 11).padding(.vertical, 10).well(radius: 8)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if state == .ready { Image(systemName: "checkmark").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.accent.ui) }
            Remark(line, 11)
        }
        HStack(spacing: 7) {
            if state == .missing || state == .older { TextButton(state == .older ? "Update" : "Add to Chimera", style: .accent) { change { try head.add() } } }
            if state == .ready || state == .older {
                LinkButton("Media Folders…") { Finder.open(head.mediaFolders) }.help("Where it looks for clips and songs that you name").padding(.leading, state == .ready ? -7 : 0)
                Spacer(minLength: 0)
                LinkButton("Remove", quiet: true) { change { try head.remove() } }.padding(.trailing, -7)
            }
        }
        if state == .ready || state == .older, !videos.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Remark("Made in your chats lately. Open one to go on with it here:", 11)
                ForEach(videos.prefix(4)) { v in
                    HStack(spacing: 8) {
                        TextButton(v.name, symbol: "film", height: 21) { change { model.open(try head.take(v.id, into: model.store)) } }.lineLimit(1).help("Make “\(v.name)” a project of yours")
                        Remark("\(Ago.text(v.modified)), \(Int(v.duration.rounded())) s", 10.5).lineLimit(1).layoutPriority(1)
                    }
                }
            }
            .padding(.top, 4)
        }
        if let failure { Text(failure).font(Theme.font(11, 480).ui).foregroundStyle(Theme.warn.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
    }

    private var line: String {
        switch state {
        case .missing: return "This copies a small folder, called a Head, into Chimera. Nothing else changes there."
        case .older: return "Chimera has an older version of it. Your list of media folders stays."
        case .other(let name): return "Chimera already has another Head in its folder “chimeraedit”: “\(name)”. Take that folder out of Chimera's plugins folder first, then add this one."
        case .ready: return "It is in Chimera. Within a minute you see it there under Settings\u{a0}→\u{a0}Heads." + (ChimeraHead.findsApp ? "" : " For it to work, chimeraEDIT has to be in the Applications folder.")
        }
    }

    private func change(_ f: () throws -> Void) {
        do { try f(); failure = nil } catch { failure = error.localizedDescription }
        look()
    }
    private func look() { state = head.state; videos = head.videos }
}

extension AppModel {
    /// What an update of the app can't do by itself, as soon as somebody is there to read it and no other message is.
    ///
    /// Chimera runs a copy of the Head that stays as it is, and one from before version 0.2 looks for chimeraVFX: once for each version of the app.
    /// Projects by the old name that came later than the new app are not touched: once, and again when there are others.
    func tellWhatIsLeft(_ head: ChimeraHead = ChimeraHead(), projects: URL? = Places.leftBehind, after wait: Double = 2) {
        let names = projects.map { Places.names(in: $0).filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.sorted() } ?? []
        let others = names == Saved.list("leftBehind") ? nil : projects
        guard seen, others != nil || Saved.text("headOffered", "") != About.version else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.seen, self.toast == nil else { return }
            if let others {
                Saved.set("leftBehind", names)
                return self.say("There are more projects in the folder “\(OldName.app)”. To use them, drag them onto the start screen.", [.init(title: "Show in Finder") { Finder.show([others]) }])
            }
            guard Saved.text("headOffered", "") != About.version else { return }
            Saved.set("headOffered", About.version)
            guard head.state == .older else { return }
            self.say("Chimera has an older version of the Head that makes videos with this app.", [.init(title: "Update") { [weak self] in
                do { try head.add(); self?.say("Chats in Chimera make videos with this version now.") } catch { self?.say(error.localizedDescription, bad: true) }
            }])
        }
    }
}

enum Connect {
    /// A path as a shell wants it.
    static func quoted(_ s: String) -> String {
        if s.allSatisfy({ $0.isLetter || $0.isNumber || "/._-".contains($0) }) { return s }
        return "'\(s.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    static var mcp: String {
        """
        {
          "mcpServers": {
            "chimeraedit": {
              "command": \(JSON.string(Places.tool.path).string()),
              "args": ["mcp"]
            }
          }
        }
        """
    }
}

/// Something to paste elsewhere, with a button that copies it.
struct CodeBox: View {
    let text: String
    @State private var copied = false
    init(_ text: String) { self.text = text }

    var body: some View {
        // (In the system's own font for code two hyphens look like one long one.)
        Text(text).font(.custom("Menlo", size: 11)).foregroundStyle(Theme.text.ui).lineSpacing(3.5).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 11).padding(.trailing, 40).padding(.vertical, 10)
            .well(radius: 8)
            .overlay(alignment: .topTrailing) {
                IconButton(copied ? "checkmark" : "doc.on.doc", copied ? "Copied" : "Copy", on: copied, glyph: 11) {
                    AppModel.clipboard.clearContents()
                    AppModel.clipboard.setString(text, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                }
                .padding(5)
            }
            .onChange(of: text) { copied = false }
    }
}
