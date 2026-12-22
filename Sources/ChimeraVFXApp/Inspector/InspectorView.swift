import SwiftUI
import VFXCore

/// The settings of what is selected. (First version: sliders for numbers.)
struct InspectorView: View {
    let model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let k = model.clip {
                    Text(k.name).font(Theme.font(13, 650).ui).foregroundStyle(Theme.text.ui)
                    ForEach(k.specs.filter { $0.kind == .number || $0.kind == .angle }) { s in
                        let r = PropRef(k.id, s.id)
                        HStack {
                            Text(s.name).font(Theme.font(11).ui).foregroundStyle(Theme.text2.ui).frame(width: 90, alignment: .leading)
                            Slider(value: Binding(get: { model.value(r).number }, set: { model.set(r, .number($0), gesture: "slider") }), in: s.slider ?? 0...100) { if !$0 { model.endGesture() } }
                        }
                    }
                } else { EmptyNote(symbol: "slider.horizontal.3", title: "Nothing selected", text: "Select a clip to change it.") }
            }.padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.panel.ui)
    }
}
