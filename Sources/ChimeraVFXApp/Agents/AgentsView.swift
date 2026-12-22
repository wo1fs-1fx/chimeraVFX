import SwiftUI
import VFXAgent
import VFXCore

/// What agents are doing, and how to connect one. Hangs from the pill in the top bar.
struct AgentsView: View {
    let model: AppModel
    /// The ways to connect are open. By themselves only as long as no agent has done anything.
    @State private var connecting: Bool?

    var body: some View {
        let a = model.agents, open = connecting ?? a.log.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            AgentHeader(model: model).padding(16)
            Line()
            if !a.log.isEmpty {
                AgentLog(model: model, height: 268)
                Line()
            }
            if a.port != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Button { connecting = !open } label: {
                        HStack(spacing: 6) {
                            Text("Connect an Agent").font(Theme.font(12.5, 620).ui).foregroundStyle(Theme.text.ui)
                            Spacer()
                            if !a.log.isEmpty { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.text3.ui).rotationEffect(.degrees(open ? 90 : 0)) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).allowsHitTesting(!a.log.isEmpty)
                    if open { ConnectAgent(model: model) }
                }
                .padding(16)
            }
        }
    }
}

/// Whether agents can connect, and the switch for it.
struct AgentHeader: View {
    let model: AppModel

    var body: some View {
        let a = model.agents
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                AgentNode(state: a.lamp, pitch: 7, last: a.last).padding(.leading, -3)
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(title).font(Theme.font(13.5, 650).ui).foregroundStyle(Theme.text.ui)
                    Text(line).font(Theme.font(11.5, 450).ui).foregroundStyle(Theme.text2.ui).textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Switch(a.allowed) { a.allow($0) }.help(a.allowed ? "Shut agents out" : "Let agents in").accessibilityLabel("Agents can connect")
            }
            if let f = a.failure {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(f).font(Theme.font(11.5, 480).ui).foregroundStyle(Theme.warn.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    LinkButton("Try Again") { a.retry() }
                }
            }
        }
    }

    private var title: String {
        let a = model.agents
        return a.port != nil ? "Agents can edit with you" : (a.failure != nil ? "Agents can’t connect" : "Agents are switched off")
    }
    private var line: String {
        let a = model.agents
        return a.port != nil ? "Ready at \(a.address), on this Mac only" : (a.failure != nil ? "The connection could not be opened." : "Nothing can reach this app.")
    }
}

/// What agents did, newest on top. Their changes are undo steps like any other.
struct AgentLog: View {
    let model: AppModel
    let height: CGFloat

    var body: some View {
        let lines = Array(model.agents.log.suffix(200).reversed())
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 10)) { t in
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(lines) { AgentRow(line: $0, model: model, now: t.date) } }.padding(.vertical, 6).padding(.horizontal, 6)
                }
            }
            .frame(height: min(height, CGFloat(lines.count) * 39 + 12))
            HStack(spacing: 4) {
                if let s = model.done.last, let who = s.who {
                    LinkButton("Undo Last Agent Change", symbol: "arrow.uturn.backward", size: 11.5) { model.undo() }.help("Undo \(s.name) by \(who)")
                }
                Spacer()
                LinkButton("Clear", size: 11.5, quiet: true) { model.agents.clear() }
            }
            .padding(.horizontal, 9).padding(.bottom, 8)
        }
    }
}

private struct AgentRow: View {
    let line: AgentState.Line
    let model: AppModel
    let now: Date
    @State private var over = false

    var body: some View {
        // It only looked at something.
        let reads = Op.find(line.op)?.use != .changes, elsewhere = self.elsewhere
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: line.ok ? (reads ? "eye" : "checkmark") : "exclamationmark.triangle.fill").font(.system(size: line.ok ? 9 : 10, weight: .semibold))
                .foregroundStyle((line.ok ? (reads ? Theme.text3 : Theme.accent) : Theme.bad).ui).frame(width: 14, height: 15)
            VStack(alignment: .leading, spacing: 2) {
                Text(first.typeset).font(Theme.font(12, 500).ui).foregroundStyle((line.ok ? (reads ? Theme.text2 : Theme.text) : Theme.bad).ui)
                Text(([line.who, line.op] + [elsewhere?.name].compactMap { $0 }).joined(separator: "  ·  ")).font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui)
            }
            Spacer(minLength: 4)
            if over, let e = elsewhere {
                IconButton("arrow.up.forward", "Open “\(e.name)”", size: 22, glyph: 10) { model.open(e.id) }.padding(.vertical, 3)
            } else {
                Text(Ago.short(line.at, now: now)).font(Theme.digits(10.5).ui).foregroundStyle(Theme.text3.ui).frame(height: 15)
            }
        }
        .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 5).frame(height: 39)
        .background(RoundedRectangle(cornerRadius: 7).fill((over ? Theme.hover.faded(0.5) : .clear).ui))
        .contentShape(Rectangle()).onHover { over = $0 }
        .help(line.message.typeset)
        .accessibilityElement(children: .combine)
    }

    /// The first sentence of the answer; the rest shows while the pointer rests on it.
    private var first: String {
        let l = line.message.split(whereSeparator: \.isNewline).first.map(String.init) ?? line.op
        let s = l.range(of: ". ").map { String(l[..<$0.lowerBound]) } ?? l
        return s.hasSuffix(".") || s.hasSuffix(":") ? String(s.dropLast()) : s
    }
    /// The project it was about, when that isn't the one on screen.
    private var elsewhere: (id: ID, name: String)? {
        guard let p = line.project, p != model.project?.id, let n = model.agents.names[p] else { return nil }
        return (p, n)
    }
}
