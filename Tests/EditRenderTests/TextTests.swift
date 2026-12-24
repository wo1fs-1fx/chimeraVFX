import CoreGraphics
import CoreText
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Testing

/// Single clips on a clear background.
private struct Stage {
    let engine: RenderEngine
    init() { EffectLibrary.install(); engine = RenderEngine() }

    func project(_ kind: ClipKind, _ props: [String: Value], _ w: Int, _ h: Int, keys: [String: [Keyframe]] = [:]) -> Project {
        var c = Clip(id: "c", kind: kind, name: "c", lane: 1, start: 0, duration: 10)
        for (k, v) in props { c.props[k] = Prop(v) }
        for (k, v) in keys { c.props[k]?.keys = v }
        var p = Project(id: "t", name: "T", width: w, height: h, fps: 30)
        p.edit("main") { $0.clips = [c] }
        return p
    }
    /// The settings as the drawing code gets them.
    func values(_ kind: ClipKind, _ props: [String: Value]) -> ParamValues {
        let p = project(kind, props, 100, 100)
        return Evaluator(project: p, comp: p.mainComp).values(p.mainComp.clips[0], at: 0)
    }
    func shot(_ kind: ClipKind, _ props: [String: Value], _ w: Int = 400, _ h: Int = 200, scale: Double = 1) throws -> Shot {
        let o = try engine.render(project(kind, props, w, h), at: 0, scale: scale, transparent: true)
        #expect(o.problems.isEmpty, "\(o.problems)")
        let s = Shot(o.texture)
        s.save("\(kind.rawValue) \(props.map { "\($0.key)=\($0.value.text)" }.sorted().joined(separator: " ").prefix(120)) @\(scale)")
        return s
    }
}

private extension Shot {
    /// Calls back with every pixel's place and alpha. Written for debug builds, where plain loops are slow.
    func each(_ rows: Range<Int>? = nil, _ f: (_ x: Int, _ y: Int, _ alpha: Int) -> Void) {
        data.withUnsafeBufferPointer { p in
            var y = max(0, rows?.lowerBound ?? 0)
            while y < min(h, rows?.upperBound ?? h) {
                var x = 0, i = y * w * 4 + 3
                while x < w { if p[i] != 0 { f(x, y, Int(p[i])) }; x += 1; i += 4 }
                y += 1
            }
        }
    }
    func alpha(_ x: Int, _ y: Int) -> Int { x >= 0 && y >= 0 && x < w && y < h ? Int(data[(y * w + x) * 4 + 3]) : 0 }
    /// Covered area in pixels.
    var area: Double { area(CGRect(x: 0, y: 0, width: w, height: h)) }
    func area(_ r: CGRect) -> Double {
        var sum = 0
        let x = Int(r.minX)..<Int(r.maxX)
        each(Int(r.minY)..<Int(r.maxY)) { if x.contains($0) { sum += $2 } }
        return Double(sum) / 255
    }
    var isClear: Bool { var most = 0; each { most = max(most, $2) }; return most < 2 }
    /// Everything that is covered, by fractions of a pixel: an edge pixel counts for as much as it is covered.
    var ink: CGRect { ink(rows: 0..<h) }
    func ink(rows r: Range<Int>) -> CGRect {
        var columns = [Int](repeating: 0, count: w), rows = [Int](repeating: 0, count: h)
        each(r) { columns[$0] = max(columns[$0], $2); rows[$1] = max(rows[$1], $2) }
        func ends(_ a: [Int]) -> (Double, Double)? {
            guard let i = a.firstIndex(where: { $0 > 6 }), let j = a.lastIndex(where: { $0 > 6 }) else { return nil }
            return (Double(i + 1) - Double(a[i]) / 255, Double(j) + Double(a[j]) / 255)
        }
        guard let x = ends(columns), let y = ends(rows) else { return .null }
        return CGRect(x: x.0, y: y.0, width: x.1 - x.0, height: y.1 - y.0)
    }
    /// The middle of all that is covered.
    var middle: Vec2 {
        var sx = 0, sy = 0, s = 0
        each { sx += $2 * (2 * $0 + 1); sy += $2 * (2 * $1 + 1); s += $2 }
        return Vec2(Double(sx) / Double(max(2 * s, 1)), Double(sy) / Double(max(2 * s, 1)))
    }
    /// The largest difference between two pictures in any channel, and the mean one.
    func difference(_ o: Shot) -> (worst: Int, mean: Double) {
        guard o.w == w, o.h == h else { return (255, 255) }
        if data == o.data { return (0, 0) }
        var worst = 0, sum = 0
        data.withUnsafeBufferPointer { a in o.data.withUnsafeBufferPointer { b in
            var i = 0
            while i < a.count { if a[i] != b[i] { let d = abs(Int(a[i]) - Int(b[i])); worst = max(worst, d); sum += d }; i += 1 }
        } }
        return (worst, Double(sum) / Double(data.count))
    }
    /// Half as large, every pixel the mean of four.
    var halved: Shot {
        var d = [UInt8](repeating: 0, count: w / 2 * (h / 2) * 4)
        data.withUnsafeBufferPointer { p in
            for y in 0..<h / 2 { for x in 0..<w / 2 { for c in 0..<4 {
                let i = (2 * y * w + 2 * x) * 4 + c, sum = Int(p[i]) + Int(p[i + 4]) + Int(p[i + w * 4]) + Int(p[i + w * 4 + 4])
                d[(y * (w / 2) + x) * 4 + c] = UInt8((sum + 2) / 4)
            } } }
        }
        return Shot(w: w / 2, h: h / 2, data: d)
    }
    init(w: Int, h: Int, data: [UInt8]) { self.w = w; self.h = h; self.data = data }

    /// For looking at what the tests see: writes a PNG when EDIT_TEST_PICTURES names a folder.
    func save(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["EDIT_TEST_PICTURES"] else { return }
        var d = data
        let c = d.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage() }
        if let c { try? RenderEngine.write(c, to: URL(fileURLWithPath: folder).appendingPathComponent(name.replacingOccurrences(of: "/", with: ":").replacingOccurrences(of: "\n", with: "⏎") + ".png")) }
    }
}

private func near(_ a: Double, _ b: Double, _ by: Double) -> Bool { abs(a - b) <= by }

@Suite(.serialized) struct TextTests {
    private let stage = Stage()
    private func shot(_ text: String, _ p: [String: Value] = [:], _ w: Int = 400, _ h: Int = 200, scale: Double = 1) throws -> Shot {
        try stage.shot(.text, ["text": .text(text)].merging(p) { $1 }, w, h, scale: scale)
    }
    private func values(_ text: String, _ p: [String: Value] = [:]) -> ParamValues { stage.values(.text, ["text": .text(text)].merging(p) { $1 }) }

    // MARK: Letters at rest

