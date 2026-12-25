import EditCore
import Foundation

/// The way into the Chimera app: a folder with a small program, a “Head”, that Chimera runs when someone asks for a video in one of its
/// chats. It comes with this app, and is copied into Chimera's plugins folder only when the person says so.
public struct ChimeraHead: Sendable {
    /// `other`: there is a Head of the same name that isn't ours, called this.
    public enum State: Sendable, Equatable { case missing, older, ready, other(String) }

    private let chimera: URL, source: URL
    /// What the Head keeps for itself: the projects of the last few videos, for changes, and the pictures that came with a message.
    private var cache: URL { ChimeraHead.exists(caches[0]) || !ChimeraHead.exists(caches[1]) ? caches[0] : caches[1] }
    /// Now, and when the app had its old name.
    private var caches: [URL] { ["chimeraedit", OldName.tool].map { chimera.appendingPathComponent("plugin-cache/\($0)", isDirectory: true) } }
    /// Our Head from when the app had its old name, if it is there. It looks for that app, so it has to be brought up to date.
    private var before: URL? {
        let u = chimera.appendingPathComponent("plugins/\(OldName.tool)", isDirectory: true)
        return ChimeraHead.exists(u) && isOurs(u) ? u : nil
    }
    private var kept: ProjectStore { ProjectStore(folder: cache.appendingPathComponent("home/Projects", isDirectory: true)) }
    /// Where Chimera finds it.
    public var folder: URL { chimera.appendingPathComponent("plugins/chimeraedit", isDirectory: true) }
    /// The folders it looks in for clips and songs, for the person to change.
    public var mediaFolders: URL { (ChimeraHead.exists(folder) ? folder : before ?? folder).appendingPathComponent("media-folders.txt") }

    public init(chimera: URL = Places.chimera, source: URL = Places.resources.appendingPathComponent("chimera-head", isDirectory: true)) { self.chimera = chimera; self.source = source }

    /// Chimera has been on this Mac: its own folder is there.
    public var hasChimera: Bool { ChimeraHead.exists(chimera) }

    /// The Head looks for this app in the two places where apps belong.
    public static var findsApp: Bool { ["/Applications", NSHomeDirectory() + "/Applications"].contains { exists(URL(fileURLWithPath: $0 + "/chimeraEDIT.app")) } }

    public var state: State {
        guard ChimeraHead.exists(folder) else { return before == nil ? .missing : .older }
        if !isOurs(folder) { return .other(manifest(folder)?["name"]?.text ?? "") }
        // One that can't be read is as good as old, and so is one of the same number that isn't the same.
        guard let there = version(folder), let ours = version(source) else { return .older }
        switch there.compare(ours, options: .numeric) {
        case .orderedAscending: return .older
        case .orderedSame: return ["plugin.json", "run.py", "README.md"].allSatisfy { FileManager.default.contentsEqual(atPath: source.appendingPathComponent($0).path, andPath: folder.appendingPathComponent($0).path) } ? .ready : .older
        case .orderedDescending: return .ready
        }
    }

    /// Copies the Head into Chimera, or its new version over an old one. The person's own list of media folders stays, and what else they have put there.
    public func add() throws {
        let fm = FileManager.default
        guard hasChimera else { throw CommandError("Chimera isn't on this Mac: there is no folder \(chimera.path).") }
        try leaveOthers()
        // (The Head reads the person's projects, in their new place.)
        _ = Places.home
        let before = before, there = ChimeraHead.exists(folder) ? folder : before ?? folder
        // First beside it, under a name that Chimera skips: so it is there as a whole, or as it was before.
        let new = folder.deletingLastPathComponent().appendingPathComponent(".chimeraedit-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: new) }
        try fm.copyItem(at: source, to: new)
        let list = mediaFolders.lastPathComponent
        if let own = fm.contents(atPath: there.appendingPathComponent(list).path) { try own.write(to: new.appendingPathComponent(list)) }
        for name in (try? fm.contentsOfDirectory(atPath: there.path)) ?? [] where name != "__pycache__" && !ChimeraHead.exists(new.appendingPathComponent(name)) {
            try fm.copyItem(at: there.appendingPathComponent(name), to: new.appendingPathComponent(name))
        }
        if ChimeraHead.exists(folder) { _ = try fm.replaceItemAt(folder, withItemAt: new, options: .usingNewMetadataOnly) } else { try fm.moveItem(at: new, to: folder) }
        guard let before else { return }
        // The last videos come along, too, and the projects in there still know the old place.
        _ = OldName.folder(caches[0].lastPathComponent, was: OldName.tool, in: caches[0].deletingLastPathComponent())
        try discard(before)
    }

    /// Takes it out of Chimera again, with the videos and plans it kept there. The person's list of folders is in the Trash then.
    public func remove() throws {
        try leaveOthers()
        for u in [folder, before].compactMap({ $0 }) where ChimeraHead.exists(u) { try discard(u) }
        for u in caches { try? FileManager.default.removeItem(at: u) }
    }

    private func discard(_ u: URL) throws {
        if Places.own == nil { try FileManager.default.trashItem(at: u, resultingItemURL: nil) } else { try FileManager.default.removeItem(at: u) }
    }

    private func leaveOthers() throws {
        if case .other(let name) = state { throw CommandError("Chimera already has another Head in its folder “chimeraedit”: “\(name)”. It was left as it is. To use this one, first take that folder out of \(folder.deletingLastPathComponent().path).") }
    }

    // MARK: Going on by hand

    /// The videos last made in chats, the newest first.
    public var videos: [ProjectInfo] { kept.list() }

    /// Makes one of them a project of the person's own. The pictures from the chat come along: the Head throws its copies away some day.
    public func take(_ id: ID, into store: ProjectStore) throws -> Project {
        var p = try store.take(kept.file(id))
        let own = caches.map { $0.standardizedFileURL.path + "/" }, assets = store.assets(p.id)
        for i in p.media.indices where own.contains(where: { p.media[i].path.hasPrefix($0) }) {
            let from = URL(fileURLWithPath: p.media[i].path), name = from.lastPathComponent, to = assets.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
            if !ChimeraHead.exists(to) { try FileManager.default.copyItem(at: from, to: to) }
            p.media[i].path = "asset:" + name
        }
        try store.save(p)
        return p
    }

    /// One without a name, or that can't be read, was ours and is broken.
    private func isOurs(_ folder: URL) -> Bool { ["chimeraEDIT", OldName.app, nil].contains(manifest(folder)?["name"]?.text) }
    private func manifest(_ folder: URL) -> JSON? { FileManager.default.contents(atPath: folder.appendingPathComponent("plugin.json").path).flatMap { try? JSON.parse($0) } }
    private func version(_ folder: URL) -> String? { manifest(folder)?["version"]?.text }

    private static func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }
}
