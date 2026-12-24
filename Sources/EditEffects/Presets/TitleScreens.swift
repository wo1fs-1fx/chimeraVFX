import EditCore
import Foundation

/// Titles that own the middle of the frame.
enum TitleScreens {
    static let all: [TitlePreset] = [clean, headline, elegant, splitLine, boxed, outline, cinematic, chapter, glitch, chrome, arcade, neon, sunset, label, typewriter]

    private static let soft = RGBA(1, 1, 1, 0.9)

    private static let clean: TitlePreset = .make(
        "cleanTitle", "Clean Title", .title, "A bold line with a quiet one below, in the middle of the frame. It suits nearly everything.",
        tags: ["center", "simple", "minimal", "intro", "opener", "subtitle", "tutorial", "how to", "school", "holiday"], [("Title", "Made by Hand"), ("Subtitle", "A short film about paper")]) { b in
        let a = b.fit(0, Face(700, tracking: -1.5, leading: 100), 140, lines: 2), c = b.fit(1, Face(500, tracking: 0.5, leading: 130), 52, room: b.inner * 0.86, lines: 2)
        let y = b.stack([a, c], gaps: [58])
        b.type("Title", a, y: y[0], free: true, until: 0.12, in: .type(.words(0, 0.34, own: 0.95, gap: 0.09) { $0.blur = 0.07 }), out: .type(.words(0, -0.2, own: 0.4, gap: 0.03) { $0.ease = "easeOut" }))
        b.type("Subtitle", c, y: y[1], soft, free: true, from: 0.4, in: .move("riseIn", 0.8, amount: 0.6), out: .move("fadeOut", 0.4))
    }

    private static let headline: TitlePreset = .make(
        "bigHeadline", "Big Headline", .title, "Heavy capitals that fill the frame, word by word. For statements and openers.",
        tags: ["bold", "huge", "uppercase", "poster", "intro", "impact", "birthday", "party", "celebration", "new year", "announcement", "sale"], [("Headline", "Nothing is ever finished")]) { b in
        let a = b.fit(0, Face(900, width: 108, tracking: -2.5, leading: 90, upper: true), 250, room: b.inner * 1.03, lines: b.tall ? 5 : 3, height: b.h * (b.tall ? 0.6 : 0.74), least: 0.3)
        b.type("Headline", a, y: 0, free: true, in: .type(.words(0, 0.75, own: 0.75, gap: 0.08)), out: .type(.words(0, 0.5, own: 0.4, gap: 0.035) { $0.ease = "easeOut" }))
    }

    private static let elegant: TitlePreset = .make(
        "elegantTitle", "Thin and Wide", .title, "Light capitals with a lot of air between them and an italic line below. For weddings, portraits, fashion and calm films.",
        tags: ["thin", "wide", "tracking", "elegant", "luxury", "wedding", "serif", "love", "romantic", "anniversary", "beauty"], [("Title", "First Light"), ("Subtitle", "Spring collection")], duration: 5, least: 3) { b in
        let a = b.fit(0, Face(320, tracking: 34, leading: 150, upper: true), 92, lines: 2), c = b.fit(1, Face("Baskerville", 600, italic: true, leading: 125), 60, lines: 2)
        let y = b.stack([a, a == nil || c == nil ? nil : Copy(text: "", face: Face(400), size: 1, room: 1, lines: [0], capital: 2 * b.u), c], gaps: [62, 54])
        b.type("Title", a, y: y[0], free: true, until: 0.15, in: .move("trackingClose", 2), out: .move("trackingOpen", 0.9))
        if a != nil, c != nil {
            let i = b.bar("Line", at: Vec2(0, y[1]), size: Vec2(150, 4) * b.u, b.accent, from: 0.5, until: 0.1, out: .move("fadeOut", 0.5))
            b.grow(i, from: .middle, 1.4, out: nil)
        }
        b.type("Subtitle", c, y: y[2], soft, free: true, from: 0.8, in: .move("blurIn", 1.1), out: .move("fadeOut", 0.7))
    }

