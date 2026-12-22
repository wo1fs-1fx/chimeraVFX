import CryptoKit
import Foundation
import Metal
import VFXCore

/// A look made ready to draw: what to do step by step, with its color baked into tables on the GPU.
final class LookPlan: @unchecked Sendable {
    enum Step {
        /// Runs of color tools, as one table.
        case color(MTLTexture)
        /// The look's own strength, applied before the tools that finish the picture.
        case flatten(Double)
        /// Anything that looks at neighboring pixels or at where a pixel is.
        case tool(String, [String: JSON], seed: UInt32)
    }

    /// Passes of a look lie on each other like layers.
    struct Layer {
        let previous: Bool
        let blend: Int
        let opacity: Double
        let steps: [Step]
    }

    static let blends = ["normal", "multiply", "screen", "overlay", "softLight", "luminosity", "color"]

    let name: String
    let strength: Double
    let layers: [Layer]
    let steps: [Step]
    /// Points along each side of its tables.
    let size: Int
    /// What the engine says about the look, and the tables: all it is made of.
    private let opened: String
    let tables: [MTLTexture]

    convenience init(_ look: String, size: Int) throws {
        let opened = try LookScript.text("open", look), count = try JSON.parse(opened)["tables"]?.int ?? 0
        try self.init(opened, LookScript.bake(look, tables: count, size: size).withUnsafeBytes { try LookPlan.textures($0, count, size) }, size)
    }

    private init(_ opened: String, _ tables: [MTLTexture], _ size: Int) throws {
        let j = try JSON.parse(opened), title = j["name"]?.text ?? "Look"
        self.opened = opened; self.tables = tables; self.size = size
        func steps(_ list: JSON?) throws -> [Step] {
            try (list?.array ?? []).compactMap { s in
                if let i = s["table"]?.int, tables.indices.contains(i) { return .color(tables[i]) }
                if let k = s["flatten"]?.double { return k < 1 ? .flatten(k) : nil }
                guard let tool = s["tool"]?.text else { throw CommandError("The look “\(title)” has a step this version doesn't know.") }
                return .tool(tool, s["params"]?.object ?? [:], seed: UInt32(truncatingIfNeeded: s["seed"]?.int ?? 0))
            }
        }
        name = title
        strength = j["strength"]?.double ?? 1
        self.steps = try steps(j["steps"])
        layers = try (j["layers"]?.array ?? []).map { l in
            Layer(previous: l["previous"]?.bool ?? false, blend: LookPlan.blends.firstIndex(of: l["blend"]?.text ?? "") ?? 0, opacity: l["opacity"]?.double ?? 1, steps: try steps(l["steps"]))
        }
    }

    /// That is nothing about the look: another time it can be made.
    private struct NoRoom: Error, CustomStringConvertible, LocalizedError {
        var description: String { "There is not enough graphics memory for this look." }
        var errorDescription: String? { description }
    }

