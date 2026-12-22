import SwiftUI
import VFXCore

/// What shows without a project: recent ones, and new ones by format. (First version.)
struct StartView: View {
    let model: AppModel
    var body: some View {
        VStack(spacing: 16) {
            Text("chimeraVFX").font(Theme.font(34, 800, width: 110).ui).foregroundStyle(Theme.accent.ui)
            HStack {
                TextButton("Landscape", style: .accent) { model.create("Untitled", width: 1920, height: 1080, fps: 30) }
                TextButton("Vertical") { model.create("Untitled", width: 1080, height: 1920, fps: 30) }
                TextButton("Square") { model.create("Untitled", width: 1080, height: 1080, fps: 30) }
            }
            ForEach(model.store.list()) { p in TextButton(p.name) { model.open(p.id) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.window.ui)
    }
}
