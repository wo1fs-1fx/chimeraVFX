import CoreGraphics
import CoreText
import EditCore
import Foundation

/// A font family, for the font menu.
public struct FontFamily: Sendable, Hashable, Identifiable {
    public var name: String
    /// The weights it comes in, lightest first: 100 thin, 400 regular, 700 bold, 900 black.
    public var weights: [Double]
    /// It has drawn italics. Without them slanted letters are made from the upright ones.
    public var italic: Bool
    /// Every weight between the first and the last works, not only the listed ones.
    public var variable: Bool
    /// The letter widths it has, in percent of normal.
    public var widths: ClosedRange<Double>
    /// Comes with the app, so it looks the same on every Mac.
    public var bundled: Bool
    public var id: String { name }
}

/// Finds the face of a family that comes closest to what was asked for.
enum TextFonts {
    static let bundled = "Archivo"

    /// A font to lay out text with.
    struct Choice {
        let descriptor: CTFontDescriptor
        /// Its letters are slanted already.
        let italic: Bool
        /// The family isn't on this Mac; our own font stands in.
        let missing: Bool
    }

    private struct Face {
        let descriptor: CTFontDescriptor
        let weight: ClosedRange<Double>
        let width: ClosedRange<Double>
        let italic: Bool
        /// Axes of a variable font by tag, with their limits.
        let axes: [Int: ClosedRange<Double>]
    }

    private static let weightAxis = 0x7767_6874, widthAxis = 0x7764_7468, slantAxis = 0x736C_6E74, italicAxis = 0x6974_616C

    private struct Query: Hashable { let family: String, weight: Double, width: Double, italic: Bool }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var families: [String: (faces: [Face], missing: Bool)] = [:]
    nonisolated(unsafe) private static var choices: [Query: Choice] = [:]
    nonisolated(unsafe) private static var catalogue: [FontFamily]?
    nonisolated(unsafe) private static var edition = 0

    /// Changes when fonts are installed or removed, so layouts made before are not used any more.
    static var version: Int {
        _ = watching
        lock.lock(); defer { lock.unlock() }
        return edition
    }

    private static let watching: Void = {
        let forget: CFNotificationCallback = { _, _, _, _, _ in
            TextFonts.lock.lock(); defer { TextFonts.lock.unlock() }
            TextFonts.families = [:]; TextFonts.choices = [:]; TextFonts.catalogue = nil; TextFonts.edition += 1
        }
        for center in [CFNotificationCenterGetLocalCenter(), CFNotificationCenterGetDistributedCenter()] {
            CFNotificationCenterAddObserver(center, nil, forget, kCTFontManagerRegisteredFontsChangedNotification, nil, .deliverImmediately)
        }
    }()

    // MARK: Choosing

