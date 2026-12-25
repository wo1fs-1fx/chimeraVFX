import Foundation

/// Where things are kept on disk.
public enum Places {
    /// The names in a folder, in no order. (FileManager gets the system's file services going for this, 5 ms at every start.)
    public static func names(in folder: URL) -> [String] {
        guard let d = opendir(folder.path) else { return [] }
        defer { closedir(d) }
        var out: [String] = []
        while let e = readdir(d) {
            let n = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
            if n != ".", n != ".." { out.append(n) }
        }
        return out
    }

    /// ~/Library/Application Support/chimeraEDIT, or the folder in CHIMERAEDIT_HOME.
    public static var home: URL { own ?? usual }

    /// The folder in CHIMERAEDIT_HOME, for tests and side-by-side setups: nothing that is the person's is touched then.
    public static var own: URL? { Env["HOME"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) } }

    private static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private static let usual = OldName.folder("chimeraEDIT", was: OldName.app, in: support)

    /// Projects from when the app was called chimeraVFX that don't show here: their folder came back from a backup or another Mac when there was a new one already.
    public static var leftBehind: URL? {
        let old = support.appendingPathComponent(OldName.app, isDirectory: true), projects = old.appendingPathComponent("Projects", isDirectory: true)
        guard own == nil, old.resolvingSymlinksInPath().path != home.resolvingSymlinksInPath().path else { return nil }
        return names(in: projects).contains { $0.hasSuffix(".json") && !$0.hasPrefix(".") } ? projects : nil
    }

    /// One JSON file for each project, and a folder with the files it owns.
    public static var projects: URL { home.appendingPathComponent("Projects", isDirectory: true) }
    public static func assets(_ project: ID) -> URL { projects.appendingPathComponent("\(project).assets", isDirectory: true) }

    /// Things that can be made again: thumbnails, waveforms, decoded sound.
    public static var caches: URL {
        own?.appendingPathComponent("Caches", isDirectory: true) ?? usualCaches
    }
    private static let usualCaches = OldName.folder("engineering.chimera.edit", was: OldName.id, in: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0], link: false)

    /// The folder of the Chimera app, the family's chats with AI models. With a home of its own this one keeps away from it.
    public static var chimera: URL { (own ?? support).appendingPathComponent("Chimera", isDirectory: true) }

    /// Where ChimeraFX keeps what people make with it: a folder for each program that it works in. Ours is `chimeraEDIT`.
    public static var chimeraFX: URL { own.map(looks) ?? usualLooks }
    private static let usualLooks = looks(in: support)
    private static func looks(in folder: URL) -> URL {
        let all = folder.appendingPathComponent("ChimeraFX", isDirectory: true)
        // (Without a link: it would be one more program there.)
        _ = OldName.folder("chimeraEDIT", was: OldName.app, in: all, link: false)
        return all
    }

    /// How a project writes down where a file is: its full path, or "asset:<name>" for one in the project's own folder, which goes wherever
    /// the project goes. The reverse of `file`.
    public static func path(_ file: URL, project: ID) -> String { name(of: file, in: assets(project)).map { "asset:" + $0 } ?? file.standardized.path }

    /// What a file is called inside a folder, if it is in there, by whatever way it is named: the folder's place from before is a link to it.
    public static func name(of file: URL, in folder: URL) -> String? {
        // (Nothing is looked up for all the files elsewhere: a server that doesn't answer makes everybody wait.)
        guard file.path.contains("/\(folder.lastPathComponent)/") else { return nil }
        let own = folder.resolvingSymlinksInPath().path + "/", path = file.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(file.lastPathComponent).path
        return path.hasPrefix(own) ? String(path.dropFirst(own.count)) : nil
    }

    /// The file itself, or a copy that stays, in the project's own folder: what lies in a folder for temporary things is gone in a few days, or
    /// when the Mac starts again (a screenshot dragged in from its thumbnail, a picture out of a mail, what an agent has just made).
    /// - Parameter made: is called when that made a new file.
    public static func kept(_ file: URL, project: ID, made: () -> Void = {}) throws -> URL {
        let p = file.standardized.path, passes = p.contains("/var/folders/") || ["/tmp/", "/var/tmp/"].contains { p.hasPrefix($0) || p.hasPrefix("/private" + $0) }
        // (What lies beside the projects stays as long as they do.)
        return passes && !p.hasPrefix(home.standardized.path + "/") ? try copy(file, to: project, made: made) : file
    }

    /// Copies a file into a project's own folder, once: a copy that is there is used again.
    public static func copy(_ file: URL, to project: ID, made: () -> Void = {}) throws -> URL {
        let fm = FileManager.default, own = assets(project), name = file.deletingPathExtension().lastPathComponent
        try fm.createDirectory(at: own, withIntermediateDirectories: true)
        var to = own.appendingPathComponent(file.lastPathComponent), n = 2
        while true {
            if fm.contentsEqual(atPath: file.path, andPath: to.path) { note(to, from: file); return to }
            // (Somebody else may take the name in this very moment.)
            do { try fm.copyItem(at: file, to: to); note(to, from: file); made(); return to } catch CocoaError.fileWriteFileExists {
                to = own.appendingPathComponent("\(name) \(n)").appendingPathExtension(file.pathExtension)
                n += 1
            }
        }
    }

    /// The files that a copy in a project's own folder was made from, as far as it is known. It is written down with the copy itself: nothing is
    /// ever to be written over what somebody gave.
    public static func origins(of copy: URL) -> [String] {
        FileNote.read("from", of: copy).split(separator: "\n").map(String.init)
    }
    public static func note(_ copy: URL, from file: URL) {
        let known = origins(of: copy), path = file.standardized.path
        if !known.contains(path) { FileNote.write((known + [path]).joined(separator: "\n"), "from", to: copy) }
    }

    /// A media item's file, found again through its bookmark when it was moved. nil when it is gone.
    public static func file(_ item: MediaItem, project: ID) -> URL? {
        if item.path.hasPrefix("asset:") {
            let u = assets(project).appendingPathComponent(String(item.path.dropFirst(6)))
            return isFile(u) ? u : nil
        }
        let u = URL(fileURLWithPath: (item.path as NSString).expandingTildeInPath)
        if isFile(u) { return u }
        var stale = false
        if let b = item.bookmark, let r = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale), isFile(r) { return r }
        return nil
    }

    /// There is a file, and not something else that a project may name: a folder, or a device, which could be read for ever.
    private static func isFile(_ u: URL) -> Bool { [S_IFREG, S_IFIFO].contains(kind(u)?.mode) }
    private static func kind(_ u: URL) -> (mode: mode_t, size: Int)? {
        var s = stat()
        return stat(u.path, &s) == 0 ? (s.st_mode & S_IFMT, Int(s.st_size)) : nil
    }

    /// A whole file that somebody else made, unless it is far larger than any of its kind.
    public static func read(_ u: URL, most: Int = 100_000_000) throws -> Data {
        guard let (mode, size) = kind(u), mode == S_IFREG else { throw CommandError("There is no file at \(u.path).") }
        guard size <= most else { throw CommandError("\(u.lastPathComponent) is \(size / 1_000_000) MB large. That is too much for a file of its kind.") }
        do { return try Data(contentsOf: u) } catch { throw CommandError("Can't read \(u.path). May chimeraEDIT open it?") }
    }
    public static func text(_ u: URL, most: Int = 100_000_000) throws -> String {
        let d = try read(u, most: most)
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""
    }

    /// How this program was started: its place, with links as they are.
    public static let started: String = {
        var n: UInt32 = 0
        _NSGetExecutablePath(nil, &n)
        var path = [CChar](repeating: 0, count: Int(n) + 1)
        return _NSGetExecutablePath(&path, &n) == 0 ? String(cString: path) : executable.path
    }()

    /// The running program itself, also when it was started through a link.
    public static let executable: URL = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "/")).resolvingSymlinksInPath()

    /// The command line tool that belongs to this copy of the app: what agents are told to start.
    public static let tool: URL = {
        let folder = executable.deletingLastPathComponent()
        let tries = [folder.appendingPathComponent("../Helpers/chimeraedit"), folder.appendingPathComponent("chimeraedit")].map(\.standardizedFileURL)
        return tries.first { FileManager.default.isExecutableFile(atPath: $0.path) } ?? executable
    }()

    /// The app's own files: fonts, the ChimeraFX engine. In the app bundle, next to the command line tool, or in the source folder while developing.
    public static let resources: URL = {
        let fm = FileManager.default
        var tries: [URL] = []
        if let h = Env["RESOURCES"] { tries.append(URL(fileURLWithPath: h, isDirectory: true)) }
        if let r = Bundle.main.resourceURL { tries.append(r) }
        let folder = executable.deletingLastPathComponent()
        tries += [folder.appendingPathComponent("../Resources"), folder.appendingPathComponent("../share/chimeraedit")]
        // While developing: beside the sources, which the build folder is in. (Another one says where they are only in a debug build: a release mustn't tell in whose folder it was made.)
        for up in ["../../..", "../../../.."] { tries.append(folder.appendingPathComponent(up + "/Resources")) }
        #if DEBUG
        tries.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources"))
        #endif
        return (tries.first { fm.fileExists(atPath: $0.appendingPathComponent("Archivo.ttf").path) } ?? tries[tries.count - 1]).standardizedFileURL
    }()
}
