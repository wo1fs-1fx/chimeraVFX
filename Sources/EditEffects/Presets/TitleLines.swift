import EditCore
import Foundation

/// Names in the lower part of the frame, and captions.
enum TitleLines {
    static let all: [TitlePreset] = [line, bar, boxes, corner, news, bubble, pop, perLine, karaoke, plain]

    private static let soft = RGBA(1, 1, 1, 0.9), dark = RGBA(hex: 0x15131A)
    private static let person = [("Name", "Ada Holm"), ("Role", "Ceramic artist")]

    /// Two lines at the lower left that keep clear of `pad` on every side, with the middles of both.
    private static func pair(_ b: Board, _ name: Face, _ size: Double, _ role: Face, _ small: Double, pad: Vec2, gap: Double) -> (a: Copy?, c: Copy?, size: Vec2, y: [Double], left: Double) {
        let room = min(b.inner, 1300 * b.u) - 2 * pad.x
        let a = b.fit(0, name, size, room: room, lines: 2), c = b.fit(1, role, small, room: room, lines: 2), list = [a, c].compactMap { $0 }
        let high = list.map(\.height).reduce(0, +) + (list.count > 1 ? gap * b.u : 0) + 2 * pad.y
        return (a, c, Vec2((list.map(\.width).max() ?? 0) + 2 * pad.x, high), b.stack([a, c], gaps: [gap], y: b.ground - high / 2), b.left + pad.x)
    }

    private static let line: TitlePreset = .make(
        "lowerLine", "Clean Line", .lowerThird, "A thin upright line grows, and name and role slide out from behind it. Interviews, documentaries, work.",
        tags: ["name", "interview", "simple", "minimal", "corporate"], person, duration: 5) { b in
        let p = pair(b, Face(700, tracking: -0.5, leading: 104), 68, Face(500, leading: 125), 44, pad: Vec2(40, 12) * b.u, gap: 30), thick = 9 * b.u, y = b.ground - p.size.y / 2
        let i = b.bar("Line", at: Vec2(b.left + thick / 2, y), size: Vec2(thick, p.size.y), b.accent)
        b.grow(i, from: .bottom, 0.6, out: 0.35)
        // Shows everything to the right of the line.
        let window = b.bar("Window", at: Vec2(b.left + thick + b.w / 2, y), size: Vec2(b.w, p.size.y + 80 * b.u), .white, from: 0.2, until: 0.2)
        for (n, name, copy, color) in [(0, "Name", p.a, RGBA.white), (1, "Role", p.c, soft)] {
            guard let copy else { continue }
            let t = b.type(name, copy, x: p.left, y: p.y[n], edge: .left, color, free: true, from: 0.2, until: 0.2)
            b.slide(t, from: Vec2(-copy.width - 50 * b.u, 0), 0.9, wait: Double(n) * 0.12, out: 0.45, early: n == 0 ? 0 : 0.08)
            b.cut(t, by: window)
        }
    }

    private static let bar: TitlePreset = .make(
        "lowerBar", "Solid Bar", .lowerThird, "A dark bar with an accent on its edge. Readable on any picture.",
        tags: ["name", "news", "business", "box", "presentation"], person, duration: 5) { b in
        let strip = 12 * b.u, p = pair(b, Face(700, tracking: -0.5, leading: 104), 60, Face(500, leading: 125), 40, pad: Vec2(44, 34) * b.u, gap: 28), y = b.ground - p.size.y / 2
        let back = b.bar("Bar", at: Vec2(b.left + p.size.x / 2, y), size: p.size, dark.faded(0.92), from: 0.1)
        b.grow(back, from: .left, 0.7, out: 0.45, early: 0.12)
        let edge = b.bar("Edge", at: Vec2(b.left + strip / 2, y), size: Vec2(strip, p.size.y), b.accent)
        b.grow(edge, from: .bottom, 0.4, out: 0.3)
        b.type("Name", p.a, x: p.left, y: p.y[0], edge: .left, .white, from: 0.35, until: 0.3, in: .type(.rows(0, 0.45, own: 0.7)), out: .move("fadeOut", 0.25))
        b.type("Role", p.c, x: p.left, y: p.y[1], edge: .left, soft, from: 0.47, until: 0.3, in: .type(.rows(0, 0.6, own: 0.7)), out: .move("fadeOut", 0.25))
    }

