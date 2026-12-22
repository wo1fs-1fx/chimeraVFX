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
                        let set = { (v: Double, done: Bool) in model.set(r, .number(v), gesture: "inspector"); if done { model.endGesture() } }
                        HStack(spacing: 8) {
                            Text(s.name).font(Theme.font(11).ui).foregroundStyle(Theme.text2.ui).frame(width: 92, alignment: .leading)
                            SlideBar(model.value(r).number, in: s.slider ?? 0...100, origin: s.def.number, change: set)
                            NumberField(model.value(r).number, range: s.range, unit: s.unit.rawValue, lit: !k.prop(r).keys.isEmpty, change: set)
                        }
                    }
                    PickMenu(k.blend.name) { ForEach(BlendMode.allCases, id: \.self) { b in Button(b.name) { model.editClip(k.id, "Blend") { $0.blend = b } } } }
                    Switch(k.motionBlur) { on in model.editClip(k.id, "Motion Blur") { $0.motionBlur = on } }
                } else { EmptyNote(symbol: "slider.horizontal.3", title: "Nothing selected", text: "Select a clip to change it.") }
            }.padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.panel.ui)
    }
}
