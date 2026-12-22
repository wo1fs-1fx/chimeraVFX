import SwiftUI

/// What agents did, and how to connect one. (First version.)
struct AgentsView: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading) { ForEach(model.agents.log.suffix(20)) { l in Text("\(l.who): \(l.message)").font(Theme.font(11).ui) } }.padding(16).frame(width: 340)
    }
}

struct SettingsView: View {
    let model: AppModel
    var body: some View { Text("Settings").font(Theme.font(13).ui).padding(60) }
}