    private static let boxes: TitlePreset = .make(
        "lowerBoxes", "Two Boxes", .lowerThird, "The name in a white box, the role in a colored one below it.",
        tags: ["name", "two-tone", "color", "event", "sport", "bold"], person, duration: 5) { b in
        let room = min(b.inner, 1300 * b.u), pad = 30 * b.u
        let a = b.fit(0, Face(800, tracking: -0.5, leading: 104), 62, room: room - 2 * pad, lines: 2), c = b.fit(1, Face(600, tracking: 1, leading: 125), 38, room: room - 2 * pad, lines: 2)
        var low = b.ground
        // From the lowest up; the name still starts first.
        for (name, copy, fill, wait, inset) in [("Role", c, b.accent, 0.14, 24.0), ("Name", a, RGBA.white, 0.0, 28)] {
            guard let copy else { continue }
            let size = Vec2(copy.width + 2 * pad, copy.height + 2 * inset * b.u), y = low - size.y / 2
            let i = b.bar(name + " Box", at: Vec2(b.left + size.x / 2, y), size: size, fill, from: wait)
            b.grow(i, from: .left, 0.65, out: 0.4, early: 0.14 - wait)
            b.type(name, copy, x: b.left + pad, y: y, edge: .left, name == "Name" ? dark : Board.ink(on: fill), from: wait + 0.18, until: 0.34, in: .type(.rows(-0.6, 0, own: 0.7)), out: .move("fadeOut", 0.2))
            low -= size.y
        }
    }

    private static let corner: TitlePreset = .make(
        "lowerCorner", "Quiet Corner", .lowerThird, "Small type in a drawn corner. It stays out of the picture's way.",
        tags: ["name", "minimal", "small", "corner", "art", "museum"], [("Name", "Ada Holm"), ("Role", "Untitled no. 7, 2019")], duration: 5) { b in
        let p = pair(b, Face(700, tracking: 0, leading: 112), 54, Face(600, tracking: 0.3, leading: 125), 38, pad: Vec2(36, 34) * b.u, gap: 26), y = b.ground - p.size.y / 2
        let shape = Outline([PathPoint(Vec2(0, 0)), PathPoint(Vec2(0, 100)), PathPoint(Vec2(100, 100))], closed: false)
        let i = b.add(.shape, "Corner", at: Vec2(b.left + p.size.x / 2, y), size: p.size, ["shape": "path", "path": .outline(shape), "fill": .color(.clear), "stroke": .color(b.accent), "strokeWidth": .number(7 * b.u), "roundCaps": false])
        b.key(i, "trimEnd", [(0, 0, .turn), (0.9, 100, .end)])
        b.key(i, "trimStart", [(-0.6, 0, .turn), (Board.end, 100, .end)])
        b.type("Name", p.a, x: p.left, y: p.y[0], edge: .left, .white, free: true, from: 0.35, until: 0.2, in: .move("fadeIn", 0.6), out: .move("fadeOut", 0.4))
        b.type("Role", p.c, x: p.left, y: p.y[1], edge: .left, soft, free: true, from: 0.5, until: 0.2, in: .move("fadeIn", 0.6), out: .move("fadeOut", 0.4))
    }