    private static let splitLine: TitlePreset = .make(
        "splitLine", "Line Reveal", .title, "A line grows out of the middle; the title rises out of it and the subtitle sinks out of it.",
        tags: ["line", "mask", "matte", "reveal", "corporate", "clean", "business", "product"], [("Title", "The Workshop"), ("Subtitle", "Season two")]) { b in
        let a = b.fit(0, Face(800, tracking: -1, leading: 98), 124, lines: 2), c = b.fit(1, Face(500, tracking: 1, leading: 125), 52, lines: 2)
        let gap = 34 * b.u, line = 6 * b.u, up = (a?.height ?? 0) + 2 * gap, down = (c?.height ?? 0) + 2 * gap
        let y = c == nil ? up / 2 - gap : (a == nil ? gap - down / 2 : (up - down) / 2)
        let wide = max(a?.width ?? 0, c?.width ?? 0) + 40 * b.u
        let i = b.bar("Line", at: Vec2(0, y), size: Vec2(min(wide, b.inner), line), b.accent, round: line / 2)
        b.grow(i, from: .middle, 0.7, .turn, out: 0.55)
        // The windows end at the line: what is beyond it can't be seen yet.
        for (copy, name, side, high, wait) in [(a, "Title", -1.0, up, 0.4), (c, "Subtitle", 1.0, down, 0.55)] {
            guard let copy else { continue }
            let window = b.bar(name + " Window", at: Vec2(0, y + side * (line / 2 + (high + copy.size) / 2)), size: Vec2(b.w, high + copy.size), .white, from: wait, until: 0.15)
            let t = b.type(name, copy, y: y + side * (line / 2 + gap + copy.height / 2), side < 0 ? .white : soft, free: true, from: wait, until: 0.15)
            b.slide(t, from: Vec2(0, -side * (high + copy.size * 0.3)))
            b.cut(t, by: window)
        }
    }

    private static let boxed: TitlePreset = .make(
        "boxedTitle", "Boxed Title", .title, "An outline draws itself around the title, with a small label on its edge.",
        tags: ["frame", "border", "outline", "event", "label", "invitation", "product"], [("Title", "Open House"), ("Label", "Saturday, 4 PM")]) { b in
        let a = b.fit(0, Face(800, tracking: 2, leading: 104, upper: true), 112, room: b.inner - 180 * b.u, lines: 3), c = b.fit(1, Face(700, tracking: 4, leading: 120, upper: true), 32, room: b.inner * 0.7, lines: 2)
        // Without a title there is nothing to put a frame around, and the label stands alone.
        var edge = 0.0
        if let a {
            let size = Vec2(max(a.width, (c?.width ?? 0) + 80 * b.u) + 150 * b.u, a.height + 140 * b.u)
            let i = b.bar("Frame", at: .zero, size: size, .clear, ["stroke": .color(.white), "strokeWidth": .number(7 * b.u), "roundCaps": false], until: 0)
            b.key(i, "trimEnd", [(0, 0, .turn), (1, 100, .end)])
            b.key(i, "trimStart", [(-0.6, 0, .turn), (Board.end, 100, .end)])
            edge = size.y / 2
        }
        b.type("Title", a, y: 0, free: true, from: 0.35, until: 0.25, in: .type(.letters(0, 0.4, own: 0.6, gap: 0.03)), out: .move("fadeOut", 0.3))
        b.type("Label", c, y: edge, Board.ink(on: b.accent), ["boxColor": .color(b.accent), "boxPadding": .number(20 * b.u), "boxRound": .number(4 * b.u)], from: a == nil ? 0 : 0.65, until: a == nil ? 0 : 0.3, in: "popIn", out: .move("popOut", 0.3))
    }