    /// Our letters against Core Text's own, drawn eight times as large and shrunk.
    @Test func lettersAreWhereCoreTextPutsThem() throws {
        for (font, text) in [("Archivo", "Avatars & Wages 12"), ("Times New Roman", "fjord Ångström"), ("Helvetica Neue", "Quick")] {
            let p: [String: Value] = ["font": .text(font), "weight": 400, "size": 30], v = values(text, p), w = 320, h = 56, s = try shot(text, p, w, h)
            let f = CTFontCreateWithFontDescriptor(TextFonts.choose(font, weight: 400, width: 100, italic: false).descriptor, 30, nil)
            let set = NSMutableAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
            // Our own font gets a little more between its words.
            let gap = ClipProps.wordSpace(ours: font == "Archivo", weight: 400, width: 100, tracking: 0) * 0.3
            for (i, unit) in text.utf16.enumerated() where unit == 0x20 { set.addAttribute(NSAttributedString.Key(kCTKernAttributeName as String), value: gap, range: NSRange(location: i, length: 1)) }
            let line = CTLineCreateWithAttributedString(set)
            let k = 8, g = try #require(CGContext(data: nil, width: w * k, height: h * k, bitsPerComponent: 8, bytesPerRow: w * k, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil), first = try #require(TextLayout.of(v).lines.first)
            g.setFillColor(gray: 1, alpha: 1)
            g.setAllowsFontSmoothing(false)
            g.scaleBy(x: CGFloat(k), y: CGFloat(k))
            g.textPosition = CGPoint(x: Double(w) / 2 - width / 2, y: Double(h) - (Double(h) / 2 - TextDrawing.size(v).y / 2 + first.baseline))
            CTLineDraw(line, g)
            let big = UnsafePointer(try #require(g.data).assumingMemoryBound(to: UInt8.self))
            var sum = 0, area = 0, y = 0
            while y < h {
                var x = 0
                while x < w {
                    var mean = 0, j = 0
                    while j < k * k { mean += Int(big[(y * k + j / k) * w * k + x * k + j % k]); j += 1 }
                    let ours = s.alpha(x, y)
                    sum += abs(mean / (k * k) - ours)
                    area += ours
                    x += 1
                }
                y += 1
            }
            // Core Text rounds the places of letters to parts of its pixels, so a little is left; the larger it draws, the less.
            #expect(area > 100_000 && Double(sum) / Double(area) < 0.08, "\(font): \(sum) of \(area)")
        }
    }

    /// Heavy or tight letters don't run into the next word, and titles are measured just as they are set.
    @Test func wordsStayApart() throws {
        for (weight, width, tracking) in [(800.0, 100.0, -2.0), (900, 75, 0), (400, 100, 5), (700, 125, -4)] {
            let p: [String: Value] = ["weight": .number(weight), "width": .number(width), "tracking": .number(tracking), "size": 100]
            func wide(_ t: String) throws -> Double { try #require(TextLayout.of(values(t, p)).lines.first).width }
            let gap = try wide("TOOK ME") - wide("TOOK") - wide("ME")
            #expect(gap > 19, "\(Int(gap)) at weight \(Int(weight))")
            let measured = Ruler("TOOK ME", Face(weight, width: width, tracking: tracking)).lines()[0], set = try wide("TOOK ME")
            #expect(abs(measured - set) < 1, "\(measured) and \(set) at weight \(Int(weight))")
        }
    }

    /// Kerning pulls letters together that lean away from each other, but not the words of a line: "THANK YOU" stays two of them.
    @Test func kerningKeepsWordsApart() throws {
        for (weight, width, tracking) in [(400.0, 100.0, 0.0), (500, 100, 0), (700, 100, -1.5), (900, 75, 0), (800, 125, 3)] {
            let p: [String: Value] = ["weight": .number(weight), "width": .number(width), "tracking": .number(tracking), "size": 100]
            func wide(_ t: String) throws -> Double { try #require(TextLayout.of(values(t, p)).lines.first).width }
            func gap(_ a: String, _ b: String) throws -> Double { try wide(a + " " + b) - wide(a) - wide(b) }
            let usual = try gap("HH", "HH")
            for (a, b) in [("KEEP", "YOUR"), ("THANK", "YOU"), ("TOY", "YARD"), ("Thank", "You"), ("OF", "TAPE"), ("A", "V")] {
                let g = try gap(a, b)
                #expect(g > usual * 0.8 && g < usual * 1.02, "\(a) \(b): \(g) of \(usual) at weight \(Int(weight))")
                let measured = Ruler(a + " " + b, Face(weight, width: width, tracking: tracking)).lines()[0], set = try wide(a + " " + b)
                #expect(abs(measured - set) < 1, "\(measured) and \(set)")
            }
        }
        // Another font sets its words as it was made to.
        let p: [String: Value] = ["font": "Helvetica Neue", "weight": 700, "size": 100], text = "THANK YOU"
        let f = CTFontCreateWithFontDescriptor(TextFonts.choose("Helvetica Neue", weight: 700, width: 100, italic: false).descriptor, 100, nil)
        let own = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f])), nil, nil, nil)
        let set = try #require(TextLayout.of(values(text, p)).lines.first).width
        #expect(abs(set - own) < 0.01)
    }

    @Test func shadowsLieUnderTheLetters() throws {
        let plain = try shot("Snow", ["size": 80]), soft = try shot("Snow", ["size": 80, "shadow": 60])
        // Around the letters it is dark, the letters themselves are as they were.
        #expect(soft.area > plain.area * 1.2)
        #expect(soft.ink.width > plain.ink.width + 5)
        #expect(TextDrawing.size(values("Snow", ["size": 80])) == TextDrawing.size(values("Snow", ["size": 80, "shadow": 60])))
    }

    @Test func nothingIsCutOff() throws {
        for (font, text) in [("Zapfino", "fly high"), ("Snell Roundhand", "Jolly gift"), ("Archivo", "Ågjpqy"), ("Times New Roman", "fjf")] {
            for outline in [0.0, 14] {
                let p: [String: Value] = ["font": .text(font), "weight": 400, "size": 90, "strokeWidth": .number(outline), "strokeColor": .text("#FF0000")]
                let s = try shot(text, p, 900, 600), v = values(text, p), size = TextDrawing.size(v)
                let f = CTFontCreateWithFontDescriptor(TextFonts.choose(font, weight: 400, width: 100, italic: false).descriptor, 90, nil)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f]))
                let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds), l = try #require(TextLayout.of(v).lines.first)
                let want = CGRect(x: 450 - size.x / 2 + l.x + b.minX, y: 300 - size.y / 2 + l.baseline - b.maxY, width: b.width, height: b.height).insetBy(dx: -outline, dy: -outline), ink = s.ink
                #expect(near(ink.minX, want.minX, 1) && near(ink.maxX, want.maxX, 1) && near(ink.minY, want.minY, 1) && near(ink.maxY, want.maxY, 1), "\(font) \(outline): \(ink) instead of \(want)")
            }
        }
    }

    @Test func alignment() throws {
        func rows(_ align: String, _ text: String = "HHHHHHHH\nHHH", _ p: [String: Value] = [:]) throws -> [CGRect] {
            let q = ["align": .text(align), "size": 40].merging(p) { $1 } as [String: Value], s = try shot(text, q, 600, 300), v = values(text, q), t = TextLayout.of(v)
            return t.lines.map { l in
                let base = Int(150 - t.size.y / 2 + l.baseline)
                return s.ink(rows: base - 28..<base + 1).offsetBy(dx: -300, dy: 0)
            }
        }
        let l = try rows("left"), r = try rows("right"), c = try rows("center")
        #expect(near(l[0].minX, l[1].minX, 0.1) && l[1].maxX < l[0].maxX - 20)
        #expect(near(r[0].maxX, r[1].maxX, 0.1) && r[1].minX > r[0].minX + 20)
        #expect(near(c[0].midX, c[1].midX, 0.1) && near(c[0].midX, 0, 0.6))
        // Justified: full lines from edge to edge, the last one as it is.
        let j = try rows("justify", "HH HHH HH HHHH HHH HH HHHH HHH H", ["wrap": 420]), left = j.map(\.minX).min() ?? 0
        #expect(j.count > 2 && j.dropLast().allSatisfy { near($0.minX, left, 0.1) && near($0.maxX, -left, 0.2) } && near(j[j.count - 1].minX, left, 0.1), "\(j)")
        #expect(near(left, -210, 5) && j[j.count - 1].maxX < 200)
    }

    /// Spreading letters doesn't push them to one side: not in scripts that are read from the right, nor where letters are written together.
    @Test func spreadLettersStayCentered() throws {
        for text in ["HHHHH", "HH 🎉 HH", "שלום", "مرحبا", "مرحبا بالعالم", "دار", "HH مرحبا"] {
            let natural = try shot(text, ["size": 40], 600, 120).ink
            for tracking in [-6.0, 10, 40] {
                let p: [String: Value] = ["size": 40, "tracking": .number(tracking)], s = try shot(text, p, 600, 120).ink, l = TextLayout.of(values(text, p)).lines[0]
                #expect(near(s.midX, natural.midX, 0.6) && (s.width - natural.width) * tracking > 0, "\(text) \(tracking): \(s) \(natural)")
                #expect(near(l.width - s.width, TextLayout.of(values(text, ["size": 40])).lines[0].width - natural.width, 1), "\(text) \(tracking)")
            }
        }
    }

    @Test func wrapping() {
        let text = "Motion design is the art of letting type move with purpose"
        func lines(_ w: Double, _ text: String = text) -> [TextLayout.Line] { TextLayout.of(values(text, ["wrap": .number(w), "size": 40])).lines }
        #expect(lines(0).count == 1 && lines(400).count > 2 && lines(200).count > lines(400).count)
        for w in [120.0, 200, 333, 400, 640] {
            // Blocks have sizes that divide by four, which keeps them on whole pixels.
            #expect(near(TextDrawing.size(values(text, ["wrap": .number(w), "size": 40])).x, w + 1.5, 1.5))
            #expect(lines(w).allSatisfy { $0.width <= w + 0.01 || $0.range.length < 2 }, "\(w)")
        }
        // Words that are too long are broken, and so is a script without spaces.
        #expect(lines(200, "Donaudampfschifffahrtsgesellschaft").count > 2)
        #expect(lines(200, "東京の夜景はとても美しいです").count > 2)
        // Line breaks people type count, empty lines too.
        #expect(lines(0, "a\n\nb\\nc").count == 4)
    }

    @Test func styles() throws {
        func area(_ p: [String: Value]) throws -> Double { try shot("Hamburg", p.merging(["size": 60]) { $1 }).area }
        func width(_ p: [String: Value], _ text: String = "Hamburg") -> Double { let l = TextLayout.of(values(text, p.merging(["size": 60]) { $1 })).lines; return l.map(\.width).max() ?? 0 }
        let ink = try [100, 300, 400, 550, 700, 900].map { try area(["weight": .number($0)]) }
        #expect(zip(ink, ink.dropFirst()).allSatisfy { $0 < $1 }, "\(ink)")
        #expect(width(["width": 62]) < width(["width": 100]) * 0.8 && width(["width": 125]) > width(["width": 100]) * 1.1)
        #expect(near(width(["tracking": 10], "HHHHH") - width([:], "HHHHH"), 4 * 6, 0.01))
        #expect(width(["case": .text("upper")]) == width([:], "HAMBURG") && width(["case": .text("lower")]) == width([:], "hamburg"))
        // Every family has a face for every weight, and gets heavier.
        for f in ["Helvetica Neue", "Avenir Next", "Georgia", "Menlo"] {
            let thin = try area(["font": .text(f), "weight": 100]), black = try area(["font": .text(f), "weight": 900])
            #expect(thin < black, "\(f)")
        }
        // Slanted: the top of an I is right of its foot, whether the font has italics or not.
        for f in ["Archivo", "Georgia", "Impact"] {
            let s = try shot("I", ["font": .text(f), "italic": .bool(true), "size": 100]), r = s.ink
            func middle(_ y: Double) -> Double { let row = (0..<s.w).map { Double(s.alpha($0, Int(y))) }; return zip(row.indices, row).reduce(0) { $0 + Double($1.0) * $1.1 } / max(1, row.reduce(0, +)) }
            #expect(middle(r.minY + r.height * 0.3) > middle(r.maxY - r.height * 0.3) + 3, "\(f)")
        }
    }

    @Test func gradientsRunAcrossTheBlock() throws {
        let p: [String: Value] = ["color": .text("#FF0000"), "fill2": .text("#0000FF"), "size": 60]
        let down = try shot("IIII\nIIII", p), r = down.ink
        func color(_ s: Shot, _ y: Double, _ x: ClosedRange<Double> = 0...1) -> [Int] {
            let line = Int(r.minY + r.height * y)
            return (Int(r.minX + r.width * x.lowerBound)..<Int(r.minX + r.width * x.upperBound)).map { s.at($0, line) }.max { $0[3] < $1[3] } ?? []
        }
        let top = color(down, 0.02), bottom = color(down, 0.98)
        #expect(top[0] > 245 && top[2] < 10 && bottom[0] < 10 && bottom[2] > 245, "\(top) \(bottom)")
        // The end of the first line is before the middle, the start of the second one behind it.
        #expect(color(down, 0.36)[0] > 140 && color(down, 0.64)[2] > 140)
        let across = try shot("IIII\nIIII", p.merging(["fillAngle": 0]) { $1 })
        #expect(color(across, 0.1, 0...0.1)[0] > 210 && color(across, 0.1, 0.9...1)[2] > 210 && color(across, 0.9, 0...0.1)[0] > 210)
        let up = try shot("IIII\nIIII", p.merging(["fillAngle": -90]) { $1 })
        #expect(color(up, 0.02)[2] > 245 && color(up, 0.98)[0] > 245)
    }

    @Test func outlinesLieOutside() throws {
        let plain = try shot("HO", ["size": 100]), lined = try shot("HO", ["size": 100, "strokeWidth": 8, "strokeColor": .text("#FF0000")]), hollow = try shot("HO", ["size": 100, "strokeWidth": 8, "strokeColor": .text("#FF0000"), "strokeOnly": .bool(true)])
        #expect(near(plain.ink.minX - lined.ink.minX, 8, 0.3) && near(lined.ink.maxY - plain.ink.maxY, 8, 0.3))
        var worst = 0, empty = 0
        plain.each { if $2 == 255 { worst = max(worst, 255 - lined.at($0, $1)[1]); empty = max(empty, hollow.alpha($0, $1)) } }
        #expect(worst == 0 && empty == 0, "letters keep their thickness: \(worst), hollow ones are empty: \(empty)")
        // Hollow without a thickness still shows, and hollow letters have the letters' color, also one that fades into another.
        let red = try shot("HO", ["size": 100, "strokeOnly": .bool(true), "color": .text("#FF0000")]), two = try shot("HO", ["size": 100, "strokeOnly": .bool(true), "strokeWidth": 4, "color": .text("#FF0000"), "fill2": .text("#0000FF")])
        #expect(red.area > 100)
        var other = 0, top = SIMD2<Int>.zero, bottom = SIMD2<Int>.zero
        red.each { let c = red.at($0, $1); if $2 > 200, c[0] < 200 || c[1] > 10 || c[2] > 10 { other += 1 } }
        two.each { let c = two.at($0, $1), t = SIMD2(c[0], c[2]); if $2 > 200 { if $1 < Int(two.ink.minY) + 6 { top &+= t } else if $1 > Int(two.ink.maxY) - 6 { bottom &+= t } } }
        #expect(other == 0 && top.x > top.y * 4 && bottom.y > bottom.x * 4, "\(other) \(top) \(bottom)")
    }

    @Test func boxes() throws {
        let p: [String: Value] = ["size": 40, "boxColor": .text("#0000FF"), "boxPadding": 20, "boxRound": 0]
        let plain = try shot("HHHHHHHH\nHH", ["size": 40]), one = try shot("HHHHHHHH\nHH", p), each = try shot("HHHHHHHH\nHH", p.merging(["boxPerLine": .bool(true)]) { $1 }), round = try shot("HHHHHHHH\nHH", p.merging(["boxRound": 16]) { $1 })
        let i = plain.ink, b = one.ink
        #expect(near(i.minX - b.minX, 22, 2.5) && near(b.maxX - i.maxX, 22, 2.5) && near(i.minY - b.minY, b.maxY - i.maxY, 2) && i.minY - b.minY >= 20)
        // One box is a full rectangle; boxes by line leave room beside the short one.
        let right = Int(b.maxX) - 6, low = Int(b.maxY) - 6
        #expect(one.near(right, low, [0, 0, 255, 255]) && each.alpha(right, low) == 0 && each.near(right, Int(b.minY) + 6, [0, 0, 255, 255]) && each.near(200, low, [0, 0, 255, 255]))
        #expect(one.alpha(Int(b.minX) + 1, Int(b.minY) + 1) == 255 && round.alpha(Int(b.minX) + 1, Int(b.minY) + 1) == 0 && round.alpha(Int(b.minX) + 16, Int(b.minY) + 1) == 255)
        // The area of round corners is what geometry says.
        #expect(near(one.area - round.area, (4 - .pi) * 256, 4))
        // Letters that reach far up or down stay inside, whatever font stands in for them.
        for text in ["Ågjpqy", "مرحبا بالعالم", "ที่นี่ปู่", "မြန်မာ", "हिन्दी"] {
            let whole = try shot(text, p).ink, empty = try shot(text, p.merging(["color": .text("#00000000")]) { $1 }).ink
            #expect(whole == empty, "\(text): \(whole) \(empty)")
        }
    }

    /// Chinese characters come from a font for the language of the text, so a Japanese line isn't made of two.
    @Test func onePerLanguage() {
        func fonts(_ text: String) -> [String] { TextLayout.of(values(text)).faces.map { CTFontCopyFamilyName($0.font) as String } }
        #expect(fonts("東京の夜景はとても美しい").count == 1 && fonts("骨") != fonts("骨の") && fonts("Tokyo 東京の夜").count == 2, "\(fonts("東京の夜景はとても美しい"))")
    }

    /// Straight edges look the same all along. Core Graphics rounds an edge up that is a hair over a whole pixel when it sees nothing but
    /// straight edges, which showed as steps between the tiles that pictures are drawn in.
    @Test func edgesHaveNoSteps() throws {
        let text = "Captions that wrap over a few lines\nand keep their corners\nnicely joined together"
        for size in [58, 57.75, 58.12, 58.31, 58.4] {
            let p: [String: Value] = ["size": .number(size), "weight": 650, "leading": 128, "boxColor": .text("#FFFFFF"), "boxPerLine": .bool(true), "boxPadding": 22, "boxRound": 18], s = try shot(text, p, 1100, 320)
            let t = TextLayout.of(values(text, p)), line = t.lines[0], left = Int(550 - t.size.x / 2 + line.x), right = left + Int(line.width)
            var steps = 0
            for y in 0..<Int(160 - t.size.y / 2 + line.baseline - t.cap) { for x in left..<right { steps = max(steps, abs(s.alpha(x, y) - s.alpha(left, y))) } }
            #expect(steps < 4, "\(size): \(steps)")
        }
    }

    /// The same picture at half and double size.
    @Test func densityDoesNotMatter() throws {
        let looks: [[String: Value]] = [[:], ["strokeWidth": 4, "strokeColor": .text("#FF0000"), "boxColor": .text("#0000FF80"), "boxPerLine": .bool(true)], ["reveal": 55, "animRotation": 40, "animScale": 60, "animBlur": 12]]
        for (text, worst) in [("Density\nmatters", 24), ("👍🎉", 150)] {
            for look in looks {
                let p = look.merging(["size": 48]) { $1 }, one = try shot(text, p)
                let a = try shot(text, p, scale: 2).halved.difference(one), b = one.halved.difference(try shot(text, p, scale: 0.5))
                #expect(a.worst < worst && b.worst < worst && a.mean < 0.2 && b.mean < 0.4, "\(text) \(look): \(a) \(b)")
            }
        }
    }

    // MARK: The animator

    @Test func arrivingEndsExactlyAtRest() throws {
        let looks: [[String: Value]] = [[:], ["strokeWidth": 3, "strokeColor": .text("#FF0000")], ["boxColor": .text("#0000FF"), "boxPerLine": .bool(true)], ["animBlur": 30, "animScale": 40, "animRotation": 90], ["animTracking": 40, "fill2": .text("#00FF00")]]
        for look in looks {
            let p: [String: Value] = ["size": 24].merging(look) { $1 }, rest = try shot("Two words\nhere 🎉", p, 240, 140)
            for by in ["letter", "word", "line", "all"] {
                func at(_ reveal: Double, _ conceal: Double) throws -> Shot { try shot("Two words\nhere 🎉", p.merging(["animBy": .text(by), "reveal": .number(reveal), "conceal": .number(conceal)]) { $1 }, 240, 140) }
                #expect(try at(0, 0).isClear && at(100, 100).isClear, "\(by) \(look)")
                #expect(try at(100, 0).difference(rest).worst == 0, "\(by) \(look)")
                // No jump on the last bit of the way, nor on the first.
                let almost = try at(99.99, 0).difference(rest), leaving = try at(100, 0.01).difference(rest)
                #expect(almost.worst < 60 && leaving.worst < 60 && almost.mean < 0.1 && leaving.mean < 0.1, "\(by) \(look): \(almost) \(leaving)")
                #expect(try at(0.01, 0).area < 30, "\(by) \(look)")
            }
        }
    }

    @Test func theBlockKeepsItsSize() {
        let all: [String: Value] = ["animScale": 300, "animBlur": 80, "animTracking": 90, "animOffset": .point(Vec2(200, -300)), "animRotation": 180]
        let rest = TextDrawing.size(values("Steady\nsize", ["size": 60]))
        for r in [0, 10, 50, 100] as [Double] { #expect(TextDrawing.size(values("Steady\nsize", all.merging(["size": 60, "reveal": .number(r)]) { $1 })) == rest) }
        // Descenders and accents don't change it either: titles don't jump when their words change.
        #expect(TextDrawing.size(values("aaaa")).y == TextDrawing.size(values("Ågjp")).y)
    }

    @Test func orders() throws {
        func strengths(_ order: String, _ reveal: Double = 45, _ text: String = "HHHHHHHHH") throws -> [Double] {
            let p: [String: Value] = ["size": 40, "revealOrder": .text(order), "reveal": .number(reveal), "animOffset": .point(.zero), "revealSoft": 30], s = try shot(text, p), t = TextDrawing.layout(values(text, p)), size = TextDrawing.size(values(text, p))
            return t.map { s.area($0.rect.offsetBy(dx: 200 - size.x / 2, dy: 100 - size.y / 2)) }
        }
        let f = try strengths("forward"), b = try strengths("backward"), c = try strengths("center"), e = try strengths("edges"), r = try strengths("random")
        #expect(f[0] > 100 && f[8] < 1 && zip(f, f.dropFirst()).allSatisfy { $0 >= $1 - 1 }, "\(f)")
        #expect(zip(f, b.reversed()).allSatisfy { near($0, $1, 1) })
        #expect(c[4] > 100 && c[0] < 1 && c[8] < 1 && e[0] > 100 && e[8] > 100 && e[4] < 1)
        #expect(zip(c, c.reversed()).allSatisfy { near($0, $1, 1) } && zip(e, e.reversed()).allSatisfy { near($0, $1, 1) })
        // Random: the same every time, another one for another text, and every letter has its turn.
        let again = try strengths("random")
        #expect(r == again && zip(r, f).contains { !near($0, $1, 5) })
        let v = values("Random letters", ["revealOrder": .text("random")]), t = TextLayout.of(v), pieces = TextMotion.pieces(t, by: "letter"), turns = TextMotion(v).turns(pieces, t, by: "letter")
        #expect(turns.list.sorted() == Array(0..<13) && turns.last == 12)
    }

    @Test func pieces() {
        func count(_ text: String, _ by: String = "letter", _ p: [String: Value] = [:]) -> Int { TextMotion.pieces(TextLayout.of(values(text, p)), by: by).count }
        // Spaces don't take a turn.
        #expect(count("two  words ") == 8 && count("two  words ", "word") == 2 && count("a b\nc d", "line") == 2 && count("a b\nc d", "all") == 1 && count("  \n ") == 0)
        // What is one sign stays one piece: combined emoji, accents, joined scripts, ligatures.
        #expect(count("👩‍👩‍👧‍👦🇩🇪👍🏽") == 3 && count("e\u{301}a\u{308}") == 2 && count("مرحبا بالعالم") == 2 && count("क्षत्रिय") < 5)
        #expect(count("office", "letter", ["font": .text("Hoefler Text")]) < 6)
        // Punctuation moves with its word.
        #expect(count("Wait, what?", "word") == 2)
    }

    /// Pieces start at even distances and take equally long, and the first and the last one use the whole time.
    @Test func timingIsEven() {
        for (n, overlap) in [(1, 0.4), (2, 0), (10, 0.4), (10, 1), (50, 0.7)] as [(Int, Double)] {
            func start(_ i: Int) -> Double { (0...100_000).first { TextMotion.progress(Double($0) / 100_000, i, n - 1, overlap) > 0 }.map { Double($0) / 100_000 } ?? 1 }
            func end(_ i: Int) -> Double { (0...100_000).first { TextMotion.progress(Double($0) / 100_000, i, n - 1, overlap) >= 1 }.map { Double($0) / 100_000 } ?? 2 }
            #expect(near(start(0), 0, 2e-5) && near(end(n - 1), 1, 2e-5))
            guard n > 2 else { continue }
            #expect(near(start(2) - start(1), start(1) - start(0), 4e-5) && near(end(1) - start(1), end(0) - start(0), 4e-5))
            #expect(overlap > 0 ? start(1) < end(0) : near(start(1), end(0), 4e-5))
        }
    }

    /// Letters that come from very large shrink evenly, and a curve that goes too far doesn't make them tiny.
    @Test func scalesAreEven() {
        for from in [150.0, 400, 2000] {
            let m = TextMotion(values("x", ["animScale": .number(from), "revealEase": .text("overshoot"), "reveal": 50]))
            func size(_ place: Double) -> Double { m.motion(.init(place: place, show: 1), pivot: .zero, density: Vec2(1, 1)).scale }
            #expect(near(size(0), from / 100, 1e-6) && near(size(1), 1, 1e-9) && near(size(0.25) / size(0.5), size(0.5) / size(0.75), 1e-6) && size(1.1) > 0.7, "\(from)")
        }
    }

    /// Letters glide: their middle is where it should be, to a small part of a pixel.
    @Test func motionIsSmooth() throws {
        let p: [String: Value] = ["size": 40, "animBy": .text("all"), "animOpacity": 100, "revealEase": .text("linear"), "animOffset": .point(Vec2(3, 5))]
        let rest = try shot("Glide", p).middle
        for i in 0..<20 {
            let r = Double(i) * 5, m = try shot("Glide", p.merging(["reveal": .number(r)]) { $1 }).middle
            #expect(near(m.x - rest.x, 3 * (1 - r / 100), 0.03) && near(m.y - rest.y, 5 * (1 - r / 100), 0.03), "\(r): \(m.x - rest.x) \(m.y - rest.y)")
        }
    }

    /// Blur spreads the letters without losing or moving anything, at every strength and size.
    @Test func blurKeepsTheLight() throws {
        for scale in [100.0, 50, 200] {
            let p: [String: Value] = ["size": .number(4000 / scale), "animBy": .text("all"), "animOpacity": 100, "animScale": .number(scale), "animOffset": .point(.zero), "revealEase": .text("linear"), "reveal": 0.0001]
            let sharp = try shot("Blur", p, 360, 280)
            var before = 256
            for blur in [2, 6, 13, 28, 50] as [Double] {
                let s = try shot("Blur", p.merging(["animBlur": .number(blur)]) { $1 }, 360, 280), off = s.middle - sharp.middle
                var top = 0
                s.each { top = max(top, $2) }
                #expect(near(s.area / sharp.area, 1, 0.03) && off.length < 0.1 + 0.02 * blur, "\(scale) \(blur): \(s.area / sharp.area) \(off)")
                #expect(top < before, "\(scale) \(blur)")
                before = top + 1
            }
        }
    }

    @Test func cursorFollows() throws {
        let p: [String: Value] = ["size": 40, "cursor": .text("|"), "animOffset": .point(.zero), "revealSoft": 0, "color": .text("#FFFFFF")]
        let ends = try stride(from: 0.0, through: 100, by: 10).map { try shot("typing", p.merging(["reveal": .number($0)]) { $1 }).ink.maxX }
        #expect(zip(ends, ends.dropFirst()).allSatisfy { $0 <= $1 + 0.01 } && ends[10] - ends[0] > 80, "\(ends)")
        let plain = try shot("typing", ["size": 40]).ink.maxX
        #expect(ends[10] > plain)
        #expect(try shot("typing", p.merging(["conceal": 100]) { $1 }).isClear)
        // Taken away from the end, it stays behind what is left.
        let whole = try shot("typing", ["size": 40]).ink, left = try shot("typing", p.merging(["conceal": 50, "revealOrder": .text("backward")]) { $1 }).ink
        #expect(left.minX < whole.minX + 1 && left.maxX < whole.midX + 25, "\(left) \(whole)")
    }

    /// It is lit while something is typed. From then on it blinks.
    @Test func cursorBlinks() throws {
        let plain = try shot("typing", ["size": 40, "color": .text("#FFFFFF")]).ink.maxX
        func lit(_ times: [Double], keys: [String: [Keyframe]] = [:]) throws -> [Bool] {
            let p = stage.project(.text, ["text": .text("typing"), "size": 40, "cursor": .text("|"), "revealSoft": 0, "animOffset": .point(.zero), "reveal": 100, "color": .text("#FFFFFF")], 400, 200, keys: keys)
            return try times.map { Shot(try stage.engine.render(p, at: $0, transparent: true).texture).ink.maxX > (keys.isEmpty ? plain + 1 : 0) }
        }
        #expect(try lit([0, 0.4, 0.6, 1, 1.1, 1.7]) == [true, true, false, false, true, false])
        // Nothing but the cursor before the first letter comes; all letters are there after two seconds.
        let keys = ["reveal": [Keyframe(1, 0), Keyframe(3, 100)]]
        let p = stage.project(.text, ["cursor": .text("|"), "reveal": 100], 400, 200, keys: keys), e = Evaluator(project: p, comp: p.mainComp), k = p.mainComp.clips[0]
        #expect([0.1, 0.7, 1.2, 1.7, 2.2, 2.9, 3.4, 3.7, 4.2].map { TextDrawing.showsCursor(k, e, at: $0) } == [true, false, true, true, true, true, true, false, true])
    }

    /// Long credits are as sharp as one line of them.
    @Test func longTextStaysSharp() throws {
        let lines = (1...90).map { "Line \($0)" }, one: [String: Value] = ["size": 96, "color": .text("#FFFFFF"), "align": .text("center")]
        let all = values(lines.joined(separator: "\n"), one), last = values("Line 90", one)
        let move = Double(TextDrawing.layout(all).last!.rect.midY) - TextDrawing.size(all).y / 2, home = Double(TextDrawing.layout(last).last!.rect.midY) - TextDrawing.size(last).y / 2
        #expect(TextDrawing.size(all).y > 9000)
        let a = try shot(lines.joined(separator: "\n"), one.merging(["position": .point(Vec2(0, -move))]) { $1 }, 600, 100), b = try shot("Line 90", one.merging(["position": .point(Vec2(0, -home))]) { $1 }, 600, 100)
        #expect(a.difference(b).mean < 1.5, "\(a.difference(b))")
    }

    // MARK: Editing

    @Test func lettersForTheCursor() {
        for (text, p) in [("Hello world", [:]), ("Two\nlines", ["align": .text("right")]), ("Straße", ["case": .text("upper")]), ("שלום עולם", [:]), ("a 👩‍👩‍👧‍👦 b", [:]), ("Wrapped text goes on", ["wrap": 200]), ("👩‍👩‍👧‍👦🇩🇪x\u{301}", ["wrap": 1]), ("\u{0}\u{7}a\u{0B}\u{FE0F}b\u{0}", [:]), ("\u{0}\n\r\nשל\u{0}ום\u{200D}", [:])] as [(String, [String: Value])] {
            let v = values(text, p.merging(["size": 40]) { $1 }), list = TextDrawing.layout(v), n = (text as NSString).length
            // Together they are the whole text, each part once.
            #expect(list.map(\.range.location) == list.map(\.range.location).sorted() && list.reduce(0) { $0 + $1.range.length } == n, "\(text)")
            for l in list where l.rect.width > 0 {
                let before = CGPoint(x: l.rightToLeft ? l.rect.maxX - 1 : l.rect.minX + 1, y: l.rect.midY), after = CGPoint(x: l.rightToLeft ? l.rect.minX + 1 : l.rect.maxX - 1, y: l.rect.midY)
                #expect(TextDrawing.index(v, at: before) == l.range.location && TextDrawing.index(v, at: after) == NSMaxRange(l.range), "\(text) \(l.range)")
                #expect(near(TextDrawing.caret(v, at: l.range.location).minX, l.rightToLeft ? l.rect.maxX : l.rect.minX, 0.01), "\(text) \(l.range)")
            }
        }
        // After a new line the cursor stands on the next one, also when it is empty.
        let v = values("ab\n", ["size": 40]), end = TextDrawing.caret(v, at: 3), start = TextDrawing.caret(v, at: 0)
        #expect(end.minY > start.minY + 30 && end.height == start.height && start.height > 30)
        #expect(TextDrawing.caret(values("ab"), at: 99).minX > TextDrawing.caret(values("ab"), at: 1).minX && TextDrawing.caret(values(""), at: 0).height > 0)
        #expect(TextDrawing.index(values("ab"), at: CGPoint(x: -500, y: -500)) == 0 && TextDrawing.index(values("ab"), at: CGPoint(x: 5000, y: 5000)) == 2)
    }

    @Test func fontList() throws {
        let all = TextDrawing.fonts(), first = try #require(all.first), began = Date()
        #expect(first.name == "Archivo" && first.bundled && first.variable && first.weights == [100, 200, 300, 400, 500, 600, 700, 800, 900])
        #expect(all.count > 50 && all.contains { $0.name == "Helvetica Neue" && $0.weights.count > 3 && $0.italic } && all.allSatisfy { !$0.name.hasPrefix(".") && !$0.weights.isEmpty })
        for _ in 0..<100 { _ = TextDrawing.fonts() }
        #expect(Date().timeIntervalSince(began) < 2)
    }

    // MARK: Trouble

    @Test func missingFontsFallBack() throws {
        let v = values("Fallback", ["font": .text("No Such Font")])
        #expect(TextDrawing.problem(v)?.contains("No Such Font") == true && TextDrawing.problem(values("x")) == nil && TextDrawing.problem(values("x", ["font": .text("georgia")])) == nil)
        let o = try stage.engine.render(stage.project(.text, ["text": .text("Fallback"), "font": .text("No Such Font"), "size": 40], 400, 200), at: 0, transparent: true)
        let far = try Shot(o.texture).difference(shot("Fallback", ["size": 40])).worst
        #expect(o.problems["c"]?.contains("No Such Font") == true && far == 0)
    }

    @Test func emptyLongAndHuge() throws {
        for t in ["", " ", "\n\n", "\u{200B}"] {
            #expect(try shot(t, ["boxColor": .text("#FF0000"), "reveal": 50]).isClear && shot(t).isClear)
            let s = TextDrawing.size(values(t))
            #expect(s.x > 0 && s.y > 0)
        }
        let long = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 120)
        #expect(try shot(long, ["size": 12, "wrap": 380, "reveal": 60, "leading": 40]).area > 5000)
        #expect(try shot(long, ["size": 20]).area > 10)
        // Letters far larger than the picture.
        let huge = try shot("I", ["size": 4000], 400, 200), moving = try shot("I", ["size": 4000, "reveal": 99, "animBlur": 50], 400, 200)
        #expect(huge.near(200, 100, [255, 255, 255, 255]) && huge.near(200, 1, [255, 255, 255, 255]) && moving.alpha(200, 100) > 240)
        // Values that make no sense.
        for bad in [Double.nan, .infinity, -.infinity, -50] {
            let p = Dictionary(uniqueKeysWithValues: ["size", "tracking", "leading", "wrap", "weight", "width", "strokeWidth", "boxPadding", "boxRound", "reveal", "revealSoft", "animScale", "animRotation", "animBlur", "animTracking", "fillAngle"].map { ($0, Value.number(bad)) })
            _ = try shot("Bad", p.merging(["boxColor": .text("#FF0000")]) { $1 })
        }
    }

    /// Preview, export and thumbnails draw at the same time.
    @Test func drawingFromManyThreads() throws {
        func frame(_ i: Int) throws -> Shot {
            let p = stage.project(.text, ["text": .text("Thread \(i % 5)"), "size": 40, "reveal": .number(Double(i * 9 % 100)), "animBlur": 10, "boxColor": .text("#0000FF")], 300, 100)
            return Shot(try stage.engine.render(p, at: 0, transparent: true).texture)
        }
        let alone = try (0..<16).map(frame), lock = NSLock()
        var wrong: [Int] = []
        DispatchQueue.concurrentPerform(iterations: 64) { i in
            _ = TextDrawing.layout(values("Thread \(i)"))
            let same = (try? frame(i % 16)).map { $0.difference(alone[i % 16]).worst == 0 } ?? false
            if !same { lock.lock(); wrong.append(i); lock.unlock() }
        }
        #expect(wrong.isEmpty, "\(wrong)")
    }
}

