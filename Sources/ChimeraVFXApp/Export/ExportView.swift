import SwiftUI

/// The export sheet. (Placeholder.)
struct ExportView: View {
    let model: AppModel
    var body: some View { VStack { Text("Export").font(Theme.font(15, 650).ui); TextButton("Close") { model.panels.showExport = false } }.padding(40) }
}
