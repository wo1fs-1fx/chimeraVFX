import AVFoundation
import EditCore
import Foundation

/// Where an export goes. It is made in a folder of its own next to its place and moved out at the end, so a broken file never
/// appears there, and whatever the system leaves behind while writing goes away with the folder.
struct ExportTarget {
    private(set) var final: URL
    /// The file (or folder of frames) while it is being made. Every try has its own: an encoder that hung can come to later, and then it removes what it
    /// had begun.
    private(set) var temp: URL
    let type: AVFileType
    private let workshop: Workshop
    private var tries = 0

    /// Settles the name, makes the folder and checks that there is room.
    init(_ url: URL, name: String, _ format: ExportSettings.Format, bytes: Int) throws {
        let fm = FileManager.default
        var u = url.standardizedFileURL
        guard u.isFileURL else { throw CommandError("An export goes to a file on this Mac, not to \(url.absoluteString).") }
        let isFolder = ExportTarget.isFolder(u)
        let ext = u.pathExtension.lowercased()
        var type = AVFileType.mp4
        switch format {
        case .png:
            if !isFolder, ext == "png" { u.deletePathExtension() }
            // Only a folder with nothing but our own frames is replaced; in any other one they get a folder of their own.
            if ExportTarget.isFolder(u) { if !ExportTarget.holdsOnlyFrames(u) { u = Exporter.freeName(u.appendingPathComponent(name)) } } else if fm.fileExists(atPath: u.path) { u = Exporter.freeName(u) }
        default:
            if isFolder { u = Exporter.freeName(u.appendingPathComponent(name)) }
            var fits: [String: AVFileType] = [:]
            switch format {
            case .h264, .hevc: fits = ["mp4": .mp4, "m4v": .mp4, "mov": .mov]
            case .prores422, .prores4444: fits = ["mov": .mov]
            case .m4a: fits = ["m4a": .m4a]
            case .wav: fits = ["wav": .wav, "wave": .wav]
            default: fits = ["gif": .mp4]
            }
            let mine = u.pathExtension.lowercased()
            if let t = fits[mine] { type = t } else {
                if Exporter.endings.contains(mine) { u.deletePathExtension() }
                u.appendPathExtension(Exporter.ending(format))
                type = fits[Exporter.ending(format)] ?? .mp4
            }
        }
        final = u
        self.type = type
        let folder = u.deletingLastPathComponent()
        if !fm.fileExists(atPath: folder.path) {
            do { try fm.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
                throw CommandError("The folder \(folder.path) doesn't exist and can't be made. If it is on another disk, connect that; otherwise choose another place, such as ~/Movies.")
            }
        }
        guard ExportTarget.isFolder(folder) else { throw CommandError("\(folder.path) is a file, not a folder. Choose another place, such as ~/Movies.") }
        Workshop.sweep(folder)
        try ExportTarget.checkRoom(folder, bytes)
        // Trying is the only sure way to know: privacy settings and read-only disks don't show in the permissions.
        do { workshop = try Workshop(for: u) } catch { throw ExportTarget.explain(error, u) }
        temp = workshop.url.appendingPathComponent(u.lastPathComponent)
    }

    /// Before each try. What the one before made goes away.
    mutating func begin() {
        if tries > 0 { try? FileManager.default.removeItem(at: temp.deletingLastPathComponent()) }
        tries += 1
        let folder = workshop.url.appendingPathComponent("\(tries)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        temp = folder.appendingPathComponent(final.lastPathComponent)
    }

    private static func noEntry(_ folder: URL) -> CommandError {
        CommandError("Can't write to the folder \(folder.path). Choose another one, such as ~/Movies, or allow it: in the Finder's Get Info window for the folder, or under System Settings > Privacy & Security > Files and Folders.")
    }

    static func isFolder(_ u: URL) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue
    }

    static func holdsOnlyFrames(_ u: URL) -> Bool {
        guard let all = try? FileManager.default.contentsOfDirectory(atPath: u.path) else { return false }
        let start = u.lastPathComponent + "_"
        return all.allSatisfy { f in f == ".DS_Store" || (f.hasPrefix(start) && f.hasSuffix(".png") && f.dropFirst(start.count).dropLast(4).allSatisfy(\.isNumber)) }
    }

