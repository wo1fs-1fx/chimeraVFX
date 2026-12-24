import Foundation

public enum Files {
    /// How the message begins when there is no room.
    public static let full = "The disk is full"
    public static func failure(_ place: String) -> CommandError {
        CommandError(errno == ENOSPC || errno == EDQUOT ? "\(full): can't write \(place). Nothing was changed." : "Can't write \(place): \(String(cString: strerror(errno)))")
    }

    /// Writes a file in one piece: whoever reads it finds the old one or the new one, never half of it. With `lasting` that also holds after a crash or a
    /// power cut; what can be made again does without, which is a good deal quicker.
    ///
    /// Nothing but the file's own folder has to be writable. (Foundation's `.atomic` goes through a folder of the system when the program is shut in by a
    /// sandbox, as the tools of agents often are, and that folder is closed to them.)
    public static func write(_ data: Data, to url: URL, mode: mode_t = 0o644, lasting: Bool = true) throws {
        func fail() -> CommandError { failure(url.path) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(getpid()).\(UInt32.random(in: 0...UInt32.max))")
        let fd = open(temp.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, mode)
        guard fd >= 0 else { throw fail() }
        do {
            try data.withUnsafeBytes { raw in
                var done = 0
                while done < raw.count {
                    let n = Darwin.write(fd, raw.baseAddress?.advanced(by: done), raw.count - done)
                    if n < 0 { if errno == EINTR { continue }; throw fail() }
                    done += n
                }
            }
            // The disk writes it before the new name, also when the power goes. (Not every disk knows how; then in its own order.)
            guard !lasting || fcntl(fd, F_BARRIERFSYNC) == 0 || fsync(fd) == 0 else { throw fail() }
        } catch { close(fd); unlink(temp.path); throw error }
        close(fd)
        guard rename(temp.path, url.path) == 0 else { let e = fail(); unlink(temp.path); throw e }
    }
}
