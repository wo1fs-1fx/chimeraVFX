import Foundation
import VFXCore

/// Stacks that people save from the effects of a clip: a JSON file each in the Stacks folder, known like the built-in ones.
public enum CustomStacks {
    private struct Kept: Codable { var name: String; var effects: [Effect] }
    private static let mark = "my."

    public static var folder: URL { Places.home.appendingPathComponent("Stacks", isDirectory: true) }
    public static var all: [EffectStack] { PresetRegistry.shared.stacks.filter { isMine($0.id) } }
    /// True for stacks made here rather than shipped with the app.
    public static func isMine(_ id: String) -> Bool { id.hasPrefix(mark) }
    /// Where one of them is kept: under its name, as far as files can have it.
    public static func file(_ id: String) -> URL { folder.appendingPathComponent(id.dropFirst(mark.count) + ".json") }
    private static func id(_ name: String) -> String { mark + String(name.map { "/:".contains($0) ? "-" : $0 }) }

    /// Makes the saved ones known. Files that can't be read are left alone.
    static func load() {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
        let all = files.compactMap { f -> EffectStack? in
            guard let k = kept(folder.appendingPathComponent(f)) else { return nil }
            let list = k.effects.map { (type: $0.type, params: $0.params.mapValues(\.value)) }
            // Nobody wrote what it does, so it says what is in it.
            return EffectStack(mark + f.dropLast(5), k.name, about: EffectStack("", "", about: "", list).parts, list, names: k.effects.map(\.name))
        }
        PresetRegistry.shared.keep(own: all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
    }
    private static func kept(_ file: URL) -> Kept? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } }
    private static func write(_ k: Kept, _ file: URL) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try Files.write(try e.encode(k), to: file)
    }

    /// Keeps effects under a name, in place of the stack that has it. A stack is a state that fits every clip: what is switched off, masks and keyframes stay out.
    public static func save(_ name: String, _ effects: [Effect]) throws {
        let list = effects.filter(\.enabled).enumerated().map { n, e in var e = e.copy("e\(n + 1)"); e.params = e.params.filter { !$0.value.isAnimated }; return e }
        guard !list.isEmpty else { throw CommandError("There is no effect to save.") }
        try write(Kept(name: name, effects: list), file(id(name)))
        load()
    }

    /// Gives one another name, and with it another id.
    public static func rename(_ old: String, to name: String) throws -> String {
        let new = id(name), from = file(old), to = file(new)
        guard var k = kept(from) else { throw CommandError("The file of this stack is gone.") }
        // (To the disk “tape” and “Tape” are the same file.)
        if new.lowercased() != old.lowercased(), FileManager.default.fileExists(atPath: to.path) { throw CommandError("There is another stack called “\(name)”.") }
        if new != old { try FileManager.default.moveItem(at: from, to: to) }
        k.name = name
        try write(k, to)
        load()
        return new
    }

    /// Moves one to the Trash. (What tests make doesn't go to the person's Trash.)
    public static func delete(_ id: String) throws {
        let fm = FileManager.default
        if ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"] == nil { try fm.trashItem(at: file(id), resultingItemURL: nil) } else { try fm.removeItem(at: file(id)) }
        load()
    }
}
