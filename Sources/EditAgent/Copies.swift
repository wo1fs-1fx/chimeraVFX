import EditCore
import EditRender
import Foundation
import os

/// Files that a command puts into a project's own folder. When nothing comes of the command they go again: nobody would know about them, and a
/// new project by that name would have to be called something else.
final class Copies {
    /// Those of all the commands at work. Several may count on the same file, so it only goes when none of them needs it.
    private struct Share { var users = 0, isNew = false }
    private static let shared = OSAllocatedUnfairLock(initialState: [URL: Share]())
    private var mine: [URL: ID] = [:]

    /// The file itself, or a copy that stays (see `Places.kept`).
    func kept(_ file: URL, project: ID) throws -> URL {
        for _ in 0..<4 {
            var isNew = false
            let own = try Places.kept(file, project: project) { isNew = true }
            guard own != file else { return file }
            add(own, project, isNew: isNew)
            // (It may have been there from a command that failed at this very moment.)
            if FileManager.default.fileExists(atPath: own.path) { return own }
            settle(own, stays: true)
        }
        throw CommandError("“\(file.lastPathComponent)” could not be copied into the project.")
    }

    /// - Parameter isNew: it was made just now. What was there before belongs to somebody.
    func add(_ file: URL, _ project: ID, isNew: Bool) {
        let isFirst = mine.updateValue(project, forKey: file) == nil
        Copies.shared.withLock { s in
            s[file, default: Share()].users += isFirst ? 1 : 0
            if isNew { s[file]?.isNew = true }
        }
    }

    /// The command is over. All that it made stays, or else only what the projects use.
    func settle(_ host: CommandHost, all: Bool) {
        for (id, files) in Dictionary(grouping: mine, by: \.value) {
            let project = all ? nil : try? host.load(id), exists = project != nil || all || host.store.exists(id)
            for (u, _) in files {
                // (A project that can't be read may well use it.)
                settle(u, stays: all || project.map { p in p.media.contains { $0.path == Places.path(u, project: id) } } ?? exists)
            }
            // The folder of a project that never came to be. (It only goes when it is empty.)
            if !exists { rmdir(Places.assets(id).path) }
        }
    }

    private func settle(_ file: URL, stays: Bool) {
        guard mine.removeValue(forKey: file) != nil else { return }
        Copies.shared.withLock { s in
            guard var x = s[file] else { return }
            x.users -= 1
            if stays { x.isNew = false } else if x.users <= 0, x.isNew { try? FileManager.default.removeItem(at: file) }
            s[file] = x.users > 0 ? x : nil
        }
    }

    deinit { for u in Array(mine.keys) { settle(u, stays: true) } }
}

extension ProjectStore {
    /// Of a project's file only what it says about the files it uses: all the rest takes long to read.
    private struct Uses: Decodable {
        struct File: Decodable { var path: String?, bookmark: String? }
        var name: String?, media: [File]?
    }

    /// The project that would lose a file if something were written here.
    /// - Parameter now: a project as it is at this moment; the others are read from their files.
    public func user(of u: URL, now: Project? = nil) -> (id: ID, name: String)? {
        let lost = Replaced(u)
        guard !lost.isEmpty else { return nil }
        if let now, now.media.contains(where: { lost.contains($0, of: now.id) }) { return (now.id, now.name) }
        for n in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where n.hasSuffix(".json") && !n.hasPrefix(".") {
            let id = String(n.dropLast(5))
            guard id != now?.id, let d = try? Data(contentsOf: file(id)), let p = try? JSONDecoder().decode(Uses.self, from: d) else { continue }
            let all = (p.media ?? []).compactMap { f in f.path.map { path in var m = MediaItem(id: "", name: "", kind: .video, path: path); m.bookmark = f.bookmark.flatMap { Data(base64Encoded: $0) }; return m } }
            if all.contains(where: { lost.contains($0, of: id) }) { return (id, p.name ?? id) }
        }
        return nil
    }
}