    private static let news: TitlePreset = .make(
        "lowerNews", "News Banner", .lowerThird, "A headline across the frame with a label above and a second line below.",
        tags: ["breaking", "headline", "tv", "broadcast", "report", "live"], [("Headline", "Potters fill the old harbor hall"), ("Detail", "Three hundred visitors on the first morning"), ("Label", "Live")], duration: 6) { b in
        let pad = 30 * b.u, room = b.inner - 2 * pad
        let a = b.fit(0, Face(800, tracking: -0.5, leading: 104), 64, room: room, lines: b.tall ? 3 : 2), d = b.fit(1, Face(500, leading: 125), 40, room: room, lines: 2), l = b.fit(2, Face(800, tracking: 5, leading: 120, upper: true), 32, room: room)
        let high = a.map { $0.height + 56 * b.u } ?? 0, low = d.map { $0.height + 44 * b.u } ?? 0, top = b.ground - high - low
        if let l {
            // It comes up from behind the headline.
            let inset = 18 * b.u, tall = l.height + 2 * inset
            let i = b.type("Label", l, x: b.left + inset, y: top - tall / 2 + 1, edge: .left, Board.ink(on: b.accent), ["boxColor": .color(b.accent), "boxPadding": .number(inset), "boxRound": 0], from: a == nil && d == nil ? 0 : 0.45, until: 0.3)
            b.slide(i, from: Vec2(0, tall * 1.1), 0.6, out: 0.3)
        }
        if let d {
            let i = b.bar("Detail Bar", at: Vec2(0, b.ground - low / 2), size: Vec2(b.inner, low), dark.faded(0.94), from: 0.3)
            b.grow(i, from: .top, 0.55, out: 0.3, early: 0.3)
            b.type("Detail", d, x: b.left + pad, y: b.ground - low / 2, edge: .left, soft.faded(0.95), from: 0.5, until: 0.5, in: .move("fadeIn", 0.4), out: .move("fadeOut", 0.2))
        }
        if let a {
            let i = b.bar("Headline Bar", at: Vec2(0, top + high / 2), size: Vec2(b.inner, high), .white)
            b.grow(i, from: .left, 0.75, out: 0.45)
            b.type("Headline", a, x: b.left + pad, y: top + high / 2, edge: .left, dark, from: 0.25, until: 0.32, in: .type(.rows(0, 0.5, own: 0.7)), out: .move("fadeOut", 0.2))
        }
    }

    private static let bubble: TitlePreset = .make(
        "lowerBubble", "Speech Bubble", .lowerThird, "A bubble that pops out of its tip, with a name on it. For comments, jokes and thoughts.",
        tags: ["talk", "comment", "comic", "chat", "funny", "message"], [("Text", "Wait, is this thing on?"), ("Name", "Ben")], duration: 4) { b in
        let pad = Vec2(48, 42) * b.u, room = min(b.inner, 1100 * b.u) - 2 * pad.x
        let a = b.fit(0, Face(700, tracking: -0.5, leading: 112), 60, room: room, lines: 4), n = b.fit(1, Face(800, leading: 120), 34, room: room * 0.7)
        let text = Vec2((a?.width ?? 0) + 2 * pad.x, (a?.height ?? 0) + 2 * pad.y), size = Vec2(max(text.x, 260 * b.u, (n?.width ?? 0) + 150 * b.u), text.y / 0.8), y = b.ground - size.y / 2
        var bubble: Int?
        if a != nil {
            let i = b.add(.shape, "Bubble", at: Vec2(b.left + size.x / 2, y), size: size, ["shape": "bubble", "fill": .color(.white), "round": .number(min(text.y / 2, 54 * b.u))])
            bubble = i
            // Around the tip of its tail.
            let tip = Vec2(-size.x * 0.32, size.y / 2)
            b.clips[i].props["anchor"] = Prop(.point(tip))
            b.clips[i].props["position"] = Prop(.point(Vec2(b.left + size.x / 2, y) + tip))
            b.key(i, "scale", [(0, 0, .attack), (0.26, 108, .swing), (0.46, 97.5, .swing), (0.62, 100, .end), (-0.28, 100, .turn), (-0.18, 106, .depart), (Board.end, 0, .end)])
            b.key(i, "rotation", [(0, -14, .attack), (0.3, 2.5, .swing), (0.56, 0, .end)])
            b.attach(b.type("Speech", a, x: 0, y: -size.y * 0.1, dark, in: .type(.words(0, 0.2, own: 0.35, gap: 0.05))), to: i)
        }
        let at = bubble == nil ? Vec2(b.left + (n?.width ?? 0) / 2 + 24 * b.u, b.ground) : Vec2(-size.x / 2 + 40 * b.u + (n?.width ?? 0) / 2, -size.y / 2)
        let t = b.type("Name", n?.tight, x: at.x, y: at.y, Board.ink(on: b.accent), ["boxColor": .color(b.accent), "boxPadding": .number(18 * b.u), "boxRound": .number(40 * b.u)], from: 0.22, in: "popIn", out: bubble == nil ? "popOut" : nil)
        b.attach(t, to: bubble)
    }

    // MARK: Captions

