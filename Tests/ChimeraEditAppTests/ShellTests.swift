import AppKit
@testable import ChimeraEditApp
import EditAgent
import EditCore
import Foundation
import SwiftUI
import Testing

/// What lies around the editor: finding things, projects made from files, exports.
@MainActor @Suite(.serialized)
struct ShellTests {
    private func found(_ q: String, _ names: [String]) -> [String] {
        let w = Matcher.words(q)
        return names.compactMap { n in Matcher.score(w, .init(n, "")).map { (n, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    @Test func thePaletteKnowsWhatIsMeant() {
        let names = ["Outline Stack", "Nest Clips", "Directional Blur", "Gaussian Blur", "Glow", "Go to End", "Reduce Noise", "Interference", "Rename…", "Split at Playhead", "Café Lights"]
        #expect(found("nest", names).first == "Nest Clips")
        #expect(found("gb", names).first == "Gaussian Blur")
        #expect(found("blur gau", names) == ["Gaussian Blur"])
        #expect(found("ren", names).first == "Rename…")
        #expect(found("BLUR", names).prefix(2).sorted() == ["Directional Blur", "Gaussian Blur"])
        #expect(found("cafe", names) == ["Café Lights"])
        #expect(found("zzz", names).isEmpty)
        // The letters that light up are counted in letters, whatever they take in bytes.
        #expect(Matcher.marks(Matcher.words("ren"), "Rename…") == [0, 1, 2])
        #expect(Matcher.marks(Matcher.words("lig"), "Café Lights") == [5, 6, 7])
    }

    @Test func thePaletteFindsWhatIsThere() async throws {
        _ = NSApplication.shared
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 1) { $0.name = "Lighthouse" }, .plain("b", 1, 2) { $0.name = "Harbor" }] }
        let p = m.palette, all = EffectRegistry.shared
        func titles(_ q: String) -> [String] { p.query = q; return p.hits.map(\.entry.title) }
        defer { all.retire("shellTest") }

        p.open()
        #expect(titles("lightho").first == "Lighthouse")
        #expect(titles("gaussian").first == "Gaussian Blur")
        p.run()
        #expect(await ModelBench.until { p.query == "gaussian" && m.panels.over == nil })
        // A clip that is chosen is selected, and the playhead goes there.
        _ = titles("harbor")
        p.run()
        #expect(await ModelBench.until { m.selection == ["b"] && abs(m.player.time - 1) < 0.001 })
        #expect(titles("0.5 s").first?.hasPrefix("Go to") ?? false)

        // Effects come and get other names while the app runs. (Two steps, because their number stays the same with the second.)
        for name in ["Zyxomatic", "Quuxerator"] {
            all.register([EffectDef("shellTest", name, .light, about: "For a test", params: [], shader: "// \(name)")])
            #expect(await ModelBench.until { p.open(); return titles(name) == [name] }, "\(name) should be found")
        }
        #expect(titles("zyxomatic").isEmpty)
    }

    /// People type the word they know from another program, or the one that comes to mind.
    @Test func thePaletteKnowsOtherPrograms() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 1), .plain("b", 1, 2)] }, app = AppDelegate(), before = NSApp.mainMenu, bar = MainMenu.build(m, app), p = m.palette
        NSApp.mainMenu = bar
        defer { NSApp.mainMenu = before }
        m.select("a")
        p.open()
        func found(_ q: String) -> [String] { p.query = q; return p.hits.map(\.entry.title) }
        // The library is read once, and not whenever the palette opens.
        let readings = p.readings
        p.open()
        #expect(readings > 0 && p.readings == readings)
        let meant = ["precompose": "Nest Clips", "compound clip": "Nest Clips", "razor": "Blade Tool", "graph editor": "Curve Editor", "roving keyframes": "Rove Across Time", "rove": "Rove Across Time", "render": "Export…", "preferences": "Settings…", "ripple delete": "Delete and Close Gap",
                     "paste attributes": "Paste Effects", "in point": "Range Start", "extract audio": "Detach Audio", "fullscreen": "Picture Only", "claude": "Connect an Agent…", "adjustment layer": "Adjustment Clip",
                     "null object": "Null", "circle": "Ellipse", "love": "Heart", "crossfade": "Cross Dissolve", "hand tool": "Pan Tool", "transparency": "Opacity", "time remapping": "Time Remap", "save": "Save",
                     "screenshot": "Save Picture…", "aspect ratio": "Project Format", "fps": "Project Format", "mp4": "Export…", "flip horizontal": "Flip Horizontally", "align": "Center in Frame", "volume": "Volume", "title": "Text",
                     "split layer": "Split at Playhead", "toggle hold keyframe": "Hold", "keyframe velocity": "Curve Editor", "time-reverse keyframes": "Reverse Keyframes", "auto-orient": "Turn Along Its Path"]
        for (typed, name) in meant { #expect(found(typed).first == name, "\(typed)") }
        // The usual thing first, however it is typed.
        let usual = ["blur": "Gaussian Blur", "color": "Color Adjust", "colour": "Color Adjust", "colou": "Color Adjust", "film": "Film Grain", "glitch": "Digital Glitch", "dissolve": "Cross Dissolve", "rain": "Rain", "edges": "Neon Edges",
                     "saturation": "Hue & Saturation", "black and white": "Black & White", "Add Glow": "Glow", "add a marker": "Add Marker", "apply the blur": "Gaussian Blur", "go to end": "Go to End", "turn off snapping": "Snapping"]
        for (typed, name) in usual { #expect(found(typed).first == name, "\(typed)") }
        #expect(found("grey").prefix(2).contains("Black & White") && found("blur").prefix(6).contains("Motion Blur"))
        #expect(found("transitions").count > 40 && found("subtitles").contains("Plain Subtitle"))
        // What all things of a kind are called leads to their place in the library, and to them.
        for t in PanelState.Library.allCases {
            m.panels.library = t == .media ? .looks : .media
            m.panels.showLibrary = false
            #expect(found(t.name).first == t.name && p.hits.first?.entry.keys == ["⌘", t.key])
            p.hits.first?.entry.run()
            #expect(m.panels.library == t && m.panels.showLibrary)
        }
        #expect(found("effect").prefix(20).contains("Glow") && found("background").prefix(3).contains("Gradient") && found("overlays").contains("Snow") && found("elements").contains("Star"))
        // The name of a submenu leads to what is in it.
        #expect(found("transform").prefix(3) == ["Fit to Frame", "Fill Frame", "Picture in Picture"])
        // With nothing selected a command says what it needs. Another one that is called alike doesn't take its place.
        m.clearSelection()
        p.open()
        for name in ["Add Keyframe", "Detach Audio", "Flip Horizontally"] { #expect(found(name).first == name && p.hits.first?.entry.needs != nil, "\(name)") }
        #expect(found("stagger").first == "Stagger 2 Frames")
        m.select("a")
        p.open()
        // It does nothing without a look, and those are there by their own names.
        #expect(!found("chimerafx").contains("ChimeraFX Look"))

        // The library offers a command where that is meant, and only there.
        let menus = p.menus()
        for (typed, title) in ["slow motion": "Speed 50 %", "slow mot": "Speed 50 %", "fast": "Speed 200 %", "reverse": "Reverse", "freeze": "Freeze Frame", "subtitles": "Captions from Speech…", "9:16": "Project Format", "crop": "Crop Tool", "motion tracking": "Follow Something in the Video…", "tracker": "Follow Something in the Video…", "mirror": "Flip Horizontally",
                               "optical flow": "Optical Flow", "frame blending": "Blend Frames", "pixel motion": "Optical Flow", "frame interpolation": "Optical Flow", "smooth slow motion": "Optical Flow",
                               "picture in picture": "Picture in Picture", "music": "Import Media…", "photos": "Import Media…", "export": "Export…"] {
            #expect(CommandList.called(typed, in: menus).entries.first?.title == title, "\(typed)")
        }
        for typed in ["glow", "vhs", "title", "overlay", "arrow", "stars", "news"] { #expect(CommandList.called(typed, in: menus).entries.isEmpty, "\(typed)") }
        // Where a card has the word in its name, a command has to be called just that: "blur" isn't Motion Blur, but "slow" is half the speed.
        #expect(CommandList.called("blur", in: menus, sure: 2).entries.isEmpty && CommandList.called("slow", in: menus, sure: 2).meant)
        let mirror = CommandList.called("mirror", in: menus, sure: 3)
        #expect(mirror.entries.map(\.title) == ["Flip Horizontally"] && !mirror.meant)

        // What isn't here gets an honest answer, and nothing else does.
        for q in ["voice over", "Voice-Over", "narration", "record my voice"] { #expect(CommandWords.missing(q)?.contains("recorded") == true, "\(q)") }
        // What was missing once leads to where it is now.
        for q in ["stabilize", "Stabilise", "video stabilization", "warp stabilizer", "shaky video", "smooth camera", "steady", "gyro"] { #expect(CommandWords.missing(q) == nil && EffectRegistry.shared.search(q).first?.id == "steady", "\(q)") }
        for (q, says) in ["camera tracking": "stands still", "pixel motion blur": "Real Motion Blur", "expressions": "⌥-click", "track matte": "Matte", "trim paths": "Trim and Dash", "3D layer": "3D"] { #expect(CommandWords.missing(q)?.contains(says) == true, "\(q)") }
        for q in ["", "voice", "vinyl record", "shake", "handheld", "improve", "camera", "matte", "tracking", "keyframes", "motion blur", "blend mode", "frame rate", "frame blending", "Optical Flow", "pixel motion"] { #expect(CommandWords.missing(q) == nil, "\(q)") }

        // In the list of other words stand only names that exist.
        func names(_ menu: NSMenu) -> [String] { menu.items.flatMap { i in [(i as? ActionItem)?.plain ?? i.title] + (i.submenu.map { [$0.title] + names($0) } ?? []) } }
        let there = Set(names(bar))
        for name in CommandWords.all.keys where !there.contains(name) { #expect(found(name).first == name) }
        // A command that two people have added at the same time stands in its menu once.
        func doubles(_ menu: NSMenu) -> [String] {
            let all = menu.items.compactMap { ($0 as? ActionItem)?.plain }
            return Dictionary(grouping: all) { $0 }.filter { $0.value.count > 1 }.map(\.key) + menu.items.flatMap { $0.submenu.map(doubles) ?? [] }
        }
        #expect(doubles(bar) == [])

        // Menus change the title of Undo; it is offered all the same.
        m.edit("Move Clips") { $0.mainComp.clips[0].name = "Moved" }
        for i in bar.items { i.submenu?.update() }
        p.open()
        #expect(p.hits.contains { $0.entry.title == "Undo Move Clips" })
        // Every project has a clip with this id: what was used in one isn't offered in the next.
        _ = found("b")
        p.run(p.hits.firstIndex { $0.entry.kind == "Clip" })
        p.open()
        #expect(p.hits.first?.entry.kind == "Clip")
        let other = try ModelBench.open { $0.id = "another"; $0.mainComp.clips = [.plain("b", 0, 1)] }
        other.palette.open()
        #expect(!other.palette.hits.contains { $0.entry.kind == "Clip" })
    }

    /// The sheet with all shortcuts answers “how do I …” and “what does this key do”.
    @Test func shortcutsAreFoundByWordsAndByKeys() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open { _ in }, app = AppDelegate(), before = NSApp.mainMenu
        NSApp.mainMenu = MainMenu.build(m, app)
        defer { NSApp.mainMenu = before }
        let all = ShortcutGroup.all()
        func found(_ q: String) -> [String] { ShortcutGroup.find(q, in: all).flatMap { $0.lines.map(\.words) } }
        // A key that is in a menu, too, does something else over a file in the library.
        #expect(all.first { $0.name == Shortcuts.overFiles }?.lines.contains { $0.keys == ["X"] } == true)
        #expect(found("redo") == ["Redo"] && found("cmd shift z") == ["Redo"] && found("Cmd+Z") == ["Undo"])
        let x = found("x")
        #expect(x.contains("Cut") && x.contains("Clear Range") && !x.contains("Export…"))
        #expect(found("backspace").first == "Delete")
        #expect(found(" ").count == found("").count && found("").count > 80 && found("zzz").isEmpty)
    }

    /// A key that is pressed goes to the item it belongs to, and the others don't work out whether they could be used.
    @Test func onlyTheItemThatIsMeantIsAsked() throws {
        _ = NSApplication.shared
        final class Asked { var names: [String] = [], done: [String] = [] }
        let asked = Asked(), bar = MenuBar(), top = NSMenuItem(), sub = NSMenu(title: "Clip"), keys: [(String, String, NSEvent.ModifierFlags)] = [
            ("Split", "b", .command), ("Blade", "b", []), ("Copy", "c", .command), ("Copy Look", "c", [.command, .option]), ("Left", "\u{F702}", .option), ("Closer", "[", .command), ("No Key", "", []),
        ]
        for (name, key, mods) in keys { sub.addItem(ActionItem(name, key, mods, if: { asked.names.append(name); return true }) { asked.done.append(name) }) }
        top.submenu = sub
        bar.addItem(top)
        func press(_ c: String, _ mods: NSEvent.ModifierFlags, code: UInt16) throws -> Bool {
            asked.names = []; asked.done = []
            return bar.performKeyEquivalent(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)))
        }
        #expect(try press("c", .command, code: 8) && asked.done == ["Copy"])
        #expect(!asked.names.contains("Split") && !asked.names.contains("Copy Look") && !asked.names.contains("No Key") && asked.names.contains("Closer"), "\(asked.names)")
        #expect(try press("c", [.command, .option], code: 8) && asked.done == ["Copy Look"])
        #expect(try press("[", .command, code: 33) && asked.done == ["Closer"])
        #expect(try !press("x", .command, code: 7) && asked.done.isEmpty)
        // When a menu opens, all are.
        asked.names = []
        sub.update()
        #expect(Set(asked.names) == Set(keys.map(\.0)))
    }

    /// What the menu under the right mouse button on the picture does is in the menu bar too, and works without the picture.
    @Test func clipsAreArrangedFromTheMenuBar() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 1), .plain("b", 0, 1, lane: 1) { $0.props["position"] = Prop(.point(Vec2(200, 100))) }, .plain("c", 2, 3, lane: 1)] }, bar = MainMenu.build(m, AppDelegate())
        func item(_ name: String) throws -> ActionItem { try #require(bar.items.compactMap(\.submenu).first { $0.title == "Clip" }?.items.first { $0.title == "Transform" }?.submenu?.items.first { $0.title == name } as? ActionItem) }
        func at(_ id: ID, _ prop: ID) -> Vec2? { m.comp.clip(id)?.props[prop]?.value.point }
        #expect(try !item("Flip Horizontally").ready)
        m.select("c")
        // It isn't on the picture now.
        #expect(try !item("Flip Horizontally").ready)
        m.select("b")
        #expect(try item("Flip Horizontally").ready)
        try item("Flip Horizontally").fire()
        #expect(at("b", "scale") == Vec2(-100, 100) && at("b", "position") == Vec2(200, 100))
        try item("Center Horizontally").fire()
        #expect(at("b", "position") == Vec2(0, 100))
        try item("Rotate 90° Right").fire()
        #expect(abs(m.comp.clip("b")?.props["rotation"]?.value.number ?? 0) == 90)
        #expect(m.done.map(\.name) == ["Flip Horizontally", "Center Horizontally", "Rotate"])
        try item("Reset Transform").fire()
        #expect(at("b", "scale") == nil && at("b", "position") == nil)
        for _ in 0..<4 { m.undo() }
        #expect(at("b", "position") == Vec2(200, 100) && at("b", "scale") == nil)
        m.edit("Lock") { $0.mainComp.clips[1].locked = true }
        #expect(try !item("Fit to Frame").ready)
    }

    /// Gaps, markers and the range, for all at once: from the menu bar, and with that from the palette.
    @Test func manyAtOnceFromTheMenuBar() throws {
        _ = NSApplication.shared
        let marks = [Marker(id: "m1", t: 1, name: "Here", kind: .marker), Marker(id: "m2", t: 2, name: "", kind: .beat), Marker(id: "m3", t: 3, name: "", kind: .beat)]
        let m = try ModelBench.open {
            $0.mainComp.magnetic = false
            $0.mainComp.clips = [.plain("a", 1, 2), .plain("b", 4, 5), .plain("c", 3, 4, lane: 1), .plain("d", 6, 7, lane: 1)]
            $0.mainComp.markers = marks
        }
        let bar = MainMenu.build(m, AppDelegate())
        func item(_ menu: String, _ name: String) throws -> ActionItem { try #require(bar.items.compactMap(\.submenu).first { $0.title == menu }?.items.first { $0.title == name } as? ActionItem) }
        func starts() -> [Double] { ["a", "b", "c", "d"].compactMap { m.comp.clip($0)?.start } }
        // Without a selection it is the main lane that gets rid of its gaps.
        try item("Clip", "Close Gaps").fire()
        #expect(starts() == [0, 1, 3, 6])
        #expect(try !item("Clip", "Close Gaps").ready)
        m.select("d")
        try item("Clip", "Close Gaps").fire()
        #expect(starts() == [0, 1, 0, 1] && m.done.count == 2)
        m.undo()
        #expect(starts() == [0, 1, 3, 6])
        m.clearSelection()
        // Without a selection it is the clip at the playhead.
        m.player.seek(0.5)
        try item("Mark", "Range Around Clips").fire()
        #expect(m.comp.rangeIn == 0 && m.comp.rangeOut == 1)
        m.undo()
        m.player.seek(1)
        try item("Edit", "Select Everything After Playhead").fire()
        #expect(m.selection == ["b", "c", "d"])
        try item("Mark", "Range Around Clips").fire()
        #expect(m.comp.rangeIn == 1 && m.comp.rangeOut == 7)
        try item("Mark", "Remove All Beats").fire()
        #expect(m.comp.markers.map(\.id) == ["m1"])
        #expect(try !item("Mark", "Remove All Beats").ready)
        try item("Mark", "Remove All Markers").fire()
        #expect(m.comp.markers.isEmpty)
        m.undo(); m.undo()
        #expect(m.comp.markers == marks)
    }

    /// A name that is still being typed counts when the project is closed. (It once came a moment later, when there was no project any more.)
    @Test func typedNamesAreKept() async throws {
        _ = NSApplication.shared
        let m = try ModelBench.open(), id = m.project!.id
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 260, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        // (Saving ends typing in every window, also when another test does it.)
        for _ in 0..<10 where !(w.firstResponder is NSTextView) {
            w.contentView = NSHostingView(rootView: NameLine("Test", Theme.font(13, 640)) { if let n = $0 { m.renameProject(n) } })
            w.contentView?.layoutSubtreeIfNeeded()
            await ModelBench.until(1) { w.firstResponder is NSTextView }
        }
        try #require(w.firstResponder as? NSTextView).insertText("Still Typing", replacementRange: NSRange(location: 0, length: 4))
        m.close()
        #expect(m.project == nil)
        #expect(try ModelBench.file(id).name == "Still Typing")
    }

    @Test func filesMakeAProjectThatFitsThem() {
        let photo = MediaItem(id: "a", name: "sunset.jpg", kind: .image, path: "/a", width: 4000, height: 3000)
        let video = MediaItem(id: "b", name: "summer_trip-01.MOV", kind: .video, path: "/b", duration: 7, width: 1081, height: 1920, fps: 23.976, hasAudio: true)
        let song = MediaItem(id: "c", name: "song.m4a", kind: .audio, path: "/c", duration: 90, hasAudio: true)
        func made(_ items: [MediaItem]) -> Project { StartState.project(with: items, lines: 1080, fps: 30, own: (1000, 1000), still: 4) }

        let p = made([photo, video, video, song]), c = p.mainComp
        #expect(p.name == "Summer trip 01" && c.width == 1080 && c.height == 1920 && abs(c.fps - 23.976) < 0.001)
        #expect(p.media.count == 3 && c.clips.count == 3)
        // (Four seconds, as whole frames of the video.)
        #expect(abs((c.clips.first { $0.kind == .image }?.duration ?? 0) - 4) < 0.02)
        #expect(c.clips.first { $0.kind == .video }?.start == c.clips.first { $0.kind == .image }?.end)
        #expect(c.clips.first { $0.kind == .audio }?.start == 0)

        let still = made([photo]).mainComp, sound = made([song]).mainComp
        #expect(still.width == 1920 && still.height == 1080 && still.fps == 30)
        #expect(sound.width == 1000 && sound.height == 1000)
    }

    @Test func words() {
        #expect("It can't, won't 'quote'".typeset == "It can’t, won’t 'quote'")
        #expect(Connect.quoted("/Applications/chimeraEDIT.app/x") == "/Applications/chimeraEDIT.app/x")
        #expect(Connect.quoted("/My Mac's Apps/x") == "'/My Mac'\\''s Apps/x'")
        let now = Date()
        #expect(Ago.text(now - 5, now: now) == "just now" && Ago.text(now - 7200, now: now) == "2 hours ago")
        #expect(lengthText(15.2) == "0:15" && lengthText(4000) == "1:06:40")
        #expect(StartState.title("") == "Untitled" && StartState.title("IMG_0042.HEIC") == "IMG 0042")
    }

    @Test func exportsGetNamesThatCanBeFound() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 1)] }
        let f = ExportForm(try #require(m.project), m.comp, m.exports), end = f.ending
        func file(_ n: String) -> String { f.name = n; return f.file.lastPathComponent }
        #expect(file(" a/b:c ") == "a-b-c\(end)" && file("Trip\(end.uppercased())") == "Trip\(end)")
        // The format decides about the ending; other dots are part of the name.
        #expect(file("Trip.mov") == "Trip\(end)" && file("Trip.webm") == "Trip\(end)" && file("Trip v1.2") == "Trip v1.2\(end)")
        // A dot in front would hide it, and names can't be endless.
        #expect(file("..trip") == "trip\(end)" && file(String(repeating: "ü", count: 300)).count > 60)
        try FileManager.default.createDirectory(at: f.folder, withIntermediateDirectories: true)
        try Data().write(to: f.file)
        for n in ["", "  ", "..."] { f.name = n; #expect(!f.canExport) }
    }

    /// A line of a ready-made title that nobody wrote is said before it gets into the finished video.
    @Test func sampleWordsAreSaid() throws {
        func left(_ m: AppModel, _ part: ClosedRange<Double>? = nil) -> [String] { ExportForm.samples(m.project!, m.comp, part)?.texts ?? [] }
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 12)] }
        #expect(left(m).isEmpty)
        m.addTitle(try #require(PresetRegistry.shared.title("cleanTitle")))
        #expect(left(m) == ["Made by Hand", "A short film about paper"])
        m.write("Our Trip", in: try #require(m.comp.clips.first { $0.prop("text").value.text == "Made by Hand" }).id)
        #expect(left(m) == ["A short film about paper"] && left(m, 10...12).isEmpty)
        let form = ExportForm(try #require(m.project), m.comp, m.exports), h = try #require(form.hints.first), place = try #require(h.clip)
        #expect(h.warns && h.text == "“A short film about paper” is still the sample text of a title.")
        // What doesn't show in the video needn't be said.
        let lane = try #require(m.comp.clip(place.id)).lane
        m.editComp("Hide") { $0.lanes[lane] = Lane(hidden: true) }
        #expect(left(m).isEmpty)
        m.undo()
        m.editComp("Solo") { c in if let i = c.index("a") { c.clips[i].solo = true } }
        #expect(left(m).isEmpty)
        m.undo()
        // The button beside it leads there.
        m.panels.showExport = true
        m.select(nil)
        m.show(place)
        #expect(!m.panels.showExport && m.selection.contains(place.id) && m.comp.clip(place.id)!.contains(m.player.time))
        // And its words can be written at once, in the inspector or on the picture.
        #expect(m.panels.writes || m.viewer.typing == place.id)
        // Of the designs whose words are cut into pieces nothing is said, nor of words that do as they are.
        var silent: [String] = []
        for t in PresetRegistry.shared.titles {
            let one = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 12)] }
            one.addTitle(t)
            if left(one).isEmpty { silent.append(t.name) }
        }
        #expect(silent == ["Word Slam", "Scale Rush", "Stacked Lines", "Follow Button", "Countdown", "Progress Bar"])
    }

    /// Whoever went into a nested clip to put its words right hears that only this clip would be exported.
    @Test func aNestedClipIsNotTheWholeVideo() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 12)] }
        func hints() -> [ExportForm.Hint] { ExportForm(m.project!, m.comp, m.exports).hints }
        m.select("a")
        m.nest()
        #expect(!hints().contains { $0.inside })
        m.enter(try #require(m.clip?.comp))
        #expect(hints().first?.inside == true && hints().first?.text.contains(m.comp.name) == true)
        m.leave(to: 0)
        #expect(!hints().contains { $0.inside })
    }

    /// Whatever watches a model doesn't keep it: hundreds of them, each with its graphics queues, would pile up in these tests.
    @Test func modelsAreLetGo() async throws {
        weak var kept: AppModel?
        try autoreleasepool {
            let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 2)] }
            m.select("a")
            m.editComp("Shorten") { $0.clips[0].duration = 1 }
            kept = m
        }
        #expect(await ModelBench.until(8) { kept == nil })
    }

    @Test func theHistoryLeadsBackAndForth() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 1)] }
        for (i, n) in ["Rename Clip", "Added Glow to “Lamp”. It is strongest at 0:13."].enumerated() { m.editComp(n) { $0.clips[0].name = "\(i)" } }
        m.travel(2)
        #expect(m.comp.clips[0].name == "A" && m.toast?.text == "Back to how it was opened")
        m.travel(-1)
        #expect(m.comp.clips[0].name == "0" && m.toast?.text == "Now at “Rename Clip”")
        m.travel(-1)
        #expect(m.comp.clips[0].name == "1" && m.toast?.text == "Now at: Added Glow to “Lamp”")
    }

    /// Chimera runs a copy of the Head, which an update of the app leaves as it is: one from before version 0.2 looks for chimeraVFX.
    @Test func anOlderHeadIsOffered() async throws {
        let m = try ModelBench.open(), chimera = ModelBench.home.appendingPathComponent("Chimera \(UUID().uuidString)"), old = chimera.appendingPathComponent("plugins/chimeravfx"), head = ChimeraHead(chimera: chimera)
        Saved.set("headOffered", nil)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try #"{"id": "chimeravfx", "name": "chimeraVFX", "version": "1.0.0"}"#.write(to: old.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
        // Not to a window that nobody sees, and once.
        m.seen = false
        m.tellWhatIsLeft(head, after: 0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(m.toast == nil && Saved.text("headOffered", "").isEmpty)
        m.seen = true
        m.tellWhatIsLeft(head, after: 0)
        #expect(await ModelBench.until { m.toast?.buttons.first?.title == "Update" })
        m.toast?.buttons.first?.run()
        #expect(head.state == .ready && m.toast?.bad == false && m.toast?.buttons.isEmpty == true)
        m.endToast()
        try FileManager.default.removeItem(at: head.folder.appendingPathComponent("run.py"))
        m.tellWhatIsLeft(head, after: 0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(head.state == .older && m.toast == nil)
        // Projects that came later than the new app are more important, and no other message is taken away.
        Saved.set("headOffered", nil)
        let others = chimera.appendingPathComponent("Projects", isDirectory: true)
        func late(_ n: String) throws { try FileManager.default.createDirectory(at: others, withIntermediateDirectories: true); try Data("{}".utf8).write(to: others.appendingPathComponent(n)) }
        try late("late.json")
        m.say("Something else")
        m.tellWhatIsLeft(head, projects: others, after: 0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(m.toast?.text == "Something else")
        m.endToast()
        m.tellWhatIsLeft(head, projects: others, after: 0)
        #expect(await ModelBench.until { m.toast?.text.contains("more projects in the folder “chimeraVFX”") == true && m.toast?.buttons.first?.title == "Show in Finder" })
        m.endToast()
        m.tellWhatIsLeft(head, projects: others, after: 0)
        #expect(await ModelBench.until { m.toast?.buttons.first?.title == "Update" })
        m.endToast()
        // Whoever left them there has read it. When there are others it is news.
        m.tellWhatIsLeft(head, projects: others, after: 0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(m.toast == nil)
        try late("later.json")
        m.tellWhatIsLeft(head, projects: others, after: 0)
        #expect(await ModelBench.until { m.toast?.text.contains("more projects") == true })
    }

    @Test func exportsOfAgentsShowInTheApp() async throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 1)] }
        let id = try #require(m.project?.id), e = CommandEngine(host: AppHost(m))
        m.exports.follow(e)
        let good = ModelBench.home.appendingPathComponent("agent.mp4"), bad = URL(fileURLWithPath: "/System/agent.mp4")
        let (a, b) = await Task.detached {
            func run(_ to: URL) -> CommandResult { e.run(["op": "export_video", "project": .string(id), "file": .string(to.path), "size": "320x180", "wait": 0], who: "Claude") }
            return (run(good), run(bad))
        }.value
        #expect(a.ok && b.ok)
        #expect(await ModelBench.until { m.exports.finished.count == 2 })
        #expect(m.exports.finished.allSatisfy { $0.who == "Claude" } && m.exports.running.isEmpty && m.exports.waiting.isEmpty && !m.exports.isBusy)
        #expect(m.exports.hasFailed && FileManager.default.fileExists(atPath: good.path))
        if case .done(let r) = m.exports.finished[0].state { #expect(abs(r.seconds - 1) < 0.01) } else { Issue.record("The first one should have worked.") }
        m.exports.clear()
        #expect(m.exports.jobs.isEmpty)
    }
}
