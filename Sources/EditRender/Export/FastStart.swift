import Foundation

/// Moves the index of a movie from its end to its front, so that a player can start before it has the whole file.
/// AVAssetWriter can do that too, but it needs room for a second copy and reads at the lowest priority: on a busy Mac it took
/// ten times as long as the export itself.
enum FastStart {
    private struct Atom { let type: String; let start: Int; let size: Int; let head: Int }

    /// Works within the file. Leaves a file alone that it doesn't know the parts of: that one plays too, only not while it still loads.
    static func run(_ url: URL, _ tick: () throws -> Void) throws {
        let f = try FileHandle(forUpdating: url)
        defer { try? f.close() }
        func read(_ at: Int, _ count: Int) throws -> [UInt8] {
            try f.seek(toOffset: UInt64(at))
            return [UInt8](try f.read(upToCount: count) ?? Data())
        }
        let length = Int(try f.seekToEnd())
        var atoms: [Atom] = [], at = 0
        while at < length {
            guard let a = atom(try read(at, 16), at, length) else { return }
            atoms.append(a)
            at += a.size
        }
        guard let first = atoms.first, first.type == "ftyp", let index = atoms.last, index.type == "moov", index.size < 1 << 30 else { return }
        var moov = try read(index.start, index.size)
        guard moov.count == index.size, shift(&moov, index.head, moov.count, by: index.size) else { return }

        // From the back to the front, so nothing is overwritten before it was read.
        let start = first.size
        var end = index.start
        while end > start {
            try tick()
            let n = min(8 << 20, end - start)
            try autoreleasepool {
                try f.seek(toOffset: UInt64(end - n))
                guard let d = try f.read(upToCount: n), d.count == n else { throw CocoaError(.fileReadCorruptFile) }
                try f.seek(toOffset: UInt64(end - n + index.size))
                try f.write(contentsOf: d)
            }
            end -= n
        }
        try f.seek(toOffset: UInt64(start))
        try f.write(contentsOf: moov)
    }

    private static func number(_ b: [UInt8], _ at: Int, _ bytes: Int) -> Int { b[at..<at + bytes].reduce(0) { $0 << 8 | Int($1) } }

    /// The atom that starts with these bytes, if it lies within `limit`.
    private static func atom(_ b: [UInt8], _ start: Int, _ limit: Int) -> Atom? {
        guard b.count >= 8, let type = String(bytes: b[4..<8], encoding: .isoLatin1) else { return nil }
        var size = number(b, 0, 4), head = 8
        if size == 1 {
            guard b.count >= 16, b[8] < 0x80 else { return nil }
            size = number(b, 8, 8); head = 16
        }
        return size >= head && size <= limit - start ? Atom(type: type, start: start, size: size, head: head) : nil
    }

    /// Adds to every place in the file that the index points at. False when something in it doesn't fit; `b` is of no use then.
    private static func shift(_ b: inout [UInt8], _ from: Int, _ to: Int, by: Int) -> Bool {
        var at = from
        while at < to {
            guard let a = atom(Array(b[at..<min(at + 16, to)]), at, to) else { return false }
            let inside = a.start + a.head
            switch a.type {
            case "trak", "mdia", "minf", "stbl": if !shift(&b, inside, a.start + a.size, by: by) { return false }
            case "stco", "co64":
                let wide = a.type == "co64" ? 8 : 4
                guard a.size >= a.head + 8 else { return false }
                let count = number(b, inside + 4, 4)
                guard count * wide <= a.size - a.head - 8 else { return false }
                for i in 0..<count {
                    let p = inside + 8 + i * wide, v = number(b, p, wide) + by
                    guard wide == 8 || v <= Int(UInt32.max) else { return false }
                    for k in 0..<wide { b[p + k] = UInt8(truncatingIfNeeded: v >> (8 * (wide - 1 - k))) }
                }
            default: break
            }
            at += a.size
        }
        return true
    }
}
