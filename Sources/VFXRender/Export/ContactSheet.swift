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
        let c = try find(project, comp)
        guard !times.isEmpty else { throw CommandError("A contact sheet needs at least one time.") }
        let last = max(0, c.duration - c.frame), clips = visible(c)
        let groups = times.map { t -> Sheet.Group in
            let x = t.clamped(0, last), names = clips.filter { $0.contains(x) }.sorted { $0.lane > $1.lane }.map(name)
            return Sheet.Group(title: nil, cells: [Sheet.Cell(time: x, label: TimeText.clock(x), names: names.joined(separator: ", "))])
        }
        return try Sheet(project, c, groups, columns: columns, width: width, engine).image()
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
        /// The names of the clips in front before and after; empty when there is nothing.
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
        let half = c.frame / 2, all = visible(c).filter { $0.kind != .adjustment }
        let pictures = all.filter { $0.kind != .text && $0.kind != .shape }, clips = pictures.isEmpty ? all : pictures
        let windows = Timeline.transitions(c).filter { $0.end > $0.start }
        func top(_ list: [Clip]) -> Clip? { list.max { $0.lane < $1.lane } }
        var out: [Cut] = []
        for t in clips.flatMap({ [$0.start, $0.end] }).sorted() where t > half && t < c.duration - half {
            if let l = out.last, t - l.time < half { continue }
            let old = clips.filter { abs($0.end - t) < half }, new = clips.filter { abs($0.start - t) < half }
            var a = top(clips.filter { $0.contains(t - half) }), b = top(clips.filter { $0.contains(t + half) })
            // Something in front stays: the change is behind it.
            if a?.id == b?.id { a = top(old); b = top(new) }
            let w = windows.first { w in (old.contains { $0.id == w.from } || new.contains { $0.id == w.to }) && t > w.start - half && t < w.end + half }
            out.append(Cut(time: t, from: a.map(name) ?? "", to: b.map(name) ?? "", transition: w?.transition.type, start: w?.start ?? t, end: w?.end ?? t))
        }
        return out
    }

    /// The last frame before and the first frame after each cut, and the middle of transitions: shows flashes, gaps and jumps.
    /// - Parameters:
    ///   - from: with `to`, only the cuts in this part.
    ///   - most: only the first ones, so the pictures stay large enough.
    ///   - columns: pictures side by side; 0 picks a number.
    public static func cutSheet(_ project: Project, comp: ID? = nil, from: Double = 0, to: Double = .infinity, most: Int = 24, columns: Int = 0, width: Int = 1600, engine: RenderEngine) throws -> CGImage {
        let c = try find(project, comp), last = max(0, c.duration - c.frame)
        let shown = cuts(project, comp: comp).enumerated().filter { $1.time >= from && $1.time <= to }.prefix(max(1, most))
        guard !shown.isEmpty else { throw CommandError("“\(c.name)” has no cuts there: nothing changes from one clip to another.") }
        let groups = shown.map { i, cut -> Sheet.Group in
            var times = [cut.start - c.frame, cut.end], how = ""
            if let t = cut.transition {
                times.insert((cut.start + cut.end) / 2, at: 1)
                how = ", \(t) \((cut.end - cut.start).short) s"
            }
            let names = [cut.from, cut.to].map { $0.isEmpty ? "nothing" : $0 }.joined(separator: " → ")
            return Sheet.Group(title: "Cut \(i + 1): \(names)\(how)", cells: times.map { Sheet.Cell(time: $0.clamped(0, last), label: TimeText.clock($0.clamped(0, last)), names: "") })
        }
        return try Sheet(project, c, groups, columns: columns, width: width, engine).image()
    }

    private static func find(_ p: Project, _ id: ID?) throws -> Comp {
        guard let c = p.comp(id ?? p.main) else { throw CommandError("There is no composition “\(id ?? "")”. This project has: \(p.comps.map(\.id).joined(separator: ", ")).") }
        return c
    }

    private static func name(_ k: Clip) -> String { k.name.isEmpty ? k.id : k.name }

    /// The clips the compositor draws.
    private static func visible(_ c: Comp) -> [Clip] {
        let mattes = Set(c.clips.compactMap { $0.matte?.clip }), solo = c.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
        return c.clips.filter { $0.enabled && $0.kind.isVisual && !mattes.contains($0.id) && !c.lane($0.lane).hidden && (!solo || $0.solo) }
    }
}

/// Draws the sheets: groups of pictures, as many side by side as fit.
private struct Sheet {
    struct Cell { let time: Double; let label: String; let names: String }
    struct Group { let title: String?; let cells: [Cell] }

    private let project: Project
    private let comp: Comp
    private let groups: [Group]
    private let engine: RenderEngine
    private let width: Int
    private let layout: Layout

    private static let font: Void = Fonts.register(Places.resources)
    private static let back = RGBA(hex: 0x17191C), panel = RGBA(hex: 0x22262B), text = RGBA(hex: 0xDADDE0), quiet = RGBA(hex: 0x8B9198)