    private static let outline: TitlePreset = .make(
        "outlineStack", "Outline Stack", .title, "The same words three times: hollow, solid, hollow. The copies slide out from behind the middle one.",
        tags: ["hollow", "stack", "repeat", "echo", "sport", "poster", "workout", "dance"], [("Title", "On the Road")]) { b in
        guard let a = b.fit(0, Face(900, width: 104, tracking: -1, leading: 92, upper: true), 210, lines: 2, height: b.h * 0.24, least: 0.34) else { return }
        let step = a.height + 0.3 * a.capital * (a.lines.count > 1 ? 1.4 : 1)
        for side in [-1.0, 1] {
            let i = b.type(side < 0 ? "Upper Outline" : "Lower Outline", a, y: 0, .white, ["strokeOnly": true, "strokeWidth": .number(max(1.5, a.size * 0.016))], from: 0.2)
            b.track(i, "position", [(0, .point(.zero), .attack), (0.55, .point(Vec2(0, side * step * 1.06)), .swing), (0.85, .point(Vec2(0, side * step)), .end), (-0.55, .point(Vec2(0, side * step)), .turn), (Board.end, .point(.zero), .end)])
            b.key(i, "opacity", [(0, 0, .fade), (0.15, 100, .end), (-0.12, 100, .fade), (Board.end, 0, .end)])
        }
        b.type("Title", a, y: 0, b.accent, in: "popIn", out: .move("popOut", 0.35))
    }

    private static let cinematic: TitlePreset = .make(
        "cinematicTitle", "Cinematic", .title, "Wide letters that drift apart very slowly, out of the dark and back. For films and trailers.",
        tags: ["film", "movie", "trailer", "intro", "wide", "tracking", "slow", "epic", "travel", "nature", "adventure"], [("Title", "The Long Way Home"), ("Subtitle", "A film by Ada Holm")], duration: 6, least: 3.6) { b in
        // Measured at its widest, so it still fits at the end.
        let a = b.fit(0, Face(600, width: 125, tracking: 31, leading: 150, upper: true), 84, lines: 2), c = b.fit(1, Face(600, width: 112, tracking: 20, leading: 150, upper: true), 36, lines: 2)
        let y = b.stack([a, c], gaps: [66])
        let i = b.type("Title", a, y: y[0], free: true, in: .move("blurIn", 1.6), out: .move("fadeOut", 1.1))
        // Several lines would break elsewhere on the way: those grow instead.
        if a?.lines.count == 1 { b.key(i, "tracking", [(0, 21, .even), (Board.end, 31, .end)]) } else { b.key(i, "scale", [(0, 94, .even), (Board.end, 100, .end)]) }
        b.type("Subtitle", c, y: y[1], soft, free: true, from: 1.1, until: 0.2, in: .move("fadeIn", 1.2), out: .move("fadeOut", 0.8))
    }

    private static let chapter: TitlePreset = .make(
        "chapterTitle", "Chapter", .title, "A large number, a line and the chapter's name. For series, lectures and long videos.",
        tags: ["number", "section", "part", "episode", "documentary", "lesson", "course"], [("Number", "01"), ("Title", "Finding the Clay"), ("Subtitle", "Lisbon, 2019")]) { b in
        let n = b.fit(0, Face(800, width: 80, tracking: -2), 330, room: b.inner * (b.tall ? 1 : 0.36), least: 0.2)
        let gap = 60 * b.u, line = 7 * b.u, room = b.tall ? b.inner : b.inner - (n?.width ?? 0) - 2 * gap
        let a = b.fit(1, Face(700, tracking: -1, leading: 104), 106, room: room, lines: 3), c = b.fit(2, Face(500, leading: 125), 52, room: room, lines: 2)
        let texts = [a, c].compactMap { $0 }, high = texts.map(\.height).reduce(0, +) + (texts.count > 1 ? 46 * b.u : 0)
        // Beside each other with an upright line between them, or in tall frames below each other.
        let number = n.map { b.tall ? $0.height + 2 * gap : $0.width + 2 * gap } ?? 0, whole = number + (b.tall ? high : texts.map(\.width).max() ?? 0)
        let left = b.tall ? b.left : -whole / 2, x = b.tall ? left : left + number, y = b.stack([a, c], gaps: [46], y: b.tall ? (number / 2) : 0)
        b.type("Number", n, x: left, y: b.tall ? ((n?.height ?? 0) - whole) / 2 : 0, edge: .left, b.accent, free: true, in: .type(.letters(0, 0.8, own: 0.8, gap: 0.1)), out: .move("fadeOut", 0.35))
        if let n {
            let i = b.tall ? b.bar("Line", at: Vec2(left + 70 * b.u, n.height - whole / 2 + gap), size: Vec2(140 * b.u, line), .white, from: 0.2)
                : b.bar("Line", at: Vec2(x - gap, 0), size: Vec2(line, max(n.height, high)), .white, from: 0.2)
            b.grow(i, from: b.tall ? .left : .bottom, 0.8)
        }
        b.type("Title", a, x: x, y: y[0], edge: .left, .white, free: true, from: 0.4, until: 0.05, in: .type(.rows(-0.5, 0)), out: .move("fadeOut", 0.35))
        b.type("Subtitle", c, x: x, y: y[1], edge: .left, soft, free: true, from: 0.55, until: 0.1, in: .type(.rows(-0.9, 0)), out: .move("fadeOut", 0.3))
    }

