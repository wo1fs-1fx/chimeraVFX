import Foundation

/// Where things are kept on disk.
public enum Places {
    /// ~/Library/Application Support/chimeraVFX, or the folder in CHIMERAVFX_HOME (for tests and side-by-side setups).
    public static var home: URL {
        if let h = ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"], !h.isEmpty { return URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("chimeraVFX", isDirectory: true)
    }

    /// One JSON file for each project, and a folder with the files it owns.
    public static var projects: URL { home.appendingPathComponent("Projects", isDirectory: true) }
    public static func assets(_ project: ID) -> URL { projects.appendingPathComponent("\(project).assets", isDirectory: true) }

    /// Things that can be made again: thumbnails, waveforms, decoded sound.
    public static var caches: URL {
        if ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"] != nil { return home.appendingPathComponent("Caches", isDirectory: true) }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("engineering.chimera.vfx", isDirectory: true)
    }

    /// A media item's file, found again through its bookmark when it was moved. nil when it is gone.
    public static func file(_ item: MediaItem, project: ID) -> URL? {
        let fm = FileManager.default
        if item.path.hasPrefix("asset:") {
            let u = assets(project).appendingPathComponent(String(item.path.dropFirst(6)))
            return fm.fileExists(atPath: u.path) ? u : nil
        }
        let u = URL(fileURLWithPath: (item.path as NSString).expandingTildeInPath)
        if fm.fileExists(atPath: u.path) { return u }
        var stale = false
        if let b = item.bookmark, let r = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale), fm.fileExists(atPath: r.path) { return r }
        return nil
    }

    /// The app's own files: fonts, the ChimeraFX engine. In the app bundle, next to the command line tool, or in the source folder while developing.
    public static let resources: URL = {
        let fm = FileManager.default
        var tries: [URL] = []
        if let h = ProcessInfo.processInfo.environment["CHIMERAVFX_RESOURCES"] { tries.append(URL(fileURLWithPath: h, isDirectory: true)) }
        if let r = Bundle.main.resourceURL { tries.append(r) }
        let exe = URL(fileURLWithPath: CommandLine.arguments.first ?? "/").resolvingSymlinksInPath().deletingLastPathComponent()
        tries += [exe.appendingPathComponent("../Resources"), exe.appendingPathComponent("../share/chimeravfx")]
        tries.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources"))
        return (tries.first { fm.fileExists(atPath: $0.appendingPathComponent("Archivo.ttf").path) } ?? tries[tries.count - 1]).standardizedFileURL
    }()
}
