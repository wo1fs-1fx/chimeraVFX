#if DEBUG
import AppKit
import VFXCore
import VFXRender

/// Believes it has the focus, so clicks and keys work in a window that never really gets it.
final class DriverApplication: NSApplication {
    weak var stage: NSWindow?
    override var isActive: Bool { true }
    override var keyWindow: NSWindow? { stage?.attachedSheet ?? stage ?? super.keyWindow }
    override var mainWindow: NSWindow? { stage ?? super.mainWindow }
}

/// Works the app from a script, for checking the interface: the window stays out of sight and never takes the focus.
///
///     ChimeraVFXApp --drive script.json
///
/// The script is a list of steps, run one after another. Points are window coordinates from the top left.
///   {"size": [1512, 920]}                      the window's size
///   {"demo": "edit"}                           opens a made-up project in memory: "edit", "vertical", "empty", "big" (300 clips, 3000 keyframes)
///   {"open": "project-id"}                     opens a saved project
///   {"click": [x, y], "count": 2, "flags": ["shift"], "right": true, "who": true}   ("who" prints the views under the pointer)
///   {"drag": [[x, y], [x, y], …], "steps": 12, "flags": ["option"], "hold": true, "snap": "file.png"}   ("snap": a picture just before letting go)
///   {"move": [x, y]}   {"scroll": [x, y, dx, dy], "flags": ["command"]}   {"pinch": [x, y, 0.2]}
///   {"key": "b", "flags": []}                  also "left", "right", "up", "down", "space", "delete", "escape", "return", "tab", "f9"
///   {"type": "Hello"}                          types into the field with the focus
///   {"use": {"effect": "glow"}, "on": "clip"}  adds a library item: effect, transition, title, motion, media, element, generator; "at": seconds, "lane": 1
///   {"drop": {"effect": "glow"}, "path": [[x, y], [x, y]], "snap": "file.png", "cancel": true}   drags a library item (or {"files": ["/path"]}) over
///                                              the window and lets go at the last point; "snap" is taken just before
///   {"select": ["clip"]}   {"seek": 1.5}   {"panel": "effects"}   {"menu": "Edit/Undo"}
///   {"context": [x, y], "choose": "Speed/200 %"}   the menu under the right mouse button at a point: prints it, or runs one of its items (it never
///                                              shows: a real menu would wait for the person at the Mac)
///   {"wait": 0.5}   {"snap": "/path/file.png"}   {"state": "/path/file.json"}   (the state includes how playback went, "stallMs": the
///                                              longest the interface was stuck since the last "state", and "draws": what `Meter` measured since then)
/// The app quits after the last step.
@MainActor
enum Driver {
    private static var model: AppModel!
    private static var host: MainWindow!
    private static var window: NSWindow { host.window }

    static func start(_ path: String, _ m: AppModel, _ w: MainWindow) {
        model = m; host = w
        NSApp.setActivationPolicy(.accessory)
        guard let d = FileManager.default.contents(atPath: path), let steps = (try? JSON.parse(d))?.array else { print("driver: can't read \(path)"); exit(1) }
        w.window.pretends = true
        (NSApp as? DriverApplication)?.stage = w.window
        // AppKit knows better about the focus and would use up each click to "activate" the window: every view takes first clicks here.
        let first: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
        if let m = class_getInstanceMethod(NSView.self, #selector(NSView.acceptsFirstMouse(for:))) { method_setImplementation(m, imp_implementationWithBlock(first)) }
        w.window.setFrame(NSRect(x: -20000, y: -20000, width: 1512, height: 920), display: true)
        w.window.orderFrontRegardless()
        m.player.screen.setVisible(true)
        Task { @MainActor in
            await pause(0.4)
            pulse.start()
            for (i, s) in steps.enumerated() { await run(s, i) }
            exit(0)
        }
    }

    private static func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private static func flags(_ s: JSON) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        for n in s["flags"]?.strings ?? [] { f.insert(["shift": .shift, "command": .command, "option": .option, "control": .control][n] ?? []) }
        return f
    }
    private static func point(_ j: JSON?) -> NSPoint { let a = j?.array?.compactMap(\.double) ?? [0, 0]; return NSPoint(x: a[0], y: window.frame.height - a[1]) }

