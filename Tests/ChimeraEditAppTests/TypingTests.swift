import AppKit
@testable import ChimeraEditApp
import EditCore
import EditRender
import Testing

/// Writing on the picture, in a real viewer in a window that is never shown.
@MainActor @Suite(.serialized)
struct TypingTests {
    @MainActor private final class Desk {
        let m: AppModel, view: ViewerView
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 676, height: 392), styleMask: .borderless, backing: .buffered, defer: false)

        init(_ change: @escaping (inout Comp) -> Void) throws {
            _ = NSApplication.shared
            m = try ModelBench.open { change(&$0.mainComp) }
            view = ViewerView(m)
            view.frame = CGRect(x: 0, y: 0, width: 676, height: 392)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.layoutSubtreeIfNeeded()
        }
        var field: TypingField? { window.firstResponder as? TypingField }
        func type(_ s: String) { field?.insertText(s, replacementRange: NSRange(location: 0, length: field?.string.utf16.count ?? 0)) }
        func text(_ id: ID) -> Prop? { m.comp.clip(id)?.props["text"] }
        /// Where the cursor stands, in pixels of the frame from its middle.
        var cursor: Double {
            let r = window.convertFromScreen(view.typing.place(of: NSRange(location: 0, length: 0))), p = view.convert(r.origin, from: nil)
            return view.scene.map.stage(ViewPoint(p)).x
        }
    }

    /// A text that says one thing after the other: what is typed belongs to what shows, wherever between two keyframes the playhead is.
    @Test func whatShowsIsWritten() throws {
        let d = try Desk { c in c.clips = [.plain("t", 0, 6, .text) { $0.props["text"] = Prop(.text("one"), keys: [Keyframe(0, .text("one"), out: .hold), Keyframe(2, .text("two"), out: .hold), Keyframe(4, .text("three"), out: .hold)]) }] }
        d.m.player.seek(3)
        d.view.typing.write(in: "t", at: nil)
        #expect(d.field?.string == "two")
        d.type("second")
        d.view.typing.end()
        #expect(d.text("t")?.keys.map(\.t) == [0, 2, 4] && d.text("t")?.keys.map(\.v.text) == ["one", "second", "three"])
        d.m.undo()
        #expect(d.text("t")?.keys.map(\.v.text) == ["one", "two", "three"])
        // Before the first keyframe its text shows.
        d.m.editComp("Later") { c in c.clips[0].props["text"]?.keys[0].t = 1 }
        d.m.player.seek(0.5)
        d.view.typing.write(in: "t", at: nil)
        #expect(d.field?.string == "one")
        d.type("first")
        d.view.typing.end()
        #expect(d.text("t")?.keys.map(\.v.text) == ["first", "two", "three"])
    }

    /// Nobody can write what can't be seen: while a text is on its way in or out, or below the frame, the playhead goes to where it is there.
    @Test func whatIsWrittenShows() throws {
        for id in ["cleanTitle", "splitLine", "typewriterTitle", "rollingCredits"] {
            let t = PresetRegistry.shared.title(id)!, d = try Desk { c in c.clips = [.plain("a", 0, 30)] }
            d.m.player.seek(4)
            d.m.addTitle(t)
            let k = d.m.clips.first { $0.kind == .text }!
            for (at, stays) in [(k.start, false), (k.start + 0.1, false), (k.showing, true), (k.end - 0.1, false), (1, false)] {
                d.m.player.seek(at)
                d.view.typing.write(in: k.id, at: nil)
                #expect(abs(d.m.player.time - (stays ? at : k.showing)) < 0.04, "\(id) at \(at - k.start)")
                d.view.typing.end()
            }
        }
        // A text that does nothing shows from its first moment to its last.
        let d = try Desk { c in c.clips = [.plain("t", 1, 6, .text)] }
        for at in [1, 5.9] {
            d.m.player.seek(at)
            d.view.typing.write(in: "t", at: nil)
            #expect(abs(d.m.player.time - at) < 0.04)
            d.view.typing.end()
        }
    }

    /// Return is how many finish what they type. An empty last line isn't kept: it would push the others up, and a subtitle into its title.
    @Test func anEmptyLastLineIsNotKept() throws {
        let d = try Desk { c in c.clips = [.plain("t", 1, 8, .text) { $0.props["text"] = Prop(.text("Hello")) }] }
        d.m.player.seek(2)
        d.view.typing.write(in: "t", at: nil)
        d.type("Two\nlines\n")
        #expect(d.text("t")?.value.text == "Two\nlines\n")
        d.view.typing.end()
        #expect(d.text("t")?.value.text == "Two\nlines" && d.m.viewer.typing == nil)
        d.m.undo()
        #expect(d.text("t")?.value.text == "Hello")
        // Typed in the inspector, it doesn't even move the picture.
        var said: [String] = []
        let k = TextBox.Keeper(TextBox(text: "Summer", lines: true) { s, _ in said.append(s) }), v = NSTextView()
        k.begin()
        v.string = "Summer 2026\n"
        k.textDidChange(Notification(name: NSText.didChangeNotification, object: v))
        k.end()
        #expect(said == ["Summer 2026", "Summer 2026"])
    }

    /// A text without letters can't be found on the picture again, so it goes, and one undo brings it back with what it said.
    @Test func anEmptiedTextGoes() throws {
        func desk(lane: Int = 1, _ text: Prop = Prop(.text("Hello"))) throws -> Desk {
            try Desk { c in c.clips = [.plain("a", 0, 6), .plain("t", lane == 0 ? 6 : 1, 8, .text, lane: lane) { $0.props["text"] = text }] }
        }
        let d = try desk()
        d.m.player.seek(2)
        d.view.typing.write(in: "t", at: nil)
        d.type("")
        #expect(d.m.comp.clip("t") != nil)
        d.view.typing.end()
        #expect(d.m.comp.clip("t") == nil && d.m.viewer.typing == nil)
        d.m.undo()
        #expect(d.text("t")?.value.text == "Hello")
        // On the main lane everything after it would move up, and one that says something else later is still needed.
        let main = try desk(lane: 0)
        main.m.player.seek(7)
        main.view.typing.write(in: "t", at: nil)
        main.type("")
        main.view.typing.end()
        #expect(main.m.comp.clip("t") != nil)
        let later = try desk(Prop(.text("a"), keys: [Keyframe(0, .text("a"), out: .hold), Keyframe(3, .text("b"), out: .hold)]))
        later.m.player.seek(2)
        later.view.typing.write(in: "t", at: nil)
        later.type("")
        later.view.typing.end()
        #expect(later.text("t")?.keys.map(\.v.text) == ["", "b"])
    }

    /// A new text begins where somebody clicked, or ends there at the right, so that it stays in the frame; in the middle it grows to both sides.
    @Test(arguments: [(-700.0, -1.0), (0, 0), (700, 1)]) func aTextStaysWhereItWasClicked(_ x: Double, _ side: Double) throws {
        let d = try Desk { c in c.clips = [.plain("a", 0, 6)] }
        d.m.player.seek(1)
        d.view.typing.write(at: Vec2(x, 300))
        #expect(abs(d.cursor - x) < 12, "\(d.cursor)")
        for words in ["One line", "One line\nand a longer one below it"] {
            d.type(words)
            let k = try #require(d.m.clip), v = d.m.evaluator.values(k, at: 0), size = TextDrawing.size(v), at = v.point("position")
            #expect(abs(at.x + side * size.x / 2 - x) <= 1, "\(words): \(at)")
            // More lines go below the first one.
            if words.contains("\n") { #expect(at.y > 330) } else { #expect(abs(at.y - 300) <= 1) }
        }
        d.view.typing.end()
        // It still does when somebody goes on writing, also turned and scaled.
        let id = try #require(d.m.selection.first)
        d.m.editComp("Turn") { c in c.clips[1].props["rotation"] = Prop(30); c.clips[1].props["scale"] = Prop(.point(Vec2(50, 50))) }
        func edge() -> Vec2? { Rig(d.m.comp.clip(id)!, d.m.evaluator, time: 1)?.corners.map { side < 0 ? $0[0] : $0[1] } }
        let before = try #require(edge())
        d.view.typing.write(in: id, at: nil)
        d.type("Other")
        if side != 0 { let now = try #require(edge()); #expect((now - before).length < 1.5, "\(before) \(now)") }
        d.view.typing.end()
    }

    /// Without letters the cursor stands where the first one will.
    @Test(arguments: [("center", 0.0), ("left", -200), ("right", 200)]) func theCursorOfAnEmptyBox(_ align: String, _ x: Double) throws {
        let d = try Desk { c in c.clips = [.plain("t", 0, 6, .text) { $0.props["text"] = Prop(.text("")); $0.props["wrap"] = Prop(400); $0.props["align"] = Prop(.text(align)) }] }
        d.m.player.seek(1)
        d.view.typing.write(in: "t", at: nil)
        #expect(d.field != nil && abs(d.cursor - x) < 12, "\(d.cursor)")
    }
}