    private static let glitch: TitlePreset = .make(
        "glitchTitle", "Glitch Title", .title, "Broken into red and cyan, it jumps into place, twitches once more and is cut off.",
        tags: ["error", "digital", "rgb", "cyber", "tech", "gaming", "hacker", "horror", "halloween"], [("Title", "Signal Lost"), ("Subtitle", "Please stand by")]) { b in
        let a = b.fit(0, Face(900, width: 110, tracking: -2, leading: 92, upper: true), 180, lines: 2), c = b.fit(1, Face(650, tracking: 14, leading: 130, upper: true), 42, lines: 2)
        let y = b.stack([a, c], gaps: [56]), u = b.u
        for (name, color, side) in [("Red", RGBA(hex: 0xFF2B4E), -1.0), ("Cyan", RGBA(hex: 0x19E3FF), 1)] {
            let i = b.type(name, a, y: y[0], color, in: .move("glitchIn", 0.5), out: .move("glitchOut", 0.45))
            if let i { b.clips[i].blend = .screen }
            // The colors stay a little apart, and jump twice more while the title stands.
            func at(_ x: Double, _ dy: Double = 0) -> Value { .point(Vec2(side * x * u, y[0] + side * dy * u)) }
            b.track(i, "position", [(0, at(46, 4), .step), (0.1, at(-22), .step), (0.2, at(60, -8), .step), (0.33, at(14), .step), (0.42, at(4, 1), .step), (1.35, at(30, -3), .step), (1.42, at(-12, 6), .step), (1.5, at(4, 1), .step),
                                  (-1.05, at(-18, 2), .step), (-0.98, at(26), .step), (-0.9, at(4, 1), .step), (-0.4, at(38, 5), .step), (-0.2, at(-52), .step), (Board.end, at(70), .end)])
        }
        let i = b.type("Title", a, y: y[0], in: .move("glitchIn", 0.5), out: .move("glitchOut", 0.45))
        b.effect(i, "digitalGlitch", ["amount": 22])
        b.type("Subtitle", c, y: y[1], soft, free: true, from: 0.55, until: 0.3, in: .type(.letters(own: 0.02, gap: 0.025) { $0.ease = "hold"; $0.order = "random" }), out: .move("glitchOut", 0.3))
    }