    private static func textures(_ colors: UnsafeRawBufferPointer, _ count: Int, _ n: Int) throws -> [MTLTexture] {
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .rgba16Float
        d.width = n; d.height = n; d.depth = n
        d.usage = .shaderRead
        d.storageMode = .shared
        return try (0..<count).map { i in
            guard let t = GPU.shared.device.makeTexture(descriptor: d) else { throw NoRoom() }
            t.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: colors.baseAddress! + i * n * n * n * 8, bytesPerRow: n * 8, bytesPerImage: n * n * 8)
            return t
        }
    }

    // MARK: Kept on the disk

    /// Full tables take a second of work, so they are kept: a project that is opened again has its colors at once. (A look takes about 5 MB.)
    static var folder: URL { Places.caches.appendingPathComponent("Looks", isDirectory: true) }
    private static let limit = 200 << 20

    /// The file of a look. With another version of the engine it is another one.
    static func file(_ look: String) -> URL? {
        guard let mark = LookScript.mark else { return nil }
        var h = SHA256()
        h.update(data: mark); h.update(data: Data("\(full) 1 ".utf8)); h.update(data: Data(look.utf8))
        return folder.appendingPathComponent(h.finalize().prefix(16).map { String(format: "%02x", $0) }.joined() + ".look")
    }

    /// A plan as it was kept: the length of the words, the words, the tables.
    static func read(_ look: String) -> LookPlan? {
        guard let u = file(look), let d = try? Data(contentsOf: u, options: .mappedIfSafe), d.count > 4 else { return nil }
        let words = Int(d.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }), bytes = full * full * full * 8
        guard d.count >= 4 + words, (d.count - 4 - words) % bytes == 0, let opened = String(data: d[4..<(4 + words)], encoding: .utf8) else { return nil }
        guard let p = try? LookPlan(opened, d.withUnsafeBytes { try textures(UnsafeRawBufferPointer(rebasing: $0[(4 + words)...]), (d.count - 4 - words) / bytes, full) }, full) else { return nil }
        // The ones that weren't needed for longest go first.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: u.path)
        return p
    }

    private func write(_ look: String) {
        guard let u = LookPlan.file(look) else { return }
        let words = Data(opened.utf8), n = size
        var d = withUnsafeBytes(of: UInt32(words.count)) { Data($0) } + words
        for t in tables {
            var part = Data(count: n * n * n * 8)
            part.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8, from: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0) }
            d.append(part)
        }
        try? FileManager.default.createDirectory(at: LookPlan.folder, withIntermediateDirectories: true)
        guard (try? d.write(to: u, options: .atomic)) != nil else { return }
        SoundStore.prune(LookPlan.folder, to: LookPlan.limit) { _ in true }
    }

    // MARK: Ready-made plans

    /// Points along each side of a color table, for finished pictures and for quick ones. White lies at 0.8 of a side, where the tables
    /// have a bend: with these numbers a point is exactly there. (With ChimeraFX's own 65 and 33, white comes out up to 2 and 5 % too bright.)
    /// And they are just below 64 and 32: the GPU gives a table with 66 points a side more than three times the memory of one with 61.
    static let full = 61, small = 31

    private final class Slot: @unchecked Sendable {
        let look: String
        /// Held while the plan is made.
        let making = NSLock()
        var plan: Result<LookPlan, Error>?
        /// It was looked for on the disk; it is there.
        var sought = false, kept = false
        /// Stands in line to be made in the background.
        var waits = false
        init(_ look: String) { self.look = look }
    }
    private static let lock = NSLock()
    /// By size of the tables, so that a long list of small pictures doesn't push out what plays. The one asked for last is at the end.
    nonisolated(unsafe) private static var slots: [Int: [Slot]] = [:]
    /// How many plans of a size are kept. A full one takes 2 MB for each of its tables, mostly one or two.
    static let most = 48

    private static func slot(_ look: String, _ size: Int) -> Slot {
        lock.lock(); defer { lock.unlock() }
        var list = slots[size] ?? []
        // Compared, not hashed: a look with a LUT in it can be two million letters long, and this is asked for every picture.
        let s = list.lastIndex { $0.look == look }.map { list.remove(at: $0) } ?? Slot(look)
        list.append(s)
        if list.count > most { list.removeFirst() }
        slots[size] = list
        return s
    }

    /// `keep`: it is a look that somebody has chosen, not a step on the way to one.
    private static func fill(_ s: Slot, _ size: Int, keep: Bool) throws -> LookPlan {
        s.making.lock(); defer { s.making.unlock() }
        if size == full { seek(s) }
        let made = s.plan ?? Result { try LookPlan(s.look, size: size) }
        do { _ = try made.get() } catch is NoRoom { throw NoRoom() } catch {}
        s.plan = made
        let p = try made.get()
        if keep, size == full, !s.kept { s.kept = true; p.write(s.look) }
        return p
    }

    /// Takes a full plan from the disk, if it is there. While `making` is held.
    private static func seek(_ s: Slot) {
        guard s.plan == nil, !s.sought else { return }
        s.sought = true
        if let p = read(s.look) { s.plan = .success(p); s.kept = true }
    }

    /// The plan for a look. Its color is baked the first time it is asked for; whoever else needs it meanwhile waits.
    static func of(_ look: String, size: Int = full) throws -> LookPlan { try fill(slot(look, size), size, keep: true) }

    /// The plan for a picture that is wanted right away: one with small tables, made in a sixth of the time, until the full one is ready.
    /// `soon`: that is a still frame, and somebody is looking at it.
    static func quick(_ look: String, soon: Bool = false) throws -> LookPlan {
        let s = slot(look, full)
        if s.making.try() {
            defer { s.making.unlock() }
            seek(s)
            if let p = s.plan { return try p.get() }
        }
        let p = try of(look, size: small)
        later(s, soon)
        return p
    }

    static let background = DispatchQueue(label: "ChimeraFX looks", qos: .utility)
    nonisolated(unsafe) private static var waiting = 0

    /// Makes a full plan in the background, one after the other. When several are waiting behind it already, it is left out: then somebody
    /// is moving a slider through looks that nobody sees again. A look that is still there gets in line again with its next picture.
    private static func later(_ s: Slot, _ soon: Bool) {
        if soon {
            DispatchQueue.global(qos: .userInitiated).async {
                _ = try? fill(s, full, keep: true)
                NotificationCenter.default.post(name: ChimeraFX.ready, object: nil)
            }
            return
        }
        lock.lock(); defer { lock.unlock() }
        guard !s.waits else { return }
        s.waits = true
        waiting += 1
        background.async {
            lock.lock()
            s.waits = false
            waiting -= 1
            let hurry = waiting > 4
            lock.unlock()
            if !hurry { _ = try? fill(s, full, keep: false) }
        }
    }
}
