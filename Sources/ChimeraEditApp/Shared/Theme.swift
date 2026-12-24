import AppKit
import EditCore
import EditEffects
import EditRender
import SwiftUI

/// The look of the app: the Chimera family's graphite with a breath of violet, lit in purple.
enum Theme {
    static func hex(_ h: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
    }

    /// Increase Contrast in the system's settings, as it was when the app was started: every edge can be seen, and quiet words are brighter.
    private static let strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast

    // Surfaces, from the darkest up.
    static let void = hex(0x0F0E13)
    static let well = hex(0x131218)
    static let canvas = hex(0x17161D)
    static let window = hex(0x1C1B22)
    static let panel = hex(0x211F28)
    static let raised = hex(0x2A2832)
    static let hover = hex(0x35323F)
    static let edgeSoft = hex(strong ? 0x5A526D : 0x2A2832)
    static let edge = hex(strong ? 0x837C96 : 0x35323F)
    static let edgeHover = hex(strong ? 0xB0ABBD : 0x5A526D)

    // Ink.
    static let text = hex(strong ? 0xFFFFFF : 0xE3E0EA)
    static let text2 = hex(strong ? 0xE3E0EA : 0xB0ABBD)
    /// The quietest that can still be read everywhere: 4.5 to 1 and more.
    static let text3 = hex(strong ? 0xC9C4D4 : 0x928DA0)
    /// Dots, ticks and tracks. Too dark for words.
    static let faint = hex(strong ? 0x928DA0 : 0x6E697C)

    // Light.
    static let accent = hex(0xB48EF7)
    static let accentBright = hex(0xD3BBFF)
    static let accentDeep = hex(0x6A49B0)
    static let accentInk = hex(0x1A1228)
    static let wash = hex(0xB48EF7, 0.13)
    static let good = hex(0x8EE6AB)
    static let ice = hex(0x93D4EE)
    static let warn = hex(0xE2B062)
    static let bad = hex(0xE8776A)
    static let rose = hex(0xEE9CC2)

    /// Archivo for words, at the family's sizes: 10 labels, 11 rows, 12 text, 13 titles.
    static func font(_ size: CGFloat = 12, _ weight: Double = 500, width: Double = 100) -> NSFont {
        found(Cut(size: size, weight: weight, width: width)) { Fonts.font("Archivo", size: Double(size), weight: weight, width: width) as NSFont }
    }

    /// Words in our font, a little farther apart than it sets them: at these sizes "KEEP YOUR" would read as one word.
    static func spaced(_ s: NSMutableAttributedString, _ f: NSFont) {
        if f.fontName.hasPrefix("Archivo") { WordSpace.open(s, by: 0.02 * Double(f.pointSize), holds: true) }
    }
    static func spaced(_ s: String, _ f: NSFont) -> AttributedString {
        let n = NSMutableAttributedString(string: s, attributes: [.font: f])
        spaced(n, f)
        var out = AttributedString(s)
        n.enumerateAttribute(.kern, in: NSRange(location: 0, length: n.length)) { k, at, _ in
            if let k = k as? Double, let r = Range(at, in: out) { out[r].swiftUI.kern = CGFloat(k) }
        }
        return out
    }

    /// Numbers that don't dance while they change.
    static func digits(_ size: CGFloat = 11, _ weight: NSFont.Weight = .regular) -> NSFont {
        found(Cut(size: size, weight: Double(weight.rawValue), width: nil)) { .monospacedDigitSystemFont(ofSize: size, weight: weight) }
    }

    /// Every number and word asks for its font whenever it is drawn, and making one takes far longer than finding it again. (Pictures are drawn on other threads, too.)
    private static func found(_ c: Cut, _ make: () -> NSFont) -> NSFont {
        fontLock.lock()
        defer { fontLock.unlock() }
        if let f = fonts[c] { return f }
        let f = make()
        fonts[c] = f
        return f
    }
    private struct Cut: Hashable { let size: CGFloat, weight: Double, width: Double? }
    nonisolated(unsafe) private static var fonts: [Cut: NSFont] = [:]
    private static let fontLock = NSLock()

    /// The colors of a clip on the timeline.
    struct Tint {
        let body: NSColor
        let bar: NSColor
        let edge: NSColor
        let ink: NSColor
        init(_ body: UInt32, _ bar: UInt32, _ edge: UInt32, _ ink: UInt32 = 0xF3EFFB) { self.body = hex(body); self.bar = hex(bar); self.edge = hex(edge); self.ink = hex(ink) }
    }

    static func tint(_ clip: Clip) -> Tint { clip.color.flatMap { palette[$0] } ?? kinds[clip.kind] ?? kinds[.video]! }

    static let kinds: [ClipKind: Tint] = [
        .video: Tint(0x3E3163, 0x59458F, 0x8E6FDB),
        .image: Tint(0x4C2F5E, 0x6E4389, 0xB278D6),
        .audio: Tint(0x203C48, 0x2C5667, 0x5FA9C4),
        .text: Tint(0x54401F, 0x7A5D2C, 0xD0A356),
        .shape: Tint(0x572E44, 0x7D4162, 0xD680AA),
        .solid: Tint(0x3A3843, 0x53505F, 0x8F8A9F),
        .adjustment: Tint(0x2E3346, 0x434A66, 0x8591C4),
        .comp: Tint(0x24453A, 0x33644F, 0x6FBF98),
        .null: Tint(0x2A2832, 0x3A3745, 0x6E697C),
    ]
    static let palette: [String: Tint] = [
        "violet": Tint(0x3E3163, 0x59458F, 0x8E6FDB), "ice": Tint(0x203C48, 0x2C5667, 0x5FA9C4), "green": Tint(0x24453A, 0x33644F, 0x6FBF98), "amber": Tint(0x54401F, 0x7A5D2C, 0xD0A356),
        "brick": Tint(0x55291F, 0x7C3D2E, 0xD67A60), "rose": Tint(0x572E44, 0x7D4162, 0xD680AA), "slate": Tint(0x31343F, 0x474C5C, 0x8B92A8),
    ]

    static func color(named n: String?) -> NSColor? {
        switch n {
        case "violet": return accent
        case "ice": return ice
        case "green": return good
        case "amber": return warn
        case "brick": return bad
        case "rose": return rose
        case "slate": return hex(0x9AA3AB)
        default: return nil
        }
    }

    static func symbol(_ k: ClipKind) -> String {
        switch k {
        case .video: return "film"
        case .image: return "photo"
        case .audio: return "waveform"
        case .text: return "textformat"
        case .shape: return "square.on.circle"
        case .solid: return "square.fill"
        case .adjustment: return "slider.horizontal.below.rectangle"
        case .comp: return "square.stack.3d.up"
        case .null: return "scope"
        }
    }

    static func word(_ k: ClipKind) -> String {
        switch k {
        case .comp: return "Nested Clip"
        case .null: return "Null"
        default: return k.rawValue.prefix(1).uppercased() + k.rawValue.dropFirst()
        }
    }
}

extension NSColor {
    var ui: Color { Color(nsColor: self) }
    func faded(_ a: CGFloat) -> NSColor { withAlphaComponent(alphaComponent * a) }
}

extension NSFont {
    var ui: Font { Font(self as CTFont) }
}

extension RGBA {
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    init(_ c: NSColor) {
        let s = c.usingColorSpace(.sRGB) ?? .white
        self.init(Double(s.redComponent), Double(s.greenComponent), Double(s.blueComponent), Double(s.alphaComponent))
    }
}