    private static let chrome: TitlePreset = .make(
        "chromeTitle", "Chrome Y2K", .title, "Liquid metal letters with stars flashing on them, as on a CD cover from 2001.",
        tags: ["y2k", "metal", "2000s", "liquid", "bling", "pop", "silver"], [("Title", "Forever"), ("Subtitle", "The remix")]) { b in
        let a = b.fit(0, Face(900, width: 125, italic: true, tracking: -3, leading: 94), 260, lines: 2, height: b.h * 0.56), c = b.fit(1, Face(750, width: 125, tracking: 24, leading: 130, upper: true), 44, lines: 2)
        let y = b.stack([a, c], gaps: [64])
        let i = b.type("Title", a, y: y[0], RGBA(hex: 0xFFFFFF), ["fill2": .color(RGBA(hex: 0x66769B)), "strokeColor": .color(RGBA(hex: 0xE9EEFF)), "strokeWidth": .number(max(1, (a?.size ?? 0) * 0.02))], in: .move("zoomIn", 1), out: .move("zoomPast", 0.6))
        b.effect(i, "liquidChrome", b.wanted.map { ["metal": "own", "color": .color($0)] } ?? [:])
        b.effect(i, "bling")
        // (Its own shadow would turn into chrome as well.)
        b.effect(i, "dropShadow", ["distance": 6, "angle": 90, "soft": 34, "opacity": 55, "spread": 20, "color": .color(RGBA(hex: 0x000000))])
        if let a {
            // Four-pointed stars flash up on the letters.
            for (n, spot, size, wait) in [(1, Vec2(-0.41, -1), 150.0, 0.8), (2, Vec2(0.37, 1), 110, 1.15)] {
                let s = b.add(.shape, "Sparkle \(n)", at: Vec2(a.width * spot.x, y[0] + spot.y * (a.height / 2 + a.capital * 0.06)), size: Vec2(size, size) * b.u, ["shape": "star", "points": 4, "inner": 9, "fill": .color(.white)], from: wait, until: 0.6)
                b.key(s, "scale", [(0, 0, .attack), (0.3, 100, .swing), (0.75, 35, .swing), (1.25, 85, .swing), (Board.end, 0, .end)])
                b.key(s, "rotation", [(0, -40, .settle), (Board.end, 60, .end)])
            }
        }
        b.type("Subtitle", c, y: y[1], b.accent, free: true, from: 0.6, until: 0.25, in: .move("trackingClose", 1.2), out: .move("fadeOut", 0.35))
    }

    private static let arcade: TitlePreset = .make(
        "arcadeTitle", "Arcade", .title, "Blocky letters that jump in step by step, and a line that blinks until you press it.",
        tags: ["game", "pixel", "8-bit", "retro", "80s", "start screen"], [("Title", "Level One"), ("Line", "Press start")]) { b in
        let a = b.fit(0, Face("Menlo", 700, tracking: 2, leading: 112, upper: true), 170, lines: 2), c = b.fit(1, Face("Menlo", 700, tracking: 6, leading: 140, upper: true), 44, lines: 2)
        let y = b.stack([a, c], gaps: [96]), deep = max(3, (a?.size ?? 0) * 0.055)
        for (name, color, off) in [("Shadow", b.accent, deep), ("Title", RGBA.white, 0.0)] {
            let i = b.type(name, a, x: off, y: y[0] + off, color, out: .move("fadeOut", 0.05))
            b.key(i, "scale", [(0, 0, .step), (0.08, 20, .step), (0.16, 45, .step), (0.24, 75, .step), (0.32, 110, .step), (0.44, 100, .end), (-0.32, 100, .step), (-0.24, 70, .step), (-0.16, 40, .step), (-0.08, 15, .step), (Board.end, 0, .end)])
            b.effect(i, "pixelate", ["size": 9])
        }
        let i = b.type("Line", c, y: y[1], .white, from: 0.7, until: 0.32)
        var blink: [(Double, Double, Curve)] = [], t = 0.0
        while t < 60, t < b.duration - 0.7 { blink += [(t, 100, .step), (t + 0.5, 0, .step)]; t += 0.8 }
        b.key(i, "opacity", blink)
        b.effect(i, "pixelate", ["size": 5])
    }

