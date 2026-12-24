@testable import EditAgent
import EditCore
import Foundation
import Testing

/// Project files written by hand, with mistakes in them: nothing goes without a word, and the file as it was is kept.
struct HandWrittenTests {
    private let file = #"{"name":"Trip","comps":[{"id":"main","fps":30,"clips":[{"id":"c1","kind":"solid","start":0,"duration":3.333,"title":"A","effects":[{"type":"glow"},{"id":"e2"}]},{"id":"c1","kind":"solid","start":3.333,"duration":2}]}]}"#

    @Test func mistakesAreSaidAndTheFileIsKept() throws {
        let b = Bench(), s = b.store
        try FileManager.default.createDirectory(at: s.folder, withIntermediateDirectories: true)
        try Data(file.utf8).write(to: s.file("trip"))
        let r = b.ok(["op": "get_project"])
        for part in ["“title” means nothing here", "effects › 1: “type” is missing", "“c1” is there twice"] { #expect(r.warnings.contains { $0.contains(part) }, "\(part): \(r.warnings)") }
        func kept() -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: s.trash, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("trip before") } }
        #expect(kept().isEmpty)
        let made = b.ok(["op": "add_text", "text": "Hi"])
        #expect(made.warnings.contains { $0.contains("“title”") })
        #expect(kept().count == 1)
        if let u = kept().first { #expect(try Data(contentsOf: u) == Data(file.utf8)) }
        // The file is right from now on.
        #expect(!b.ok(["op": "add_text", "text": "Ho"]).all.contains("In the project file") && kept().count == 1)
        #expect(try b.comp.clips.count == 4 && b.project.comps[0].clips[0].effects.map(\.type) == ["glow"])
        // Undo brings back the first version, letter by letter.
        #expect(b.ok(["op": "undo"]).ok && b.ok(["op": "undo"]).ok)
        #expect(try Data(contentsOf: s.file("trip")) == Data(file.utf8))
    }

    @Test func savingInTheAppKeepsOneCopy() throws {
        let s = ProjectStore(folder: Bench.home.appendingPathComponent(UUID().uuidString, isDirectory: true))
        try FileManager.default.createDirectory(at: s.folder, withIntermediateDirectories: true)
        try Data(file.utf8).write(to: s.file("trip"))
        var p = try s.load("trip")
        #expect(s.remarks("trip").count == 3)
        for n in 1...3 { p.name = "Trip \(n)"; try s.save(p) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: s.trash.path).count == 1)
        _ = try s.load("trip")
        #expect(s.remarks("trip").isEmpty)
    }
}
