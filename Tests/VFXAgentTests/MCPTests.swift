import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// The Model Context Protocol, message by message.
@Lane3 struct MCPTests {
    /// A server over a bench, with what it wrote.
    private final class Talk: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [JSON] = []
        private(set) var server: MCPServer!
        init(_ b: Bench, tools: MCPServer.Choice = .full, agent: String? = nil) {
            server = MCPServer(tools: tools, agent: agent, write: { [weak self] d in
                guard let self, d.last == 10, d.dropLast().firstIndex(of: 10) == nil, let j = try? JSON.parse(d) else { Issue.record("not one line of JSON"); return }
                lock.lock(); lines.append(j); lock.unlock()
            }, run: { b.engine.run($0, who: $1, progress: $2) })
        }
        var said: [JSON] { lock.lock(); defer { lock.unlock() }; return lines }
        /// What comes back for a line, once everything is done.
        func say(_ s: String) -> [JSON] {
            let n = said.count
            server.take(Data(s.utf8))
            server.drain()
            server.drain()
            return Array(said.dropFirst(n))
        }
        func ask(_ method: String, _ params: JSON = [:], id: JSON = 1) -> JSON { say((["jsonrpc": "2.0", "id": id, "method": .string(method), "params": params] as JSON).string()).last ?? .null }
        func call(_ tool: String, _ args: JSON) -> (text: String, bad: Bool, parts: [JSON]) {
            let r = ask("tools/call", ["name": .string(tool), "arguments": args])["result"], c = r?["content"]?.array ?? []
            return (c.first?["text"]?.text ?? "", r?["isError"]?.bool ?? true, c)
        }
    }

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
        for (choice, n) in [(MCPServer.Choice.basic, 14...18), (.full, 30...42), (.all, 60...100), (.these(["add_text", "set"]), 2...2)] {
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
    }
}
