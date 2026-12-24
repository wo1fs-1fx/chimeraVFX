import AVFoundation
import EditCore
import Observation

/// How the timeline looks and behaves right now. Shared by the timeline, the keyframe rows and the curve editor, so they stay lined up.
@MainActor @Observable
final class TimelineState {
    enum Tool: String, CaseIterable {
        case select, blade, slip, hand, zoom
        var symbol: String {
            switch self {
            case .select: return "cursorarrow"
            case .blade: return "scissors"
            case .slip: return "arrow.left.and.right.square"
            case .hand: return "hand.raised"
            case .zoom: return "magnifyingglass"
            }
        }
        var help: String {
            switch self {
            case .select: return "Select and move (V)"
            case .blade: return "Blade: cut clips (B)"
            case .slip: return "Slip (Y): show another part of a clip, or with ⌥ move it between its neighbors"
            case .hand: return "Pan (H)"
            case .zoom: return "Zoom (Z)"
            }
        }
    }
    enum Rows: String, CaseIterable { case small, medium, large }

    /// What a drag is lined up with at this moment: where, and in words.
    struct Guide: Equatable { var t: Double; var label: String; var lanes: ClosedRange<Int>? }

    /// Width of the column with the lanes' names. The curve editor's list has the same width, so both share the time axis to its right.
    static let header = 160.0

    var tool = Tool.select
    /// The viewer shows the frame under the pointer while it moves over the timeline.
    var skimming = Saved.bool("skimming", false) { didSet { Saved.set("skimming", skimming) } }
    var snapping = Saved.bool("snapping", true) { didSet { Saved.set("snapping", snapping) } }
    var rows = Rows(rawValue: Saved.text("rows", "medium")) ?? .medium { didSet { Saved.set("rows", rows.rawValue) } }
    /// Points for each second: the zoom.
    var perSecond = 90.0
    /// The time at the left edge.
    var left = 0.0
    /// Points scrolled down.
    var top = 0.0
    /// The size of the visible part, set by the timeline.
    var width = 1000.0
    /// How long the composition is, set by the timeline.
    var length = 0.0
    /// Clips whose keyframe rows are showing.
    var opened: Set<ID> = []
    /// Only these properties in the rows (after pressing P, S, R, T), or all animated ones.
    var shown: Set<String>?
    /// The properties the curve editor shows, when they aren't simply the animated ones of the selected clip.
    var curves: Set<PropRef> = []
    var guide: Guide?
    /// Set to type another name for a clip on the timeline.
    var renaming: ID?
    /// Where the pointer looks through the clips, while skimming is on.
    @ObservationIgnored var skim: Double?

    /// From a whole day at a glance to single frames far apart.
    static let zooms = 0.01...6000.0

    func x(_ t: Double) -> Double { (t - left) * perSecond }
    func time(_ x: Double) -> Double { left + x / perSecond }
    /// As far to the left as it goes: a little before the start, so that the first clip and the playhead on it are free of the edge.
    var leftmost: Double { -12 / perSecond }
    /// Zooms so that the time under `x` stays there.
    func zoom(by k: Double, at x: Double) { zoom(to: perSecond * k, at: x) }
    func zoom(to p: Double, at x: Double) {
        let t = time(x)
        perSecond = p.clamped(TimelineState.zooms.lowerBound, TimelineState.zooms.upperBound)
        left = max(leftmost, t - x / perSecond)
    }
    /// Shows a span of time, with a little air around it: after its end as much as the ruler needs to write "1:00:00" there.
    func fit(_ a: Double, _ b: Double) {
        let len = max(0.1, b - a)
        perSecond = (max(100, width - 60) / len).clamped(TimelineState.zooms.lowerBound, TimelineState.zooms.upperBound)
        left = max(leftmost, a - 24 / perSecond)
    }
    /// The same; and when it shows just that already, back to how it was before. The playhead may have gone somewhere else by then.
    func toggle(fit a: Double, _ b: Double, around t: Double) {
        let was = (scale: perSecond, left: left)
        fit(a, b)
        guard abs(perSecond - was.scale) < perSecond * 1e-6, abs(left - was.left) * perSecond < 1 else { before = was; return }
        guard let to = before else { return }
        perSecond = to.scale
        left = t >= to.left && t <= to.left + width / to.scale ? to.left : max(leftmost, t - width / 2 / to.scale)
    }
    @ObservationIgnored private var before: (scale: Double, left: Double)?
    /// Shows a time: scrolls just enough for one nearby, and brings one from far away to the middle. No empty space shows after the end
    /// while something is hidden at the left.
    func reveal(_ t: Double, margin: Double = 40) {
        let x = x(t), far = abs(x - width / 2) > width * 1.5
        guard x < margin || x > width - margin else { return }
        let to = far ? width / 2 : (x < margin ? margin : width - margin), last = max(t, length) - (width - margin) / perSecond
        left = max(leftmost, min(t - to / perSecond, last))
    }
}

