import CoreGraphics
import CoreText
import EditCore
import Foundation
import Metal
import MetalPerformanceShaders

/// Pictures drawn by the CPU: letters and outlines.
enum Drawing {
    /// An 8-bit context with (0, 0) at the top left and y going down.
    static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        guard let c = CGContext(data: nil, width: max(1, w), height: max(1, h), bitsPerComponent: 8, bytesPerRow: 0, space: RenderEngine.colorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: 1, y: -1)
        c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        c.setAllowsFontSmoothing(false)
        c.setShouldSmoothFonts(false)
        c.setAllowsFontSubpixelPositioning(true)
        c.setShouldSubpixelPositionFonts(true)
        c.interpolationQuality = .high
        return c
    }

    static func texture(_ c: CGContext, _ d: MTLDevice, mips: Bool = false) -> MTLTexture? {
        guard let p = c.data else { return nil }
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: c.width, height: c.height, mipmapped: mips)
        t.usage = [.shaderRead, .renderTarget]
        t.storageMode = .shared
        guard let out = d.makeTexture(descriptor: t) else { return nil }
        out.replace(region: MTLRegionMake2D(0, 0, c.width, c.height), mipmapLevel: 0, withBytes: p, bytesPerRow: c.bytesPerRow)
        return out
    }

    static func color(_ c: RGBA) -> CGColor {
        CGColor(colorSpace: RenderEngine.colorSpace, components: [CGFloat(c.r.clamped(0, 1)), CGFloat(c.g.clamped(0, 1)), CGFloat(c.b.clamped(0, 1)), CGFloat(c.a.clamped(0, 1))])!
    }

    /// Lines of text placed by effects: date stamps, REC, PLAY.
    static func lines(_ list: [EffectAsset.Line], width: Int, height: Int, px: Double) -> CGContext? {
        guard let c = canvas(width, height) else { return nil }
        for l in list where !l.text.isEmpty {
            let px = l.made > 0 ? min(px, Double(width) / l.made) : px
            let font = Fonts.font(l.font, size: l.size * px, weight: l.weight)
            var a: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(l.color)]
            if l.tracking != 0 { a[NSAttributedString.Key(kCTKernAttributeName as String)] = l.tracking * px }
            var y = 0.0
            let rows = l.text.components(separatedBy: "\n")
            let step = l.size * px * 1.2, block = step * Double(rows.count)
            let foot = min(l.at.y / 100, (l.over ?? .infinity) / 100 - 0.94 * l.size * px / Double(height)) * Double(height)
            for r in rows {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: r, attributes: a))
                var up: CGFloat = 0, down: CGFloat = 0, lead: CGFloat = 0
                let w = CTLineGetTypographicBounds(line, &up, &down, &lead)
                let x = l.at.x / 100 * Double(width) - w * l.anchor.x
                let top = foot - block * l.anchor.y + y
                c.textPosition = CGPoint(x: x, y: top + (step - Double(up + down)) / 2 + Double(up))
                CTLineDraw(line, c)
                y += step
            }
        }
        return c
    }

    /// Letters in a row of square cells.
    static func glyphs(_ letters: String, font name: String) -> CGContext? {
        let list = Array(letters.isEmpty ? " " : letters), cell = 64
        guard let c = canvas(cell * list.count, cell) else { return nil }
        let font = Fonts.font(name, size: Double(cell) * 0.86, weight: 700)
        for (i, ch) in list.enumerated() {
            let a: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(.white)]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(ch), attributes: a))
            var up: CGFloat = 0, down: CGFloat = 0
            let w = CTLineGetTypographicBounds(line, &up, &down, nil)
            c.saveGState()
            c.clip(to: CGRect(x: i * cell, y: 0, width: cell, height: cell))
            c.textPosition = CGPoint(x: Double(i * cell) + (Double(cell) - w) / 2, y: (Double(cell) - Double(up + down)) / 2 + Double(up))
            CTLineDraw(line, c)
            c.restoreGState()
        }
        return c
    }

    /// An outline in percent coordinates as a path in a picture of this size.
    static func path(_ o: Outline, _ w: Double, _ h: Double) -> CGPath {
        let p = CGMutablePath()
        guard let first = o.points.first else { return p }
        func at(_ v: Vec2) -> CGPoint { CGPoint(x: v.x / 100 * w, y: v.y / 100 * h) }
        p.move(to: at(first.p))
        let n = o.points.count
        for i in 1..<(o.closed ? n + 1 : n) where n > 1 {
            let a = o.points[i - 1], b = o.points[i % n]
            if a.out == .zero && b.into == .zero { p.addLine(to: at(b.p)) } else { p.addCurve(to: at(b.p), control1: at(a.p + a.out), control2: at(b.p + b.into)) }
        }
        if o.closed { p.closeSubpath() }
        return p
    }

    /// The outline of a mask in a picture of this size.
    static func path(_ m: Mask, _ v: ParamValues, _ w: Double, _ h: Double) -> CGPath {
        let c = v.point("center"), s = v.point("size")
        if m.shape == .path { return path(v.outline("path"), w, h) }
        let r = CGRect(x: -s.x / 200 * w, y: -s.y / 200 * h, width: s.x / 100 * w, height: s.y / 100 * h)
        var t = CGAffineTransform(translationX: c.x / 100 * w, y: c.y / 100 * h).rotated(by: v["rotation"] * .pi / 180)
        if m.shape == .ellipse { return CGPath(ellipseIn: r, transform: &t) }
        let k = min(r.width, r.height) / 2 * v["round"].clamped(0, 100) / 100
        return CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: &t)
    }
}

