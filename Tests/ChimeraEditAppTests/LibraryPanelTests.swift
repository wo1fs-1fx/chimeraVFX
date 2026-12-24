import AppKit
@testable import ChimeraEditApp
@testable import EditAgent
import EditCore
import EditRender
import Foundation
import SwiftUI
import Testing

/// The library: what lies on its shelves, what a search finds, and what stays selected.
@MainActor @Suite(.serialized)
struct LibraryPanelTests {
    private func library(_ tab: PanelState.Library = .effects, clips: [Clip] = []) async throws -> LibraryState {
        let m = try ModelBench.open { $0.mainComp.clips = clips }
        m.panels.library = tab
        let s = LibraryState(m)
        #expect(await ModelBench.until { s.tab == tab && !s.shelves.isEmpty })
        return s
    }

    @Test func everythingLiesOnOneShelf() {
        _ = ModelBench.home
        for tab in PanelState.Library.allCases {
            let keys = Catalog.shelves(tab).flatMap(\.cards).map(\.item.key)
            #expect(Set(keys).count == keys.count, "\(tab) shows something twice")
        }
        let shown = Set([PanelState.Library.media, .effects, .transitions].flatMap { Catalog.shelves($0).flatMap(\.cards).map(\.item.name) })
        for d in EffectRegistry.shared.all where d.id != ChimeraFX.effect { #expect(shown.contains(d.id), "\(d.id) is on no shelf") }
        #expect(Catalog.shelves(.transitions).first?.id == "basics" && !Catalog.shelves(.transitions).contains { $0.id == "more" }, "a transition has no place")
        let r = PresetRegistry.shared
        #expect(Catalog.shelves(.titles).flatMap(\.cards).count == r.titles.count)
        #expect(Catalog.shelves(.motion).flatMap(\.cards).count == r.motions.count)
        #expect(Catalog.shelves(.looks).flatMap(\.cards).count == LookStore.shared.all.count)
    }

    /// Nobody should have to guess the end of a setting's name: it has room beside its slider in a panel of the usual width.
    @Test func settingNamesFit() {
        let room = Columns(width: 313).label, font = Theme.font(11, 480)
        for d in EffectRegistry.shared.all { for p in d.params where !p.name.isEmpty {
            let w = (p.label as NSString).size(withAttributes: [.font: font]).width, free = p.small.map { Columns(width: 313).wide - $0 } ?? 0
            #expect(w <= room + free, "\(d.id).\(p.id) “\(p.name)” is \(Int((w - room - free).rounded(.up))) points too long")
        } }
    }

    /// Under the pointer a card plays, compares or turns a setting, whichever explains most. For people whose Mac dims flashing lights nothing flashes.
    @Test func cardsExplainThemselves() {
        _ = ModelBench.home
        func manner(_ id: String, calm: Bool = false) -> String {
            switch CardManner.of(.effect(id, preset: nil), calm: calm) { case .plays: "plays"; case .compares: "compares"; case .sweeps(let p): p.id; case .stands: "stands" }
        }
        #expect(["strobe", "strobeFrames", "flicker", "deflicker", "trails"].map { manner($0) } == Array(repeating: "plays", count: 5))
        #expect(["strobe", "strobeFrames", "flicker", "deflicker", "trails"].map { manner($0, calm: true) } == ["stands", "stands", "stands", "compares", "plays"])
        #expect(["sharpen", "smoothSkin", "reduceNoise", "matteCleanup", "greenScreen", "levels"].map { manner($0) } == Array(repeating: "compares", count: 6))
        #expect(manner("gaussianBlur") == "radius")
    }

    /// An effect that waits for beats says so as long as there are none, and knows the music they can be found in.
    @Test func effectsSayWhatTheyWaitFor() async throws {
        let s = try await library(), flash = LibraryItem.effect("beatFlash", preset: nil), mirrors = LibraryItem.effect("kaleidoscope", preset: nil)
        let dance = try #require(EffectRegistry.shared["kaleidoscope"]?.presets.first { ($0.values["beat"]?.number ?? 0) > 0 })
        #expect(s.lacks(flash) == [.beats] && s.lacks(mirrors).isEmpty && s.lacks(mirrors.with(preset: dance.id)) == [.beats, .sound])
        #expect(s.lacks(.generator("audioBars", preset: nil)) == [.sound] && s.lacks(.title("headline")).isEmpty && s.model.music == nil)
        s.model.edit("Add Music") { p in
            p.media = [MediaItem(id: "v", name: "Video", kind: .video, path: "/v.mp4", duration: 9, hasAudio: true), MediaItem(id: "s", name: "Song", kind: .audio, path: "/s.wav", duration: 9)]
            p.mainComp.clips = [Clip(id: "a", kind: .video, duration: 3), Clip(id: "b", kind: .audio, duration: 3)]
            p.mainComp.clips[0].media = "v"
            p.mainComp.clips[1].media = "s"
        }
        #expect(s.model.music == "s" && s.lacks(flash) == [.beats] && s.lacks(mirrors.with(preset: dance.id)).isEmpty)
        s.model.edit("Mute") { $0.mainComp.clips[1].muted = true }
        #expect(s.model.music == "v")
        s.model.edit("Add Beat") { $0.mainComp.markers = [Marker(id: "m", t: 1, name: "", kind: .beat)] }
        #expect(s.lacks(flash).isEmpty)
    }

    @Test func searchUnderstandsPeople() async throws {
        let s = try await library()
        for (words, tab, wanted) in [("soft glow", PanelState.Library.effects, "glow"), ("make it look like vhs", .effects, "vhs"), ("GAUSS", .effects, "gaussianBlur"), ("wipe", .transitions, "wipe"), ("bounce", .motion, "bounceDrop")] {
            s.model.panels.library = tab
            s.query = words
            #expect(await ModelBench.until { s.tab == tab && s.searching && s.shelves.first?.cards.contains { $0.item.name == wanted } ?? false }, "“\(words)” doesn't find \(wanted)")
        }
        // What other tabs have is offered.
        #expect(s.hits.filter { $0.value > 0 }.count > 1)
        s.query = "qqqq"
        #expect(await ModelBench.until { s.searching && s.shelves.isEmpty })
    }

    /// A search goes on in a tab where it finds something. One that would be empty shows all it has instead.
    @Test func otherTabsAreNeverEmpty() async throws {
        let s = try await library()
        s.query = "vhs"
        #expect(await ModelBench.until { s.searching && s.hits[.transitions] ?? 0 > 0 && s.hits[.looks] ?? 0 == 0 })
        s.model.browse(.transitions)
        #expect(await ModelBench.until { s.tab == .transitions && s.searching && !s.shelves.isEmpty } && s.query == "vhs")
        s.model.browse(.looks)
        #expect(await ModelBench.until { s.tab == .looks && !s.searching && !s.shelves.isEmpty } && s.query.isEmpty)
        // From the menu of an effect to its card.
        s.query = "blur"
        s.model.browse(to: .effect("vhs", preset: nil), in: .effects)
        #expect(await ModelBench.until { !s.searching && s.picked.count == 1 && s.lead?.item.key == "effect:vhs" && !s.picked[0].hasPrefix("recent") })
    }

    /// Nobody has to know in which tab something is: what only the others have is shown as well, the tab with the best hit first.
    @Test func searchesShowWhatOtherTabsHave() async throws {
        let s = try await library(.media)
        s.query = "ken burns"
        #expect(await ModelBench.until { s.lead?.name == "Ken Burns" })
        #expect(s.shelves.first?.title == "Motion" && s.shelves.count > 1 && s.shelves.allSatisfy { !$0.cards.isEmpty })
        s.model.browse(.motion)
        #expect(await ModelBench.until { s.tab == .motion && s.shelves.first?.title == "Motion" && s.lead?.name == "Ken Burns" })
        s.query = "xyzzy"
        #expect(await ModelBench.until { s.shelves.isEmpty && s.picked.isEmpty })
        // Whoever goes to a tab sees first what that one has.
        s.query = "snow"
        #expect(await ModelBench.until { s.lead?.name == "Snow" })
        s.model.browse(.effects)
        #expect(await ModelBench.until { s.shelves.map(\.title).starts(with: ["Effects", "Media"]) })
    }

    /// Effects show on the selected clip wherever they are looked for: in a search that begins in the media tab, too.
    @Test func effectsShowOnTheClip() async throws {
        let s = try await library(.media, clips: [.plain("a", 0, 5, .text) { $0.props["text"] = Prop(.text("Hello")) }]), own = OwnPicture(s)
        s.model.select("a")
        s.query = "glow"
        #expect(await ModelBench.until { own.backdrop.picture != nil })
    }

    /// The command that a search offers goes when the words go, although its line is still there at that moment.
    @Test func commandsGoWithTheWords() async throws {
        let s = try await library(clips: [.plain("a", 0, 1)]), before = NSApp.mainMenu, app = AppDelegate(), bar = MainMenu.build(s.model, app)
        NSApp.mainMenu = bar
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 320, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = LibraryBox(s)
        defer { w.contentView = nil; NSApp.mainMenu = before }
        s.model.select("a")
        for words in ["slow", "split"] {
            s.query = words
            #expect(await ModelBench.until { !s.commands.isEmpty })
            w.contentView?.layoutSubtreeIfNeeded()
            s.query = ""
            #expect(await ModelBench.until { s.commands.isEmpty })
            w.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// What somebody types who has never seen the app, and what comes first then: a card, or a command where that is what they mean. Where there
    /// are several, it depends on the tab that is open.
    @Test func everydayWords() async throws {
        let s = try await library(clips: [.plain("a", 0, 1)]), m = s.model, before = NSApp.mainMenu, app = AppDelegate(), bar = MainMenu.build(m, app)
        NSApp.mainMenu = bar
        defer { NSApp.mainMenu = before }
        m.select("a")
        let words = """
            vhs: VHS Tape
            old tv: CRT Screen
            glitch: Digital Glitch, Glitch In, Glitch Title, Glitch Cut
            slow motion: Speed 50 %
            slow: Speed 50 %
            fast: Speed 200 %
            speed up: Speed 200 %
            timelapse: Speed 200 %
            reverse: Reverse
            freeze: Freeze Frame
            cut: Split at Playhead
            trim: Trim Start to Playhead
            crop: Crop Tool
            volume: Volume
            settings: Settings…
            preferences: Settings…
            help: Show Me Around
            tutorial: Show Me Around
            music: Import Media…
            photos: Import Media…
            fade music: End with the Picture
            subtitles: Captions from Speech…
            captions: Captions from Speech…
            text: Text, Text Tool
            title: Clean Title
            lower third: Clean Line
            credits: Rolling Credits
            typewriter: Typewriter
            countdown: Countdown
            vertical: Project Format
            tiktok: Project Format
            aspect ratio: Project Format
            split screen: Split Screen
            picture in picture: Picture in Picture
            export: Export…
            black and white: Black & White, Silver
            blur: Gaussian Blur, Blur In, Blur Dissolve
            blur face: Hide Faces
            censor: Censor
            zoom: Zoom In, Zoom Through, Zoom Blur
            zoom in: Zoom In
            fade in: Fade In
            shake: Shake, Camera Shake
            y2k: Early Digicam, Chrome Y2K
            trippy: Kaleidoscope
            oil painting: Oil Paint
            sketch: Pencil Sketch
            cartoon: Cartoon
            grain: Film Grain
            film look: Film Grain, Golden Reel, Film Roll
            vintage: Old Postcard, VHS Tape
            old movie: Old Film
            cinematic: Cinematic
            cut out: Cut Out Subject
            remove background: Cut Out Subject
            green screen: Green Screen
            neon: Neon Noir, Neon Alley, Neon Sign
            snow: Snow
            rain: Rain, After the Rain, Rain on Glass
            fire: Fire
            smoke: Studio Smoke
            confetti: Confetti
            sparkles: Bling Sparkles
            light leak: Light Leak, Light Leak Cut
            lens flare: Lens Flare
            glow: Glow, Sodium Glow
            shadow: Drop Shadow, Hard Shadow
            outline: Outline, Outline Stack
            border: Border
            mirror: Mirror
            pixelate: Pixelate
            polaroid: Instant Photo
            matrix: Code Rain, Random Bars
            hologram: Hologram
            night vision: Night Vision
            transition: Cross Dissolve
            crossfade: Cross Dissolve
            fade to black: Dip to Color
            arrow: Arrow
            background: Gradient, Blur Background
            echo: Echo
            robot voice: Robot
            noise: Reduce Noise
            brightness: Color Adjust, Luma Dissolve
            color grading: Color Wheels
            warm: Honey Hour
            """
        for tab in PanelState.Library.allCases {
            m.panels.library = tab
            s.query = ""
            s.follow()
            for line in words.split(separator: "\n") {
                let p = line.components(separatedBy: ": "), fine = p[1].components(separatedBy: ", ")
                s.query = p[0]
                s.follow()
                let first = s.lead?.name ?? s.commands.first?.title ?? "nothing"
                #expect(fine.contains(first), "“\(p[0])” in \(tab.name) brings \(first)")
            }
        }
    }

    /// The best hit is selected by itself. Back in the shelves everything is as before, or what was picked is shown where it belongs.
    @Test func selectionAfterASearch() async throws {
        let s = try await library()
        let first = try #require(s.shelves.first { $0.id == "color" }?.cards.first?.id)
        s.pick([first])
        s.query = "twirl"
        #expect(await ModelBench.until { s.picked == ["found/effect:twirl"] })
        s.query = ""
        #expect(await ModelBench.until { s.picked == [first] })
        s.query = "twirl"
        #expect(await ModelBench.until { s.picked == ["found/effect:twirl"] })
        s.pick(["found/effect:twirl"])
        s.query = ""
        #expect(await ModelBench.until { s.picked == ["distort/effect:twirl"] })
    }

    /// What an agent writes is there at once, changes when it is written again, and goes when it is deleted.
    @Test func ownEffects() async throws {
        let s = try await library(), e = CommandEngine(host: AppHost(s.model))
        func write(_ about: String) async {
            let c: JSON = ["op": "create_effect", "definition": ["id": "shelfTest", "name": "Shelf Test", "about": .string(about), "shader": "float4 effect(FX fx, P p) { return fx.src(fx.uv) * \(about.count % 2 == 0 ? "0.5" : "0.7"); }"]]
            let r = await Task.detached { e.run(c, who: "Test") }.value
            #expect(r.ok, "\(r.message)")
        }
        #expect(!s.shelves.contains { $0.id == "mine" })
        await write("One")
        #expect(await ModelBench.until { s.shelves.first?.id == "mine" })
        let card = try #require(s.card("mine/effect:shelfTest"))
        await write("Another")
        #expect(await ModelBench.until { s.card("mine/effect:shelfTest").map { $0.about == "Another" && $0.stamp != card.stamp } ?? false })
        s.query = "shelf test"
        #expect(await ModelBench.until { s.picked == ["found/effect:shelfTest"] })
        s.query = ""
        try CustomEffects.delete("shelfTest")
        #expect(await ModelBench.until { !s.searching && !s.shelves.contains { $0.id == "mine" } })
        // Clips that have it keep it for now, and its name is free again.
        #expect(EffectRegistry.shared["shelfTest"] != nil && !EffectRegistry.shared.all.contains { $0.id == "shelfTest" })
        await write("Again")
        #expect(await ModelBench.until { s.shelves.first?.id == "mine" })
        try CustomEffects.delete("shelfTest")
    }

    /// What was set is still set at the next start.
    /// The effects of a clip that people keep lie on a shelf of their own, can be used on other clips, and are there again after a restart.
    @Test func ownStacks() async throws {
        let s = try await library(), m = s.model
        m.edit("Add Shapes") { p in
            var a = Clip(id: "a", kind: .shape, duration: 3), b = a
            a.effects = [Effect(id: "e1", type: "glow", params: ["amount": Prop(.number(0), keys: [Keyframe(0, .number(40)), Keyframe(2, .number(80))])]), Effect(id: "e2", type: "vhs", enabled: false),
                         Effect(id: "e3", type: "vignette", params: ["amount": Prop(.number(70))])]
            a.effects[2].name = "Edges"
            b.id = "b"; b.lane = 1
            p.mainComp.clips = [a, b]
        }
        m.select("a")
        m.player.seek(1)
        try CustomStacks.save("Night / Day", m.still(try #require(m.stackable)))
        try CustomStacks.save("Another", [Effect(id: "e", type: "glow")])
        #expect(await ModelBench.until { s.shelves.first { $0.id == "mystacks" }?.cards.map(\.name) == ["Another", "Night / Day"] })
        let card = try #require(s.shelves.first { $0.id == "mystacks" }?.cards.last)
        #expect(card.about == "Glow · Vignette")
        m.select("b")
        #expect(m.stackable == nil)
        m.use(card.item)
        let got = try #require(m.comp.clip("b")).effects
        #expect(got.map(\.type) == ["glow", "vignette"] && got[0].params["amount"] == Prop(.number(60)) && got[1].params["amount"] == Prop(.number(70)))
        #expect(got.map(\.name) == [nil, "Edges"])
        // A favorite stays one under its new name, and no stack takes the place of another.
        s.favor(card.item)
        #expect(throws: CommandError.self) { try CustomStacks.rename("my.Night - Day", to: "Another") }
        s.rename(card, "Dusk")
        let dusk = LibraryItem.stack("my.Dusk")
        #expect(s.isFavorite(dusk) && !s.isFavorite(card.item))
        PresetRegistry.shared.keep(own: [])
        CustomStacks.load()
        #expect(CustomStacks.all.map(\.name) == ["Another", "Dusk"])
        s.favor(dusk)
        for x in CustomStacks.all { try CustomStacks.delete(x.id) }
        #expect(await ModelBench.until { !s.shelves.contains { $0.id == "mystacks" } })
    }

    /// Rows of categories stay as they are, whichever is chosen.
    @Test func chosenOnesAreNotWider() {
        for t in ["Paint & Sketch", "Dither, Print & Grunge", "Default"] {
            #expect(NSHostingView(rootView: Chip(t, on: true) {}).fittingSize == NSHostingView(rootView: Chip(t) {}).fittingSize)
        }
    }

    @Test func remembers() async throws {
        let s = try await library(), glow = LibraryItem.effect("glow", preset: nil), vhs = LibraryItem.effect("vhs", preset: nil)
        s.favor(glow)
        s.note(vhs)
        s.own = false; s.trying = false; s.allChips = false; s.asList = true; s.backwards = true
        s.sort = .length; s.kind = .image
        s.model.panels.library = .effects
        let next = LibraryState(AppModel())
        #expect(await ModelBench.until { next.shelves.prefix(2).map(\.id) == ["favorites", "recent"] })
        #expect(next.shelves.first?.cards.map(\.item) == [glow] && next.shelves.dropFirst().first?.cards.map(\.item) == [vhs])
        #expect(!next.own && !next.trying && !next.allChips && next.asList && next.backwards && next.sort == .length && next.kind == .image)
        // As it was, for the other tests.
        s.favor(glow)
        Saved.set("recents", nil)
        s.own = true; s.trying = true; s.allChips = true; s.asList = false; s.backwards = false
        s.sort = .added; s.kind = nil
    }

    // MARK: Files

    /// A project with two pictures in it, one of them used.
    private func files() async throws -> (LibraryState, [URL]) {
        let s = try await library(.media), folder = ModelBench.home.appendingPathComponent("Shoot \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = ["One", "Two"].map { folder.appendingPathComponent("\($0).png") }
        for u in urls { try ModelBench.png().write(to: u) }
        s.model.meanwhile { p in
            p.media = urls.enumerated().map { i, u in MediaItem(id: "m\(i + 1)", name: u.deletingPathExtension().lastPathComponent, kind: .image, path: u.path, width: 40, height: 30) }
            return ((), "Media")
        }
        #expect(await ModelBench.until { s.shelves.first?.cards.map(\.item) == [.media("m1"), .media("m2")] })
        return (s, urls)
    }

    /// E, Q, W and D: each is one step, and the clips lie where the key says.
    @Test func filesGoWhereTheKeysSay() async throws {
        let (s, _) = try await files(), m = s.model
        func put(_ how: Timeline.Placement, _ ids: [ID], at t: Double) {
            let before = m.revision
            m.player.seek(t)
            m.place(media: ids, how)
            #expect(m.revision == before + 1)
        }
        func main() -> [ID?] { m.comp.clips.filter { $0.lane == 0 }.sorted { $0.start < $1.start }.map(\.media) }
        put(.append, ["m1", "m2"], at: 0)
        let a = m.comp.clips.map { ($0.media, $0.lane, $0.start) }, long = m.comp.clips[0].duration
        #expect(a.map(\.0) == ["m1", "m2"] && a.allSatisfy { $0.1 == 0 } && a.map(\.2) == [0, long])
        put(.free, ["m2"], at: 1)
        #expect(m.comp.clips.contains { $0.media == "m2" && $0.lane > 0 && $0.start == 1 })
        m.undo()
        put(.insert, ["m2"], at: 1)
        #expect(main() == ["m1", "m2", "m1", "m2"] && abs(m.comp.duration - long * 3) < 1e-6)
        m.undo()
        put(.overwrite, ["m2"], at: 1)
        #expect(main().prefix(2) == ["m1", "m2"] && abs(m.comp.duration - long * 2) < 1e-6)
        m.undo()
        // While the pointer looks through the clips, they go where it is; the next one goes behind the first.
        m.player.seek(0)
        m.timeline.skim = 1
        m.place(media: ["m2"], .insert)
        m.place(media: ["m1"], .insert)
        #expect(main() == ["m1", "m2", "m1", "m1", "m2"] && m.clip?.start == 1 + long)
        m.undo(); m.undo()
        m.timeline.skim = 2
        m.use(.element("solid"))
        #expect(m.clip?.start == 2 && m.clip?.lane == 1)
        m.undo(); m.undo()
        #expect(m.comp.clips.isEmpty)
    }

    /// The chosen file goes to the timeline by its keys also when the focus is somewhere else. Without one they stay with the drawing tools.
    @Test func keysOfTheChosenFile() async throws {
        let (s, _) = try await files(), m = s.model, w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 330, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
        defer { w.contentView = nil; w.close() }
        w.isReleasedWhenClosed = false
        w.contentView = LibraryBox(s)
        w.contentView?.layoutSubtreeIfNeeded()
        #expect(await ModelBench.until { m.looked != nil })
        func press(_ k: String) throws -> Bool {
            let e = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: k, charactersIgnoringModifiers: k, isARepeat: false, keyCode: 0))
            return m.looked?(e) ?? false
        }
        #expect(try !press("q") && m.comp.clips.isEmpty)
        s.pick([try #require(s.shelves.first?.cards.first?.id)])
        let n = m.done.count
        for k in ["e", "q", "w", "d"] { #expect(try press(k), "\(k)") }
        #expect(m.done.count == n + 4 && m.comp.clips.contains { $0.lane > 0 })
        #expect(try !press("r") && m.done.count == n + 4)
        // With the pointer over the picture Q and W are its tools.
        m.viewer.isPointedAt = true
        #expect(try !press("q") && !press("w") && m.done.count == n + 4)
        #expect(try press("e") && m.done.count == n + 5)
        m.viewer.isPointedAt = false
        // Marking a part chooses its file: the pointer can go to the timeline before the key is pressed that puts it there.
        s.look("m2", 0)
        #expect(try press("i"))
        s.look("m2", nil)
        m.player.seek(1)
        #expect(try press("q") && m.clip?.media == "m2" && m.clip?.start == 1)
        // Files that came in together are selected together, but the pointer means one of them. Those that somebody chose stay together.
        let all = s.shelves[0].cards.filter(\.isFile).map(\.id)
        func added(_ k: String) throws -> Int { let n = m.comp.clips.count; _ = try press(k); return m.comp.clips.count - n }
        s.show(files: ["m1", "m2"])
        #expect(await ModelBench.until { s.picked.count == 2 })
        s.look("m1", 0)
        #expect(try s.together("m1") == 1 && added("e") == 1 && m.clip?.media == "m1")
        s.pick(all)
        #expect(try s.together("m1") == all.count && added("e") == all.count)
        #expect(try added("i") == 0 && s.picked.count == 1 && added("e") == 1)
    }

    /// Keys over a card that is only pointed at don't open the strip below, which would push the cards away from under the pointer. A click does.
    @Test func keysInPassing() async throws {
        let (s, _) = try await files(), ids = try #require(s.shelves.first).cards.prefix(2).map(\.id)
        s.pick([ids[0]], passing: true)
        #expect(s.lead?.id == ids[0] && s.passing == ids[0])
        s.pick([ids[1]], passing: true)
        #expect(s.lead?.id == ids[1] && s.passing == ids[1])
        s.pick([ids[1]])
        #expect(s.passing == nil)
        // It is open now, and goes on to the next.
        s.pick([ids[0]], passing: true)
        #expect(s.lead?.id == ids[0] && s.passing == nil)
    }

    /// One missing file is shown where it is now, and the other one in the same folder is found with it.
    @Test func filesThatMoved() async throws {
        let (s, urls) = try await files(), there = ModelBench.home.appendingPathComponent("Moved \(UUID().uuidString)", isDirectory: true)
        s.model.edit("Rename File") { $0.media[0].name = "Best Shot" }
        try FileManager.default.moveItem(at: urls[0].deletingLastPathComponent(), to: there)
        s.model.files.look(again: true)
        #expect(await ModelBench.until { s.missing == ["m1", "m2"] })
        s.model.relink("m1", to: there.appendingPathComponent("One.png"))
        #expect(await ModelBench.until { s.missing.isEmpty })
        let p = try #require(s.model.project)
        #expect(p.media.map(\.name) == ["Best Shot", "Two"] && p.media.map(\.id) == ["m1", "m2"] && p.media.allSatisfy { Places.file($0, project: p.id) != nil })
    }

    /// One in the project's own folder is called by its name when it is gone, not by how the project writes it down ("asset:").
    @Test func ownFilesHaveNames() async throws {
        let m = try ModelBench.open { p in
            p.media = [MediaItem(id: "m1", name: "Shot", kind: .image, path: "asset:Shot 2.png"), MediaItem(id: "m2", name: "Trip", kind: .image, path: "/Trip/One.png")]
            p.mainComp.clips = [.plain("a", 0, 3, .image) { $0.media = "m1" }]
        }
        m.files.look(again: true)
        #expect(await ModelBench.until { m.toast?.text == "“Shot 2.png” can’t be found." }, "\(m.toast?.text ?? "nothing")")
        #expect(m.project?.media.map(\.place) == ["Shot 2.png", "/Trip/One.png"])
    }

    /// A picture that was drawn again and one that was moved in the Finder are taken as they are now. That is no step for Undo, and Undo doesn't
    /// bring the old facts back.
    @Test func filesThatChangeMeanwhile() async throws {
        let (s, urls) = try await files(), m = s.model, there = urls[1].deletingLastPathComponent().appendingPathComponent("Elsewhere.png")
        try m.meanwhile { p in
            p.media = try urls.enumerated().map { i, u in var n = try MediaProbe.inspect(u); n.id = "m\(i + 1)"; n.notes = "mine"; return n }
            return ((), "Media")
        }
        m.edit("Rename File") { $0.media[0].name = "Best Shot" }
        #expect(await ModelBench.until { s.missing.isEmpty && m.files.marks.count == 2 })
        try ModelBench.png(80, 50).write(to: urls[0])
        try FileManager.default.moveItem(at: urls[1], to: there)
        m.files.look(again: true)
        #expect(await ModelBench.until { m.project?.media.first?.width == 80 && m.files.changes > 0 })
        #expect(m.project?.media.map(\.name) == ["Best Shot", "Two"] && m.project?.media.map(\.notes) == ["mine", "mine"])
        #expect(m.project?.media[1].path.hasSuffix("/Elsewhere.png") == true && s.missing.isEmpty)
        m.undo()
        #expect(m.project?.media[0].name == "One" && m.project?.media[0].width == 80 && m.project?.media[1].path.hasSuffix("/Elsewhere.png") == true)
        try FileManager.default.removeItem(at: urls[0])
        m.files.look(again: true)
        #expect(await ModelBench.until { s.missing == ["m1"] })
        try ModelBench.png(80, 50).write(to: urls[0])
        m.files.look(again: true)
        #expect(await ModelBench.until { s.missing.isEmpty })
    }

    /// Clips that use a file go with it, after a question.
    @Test func removingFiles() async throws {
        let (s, _) = try await files(), m = s.model
        m.place(media: ["m1"], .append)
        m.remove(files: ["m2"])
        #expect(m.panels.question == nil && m.project?.media.map(\.id) == ["m1"])
        m.remove(files: ["m1"])
        #expect(m.project?.media.count == 1 && m.comp.clips.count == 1)
        try #require(m.panels.question).action()
        #expect(m.project?.media.isEmpty == true && m.comp.clips.isEmpty)
        m.undo()
        #expect(m.project?.media.count == 1 && m.comp.clips.count == 1)
    }

    /// A whole folder comes in in the order Finder shows it, however long each file takes to look at, and as one step.
    @Test func wholeFolders() async throws {
        let s = try await library(.media), m = s.model, folder = ModelBench.home.appendingPathComponent("Trip \(UUID().uuidString)", isDirectory: true)
        let names = (1...12).map { "Shot \($0)" }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in names { try ModelBench.png().write(to: folder.appendingPathComponent("\(n).png")) }
        try "no picture".write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        m.bring([folder])
        #expect(m.importing == 1)
        #expect(await ModelBench.until { m.project?.media.count == 12 })
        #expect(m.project?.media.map(\.name) == names && m.importing == 0 && m.done.map(\.name) == ["Import 12 Files"])
        #expect(await ModelBench.until { s.pickedFiles.count == 12 })
        // Again: nothing new, and nothing to undo.
        m.bring([folder])
        #expect(await ModelBench.until { m.importing == 0 })
        #expect(m.project?.media.count == 12 && m.done.count == 1)
        let empty = folder.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        m.bring([empty])
        #expect(await ModelBench.until { m.toast != nil })
        #expect(m.toast?.text == "There are no videos, pictures or sounds in there." && m.importing == 0)
    }

    /// What macOS can't open is converted after a question, and then goes where it was dropped. Stopping leaves nothing behind.
    @Test(.enabled(if: MediaProbe.converter != nil, "needs ffmpeg")) func foreignFiles() async throws {
        let m = try ModelBench.open(), folder = ModelBench.home.appendingPathComponent("Foreign \(UUID().uuidString)", isDirectory: true), film = folder.appendingPathComponent("Talk.mkv")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = MediaProbe.converter
        p.arguments = ["-v", "error", "-nostdin", "-f", "lavfi", "-i", "testsrc=duration=2:size=64x48:rate=10", "-c:v", "mpeg4", film.path]
        try p.run()
        p.waitUntilExit()
        let id = try #require(m.project?.id), own = Places.assets(id)
        func left() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: own.path)) ?? []).sorted() }

        m.place(files: [film], at: .playhead)
        #expect(await ModelBench.until { m.panels.question != nil })
        #expect(m.panels.question?.title == "Convert “Talk.mkv”?" && m.done.isEmpty)
        m.panels.question?.action()
        m.conversions.first?.stop()
        #expect(await ModelBench.until { m.conversions.isEmpty })
        #expect(m.project?.media.isEmpty == true && left() == [])

        m.place(files: [film], at: .playhead)
        #expect(await ModelBench.until { m.panels.question?.title == "Convert “Talk.mkv”?" })
        m.panels.question?.action()
        #expect(await ModelBench.until { !m.comp.clips.isEmpty }, "\(m.toast?.text ?? "nothing said"), \(m.panels.question?.title ?? "nothing asked"), \(m.importing) being looked at, \(m.conversions.count) being converted")
        #expect(left() == ["Talk.mp4"])
        #expect(m.done.map(\.name) == ["Add Talk"] && m.conversions.isEmpty)
        #expect(m.project?.media.first?.path == "asset:Talk.mp4" && abs((m.comp.clips.first?.duration ?? 0) - 2) < 0.11)
    }

    /// What is wrong with a file is said without a line for the Terminal.
    @Test func plainReasons() throws {
        func why(_ name: String, _ first: [UInt8]) throws -> String {
            let u = ModelBench.home.appendingPathComponent(name)
            try Data(first + [UInt8](repeating: 0, count: 60)).write(to: u)
            do { _ = try MediaProbe.inspect(u); return "" } catch { return MediaWords.why(error, u) }
        }
        #expect(try why("Talk.mkv", [0x1A, 0x45, 0xDF, 0xA3]) == "“Talk.mkv” is an MKV (Matroska) file, which macOS can't open. Convert it to MP4 first, or install ffmpeg: then chimeraEDIT does it for you.")
        #expect(try why("Song.wma", [0x30, 0x26, 0xB2, 0x75]) == "“Song.wma” is a Windows Media file, which macOS can't open. Convert it to M4A first, or install ffmpeg: then chimeraEDIT does it for you.")
        #expect(MediaWords.why(CommandError("It is empty."), URL(fileURLWithPath: "/tmp/One.png")) == "One.png: It is empty.")
    }

    // MARK: Looks

    /// Look files that are dropped lie on a shelf of their own and are selected; what isn't a look is said in plain words.
    @Test func lookFiles() async throws {
        let s = try await library(), folder = ModelBench.home, good = folder.appendingPathComponent("Dusk.json"), bad = folder.appendingPathComponent("Broken.json")
        let json = try #require(LookStore.shared.all.first).json
        try json.write(to: good, atomically: true, encoding: .utf8)
        try "{ no".write(to: bad, atomically: true, encoding: .utf8)
        s.addLooks([good, bad])
        #expect(await ModelBench.until { s.model.toast?.text.contains("“Broken.json” could not be added") ?? false })
        #expect(await ModelBench.until { s.tab == .looks && s.lead != nil })
        let own = try #require(s.shelves.first { $0.symbol == "person.crop.circle" })
        #expect(own.cards.count == 1 && s.picked == [own.cards[0].id])
        s.rename(own.cards[0], "Late Dusk")
        #expect(await ModelBench.until { s.lead?.name == "Late Dusk" })
        guard case .look(let id)? = s.lead?.item, let l = LookStore.shared.find(id) else { Issue.record("no look is selected"); return }
        s.delete(l)
        try #require(s.model.panels.question).action()
        #expect(await ModelBench.until { !s.shelves.contains { $0.symbol == "person.crop.circle" } })
    }

    /// A look saved in the app is in a Studio that is open, too, so what the Studio saves next doesn't leave it out.
    @Test func oneListOfLooks() async throws {
        _ = ModelBench.home
        let c = try #require(CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        StudioWindow.open(picture: try #require(c.makeImage()), look: nil, name: "Clip") { _ in }
        defer { StudioWindow.close("Clip") }
        let page = try #require(StudioWindow.windows["Clip"]).web
        func shows(_ name: String?) async -> Bool {
            for _ in 0..<400 {
                let list = await withCheckedContinuation { c in page.evaluateJavaScript("ChimeraFXUI.presets.list().map(l => l.name)") { v, _ in c.resume(returning: v as? [String]) } }
                if let list, name.map(list.contains) ?? true { return true }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return false
        }
        #expect(await shows(nil))
        let look = try LookStore.shared.save(try #require(LookStore.shared.all.first).json, name: "From the App")
        #expect(await shows("From the App"))
        try LookStore.shared.delete(look.id)
    }

    /// The grid in a window that isn't on the screen.
    private func shown(_ s: LibraryState) -> (CardGrid, NSWindow) {
        let grid = CardGrid(s), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 330, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentView = grid
        grid.layoutSubtreeIfNeeded()
        grid.sheet.widthChanged()
        return (grid, w)
    }

    /// Select All means the files while the library has the keys, and among effects the clips.
    @Test func selectAll() async throws {
        let (s, _) = try await files(), (grid, w) = shown(s)
        defer { grid.sheet.close(); w.close() }
        #expect(grid.sheet.selectEverything() && s.pickedFiles == ["m1", "m2"])
        s.model.panels.library = .effects
        #expect(await ModelBench.until { s.tab == .effects && !grid.sheet.slots.contains(where: \.card.isFile) })
        #expect(!grid.sheet.selectEverything())
    }

    /// The whole panel, in a window out of sight.
    private func panel(_ s: LibraryState) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 330, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = LibraryBox(s)
        w.contentView?.layoutSubtreeIfNeeded()
        return w
    }
    private func find<T: NSView>(_ v: NSView?, _ kind: T.Type) -> T? { guard let v else { return nil }; return (v as? T) ?? v.subviews.lazy.compactMap { find($0, kind) }.first }

    /// All the categories take up a lot of a low panel: one row has to do while people scroll, and no card moves before their eyes.
    @Test func categoriesMakeRoom() async throws {
        let s = try await library(), w = panel(s)
        defer { w.contentView = nil; w.close() }
        #expect(await ModelBench.until { find(w.contentView, CardGrid.self)?.sheet.slots.isEmpty == false && s.chipRoom > 21 })
        let grid = try #require(find(w.contentView, CardGrid.self)), low = grid.frame.height
        func scroll(_ y: CGFloat) { grid.sheet.scroll(NSPoint(x: 0, y: y)); grid.sheet.scrolledByHand() }
        func place() -> CGFloat { grid.sheet.convert(grid.sheet.slots[8].frame, to: nil).minY }
        scroll(400)
        let before = place()
        #expect(await ModelBench.until { s.foldedChips && abs(grid.frame.height - low - s.chipRoom) < 1 })
        #expect(abs(place() - before) < 1)
        scroll(0)
        #expect(await ModelBench.until { !s.foldedChips && grid.frame.height == low })
    }

    /// Type, Return, ⌘Z: when something was used the keys leave the search field, which would undo letters.
    @Test func keysAfterASearch() async throws {
        let s = try await library(), w = panel(s)
        defer { w.contentView = nil; w.close() }
        #expect(await ModelBench.until { find(w.contentView, NSTextField.self) != nil && find(w.contentView, CardSheet.self) != nil })
        let field = try #require(find(w.contentView, NSTextField.self)), cards = try #require(find(w.contentView, CardSheet.self))
        s.model.edit("Add Shape") { $0.mainComp.clips = [Clip(id: "a", kind: .shape, duration: 3)] }
        s.model.select("a")
        w.makeFirstResponder(field)
        #expect(s.typing)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("glow", replacementRange: editor.selectedRange())
        #expect(w.firstResponder === editor && s.query == "glow")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(s.model.comp.clip("a")?.effects.map(\.type) == ["glow"])
        #expect(await ModelBench.until(5) { w.firstResponder === cards } && !s.typing)
    }

    /// VoiceOver finds titles and cards, those out of sight too, and can use them.
    @Test func cardsCanBeHeard() async throws {
        let s = try await library(), (grid, w) = shown(s)
        defer { grid.sheet.close(); w.close() }
        let parts = try #require(grid.sheet.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(parts.filter { $0.accessibilityRole() == .staticText }.map { $0.accessibilityLabel() } == s.shelves.map(\.title))
        let glow = try #require(parts.first { $0.accessibilityRole() == .button && $0.accessibilityLabel() == "Glow" })
        #expect(!glow.isAccessibilitySelected() && glow.accessibilityPerformPress() && glow.isAccessibilitySelected())
        #expect(s.lead?.item == .effect("glow", preset: nil))
        #expect(glow.accessibilityCustomActions()?.map(\.name) == ["Apply", "Add to Favorites"])
        // It scrolled into view, and what lies under a point is found.
        let r = glow.accessibilityFrame()
        #expect(w.frame.contains(r))
        #expect(grid.sheet.accessibilityHitTest(NSPoint(x: r.midX, y: r.midY)) as? NSAccessibilityElement === glow)
        #expect((grid.sheet.accessibilitySelectedChildren() as? [NSAccessibilityElement])?.map { $0.accessibilityLabel() } == ["Glow"])
    }
}
