import AppKit
@testable import ChimeraEditApp
import EditAgent
import EditCore
import EditRender
import Foundation
import Testing
import UniformTypeIdentifiers

/// Files, copy and paste.
@MainActor @Suite(.serialized)
struct AddingTests {
    @Test func pastedPicturesBelongToTheProject() async throws {
        let m = try ModelBench.open(), id = m.project!.id
        AppModel.clipboard.clearContents()
        AppModel.clipboard.setData(try ModelBench.png(), forType: .png)
        m.paste()
        #expect(await ModelBench.until { m.importing == 0 && m.comp.clips.count == 1 })
        m.saveNow()
        let copy = try m.store.duplicate(id, name: "Copy")
        try FileManager.default.removeItem(at: Places.assets(id))
        #expect(Places.file(try #require(copy.media.first), project: copy.id) != nil)
    }

    /// Pasted into another project, it is that project's own as well, once.
    @Test func pastedPicturesComeAlong() async throws {
        let m = try ModelBench.open(), id = m.project!.id
        AppModel.clipboard.clearContents()
        AppModel.clipboard.setData(try ModelBench.png(), forType: .png)
        m.paste()
        #expect(await ModelBench.until { m.importing == 0 && m.comp.clips.count == 1 })
        m.copy()
        let picture = try Data(contentsOf: Places.assets(id).appendingPathComponent("Pasted 1.png"))
        let there = try ModelBench.saved("There", m.store)
        try FileManager.default.createDirectory(at: Places.assets(there.id), withIntermediateDirectories: true)
        try ModelBench.png(9, 9).write(to: Places.assets(there.id).appendingPathComponent("Pasted 1.png"))
        m.open(there.id)
        m.paste(); m.paste()
        #expect(m.comp.clips.count == 2 && m.project?.media.map(\.path) == ["asset:Pasted 1 2.png"])
        try FileManager.default.removeItem(at: Places.assets(id))
        #expect(try Data(contentsOf: #require(Places.file(m.project!.media[0], project: there.id))) == picture)
    }

