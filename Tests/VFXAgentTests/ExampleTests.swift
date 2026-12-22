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
            case "bake_expression": b.ok(["op": "set_expression", "clip": "c3", "property": "rotation", "expression": "wiggle(1, 5)"])
            case "rove": b.ok(["op": "animate", "clip": "c3", "property": "position", "keyframes": [["time": 0, "value": [0, 0]], ["time": 0.5, "value": [300, 0]], ["time": 2, "value": [300, 200]]]])
            default: break
            }
            let r = b.run(.object(j))
            #expect(r.ok, "\(o.name): \(r.message)")
            #expect(!r.message.isEmpty)
            #expect(!r.warnings.contains { $0.contains("doesn't take") || $0.contains("had no effect here") || $0.contains("has no setting") }, "\(o.name): \(r.warnings)")
        }
        _ = CommandEngine.library
        try? CustomEffects.delete("warmLight")
    }

    /// What is said when a command is sent twice is true: that it was done twice, or that nothing new came of it.
    @Test func theSecondTimeIsTold() throws {
        var same: [String] = [], twice: [String] = []
        for o in Op.all where o.use == .changes && !["import_media", "relink_media", "undo", "redo", "delete_project", "create_project"].contains(o.name) {
            let b = try Bench.full(), t = Talk(b, tools: .all), args = (try JSON.parse(o.exampleJSON).object ?? [:]).filter { $0.key != "op" }
            _ = t.call(o.name, .object(args))
            func read() -> String { b.ok(["op": "read_project"]).message }
            let before = read(), comps = try b.store.load("trip").comps, text = t.call(o.name, .object(args)).text
            if text.contains("The answer is the same") { same.append(o.name); #expect(before == read(), "\(o.name): \(text)") }
            if text.contains("done twice") { twice.append(o.name); #expect(try comps != b.store.load("trip").comps, "\(o.name): \(text)") }
        }
        #expect(same.count > 8 && twice.count > 8, "\(same) \(twice)")
    }

    @Test func showNeedsTheApp() throws {
        let b = try Bench.full()
        b.no(["op": "show", "time": 2], "app")
    }
}
