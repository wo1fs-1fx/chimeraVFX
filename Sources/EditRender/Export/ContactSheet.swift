import CoreGraphics
import CoreText
import EditCore
import Foundation

/// Pictures of an edit in one image, for people and for AI agents that check their work with it.
extension Exporter {
    /// Frames of a composition side by side with their times and what is on screen.
    /// - Parameters:
    ///   - width: of the whole sheet.
    ///   - problems: hears what couldn't be drawn as it should, by the id of a clip or effect.
    public static func contactSheet(_ project: Project, comp: ID? = nil, times: [Double], columns: Int, width: Int, engine: RenderEngine, problems: ([ID: String]) -> Void = { _ in }) throws -> CGImage {
        guard let c = project.comp(comp ?? project.main) else { throw CommandError("There is no composition “\(comp ?? "")”. This project has: \(project.comps.map(\.id).joined(separator: ", ")).") }
        guard !times.isEmpty else { throw CommandError("A contact sheet needs at least one time.") }
        let last = max(0, c.duration - c.frame), clips = visible(c)
        let cells = times.map { t -> Sheet.Cell in
            let x = t.clamped(0, last), names = clips.filter { $0.contains(x) }.sorted { $0.lane > $1.lane }.map { $0.name.isEmpty ? $0.id : $0.name }
            return Sheet.Cell(time: x, names: names.joined(separator: ", "))
        }
        return try Sheet(project, c, cells, columns: columns, width: width, engine).image(problems)
    }

    /// The clips the compositor draws.
    public static func visible(_ c: Comp) -> [Clip] {
        let mattes = Set(c.clips.compactMap { $0.matte?.clip }), solo = c.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
        return c.clips.filter { $0.enabled && $0.kind.isVisual && !mattes.contains($0.id) && !c.lane($0.lane).hidden && (!solo || $0.solo) }
    }
}

/// Draws the sheet: pictures in rows, each with a line of text below it.
private struct Sheet {
    struct Cell { let time: Double; let names: String }

    private let project: Project
    private let comp: Comp
    private let cells: [Cell]
    private let engine: RenderEngine
    // Where everything goes.
    private let width: Int, height: Int, columns: Int, gap: Int, w: Int, h: Int, size: Double, line: Int

    private static let font: Void = Fonts.register(Places.resources)
    private static let back = RGBA(hex: 0x17191C), text = RGBA(hex: 0xDADDE0), quiet = RGBA(hex: 0x8B9198)

    init(_ p: Project, _ c: Comp, _ list: [Cell], columns n: Int, width total: Int, _ e: RenderEngine) {
        project = p; comp = c; cells = list; engine = e
        width = max(120, min(8192, total))
        columns = max(1, n)
        gap = max(4, width / 100)
        w = max(8, (width - gap * (columns + 1)) / columns)
        h = max(4, Int((Double(w) * Double(c.height) / Double(max(1, c.width))).rounded()))
        size = (Double(w) / 20).clamped(10, 22)
        line = Int((size * 1.6).rounded(.up))
        height = (list.count + columns - 1) / columns * (h + line + gap) + gap
        _ = Sheet.font
    }

    func image(_ problems: ([ID: String]) -> Void) throws -> CGImage {
        guard height <= 16384, let c = Drawing.canvas(width, height) else { throw CommandError("The sheet would be too tall. Show fewer pictures or more columns.") }
        c.setFillColor(Drawing.color(Sheet.back))
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = Double(w) / Double(max(1, comp.width))
        for (i, cell) in cells.enumerated() {
            let x = gap + i % columns * (w + gap), y = gap + i / columns * (h + line + gap)
            let (picture, lacks) = try engine.image(project, comp: comp.id, at: cell.time, scale: scale)
            problems(lacks)
            c.saveGState()
            c.translateBy(x: CGFloat(x), y: CGFloat(y + h))
            c.scaleBy(x: 1, y: -1)
            c.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
            c.restoreGState()
            write([(TimeText.plain(cell.time), Sheet.text, 600), (cell.names.isEmpty ? "" : "   " + cell.names, Sheet.quiet, 450)], x, y + h, c)
        }
        guard let i = c.makeImage() else { throw CommandError("The sheet couldn't be drawn.") }
        return i
    }

    /// One line of text, shortened with “…” when it doesn't fit.
    private func write(_ parts: [(String, RGBA, Double)], _ x: Int, _ y: Int, _ c: CGContext) {
        func piece(_ t: String, _ color: RGBA, _ weight: Double) -> NSAttributedString {
            NSAttributedString(string: t, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): Fonts.font("Archivo", size: size, weight: weight), NSAttributedString.Key(kCTForegroundColorAttributeName as String): Drawing.color(color)])
        }
        let s = NSMutableAttributedString()
        for p in parts { s.append(piece(p.0, p.1, p.2)) }
        let full = CTLineCreateWithAttributedString(s), dots = CTLineCreateWithAttributedString(piece("…", Sheet.quiet, 450))
        let row = CTLineCreateTruncatedLine(full, Double(w), .end, dots) ?? full
        var up: CGFloat = 0, down: CGFloat = 0
        CTLineGetTypographicBounds(row, &up, &down, nil)
        c.textPosition = CGPoint(x: Double(x), y: Double(y) + (Double(line) - Double(up + down)) / 2 + Double(up))
        CTLineDraw(row, c)
    }
}
