import CoreGraphics
import CoreText
import Foundation
import VFXCore

/// Pictures of an edit in one image, for people and for AI agents that check their work with it.
extension Exporter {
    /// Frames of a composition side by side with their times and what is on screen.
    /// - Parameters:
    ///   - columns: 0 picks the number that makes the pictures as large as they can be without the sheet getting tall.
    ///   - width: of the whole sheet. 1600 shows an AI model all it can see.
    public static func contactSheet(_ project: Project, comp: ID? = nil, times: [Double], columns: Int, width: Int, engine: RenderEngine) throws -> CGImage {
        guard let c = project.comp(comp ?? project.main) else { throw CommandError("There is no composition “\(comp ?? "")”.") }
        guard !times.isEmpty else { throw CommandError("A contact sheet needs at least one time.") }
        let last = max(0, c.duration - c.frame)
        let groups = times.map { t in Sheet.Group(title: nil, cells: [Sheet.Cell(time: t.clamped(0, last), label: TimeText.clock(t.clamped(0, last)), names: shown(c, at: t.clamped(0, last)))]) }
        return try Sheet(project, c, groups, slots: 1, columns: columns, width: width, engine).image()
    }

    /// Times spread evenly over a composition (or a part of it), each in the middle of its share.
    public static func sheetTimes(_ c: Comp, count: Int, from: Double? = nil, to: Double? = nil) -> [Double] {
        let a = (from ?? c.rangeIn ?? 0).clamped(0, c.duration), b = (to ?? c.rangeOut ?? c.duration).clamped(a, max(a, c.duration)), n = max(1, count)
        return (0..<n).map { c.rate.time(ofFrame: c.rate.frame(at: a + (b - a) * (Double($0) + 0.5) / Double(n))) }
    }

    /// A place where the picture changes from one clip to another.
    public struct Cut: Sendable, Hashable {
        /// The first frame of the new picture, or the middle of a transition.
        public let time: Double
        /// The names of the clips before and after; empty when there is nothing.
        public let from: String
        public let to: String
        /// The transition there, and where it starts and ends.
        public let transition: String?
        public let start: Double
        public let end: Double
    }

    /// The cuts of a composition, in order. Titles and shapes only count when there is nothing else.
    public static func cuts(_ project: Project, comp: ID? = nil) -> [Cut] {
        guard let c = project.comp(comp ?? project.main) else { return [] }
        let half = c.frame / 2, visual = c.clips.filter { $0.enabled && $0.kind.isVisual && $0.kind != .adjustment && !c.lane($0.lane).hidden }
        let pictures = visual.filter { $0.kind != .text && $0.kind != .shape }, clips = pictures.isEmpty ? visual : pictures
        let windows = Timeline.transitions(c)
        var out: [Cut] = []
        for t in clips.flatMap({ [$0.start, $0.end] }).sorted() where t > half && t < c.duration - half {
            if let l = out.last, t - l.time < half { continue }
            let old = clips.filter { abs($0.end - t) < half }, new = clips.filter { abs($0.start - t) < half }
            let w = windows.first { w in w.end > w.start && (old.contains { $0.id == w.from } || new.contains { $0.id == w.to }) && t > w.start - half && t < w.end + half }
            func top(_ list: [Clip]) -> String { list.max { $0.lane < $1.lane }.map(name) ?? "" }
            out.append(Cut(time: t, from: top(old), to: top(new), transition: w?.transition.type, start: w?.start ?? t, end: w?.end ?? t))
        }
        return out
    }

    /// The last frame before and the first frame after each cut, and the middle of transitions: shows flashes, gaps and jumps.
    /// `from` and `to` show a part; without them the first `most` cuts are shown.
    public static func cutSheet(_ project: Project, comp: ID? = nil, from: Double = 0, to: Double = .infinity, most: Int = 24, columns: Int = 0, width: Int = 1600, engine: RenderEngine) throws -> CGImage {
        guard let c = project.comp(comp ?? project.main) else { throw CommandError("There is no composition “\(comp ?? "")”.") }
        let all = cuts(project, comp: comp).enumerated().filter { $1.time >= from && $1.time <= to }.prefix(max(1, most))
        guard !all.isEmpty else { throw CommandError("“\(c.name)” has no cuts there: nothing changes from one clip to another.") }
        let last = max(0, c.duration - c.frame)
        let groups = all.map { i, cut -> Sheet.Group in
            func cell(_ t: Double) -> Sheet.Cell { let x = t.clamped(0, last); return Sheet.Cell(time: x, label: TimeText.clock(x), names: "") }
            var cells = [cell(cut.start - c.frame), cell(cut.end)]
            if cut.transition != nil { cells.insert(cell((cut.start + cut.end) / 2), at: 1) }
            let how = cut.transition.map { ", \($0) \((cut.end - cut.start).short) s" } ?? ""
            return Sheet.Group(title: "Cut \(i + 1): \(cut.from.isEmpty ? "nothing" : cut.from) → \(cut.to.isEmpty ? "nothing" : cut.to)\(how)", cells: cells)
        }
        return try Sheet(project, c, groups, slots: groups.map(\.cells.count).max() ?? 2, columns: columns, width: width, engine).image()
    }