    private static func mouse(_ type: NSEvent.EventType, _ p: NSPoint, _ f: NSEvent.ModifierFlags = [], count: Int = 1) {
        if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
    }

    private static func run(_ s: JSON, _ index: Int) async {
        if let a = s["size"]?.array?.compactMap(\.double), a.count == 2 {
            window.setFrame(NSRect(x: -20000, y: -20000, width: a[0], height: a[1]), display: true)
            window.contentView?.layoutSubtreeIfNeeded()
            await pause(0.2)
        }
        if let n = s["demo"]?.text { model.open(Demo.project(n)); await pause(0.4) }
        if let id = s["open"]?.text { model.open(id); await pause(0.6) }
        if let ids = s["select"]?.strings { model.select(Set(ids), lead: ids.last) }
        if let t = s["seek"]?.double { model.player.seek(t); await pause(0.15) }
        if let p = s["panel"]?.text.flatMap(PanelState.Library.init(rawValue:)) { model.panels.library = p }
        if let u = s["use"]?.object?.first {
            let id = u.value.text ?? "", preset = s["preset"]?.text
            let item = library(u.key, id, preset)
            if let c = s["on"]?.text { model.use(item, at: .clip(c)) } else if let t = s["at"]?.double { model.use(item, at: .lane(s["lane"]?.int ?? 1, t, .free)) } else { model.use(item) }
            await pause(0.2)
        }
        if let m = s["menu"]?.text { menu(m); await pause(0.2) }
        if let d = s["drop"]?.object?.first, let path = s["path"]?.array?.map({ point($0) }), !path.isEmpty { await drop(d.key, d.value, path, s); return }
        if s["click"] != nil {
            let p = point(s["click"]), f = flags(s)
            let n = s["count"]?.int ?? 1, right = s["right"]?.bool ?? false
            if s["who"]?.bool ?? false { var v = hit(p); while let x = v { print("driver: under the pointer: \(type(of: x)) \(x.convert(x.bounds, to: nil))"); v = x.superview } }
            for i in 1...max(1, n) { mouse(right ? .rightMouseDown : .leftMouseDown, p, f, count: i); mouse(right ? .rightMouseUp : .leftMouseUp, p, f, count: i) }
            await pause(0.25)
        }
        if let path = s["drag"]?.array, path.count > 1 {
            let f = flags(s), steps = max(1, s["steps"]?.int ?? 12), pts = path.map { point($0) }
            mouse(.leftMouseDown, pts[0], f)
            await pause(0.05)
            for i in 1..<pts.count { for k in 1...steps {
                let u = CGFloat(k) / CGFloat(steps)
                mouse(.leftMouseDragged, NSPoint(x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * u, y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * u), f)
                await pause(0.012)
            } }
            if let file = s["snap"]?.text { await pause(0.25); snap(file) }
            if !(s["hold"]?.bool ?? false) { mouse(.leftMouseUp, pts[pts.count - 1], f) }
            await pause(0.2)
            return
        }
        if s["move"] != nil { mouse(.mouseMoved, point(s["move"])); await pause(0.15) }
        if let a = s["scroll"]?.array?.compactMap(\.double), a.count == 4, let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(a[3]), wheel2: Int32(a[2]), wheel3: 0) {
            c.flags = CGEventFlags(rawValue: UInt64(flags(s).rawValue))
            if let e = NSEvent(cgEvent: c) { hit(NSPoint(x: a[0], y: window.frame.height - a[1]))?.scrollWheel(with: e) }
            await pause(0.15)
        }
        if let a = s["pinch"]?.array?.compactMap(\.double), a.count == 3 {
            // Pinches can't be made up as events: one is borrowed from scrolling, with its own amount.
            let p = NSPoint(x: a[0], y: window.frame.height - a[1])
            for _ in 0..<8 { hit(p)?.magnify(with: FakePinch(p, a[2] / 8)); await pause(0.016) }
            await pause(0.15)
        }
        if s["context"] != nil { context(point(s["context"]), s["choose"]?.text, flags(s)); await pause(0.25) }
        if let k = s["key"]?.text { key(k, flags(s)); await pause(0.15) }
        if let t = s["type"]?.text {
            if let v = window.firstResponder as? NSTextView { v.insertText(t, replacementRange: v.selectedRange()) } else { for ch in t { key(String(ch), []) } }
            await pause(0.15)
        }
        if let w = s["wait"]?.double { await pause(w) }
        if let p = s["snap"]?.text { snap(p) }
        if let p = s["state"]?.text { state(p) }
    }

    private final class FakePinch: NSEvent {
        private let at: NSPoint, amount: CGFloat
        init(_ p: NSPoint, _ a: Double) { at = p; amount = a; super.init() }
        required init?(coder: NSCoder) { fatalError("made in code") }
        override var type: NSEvent.EventType { .magnify }
        override var locationInWindow: NSPoint { at }
        override var magnification: CGFloat { amount }
        override var modifierFlags: NSEvent.ModifierFlags { [] }
        override var phase: NSEvent.Phase { .changed }
    }

    private static func context(_ p: NSPoint, _ choice: String?, _ f: NSEvent.ModifierFlags) {
        guard let e = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        var v = hit(p), m: NSMenu?
        while m == nil, let x = v { m = x.menu(for: e); v = x.superview }
        guard let m else { print("driver: no menu here"); return }
        if let choice { choose(m, choice); return }
        func show(_ m: NSMenu, _ indent: String) {
            m.update()
            for i in m.items {
                print("driver: \(indent)\(i.isSeparatorItem ? "---" : i.title)\(i.state == .on ? " (on)" : "")\(i.isSeparatorItem || i.isEnabled || i.submenu != nil ? "" : " (off)")")
                if let s = i.submenu, s.items.count < 14 { show(s, indent + "    ") }
            }
        }
        show(m, "")
    }

    private static func library(_ kind: String, _ id: String, _ preset: String?) -> LibraryItem {
        switch kind {
        case "effect": return .effect(id, preset: preset)
        case "transition": return .transition(id, preset: preset)
        case "generator": return .generator(id, preset: preset)
        case "title": return .title(id)
        case "motion": return .motion(id)
        case "media": return .media(id)
        case "look": return .look(id)
        case "stack": return .stack(id)
        default: return .element(id)
        }
    }

    /// A drag from the library or the Finder, delivered the way AppKit does it.
    private static func drop(_ kind: String, _ value: JSON, _ path: [NSPoint], _ s: JSON) async {
        let b = NSPasteboard(name: .init("vfx.driver.drag"))
        b.clearContents()
        if kind == "files" { b.writeObjects((value.strings ?? []).map { NSURL(fileURLWithPath: $0) }) } else { b.writeObjects([Dragged.writer([library(kind, value.text ?? "", s["preset"]?.text)])]) }
        let info = FakeDrag(b, window)
        var over: NSView?, allowed: NSDragOperation = []
        func target(_ p: NSPoint) -> NSView? { var v = hit(p); while let x = v { if !Set(x.registeredDraggedTypes).isDisjoint(with: b.types ?? []) { return x }; v = x.superview }; return nil }
        var points = [path[0]]
        for i in path.indices.dropFirst() { for k in 1...10 { let u = CGFloat(k) / 10; points.append(NSPoint(x: path[i - 1].x + (path[i].x - path[i - 1].x) * u, y: path[i - 1].y + (path[i].y - path[i - 1].y) * u)) } }
        for p in points {
            info.draggingLocation = p
            let v = target(p)
            if v !== over { over?.draggingExited(info); over = v; allowed = v?.draggingEntered(info) ?? [] } else { allowed = v?.draggingUpdated(info) ?? [] }
            await pause(0.02)
        }
        if let f = s["snap"]?.text { await pause(0.25); snap(f) }
        if s["cancel"]?.bool ?? false || over == nil || allowed == [] { over?.draggingExited(info); print("driver: drop \(over == nil ? "has no target" : (allowed == [] ? "refused" : "cancelled"))") } else if over!.prepareForDragOperation(info), over!.performDragOperation(info) { over!.concludeDragOperation(info) } else { print("driver: drop failed") }
        await pause(0.35)
    }

    private final class FakeDrag: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        weak var draggingDestinationWindow: NSWindow?
        var draggingLocation = NSPoint.zero
        @MainActor init(_ b: NSPasteboard, _ w: NSWindow) { draggingPasteboard = b; draggingDestinationWindow = w; super.init() }
        var draggingSourceOperationMask: NSDragOperation { .every }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        func slideDraggedImage(to p: NSPoint) {}
        var draggingFormation = NSDraggingFormation.default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    /// Notices when the main thread is stuck.
    private final class Pulse: @unchecked Sendable {
        private let lock = NSLock()
        private var sent: Double?, worst = 0.0
        private var timer: DispatchSourceTimer?
        func start() {
            let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
            t.schedule(deadline: .now(), repeating: 0.004)
            t.setEventHandler { [self] in
                lock.lock(); let waiting = sent != nil; if !waiting { sent = CACurrentMediaTime() }; lock.unlock()
                if !waiting { DispatchQueue.main.async { [self] in lock.lock(); worst = max(worst, CACurrentMediaTime() - (sent ?? CACurrentMediaTime())); sent = nil; lock.unlock() } }
            }
            t.resume()
            timer = t
        }
        func take() -> Double { lock.lock(); defer { worst = 0; lock.unlock() }; return worst }
    }
    private static let pulse = Pulse()

    private static func hit(_ p: NSPoint) -> NSView? { window.contentView?.hitTest(window.contentView!.convert(p, from: nil)) }

    private static func key(_ name: String, _ f: NSEvent.ModifierFlags) {
        let special: [String: (String, UInt16)] = [
            "left": ("\u{F702}", 123), "right": ("\u{F703}", 124), "down": ("\u{F701}", 125), "up": ("\u{F700}", 126), "space": (" ", 49), "delete": ("\u{7F}", 51), "escape": ("\u{1B}", 53), "return": ("\r", 36),
            "tab": ("\t", 48), "home": ("\u{F729}", 115), "end": ("\u{F72B}", 119), "f9": ("\u{F70C}", 101),
        ]
        let (c, code) = special[name] ?? (name, 0xFFF)
        // While text is typed, editing keys go through the input system, which only works in the active app: they are given to the text directly.
        if let v = window.firstResponder as? NSTextView, f.intersection([.command, .control]).isEmpty {
            let editing: [String: Selector] = [
                "return": #selector(NSResponder.insertNewline(_:)), "tab": #selector(NSResponder.insertTab(_:)), "escape": #selector(NSResponder.cancelOperation(_:)), "delete": #selector(NSResponder.deleteBackward(_:)),
                "left": #selector(NSResponder.moveLeft(_:)), "right": #selector(NSResponder.moveRight(_:)), "up": #selector(NSResponder.moveUp(_:)), "down": #selector(NSResponder.moveDown(_:)),
                "home": #selector(NSResponder.moveToBeginningOfLine(_:)), "end": #selector(NSResponder.moveToEndOfLine(_:)), "space": #selector(NSResponder.insertText(_:)),
            ]
            if name == "space" { v.insertText(" ", replacementRange: v.selectedRange()); return }
            if let cmd = editing[name] { if !(v.delegate?.textView?(v, doCommandBy: cmd) ?? false) { v.doCommand(by: cmd) }; return }
            if name.count == 1 { v.insertText(f.contains(.shift) ? name.uppercased() : name, replacementRange: v.selectedRange()); return }
        }
        for t in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: f.contains(.shift) ? c.uppercased() : c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) else { continue }
            if t == .keyDown, !f.intersection([.command, .control]).isEmpty || code == 101, NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false { return }
            NSApp.postEvent(e, atStart: false)
        }
    }

    private static func menu(_ path: String) { if let m = NSApp.mainMenu { choose(m, path) } }

    private static func choose(_ top: NSMenu, _ path: String) {
        var m: NSMenu? = top
        let parts = path.split(separator: "/").map(String.init)
        for (i, p) in parts.enumerated() {
            m?.update()
            guard let item = m?.items.first(where: { $0.title == p || $0.submenu?.title == p || $0.title.hasPrefix(p) }) else { print("driver: no menu item \(p)"); return }
            if i == parts.count - 1 { if item.isEnabled, let a = item.action { NSApp.sendAction(a, to: item.target, from: item) } else { print("driver: \(path) is disabled") } } else { m = item.submenu }
        }
    }

    /// The window as it would look on the display.
    private static func snap(_ path: String) {
        window.displayIfNeeded()
        CATransaction.flush()
        let list = [window] + (window.attachedSheet.map { [$0] } ?? [])
        guard let i = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(list.last!.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { print("driver: no picture"); return }
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try RenderEngine.write(i, to: url); print("driver: \(path) \(i.width)×\(i.height)") } catch { print("driver: \(error)") }
    }

    private static func state(_ path: String) {
        var o: [String: JSON] = ["playhead": .number(model.player.time), "playing": .bool(model.player.playing), "selection": .array(model.selection.sorted().map { .string($0) }), "keys": .number(Double(model.keys.count))]
        o["undo"] = .array(model.done.map { .string($0.name) })
        o["tool"] = .string(model.timeline.tool.rawValue)
        o["zoom"] = .number(model.timeline.perSecond)
        o["left"] = .number(model.timeline.left)
        o["toast"] = model.toast.map { .string($0.text) } ?? .null
        o["problems"] = .object(model.problems.mapValues { .string($0) })
        o["stallMs"] = .number((pulse.take() * 10000).rounded() / 10)
        o["draws"] = .object(Meter.take().mapValues { d in .object(["count": .number(Double(d.count)), "averageMs": .number((d.average * 100).rounded() / 100), "worstMs": .number((d.worst * 100).rounded() / 100)]) })
        let s = model.player.screen.stats
        func ms(_ x: Double) -> JSON { .number((x * 10000).rounded() / 10) }
        var play: [String: JSON] = ["shown": .number(Double(s.shown)), "skipped": .number(Double(s.skipped)), "drawn": .number(Double(s.drawn))]
        play["averageMs"] = ms(s.average)
        play["worstMs"] = ms(s.worst)
        play["resolution"] = .number((model.player.screen.ease * 100).rounded() / 100)
        o["playback"] = .object(play)
        o["comp"] = JSON.from(model.comp)
        try? JSON.object(o).data(pretty: true).write(to: URL(fileURLWithPath: path))
    }
}

