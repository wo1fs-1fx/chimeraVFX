import Foundation
import VFXCore

/// A color grade made with ChimeraFX.
public struct Look: Sendable, Identifiable, Hashable {
    public enum Origin: String, Sendable, Codable { case builtIn, mine }
    public var id: String
    public var name: String
    public var category: String
    public var origin: Origin
    /// What it is like, in the words of who made it (its notes). Often empty for the user's own.
    public var about: String
    /// The look itself (format chimerafx.look, version 2).
    public var json: String

    public init(id: String, name: String, category: String, origin: Origin, about: String = "", json: String) { self.id = id; self.name = name; self.category = category; self.origin = origin; self.about = about; self.json = json }
}

/// The looks there are to choose from: the built-in ones and the user's own. Those come from My Looks, the list that ChimeraFX Studio
/// shows and changes too, from files put into the Looks folder, and from ChimeraFX in other programs, which is only read.
public final class LookStore: @unchecked Sendable {
    public static let shared = LookStore()

    /// Files put there appear too: looks (.json, .cfxlook), packs of looks (.cfxlooks) and LUTs (.cube).
    public let folder: URL
    /// A folder for each program that has ChimeraFX in it.
    private let hosts: URL
    /// Deleted files go to the Trash. Not in tests, which have a home of their own.
    var discard: (URL) throws -> Void = ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"] == nil
        ? { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) } : { try FileManager.default.removeItem(at: $0) }
    /// How long, in seconds, the folders are not looked at again. Tests don't wait.
    var rest = 1.0

    private enum Source {
        case app
        /// A file with one look in it.
        case file(URL)
        /// One look of several in a file.
        case pack(URL)
        /// An entry in My Looks.
        case studio(URL, String)
        case program(String)
    }
    private struct Entry { var look: Look; let source: Source }
    private struct File { let url: URL; let stamp: String; let program: String? }
    private struct Contents { let stamp: String; var looks: [(look: Look, key: String?)] = []; var single = true; var problem: String? }

    private let lock = NSLock()
    /// Held while My Looks is read, changed and written: looks are saved from several threads.
    private let writing = NSLock()
    private var entries: [Entry] = []
    private var contents: [String: Contents] = [:]
    private var stamp: [String]?
    private var seen = 0.0

    init(folder: URL = Places.home.appendingPathComponent("Looks", isDirectory: true), hosts: URL = ChimeraFX.home) {
        self.folder = folder
        self.hosts = hosts
    }

    // MARK: Choosing

    /// Every look: the built-in ones by category, then the user's own, the newest first.
    public var all: [Look] { current().map(\.look) }

    /// The same, by category, in the order to show them.
    public var categories: [(name: String, looks: [Look])] {
        var out: [(name: String, looks: [Look])] = []
        for l in all {
            if let i = out.firstIndex(where: { $0.name == l.category }) { out[i].looks.append(l) } else { out.append((l.category, [l])) }
        }
        return out
    }

    /// Files in the folders that are not looks, and why.
    public var problems: [String] {
        _ = current()
        lock.lock(); defer { lock.unlock() }
        return contents.sorted { $0.key < $1.key }.compactMap(\.value.problem)
    }

    /// A look by id or name, also when only part of it is given or it is spelled a little wrong. A category gives its first look.
    /// The user's own come before built-in ones of the same name.
    public func find(_ q: String) -> Look? {
        let list = all, word = q.trimmingCharacters(in: .whitespacesAndNewlines), key = Easing.key(word)
        guard !key.isEmpty, key.utf8.count < 400 else { return nil }
        if let l = list.first(where: { $0.id == word }) { return l }
        let names = (list.filter { $0.origin == .mine } + list.filter { $0.origin == .builtIn }).map { (look: $0, key: Easing.key($0.name)) }
        if let l = names.first(where: { $0.key == key || Easing.key($0.look.id) == key }) { return l.look }
        if let l = names.filter({ $0.key.contains(key) }).min(by: { $0.key.count < $1.key.count }) { return l.look }
        if let l = list.first(where: { Easing.key($0.category) == key || Easing.key($0.category.replacingOccurrences(of: "&", with: "and")) == key }) { return l }
        let close = names.map { (look: $0.look, off: Slug.distance($0.key, key)) }.min { $0.off < $1.off }
        return close.flatMap { $0.off <= max(1, key.count / 4) ? $0.look : nil }
    }

    /// The same, or an error that lists what there is.
    public func get(_ q: String) throws -> Look {
        if let l = find(q) { return l }
        throw CommandError("There is no look called “\(q)”. There are: \(all.map(\.name).joined(separator: ", ")).")
    }

    // MARK: Keeping

    /// Saves a look in My Looks under a name. The user's own look of that name is replaced.
    @discardableResult
    public func save(_ json: String, name: String) throws -> Look {
        let look = try ChimeraFX.check(json, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        return try keep(look, instead: own(look.name))
    }

    /// Gives one of the user's looks another name.
    @discardableResult
    public func rename(_ id: String, to name: String) throws -> Look {
        guard let e = current().first(where: { $0.look.id == id }), canDelete(id) else { throw CommandError("There is no look of yours with the id “\(id)”.") }
        let look = try ChimeraFX.check(e.look.json, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        if let other = own(look.name), other.look.id != id { throw CommandError("You already have a look called “\(other.look.name)”.") }
        let new = try keep(look, instead: e)
        if new.id != id { try delete(id) }
        return new
    }

    /// The user's own look of a name, among those that can be changed.
    private func own(_ name: String) -> Entry? { current().first { $0.look.name.caseInsensitiveCompare(name) == .orderedSame && canDelete($0.look.id) } }

    /// Writes a look to My Looks, or to where the one is that it replaces.
    private func keep(_ look: ChimeraFX.Checked, instead old: Entry?) throws -> Look {
        var id: String?
        do {
            // (A LUT is not a file a look can be written to.)
            if case .file(let u)? = old?.source, u.pathExtension.lowercased() != "cube" {
                try Data(look.json.utf8).write(to: u, options: .atomic)
                id = old?.look.id
            } else {
                var item = try JSON.parse(look.json).object ?? [:]
                let now = JSON.number((Date().timeIntervalSince1970 * 1000).rounded())
                var key = "u_" + UUID().uuidString.lowercased().prefix(12)
                if case .studio(_, let k)? = old?.source { key = k }
                (item["userLookId"], item["savedAt"], item["createdAt"]) = (.string(key), now, now)
                try change(studio) { list in
                    if let i = list.firstIndex(where: { $0["userLookId"]?.text == key }) {
                        item["createdAt"] = list[i]["createdAt"] ?? now
                        list[i] = .object(item)
                    } else { list.insert(.object(item), at: 0) }
                }
                id = LookStore.id("my", key)
            }
        } catch let e as CommandError { throw e } catch { throw CommandError("“\(look.name)” could not be saved: \(error.localizedDescription)") }
        forget()
        guard let kept = current().first(where: { $0.look.id == id }) else { throw CommandError("“\(look.name)” was saved but can't be read back.") }
        return kept.look
    }

    /// The list of My Looks.
    private var studio: URL { hosts.appendingPathComponent("\(StudioSession.program)/\(StudioSession.mine).json") }

    /// What can't be read is not written over.
    private func change(_ u: URL, _ how: (inout [JSON]) -> Void) throws {
        writing.lock(); defer { writing.unlock() }
        var list: [JSON] = []
        if FileManager.default.fileExists(atPath: u.path) {
            guard let l = try? JSON.parse(String(contentsOf: u, encoding: .utf8)).array else { throw CommandError("My Looks can't be read from \(u.path).") }
            list = l
        }
        how(&list)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(JSON.array(list).string().utf8).write(to: u, options: .atomic)
    }

    /// Copies the looks in a file (.json, .cfxlook, .cfxlooks) or a LUT (.cube) into My Looks. One's own looks of the same name stay as they are.
    @discardableResult
    public func add(_ file: URL) throws -> [Look] {
        let c = LookStore.read(File(url: file, stamp: "", program: nil))
        if let p = c.problem { throw CommandError(p) }
        return try c.looks.map(\.look).map { l in
            func taken(_ name: String) -> Bool { own(name).map { e in (try? ChimeraFX.check(l.json, name: e.look.name).json) != e.look.json } ?? false }
            return try save(l.json, name: taken(l.name) ? (2...).lazy.map { "\(l.name) \($0)" }.first { !taken($0) } ?? l.name : l.name)
        }
    }

    /// The file a look is in, when it lies in the Looks folder.
    public func file(_ id: String) -> URL? {
        switch current().first(where: { $0.look.id == id })?.source {
        case .file(let u), .pack(let u): return u
        default: return nil
        }
    }

    /// Whether `delete` works for a look: it is one of the user's own, and not one that belongs to another program.
    public func canDelete(_ id: String) -> Bool {
        switch current().first(where: { $0.look.id == id })?.source {
        case .file, .studio: return true
        default: return false
        }
    }

    /// Deletes one of the user's looks. Built-in ones, and those that belong to other programs, stay.
    public func delete(_ id: String) throws {
        guard let e = current().first(where: { $0.look.id == id }) else { throw CommandError("There is no look with the id “\(id)”.") }
        do {
            switch e.source {
            case .app: throw CommandError("“\(e.look.name)” comes with chimeraVFX and can't be deleted.")
            case .program(let p): throw CommandError("“\(e.look.name)” was made with ChimeraFX in \(p). Delete it there.")
            case .pack(let u): throw CommandError("“\(e.look.name)” is one of several looks in \(u.path). Remove that file to delete them all.")
            case .file(let u): try discard(u)
            case .studio(let u, let key):
                // It has no file of its own. The Trash gets one, which can be dropped back into the library.
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(e.look.name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression) + ".cfxlook")
                try Data(e.look.json.utf8).write(to: file, options: .atomic)
                try discard(file)
                try change(u) { $0.removeAll { $0["userLookId"]?.text == key } }
            }
        } catch let error as CommandError { throw error } catch { throw CommandError("“\(e.look.name)” could not be deleted: \(error.localizedDescription)") }
        forget()
    }

    // MARK: Reading

    static let own = "My Looks"

    private static let builtIn: [Look] = {
        let u = LookScript.folder.appendingPathComponent("looks/built-in.cfxlooks")
        guard let text = try? String(contentsOf: u, encoding: .utf8), let list = try? JSON.parse(text)["looks"]?.array else { return [] }
        return list.map { l in
            let name = l["name"]?.text ?? "Look"
            return Look(id: Slug.make(name), name: name, category: l["category"]?.text ?? "", origin: .builtIn, about: l["notes"]?.text ?? "", json: l.string())
        }
    }()

    /// My Looks changed. `session`: the Studio that did it and knows already.
    func forget(_ session: StudioSession? = nil) {
        lock.lock(); stamp = nil; lock.unlock()
        Outside.changed()
        NotificationCenter.default.post(name: LookStore.changed, object: session)
    }
    /// Posted, on any thread, when a look was saved or deleted, here or in the Studio (then it is the object).
    public static let changed = Notification.Name("vfx.looks.changed")

    /// What there is now. Files are read again only when they changed.
    private func current() -> [Entry] {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if stamp != nil, now - seen < rest { return entries }
        seen = now
        let files = mine() + programs(), stamps = files.map { $0.url.path + $0.stamp }
        if stamps == stamp { return entries }
        if stamp != nil { Outside.changed() }
        stamp = stamps

        var list = LookStore.builtIn.map { Entry(look: $0, source: .app) }
        let shelves = Set(list.map(\.look.category)), notes = Set(list.map(\.look.about))
        var used = Set(list.map(\.look.id)), read: [String: Contents] = [:]
        for f in files {
            let c = contents[f.url.path].flatMap { $0.stamp == f.stamp ? $0 : nil } ?? LookStore.read(f)
            read[f.url.path] = c
            for (look, key) in c.looks {
                var l = look
                let source: Source
                if let p = f.program, p != StudioSession.program {
                    source = .program(p)
                    l.category = "ChimeraFX · \(p)"
                } else {
                    source = f.program != nil ? .studio(f.url, key ?? "") : (c.single ? .file(f.url) : .pack(f.url))
                    // A changed built-in look still says Warm or Night, and what it was like; it is the user's own now.
                    if l.category.isEmpty || shelves.contains(l.category) { l.category = LookStore.own }
                    if notes.contains(l.about) { l.about = "" }
                }
                var n = 1
                while !used.insert(l.id).inserted { n += 1; l.id = "\(look.id)-\(n)" }
                list.append(Entry(look: l, source: source))
            }
        }
        contents = read
        entries = list
        return list
    }

    private static func stamp(_ u: URL) -> (text: String, date: Date)? {
        guard let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]), v.isRegularFile == true else { return nil }
        let d = v.contentModificationDate ?? .distantPast
        return ("|\(d.timeIntervalSinceReferenceDate)|\(v.fileSize ?? 0)", d)
    }

    /// The files in the Looks folder and in folders inside it, the newest first.
    private func mine() -> [File] {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        let found = (all?.compactMap { $0 as? URL } ?? []).filter { ["json", "cfxlook", "cfxlooks", "gfxrlook", "cube"].contains($0.pathExtension.lowercased()) }
        return found.compactMap { u in LookStore.stamp(u).map { (File(url: u, stamp: $0.text, program: nil), $0.date) } }.sorted { ($0.1, $1.0.url.path) > ($1.1, $0.0.url.path) }.map(\.0)
    }

    /// What ChimeraFX keeps for the programs it works in: My Looks, and the look last worked on (that of our own Studio is on its clip already).
    private func programs() -> [File] {
        let fm = FileManager.default
        let folders = ((try? fm.contentsOfDirectory(atPath: hosts.path)) ?? []).filter { !$0.hasPrefix(".") }
        return folders.sorted { ($0 == StudioSession.program ? 0 : 1, $0) < ($1 == StudioSession.program ? 0 : 1, $1) }.flatMap { p -> [File] in
            let d = hosts.appendingPathComponent(p, isDirectory: true)
            let names = ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).sorted().filter { n in
                let k = n.lowercased()
                if n == StudioSession.mine + ".json" { return true }
                return p != StudioSession.program && (k.hasSuffix(".cfxlook") || k.hasSuffix(".cfxlooks") || k == "gfxr.session.json" || k.hasSuffix("lastlook.json"))
            }
            return names.compactMap { n in LookStore.stamp(d.appendingPathComponent(n)).map { File(url: d.appendingPathComponent(n), stamp: $0.text, program: p) } }
        }
    }

    private static func id(_ owner: String, _ key: String) -> String { Slug.make("\(owner) \(key)", maxLength: 80) }

    /// The looks in a file: one, a list, a pack, a session of the Studio, or a LUT.
    private static func read(_ f: File) -> Contents {
        var c = Contents(stamp: f.stamp)
        let title = f.url.deletingPathExtension().lastPathComponent
        do {
            var list: [JSON] = []
            if f.url.pathExtension.lowercased() == "cube" { list = [try JSON.parse(ChimeraFX.importCube(f.url))] } else {
                guard let j = try? JSON.parse(Places.text(f.url)) else { throw CommandError("it isn't valid JSON") }
                if let l = j["looks"]?.array ?? j.array { list = l; c.single = false } else { list = [j] }
            }
            for item in list {
                let look = try ChimeraFX.check(item.string()), key = item["userLookId"]?.text
                if look.about == "no change", f.program != nil { continue }
                var name = look.name
                if name == "Untitled Look" || name.isEmpty { name = f.program.map { "Last Look in \($0)" } ?? title }
                let id = key ?? (c.single ? title : "\(title) \(name)"), owner = f.program.map { $0 == StudioSession.program ? "my" : $0 } ?? "my"
                c.looks.append((Look(id: LookStore.id(owner, id), name: name, category: look.category, origin: .mine, about: item["notes"]?.text ?? "", json: look.json), key))
            }
        } catch { c.problem = "\(f.url.path): \(error)" }
        return c
    }
}