    private static func checkRoom(_ folder: URL, _ bytes: Int) throws {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeLocalizedNameKey]
        guard let v = try? folder.resourceValues(forKeys: keys) else { return }
        // The first one counts what macOS can clear by itself, but is 0 on disks that don't know it.
        let free = max(v.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v.volumeAvailableCapacity ?? 0)), need = Int64(Double(bytes) * 1.1) + 20_000_000
        guard free > 0, free < need else { return }
        func text(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
        throw CommandError("There is not enough room on “\(v.volumeLocalizedName ?? "the disk")”: the export needs about \(text(need)) and \(text(free)) is free. Clear some space, choose another disk, or export smaller.")
    }

    var bytes: Int {
        let fm = FileManager.default
        guard ExportTarget.isFolder(final) else { return ((try? fm.attributesOfItem(atPath: final.path))?[.size] as? Int) ?? 0 }
        let all = (try? fm.contentsOfDirectory(at: final, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return all.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    /// How large it is before it goes to its place.
    var written: Int { ((try? FileManager.default.attributesOfItem(atPath: temp.path))?[.size] as? Int) ?? 0 }

    /// Puts the finished file in its place, over an older one of the same name if that may go (`over`). If not, something came there in the meantime,
    /// from another program for example: that stays, and this one gets the next free name.
    mutating func finish(over: Bool = true) throws {
        let fm = FileManager.default, wanted = final
        while true {
            // (An empty folder was made for this.)
            if ExportTarget.isFolder(final), over || (try? fm.contentsOfDirectory(atPath: final.path))?.allSatisfy({ $0.hasPrefix(".") }) ?? false { _ = try fm.replaceItemAt(final, withItemAt: temp); break }
            if over ? rename(temp.path, final.path) == 0 : ExportTarget.move(temp, to: final) { break }
            guard !over, errno == EEXIST else { throw CommandError("The finished file couldn't be put at \(final.path): \(String(cString: strerror(errno))).") }
            let old = final.lastPathComponent
            final = Exporter.freeName(wanted)
            // Frames are called like their folder.
            if ExportTarget.isFolder(temp) { for f in try fm.contentsOfDirectory(atPath: temp.path) where f.hasPrefix(old + "_") { try fm.moveItem(at: temp.appendingPathComponent(f), to: temp.appendingPathComponent(final.lastPathComponent + f.dropFirst(old.count))) } }
        }
        discard()
    }

    /// Never over anything. (Some disks can't see to that themselves.)
    private static func move(_ a: URL, to b: URL) -> Bool {
        if renamex_np(a.path, b.path, UInt32(RENAME_EXCL)) == 0 { return true }
        guard errno == ENOTSUP else { return false }
        if FileManager.default.fileExists(atPath: b.path) { errno = EEXIST; return false }
        return rename(a.path, b.path) == 0
    }

    func discard() { workshop.remove() }

    /// What went wrong, in words that help.
    static func explain(_ error: Error, _ url: URL) -> CommandError {
        if let e = error as? CommandError ?? known(error, url) { return e }
        let e = error as NSError, inner = e.userInfo[NSUnderlyingErrorKey] as? NSError
        let why = [e.localizedDescription, e.localizedFailureReason, inner.map { "\($0.domain) \($0.code)" }].compactMap { $0 }.joined(separator: " ")
        return CommandError("“\(url.lastPathComponent)” couldn't be written: \(why)")
    }

    /// The troubles that somebody has to do something about: no room, or no permission.
    static func known(_ error: Error, _ url: URL?) -> CommandError? {
        let e = error as NSError, codes = [e, e.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
        func has(_ domain: String, _ list: [Int]) -> Bool { codes.contains { $0.domain == domain && list.contains($0.code) } }
        if has(AVFoundationErrorDomain, [AVError.diskFull.rawValue]) || has(NSPOSIXErrorDomain, [Int(ENOSPC)]) || has(NSCocoaErrorDomain, [NSFileWriteOutOfSpaceError]) {
            return CommandError("The disk is full. Clear some space or choose another disk, then export again.")
        }
        if has(NSPOSIXErrorDomain, [EACCES, EPERM, EROFS].map(Int.init)) || has(NSCocoaErrorDomain, [NSFileWriteNoPermissionError]) { return noEntry(url?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/")) }
        return nil
    }
}
