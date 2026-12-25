import Foundation

/// The app was called chimeraVFX until version 0.2. What people made with it, and what their scripts and agents say to it, goes on working:
/// everything about the old name is in here, or asks here.
public enum OldName {
    public static let app = "chimeraVFX", tool = "chimeravfx", id = "engineering.chimera.vfx"

    /// Where a folder of ours is. One that still has its old name gets the new one now. With `link` the old name stays as a link to it: a copy of the
    /// old app that is still open, and scripts that know the old place, go on finding everything. Both happen in one step, so at no moment is nothing there.
    /// Where that isn't possible the folder stays what it was, and is used there. When both are there, with something in them, both stay.
    public static func folder(_ name: String, was old: String, in parent: URL, link: Bool = true) -> URL {
        let new = parent.appendingPathComponent(name, isDirectory: true), before = parent.appendingPathComponent(old, isDirectory: true)
        // What is there under the old name: a folder, or a link of the person's own to one elsewhere. Not the link that this leaves behind.
        func waits() -> Bool {
            guard OldName.link(before) != name else { return false }
            var s = stat()
            if stat(before.path, &s) == 0 { return s.st_mode & S_IFMT == S_IFDIR }
            // A link to a disk that isn't connected now. Beginning anew here would leave behind what is on it.
            return lstat(before.path, &s) == 0
        }
        guard waits() else { return new }
        // Programs that start at the same time wait here for the first one, and then find it done.
        let f = open(before.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        defer { if f >= 0 { close(f) } }
        guard f >= 0, flock(f, LOCK_EX) == 0 else { return FileManager.default.fileExists(atPath: new.path) ? new : before }
        guard waits() else { return new }
        guard link else {
            if renamex_np(before.path, new.path, UInt32(RENAME_EXCL)) == 0 { return new }
            return FileManager.default.fileExists(atPath: new.path) ? new : before
        }
        // The link comes first, in the new place and naming itself. Then the two change places. (It may be there from a time when this was interrupted. An empty folder makes room.)
        if OldName.link(new) != name {
            // The app makes an empty folder for projects as soon as it is opened, and Finder leaves its notes: that is nobody's work. (A link to projects elsewhere is.)
            if Set(Places.names(in: new)).isSubset(of: ["Projects", ".DS_Store"]), OldName.link(new.appendingPathComponent("Projects")) == nil {
                for n in ["Projects/.DS_Store", ".DS_Store"] { unlink(new.path + "/" + n) }
                rmdir(new.path + "/Projects")
            }
            rmdir(new.path)
            guard symlink(name, new.path) == 0 else { return FileManager.default.fileExists(atPath: new.path) ? new : before }
        }
        if renamex_np(before.path, new.path, UInt32(RENAME_SWAP)) == 0 { return new }
        // Some disks, on servers, can't do that in one step.
        unlink(new.path)
        guard renamex_np(before.path, new.path, 0) == 0 else { return before }
        symlink(name, before.path)
        return new
    }

    /// What a link says, if it is one.
    private static func link(_ u: URL) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) }
}

/// What the environment says to this program: `Env["HOME"]` is CHIMERAEDIT_HOME, or CHIMERAVFX_HOME from before. Nothing in it is the same as none.
public enum Env {
    public static subscript(_ name: String) -> String? {
        for app in ["CHIMERAEDIT_", "CHIMERAVFX_"] { if let v = getenv(app + name), v.pointee != 0 { return String(cString: v) } }
        return nil
    }
}

/// Short notes of ours that go with a file wherever it goes.
public enum FileNote {
    public static func write(_ text: String, _ name: String, to file: URL) { setxattr(file.path, "engineering.chimera.edit." + name, text, text.utf8.count, 0, 0) }
    /// Empty when there is none.
    public static func read(_ name: String, of file: URL) -> String {
        var b = [UInt8](repeating: 0, count: 8000)
        for app in ["engineering.chimera.edit.", OldName.id + "."] {
            let n = getxattr(file.path, app + name, &b, b.count, 0, 0)
            if n > 0 { return String(decoding: b[..<n], as: UTF8.self) }
        }
        return ""
    }
}
