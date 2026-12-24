@testable import EditAgent
import EditCore
import Foundation
import Testing

/// The Model Context Protocol, message by message.
@Lane3 struct MCPTests {
    @Test func itIntroducesItself() throws {
        let t = Talk(try Bench.colors())
        for v in MCPServer.versions { #expect(t.ask("initialize", ["protocolVersion": .string(v), "capabilities": [:], "clientInfo": ["name": "test"]])["result"]?["protocolVersion"]?.text == v) }
        let r = t.ask("initialize", ["protocolVersion": "2099-01-01"])["result"]
        #expect(r?["protocolVersion"]?.text == MCPServer.versions[0] && r?["serverInfo"]?["version"]?.text == About.version && r?["capabilities"]?["tools"] != nil)
        #expect((r?["instructions"]?.text ?? "").count > 100)
        #expect(t.say("{\"jsonrpc\": \"2.0\", \"method\": \"notifications/initialized\"}").isEmpty)
        #expect(t.ask("ping")["result"] == [:])
        #expect(t.ask("resources/list")["result"]?["resources"] == [] && t.ask("prompts/list")["result"]?["prompts"] == [])
        #expect(t.ask("nonsense/list")["error"]?["code"] == -32601)
    }

    @Test func toolsAreWellFormed() throws {
        let b = try Bench.colors()
        for (choice, n) in [(MCPServer.Choice.basic, 24...32), (.full, 38...48), (.all, 60...100), (.these(["add_text", "set"]), 2...2)] {
            let tools = Talk(b, tools: choice).ask("tools/list")["result"]?["tools"]?.array ?? []
            #expect(n.contains(tools.count), "\(tools.count)")
            #expect(Set(tools.compactMap { $0["name"]?.text }).count == tools.count)
            for x in tools {
                let s = x["inputSchema"], name = x["name"]?.text ?? "?"
                #expect(s?["type"] == "object" && !(x["description"]?.text ?? "").isEmpty)
                #expect(name.count <= 64 && name.allSatisfy { $0.isLetter || $0 == "_" })
                // Flat: small models get lost in nested schemas.
                for (k, v) in s?["properties"]?.object ?? [:] { #expect(v["properties"] == nil && v["description"] != nil, "\(name).\(k)") }
                for k in s?["required"]?.strings ?? [] { #expect(s?["properties"]?[k] != nil) }
            }
        }
        #expect(MCPServer.Choice("basic") == .basic && MCPServer.Choice("add_text,set") == .these(["add_text", "set"]) && MCPServer.Choice("nonsense") == nil && MCPServer.Choice("") == nil)
    }

    @Test func toolsWork() throws {
        let b = try Bench.colors(), t = Talk(b)
        _ = t.ask("initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "small-model", "title": "Small Model"]])
        let r = t.call("add_text", ["project": "trip", "text": "Rome", "at": 3])
        #expect(!r.bad && r.text.contains("Added c7"))
        #expect(try b.project.log.last?.who == "Small Model")
        // Commands that aren't in the list work all the same, also through a wrapper.
        #expect(!t.call("reverse", ["project": "trip", "clip": "c7"]).text.isEmpty)
        #expect(!t.call("command", ["op": "add_markers", "project": "trip", "at": 2]).bad)
        #expect(!t.call("batch", ["project": "trip", "ops": [["op": "add_solid"], ["op": "set", "clip": "$1.clip", "opacity": 50]]]).bad)
        // Arguments as text; mistakes come back as text the model can act on.
        #expect(!t.call("set", "{\"project\": \"trip\", \"clip\": \"c7\", \"opacity\": 50}").bad)
        let bad = t.call("set", ["project": "trip", "clip": "c7", "opasity": 50])
        #expect(bad.bad && bad.text.hasPrefix("Error: ") && bad.text.contains("opacity"))
        #expect(t.call("make_coffee", [:]).text.contains("no command “make_coffee”"))
        #expect(t.call("add_text", ["project": "trip", "text": "x", "glitter": 1]).text.contains("Note: "))
    }

    @Test func picturesAndNewsGoAlong() throws {
        let t = Talk(try Bench.colors())
        let r = t.call("render_frame", ["project": "trip", "at": 1])
        #expect(!r.bad && r.parts.count == 2 && r.parts[1]["type"] == "image" && r.parts[1]["mimeType"] == "image/jpeg")
        let d = try #require(Data(base64Encoded: r.parts[1]["data"]?.text ?? ""))
        #expect(d.starts(with: [0xFF, 0xD8]) && d.count < 1_000_000)
        let all = t.say((["jsonrpc": "2.0", "id": "a", "method": "tools/call", "params": ["name": "check", "arguments": ["project": "trip"], "_meta": ["progressToken": "tok"]]] as JSON).string())
        let news = all.dropLast()
        #expect(!news.isEmpty)
        for n in news { #expect(n["method"]?.text == "notifications/progress" && n["params"]?["progressToken"]?.text == "tok" && n["id"] == nil) }
        let steps = news.compactMap { $0["params"]?["progress"]?.double }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 })
        #expect(all.last?["id"] == "a")
    }

    @Test func badInputDoesNoHarm() throws {
        let t = Talk(try Bench.colors())
        #expect(t.say("{nonsense")[0]["error"]?["code"] == -32700)
        #expect(t.say("")  .isEmpty && t.say("   ").isEmpty)
        #expect(t.say("[]")[0]["error"]?["code"] == -32600)
        #expect(t.say("42")[0]["error"]?["code"] == -32600)
        #expect(t.say("{\"id\": 3}")[0]["error"]?["code"] == -32600)
        #expect(t.say("{\"jsonrpc\": \"2.0\", \"id\": 9, \"result\": {}}").isEmpty)
        #expect(t.ask("tools/call", ["arguments": [:]])["error"]?["code"] == -32602)
        #expect(t.ask("tools/call", ["name": "set", "arguments": [1, 2]])["error"]?["code"] == -32602)
        // What is nested without an end is answered under its own number, and the server goes on.
        for (n, id) in [(30, "\"deep\""), (70, "\"deeper\""), (5000, "12")] {
            let list = String(repeating: "[", count: n) + "\"c1\"" + String(repeating: "]", count: n)
            let r = t.say("{\"jsonrpc\": \"2.0\", \"id\": \(id), \"method\": \"tools/call\", \"params\": {\"name\": \"set\", \"arguments\": {\"clip\": \(list), \"set\": {\"opacity\": 50}}}}")
            let said = r.first?["error"]?["message"]?.text ?? r.first?["result"]?["content"]?.array?.first?["text"]?.text ?? ""
            #expect(r.count == 1 && r[0]["id"]?.string() == id && (said.contains("levels deep") || said.contains("24 deep")), "\(n): \(r)")
        }
        // The same for what breaks off, or has a word without quotes.
        for (line, id) in [(#"{"jsonrpc": "2.0", "params": {"id": 3, "a": "id"}, "id" : "b 7", "method": ping}"#, #""b 7""#), (#"{"id": 8, "method": "tools/call", "params": {"name": "set", "arg"#, "8"), (#"{"method": "ping", "params": {"id": 9}, "x": "id"#, "null"), (#"{"id": "#, "null"), (#"{"id": "half"#, "null"), (#"["id": 5]"#, "5")] {
            let r = t.say(line)
            #expect(r.count == 1 && r[0]["error"]?["code"] == -32700 && r[0]["id"]?.string() == id, "\(line): \(r)")
        }
        // Several in one line come back as one.
        let many = t.say("[{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"ping\"}, {\"jsonrpc\": \"2.0\", \"method\": \"notifications/x\"}, {\"jsonrpc\": \"2.0\", \"id\": 2, \"method\": \"tools/call\", \"params\": {\"name\": \"status\"}}]")
        #expect(many.count == 1 && many[0].array?.count == 2)
        #expect(t.ask("ping", id: "still here")["id"] == "still here")
    }

    /// Calls arrive while others are at work: each is answered once, and a call that was given up isn't.
    @Test func callsAreAnsweredInOrder() throws {
        let b = try Bench.colors(), t = Talk(b)
        // (Something that takes its time comes first.)
        let busy = DispatchSemaphore(value: 0)
        t.server.work.async { busy.wait() }
        t.server.take(Data("{\"jsonrpc\": \"2.0\", \"id\": 100, \"method\": \"tools/call\", \"params\": {\"name\": \"contact_sheet\", \"arguments\": {\"project\": \"trip\"}}}".utf8))
        for i in 0..<20 { t.server.take(Data("{\"jsonrpc\": \"2.0\", \"id\": \(i), \"method\": \"tools/call\", \"params\": {\"name\": \"add_markers\", \"arguments\": {\"project\": \"trip\", \"at\": \(i % 9)}}}".utf8)) }
        t.server.take(Data("{\"jsonrpc\": \"2.0\", \"method\": \"notifications/cancelled\", \"params\": {\"requestId\": 19}}".utf8))
        // Pings don't wait for the work.
        t.server.take(Data("{\"jsonrpc\": \"2.0\", \"id\": \"ping\", \"method\": \"ping\"}".utf8))
        busy.signal()
        t.server.drain()
        let ids: [String] = t.said.compactMap { $0["id"]?.string() }, calls: [String] = ids.filter { !$0.contains("ping") }, want: [String] = ["100"] + (0..<19).map { String($0) }
        #expect(calls == want)
        #expect(ids.first?.contains("ping") == true)
        #expect(try b.comp.markers.count == 19)
        // Given up too late, or never asked for: that id is free again.
        for id in ["3", "77"] { t.server.take(Data("{\"jsonrpc\": \"2.0\", \"method\": \"notifications/cancelled\", \"params\": {\"requestId\": \(id)}}".utf8)) }
        for id in [3, 77] { t.server.take(Data("{\"jsonrpc\": \"2.0\", \"id\": \(id), \"method\": \"tools/call\", \"params\": {\"name\": \"status\"}}".utf8)) }
        t.server.drain()
        #expect(t.said.suffix(2).compactMap { $0["id"]?.string() } == ["3", "77"])
    }
}