    /// A loop turns at the pace of its card, on a clip shorter than one round, too.
    @Test func loopsKeepTheirPace() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 3)] }
        m.select("a")
        m.apply(motion: PresetRegistry.shared.motion("spin")!)
        #expect(m.comp.clip("a")?.props["rotation"]?.expression?.contains("every = 8.0") == true && m.toast == nil)
        // One that follows the music says so where there is none.
        m.apply(motion: PresetRegistry.shared.motion("beatPulse")!)
        #expect(m.toast?.text.contains("beats") == true)
    }

    /// The inspector shows what a stack or a look brought. A look goes under cinema bars at the end, so that they stay black, and takes the place of another one where that is.
    @Test func stacksAndLooksShowUp() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 3)] }, looks = LookStore.shared.all
        m.select("a")
        m.addEffect("crt")
        m.use(.stack(try #require(PresetRegistry.shared.stacks.first { $0.effects.last?.type == "cinemaBars" }).id))
        #expect(m.effect == m.clip?.effects[1].id)
        let before = m.clip!.effects.map(\.type)
        for l in looks.prefix(2) {
            m.use(.look(l.id))
            #expect(m.clip!.effects.map(\.type) == before.dropLast() + [ChimeraFX.effect, "cinemaBars"] && m.effect == m.clip!.effects.dropLast().last?.id)
        }
        #expect(m.clip!.ungraded.effects.map(\.type) == Array(before.dropLast()))
        // Copied to a clip that has another look, it is the only one there, too.
        m.edit("Two Clips") { p in p.mainComp.clips = [m.clip!, .plain("b", 3, 3)] }
        m.select("b")
        m.use(.look(looks[2].id))
        m.addEffect("filmGrain")
        m.select("a")
        m.edit("Only the Look") { p in p.mainComp.clips[0].effects.removeAll { $0.type != ChimeraFX.effect } }
        m.copy()
        m.select("b")
        m.pasteAttributes()
        #expect(m.clip!.effects.map(\.type) == [ChimeraFX.effect, "filmGrain"])
        #expect(m.clip!.effects[0].params == m.comp.clip("a")!.effects[0].params)
    }

    /// “Before” takes the effects off all that is selected, or off everything. The button of an effect takes that one off all selected clips.
    @Test func beforeIsForAllOfThem() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 3), .plain("b", 3, 6), .plain("c", 6, 9)] }
        m.select(["a", "b"])
        m.use(.look(try #require(LookStore.shared.all.first).id))
        m.addEffect("crt")
        m.compare(true)
        #expect(m.viewer.bypass == ["a", "b"])
        let looks = m.clips.map(\.effects[0].id)
        m.compare(true, effect: try #require(m.clip).effects[0].id)
        #expect(m.viewer.bypass == Set(looks) && looks.count == 2)
        m.select(nil)
        m.compare(true)
        #expect(m.viewer.bypass == ["a", "b", "c"])
        m.compare(false)
        #expect(m.viewer.bypass.isEmpty)
    }

    /// Everything selected, a look is for the pictures. Titles and shapes keep their colors, unless there is nothing else.
    @Test func aLookIsForPictures() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 3), .plain("b", 3, 6), .plain("t", 1, 2, .text, lane: 1), .plain("s", 2, 4, .shape, lane: 2)] }
        func graded() -> [ID] { m.comp.clips.filter { k in k.effects.contains { $0.type == ChimeraFX.effect } }.map(\.id).sorted() }
        let look = try #require(LookStore.shared.all.first)
        m.select(["a", "b", "t", "s"])
        m.use(.look(look.id))
        #expect(graded() == ["a", "b"])
        m.undo()
        m.select(["t", "s"])
        m.use(.look(look.id))
        #expect(graded() == ["s", "t"])
    }

    /// Who adds a title wants to see it, not the nothing it begins with.
    @Test func titlesShowAtOnce() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 30)] }
        m.player.seek(1)
        for t in PresetRegistry.shared.titles {
            m.player.seek(1)
            m.addTitle(t)
            let now = m.player.time, texts = m.clips.filter { $0.kind == .text }
            #expect(now > 1 && now < 1 + t.duration * 0.75, "\(t.id) shows at \(now)")
            #expect(texts.contains { $0.contains(now) && m.evaluator.value($0, "opacity", at: now - $0.start).number > 60 && m.evaluator.value($0, "reveal", at: now - $0.start).number > 40 }, "\(t.id): nothing to read at \(now)")
            m.undo()
        }
        // Also where it was dropped on the timeline.
        m.player.seek(1)
        m.addTitle(try #require(PresetRegistry.shared.title("cleanTitle")), at: .lane(2, 6, .free))
        #expect(m.player.time > 6 && m.player.time < 9)
    }

    /// Who adds a title goes on with its words: every one of them has a field for the first line, or a text for the picture.
    @Test func titlesAreWrittenNext() async throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 30)] }, desk = Desk(m), shown = m.panels.showInspector
        defer { m.panels.showInspector = shown }
        for t in PresetRegistry.shared.titles {
            m.panels.showInspector = true
            m.use(.title(t.id))
            #expect(m.panels.writes, "\(t.id)")
            desk.ring.wanted = nil
            desk.beginTitle()
            #expect(await ModelBench.until { desk.ring.wanted != nil })
            let k = try #require(desk.clip), place = try #require(desk.ring.wanted)
            #expect(!m.panels.writes && desk.places(desk.lines(k), k).contains(place), "\(t.id): \(place)")
            m.panels.showInspector = false
            m.use(.title(t.id))
            #expect(!m.panels.writes && m.viewer.typing == m.clip?.id && m.clip?.kind == .text, "\(t.id)")
            m.viewer.typing = nil
        }
        // One that is dropped on the timeline may lie far from what shows.
        m.panels.showInspector = true
        m.use(.title("cleanTitle"), at: .lane(20, 6, .free))
        #expect(!m.panels.writes && m.viewer.typing == nil)
    }

    /// The end of any clip of a title, dragged, is the end of the title. From where the drag began nothing adds up, and it is one step to undo.
    @Test func titlesAreDraggedAsAWhole() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 30)] }
        m.addTitle(PresetRegistry.shared.title("lowerBar")!)
        let was = m.comp.clips.filter { $0.id != "a" }, first = was.min { $0.end < $1.end }!
        #expect(was.count > 2 && Set(was.map(\.end)).count > 1)
        for by in [-3.0, 1, 4] { m.drag("Trim End", "trim") { p in Timeline.trim(first.id, atStart: false, to: first.end + by, comp: "main", in: &p) } }
        m.endGesture()
        for k in was {
            let now = m.comp.clip(k.id)!
            #expect(abs(now.end - k.end - 4) < 1e-6 && now.start == k.start, "\(k.name)")
            for (id, p) in k.props where p.keys.count > 1 && p.keys.last!.t > k.duration - 0.3 { #expect(abs(now.prop(id).keys.last!.t - p.keys.last!.t - 4) < 1e-3, "\(k.name).\(id)") }
        }
        m.undo()
        #expect(m.comp.clips.filter { $0.id != "a" } == was)
    }

    /// A new transition is as long as its kind usually is, and leaves each clip half of its time. Put in the place of another one it takes
    /// over what somebody chose for that, and only that.
    @Test func transitionsHaveTheirUsualLength() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8), .plain("c", 8, 8.6), .plain("d", 8.6, 12.6)] }
        func now(_ id: ID) -> Transition? { m.comp.clip(id)?.transitionIn }
        let fade = EffectRegistry.shared["crossfade"]!, slide = EffectRegistry.shared["slide"]!, whip = EffectRegistry.shared["whipPan"]!
        #expect(fade.length != slide.length && slide.curve != fade.curve && whip.length != fade.length)
        m.addTransition("crossfade", at: ["b", "c"].map { TransitionRef($0, atStart: true) })
        #expect(now("b")?.duration == fade.length && now("b")?.ease == fade.curve && abs((now("c")?.duration ?? 0) - 0.3) < 1e-6)
        m.addTransition("slide", at: ["b", "c"].map { TransitionRef($0, atStart: true) })
        #expect(now("b")?.duration == slide.length && now("b")?.ease == slide.curve && abs((now("c")?.duration ?? 0) - 0.3) < 1e-6)
        m.editTransition(TransitionRef("b", atStart: true), "Length") { $0.duration = 1.4; $0.align = .end }
        m.addTransition("whipPan", at: [TransitionRef("b", atStart: true)])
        #expect(now("b")?.duration == 1.4 && now("b")?.align == .end && now("b")?.ease == whip.curve)
        m.editTransition(TransitionRef("b", atStart: true), "Curve") { $0.duration = whip.length; $0.ease = "bounce" }
        m.addTransition("slide", at: [TransitionRef("b", atStart: true)])
        #expect(now("b")?.duration == slide.length && now("b")?.ease == "bounce")
    }

    /// Transitions go between clips; the open ends only count where nothing meets.
    @Test func transitionsGoBetweenClips() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8), .plain("c", 8, 12), .plain("t", 1, 3, .text, lane: 1)] }
        func start(_ ids: ID...) -> [TransitionRef] { ids.map { TransitionRef($0, atStart: true) } }
        #expect(m.transitionPlaces == start("b"))
        m.player.seek(11)
        #expect(m.transitionPlaces == start("c"))
        m.select("a")
        #expect(m.transitionPlaces == start("b"))
        m.select("b")
        #expect(m.transitionPlaces == start("b", "c"))
        m.select(["b", "c"])
        #expect(m.transitionPlaces == start("c"))
        m.select(Set(m.comp.clips.map(\.id)))
        #expect(m.transitionPlaces == start("b", "c"))
        m.select("t")
        #expect(m.transitionPlaces == [TransitionRef("t", atStart: true), TransitionRef("t", atStart: false)])
        // A ready-made title comes and goes by itself. It is still selected when somebody wants the clips under it to blend.
        m.player.seek(1)
        m.addTitle(try #require(PresetRegistry.shared.title("cleanTitle")))
        #expect(m.clips.allSatisfy { $0.kind == .text } && !m.clips.isEmpty && m.transitionPlaces == start("b"))
        m.undo()
        m.player.seek(7)
        m.clearSelection()
        m.use(.transition("crossfade", preset: nil))
        #expect(m.transition == start("c")[0] && m.player.time == 8)
    }

    /// A transition somebody likes goes on the other cuts of its lane as it is. The open ends stay as they are, and short clips keep half of their time.
    @Test func oneTransitionForAllCuts() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8), .plain("c", 8, 8.6), .plain("d", 8.6, 12.6), .plain("e", 12.6, 16), .plain("t", 1, 3, .text, lane: 1)] }
        let b = TransitionRef("b", atStart: true)
        m.addTransition("slide", at: [b])
        m.editTransition(b, "Length") { $0.duration = 1.4; $0.ease = "bounce" }
        m.useOnAllCuts(b)
        #expect(["b", "c", "d", "e"].map { m.comp.clip($0)?.transitionIn?.duration ?? 0 }.elementsEqual([1.4, 0.3, 0.3, 1.4]) { abs($0 - $1) < 1e-6 })
        #expect(m.comp.clip("e")?.transitionIn?.type == "slide" && m.comp.clip("e")?.transitionIn?.ease == "bounce")
        #expect(m.comp.clip("a")?.transitionIn == nil && m.comp.clip("e")?.transitionOut == nil && m.comp.clip("t")?.transitionIn == nil)
        m.addTransition("crossfade", at: [TransitionRef("t", atStart: true)])
        #expect(m.cutsBeside(TransitionRef("t", atStart: true)).isEmpty)
    }

    /// What was done to a clip, or added, is what the viewer shows then.
    @Test func thePlayheadGoesToWhatChanged() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8)] }
        m.select("b")
        m.use(.effect("glow", preset: nil))
        #expect(m.player.time == 5)
        m.player.seek(7)
        m.use(.effect("glow", preset: nil))
        #expect(m.player.time == 7)
        m.player.seek(1)
        let t = PresetRegistry.shared.titles.first { $0.name == "Thin and Wide" }!
        m.addTitle(t)
        // (A title begins with nothing.)
        #expect(m.player.time > 1.1 && m.player.time < 1 + t.duration)
        // Where a movement or a transition has just made it dark, the clip would seem lost.
        m.select("a")
        m.player.seek(0)
        m.use(.motion("fadeIn"))
        let arrived = m.player.time
        #expect(arrived > 0.3 && arrived < 1.5 && m.evaluator.value(m.comp.clip("a")!, "opacity", at: arrived).number > 99)
        m.player.seek(arrived * 0.8)
        m.use(.effect("glow", preset: nil))
        #expect(abs(m.player.time - arrived * 0.8) < 0.04)
        m.player.seek(0)
        m.addTransition("crossfade", at: [TransitionRef("b", atStart: true)])
        #expect(m.player.time == 4)
        m.player.seek(8)
        m.addTransition("dipToColor", at: [TransitionRef("b", atStart: false)])
        #expect(m.player.time > 7 && m.player.time < 7.9)
    }

    /// A vertical version: what filled the frame still does, what stood in a corner stands in that corner, and the title is all there. An upright
    /// clip in a wide frame isn't cut.
    @Test func anotherShapeOfFrame() throws {
        func open(_ width: Int, _ height: Int, _ files: [(String, Int, Int)], _ clips: [Clip]) throws -> AppModel {
            try ModelBench.open { p in
                p.mainComp.width = width; p.mainComp.height = height
                p.media = files.map { MediaItem(id: $0.0, name: $0.0, kind: .video, path: "/nowhere/\($0.0).mov", duration: 60, width: $0.1, height: $0.2) }
                p.mainComp.clips = clips
            }
        }
        let small = Clip.plain("small", 0, 6, .video, lane: 1) { $0.media = "wide"; $0.props = ["scale": Prop(.point(Vec2(30, 30))), "position": Prop(.point(Vec2(620, 340)))] }
        let m = try open(1920, 1080, [("wide", 1920, 1080), ("square", 800, 800)], [.plain("a", 0, 6, .video) { $0.media = "wide" }, .plain("b", 6, 9, .video) { $0.media = "square" }, small])
        m.addTitle(PresetRegistry.shared.titles.first { $0.group == .lowerThird }!)
        func fits(_ id: ID) -> FitMode? { m.comp.clip(id)?.fit }
        func isInside(_ id: ID) -> Bool {
            guard let k = m.comp.clip(id), let at = Stage.placement(k, Evaluator(project: m.project!, comp: m.comp), time: k.showing), let corners = at.corners else { return false }
            let half = m.comp.size * 0.5
            return corners.allSatisfy { abs($0.x) <= half.x && abs($0.y) <= half.y }
        }
        let shown = m.comp.clips.filter { $0.kind == .text }.map(\.id) + ["small"]
        #expect(shown.count > 1 && shown.allSatisfy(isInside))
        m.resize(1080, 1920, scaleContents: true)
        #expect(fits("a") == .fill && fits("b") == .fit && fits("small") == .fit)
        #expect(m.toast?.text == "One clip was cropped to fill the new frame.")
        #expect(shown.allSatisfy(isInside) && m.comp.clip("small")!.prop("position").value.point.x > 100)
        m.toast?.buttons.last?.run()
        #expect(fits("a") == .fit && m.comp.clip("a")?.effects.map(\.type) == ["fillBars"])
        // The panel has the same choice, for clips that leave something free with nothing behind them.
        func bars(_ id: ID) -> Bool { Desk(m).lines(m.comp.clip(id)!).contains(.extra(.bars)) }
        #expect(bars("a") && bars("b") && !bars("small"))
        m.seat(["a"], blurred: false, "Black Bars")
        #expect(bars("a") && m.comp.clip("a")?.effects.isEmpty == true)
        m.undo()
        m.undo(); m.undo()
        #expect(fits("a") == .fit && m.comp.width == 1920)

        let up = try open(1080, 1920, [("tall", 1080, 1920)], [.plain("a", 0, 6, .video) { $0.media = "tall" }])
        up.resize(1920, 1080, scaleContents: true)
        #expect(up.comp.clip("a")?.fit == .fit && up.toast?.buttons.count == 2)
    }

    /// Wide videos in an upright frame: the first ones say what can be done about their bars, those that come later follow their example.
    @Test func newClipsSitLikeTheOthers() throws {
        let m = try ModelBench.open { p in
            p.mainComp.width = 1080; p.mainComp.height = 1920
            p.media = [("wide", 1920, 1080), ("other", 1280, 720), ("tall", 1080, 1920), ("thin", 720, 1600)].map { MediaItem(id: $0.0, name: $0.0, kind: .video, path: "/nowhere/\($0.0).mov", duration: 5, width: $0.1, height: $0.2) }
        }
        func last() -> Clip? { m.comp.clips.filter { $0.lane == 0 }.max { $0.start < $1.start } }
        m.place(media: ["tall"], .append)
        #expect(m.toast == nil)
        m.place(media: ["wide", "other"], .append)
        #expect(m.toast?.text == "2 clips have bars above and below." && m.toast?.buttons.map(\.title) == ["Fill the Frame", "Blurred Bars"])
        m.endToast()
        // Whoever leaves them isn't asked again.
        m.place(media: ["wide"], .append)
        #expect(m.toast == nil && last()?.fit == .fit)
        m.undo(); m.undo()
        m.endToast()
        m.place(media: ["wide"], .append)
        m.toast?.buttons.first?.run()
        m.endToast()
        #expect(last()?.fit == .fill)
        m.place(media: ["other"], .append)
        #expect(m.toast == nil && last()?.fit == .fill)
        // Of another kind.
        m.place(media: ["thin"], .append)
        #expect(m.toast?.text == "“thin” has bars at the sides." && last()?.fit == .fit)
        // What is offered goes away when somebody has done it elsewhere, like in the inspector.
        m.seat([try #require(last()?.id)], .fit, blurred: true, "Blurred Bars")
        #expect(m.toast == nil && last()?.blursBars == true)
        m.use(.media("thin"), at: .lane(0, m.comp.duration, .append))
        #expect(m.toast == nil && last()?.blursBars == true && Set(m.comp.clips.flatMap(\.effects).map(\.id)).count == 2)
        // Above the others a clip is meant to be smaller.
        m.use(.media("wide"), at: .lane(3, 0, .free))
        #expect(m.toast == nil && m.clip?.lane == 3 && m.clip?.fit == .fit)
    }

    /// Of pictures and a song that were added together a picture leads: that is what the inspector shows.
    @Test func picturesLead() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("song", 0, 9, .audio, lane: -1), .plain("a", 0, 1), .plain("b", 1, 2)] }
        m.select(["song", "a", "b"])
        #expect(m.lead == "a")
        m.select(["song"])
        #expect(m.lead == "song")
    }

    /// The lines of a ready-made title are typed one by one, whatever clips it is made of.
    @Test func titlesAreTypedLineByLine() throws {
        let m = try ModelBench.open(), desk = Desk(m)
        func says() -> [String] { m.comp.clips.filter { $0.kind == .text }.sorted { $0.start < $1.start }.map { $0.prop("text").value.text } }
        m.addTitle(PresetRegistry.shared.titles.first { $0.name == "Thin and Wide" }!)
        #expect(desk.title?.preset.fields.map(\.name) == ["Title", "Subtitle"] && desk.title?.texts == says())
        desk.type("Rome", field: 0, true); desk.type("In the summer", field: 1, true)
        #expect(says() == ["Rome", "In the summer"] && m.done.count == 3)
        m.addTitle(PresetRegistry.shared.titles.first { $0.name == "Word Slam" }!)
        #expect(desk.title?.preset.name == "Word Slam")
        desk.type("One two three four five six", field: 0, true)
        #expect(m.clips.map { $0.prop("text").value.text }.joined(separator: " ").lowercased() == "one two three four five six")
        // Also one whose lowest clip is a line. Its words are at the top.
        m.addTitle(PresetRegistry.shared.titles.first { $0.name == "Clean Line" }!)
        #expect(desk.title?.texts == ["Ada Holm", "Ceramic artist"] && desk.clip.map { desk.lines($0) }?.prefix(2) == [.title(.text), .words(0)])
        m.select(m.comp.clips[0].id)
        #expect(desk.title == nil)
    }

    /// The words of a title are typed into the one that was just added, not into the text that was selected before: the rows of the inspector
    /// come to be about another clip one after the other.
    @Test func wordsGoIntoTheNewTitle() async throws {
        let m = try ModelBench.open(), box = PanelBox(Desk(m)), shown = m.panels.showInspector
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 320, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = box
        m.panels.showInspector = true
        defer { w.contentView = nil; m.panels.showInspector = shown }
        for (i, words) in ["One", "Two", "Three"].enumerated() {
            m.player.seek(Double(i) * 5)
            m.use(.title("boxedCaptions"), at: .playhead)
            #expect(await ModelBench.until { box.layoutSubtreeIfNeeded(); return w.firstResponder is NSTextView })
            let field = try #require(w.firstResponder as? NSTextView)
            field.insertText(words, replacementRange: NSRange(location: 0, length: field.string.utf16.count))
            w.makeFirstResponder(nil)
        }
        #expect(m.comp.clips.sorted { $0.start < $1.start }.map { $0.prop("text").value.text } == ["One", "Two", "Three"])
    }

    /// A video without sound has no settings for it, unless another one that is selected has some.
    @Test func onlySoundHasSettingsForIt() throws {
        let m = try ModelBench.open { p in
            p.media = ["m1", "m2"].map { MediaItem(id: $0, name: $0, kind: .video, path: "/nowhere/\($0).mov", duration: 9, hasAudio: $0 == "m2") }
            p.mainComp.clips = [("silent", "m1", 0), ("loud", "m2", 2)].map { id, media, t in .plain(id, t, t + 2, .video) { $0.media = media; $0.speed = 2 } }
        }
        let desk = Desk(m)
        for (ids, heard) in [(["silent"], false), (["loud"], true), (["silent", "loud"], true)] as [([ID], Bool)] {
            m.select(Set(ids), lead: ids[0])
            let all = desk.lines(try #require(m.clip))
            #expect(all.contains(.title(.audio)) == heard && all.contains(.setting(.clip, "volume")) == heard, "\(ids)")
            #expect(all.contains(.extra(.speed)) && all.contains(.extra(.pitch)) == (ids[0] == "loud"), "\(ids)")
        }
    }

    /// Several texts are written in a field each, in the order they come, and are called what they say. What clips of different kinds have in
    /// common comes first.
    @Test func severalTextsAreTypedOneByOne() throws {
        func text(_ id: ID, _ start: Double, _ says: String) -> Clip { .plain(id, start, start + 2, .text, lane: 1) { $0.name = Clip.title(saying: says); $0.props["text"] = Prop(.text(says)) } }
        let m = try ModelBench.open { $0.mainComp.clips = [text("b", 3, "Two\nlines"), text("a", 0, "One"), text("c", 6, "Three"), .plain("s", 0, 9, .shape, lane: 2)] }, desk = Desk(m)
        func lines() throws -> [PanelLine] { desk.lines(try #require(m.clip)) }
        m.select(["a"])
        #expect(try lines().contains(.setting(.clip, "text")) && desk.texts.isEmpty)
        m.select(["a", "b", "c"], lead: "c")
        let all = try lines()
        #expect(all.starts(with: [.title(.texts), .text("a"), .text("b"), .text("c"), .end(.texts), .title(.text), .setting(.clip, "font")]) && !all.contains(.setting(.clip, "text")))
        #expect(desk.places(all, m.clip!).starts(with: ["text a", "text b", "text c"]))
        m.write("Two words", in: "b")
        #expect(["a", "b", "c"].map { m.comp.clip($0)?.prop("text").value.text } == ["One", "Two words", "Three"] && m.comp.clip("b")?.name == "Two words")
        // A name of its own stays.
        m.edit("Rename") { p in p.mainComp.clips[0].name = "Refrain" }
        m.write("Other words", in: "b")
        #expect(m.comp.clip("b")?.name == "Refrain")
        // Typed in the field of a single text it is the same.
        m.select(["a"])
        m.set(PropRef("a", "text"), .text("First"))
        #expect(m.comp.clip("a")?.name == "First")
        m.select(["a", "s"], lead: "s")
        #expect(try lines().first == .title(.transform) && lines().contains(.title(.shape)))
        m.select(["s"])
        #expect(try lines().first == .title(.shape))
    }

    /// A preset reaches the same effect of all selected clips, as a single setting does.
    @Test func presetsReachAllSelected() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = ["glow", "glow", "invert", "glow"].enumerated().map { i, t in .plain("c\(i)", 0, 4, lane: i) { $0.effects = [Effect(id: "e\(i)", type: t)] } } }
        func plain() -> [Bool] { m.comp.clips.map { $0.effects[0].params.isEmpty } }
        m.select(["c0", "c1", "c2"], lead: "c0")
        m.apply(preset: EffectPreset("Soft", ["amount": 30]), to: "e0")
        #expect(plain() == [false, false, true, true] && m.done.count == 1)
        m.apply(preset: nil, to: "e0")
        #expect(plain() == [true, true, true, true])
    }

    /// A length typed for a title is the length of all of it.
    @Test func titlesHaveOneLength() throws {
        let m = try ModelBench.open()
        for name in ["Thin and Wide", "Clean Title", "Word Slam"] {
            let t = PresetRegistry.shared.titles.first { $0.name == name }!
            func whole() -> Double { m.clips.map(\.end).max()! - m.clips.map(\.start).min()! }
            m.addTitle(t)
            let was = m.clips.map(\.duration).max()!
            for long in [t.duration + 2, t.duration - 1] {
                m.setTitleLength(long, gesture: "length"); m.endGesture()
                #expect(abs(whole() - long) < 0.04, "\(name): \(whole()) instead of \(long)")
            }
            #expect(m.clips.map(\.duration).max()! < was, "\(name)")
            m.undo(); m.undo(); m.undo()
        }
    }

    @Test func aCompositionDoesntPlayInItself() throws {
        let from = beach(), m = try ModelBench.open { p in p.media = from.media; p.comps = from.comps; p.counter = 20 }
        m.select("c5")
        m.copy()
        m.enter("comp4")
        m.paste()
        #expect(m.comp.clips.count == 1 && m.done.isEmpty && m.toast != nil)
        m.leave(to: 0)
        m.paste()
        #expect(m.clip?.comp == "comp4" && m.project?.comps.count == 2)
    }

    /// Two projects that count their ids from 1, as all do.
    private func beach() -> Project {
        var p = Project(id: "beach", name: "Beach")
        p.media = [MediaItem(id: "m1", name: "beach", kind: .video, path: "/beach.mp4", duration: 60)]
        p.comps.append(Comp(id: "comp4", name: "Nested"))
        p.comps[1].clips = [.plain("c3", 0, 2, .video) { $0.media = "m1" }]
        p.mainComp.clips = [.plain("c5", 0, 2, .comp) { $0.comp = "comp4" }, .plain("c2", 0, 2, .null, lane: 1), .plain("c6", 0, 2, .shape, lane: 2) { $0.parent = "c2"; $0.matte = Matte(clip: "c5") }]
        return p
    }
    private func paste(_ ids: Set<ID>, into change: (inout Project) -> Void) throws -> AppModel {
        let from = beach()
        let m = try ModelBench.open("Beach") { p in p.media = from.media; p.comps = from.comps; p.counter = 20 }
        m.select(ids)
        m.copy()
        m.open(try ModelBench.saved("City", m.store, change))
        m.paste()
        return m
    }

    @Test func pastingFromAnotherProject() throws {
        var m = try paste(["c5"]) { $0.media = [MediaItem(id: "m1", name: "city", kind: .video, path: "/city.mov", duration: 60)] }
        func played(_ m: AppModel) -> String? { m.project?.comp(m.clip?.comp).flatMap { m.project?.item($0.clips.first?.media)?.path } }
        #expect(played(m) == "/beach.mp4")
        // This one has a composition with that id, and another file with that id.
        m = try paste(["c5"]) { p in
            p.media = [MediaItem(id: "m1", name: "city", kind: .video, path: "/city.mov", duration: 60)]
            p.comps.append(Comp(id: "comp4", name: "Mine"))
            p.comps[1].clips = [.plain("c9", 0, 2, .video) { $0.media = "m1" }]
        }
        #expect(played(m) == "/beach.mp4")
        #expect(m.project?.comp("comp4")?.name == "Mine")
    }

    @Test func pastedClipsDontHangOnStrangers() throws {
        let m = try paste(["c6"]) { $0.mainComp.clips = [.plain("c2", 0, 9), .plain("c5", 9, 12)] }
        #expect(m.clip?.parent == nil && m.clip?.matte == nil)
    }

    @Test func severalMainClipsGoInTogether() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 20)] }
        m.insertCopies([.plain("x", 12, 14), .plain("y", 14, 16), .plain("t", 12.5, 13.5, .text, lane: 1)], name: "Paste")
        #expect(Timeline.lane(0, of: m.comp).map(\.name) == ["A", "X", "Y"])
        #expect(Timeline.lane(1, of: m.comp).map(\.start) == [20.5])
    }

    /// Option-drag in the picture: both can be seen, and nothing on the timeline moves.
    @Test func copiesAbove() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 3), .plain("b", 3, 5), .plain("t", 0, 3, .text, lane: 1), .plain("u", 1, 2, .text, lane: 2)] }
        let was = m.comp.clips
        m.insertCopies([was[0], was[2]], name: "Duplicate Clips", above: true)
        #expect(Array(m.comp.clips.prefix(4)) == was)
        let new = m.clips.sorted { $0.lane < $1.lane }
        #expect(new.map(\.kind) == [.solid, .text] && new.allSatisfy { $0.start == 0 && $0.lane > 1 } && new[0].lane < new[1].lane)
    }

    /// Several files stay side by side on one lane, also when something is in the way of the second one only.
    @Test func severalFilesStayTogether() throws {
        let m = try ModelBench.open { p in
            p.media = (1...3).map { MediaItem(id: "m\($0)", name: "\($0)", kind: .image, path: "/\($0).png", width: 40, height: 30) } + [MediaItem(id: "s", name: "Song", kind: .audio, path: "/s.wav", duration: 9)]
            p.mainComp.clips = [.plain("a", 0, 40), .plain("t", 5, 7, .text, lane: 1)]
        }
        m.insert(m.project!.media.map { m.clip(for: $0) }, at: .playhead, name: "Add")
        #expect(m.clips.sorted { $0.start < $1.start }.map { "\($0.media!) \($0.lane) \(Int($0.start))" } == ["m1 2 0", "m2 2 4", "m3 2 8", "s -1 12"])
    }

    @Test func filesGoIntoTheProjectTheyWereDroppedOn() async throws {
        let m = try ModelBench.open("A"), a = m.project!.id
        m.place(files: [try ModelBench.picture()], at: .playhead)
        m.create("B", width: 1920, height: 1080, fps: 30)
        #expect(await ModelBench.until { m.importing == 0 })
        #expect(m.project?.media.isEmpty ?? false && m.comp.clips.isEmpty)
        #expect(m.project?.id != a && m.toast?.text.contains("A") ?? false)
    }

    /// They come in while something else is dragged: one step of their own, and the drag goes on.
    @Test func filesThatAreReadyDuringADrag() async throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4), .plain("t", 1, 3, .text, lane: 1)] }, u = try ModelBench.picture()
        m.select("t")
        func drag(_ by: Double) { m.drag("Move", "g") { Timeline.move(["t"], by: by, lanes: 0, comp: "main", in: &$0) } }
        m.place(files: [u], at: .lane(2, 0, .free))
        drag(1)
        #expect(await ModelBench.until { m.importing == 0 })
        drag(2)
        m.endGesture()
        #expect(m.comp.clip("t")?.start == 3 && m.comp.clips.count == 3 && m.selection == ["t"])
        #expect(m.done.map(\.name) == ["Add \(u.deletingPathExtension().lastPathComponent)", "Move"])
        // Without one they are selected.
        m.place(files: [u], at: .lane(2, 6, .free))
        #expect(await ModelBench.until { m.importing == 0 })
        #expect(m.clip?.start == 6 && m.project?.media.count == 1 && m.done.count == 3)
        // On another composition's timeline by then: only in the library.
        m.edit("Comp") { $0.comps.append(Comp(id: "comp9", name: "Other")) }
        m.place(files: [try ModelBench.picture("other")], at: .playhead)
        m.enter("comp9")
        #expect(await ModelBench.until { m.importing == 0 })
        #expect(m.comp.clips.isEmpty && m.project?.media.count == 2 && m.project?.mainComp.clips.count == 4)
    }

    /// The good ones of many files come in. What is wrong with the others is said, with every reason behind a button.
    @Test func whatIsWrongWithFilesIsSaid() async throws {
        let m = try ModelBench.open(), good = try ModelBench.picture("Good"), folder = good.deletingLastPathComponent()
        for n in ["a.mp4", "b.mov"] { try Data().write(to: folder.appendingPathComponent(n)) }
        m.place(files: [folder], at: .playhead)
        #expect(await ModelBench.until { m.importing == 0 && m.toast != nil })
        #expect(m.comp.clips.map(\.name) == ["Good"] && m.done.map(\.name) == ["Add Good"] && m.toast?.text == "2 of the 3 files can’t be used.")
        m.toast?.buttons.first?.run()
        let q = try #require(m.panels.question)
        #expect(q.cancel.isEmpty && q.text.contains("“a.mp4” is empty") && q.text.contains("“b.mov” is empty"))
        m.panels.question = nil
        m.importFiles([folder.appendingPathComponent("a.mp4")])
        #expect(await ModelBench.until { m.importing == 0 && m.toast?.text.hasPrefix("“a.mp4” is empty") ?? false })
        #expect(m.toast?.buttons.isEmpty ?? false)
    }

    /// Subtitles that are dropped like any other file become captions at their own times.
    @Test func subtitlesCanBeDropped() async throws {
        let m = try ModelBench.open(), u = ModelBench.home.appendingPathComponent("trip.srt")
        try "1\n00:00:00,500 --> 00:00:02,000\nHello there\n".write(to: u, atomically: true, encoding: .utf8)
        m.place(files: [u, try ModelBench.picture()], at: .playhead)
        #expect(await ModelBench.until { m.importing == 0 && m.comp.clips.count == 2 })
        let k = try #require(m.comp.clips.first { $0.kind == .text })
        #expect(k.start == 0.5 && k.end == 2 && k.prop("text").value.text == "Hello there" && m.project?.media.count == 1)
        // And they can go out the same way.
        let out = ModelBench.home.appendingPathComponent("out.srt")
        #expect(await ModelBench.until { m.hasCaptions && m.helper.doing == nil })
        m.saveCaptions(to: out)
        #expect(await ModelBench.until { m.toast?.text == "Saved out.srt" })
        #expect(try String(contentsOf: out, encoding: .utf8) == String(contentsOf: u, encoding: .utf8))
        // Texts that were written one by one are captions when they are selected.
        m.edit("Typed") { p in p.mainComp.clips.append(.plain("typed", 3, 5, .text, lane: 4)) }
        m.clearSelection()
        m.edit("No Captions") { p in p.mainComp.clips.removeAll { $0.notes == "caption" } }
        #expect(!m.hasCaptions)
        m.select("typed")
        #expect(m.hasCaptions)
        m.endToast()
        m.saveCaptions(to: ModelBench.home.appendingPathComponent("typed.srt"))
        #expect(await ModelBench.until { m.toast?.text == "Saved typed.srt" }, "\(m.toast?.text ?? "nothing")")
        m.undo(); m.undo()
        // All that lies on a drone's card: its notes about the flight and small copies don't come along, and nobody hears about them.
        let shot = try ModelBench.picture("DJI_1"), folder = shot.deletingLastPathComponent(), log = folder.appendingPathComponent("DJI_1.SRT")
        try "1\n00:00:00,000 --> 00:00:00,033\nFrameCnt: 1 [iso: 100]\n".write(to: log, atomically: true, encoding: .utf8)
        try Data([1]).write(to: folder.appendingPathComponent("DJI_1.LRF"))
        m.place(files: [shot, log, folder.appendingPathComponent("DJI_1.LRF")], at: .playhead)
        #expect(await ModelBench.until { m.importing == 0 && m.comp.clips.count == 3 })
        #expect(!(m.toast?.bad ?? false) && m.project?.media.map(\.name).last == "DJI_1")
        #expect(Intake.captions(in: [log]) == log)
    }

    /// Photos and Mail make their files when they are let go. Two of the same name both arrive, and what doesn't is told.
    @Test func filesFromPhotosArrive() async throws {
        final class Photo: NSFilePromiseReceiver {
            var file = URL(fileURLWithPath: "/")
            convenience init(_ u: URL) { self.init(); file = u }
            override var fileTypes: [String] { [(UTType(filenameExtension: file.pathExtension) ?? .data).identifier] }
            override func receivePromisedFiles(atDestination to: URL, options: [AnyHashable: Any] = [:], operationQueue q: OperationQueue, reader: @escaping (URL, Error?) -> Void) {
                let from = file, u = to.appendingPathComponent(from.lastPathComponent)
                q.addOperation { do { try FileManager.default.copyItem(at: from, to: u); reader(u, nil) } catch { reader(u, error) } }
            }
        }
        #expect(Promised([Photo(URL(fileURLWithPath: "/a.vcf"))]) == nil)
        let m = try ModelBench.open(), two = try (0..<2).map { _ in Photo(try ModelBench.picture("IMG_1")) }
        let all = try #require(Promised(two + [Photo(URL(fileURLWithPath: "/nowhere/IMG_2.mov"))]))
        #expect(all.name == "3 Files" && all.kinds.last?.conforms(to: .movie) ?? false)
        m.wait(for: all) { m.place(files: $0, at: .playhead) }
        #expect(m.importing == 3)
        #expect(await ModelBench.until { m.importing == 0 && m.comp.clips.count == 2 })
        #expect(m.project?.media.allSatisfy { $0.path.hasPrefix("asset:IMG_1") } ?? false && m.toast?.text.hasPrefix("1 of the 3 files didn’t arrive.") ?? false)
    }

    /// A screenshot dragged in from its thumbnail lies in a folder that is emptied in a moment.
    @Test func temporaryFilesAreKept() async throws {
        let there = FileManager.default.temporaryDirectory.appendingPathComponent("passing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: there, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: there) }
        func passing(_ name: String) throws -> URL { let u = there.appendingPathComponent("\(name).png"); try FileManager.default.moveItem(at: ModelBench.picture(name), to: u); return u }
        let m = try ModelBench.open(), u = try passing("Shot")
        m.place(files: [u], at: .playhead)
        #expect(await ModelBench.until { m.importing == 0 })
        try FileManager.default.removeItem(at: u)
        #expect(m.project?.media.map(\.path) == ["asset:Shot.png"])
        #expect(Places.file(m.project!.media[0], project: m.project!.id) != nil)
        // The same on the start screen, where files make a project.
        m.close()
        let v = try passing("Trip")
        m.start.start(from: [v])
        #expect(await ModelBench.until { m.project != nil })
        try FileManager.default.removeItem(at: v)
        #expect(Places.file(m.project!.media[0], project: m.project!.id) != nil && m.comp.clips.count == 1)
        #expect(try m.store.load(m.project!.id).media.map(\.path) == ["asset:Trip.png"])
        #expect(m.toast?.text == "“Trip” has bars at the sides.")
    }

    /// An outline around a picture that fills the frame can't be seen: the inspector says so, and only then.
    @Test func noRoomForAnOutline() throws {
        func told(_ kind: ClipKind, _ effects: [Effect] = [Effect(id: "e1", type: "outline")], _ props: [String: Prop] = [:]) throws -> Bool {
            let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 4, kind) { $0.effects = effects; $0.props = props }] }
            return Desk(m).lines(try #require(m.comp.clip("a"))).contains(.effectNote("e1"))
        }
        #expect(try told(.solid))
        #expect(try told(.solid, [Effect(id: "e1", type: "dropShadow")]))
        #expect(try !told(.solid, [Effect(id: "e1", type: "outline", params: ["place": Prop(.text("inside"))])]))
        #expect(try !told(.solid, [Effect(id: "e0", type: "greenScreen"), Effect(id: "e1", type: "outline")]))
        #expect(try !told(.solid, [Effect(id: "e1", type: "outline")], props(50)) && !told(.text) && !told(.solid, [Effect(id: "e1", type: "vhs")]))
        func props(_ scale: Double) -> [String: Prop] { ["scale": Prop(.point(Vec2(scale, scale)))] }
    }
}
