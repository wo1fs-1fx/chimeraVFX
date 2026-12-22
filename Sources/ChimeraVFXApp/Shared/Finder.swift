import AppKit
import UniformTypeIdentifiers

/// Files that are shown in the Finder or chosen there. (Test runs do neither: windows would open on the person's display and wait for them.)
@MainActor
enum Finder {
    static func show(_ files: [URL]) { if !Saved.testing { NSWorkspace.shared.activateFileViewerSelecting(files) } }
    static func open(_ file: URL) { if !Saved.testing { NSWorkspace.shared.open(file) } }

    /// AirDrop, Messages, Mail and whatever else takes files, in the system's menu at the pointer.
    static func share(_ file: URL) {
        guard !Saved.testing, let w = NSApp.keyWindow, let v = w.contentView else { return }
        NSSharingServicePicker(items: [file]).show(relativeTo: NSRect(origin: v.convert(w.mouseLocationOutsideOfEventStream, from: nil), size: NSSize(width: 1, height: 1)), of: v, preferredEdge: .maxY)
    }

    /// The system's window for choosing files, or whole folders too when `several`. Test runs get what `CHIMERAVFX_CHOOSE` names.
    static func choose(_ message: String, _ prompt: String, _ types: [UTType] = [], several: Bool = false) -> [URL] {
        if Saved.testing { return (ProcessInfo.processInfo.environment["CHIMERAVFX_CHOOSE"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) } }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = several
        p.canChooseDirectories = several
        p.message = message
        p.prompt = prompt
        p.allowedContentTypes = types
        return p.runModal() == .OK ? p.urls : []
    }

    /// The system's window for where to save something. Test runs save where `CHIMERAVFX_CHOOSE` says.
    static func save(_ name: String, _ message: String, _ type: UTType) -> URL? {
        if Saved.testing { return choose("", "").first }
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        p.allowedContentTypes = [type]
        p.canCreateDirectories = true
        p.message = message
        return p.runModal() == .OK ? p.url : nil
    }
}