/// How the viewer shows the picture.
@MainActor @Observable
final class ViewerState {
    /// Rectangle, ellipse and pen draw a new shape, or a mask on the selected clip.
    enum Tool: String { case select, rectangle, ellipse, pen, text, crop, follow }
    var tool = Tool.select { didSet { if tool == .select { cuts = ViewerState.usuallyCuts }; if tool != .follow, following != nil { following = nil } } }
    /// The box around what is to be followed in a video, while it lies over the picture.
    var following: Following?
    func follow(_ f: Following) { typing = nil; fullScreen = false; following = f; tool = .follow }
    /// Drawing makes a mask on the selected clip. The tools above the picture do what was chosen there last, those of the inspector always do this.
    private(set) var cuts = ViewerState.usuallyCuts
    private static var usuallyCuts: Bool { Saved.bool("drawsMasks", false) }
    func arm(_ t: Tool, cutting: Bool) { tool = t; if t != .select { cuts = cutting } }
    func draw(masks: Bool) { cuts = masks; Saved.set("drawsMasks", masks) }
    /// Screen points per composition pixel, or nil to fit the space.
    var zoom: Double?
    /// Where the middle of the frame lies, in points from the middle of the view.
    var pan = Vec2.zero
    /// Another size, or nil to fit. What is in the middle of the view stays there.
    func show(zoom new: Double?) { pan = new.flatMap { n in zoom.map { pan * (n / $0) } } ?? .zero; zoom = new }
    var handles = Saved.bool("handles", true) { didSet { Saved.set("handles", handles) } }
    var guides = Saved.bool("guides", false) { didSet { Saved.set("guides", guides) } }
    var grid = Saved.bool("grid", false) { didSet { Saved.set("grid", grid) } }
    /// Moved things stick to the frame's edges and middle, and to other clips.
    var snapping = Saved.bool("viewerSnapping", true) { didSet { Saved.set("viewerSnapping", snapping) } }
    /// Squares show through where the picture is transparent, instead of the composition's background.
    var checker = Saved.bool("checker", false) { didSet { Saved.set("checker", checker) } }
    /// How the transport writes times.
    enum Clock: String, CaseIterable { case timecode, seconds, frames }
    var clock = Clock(rawValue: Saved.text("clock", "timecode")) ?? .timecode { didSet { Saved.set("clock", clock.rawValue) } }
    /// Only the picture, over everything.
    var fullScreen = false
    /// The pointer is over the picture.
    @ObservationIgnored var isPointedAt = false
    /// A file of the library that plays over the picture.
    var film: AVPlayer?
    /// Shows the picture without these effects, and without any effect of these clips, to compare: set while a button is held.
    var bypass: Set<ID> = []
    /// Text being typed on the picture.
    var typing: ID?
    /// The drawn shape whose points show on the picture instead of its frame.
    var shaping: ID?
    /// Set to pick a color from the picture: the next click hands it over (nil when Escape is pressed).
    @ObservationIgnored private(set) var picked: ((RGBA?) -> Void)?
    private(set) var picking = false
    func pick(_ done: @escaping (RGBA?) -> Void) { picked?(nil); picked = done; picking = true }
    func endPick(_ c: RGBA?) { let f = picked; picked = nil; picking = false; f?(c) }
}