    private static let neon: TitlePreset = .make(
        "neonSign", "Neon Sign", .title, "Glowing tubes that flicker before they stay on. Put it on a dark picture.",
        tags: ["light", "night", "bar", "glow", "tube", "80s", "club", "party", "city"], [("Sign", "Open Late")], duration: 5) { b in
        // Capitals are bent from tubes as round letters.
        let round = b.shouts(0), face = round ? Face("Arial Rounded MT Bold", 400, tracking: 8, leading: 120) : Face("Snell Roundhand", 700, leading: 112)
        guard let a = b.fit(0, face, round ? 200 : 250, room: b.inner * 0.95, lines: 2, height: b.h * 0.6) else { return }
        let thick = max(2, a.size * (round ? 0.026 : 0.02))
        let flicker: [(Double, Double, Curve)] = [(0, 0, .step), (0.1, 90, .step), (0.17, 10, .step), (0.3, 70, .step), (0.36, 0, .step), (0.62, 100, .step), (0.68, 35, .step), (0.75, 100, .end), (-1.6, 100, .step), (-1.55, 45, .step), (-1.48, 100, .step),
                                                  (-0.3, 100, .step), (-0.24, 20, .step), (-0.16, 80, .step), (-0.1, 0, .end)]
        let glow = b.type("Tube", a, y: 0, b.accent, ["strokeOnly": true, "strokeWidth": .number(thick * 2.1)])
        b.key(glow, "opacity", flicker)
        b.effect(glow, EffectRegistry.shared["neonGlow"] == nil ? "glow" : "neonGlow", ["amount": 210, "radius": .number((60 * a.size / (250 * b.u)).clamped(16, 60).rounded()), "threshold": 0, "outside": 0])
        let core = b.type("Core", a, y: 0, RGBA(hex: 0xFFF6FF), ["strokeOnly": true, "strokeWidth": .number(thick * 0.75)])
        b.key(core, "opacity", flicker)
    }

    private static let sunset: TitlePreset = .make(
        "sunsetTitle", "Retro Sunset", .title, "A striped sun comes up behind slanted letters. Pure 1986.",
        tags: ["80s", "synthwave", "sun", "outrun", "gradient", "miami", "summer", "beach"], [("Title", "Endless Drive"), ("Subtitle", "Side A")]) { b in
        let a = b.fit(0, Face(900, width: 112, italic: true, tracking: -2, leading: 94, upper: true), 170, lines: 2, height: b.h * 0.4)
        // Written across the corner of the title by hand, or set straight below it.
        let set = b.shouts(1), c = set ? b.fit(1, Face(700, width: 112, italic: true, tracking: 30), 60) : b.fit(1, Face("Snell Roundhand", 700, leading: 120), 150)
        let size = min(b.h * 0.56, b.w * 0.72), sun = Vec2(0, -size * 0.12), high = a?.height ?? 0, more = c.map { $0.height + $0.capital * (set ? 0.9 : 0.12) } ?? 0
        // Across the lower part of the sun, but never below the frame.
        let y = min(size * 0.36, b.h * 0.41 - more - high / 2)
        // A comb: solid at the top, then stripes that get thinner. Its spine lies beside the sun, where nobody sees it.
        var comb: [PathPoint] = [PathPoint(Vec2(0, 0)), PathPoint(Vec2(100, 0))], at = 44.0, stripe = 11.0
        while at < 98 {
            comb += [PathPoint(Vec2(100, at)), PathPoint(Vec2(4, at))]
            at = min(100, at + 2 + (at - 44) * 0.075)
            comb += [PathPoint(Vec2(4, at)), PathPoint(Vec2(100, at))]
            at += stripe; stripe *= 0.8
        }
        comb += [PathPoint(Vec2(100, 100)), PathPoint(Vec2(0, 100))]
        let window = b.add(.shape, "Stripes", at: sun, size: Vec2(size * 1.2, size), ["shape": "path", "path": .outline(Outline(comb)), "fill": .color(.white)])
        let i = b.add(.shape, "Sun", at: sun, size: Vec2(size, size), ["shape": "ellipse", "fill": .color(RGBA(hex: 0xFFD54A)), "fill2": .color(RGBA(hex: 0xFF2E93))], in: .move("fadeIn", 0.4), out: .move("fadeOut", 0.5))
        b.track(i, "position", [(0, .point(sun + Vec2(0, size * 0.8)), .settle), (1.5, .point(sun), .end)])
        b.cut(i, by: window)
        let line = max(2, (a?.size ?? 0) * 0.022)
        b.type("Title", a, y: y, .white, ["fill2": .color(RGBA(hex: 0xFF9BD2)), "strokeColor": .color(RGBA(hex: 0x2A0F45)), "strokeWidth": .number(line * 1.6)], from: 0.45, until: 0.1, in: .move("whipIn", 0.7), out: .move("whipOut", 0.45))
        b.type("Subtitle", c, x: set ? 0 : min((a?.width ?? 0) * 0.22, (b.inner - (c?.width ?? 0)) / 2), y: y + high / 2 + more - (c?.height ?? 0) / 2, RGBA(hex: 0x3DF0FF), ["rotation": .number(set ? 0 : max(-7, -3000 * b.u / max(1, c?.width ?? 1)))], from: 0.95, until: 0.2, in: "popIn", out: .move("fadeOut", 0.3))
    }