    private static func name(_ k: Clip) -> String { k.name.isEmpty ? k.id : k.name }

    /// What is on screen, front to back.
    private static func shown(_ c: Comp, at t: Double) -> String {
        c.clips.filter { $0.enabled && $0.kind.isVisual && $0.contains(t) && !c.lane($0.lane).hidden }.sorted { $0.lane > $1.lane }.map(name).joined(separator: ", ")
    }
}

/// Draws the sheets: groups of pictures in a grid.
private struct Sheet {
    struct Cell { let time: Double; let label: String; let names: String }
    struct Group { let title: String?; let cells: [Cell] }

    let project: Project
    let comp: Comp
    let groups: [Group]
    /// Pictures side by side in a group.
    let slots: Int
    let width: Int
    let engine: RenderEngine
    let columns: Int

    private static let font: Void = Fonts.register(Places.resources)
    private static let back = RGBA(hex: 0x17191C), text = RGBA(hex: 0xDADDE0), quiet = RGBA(hex: 0x8B9198)

    init(_ p: Project, _ c: Comp, _ g: [Group], slots: Int, columns: Int, width: Int, _ e: RenderEngine) {
        project = p; comp = c; groups = g; self.slots = slots; engine = e
        self.width = max(120, min(8192, width))
        var n = min(columns, g.count)
        if n < 1 {
            n = 1
            while n < g.count, Sheet.Layout(self.width, n, slots, g, c).height > self.width * 11 / 10 { n += 1 }
        }
        self.columns = n
        _ = Sheet.font
    }

    /// Where everything goes.
    struct Layout {
        let gap: Int, picture: (w: Int, h: Int), size: Double, line: Int, title: Int, rows: Int, step: (x: Int, y: Int), height: Int

        init(_ width: Int, _ columns: Int, _ slots: Int, _ groups: [Group], _ c: Comp) {
            gap = max(4, width / 130)
            let group = (width - gap * (columns + 1)) / columns
            let w = max(8, (group - gap / 2 * (slots - 1)) / slots), h = max(4, Int((Double(w) * Double(c.height) / Double(max(1, c.width))).rounded()))
            picture = (w, h)
            size = (Double(w) / 20).clamped(10, 22)
            line = Int((size * 1.6).rounded(.up))
            title = groups.contains { $0.title != nil } ? line : 0
            rows = (groups.count + columns - 1) / columns
            step = (group + gap, title + h + line + gap)
            height = rows * step.y + gap
        }
    }

    func image() throws -> CGImage {
        let l = Layout(width, columns, slots, groups, comp)
        guard l.height <= 16384, let c = Drawing.canvas(width, l.height) else { throw CommandError("The sheet would be too large. Show fewer pictures or more columns.") }
        c.setFillColor(Drawing.color(Sheet.back))
        c.fill(CGRect(x: 0, y: 0, width: width, height: l.height))
        let scale = Double(l.picture.w) / Double(max(1, comp.width))
        for (i, g) in groups.enumerated() {
            let x = l.gap + i % columns * l.step.x, y = l.gap + i / columns * l.step.y
            if let t = g.title { write([(t, Sheet.text, 650)], x, y, l.step.x - l.gap, l, c) }
            for (k, cell) in g.cells.enumerated() {
                let px = x + k * (l.picture.w + l.gap / 2), py = y + l.title
                let picture = try engine.image(project, comp: comp.id, at: cell.time, scale: scale).image
                c.saveGState()
                c.translateBy(x: CGFloat(px), y: CGFloat(py + l.picture.h))
                c.scaleBy(x: 1, y: -1)
                c.draw(picture, in: CGRect(x: 0, y: 0, width: l.picture.w, height: l.picture.h))
                c.restoreGState()
                write([(cell.label, Sheet.text, 600), (cell.names.isEmpty ? "" : "   " + cell.names, Sheet.quiet, 450)], px, py + l.picture.h, l.picture.w, l, c)
            }
        }
        guard let i = c.makeImage() else { throw CommandError("The sheet couldn't be drawn.") }
        return i
    }

    /// One line of text, shortened with “…” when it doesn't fit.
    private func write(_ parts: [(String, RGBA, Double)], _ x: Int, _ y: Int, _ width: Int, _ l: Layout, _ c: CGContext) {
        let s = NSMutableAttributedString()
        func piece(_ t: String, _ color: RGBA, _ weight: Double) -> NSAttributedString {
            NSAttributedString(string: t, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): Fonts.font("Archivo", size: l.size, weight: weight), NSAttributedString.Key(kCTForegroundColorAttributeName as String): Drawing.color(color)])
        }
        for p in parts { s.append(piece(p.0, p.1, p.2)) }
        let full = CTLineCreateWithAttributedString(s), dots = CTLineCreateWithAttributedString(piece("…", parts.last?.1 ?? Sheet.text, 450))
        let line = CTLineCreateTruncatedLine(full, Double(width), .end, dots) ?? full
        var up: CGFloat = 0, down: CGFloat = 0
        CTLineGetTypographicBounds(line, &up, &down, nil)
        c.textPosition = CGPoint(x: Double(x), y: Double(y) + (Double(l.line) - Double(up + down)) / 2 + Double(up))
        CTLineDraw(line, c)
    }
}
