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
            if let note { Text(note).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        }
        .onChange(of: way) { Saved.set("agentWay", way.rawValue) }
    }

    private var intro: String {
        switch way {
        case .claude: return "Paste this into Terminal once. Then ask Claude Code to edit your project."
        case .apps: return "For any app that speaks MCP: add this to its settings."
        case .terminal: return "The same commands work in scripts, one per line."
        case .local: return "A model on this Mac can send its commands as web requests."
        }
    }

    private var note: String? {
        switch way {
        case .claude: return "“claude mcp remove chimeravfx” takes it out again."
        case .apps: return "Claude Desktop, Cursor, LM Studio and others have a place for this, often a file called mcp.json."
        case .terminal: return "“help” lists everything there is, “help add_text” explains one command."
        case .local: return "Port and token are in \(Places.home.appendingPathComponent("agent.json").path.replacingOccurrences(of: NSHomeDirectory(), with: "~")). Requests from other computers are never answered."
        }
    }

    private var code: String {
        let tool = Connect.quoted(Places.tool.path)
        switch way {
        case .claude: return "claude mcp add chimeravfx -- \(tool) mcp"
        case .apps: return Connect.mcp
        case .terminal: return ["\(tool) help", "\(tool) projects", "\(tool) add_text \(model.project.map { Connect.quoted($0.name) } ?? "trip") \"Hello\""].joined(separator: "\n")
        case .local: return "curl http://\(model.agents.address)/v1/command \\\n  -H \"Authorization: Bearer <token>\" \\\n  -d '{\"op\": \"list_projects\"}'"
        }
    }
}

enum Connect {
    /// A path as a shell wants it.
    static func quoted(_ s: String) -> String { s.contains(where: { !$0.isLetter && !$0.isNumber && !"/._-".contains($0) }) ? "\"\(s.replacingOccurrences(of: "\"", with: "\\\""))\"" : s }

    static var mcp: String {
        """
        {
          "mcpServers": {
            "chimeravfx": {
              "command": "\(Places.tool.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))",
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
    @State private var over = false
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text.ui).lineSpacing(3).textSelection(.enabled)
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