/// Made-up projects for trying the interface.
enum Demo {
    /// 300 clips on ten lanes with 3000 keyframes, to see whether everything stays quick.
    private static func big(_ from: Project) -> Project {
        var p = from, c = p.mainComp
        let kinds: [ClipKind] = [.solid, .text, .shape, .adjustment]
        for i in 0..<300 {
            let lane = i % 10, main = lane == 0
            let kind: ClipKind = main ? .solid : kinds[i % 4]
            let shift: Double = main ? 0 : Double(i % 7) * 0.2
            var x = Clip(id: "k\(i)", kind: kind, name: Theme.word(kind) + " \(i)", lane: lane, start: Double(i / 10) * 4 + shift, duration: main ? 4 : 2.6)
            var fades: [Keyframe] = [], moves: [Keyframe] = []
            for n in 0..<5 {
                let t = Double(n) * 0.5
                fades.append(Keyframe(t, .number(n % 2 == 0 ? 40 : 100), into: .bezier, out: .bezier))
                moves.append(Keyframe(t, .point(Vec2(Double(n * 120 - 240), Double((n * 73) % 200))), into: .bezier, out: .bezier))
            }
            if x.spec("opacity") != nil { x.props["opacity"] = Prop(.number(100), keys: fades) }
            if x.spec("position") != nil { x.props["position"] = Prop(.point(.zero), keys: moves) }
            c.clips.append(x)
        }
        p.mainComp = c
        return p
    }

