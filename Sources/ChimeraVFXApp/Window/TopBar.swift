import SwiftUI
import VFXCore

/// Left of the title: panels, undo, import.
struct TopLeft: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 4) {
            if model.project != nil {
                IconButton("sidebar.left", "Library (⌥⌘1)", on: model.panels.showLibrary) { model.panels.showLibrary.toggle() }
                IconButton("arrow.uturn.backward", model.done.last.map { "Undo \($0.name) (⌘Z)" } ?? "Undo (⌘Z)") { model.undo() }.disabled(model.done.isEmpty)
                IconButton("arrow.uturn.forward", model.undone.last.map { "Redo \($0.name) (⇧⌘Z)" } ?? "Redo (⇧⌘Z)") { model.redo() }.disabled(model.undone.isEmpty)
                IconButton("square.and.arrow.down", "Import media (⌘I)") { model.chooseFiles() }
            }
        }
        .padding(.horizontal, 4)
    }
}

/// The project's name; inside nested compositions, the way back out.
struct TopTitle: View {
    let model: AppModel
    var body: some View {
        if let p = model.project {
            HStack(spacing: 6) {
                Button { model.leave(to: 0) } label: { Text(p.name).font(Theme.font(12.5, 620).ui).foregroundStyle((model.trail.isEmpty ? Theme.text : Theme.text2).ui) }.buttonStyle(.plain)
                ForEach(Array(model.trail.enumerated()), id: \.offset) { i, id in
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.text3.ui)
                    Button { model.leave(to: i + 1) } label: { Text(p.comp(id)?.name ?? id).font(Theme.font(12.5, 620).ui).foregroundStyle((i == model.trail.count - 1 ? Theme.text : Theme.text2).ui) }.buttonStyle(.plain)
                }
                Text(verbatim: "\(model.comp.width) × \(model.comp.height)  ·  \(model.comp.rate.name) fps").font(Theme.digits(10.5).ui).foregroundStyle(Theme.text3.ui).padding(.leading, 4)
            }
            .lineLimit(1).padding(.horizontal, 8)
        } else {
            Text("chimeraVFX").font(Theme.font(12.5, 620).ui).foregroundStyle(Theme.text2.ui)
        }
    }
}

/// Right of the title: agents, inspector, export.
struct TopRight: View {
    @Bindable var panels: PanelState
    let model: AppModel
    init(model: AppModel) { self.model = model; panels = model.panels }

    var body: some View {
        HStack(spacing: 8) {
            Button { panels.showAgents.toggle() } label: {
                HStack(spacing: 6) {
                    Lamp(on: model.agents.port != nil)
                    Text("Agents").font(Theme.font(11.5, 550).ui).foregroundStyle(Theme.text2.ui)
                }
                .padding(.horizontal, 9).frame(height: 24)
                .background(Capsule().fill(Theme.raised.ui)).overlay(Capsule().strokeBorder(Theme.edge.ui))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("What AI agents are doing, and how to connect one")
            .popover(isPresented: $panels.showAgents, arrowEdge: .bottom) { AgentsView(model: model) }
            if model.project != nil {
                IconButton("sidebar.right", "Inspector (⌥⌘2)", on: panels.showInspector) { panels.showInspector.toggle() }
                TextButton("Export", symbol: "square.and.arrow.up", style: .accent, height: 24) { panels.showExport = true }.disabled(model.comp.clips.isEmpty)
            }
        }
        .padding(.horizontal, 4)
    }
}

/// Short messages over the bottom of the window.
struct ToastView: View {
    let model: AppModel
    var body: some View {
        VStack {
            Spacer()
            if let t = model.toast {
                HStack(spacing: 8) {
                    if t.bad { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Theme.warn.ui) }
                    Text(t.text).font(Theme.font(12, 520).ui).foregroundStyle(Theme.text.ui).lineLimit(2)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Theme.raised.faded(0.97).ui).shadow(color: .black.opacity(0.45), radius: 12, y: 4))
                .overlay(Capsule().strokeBorder(Theme.edgeHover.ui, lineWidth: 0.8))
                .frame(maxWidth: 620)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(t.id)
            }
        }
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.18), value: model.toast)
        .allowsHitTesting(false)
    }
}
