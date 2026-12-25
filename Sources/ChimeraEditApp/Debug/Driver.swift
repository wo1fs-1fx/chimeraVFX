#if DEBUG
import AppKit
import EditAgent
import EditCore
import EditRender
import UniformTypeIdentifiers

/// Believes it has the focus, so clicks and keys work in a window that never really gets it.
final class DriverApplication: NSApplication {
    weak var stage: NSWindow?
    /// The window in front: a sheet, the settings, or the main one.
    var front: NSWindow? { stage?.attachedSheet ?? windows.first { $0 !== stage && $0 !== popup && $0.isVisible && $0.styleMask.contains(.closable) } ?? stage }
    override var isActive: Bool { true }
    /// The popover that is open: a window attached to the main one.
    var popup: NSWindow? { stage?.childWindows?.last { $0.isVisible && $0.canBecomeKey } }
    override var keyWindow: NSWindow? { stage?.attachedSheet ?? popup ?? front ?? super.keyWindow }
    override var mainWindow: NSWindow? { stage ?? super.mainWindow }
}

/// Works the app from a script, for checking the interface: the window stays out of sight and never takes the focus.
///
///     ChimeraEditApp --drive script.json
///
/// The script is a list of steps, run one after another. Points are window coordinates from the top left.
///   {"size": [1512, 920]}                      the window's size
///   {"demo": "edit"}                           opens a made-up project in memory: "edit", "vertical", "empty", "big" (300 clips, 3000 keyframes),
///                                              or one from a file: "/path/project.json"
///   {"open": "project-id"}                     opens a saved project
///   {"click": [x, y], "count": 2, "flags": ["shift"], "right": true, "who": true}   ("who" prints the views under the pointer)
///   {"drag": [[x, y], [x, y], …], "steps": 12, "flags": ["option"], "hold": true, "snap": "file.png", "escape": true}
///                                              ("snap": a picture just before letting go; "escape": gives up before the end, and goes on moving;
///                                              "hold": doesn't let go; "on": goes on with a drag that was held)
///   {"context": [x, y], "choose": "Rename"}    the right-click menu there, without opening it: prints it, and does one of its items ("Sort By/Name" in a submenu)
///   {"move": [x, y]}   {"scroll": [x, y, dx, dy], "flags": ["command"]}   {"pinch": [x, y, 0.2], "flags": ["option"]}
///   {"key": "b", "flags": []}                  also "left", "right", "up", "down", "space", "delete", "escape", "return", "tab", "f9"
///   {"type": "Hello"}                          types into the field with the focus
///   {"use": {"effect": "glow"}, "on": "clip"}  adds a library item: effect, transition, title, motion, media, element, generator; "at": seconds, "lane": 1
///   {"drop": {"effect": "glow"}, "path": [[x, y], [x, y]], "snap": "file.png", "cancel": true}   drags a library item (or {"files": ["/path"]}; {"promised": …} as Photos gives them) over
///                                              the window and lets go at the last point; "snap" is taken just before ("flags": as with "drag")
///   {"select": ["clip"]}   {"seek": 1.5}   {"panel": "effects"}   {"menu": "Edit/Undo"}
///   "in": "popup" (with click, drag, move, scroll)   the points are in the popover that is open. Keys and typing go to it by themselves.
///   "choose": "Reset" (with click)              what to choose in the menu that the click opens: "Item" or "Submenu/Item"
///   {"rest": 10}                               waits without the driver's own stopwatches and prints the processor time that the app took meanwhile
///   {"wait": 0.5}   {"snap": "/path/file.png"}   {"state": "/path/file.json"}   (the state includes how playback went, "stallMs": the
///                                              longest the interface was stuck since the last "state", and "workMs": the most processor time the
///                                              main thread used in one go (up to twice as much on a very busy Mac); "workOver8Ms": all times it was over
///                                              8 ms, one after the other; "workSumMs": all of its work since the last "state"; "instructions" and
///                                              "worstInstructions": the same work counted in millions of instructions, which is the same however busy the
///                                              Mac is: compare with these (about ten million are a millisecond); "draws": what `Meter` measured)
///   {"agent": "Claude Code", "op": "set", "message": "Moved the title", "ok": true, "change": "clip"}   as if an agent's command had come in; "change"
///                                              makes that clip a little darker, as an undo step of the agent
///   {"run": {"op": "add_text", "text": "Hi"}}  an agent's command, really run; prints the answer
///   {"words": "Hello there", "macOS": "ask"}   what speech recognition would write down, a word every 0.4 s, and what macOS says to it: "ask", "no",
///                                              "missing" (the language), or else it is allowed. The real one is never asked
///   {"front": true}                            as if the person came back from another program
///   {"seen": false}                            as if other windows covered this one, or the app were hidden; true: as if it showed again
///   {"studio": "document.title", "page": "file.png"}   runs a line of JavaScript in ChimeraFX Studio, if it is open, and prints what comes back;
///                                              "page": then a picture of the page, which "snap" can't take of a window out of sight
///   {"spoken": "/path/file.txt"}               writes what VoiceOver finds in the front window, a line for each thing: kind, name, value, what else
///                                              can be done with it, and where it is. What has no name shows as "?"
///                                              "press": "Ferry" then does what it does for someone who can't see it, with the first thing of that name
///                                              ("action": "Increment", "Decrement"; or one of its own actions by name)
///   {"close": true}                            closes the window in front (the settings)
///   {"agents": "on"}                           looks as if agents could connect (or says why not) without opening a port; "listen" really lets them in,
///                                              with port and token in agent.json in the test's own home
///   {"start": "rename", "project": "id"}       what the start screen's context menu does: rename, duplicate, trash
/// Points belong to the window in front: a sheet or the settings while one is open. The app quits after the last step.
@MainActor
enum Driver {
    private static var model: AppModel!
    private static var host: MainWindow!
    private static var window: NSWindow { host.window }
    /// The popover a step works in.
    private static weak var aim: NSWindow?
    private static var front: NSWindow { aim ?? (NSApp as? DriverApplication)?.front ?? window }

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
        DriverMenus.install()
        Task { @MainActor in
            await pause(0.4)
            pulse.start()
            Effort.watch()
            for (i, s) in steps.enumerated() { await run(s, i) }
            AppModel.clipboard.releaseGlobally()
            exit(0)
        }
    }

    /// Seconds since this program was started.
    private static var age: Double {
        var i = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&name, 4, &i, &size, nil, 0)
        let t = i.kp_proc.p_starttime
        return Date().timeIntervalSince1970 - Double(t.tv_sec) - Double(t.tv_usec) / 1e6
    }

    private static func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private static func flags(_ s: JSON) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        for n in s["flags"]?.strings ?? s["flags"]?.text.map({ [$0] }) ?? [] {
            guard let k = (["shift": .shift, "command": .command, "cmd": .command, "option": .option, "control": .control] as [String: NSEvent.ModifierFlags])[n] else { print("driver: no key called \(n)"); continue }
            f.insert(k)
        }
        return f
    }
    private static func point(_ j: JSON?) -> NSPoint { let a = j?.array?.compactMap(\.double) ?? [0, 0]; return NSPoint(x: a[0], y: front.frame.height - a[1]) }

    private static func mouse(_ type: NSEvent.EventType, _ p: NSPoint, _ f: NSEvent.ModifierFlags = [], count: Int = 1) {
        if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: front.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
    }

    /// Runs agents' commands.
    private static var engine: CommandEngine?
    /// The tracking areas the pointer is in. Entering one twice would leave SwiftUI with two views under the pointer.
    private static var inside: Set<Int> = []

    /// SwiftUI hears of the pointer through tracking areas, which only the real one sets off: their owners are told directly.
    private static func hover(_ p: NSPoint) {
        let now = ProcessInfo.processInfo.systemUptime, w = front
        guard let move = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: now, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
        var reached: Set<Int> = []
        func tell(_ v: NSView) {
            for a in v.trackingAreas where a.options.contains(.mouseMoved) {
                let here = (a.options.contains(.inVisibleRect) ? v.visibleRect.intersection(v.bounds) : a.rect).contains(v.convert(p, from: nil))
                // (The event names its area by address.)
                let id = Int(bitPattern: Unmanaged.passUnretained(a).toOpaque())
                guard let o = a.owner as? NSView, let e = NSEvent.enterExitEvent(with: here ? .mouseEntered : .mouseExited, location: p, modifierFlags: [], timestamp: now, windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: id, userData: nil) else { continue }
                if here { reached.insert(id); if !inside.contains(id) { o.mouseEntered(with: e) }; o.mouseMoved(with: move) } else { o.mouseExited(with: e) }
            }
            for s in v.subviews where !s.isHidden { tell(s) }
        }
        w.contentView.map(tell)
        for i in w.toolbar?.items ?? [] { i.view.map(tell) }
        inside = reached
    }

    private static func run(_ s: JSON, _ index: Int) async {
        let popup = (NSApp as? DriverApplication)?.popup
        aim = s["in"]?.text == "popup" || s["key"] != nil || s["type"] != nil ? popup : nil
        if s["in"]?.text == "popup", popup == nil { print("driver: step \(index): no popover is open") }
        DriverMenus.choice = s["choose"]?.text
        if let a = s["size"]?.array?.compactMap(\.double), a.count == 2 {
            window.setFrame(NSRect(x: -20000, y: -20000, width: a[0], height: a[1]), display: true)
            window.contentView?.layoutSubtreeIfNeeded()
            await pause(0.2)
        }
        if let n = s["demo"]?.text {
            // One that an earlier run left behind is written over.
            let p = Demo.project(n)
            _ = try? model.store.load(p.id)
            model.open(p)
            await pause(0.4)
        }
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
        if s["close"] != nil { front.close(); await pause(0.2) }
        if let a = s["agents"]?.text { if a == "listen" { model.agents.start(model) } else { model.agents.pretend(a == "on" ? nil : a) } }
        if let who = s["agent"]?.text { agent(who, s); await pause(0.2) }
        if let c = s["run"] {
            let e = engine ?? CommandEngine(host: AppHost(model))
            if engine == nil { engine = e; model.exports.follow(e) }
            let r = await Task.detached { e.run(c, who: "Test") }.value
            print("driver: \(r.ok ? "" : "failed: ")\(r.message)")
            await pause(0.2)
        }
        if let w = s["words"]?.text {
            model.helper.engine.pretend(w.split(separator: " ").enumerated().map { i, w in .init(start: 0.5 + Double(i) * 0.4, end: 0.86 + Double(i) * 0.4, text: String(w)) })
            CaptionsForm.pretended = ["ask": .notAsked, "no": .refused, "missing": .languageMissing("Speech recognition for German isn't on this Mac yet. Turn on Dictation in System Settings › Keyboard and add the language there; macOS then downloads it.")][s["macOS"]?.text ?? ""] ?? .ready
        }
        if s["front"] != nil { NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp); await pause(0.2) }
        if let v = s["seen"]?.bool { model.seen = v }
        if let what = s["start"]?.text, let id = s["project"]?.text {
            switch what {
            case "rename": model.start.picked = id; model.start.renaming = id
            case "duplicate": model.start.duplicate(id)
            default: model.start.askToTrash(id)
            }
            await pause(0.4)
        }
        if let d = s["drop"]?.object?.first, let path = s["path"]?.array?.map({ point($0) }), !path.isEmpty { await drop(d.key, d.value, path, s); return }
        if s["click"] != nil {
            let p = point(s["click"]), f = flags(s)
            let n = s["count"]?.int ?? 1, right = s["right"]?.bool ?? false
            if s["who"]?.bool ?? false { var v = front.contentView?.superview?.hitTest(p); while let x = v { print("driver: under the pointer: \(type(of: x)) \(x.convert(x.bounds, to: nil))"); v = x.superview } }
            for i in 1...max(1, n) {
                // (A hand needs a moment between two clicks, and SwiftUI loses those that come in the same instant.)
                if i > 1 { await pause(0.06) }
                mouse(right ? .rightMouseDown : .leftMouseDown, p, f, count: i); mouse(right ? .rightMouseUp : .leftMouseUp, p, f, count: i)
            }
            await pause(0.25)
        }
        if s["context"] != nil { context(point(s["context"]), flags(s), choose: s["choose"]?.text); await pause(0.25) }
        if let path = s["drag"]?.array, path.count > 1 {
            let f = flags(s), steps = max(1, s["steps"]?.int ?? 12), pts = path.map { point($0) }
            if !(s["on"]?.bool ?? false) { mouse(.leftMouseDown, pts[0], f) }
            await pause(0.05)
            for i in 1..<pts.count { for k in 1...steps {
                let u = CGFloat(k) / CGFloat(steps)
                mouse(.leftMouseDragged, NSPoint(x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * u, y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * u), f)
                await pause(0.012)
            } }
            if let file = s["snap"]?.text { await pause(0.25); snap(file) }
            if s["escape"]?.bool ?? false {
                key("escape", [])
                await pause(0.1)
                for i in 1...3 { mouse(.leftMouseDragged, NSPoint(x: pts[pts.count - 1].x + CGFloat(i), y: pts[pts.count - 1].y), f); await pause(0.012) }
            }
            if !(s["hold"]?.bool ?? false) { mouse(.leftMouseUp, pts[pts.count - 1], f) }
            await pause(0.2)
            return
        }
        if let js = s["studio"]?.text {
            // (WebKit's own way of waiting for the answer crashes when there is none.)
            if let w = StudioWindow.windows.values.first {
                let r = await withCheckedContinuation { c in w.web.evaluateJavaScript(js) { v, _ in c.resume(returning: v.map { "\($0)" } ?? "nothing") } }
                print("driver: studio: \(r)")
                if let path = s["page"]?.text {
                    await pause(0.6)
                    let i = await withCheckedContinuation { c in w.web.takeSnapshot(with: nil) { i, _ in c.resume(returning: i?.cgImage(forProposedRect: nil, context: nil, hints: nil)) } }
                    if let i { do { try RenderEngine.write(i, to: URL(fileURLWithPath: path)); print("driver: \(path) \(i.width)×\(i.height)") } catch { print("driver: \(error)") } } else { print("driver: no picture of the page") }
                }
            } else { print("driver: the studio isn't open") }
            await pause(0.3)
        }
        if s["move"] != nil { let p = point(s["move"]); mouse(.mouseMoved, p, flags(s)); hover(p); await pause(0.2) }
        if let a = s["scroll"]?.array?.compactMap(\.double), a.count == 4, let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(a[3]), wheel2: Int32(a[2]), wheel3: 0) {
            c.flags = CGEventFlags(rawValue: UInt64(flags(s).rawValue))
            // An event without a window counts its place from the screen's corner, and would otherwise have the one of the person's own pointer.
            c.location = CGPoint(x: a[0], y: (NSScreen.screens.first?.frame.height ?? 0) - front.frame.height + a[1])
            if let e = NSEvent(cgEvent: c), let v = hit(NSPoint(x: a[0], y: front.frame.height - a[1])) {
                let clip = v.enclosingScrollView?.contentView, before = clip?.bounds.origin
                v.scrollWheel(with: e)
                // The system's own scroll views take no notice of it while they are out of sight.
                if let clip, clip.bounds.origin == before, flags(s).isEmpty {
                    let to = clip.bounds.offsetBy(dx: -a[2], dy: clip.isFlipped ? -a[3] : a[3])
                    clip.scroll(to: clip.constrainBoundsRect(to).origin)
                    clip.enclosingScrollView?.reflectScrolledClipView(clip)
                }
            }
            await pause(0.15)
        }
        if let a = s["pinch"]?.array?.compactMap(\.double), a.count == 3 {
            let p = point(s["pinch"])
            for _ in 0..<8 { hit(p)?.magnify(with: Pinch(p, a[2] / 8, flags(s))); await pause(0.016) }
            await pause(0.15)
        }
        if let k = s["key"]?.text { key(k, flags(s)); await pause(0.15) }
        if let t = s["type"]?.text {
            if let v = front.firstResponder as? NSTextView { v.insertText(t, replacementRange: v.selectedRange()) } else { for ch in t { key(String(ch), []) } }
            await pause(0.15)
        }
        if let w = s["wait"]?.double { await pause(w) }
        if let r = s["rest"]?.double {
            pulse.stop()
            let before = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            await pause(r)
            print(String(format: "driver: %.1f ms of processor time in %.0f s of rest", Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - before) / 1e6, r))
            pulse.start()
        }
        if let p = s["snap"]?.text { snap(p) }
        // Writing it takes a while with a large project: that isn't the interface's fault.
        if let p = s["spoken"]?.text { spoken(p, press: s["press"]?.text, s["action"]?.text ?? "Press"); await pause(0.3) }
        if let p = s["state"]?.text { state(p); await pause(0.05); _ = pulse.take() }
    }

    private static func agent(_ who: String, _ s: JSON) {
        let op = s["op"]?.text ?? "set", text = s["message"]?.text ?? "Changed something"
        if let id = s["change"]?.text, var p = model.project {
            for i in p.comps.indices { if let k = p.comps[i].index(id) { p.comps[i].clips[k].props["opacity"] = Prop(.number(80)) } }
            p.note(who, text)
            model.received(from: who, text, p)
        }
        model.agents.add(who, op, CommandResult(ok: s["ok"]?.bool ?? true, text, project: model.project?.id))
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
        // Each test run has its own: with one name for all, runs at the same time would get each other's files.
        let b = NSPasteboard(name: .init("chimeraedit.driver.drag.\(getpid())"))
        defer { b.releaseGlobally() }
        b.clearContents()
        if kind == "promised" { b.declareTypes([Promised.types[0]], owner: nil) } else if kind == "files" { b.writeObjects((value.strings ?? []).map { NSURL(fileURLWithPath: $0) }) } else { b.writeObjects([Dragged.writer([library(kind, value.text ?? "", s["preset"]?.text)])]) }
        let info = FakeDrag(b, window)
        if kind == "promised" { info.gives = (value.strings ?? []).map(Giver.init) }
        LanesView.held = flags(s)
        defer { LanesView.held = nil }
        var over: NSView?, allowed: NSDragOperation = []
        let kinds = (b.types ?? []).compactMap { UTType($0.rawValue) }
        func takes(_ v: NSView) -> Bool { v.registeredDraggedTypes.contains { t in b.types?.contains(t) ?? false || UTType(t.rawValue).map { u in kinds.contains { $0.conforms(to: u) } } ?? false } }
        // SwiftUI takes drops with a view of its own that lies beside what is seen, so not only the one under the pointer counts.
        func under(_ v: NSView, _ p: NSPoint) -> NSView? {
            guard !v.isHidden, v.convert(v.bounds, to: nil).contains(p) else { return nil }
            return v.subviews.reversed().lazy.compactMap { under($0, p) }.first ?? (takes(v) ? v : nil)
        }
        func target(_ p: NSPoint) -> NSView? { var v = hit(p); while let x = v { if takes(x) { return x }; v = x.superview }; return window.contentView.flatMap { under($0, p) } }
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
        var gives: [Giver] = []
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
            var stop = ObjCBool(false)
            for (i, g) in gives.enumerated() { block(NSDraggingItem(pasteboardWriter: g), i, &stop) }
        }
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    /// Another program that hands over a file a second after it was let go. (The system's own ones do so only in a real drag.)
    private final class Giver: NSFilePromiseReceiver, NSPasteboardWriting {
        private var path = ""
        convenience init(_ p: String) { self.init(); path = p }
        override var fileTypes: [String] { [(UTType(filenameExtension: (path as NSString).pathExtension) ?? .data).identifier] }
        override func receivePromisedFiles(atDestination to: URL, options: [AnyHashable: Any] = [:], operationQueue q: OperationQueue, reader: @escaping (URL, Error?) -> Void) {
            let from = URL(fileURLWithPath: path), u = to.appendingPathComponent(from.lastPathComponent)
            q.addOperation { Thread.sleep(forTimeInterval: 1); do { try FileManager.default.copyItem(at: from, to: u); reader(u, nil) } catch { reader(u, error) } }
        }
        func writableTypes(for b: NSPasteboard) -> [NSPasteboard.PasteboardType] { [] }
        func pasteboardPropertyList(forType t: NSPasteboard.PasteboardType) -> Any? { nil }
    }

    /// Two fingers moving apart: AppKit has no way to make such an event.
    private final class Pinch: NSEvent {
        private let place: NSPoint, amount: CGFloat, keys: NSEvent.ModifierFlags
        init(_ p: NSPoint, _ a: Double, _ f: NSEvent.ModifierFlags) { place = p; amount = CGFloat(a); keys = f; super.init() }
        required init?(coder: NSCoder) { nil }
        override var type: NSEvent.EventType { .magnify }
        override var magnification: CGFloat { amount }
        override var locationInWindow: NSPoint { place }
        override var modifierFlags: NSEvent.ModifierFlags { keys }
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
        func stop() { timer?.cancel(); timer = nil; lock.lock(); sent = nil; lock.unlock() }
        /// (What waits right now counts from here on.)
        func take() -> Double { lock.lock(); defer { worst = 0; if sent != nil { sent = CACurrentMediaTime() }; lock.unlock() }; return worst }
    }
    private static let pulse = Pulse()

    /// The longest stretch of work on the main thread between two rests, in its own processor time and in instructions.
    @MainActor private enum Effort {
        private static var began: UInt64 = 0, most: UInt64 = 0
        /// Every stretch over 8 ms, in milliseconds.
        private static var long: [Double] = []
        private static var sum: UInt64 = 0
        private static var beganAt: UInt64 = 0, mostDone: UInt64 = 0, done: UInt64 = 0
        /// The system's own counter for a thread.
        private static let counter: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32)? =
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), "thread_selfcounts").map { unsafeBitCast($0, to: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32).self) }
        private static func instructions() -> UInt64 {
            var both: (UInt64, UInt64) = (0, 0)
            _ = withUnsafeMutableBytes(of: &both) { b in b.baseAddress.map { counter?(1, $0, b.count) ?? 0 } }
            return both.0
        }
        static func watch() {
            began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            beganAt = instructions()
            // First after waking up, and last before going to sleep, when everything has been laid out and drawn.
            for (when, order) in [(CFRunLoopActivity.afterWaiting, CFIndex.min), (.beforeWaiting, .max)] {
                let o = CFRunLoopObserverCreateWithHandler(nil, when.rawValue, true, order) { _, a in MainActor.assumeIsolated {
                    let now = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                    if a == .beforeWaiting {
                        let d = now - min(now, began)
                        most = max(most, d); sum += d
                        if d > 8_000_000 { long.append((Double(d) / 1e5).rounded() / 10) }
                        let n = instructions(), did = n - min(n, beganAt)
                        mostDone = max(mostDone, did); done += did
                    } else { began = now; beganAt = instructions() }
                } }
                CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
            }
        }
        static func takeLong() -> [Double] { defer { long = [] }; return long }
        /// All of it and the longest stretch, in millions of instructions.
        static var counted: (all: Double, most: Double) { (Double(done) / 1e6, Double(mostDone) / 1e6) }
        /// All of it together since the last time, in seconds.
        static func takeSum() -> Double { defer { sum = 0 }; return Double(sum) / 1e9 }
        static func take() -> Double {
            defer { most = 0; long = []; sum = 0; mostDone = 0; done = 0; began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID); beganAt = instructions() }
            return Double(most) / 1e9
        }
    }

    private static func hit(_ p: NSPoint) -> NSView? { front.contentView.flatMap { $0.hitTest($0.superview?.convert(p, from: nil) ?? p) } }

    private static func event(_ t: NSEvent.EventType, _ c: String, _ code: UInt16, _ f: NSEvent.ModifierFlags) -> NSEvent? {
        // Real ones of F9 or an arrow say that they are function keys. Without it menus take ⇧F9 for F9.
        let fn = c.unicodeScalars.first.map { (0xF700...0xF8FF).contains($0.value) } ?? false
        return NSEvent.keyEvent(with: t, location: .zero, modifierFlags: fn ? f.union(.function) : f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: front.windowNumber, context: nil, characters: f.contains(.shift) ? c.uppercased() : c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)
    }

    /// A key as the keyboard sends it. Menus tell only those apart for sure: a made-up ⌃S is ⌃⇧S to them, and a made-up ⌘⌫ nothing.
    private static func pressed(_ c: String, _ e: NSEvent) -> NSEvent? {
        guard let code = letters[c] ?? (e.keyCode < 0xFFF ? e.keyCode : nil), let k = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: code, keyDown: true) else { return nil }
        k.flags = CGEventFlags(rawValue: UInt64(e.modifierFlags.rawValue))
        let made = NSEvent(cgEvent: k)
        // (Which letter it is, such an event only finds out when it is asked; menus don't.)
        _ = made?.charactersIgnoringModifiers
        return made
    }
    /// Where the letters are on it.
    private static let letters: [String: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46]

    private static func key(_ name: String, _ f: NSEvent.ModifierFlags) {
        let special: [String: (String, UInt16)] = [
            "left": ("\u{F702}", 123), "right": ("\u{F703}", 124), "down": ("\u{F701}", 125), "up": ("\u{F700}", 126), "space": (" ", 49), "delete": ("\u{7F}", 51), "escape": ("\u{1B}", 53), "return": ("\r", 36),
            "tab": ("\t", 48), "home": ("\u{F729}", 115), "end": ("\u{F72B}", 119), "f9": ("\u{F70C}", 101),
        ]
        let (c, code) = special[name] ?? (name, 0xFFF)
        // What lies over the window and the start screen take their keys before text and menus do, as in the real app.
        if front === window, code != 0xFFF || f.contains(.command), let e = event(.keyDown, c, code, f), f.isEmpty && OverlayHost.handle(e, model) || model.start.handle(e) { return }
        // Escape stands for the Cancel button of a sheet and Return for its main one, whatever has the focus in it.
        if front !== window, code == 53 || code == 36, let e = event(.keyDown, c, code, f), front.performKeyEquivalent(with: e) { return }
        // While text is typed, editing keys go through the input system, which only works in the active app: they are given to the text directly.
        if let v = front.firstResponder as? NSTextView, f.intersection([.command, .control]).isEmpty {
            let editing: [String: Selector] = [
                "return": #selector(NSResponder.insertNewline(_:)), "tab": f.contains(.shift) ? #selector(NSResponder.insertBacktab(_:)) : #selector(NSResponder.insertTab(_:)), "escape": #selector(NSResponder.cancelOperation(_:)), "delete": #selector(NSResponder.deleteBackward(_:)),
                "left": #selector(NSResponder.moveLeft(_:)), "right": #selector(NSResponder.moveRight(_:)), "up": #selector(NSResponder.moveUp(_:)), "down": #selector(NSResponder.moveDown(_:)),
                "home": #selector(NSResponder.moveToBeginningOfLine(_:)), "end": #selector(NSResponder.moveToEndOfLine(_:)), "space": #selector(NSResponder.insertText(_:)),
            ]
            if name == "space" { v.insertText(" ", replacementRange: v.selectedRange()); return }
            if let cmd = editing[name] { if !(v.delegate?.textView?(v, doCommandBy: cmd) ?? false) { v.doCommand(by: cmd) }; return }
            if name.count == 1 { v.insertText(f.contains(.shift) ? name.uppercased() : name, replacementRange: v.selectedRange()); return }
        }
        // A letter by itself isn't given to AppKit: it asks the menus first, and to them a made-up F is the globe key and F, full screen, before the eyes of the person at the Mac.
        // The same are asked as in the app, in the same order, and of the menus only the app's own items.
        if f.isEmpty, letters[c] != nil, front === window, let e = event(.keyDown, c, code, f) {
            if !(OverlayHost.handle(e, model) || model.start.handle(e) || Shortcuts.handle(e, model) || front.performKeyEquivalent(with: e)) { _ = letter(c, in: NSApp.mainMenu) }
            return
        }
        for t in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = event(t, c, code, f) else { continue }
            // As in the real app: the single keys come first, then the views of the window, then the menus.
            if t == .keyDown, !f.isEmpty || code == 101, front === window && Shortcuts.handle(e, model) || front.performKeyEquivalent(with: e) || NSApp.mainMenu?.performKeyEquivalent(with: pressed(name, e) ?? e) ?? false { return }
            // (With ⌘ it ends here: a window asks the menus again, and to them this made-up ⇧⌘Z is ⌘Z.)
            if !f.contains(.command) { NSApp.postEvent(e, atStart: false) }
        }
    }

    /// Uses the menu item whose shortcut is a letter by itself, like M.
    private static func letter(_ c: String, in menu: NSMenu?) -> Bool {
        menu?.items.contains { i in
            if let m = i.submenu { return letter(c, in: m) }
            guard let a = i as? ActionItem, a.keyEquivalent == c, a.keyEquivalentModifierMask.isEmpty else { return false }
            if a.validateMenuItem(a) { a.fire() }
            return true
        } ?? false
    }

    private static func menu(_ path: String) { choose(path, in: NSApp.mainMenu) }

    private static func choose(_ path: String, in menu: NSMenu?) {
        var m = menu
        let parts = path.split(separator: "/").map(String.init)
        for (i, p) in parts.enumerated() {
            m?.update()
            guard let item = m?.items.first(where: { $0.title == p || $0.submenu?.title == p || $0.title.hasPrefix(p) }) else { print("driver: no menu item \(p)"); return }
            if i == parts.count - 1 { if item.hasSubmenu { print("driver: \(path) is a menu, not an item") } else if item.isEnabled, let a = item.action { NSApp.sendAction(a, to: item.target, from: item) } else { print("driver: \(path) is disabled") } } else { m = item.submenu }
        }
    }

    /// A right-click menu would open on the person's display, so it is only read here.
    private static func context(_ p: NSPoint, _ f: NSEvent.ModifierFlags, choose path: String?) {
        guard let e = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: front.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        var v = hit(p), menu: NSMenu?
        while let x = v, menu == nil { menu = x.menu(for: e); v = x.superview }
        guard let menu else { print("driver: no menu there"); return }
        func words(_ m: NSMenu) -> String {
            m.update()
            return m.items.filter { !$0.isHidden }.map { i in i.isSeparatorItem ? "|" : (i.state == .on ? "✓" : "") + i.title + (i.isEnabled ? "" : " (off)") + (i.submenu.map { " [" + words($0) + "]" } ?? "") }.joined(separator: ", ")
        }
        print("driver: menu: \(words(menu))")
        if let path { choose(path, in: menu) }
    }

    /// The window as it would look on the display.
    private static func snap(_ path: String) {
        front.displayIfNeeded()
        CATransaction.flush()
        // With a popover both show, as they lie over each other. A sheet covers the window and is pictured alone, and so are the settings.
        let top = (NSApp as? DriverApplication)?.front ?? window
        let list = top === window ? (window.childWindows ?? []).filter(\.isVisible).reversed() + [window] : [top]
        var ids: [UnsafeRawPointer?] = list.map { UnsafeRawPointer(bitPattern: $0.windowNumber) }
        // Found by its name: the compiler warns of the old way to do this, and the new one asks the person at the Mac for permission.
        typealias Shot = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        let shoot = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray").map { unsafeBitCast($0, to: Shot.self) }
        let how: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
        guard let a = CFArrayCreate(nil, &ids, ids.count, nil), let i = shoot?(.null, a, how.rawValue)?.takeRetainedValue() else { print("driver: no picture"); return }
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try RenderEngine.write(i, to: url); print("driver: \(path) \(i.width)×\(i.height)") } catch { print("driver: \(error)") }
    }

    /// Asked for the way VoiceOver does it: SwiftUI answers nobody else.
    private static func spoken(_ path: String, press wanted: String?, _ action: String) {
        /// The first one of the name that can do it, with what the system calls that. (Its own actions have long names, with theirs in the middle.)
        var found: (part: AXUIElement, does: String)?
        func does(_ e: AXUIElement) -> String? {
            var a: CFArray?
            return (AXUIElementCopyActionNames(e, &a) == .success ? a as? [String] : nil)?.first { $0 == "AX" + action || $0.contains("Name:\(action)\n") }
        }
        func get(_ e: AXUIElement, _ a: String) -> Any? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
        func words(_ e: AXUIElement, _ a: String) -> String? { get(e, a).flatMap { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue }.flatMap { $0.isEmpty ? nil : $0 } }
        func frame(_ e: AXUIElement) -> CGRect {
            var r = CGRect.zero, v: CFTypeRef?
            if AXUIElementCopyAttributeValue(e, "AXFrame" as CFString, &v) == .success, let v, CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(unsafeBitCast(v, to: AXValue.self), .cgRect, &r) }
            return r
        }
        let high = NSScreen.screens.first?.frame.height ?? 0, home = CGRect(x: front.frame.minX, y: high - front.frame.maxY, width: front.frame.width, height: front.frame.height)
        var out: [String] = []
        func walk(_ e: AXUIElement, _ deep: Int) {
            guard deep < 80, out.count < 4000 else { return }
            let role = words(e, "AXRole") ?? "?", f = frame(e), name = words(e, "AXDescription") ?? words(e, "AXTitle"), value = words(e, "AXValueDescription") ?? words(e, "AXValue") ?? words(e, "AXPlaceholderValue")
            if let wanted, name == wanted, found == nil, let d = does(e) { found = (e, d) }
            // The system's own parts know what they are; groups only matter when they have a name.
            if role == "AXScrollBar" || role == "AXSplitter" { return }
            if name != nil || value != nil || !["AXGroup", "AXWindow", "AXSheet", "AXScrollArea", "AXToolbar", "AXSplitGroup"].contains(role), words(e, "AXSubrole")?.hasSuffix("Button") != true {
                var l = String(repeating: "  ", count: min(deep, 20)) + role.dropFirst(2) + " " + (name ?? (value == nil ? "?" : ""))
                if let value { l += " = \(value)" }
                if get(e, "AXSelected") as? Bool == true { l += " (selected)" }
                if get(e, "AXEnabled") as? Bool == false { l += " (off)" }
                var a: CFArray?
                if AXUIElementCopyActionNames(e, &a) == .success, let a = a as? [String] { l += a.filter { $0.hasPrefix("AX") && $0 != "AXPress" && $0 != "AXShowMenu" && $0 != "AXScrollToVisible" }.map { " +" + $0.dropFirst(2) }.joined() }
                // (Something without a place says it is at infinity.)
                let place = [f.minX - home.minX, f.minY - home.minY, f.width, f.height].map { $0.isFinite ? "\(Int($0.clamped(-1e6, 1e6)))" : "nowhere" }
                out.append("\(l)  [\(place[0]), \(place[1]), \(place[2]) × \(place[3])]")
            }
            for c in get(e, "AXChildren") as? [AXUIElement] ?? [] { walk(c, deep + 1) }
        }
        let windows = get(AXUIElementCreateApplication(getpid()), "AXWindows") as? [AXUIElement] ?? []
        let all = windows + windows.flatMap { (get($0, "AXChildren") as? [AXUIElement] ?? []).filter { words($0, "AXRole") == "AXSheet" } }
        guard let w = all.last(where: { let f = frame($0); return abs(f.minX - home.minX) < 2 && abs(f.width - home.width) < 2 && abs(f.height - home.height) < 2 }) else { print("driver: VoiceOver doesn't find the window"); return }
        walk(w, 0)
        if let wanted { print("driver: \(action) \(wanted): \(found.map { AXUIElementPerformAction($0.part, $0.does as CFString) == .success ? "done" : "didn't work" } ?? "not possible")") }
        do { try out.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8); print("driver: \(path) \(out.count) things") } catch { print("driver: \(error)") }
    }

    private static func state(_ path: String) {
        var o: [String: JSON] = ["playhead": .number(model.player.time), "playing": .bool(model.player.playing), "selection": .array(model.selection.sorted().map { .string($0) }), "keys": .number(Double(model.keys.count))]
        // What the viewer shows when it isn't the project at the playhead.
        o["trying"] = .bool(model.player.trying)
        o["peeking"] = model.player.peeking.map { .number($0) } ?? .null
        o["undo"] = .array(model.done.map { .string($0.name) })
        o["tool"] = .string(model.timeline.tool.rawValue)
        o["zoom"] = .number(model.timeline.perSecond)
        o["top"] = .number(model.timeline.top)
        o["opened"] = .array(model.timeline.opened.sorted().map { .string($0) })
        o["transition"] = model.transition.map { .string($0.clip + ($0.atStart ? " in" : " out")) } ?? .null
        o["marker"] = model.marker.map { .string($0) } ?? .null
        o["left"] = .number(model.timeline.left)
        o["lead"] = model.lead.map { .string($0) } ?? .null
        let v = model.viewer
        o["viewer"] = .object(["tool": .string(v.tool.rawValue), "zoom": v.zoom.map { .number($0) } ?? .null, "pan": .array([.number(v.pan.x), .number(v.pan.y)]), "typing": v.typing.map { .string($0) } ?? .null, "picking": .bool(v.picking)])
        o["mask"] = model.mask.map { .string($0) } ?? .null
        o["effect"] = model.effect.map { .string($0) } ?? .null
        o["toast"] = model.toast.map { .string(([$0.text] + $0.buttons.map { "[\($0.title)]" }).joined(separator: " ")) } ?? .null
        o["over"] = model.panels.over.map { .string($0.rawValue) } ?? .null
        o["sheet"] = .bool(window.attachedSheet != nil)
        o["question"] = model.panels.question.map { .string($0.title) } ?? .null
        o["project"] = model.project.map { .string("\($0.id): \($0.name), \($0.mainComp.width) × \($0.mainComp.height), \($0.mainComp.rate.name) fps") } ?? .null
        o["projects"] = .array((model.start.all ?? []).map { .string("\($0.id): \($0.name)" + ($0.id == model.start.picked ? " (picked)" : "")) })
        o["exports"] = .array(model.exports.jobs.map { .string("\($0.url.path) \($0.state) \(Int($0.progress * 100)) %") })
        o["found"] = .array(model.panels.over == .palette ? model.palette.hits.prefix(12).enumerated().map { i, h in .string("\(i == model.palette.picked ? "> " : "")\(h.entry.title) | \(h.entry.detail) | \(h.entry.kind)") } : [])
        o["problems"] = .object(model.problems.mapValues { .string($0) })
        o["clipboard"] = AppModel.clipboard.string(forType: .string).map { .string($0) } ?? .null
        o["stallMs"] = .number((pulse.take() * 10000).rounded() / 10)
        o["draws"] = .object(Meter.take().mapValues { d in .object(["count": .number(Double(d.count)), "averageMs": .number((d.average * 100).rounded() / 100), "worstMs": .number((d.worst * 100).rounded() / 100)]) })
        let counted = Effort.counted
        o["instructions"] = .number((counted.all * 10).rounded() / 10)
        o["worstInstructions"] = .number((counted.most * 10).rounded() / 10)
        o["workSumMs"] = .number((Effort.takeSum() * 10000).rounded() / 10)
        o["workOver8Ms"] = .array(Effort.takeLong().map { .number($0) })
        o["workMs"] = .number((Effort.take() * 10000).rounded() / 10)
        let s = model.player.screen.stats
        func ms(_ x: Double) -> JSON { .number((x * 10000).rounded() / 10) }
        var play: [String: JSON] = ["shown": .number(Double(s.shown)), "skipped": .number(Double(s.skipped)), "drawn": .number(Double(s.drawn))]
        play["averageMs"] = ms(s.average)
        play["worstMs"] = ms(s.worst)
        play["resolution"] = .number((model.player.screen.ease * 100).rounded() / 100)
        play["lowestResolution"] = .number(s.lowest)
        play["everyNth"] = .number(Double(s.pace))
        // From pressing Play until there is another picture.
        play["firstMs"] = ms(s.first)
        o["playback"] = .object(play)
        // Still frames, from being asked for to being seen; and how long ago the app was started.
        let still = model.player.screen.takeStills()
        o["stills"] = .object(["shown": .number(Double(still.shown)), "averageMs": ms(still.seconds / Double(max(1, still.shown))), "worstMs": ms(still.worst)])
        o["sinceStartMs"] = ms(Driver.age)
        o["comp"] = JSON.from(model.comp)
        try? JSON.object(o).data(pretty: true).write(to: URL(fileURLWithPath: path))
        // Writing this down is no work of the interface.
        _ = (pulse.take(), Effort.take())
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
        if name.hasPrefix("inspector") { return inspector(name) }
        if name.hasPrefix("/") {
            do { return try JSONDecoder().decode(Project.self, from: Data(contentsOf: URL(fileURLWithPath: name))) } catch { print("driver: can't read \(name): \(error)") }
        }
        var p = Project(id: "demo", name: "Harbor Nights", width: name == "vertical" ? 1080 : 1920, height: name == "vertical" ? 1920 : 1080, fps: 30)
        if name == "empty" { return p }
        if name == "big" { return big(p) }
        let folder = Env["DEMO_MEDIA"] ?? ""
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