/// Fonts by family name, with a weight from 100 to 900.
public enum Fonts {
    nonisolated(unsafe) private static var cache: [String: CTFontDescriptor] = [:]
    private static let lock = NSLock()

    /// Where the fonts that come with the app are. They are registered when the first font is looked for: it takes 8 ms, and most commands draw no text.
    public static func register(_ folder: URL) {
        lock.lock(); Fonts.folder = folder; lock.unlock()
    }
    nonisolated(unsafe) private static var folder: URL?
    /// Goes before every look for a font.
    public static let ready: Void = {
        lock.lock(); let folder = Fonts.folder ?? Places.resources; lock.unlock()
        for f in Places.names(in: folder).map(folder.appendingPathComponent) where ["ttf", "otf"].contains(f.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
        }
    }()

    public static func font(_ family: String, size: Double, weight: Double = 400, width: Double = 100, italic: Bool = false) -> CTFont {
        _ = ready
        let key = "\(family)|\(weight)|\(width)|\(italic)"
        lock.lock()
        if let d = cache[key] { lock.unlock(); return CTFontCreateWithFontDescriptor(d, CGFloat(max(1, size)), nil) }
        lock.unlock()
        var f = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary), 64, nil)
        if let axes = CTFontCopyVariationAxes(f) as? [[CFString: Any]], !axes.isEmpty {
            // A variable font: set its axes directly.
            var v: [NSNumber: NSNumber] = [:]
            for a in axes {
                guard let id = a[kCTFontVariationAxisIdentifierKey] as? NSNumber, let lo = (a[kCTFontVariationAxisMinimumValueKey] as? NSNumber)?.doubleValue, let hi = (a[kCTFontVariationAxisMaximumValueKey] as? NSNumber)?.doubleValue else { continue }
                if id == 0x77676874 { v[id] = NSNumber(value: weight.clamped(lo, hi)) }
                if id == 0x77647468 { v[id] = NSNumber(value: width.clamped(lo, hi)) }
            }
            f = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family, kCTFontVariationAttribute: v] as CFDictionary), 64, nil)
        } else {
            // -1…1, as fonts describe their weights: 400 is 0, 700 is 0.4.
            let steps: [(Double, Double)] = [(100, -0.8), (200, -0.6), (300, -0.4), (400, 0), (500, 0.23), (600, 0.3), (700, 0.4), (800, 0.56), (900, 0.62)]
            let w = steps.min { abs($0.0 - weight) < abs($1.0 - weight) }!.1
            let traits: [CFString: Any] = [kCTFontWeightTrait: w]
            f = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family, kCTFontTraitsAttribute: traits] as CFDictionary), 64, nil)
        }
        if italic {
            if let i = CTFontCreateCopyWithSymbolicTraits(f, 64, nil, .traitItalic, .traitItalic) { f = i } else {
                var slant = CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0)
                f = CTFontCreateCopyWithAttributes(f, 64, &slant, nil)
            }
        }
        let d = CTFontCopyFontDescriptor(f)
        lock.lock(); cache[key] = d; lock.unlock()
        return CTFontCreateWithFontDescriptor(d, CGFloat(max(1, size)), nil)
    }
}