    static func project(_ name: String) -> Project {
        var p = Project(id: "demo", name: "Harbor Nights", width: name == "vertical" ? 1080 : 1920, height: name == "vertical" ? 1920 : 1080, fps: 30)
        if name == "empty" { return p }
        if name == "big" { return big(p) }
        let folder = ProcessInfo.processInfo.environment["CHIMERAVFX_DEMO_MEDIA"] ?? ""
        for (i, f) in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().enumerated() where !f.hasPrefix(".") {
            if var m = try? MediaProbe.inspect(URL(fileURLWithPath: folder).appendingPathComponent(f)) { m.id = "m\(i)"; p.media.append(m) }
        }
        let videos = p.media.filter { $0.kind != .audio }, music = p.media.first { $0.kind == .audio }
        var t = 0.0
        var c = p.mainComp
        for i in 0..<5 {
            let long = [3.2, 2.4, 4.0, 2.0, 3.4][i]
            var k = Clip(id: "a\(i + 1)", kind: videos.isEmpty ? .solid : (videos[i % videos.count].kind == .video ? .video : .image), name: ["Ferry", "Lanterns", "Crane", "Rain", "Skyline"][i], start: t, duration: long)
            if videos.isEmpty { k.props["color"] = Prop(.color(RGBA(hex: [0x2B1F4B, 0x1F3A4B, 0x4B1F3A, 0x1F4B38, 0x4B3A1F][i]))) } else { k.media = videos[i % videos.count].id; k.fit = .fill; if videos[i % videos.count].kind == .video { k.sourceIn = Double(i) * 0.4 } }
            if i == 2 { k.props["scale"] = Prop(.point(Vec2(100, 100)), keys: [Keyframe(0.2, .point(Vec2(100, 100)), into: .bezier, out: .bezier), Keyframe(3.2, .point(Vec2(135, 135)), into: .bezier, out: .bezier)]) }
            if i == 1 || i == 3 { k.transitionIn = Transition(type: "crossfade", duration: 0.6) }
            if i == 3 { k.effects = [Effect(id: "e1", type: "glow"), Effect(id: "e2", type: "gaussianBlur", params: ["radius": Prop(.number(12), keys: [Keyframe(0, .number(24)), Keyframe(1, .number(0))])])] }
            c.clips.append(k)
            t += long
        }
        var title = Clip(id: "t1", kind: .text, name: "Harbor Nights", lane: 1, start: 0.8, duration: 3.4)
        title.props = ["text": Prop(.text("HARBOR NIGHTS")), "size": Prop(.number(150)), "weight": Prop(.number(850)), "tracking": Prop(.number(20))]
        title.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-300, 60)), into: .bezier, out: .bezier), Keyframe(0.8, .point(Vec2(0, 0)), into: .bezier, out: .bezier), Keyframe(2.6, .point(Vec2(40, -10)), into: .linear, out: .linear), Keyframe(3.3, .point(Vec2(420, -160)), into: .bezier, out: .bezier)])
        title.props["opacity"] = Prop(.number(100), keys: [Keyframe(0, .number(0)), Keyframe(0.5, .number(100)), Keyframe(3.0, .number(100)), Keyframe(3.4, .number(0))])
        c.clips.append(title)
        var badge = Clip(id: "s1", kind: .shape, name: "Badge", lane: 2, start: 2.0, duration: 4.0)
        badge.props = ["shape": Prop(.text("star")), "shapeSize": Prop(.point(Vec2(260, 260))), "position": Prop(.point(Vec2(620, -300))), "rotation": Prop(.number(0), keys: [Keyframe(0, .number(-40)), Keyframe(4, .number(60))])]
        c.clips.append(badge)
        c.clips.append(Clip(id: "f1", kind: .adjustment, name: "Grade", lane: 3, start: 0, duration: t))
        if let music {
            var a = Clip(id: "u1", kind: .audio, name: music.name, lane: -1, start: 0, duration: min(t, music.duration))
            a.media = music.id
            c.clips.append(a)
        }
        c.markers = (0..<16).map { Marker(id: "b\($0)", t: Double($0), kind: .beat) } + [Marker(id: "mk", t: 5.6, name: "Drop")]
        p.mainComp = c
        return p
    }
}
#endif