    /// The middle of captions in videos for phones, which are read there, and the lowest line elsewhere.
    private static func place(_ b: Board, _ c: Copy?) -> Double { b.tall ? b.h * 0.16 : b.h * 0.42 - (c?.height ?? 0) / 2 }

    private static let pop: TitlePreset = .make(
        "captionPop", "Word Pop", .caption, "Heavy capitals with a dark edge that pop up word by word, in the rhythm of speech.",
        tags: ["subtitle", "social", "reels", "shorts", "tiktok", "viral", "bold"], [("Text", "This took me three years")], duration: 2, least: 0.6) { b in
        let c = b.fit(0, Face(900, width: 104, tracking: -1, leading: 104, upper: true), b.tall ? 104 : 92, room: b.inner * 0.94, lines: b.tall ? 3 : 2)
        let y = b.tall ? b.h * 0.16 : b.h * 0.36 - (c?.height ?? 0) / 2, talk = b.duration * 0.72
        b.type("Caption", c, y: y, .white, ["strokeWidth": .number(((c?.size ?? 0) * 0.13).rounded()), "strokeColor": .color(RGBA(hex: 0x0B0A0E))],
               in: .type(.words(0, 0.12, own: 0.24, gap: 0.3) { $0.scale = 55; $0.ease = "overshoot"; $0.most = talk }), out: .move("fadeOut", 0.1))
    }

    private static let perLine: TitlePreset = .make(
        "captionBoxes", "Boxed Captions", .caption, "Every line gets a box of its own that comes in with it. Readable on any picture.",
        tags: ["subtitle", "social", "box", "background", "readable", "stories"], [("Text", "I keep every pot that breaks,\nthey teach me the most.")], duration: 3, least: 0.9) { b in
        let c = b.fit(0, Face(700, tracking: -0.3, leading: 150), b.tall ? 60 : 54, room: b.inner * 0.9, lines: b.tall ? 4 : 3), pad = (c?.size ?? 0) * 0.3
        b.type("Caption", c, y: place(b, c), .white, ["boxColor": .color(dark.faded(0.94)), "boxPadding": .number(pad.rounded()), "boxRound": .number((pad * 0.6).rounded()), "boxPerLine": true],
               in: .type(.rows(0, 0.35, own: 0.35, gap: 0.12)), out: .move("fadeOut", 0.12))
    }

    private static let karaoke: TitlePreset = .make(
        "captionKaraoke", "Karaoke", .caption, "The whole line is there from the start; its words light up one after another.",
        tags: ["subtitle", "lyrics", "sing", "highlight", "music", "word by word"], [("Text", "Turn it up and stay a while")], duration: 3, least: 0.6) { b in
        let c = b.fit(0, Face(800, tracking: -0.5, leading: 112), b.tall ? 84 : 76, room: b.inner * 0.94, lines: b.tall ? 3 : 2), talk = b.duration * 0.86
        let edge: [String: Value] = ["strokeWidth": .number(((c?.size ?? 0) * 0.1).rounded()), "strokeColor": .color(RGBA(hex: 0x0B0A0E))]
        b.type("Line", c, y: place(b, c), .white, edge, in: .move("fadeIn", 0.12), out: .move("fadeOut", 0.12))
        b.type("Sung", c, y: place(b, c), b.accent, in: .type(.words(own: 0.12, gap: 60) { $0.ease = "easeOut"; $0.most = talk }), out: .move("fadeOut", 0.12))
    }

    private static let plain: TitlePreset = .make(
        "captionPlain", "Plain Subtitle", .caption, "White type with a fine dark edge at the bottom. What films and series use.",
        tags: ["subtitle", "film", "translation", "simple", "cc"], [("Text", "I never planned to stay.\nThen the kiln broke.")], duration: 3, least: 0.6) { b in
        let c = b.fit(0, Face(600, tracking: 0.3, leading: 128), b.tall ? 58 : 54, room: b.inner * 0.88, lines: b.tall ? 4 : 2)
        b.type("Caption", c, y: b.tall ? b.h * 0.2 : b.h * 0.435 - (c?.height ?? 0) / 2, .white, ["strokeWidth": .number(max(2, ((c?.size ?? 0) * 0.075).rounded())), "strokeColor": .color(RGBA(0, 0, 0, 0.85))], in: .move("fadeIn", 0.1), out: .move("fadeOut", 0.1))
    }
}
