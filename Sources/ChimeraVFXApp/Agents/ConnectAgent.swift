import SwiftUI
import VFXAgent
import VFXCore

/// How to let an agent in: a few ways, each with something to copy.
struct ConnectAgent: View {
    let model: AppModel
    @State private var way = Way(rawValue: Saved.text("agentWay", "claude")) ?? .claude

    enum Way: String, CaseIterable { case claude, apps, terminal, local
        var name: String {
            switch self { case .claude: return "Claude Code"; case .apps: return "Other Apps"; case .terminal: return "Terminal"; case .local: return "Local Models" }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Segments($way, Way.allCases.map { ($0, $0.name) }, fills: true)
            Text(intro).font(Theme.font(12, 460).ui).foregroundStyle(Theme.text2.ui).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true)
            CodeBox(code)
            Text(note).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .onChange(of: way) { Saved.set("agentWay", way.rawValue) }
    }

    private var intro: String {
        switch way {
        case .claude: return "Paste this into Terminal once. Then ask Claude Code to edit your project."
        case .apps: return "For any app that speaks MCP: add this to its settings."
        case .terminal: return "Everything agents can do works in Terminal and in scripts too."
        case .local: return "A model on this Mac can send its commands as web requests."
        }
    }

    private var note: String {
        switch way {
        case .claude: return "It is then known in the folder you are in. With “--scope user” after “add” it is known everywhere."
        case .apps: return "Claude Desktop, Cursor, LM Studio and others have a place for this, often a file called mcp.json. For a small model, make it [\"mcp\", \"--tools\", \"basic\"]."
        case .terminal: return "“open” is the project on screen. “chimeravfx help add_text” tells all about one command."
        case .local: return "The token is new each time the app starts; it is kept in the file named here. /v1/ops lists all commands. Other computers get no answer."
        }
    }

    private var code: String {
        let tool = Connect.quoted(Places.tool.path)
        switch way {
        case .claude: return "claude mcp add chimeravfx -- \(tool) mcp"
        case .apps: return Connect.mcp
        case .terminal: return """
            alias chimeravfx=\(tool)
            chimeravfx help
            chimeravfx read_project open
            chimeravfx add_text open "Hello" start=2
            """
        case .local: return """
            TOKEN=$(plutil -extract token raw \(Connect.quoted(AgentState.file.path)))
            curl http://\(model.agents.address)/v1/command \\
              -H "Authorization: Bearer $TOKEN" \\
              -d '{"op": "list_projects"}'
            """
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
            "chimeravfx": {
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
