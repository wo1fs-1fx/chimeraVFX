import Foundation
import VFXCore

/// The way into the Chimera app: a folder with a small program, a “Head”, that Chimera runs when someone asks for a video in one of its
/// chats. It comes with this app, and is copied into Chimera's plugins folder only when the person says so.
public struct ChimeraHead: Sendable {
    /// `other`: there is a Head of the same name that isn't ours, called this.
    public enum State: Sendable, Equatable { case missing, older, ready, other(String) }

    private let chimera: URL, source: URL
    /// What the Head keeps for itself: the projects of the last few videos, for changes, and the pictures that came with a message.
    private var cache: URL { chimera.appendingPathComponent("plugin-cache/chimeravfx", isDirectory: true) }
    private var kept: ProjectStore { ProjectStore(folder: cache.appendingPathComponent("home/Projects", isDirectory: true)) }
    /// Where Chimera finds it.
    public var folder: URL { chimera.appendingPathComponent("plugins/chimeravfx", isDirectory: true) }
    /// The folders it looks in for clips and songs, for the person to change.
    public var mediaFolders: URL { folder.appendingPathComponent("media-folders.txt") }

    public init(chimera: URL = Places.chimera, source: URL = Places.resources.appendingPathComponent("chimera-head", isDirectory: true)) { self.chimera = chimera; self.source = source }

    /// Chimera has been on this Mac: its own folder is there.
    public var hasChimera: Bool { ChimeraHead.exists(chimera) }

    /// The Head looks for this app in the two places where apps belong.
    public static var findsApp: Bool { ["/Applications", NSHomeDirectory() + "/Applications"].contains { exists(URL(fileURLWithPath: $0 + "/chimeraVFX.app")) } }

    public var state: State {
        guard ChimeraHead.exists(folder) else { return .missing }
        if let name = manifest(folder)?["name"]?.text, name != "chimeraVFX" { return .other(name) }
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
        // First beside it, under a name that Chimera skips: so it is there as a whole, or as it was before.
        let new = folder.deletingLastPathComponent().appendingPathComponent(".chimeravfx-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: new) }
        try fm.copyItem(at: source, to: new)
        if let list = fm.contents(atPath: mediaFolders.path) { try list.write(to: new.appendingPathComponent(mediaFolders.lastPathComponent)) }
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name != "__pycache__" && !ChimeraHead.exists(new.appendingPathComponent(name)) {
            try fm.copyItem(at: folder.appendingPathComponent(name), to: new.appendingPathComponent(name))
        }
        if ChimeraHead.exists(folder) { _ = try fm.replaceItemAt(folder, withItemAt: new, options: .usingNewMetadataOnly) } else { try fm.moveItem(at: new, to: folder) }
    }

    /// Takes it out of Chimera again, with the videos and plans it kept there. The person's list of folders is in the Trash then.
    public func remove() throws {
        guard ChimeraHead.exists(folder) else { return }
        try leaveOthers()
        if ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"] == nil { try FileManager.default.trashItem(at: folder, resultingItemURL: nil) } else { try FileManager.default.removeItem(at: folder) }
        try? FileManager.default.removeItem(at: cache)
    }

    private func leaveOthers() throws {
        if case .other(let name) = state { throw CommandError("Chimera already has another Head in its folder “chimeravfx”: “\(name)”. It was left as it is. To use this one, first take that folder out of \(folder.deletingLastPathComponent().path).") }
    }

    // MARK: Going on by hand

    /// The videos last made in chats, the newest first.
    public var videos: [ProjectInfo] { kept.list() }

    /// Makes one of them a project of the person's own. The pictures from the chat come along: the Head throws its copies away some day.
    public func take(_ id: ID, into store: ProjectStore) throws -> Project {
        var p = try store.take(kept.file(id))
        let own = cache.standardizedFileURL.path + "/", assets = store.assets(p.id)
        for i in p.media.indices where p.media[i].path.hasPrefix(own) {
            let from = URL(fileURLWithPath: p.media[i].path), name = from.lastPathComponent, to = assets.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
            if !ChimeraHead.exists(to) { try FileManager.default.copyItem(at: from, to: to) }
            p.media[i].path = "asset:" + name
        }
        try store.save(p)
        return p
    }

    private func manifest(_ folder: URL) -> JSON? { FileManager.default.contents(atPath: folder.appendingPathComponent("plugin.json").path).flatMap { try? JSON.parse($0) } }
    private func version(_ folder: URL) -> String? { manifest(folder)?["version"]?.text }

    private static func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }
}