    private static let label: TitlePreset = .make(
        "paperLabel", "Paper Label", .title, "Two strips of paper stuck on by hand, not quite straight.",
        tags: ["craft", "scrapbook", "tape", "cut out", "diy", "typewriter", "birthday", "christmas", "kids", "family", "food", "recipe", "diary"], [("Title", "Things I kept"), ("Subtitle", "volume three")]) { b in
        let ink = RGBA(hex: 0x231F1C), a = b.fit(0, Face("American Typewriter", 700, tracking: -1, leading: 116), 112, room: b.inner - 110 * b.u, lines: 2), c = b.fit(1, Face("American Typewriter", 400, leading: 120), 44, room: b.inner * 0.7, lines: 2)
        let pad = 34 * b.u, high = (a?.height ?? 0) / 2 + pad
        func stick(_ i: Int?, _ turn: Double) {
            b.key(i, "scale", [(0, 132, .settle), (0.28, 100, .end)])
            b.key(i, "rotation", [(0, turn - 7, .settle), (0.34, turn, .end), (-0.32, turn, .depart), (Board.end, turn + 16, .end)])
        }
        let one = b.type("Title", a, y: -20 * b.u, ink, ["boxColor": .color(RGBA(hex: 0xF4EDDF)), "boxPadding": .number(pad), "boxRound": .number(2 * b.u)], until: 0.08, in: .move("fadeIn", 0.1), out: .move("dropOut", 0.4))
        stick(one, -2.4)
        let x = a == nil ? 0 : min((a?.width ?? 0) * 0.24, (b.inner - (c?.width ?? 0)) / 2 - 40 * b.u)
        let two = b.type("Subtitle", c, x: max(0, x), y: a == nil ? 0 : high - 4 * b.u + (c?.height ?? 0) / 2, Board.ink(on: b.accent), ["boxColor": .color(b.accent), "boxPadding": .number(18 * b.u), "boxRound": .number(2 * b.u)], from: 0.35, in: .move("fadeIn", 0.1), out: .move("dropOut", 0.4))
        stick(two, 2.8)
    }

    private static let typewriter: TitlePreset = .make(
        "typewriterTitle", "Typewriter", .title, "Types itself with a blinking cursor, waits, and deletes itself again.",
        tags: ["typing", "cursor", "terminal", "letter", "code", "story", "mystery", "crime"], [("Text", "It was a quiet morning\nuntil the phone rang.")], duration: 6, least: 3.5) { b in
        guard let a = b.fit(0, Face("Courier New", 700, tracking: -1, leading: 138), 84, lines: 5) else { return }
        guard let i = b.type("Typing", a, x: -a.width / 2, y: 0, edge: .left, .white, free: true, in: "typewriter", out: .move("typewriterOut", 0.8)) else { return }
        // It stays, and blinks while nothing is typed.
        b.clips[i].props["cursor"] = Prop("|")
    }
}