extension FrameContext {
    func linesPicture(_ list: [EffectAsset.Line], width: Int, height: Int, px: Double) -> Tex? {
        var h = Hasher()
        h.combine(list); h.combine(width); h.combine(height); h.combine(px)
        let key = h.finalize()
        if let t = engine.lineCache[key] { return t }
        guard let c = Drawing.lines(list, width: width, height: height, px: px), let t = Drawing.texture(c, engine.gpu.device) else { return nil }
        if engine.lineCache.count > 8 { engine.lineCache = [:] }
        engine.lineCache[key] = Tex(t)
        return engine.lineCache[key]
    }

    /// Where a stack of masks lets a picture show: white inside. nil when there are none. The size is the picture's; masks go on in the
    /// margin around it.
    func maskCoverage(_ masks: [(mask: Mask, values: ParamValues)], width: Int, height: Int, scale: Double, margin: Int = 0) -> Tex? {
        guard !masks.isEmpty else { return nil }
        var h = Hasher()
        for m in masks { h.combine(m.mask.shape); h.combine(m.mask.mode); h.combine(m.mask.inverted); h.combine(m.values) }
        h.combine(width); h.combine(height); h.combine(scale); h.combine(margin)
        let key = h.finalize()
        if let t = engine.maskCache[key] { return t }
        // No larger than textures get, which is what the picture's own is limited to.
        let w = min(16384, width + 2 * margin), h2 = min(16384, height + 2 * margin)
        let out = pool.take(w, h2, .r8Unorm)
        // A stack that starts by cutting away starts from everything.
        let full = masks[0].mask.mode == .subtract || masks[0].mask.mode == .intersect
        clear(out.mtl, full ? MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1) : MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1))
        for m in masks {
            guard let c = CGContext(data: nil, width: w, height: h2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { continue }
            c.translateBy(x: 0, y: CGFloat(h2))
            c.scaleBy(x: CGFloat(w) / CGFloat(width + 2 * margin), y: -CGFloat(h2) / CGFloat(height + 2 * margin))
            c.translateBy(x: CGFloat(margin), y: CGFloat(margin))
            let p = Drawing.path(m.mask, m.values, Double(width), Double(height)), grow = m.values["expansion"] * scale
            c.setFillColor(gray: 1, alpha: 1)
            c.addPath(p)
            c.fillPath()
            if abs(grow) > 0.01 {
                c.setStrokeColor(gray: grow > 0 ? 1 : 0, alpha: 1)
                c.setLineWidth(CGFloat(abs(grow) * 2))
                c.setLineJoin(.round)
                c.addPath(p)
                c.strokePath()
            }
            guard let data = c.data else { continue }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h2, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .shared
            guard let t = engine.gpu.device.makeTexture(descriptor: d) else { continue }
            t.replace(region: MTLRegionMake2D(0, 0, w, h2), mipmapLevel: 0, withBytes: data, bytesPerRow: c.bytesPerRow)
            var shape = t
            let soft = m.values["feather"] * scale * 0.5
            if soft > 0.3 {
                let b = pool.take(w, h2, .r8Unorm)
                let g = MPSImageGaussianBlur(device: engine.gpu.device, sigma: Float(soft))
                g.edgeMode = .clamp
                g.encode(commandBuffer: commands, sourceTexture: t, destinationTexture: b.mtl)
                shape = b.mtl
                hold(b)
            }
            let mode: Float = [.add: 0, .subtract: 1, .intersect: 2, .difference: 3][m.mask.mode]!
            var u = SIMD4<Float>(mode, m.mask.inverted ? 1 : 0, Float(m.values["opacity"] / 100), 0)
            draw(engine.gpu.pipeline("fs_mask", format: .r8Unorm), into: out.mtl, load: .load, label: "mask") { e in
                e.setFragmentBytes(&u, length: 16, index: 0)
                e.setFragmentTexture(shape, index: 0)
            }
        }
        if engine.maskCache.count > 24 { engine.maskCache = [:] }
        engine.maskCache[key] = out
        return out
    }
}
