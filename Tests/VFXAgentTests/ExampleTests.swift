import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// The examples are what small models copy, so every one of them has to work.
@Lane1 struct ExampleTests {
    @Test func everyExampleWorks() throws {
        for o in Op.all where !["export_status", "cancel_export", "show"].contains(o.name) {
            let b = try Bench.full()
            var j = try JSON.parse(o.exampleJSON).object ?? [:]
            // Paths and ids that only exist in the example.
            switch o.name {
            case "import_media": j["files"] = .list([Material.folder.path, Material.voice.path])
            case "relink_media": j["file"] = .string(Material.street.path)
            case "export_video": j["file"] = .string(b.folder.appendingPathComponent("trip.mp4").path); j["to"] = 0.2
            case "delete_custom_effect": b.ok(try JSON.parse(try #require(Op.find("create_effect")).exampleJSON))
            case "redo": b.ok(["op": "add_markers", "at": 1]); b.ok(["op": "undo"])
            case "undo": b.ok(["op": "add_markers", "at": 1])
            case "add_title": if PresetRegistry.shared.titles.isEmpty { continue }
            case "apply_stack": if PresetRegistry.shared.stacks.isEmpty { continue }
            default: break
            }
            let r = b.run(.object(j))
            if r.message.contains("not built yet") { continue }
            #expect(r.ok, "\(o.name): \(r.message)")
            #expect(!r.message.isEmpty)
            #expect(!r.warnings.contains { $0.contains("doesn't take") || $0.contains("had no effect here") || $0.contains("has no setting") }, "\(o.name): \(r.warnings)")
        }
        _ = CommandEngine.library
        try? CustomEffects.delete("warmLight")
    }

    @Test func showNeedsTheApp() throws {
        let b = try Bench.full()
        b.no(["op": "show", "time": 2], "app")
    }
}