@Suite(.serialized) struct ShapeTests {
    private let stage = Stage()
    private static let kinds = ClipProps.shapes.map(\.id)
    private static let zigzag = Outline([PathPoint(Vec2(0, 0)), PathPoint(Vec2(100, 0)), PathPoint(Vec2(0, 100)), PathPoint(Vec2(100, 100))], closed: false)
    /// White on nothing, 200 × 120 in the middle of 300 × 200.
    private func props(_ kind: String, _ p: [String: Value] = [:]) -> [String: Value] {
        ["shape": .text(kind), "shapeSize": .point(Vec2(200, 120)), "fill": .text("#FFFFFF"), "path": .outline(ShapeTests.zigzag)].merging(p) { $1 }
    }
    private func shot(_ kind: String, _ p: [String: Value] = [:], _ w: Int = 300, _ h: Int = 200, scale: Double = 1) throws -> Shot { try stage.shot(.shape, props(kind, p), w, h, scale: scale) }
    private func values(_ kind: String, _ p: [String: Value] = [:]) -> ParamValues { stage.values(.shape, props(kind, p)) }
    private let line: [String: Value] = ["fill": .text("#00000000"), "strokeWidth": 10, "roundCaps": .bool(false)]

    @Test func fillsHaveTheirSize() throws {
        let r = try shot("rectangle")
        #expect(r.ink == CGRect(x: 50, y: 40, width: 200, height: 120) && r.area == 24000 && r.near(50, 40, [255, 255, 255, 255]))
        let full = 200.0 * 120
        #expect(near(try shot("ellipse").area, full * .pi / 4, 12))
        #expect(near(try shot("rectangle", ["round": 30]).area, full - (4 - .pi) * 900, 6))
        #expect(near(try shot("rectangle", ["round": 5000]).area, full - (4 - .pi) * 3600, 8))
        #expect(near(try shot("ring", ["inner": 50]).area, full * .pi / 4 * 0.75, 12))
        // Corners on the ellipse that fills the box.
        for n in [3.0, 5, 8, 64] { #expect(near(try shot("polygon", ["points": .number(n)]).area, full / 8 * n * sin(2 * .pi / n), 8), "\(n)") }
        #expect(near(try shot("star", ["points": 5, "inner": 40]).area, full / 4 * 5 * 0.4 * sin(.pi / 5), 8))
        // These touch every side of their box; what has its corners on an ellipse only reaches the top.
        for k in ["rectangle", "ellipse", "heart", "bubble", "ring"] { let i = try shot(k).ink; #expect(near(i.minX, 50, 0.3) && near(i.maxX, 250, 0.3) && near(i.minY, 40, 0.3) && near(i.maxY, 160, 1), "\(k) \(i)") }
        for k in ["polygon", "star", "burst"] { let i = try shot(k).ink; #expect(near(i.minY, 40, 3) && i.minX >= 49.9 && i.maxX <= 250.1 && i.maxY <= 160.1 && near(i.midX, 150, 0.3), "\(k) \(i)") }
    }

    /// Where a clip rests, no edge lies between two pixels, at every size of the preview, also when it got larger than that on its way.
    /// And it glides to that place instead of jumping there at the end.
    @Test func edgesAtRestAreSharp() throws {
        let odd: [String: Value] = ["shapeSize": .point(Vec2(101, 61)), "position": .point(Vec2(0.3, 0.6)), "scale": .point(Vec2(100, 100))]
        func k(_ t: Double, _ x: Double, _ y: Double) -> Keyframe { Keyframe(t, .point(Vec2(x, y))) }
        for (what, keys) in ["still": [:], "moved": ["position": [k(0, -80, 0), k(1, 0.3, 0.6)]], "grown": ["scale": [k(0, 10, 10), k(0.6, 115, 115), k(1, 100, 100)]], "large": ["scale": [k(0, 400, 400), k(1, 100, 100)]]] as [String: [String: [Keyframe]]] {
            for scale in [1.0, 0.75, 0.6, 0.5] {
                let s = Shot(try stage.engine.render(stage.project(.shape, props("rectangle", odd), 300, 200, keys: keys), at: 5, scale: scale, transparent: true).texture)
                var between = 0
                s.each { if $2 > 6 && $2 < 249 { between += 1 } }
                // (Drawn four times as large it can end between two pixels, on two sides.)
                #expect(between <= (what == "large" ? Int(162 * scale) + 2 : 0) && abs(s.area - 101 * 61 * scale * scale) < 180 * scale, "\(what) at \(scale): \(between) of \(s.area)")
            }
        }
        let way = stage.project(.shape, props("rectangle", odd), 300, 200, keys: ["position": [k(0, -80, 0), k(1, 0.3, 0.6)]])
        let x = try [0.97, 0.98, 0.99, 0.999, 1, 1.5].map { Shot(try stage.engine.render(way, at: $0, scale: 1, transparent: true).texture).ink.midX }
        #expect(zip(x, x.dropFirst()).allSatisfy { $1 - $0 > -0.02 } && x[4] - x[3] < 0.12 && abs(x[5] - x[4]) < 0.02, "\(x)")
    }

    @Test func gradients() throws {
        func ends(_ angle: Double) throws -> (top: [Int], bottom: [Int], left: [Int], right: [Int]) {
            let s = try shot("rectangle", ["fill": .text("#FF0000"), "fill2": .text("#0000FF"), "fillAngle": .number(angle)])
            return (s.at(150, 41), s.at(150, 158), s.at(51, 100), s.at(248, 100))
        }
        let a = try ends(90), b = try ends(0), c = try ends(180)
        #expect(a.top[0] > 250 && a.bottom[2] > 250 && near(Double(a.left[0]), 127, 3) && near(Double(a.right[2]), 127, 3))
        #expect(b.left[0] > 250 && b.right[2] > 250 && near(Double(b.top[0]), 127, 3) && c.left[2] > 250 && c.right[0] > 250)
    }

    @Test func outlinesAreCentered() throws {
        let r = try shot("rectangle", line)
        #expect(r.ink == CGRect(x: 45, y: 35, width: 210, height: 130) && r.alpha(45, 35) == 255 && r.alpha(54, 44) == 255 && r.alpha(55, 45) == 0 && r.alpha(150, 100) == 0)
        // Against Core Graphics' own outlines, thick and thin, so nothing is cut off either.
        for k in ShapeTests.kinds where k != "arrow" {
            for width in [3.0, 36] {
                let s = try shot(k, line.merging(["strokeWidth": .number(width), "round": 8]) { $1 }, 400, 300), v = values(k, ["round": 8, "strokeWidth": .number(width), "roundCaps": .bool(false)])
                let form = ShapeForm(v, size: Vec2(200, 120), line: width), want = form.edge.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 4).boundingBoxOfPath.offsetBy(dx: 100, dy: 90), i = s.ink
                #expect(near(i.minX, want.minX, 1) && near(i.maxX, want.maxX, 1) && near(i.minY, want.minY, 1) && near(i.maxY, want.maxY, 1), "\(k) \(width): \(i) instead of \(want)")
            }
        }
        // The outline of a sharp star ends in round tips, not far away.
        let needle = try shot("star", line.merging(["inner": 6, "strokeWidth": 20]) { $1 }, 500, 400)
        #expect(near(needle.ink.minY, 200 - 60 - 40, 1.5), "\(needle.ink)")
    }

    /// Trimming goes by true length: equal parts of an outline cover equal areas, even on a flat ellipse.
    @Test func trimsByLength() throws {
        for (k, p) in [("ellipse", ["shapeSize": .point(Vec2(260, 60))]), ("rectangle", ["round": 40]), ("path", [:]), ("arc", [:]), ("heart", [:])] as [(String, [String: Value])] {
            let look = line.merging(["strokeWidth": 4]) { $1 }.merging(p) { $1 }, whole = try shot(k, look).area
            let parts = try (0..<8).map { try shot(k, look.merging(["trimStart": .number(Double($0) * 12.5), "trimEnd": .number(Double($0 + 1) * 12.5)]) { $1 }).area }
            #expect(parts.allSatisfy { near($0, whole / 8, whole * 0.012) }, "\(k): \(parts) of \(whole)")
        }
        // An ellipse starts at the top and goes clockwise: its first half is the right one.
        let half = try shot("ellipse", line.merging(["trimEnd": 50]) { $1 }), full = try shot("ellipse", line)
        #expect(half.area(CGRect(x: 0, y: 0, width: 149, height: 200)) == 0 && near(half.area(CGRect(x: 151, y: 0, width: 149, height: 200)), full.area(CGRect(x: 151, y: 0, width: 149, height: 200)), 0.5))
        // Half a turn on, it is the left one; start and end can be given either way around.
        let left = try shot("ellipse", line.merging(["trimEnd": 50, "trimOffset": 180]) { $1 })
        #expect(left.area(CGRect(x: 151, y: 0, width: 149, height: 200)) == 0 && near(left.area, half.area, 1))
        #expect(try shot("ellipse", line.merging(["trimStart": 50, "trimEnd": 0]) { $1 }).difference(half).worst == 0)
        #expect(try shot("ellipse", line.merging(["trimEnd": 50, "trimOffset": 2520]) { $1 }).difference(half).worst < 3)
        // Fully drawn is closed, corners and all, wherever it starts. Nothing is nothing.
        for k in ShapeTests.kinds {
            #expect(try shot(k, line.merging(["trimOffset": 77]) { $1 }).difference(shot(k, line)).worst == 0, "\(k)")
            #expect(try shot(k, line.merging(["trimEnd": 0]) { $1 }).isClear && shot(k, line.merging(["trimStart": 40, "trimEnd": 40]) { $1 }).isClear, "\(k)")
        }
        // A part that runs over the start is one line, not two that meet.
        let over = try shot("rectangle", line.merging(["trimStart": 90, "trimEnd": 100, "trimOffset": 18]) { $1 })
        #expect(over.alpha(45, 35) == 255)
    }

    /// Lines with round ends grow out of nothing instead of starting as a full dot.
    @Test func drawingOnStartsSmall() throws {
        for (k, caps) in [("line", true), ("ellipse", true), ("arrow", true), ("arrow", false), ("rectangle", false)] {
            let p = line.merging(["roundCaps": .bool(caps), "strokeWidth": 20]) { $1 }
            let areas = try [0.02, 0.2, 1, 3, 6, 12, 30, 60, 100].map { try shot(k, p.merging(["trimEnd": .number($0)]) { $1 }, 400, 300).area }
            #expect(areas[0] < 25 && zip(areas, areas.dropFirst()).allSatisfy { $0 < $1 }, "\(k) \(caps): \(areas)")
        }
    }

    @Test func dashesFit() throws {
        /// Lengths of what is drawn and what is not along a row.
        func runs(_ s: Shot, _ y: Int, _ x: Range<Int>) -> (on: [Double], off: [Double]) {
            var on: [Double] = [], off: [Double] = [], last = -1
            for i in x {
                let a = s.alpha(i, y), now = a > 127 ? 1 : 0
                if now != last { if now == 1 { on.append(0) } else { off.append(0) } }
                if now == 1 { on[on.count - 1] += 1 } else { off[off.count - 1] += 1 }
                last = now
            }
            return (on, off)
        }
        for caps in [false, true] {
            // An open line begins and ends with a full dash, from edge to edge of its box.
            let l = try shot("line", ["strokeWidth": 6, "dash": 15, "gap": 10, "roundCaps": .bool(caps)]), r = runs(l, 100, 50..<250)
            #expect(r.on.count == 8 && r.off.count == 7 && l.alpha(50, 100) > 200 && l.alpha(249, 100) > 200 && l.alpha(49, 100) == 0 && l.alpha(250, 100) == 0, "\(r)")
            #expect((r.on.max() ?? 0) - (r.on.min() ?? 9) <= 1 && (r.off.max() ?? 0) - (r.off.min() ?? 9) <= 1 && near(r.on[0], 15, 1.5) && near(r.off[0], 10, 1.5), "\(r)")
        }
        // Every corner of a rectangle has a dash around it.
        let b = try shot("rectangle", line.merging(["strokeWidth": 6, "dash": 20, "gap": 13]) { $1 })
        for (x, y) in [(47, 37), (252, 37), (252, 162), (47, 162)] { #expect(b.alpha(x, y) == 255) }
        let top = runs(b, 40, 47..<253)
        #expect(near(top.on[0], top.on[top.on.count - 1], 1) && (top.off.max() ?? 0) - (top.off.min() ?? 9) <= 1)
        // As much is drawn as the lengths say, trimmed or moved along or not.
        let whole = try shot("ellipse", line).area, dashed = try shot("ellipse", line.merging(["dash": 14, "gap": 7]) { $1 }).area
        #expect(near(dashed / whole, 2.0 / 3, 0.01))
        #expect(near(try shot("ellipse", line.merging(["dash": 14, "gap": 7, "trimEnd": 50]) { $1 }).area, dashed / 2, 40))
        #expect(near(try shot("ellipse", line.merging(["dash": 14, "gap": 7, "trimOffset": 5]) { $1 }).area, dashed, 4))
        // No gap, no dashes.
        #expect(try shot("ellipse", line.merging(["dash": 14, "gap": 0]) { $1 }).difference(shot("ellipse", line)).worst == 0)
    }

    @Test func linesAndArrows() throws {
        for caps in [true, false] {
            let l = try shot("line", ["strokeWidth": 12, "roundCaps": .bool(caps)]), i = l.ink
            #expect(near(i.minX, 50, 0.3) && near(i.maxX, 250, 0.3) && near(i.minY, 94, 0.1) && near(i.maxY, 106, 0.1) && (l.alpha(50, 94) == 0) == caps)
            // The head keeps its size and sits on the end of what is drawn.
            let p: [String: Value] = ["strokeWidth": 10, "roundCaps": .bool(caps)], all = try shot("arrow", p).ink, half = try shot("arrow", p.merging(["trimEnd": 50]) { $1 }).ink, tail = try shot("arrow", p.merging(["trimStart": 50]) { $1 }).ink
            #expect(near(all.minX, 50, 0.4) && near(all.maxX, 250, 1) && near(all.midY, 100, 0.1) && all.height > 30 && near(half.height, all.height, 0.2) && near(half.maxX, 150, 5.5) && near(half.minX, 50, 0.4), "\(all) \(half)")
            #expect(near(tail.maxX, all.maxX, 0.1) && near(tail.minX, 150, 5.5) && near(tail.height, all.height, 0.2))
            // Twice as thick, twice as large.
            #expect(near(try shot("arrow", p.merging(["strokeWidth": 20]) { $1 }).ink.height, all.height * 2, 1.5))
        }
        // A line without a thickness shows anyway, one without a height too.
        #expect(try shot("line").area > 100 && shot("line", ["shapeSize": .point(Vec2(200, 0)), "strokeWidth": 8]).area > 1500)
        // Without a color of its own a line takes the fill.
        #expect(try shot("line", ["stroke": .text("#00000000"), "fill": .text("#00FF00"), "strokeWidth": 8]).near(150, 100, [0, 255, 0, 255]))
    }

    @Test func densityDoesNotMatter() throws {
        for k in ShapeTests.kinds {
            let p: [String: Value] = ["strokeWidth": 7, "stroke": .text("#FF0000"), "round": 12, "dash": 22, "gap": 9, "trimEnd": 80, "fill2": .text("#0000FF")]
            let one = try shot(k, p), a = try shot(k, p, scale: 2).halved.difference(one), b = one.halved.difference(try shot(k, p, scale: 0.5))
            #expect(a.worst < 20 && b.worst < 24 && a.mean < 0.2 && b.mean < 0.3, "\(k): \(a) \(b)")
        }
    }

    @Test func drawnPaths() throws {
        let triangle = Outline([PathPoint(Vec2(0, 0)), PathPoint(Vec2(100, 0)), PathPoint(Vec2(0, 100))])
        #expect(near(try shot("path", ["path": .outline(triangle)]).area, 12000, 8))
        // An open one has no inside.
        let open = try shot("path", ["strokeWidth": 10])
        #expect(open.alpha(70, 60) == 0 && open.alpha(150, 100) == 255)
        for o in [Outline([]), Outline([PathPoint(Vec2(50, 50))]), Outline([PathPoint(Vec2(50, 50)), PathPoint(Vec2(50, 50))])] { #expect(try shot("path", ["path": .outline(o), "strokeWidth": 10]).isClear) }
    }

    @Test func pathsForTheInterface() {
        for k in ["rectangle", "ellipse", "heart", "ring"] { let b = ShapeDrawing.path(values(k)).boundingBoxOfPath; #expect(near(b.minX, 0, 0.01) && near(b.minY, 0, 0.01) && near(b.maxX, 200, 0.01) && near(b.maxY, 120, 0.01), "\(k)") }
        // It doesn't change with trims, and a ring has a hole by any rule.
        #expect(ShapeDrawing.path(values("star", ["trimEnd": 10])) == ShapeDrawing.path(values("star")))
        let hole = CGPoint(x: 100, y: 60), ring = ShapeDrawing.path(values("ring"))
        #expect(!ring.contains(hole, using: .winding) && !ring.contains(hole, using: .evenOdd) && ring.contains(CGPoint(x: 10, y: 60)))
        // Clicks: on the fill, the outline and a line, with some room around it; not beside it or in the hole.
        #expect(ShapeDrawing.contains(values("ellipse"), hole) && !ShapeDrawing.contains(values("ring"), hole) && !ShapeDrawing.contains(values("ellipse"), CGPoint(x: 3, y: 3)))
        #expect(!ShapeDrawing.contains(values("ellipse", line), hole) && ShapeDrawing.contains(values("ellipse", line), CGPoint(x: 100, y: 4)) && ShapeDrawing.contains(values("ellipse", line), CGPoint(x: 100, y: -4)))
        #expect(!ShapeDrawing.contains(values("line", ["strokeWidth": 4]), CGPoint(x: 100, y: 66)) && ShapeDrawing.contains(values("line", ["strokeWidth": 4]), CGPoint(x: 100, y: 66), slack: 6))
        #expect(ShapeDrawing.size(values("line", ["shapeSize": .point(Vec2(200, 0)), "strokeWidth": 8])) == Vec2(200, 8) && ShapeDrawing.size(values("rectangle")) == Vec2(200, 120))
    }

    @Test func extremes() throws {
        for k in ShapeTests.kinds {
            for p in [["shapeSize": .point(Vec2(0, 0))], ["shapeSize": .point(Vec2(-40, 60))], ["shapeSize": .point(Vec2(1, 1)), "strokeWidth": 40], ["inner": 0, "points": 64], ["inner": 100, "round": 9999], ["shapeSize": .point(Vec2(.nan, 50))],
                      ["strokeWidth": .number(.nan), "round": .number(.nan), "inner": .number(.infinity), "points": .number(.nan), "trimStart": .number(.nan), "trimOffset": .number(.nan), "dash": .number(.nan), "gap": .number(.nan)],
                      ["strokeWidth": 300, "round": 50], ["dash": 0.01, "gap": 0.01, "strokeWidth": 1], ["shapeSize": .point(Vec2(20000, 20000)), "strokeWidth": 100]] as [[String: Value]] { _ = try shot(k, line.merging(["fill": .text("#FFFFFF")]) { $1 }.merging(p) { $1 }, 100, 80) }
        }
        // As large as it gets, still exact where one looks.
        #expect(try shot("rectangle", ["shapeSize": .point(Vec2(20000, 20000))], 100, 80).near(50, 40, [255, 255, 255, 255]))
    }
}