    static func choose(_ family: String, weight: Double, width: Double, italic: Bool) -> Choice {
        let q = Query(family: family.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), weight: weight, width: width, italic: italic)
        lock.lock()
        if let c = choices[q] { lock.unlock(); return c }
        let known = families[q.family]
        lock.unlock()
        let (faces, missing) = known ?? find(q.family)
        let c = pick(faces, q, missing)
        lock.lock()
        families[q.family] = (faces, missing)
        // Animated weights make many of these.
        if choices.count > 2000 { choices = [:] }
        choices[q] = c
        lock.unlock()
        return c
    }

    private static func pick(_ faces: [Face], _ q: Query, _ missing: Bool) -> Choice {
        func away(_ x: Double, _ r: ClosedRange<Double>) -> Double { max(0, r.lowerBound - x, x - r.upperBound) }
        // Width first, then italics, then weight: a condensed bold is no stand-in for a normal one.
        func score(_ f: Face) -> Double {
            let far = away(q.weight, f.weight), lighter = f.weight.upperBound < q.weight
            // Between two equally near weights bold goes bolder and light goes lighter.
            let tie = far > 0 && lighter == (q.weight >= 500) ? 0.5 : 0
            let slant = f.italic != q.italic ? (f.axes[slantAxis] != nil || f.axes[italicAxis] != nil ? 1.0 : 2000.0) : 0
            return away(q.width, f.width) * 100_000 + slant + far + tie + (f.axes.isEmpty ? 0.25 : 0)
        }
        guard let f = faces.min(by: { score($0) < score($1) }) else {
            return Choice(descriptor: CTFontDescriptorCreateWithNameAndSize("Helvetica" as CFString, 0), italic: false, missing: true)
        }
        var set: [NSNumber: NSNumber] = [:]
        func put(_ tag: Int, _ x: Double) { if let r = f.axes[tag] { set[NSNumber(value: tag)] = NSNumber(value: x.clamped(r.lowerBound, r.upperBound)) } }
        put(weightAxis, q.weight)
        put(widthAxis, q.width)
        var italic = f.italic
        if q.italic, !italic, f.axes[italicAxis] != nil || f.axes[slantAxis] != nil {
            put(italicAxis, 1)
            put(slantAxis, -12)
            italic = true
        }
        let d = set.isEmpty ? f.descriptor : CTFontDescriptorCreateCopyWithAttributes(f.descriptor, [kCTFontVariationAttribute: set] as CFDictionary)
        return Choice(descriptor: d, italic: italic, missing: missing)
    }

    // MARK: Finding families

    /// Names people and other programs use for fonts that go by another one here.
    private static let aliases: [String: String] = [
        "system": ".AppleSystemUIFont", "system-ui": ".AppleSystemUIFont", "-apple-system": ".AppleSystemUIFont", "san francisco": ".AppleSystemUIFont", "sans-serif": ".AppleSystemUIFont", "sans": ".AppleSystemUIFont",
        "sf pro": ".AppleSystemUIFont", "sf pro display": ".AppleSystemUIFont", "sf pro text": ".AppleSystemUIFont", "sf pro rounded": ".AppleSystemUIFontRounded", "rounded": ".AppleSystemUIFontRounded",
        "new york": ".AppleSystemUIFontSerif", "serif": ".AppleSystemUIFontSerif", "sf mono": ".AppleSystemUIFontMonospaced", "monospace": ".AppleSystemUIFontMonospaced", "monospaced": ".AppleSystemUIFontMonospaced",
        "mono": ".AppleSystemUIFontMonospaced", "cursive": "Snell Roundhand", "script": "Snell Roundhand", "handwriting": "Bradley Hand", "times": "Times New Roman",
    ]

    /// The faces of a family; ours when there is no such font. A single face can be named too ("Futura Condensed ExtraBold").
    private static func find(_ name: String) -> ([Face], Bool) {
        // (Ours is read from its file. To register it takes 8 ms, and most commands ask for no other.)
        if name.isEmpty || name == bundled.lowercased() { return (own, false) }
        _ = Fonts.ready
        func match(_ key: CFString, _ n: String) -> [Face] {
            let d = CTFontDescriptorCreateWithAttributes([key: n] as CFDictionary)
            let list = CTFontDescriptorCreateMatchingFontDescriptors(d, [key] as NSSet as CFSet) as? [CTFontDescriptor] ?? []
            return list.map(face)
        }
        for n in [name, aliases[name]].compactMap({ $0 }) {
            for key in [kCTFontFamilyNameAttribute, kCTFontNameAttribute] {
                let f = match(key, n)
                if !f.isEmpty { return (f, false) }
            }
        }
        return (own, true)
    }

    /// Our own font, read from the app's files, so it doesn't have to be installed or registered.
    private static let own: [Face] = {
        let u = Places.resources.appendingPathComponent("Archivo.ttf")
        let list = CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor] ?? []
        if let f = list.first { return [face(f)] }
        return (CTFontDescriptorCreateMatchingFontDescriptors(CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: "Helvetica Neue"] as CFDictionary), nil) as? [CTFontDescriptor] ?? []).map(face)
    }()

    private static func face(_ d: CTFontDescriptor) -> Face {
        let traits = CTFontDescriptorCopyAttribute(d, kCTFontTraitsAttribute) as? [CFString: Any] ?? [:]
        func trait(_ k: CFString) -> Double { (traits[k] as? NSNumber)?.doubleValue ?? 0 }
        var axes: [Int: ClosedRange<Double>] = [:]
        for a in CTFontDescriptorCopyAttribute(d, kCTFontVariationAxesAttribute) as? [[CFString: Any]] ?? [] {
            guard let id = (a[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.intValue, let lo = (a[kCTFontVariationAxisMinimumValueKey] as? NSNumber)?.doubleValue,
                  let hi = (a[kCTFontVariationAxisMaximumValueKey] as? NSNumber)?.doubleValue, lo < hi else { continue }
            axes[id] = lo...hi
        }
        // Old Apple fonts count their axes from 1 instead of in hundreds; their named faces are used as they are.
        if let w = axes[weightAxis], w.upperBound < 100 { axes[weightAxis] = nil; axes[widthAxis] = nil }
        let style = CTFontDescriptorCopyAttribute(d, kCTFontStyleNameAttribute) as? String ?? ""
        let w = weight(style, trait(kCTFontWeightTrait)), wide = 100 + trait(kCTFontWidthTrait) * 125
        return Face(descriptor: d, weight: axes[weightAxis] ?? w...w, width: axes[widthAxis] ?? wide...wide, italic: trait(kCTFontSlantTrait) > 0.001, axes: axes)
    }

    /// 100…900 from a style name, or from the font's own measure when the name doesn't say.
    static func weight(_ style: String, _ trait: Double) -> Double {
        let s = style.lowercased().filter { $0.isLetter || $0.isNumber }
        // Apple's families have an UltraLight below Thin; everywhere else Thin is the lightest.
        if s.contains("ultralight"), trait < -0.75 { return 100 }
        let names: [(String, Double)] = [
            ("hairline", 100), ("extralight", 200), ("ultralight", 200), ("semilight", 350), ("demilight", 350), ("thin", 120), ("extrabold", 800), ("ultrabold", 800), ("semibold", 600), ("demibold", 600),
            ("extrablack", 900), ("ultrablack", 900), ("black", 900), ("heavy", 800), ("bold", 700), ("demi", 600), ("medium", 500), ("light", 300), ("regular", 400), ("roman", 400), ("book", 400),
        ]
        if let n = names.first(where: { s.contains($0.0) }) { return n.1 }
        let scale: [(Double, Double)] = [(-0.8, 100), (-0.6, 200), (-0.4, 300), (0, 400), (0.23, 500), (0.3, 600), (0.4, 700), (0.56, 800), (0.62, 900)]
        guard let i = scale.firstIndex(where: { trait < $0.0 }), i > 0 else { return trait < 0 ? 100 : 900 }
        let a = scale[i - 1], b = scale[i]
        return a.1 + (b.1 - a.1) * (trait - a.0) / (b.0 - a.0)
    }

    // MARK: The menu

    /// Every family on this Mac, ours first. The first call takes about a quarter of a second.
    static func all() -> [FontFamily] {
        lock.lock()
        if let c = catalogue { lock.unlock(); return c }
        let started = edition
        lock.unlock()
        _ = watching
        let names = (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).filter { !$0.hasPrefix(".") && $0 != bundled }
        var out = [family(bundled, own, bundled: true)]
        for n in names {
            let d = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: n] as CFDictionary)
            let list = CTFontDescriptorCreateMatchingFontDescriptors(d, [kCTFontFamilyNameAttribute] as NSSet as CFSet) as? [CTFontDescriptor] ?? []
            if !list.isEmpty { out.append(family(n, list.map(face), bundled: false)) }
        }
        lock.lock(); defer { lock.unlock() }
        if edition == started { catalogue = out }
        return out
    }

    private static func family(_ name: String, _ faces: [Face], bundled: Bool) -> FontFamily {
        var weights: Set<Double> = [], variable = false
        for f in faces {
            if f.axes[weightAxis] != nil {
                variable = true
                weights.formUnion(stride(from: 100.0, through: 900, by: 100).filter { f.weight.contains($0) })
            } else { weights.insert((f.weight.lowerBound / 100).rounded() * 100) }
        }
        let lo = faces.map(\.width.lowerBound).min() ?? 100, hi = faces.map(\.width.upperBound).max() ?? 100
        let italic = faces.contains { $0.italic || $0.axes[italicAxis] != nil || $0.axes[slantAxis] != nil }
        return FontFamily(name: name, weights: weights.sorted(), italic: italic, variable: variable, widths: lo...hi, bundled: bundled)
    }
}
