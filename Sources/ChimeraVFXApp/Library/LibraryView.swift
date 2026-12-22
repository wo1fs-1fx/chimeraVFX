import SwiftUI
import VFXCore

/// Media, effects, transitions, titles, motion and looks. (First version: lists.)
struct LibraryView: View {
    let model: AppModel
    @State private var search = ""
    var body: some View {
        VStack(spacing: 0) {
            SearchField("Search", text: $search).padding(10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.project?.media ?? []) { m in Text(m.name).font(Theme.font(12).ui).foregroundStyle(Theme.text.ui).onTapGesture(count: 2) { model.use(.media(m.id)) } }
                    ForEach(EffectRegistry.shared.search(search)) { d in Text(d.name).font(Theme.font(12).ui).foregroundStyle(Theme.text2.ui).onTapGesture(count: 2) { model.use(.effect(d.id, preset: nil)) } }
                }.padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.panel.ui)
    }
}