    init(_ p: Project, _ c: Comp, _ g: [Group], columns: Int, width w: Int, _ e: RenderEngine) {
        project = p; comp = c; groups = g; engine = e
        width = max(120, min(8192, w))
        let least = g.map(\.cells.count).max() ?? 1, most = g.reduce(0) { $0 + $1.cells.count }
        var l = Layout(width, max(least, columns), g, c)
        if columns < 1 { while l.columns < most, l.height > width * 11 / 10 { l = Layout(width, l.columns + 1, g, c) } }
        layout = l
        _ = Sheet.font
    }

    /// Where everything goes.
    struct Layout {
        let columns: Int, gap: Int, w: Int, h: Int, size: Double, line: Int, title: Int
        /// The row and column each group starts at.
        private(set) var places: [(row: Int, column: Int)] = []
        private(set) var height = 0

        init(_ width: Int, _ columns: Int, _ groups: [Group], _ c: Comp) {
            self.columns = columns
            gap = max(4, width / 100)
            w = max(8, (width - gap * (columns + 1)) / columns)
            h = max(4, Int((Double(w) * Double(c.height) / Double(max(1, c.width))).rounded()))
            size = (Double(w) / 20).clamped(10, 22)
            line = Int((size * 1.6).rounded(.up))
            title = groups.contains { $0.title != nil } ? line : 0
            var row = 0, column = 0
            for g in groups {
                if column > 0, column + g.cells.count > columns { row += 1; column = 0 }
                places.append((row, column))
                column += g.cells.count
            }
            height = (row + 1) * (title + h + line + gap) + gap
        }

        func corner(_ group: Int) -> (x: Int, y: Int) { (gap + places[group].column * (w + gap), gap + places[group].row * (title + h + line + gap)) }
    }

    func image() throws -> CGImage {
        let l = layout
        guard l.height <= 16384, let c = Drawing.canvas(width, l.height) else { throw CommandError("The sheet would be too tall. Show fewer pictures or more columns.") }
        c.setFillColor(Drawing.color(Sheet.back))
        c.fill(CGRect(x: 0, y: 0, width: width, height: l.height))
        let scale = Double(l.w) / Double(max(1, comp.width))
        for (i, g) in groups.enumerated() {
            let (x, y) = l.corner(i)
            if let t = g.title {
                // What belongs together lies on one panel.
                let all = g.cells.count * (l.w + l.gap) - l.gap, edge = Double(l.gap) * 0.36
                c.setFillColor(Drawing.color(Sheet.panel))
                c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: all, height: l.title + l.h + l.line).insetBy(dx: -edge, dy: -edge), cornerWidth: edge, cornerHeight: edge, transform: nil))
                c.fillPath()
                write([(t, Sheet.text, 650)], x, y, all, c)
            }
            for (k, cell) in g.cells.enumerated() {
                let px = x + k * (l.w + l.gap), py = y + l.title
                let picture = try engine.image(project, comp: comp.id, at: cell.time, scale: scale).image
                c.saveGState()
                c.translateBy(x: CGFloat(px), y: CGFloat(py + l.h))
                c.scaleBy(x: 1, y: -1)
                c.draw(picture, in: CGRect(x: 0, y: 0, width: l.w, height: l.h))
                c.restoreGState()
                write([(cell.label, Sheet.text, 600), (cell.names.isEmpty ? "" : "   " + cell.names, Sheet.quiet, 450)], px, py + l.h, l.w, c)
            }
        }
        guard let i = c.makeImage() else { throw CommandError("The sheet couldn't be drawn.") }
        return i
    }

    /// One line of text, shortened with “…” when it doesn't fit.
    private func write(_ parts: [(String, RGBA, Double)], _ x: Int, _ y: Int, _ width: Int, _ c: CGContext) {
        let s = NSMutableAttributedString()
        func piece(_ t: String, _ color: RGBA, _ weight: Double) -> NSAttributedString {
            NSAttributedString(string: t, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): Fonts.font("Archivo", size: layout.size, weight: weight), NSAttributedString.Key(kCTForegroundColorAttributeName as String): Drawing.color(color)])
        }
        for p in parts { s.append(piece(p.0, p.1, p.2)) }
        let full = CTLineCreateWithAttributedString(s), dots = CTLineCreateWithAttributedString(piece("…", parts.last?.1 ?? Sheet.text, 450))
        let line = CTLineCreateTruncatedLine(full, Double(width), .end, dots) ?? full
        var up: CGFloat = 0, down: CGFloat = 0
        CTLineGetTypographicBounds(line, &up, &down, nil)
        c.textPosition = CGPoint(x: Double(x), y: Double(y) + (Double(layout.line) - Double(up + down)) / 2 + Double(up))
        CTLineDraw(line, c)
    }
}