/// What the panels show.
@MainActor @Observable
final class PanelState {
    enum Library: String, CaseIterable {
        case media, effects, transitions, titles, motion, looks
        var symbol: String {
            switch self {
            case .media: return "photo.on.rectangle.angled"
            case .effects: return "wand.and.stars"
            case .transitions: return "rectangle.righthalf.inset.filled.arrow.right"
            case .titles: return "textformat"
            case .motion: return "point.topleft.down.to.point.bottomright.curvepath"
            case .looks: return "camera.filters"
            }
        }
        var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        /// Goes there, with ⌘.
        var key: String { String((Library.allCases.firstIndex(of: self) ?? 0) + 1) }
    }
    var library = Library(rawValue: Saved.text("library", "media")) ?? .media { didSet { Saved.set("library", library.rawValue) } }
    var showLibrary = Saved.bool("showLibrary", true) { didSet { Saved.set("showLibrary", showLibrary) } }
    var showInspector = Saved.bool("showInspector", true) { didSet { Saved.set("showInspector", showInspector) } }
    /// The curve editor under the timeline.
    var showCurves = false
    var curvesSpeed = Saved.bool("curvesSpeed", false) { didSet { Saved.set("curvesSpeed", curvesSpeed) } }
    var showExport = false
    enum Settings: String, CaseIterable { case general, playback, agents, storage, about }
    var settings = Settings.general
    var showSettings = false
    /// Goes up when ⌘F asks for the library's search field.
    private(set) var finds = 0
    func find() { showLibrary = true; finds += 1 }
    /// The project's name in the top bar is being typed.
    var renaming = false
    /// A title was just added, and its words come next: the inspector puts the cursor into its first line, and takes this back.
    var writes = false
    /// The setting whose expression somebody asked for on the timeline: the inspector opens it, and takes this back.
    var expression: PropRef?

    /// What lies over the window. There is only ever one of them, so opening one closes the other.
    enum Over: String { case palette, shortcuts, tour, captions, agents, history, exports, custom
        /// These take the keyboard, so the menus' shortcuts rest while they are open. The others are bubbles the work goes on around.
        var isModal: Bool { [.palette, .shortcuts, .tour, .captions].contains(self) }
    }
    var over: Over?
    /// The history opens at the earlier versions.
    var toVersions = false
    /// Whether the agents panel shows how to connect one. By itself it does only as long as no agent has done anything.
    var connecting: Bool?
    var showAgents: Bool { get { over == .agents } set { if newValue { over = .agents } else if over == .agents { over = nil } } }
    func toggle(_ o: Over) { over = over == o ? nil : o }
    /// Something to answer before anything else goes on.
    var question: Question?
    /// The window rests, darkened, behind what lies over it.
    var dimmed: Bool { question != nil || over?.isModal ?? false }
}

/// "Move “Harbor Nights” to the Trash?"
struct Question {
    var title: String
    var text: String
    var button: String
    /// What the button says that changes nothing. Empty when there is nothing to decide.
    var cancel = "Cancel"
    var danger = false
    /// A third way out besides Cancel, on the left.
    struct Other { let button: String; var danger = true; let action: @MainActor () -> Void }
    var other: Other?
    let action: @MainActor () -> Void
}

/// Small choices that last between launches. (Test runs, of the driver and of the test suites, neither see nor change them.)
@MainActor
enum Saved {
    static let testing = CommandLine.arguments.contains { $0 == "--drive" || $0.contains(".xctest") }
    private static var memory: [String: Any] = [:]
    private static func get(_ k: String) -> Any? { testing ? memory[k] : UserDefaults.standard.object(forKey: k) }
    static func bool(_ k: String, _ fallback: Bool) -> Bool { get(k) as? Bool ?? fallback }
    static func number(_ k: String, _ fallback: Double) -> Double { get(k) as? Double ?? fallback }
    static func text(_ k: String, _ fallback: String) -> String { get(k) as? String ?? fallback }
    static func list(_ k: String) -> [String] { get(k) as? [String] ?? [] }
    static func set(_ k: String, _ v: Any?) { if testing { memory[k] = v } else { UserDefaults.standard.set(v, forKey: k) } }
    /// What was chosen while the app had its old name comes along, once. What was chosen since then stays.
    static func carryOver(from old: String = OldName.id, to d: UserDefaults = .standard, as id: String? = Bundle.main.bundleIdentifier) {
        guard let id, d.object(forKey: "carriedOver") == nil else { return }
        let has = d.persistentDomain(forName: id) ?? [:]
        for (k, v) in d.persistentDomain(forName: old) ?? [:] where has[k] == nil { d.set(v, forKey: k) }
        d.set(true, forKey: "carriedOver")
    }
    /// Writes them down now, for when the app may not get to it.
    static func keep() { if !testing { UserDefaults.standard.synchronize() } }
    /// Where views keep their own layout (split views, windows): nil in tests.
    static func autosave(_ name: String) -> String? { testing ? nil : name }
}
