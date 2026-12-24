import EditCore
import Foundation

/// Moving type, credits, and the small things videos for the web need.
enum TitleMotion {
    static let all: [TitlePreset] = [slam, rush, roll, stack, credits, card, follow, place, quote, countdown, progress, end]

    private static let soft = RGBA(1, 1, 1, 0.9), dark = RGBA(hex: 0x15131A)
    private static let poster = Face(900, width: 100, tracking: -2, leading: 90, upper: true)

    // MARK: Kinetic

    /// When each part starts, and the end: longer words stay longer, and the last one longest.
    private static func beats(_ parts: [String], _ whole: Double) -> [Double] {
        var ends = [0.0], sum = 0.0
        for (n, p) in parts.enumerated() {
            sum += 1 + 0.06 * Double(p.count)
            if n == parts.count - 1 { sum += 0.9 }
            ends.append(sum)
        }
        return ends.map { $0 / max(sum, 1) * whole }
    }

    private static let slam: TitlePreset = .make(
        "wordSlam", "Word Slam", .kinetic, "One word at a time hits the frame, as large as it fits, each one pushed out by the next.",
        tags: ["type", "impact", "trailer", "fast", "hype", "beat", "sport", "workout"], [("Text", "Less talk more clay")], duration: 3, least: 1.4) { b in
        let parts = Board.parts(b.says(0) ?? "", Int((b.duration / 0.12).clamped(1, 6))), t = beats(parts, b.duration)
        var first: Int?
        for (n, word) in parts.enumerated() {
            let last = n == parts.count - 1, c = b.fit(word, poster, 460, room: b.inner * 1.04, height: b.h * 0.6, least: 0.02)
            let i = b.type(word, c?.tight, y: 0, last ? b.accent : .white, from: b.design(t[n]), until: last ? 0 : b.design(b.duration - t[n + 1]))
            first = first ?? i
            b.share(i, laneOf: first)
            // It hits hard, and never stands quite still afterwards.
            var size: [(Double, Double, Curve)] = [(0, 190, .settle), (0.2, 100, .even)], light: [(Double, Double, Curve)] = [(0, 0, .fade), (0.07, 100, .end)]
            if last { size += [(-0.26, 104, .depart), (Board.end, 40, .end)]; light += [(-0.12, 100, .fade), (Board.end, 0, .end)] } else { size.append((Board.end, 105, .end)) }
            b.key(i, "scale", size)
            b.key(i, "opacity", light)
            if let i { b.clips[i].motionBlur = true }
        }
    }

    private static let rush: TitlePreset = .make(
        "scaleRush", "Scale Rush", .kinetic, "Words fly at the camera out of the distance and past it, one chasing the other.",
        tags: ["type", "zoom", "fast", "tunnel", "intro", "energy"], [("Text", "Ready or not here we come")], duration: 3, least: 1.4) { b in
        let parts = Board.parts(b.says(0) ?? "", Int((b.duration / 0.24).clamped(1, 5))), t = beats(parts, b.duration)
        var made: [Int?] = []
        for (n, word) in parts.enumerated() {
            let last = n == parts.count - 1, c = b.fit(word, poster, 300, room: b.inner, height: b.h * 0.6, least: 0.02)
            // The next one is already on its way when this one passes.
            let i = b.type(word, c?.tight, y: 0, n % 2 == 1 ? b.accent : .white, from: b.design(t[n]), until: last ? 0 : b.design(max(0, b.duration - t[n + 1])) - 0.14)
            if n > 1 { b.share(i, laneOf: made[n - 2]) }
            b.key(i, "scale", [(0, 0, .settle), (0.34, 96, .even), (-0.24, 108, .depart), (Board.end, 620, .end)])
            b.key(i, "opacity", [(0, 0, .fade), (0.1, 100, .end), (-0.12, 100, .fade), (Board.end, 0, .end)])
            if let i { b.clips[i].motionBlur = true }
            made.append(i)
        }
    }

    private static let roll: TitlePreset = .make(
        "verticalRoll", "Vertical Roll", .kinetic, "A sentence whose last word keeps changing, as on a wheel. Put commas between the words.",
        tags: ["type", "slot", "list", "rotate", "change", "words"], [("Start", "We make"), ("Words", "films, noise, mugs, trouble")], duration: 5, least: 2.2) { b in
        let split = (b.says(1) ?? "").split { ",;/|\n".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let words = Array(split.prefix(max(1, Int(b.duration / 0.3)))), n = words.count, list: String? = n > 0 ? words.joined(separator: "\n") : nil
        let face = Face(800, tracking: -1.5, leading: 134), gap: Double = 34 * b.u
        // The same size for both. Beside each other, or below each other where there is no room for that.
        func wide(_ t: String?) -> Double { t.flatMap { Ruler($0, face).lines().max() } ?? 0 }
        let one = b.says(0), sum: Double = max(1, wide(one) + wide(list)) / 100, beside: Double = min(150 * b.u, (b.inner - gap) / sum), two = one != nil && n > 0 && (b.tall || beside < 84 * b.u)
        var size: Double = two || one == nil || n == 0 ? 150 : beside / b.u
        let most = two ? 3 : 1
        if let f = b.fit(one, face, size, lines: most, height: b.h * 0.34, least: 0.02) { size = min(size, f.size / b.u) }
        if let f = b.fit(list, face, size, lines: max(1, n), height: .infinity, least: 0.02) { size = min(size, f.size / b.u) }
        let a = b.fit(one, face, size, lines: most, height: b.h * 0.34, least: 0.02), c = b.fit(list, face, size, lines: max(1, n), height: .infinity, least: 0.02)
        let both = a != nil && c != nil, first: Double = a?.width ?? 0, second: Double = c?.width ?? 0, whole: Double = first + second + (both ? gap : 0)
        let apart: Double = both && two ? gap * 0.6 + (c?.capital ?? 0) / 2 : 0, x: Double = two ? 0 : whole / 2 - second / 2
        b.type("Start", a, x: two ? 0 : -whole / 2, y: -apart, edge: two ? .middle : .left, free: true, in: .type(.words(0, 0.4)), out: .move("fadeOut", 0.3))
        guard let c else { return }
        let y: Double = both && two ? (a?.height ?? 0) / 2 + gap * 0.6 : 0
        let window = b.bar("Window", at: Vec2(x, y), size: Vec2(second + c.size, c.leading), .white, from: 0.15)
        guard let i = b.type("Words", c, x: two ? 0 : x - second / 2, y: y, edge: two ? .middle : .left, b.accent, free: true, from: 0.15) else { return }
        b.cut(i, by: window)
        // The wheel turns by one word at a time, a little too far and back.
        let rest = b.clips[i].prop("position").value.point, middle = Double(n - 1) / 2
        func at(_ k: Double) -> Value { .point(Vec2(rest.x, rest.y - (k - middle) * c.leading)) }
        let turn = 0.42, stay: Double = max(turn + 0.05, (b.design(b.duration) - 0.5) / Double(n))
        var keys: [(Double, Value, Curve)] = [(0, at(-1), .attack)]
        for k in 0..<n {
            let t = Double(k) * stay, word = Double(k)
            if k > 0 { keys.append((t, at(word - 1), .turn)) }
            keys.append((t + turn * 0.66, at(word + 0.045), .swing))
            keys.append((t + turn, at(word), .end))
        }
        keys.append((-0.35, at(Double(n - 1)), .depart))
        keys.append((Board.end, at(Double(n)), .end))
        b.track(i, "position", keys)
    }

    private static let stack: TitlePreset = .make(
        "stackedLines", "Stacked Lines", .kinetic, "Every line as wide as the others, so short words get huge. They shoot in from both sides. Line breaks you type are kept.",
        tags: ["type", "poster", "justified", "block", "bold", "stack", "festival", "concert"], [("Text", "Do it once more with feeling")], duration: 4) { b in
        guard let text = b.says(0) else { return }
        let face = Face(900, width: 92, tracking: -1.5, leading: 100, upper: true), words = Letter.words(in: text).count, typed = text.split(separator: "\n").count
        let gap: Double = 22 * b.u, high: Double = b.h * (b.tall ? 0.62 : 0.76)
        func tall(_ list: [Copy]) -> Double { list.reduce(gap * Double(list.count - 1)) { $0 + $1.capital } }
        func set(_ lines: Int, _ wide: Double) -> [Copy] { Board.parts(text, lines).map { b.fill($0, face, width: wide) } }
        // As many lines as fill the frame best, unless somebody broke them.
        var best: [Copy] = [], reach = 0.0
        for n in typed > 1 ? typed...typed : 1...max(1, min(6, words)) {
            let list = set(n, b.inner), sum = tall(list), part = min(1, high / sum), area = part * part * sum
            if area > reach * 1.02 { reach = area; best = part < 1 ? set(n, b.inner * part) : list }
        }
        var y: Double = -tall(best) / 2
        for (n, c) in best.enumerated() {
            let last = best.count > 1 && n == best.count - 1, side: Double = n % 2 == 0 ? -1 : 1, away: Double = b.w / 2 + c.width / 2 + 30 * b.u
            let i = b.type(c.text, c, y: y + c.capital / 2, last ? b.accent : .white, free: true, from: Double(n) * 0.07, until: Double(n) * 0.04)
            b.slide(i, from: Vec2(side * away, 0), 0.75, out: 0.42)
            if let i { b.clips[i].motionBlur = true }
            y += c.capital + gap
        }
    }

    // MARK: Credits

    /// The list of the credits as people type it, from its two columns.
    static func rows(roles: String, names: String) -> String {
        let a = roles.components(separatedBy: "\n"), b = names.components(separatedBy: "\n")
        return (0..<max(a.count, b.count)).map { i in
            let role = i < a.count ? a[i] : "", name = i < b.count ? b[i] : ""
            return role.isEmpty ? name : "\(role): \(name)"
        }.joined(separator: "\n")
    }

    private static let credits: TitlePreset = .make(
        "rollingCredits", "Rolling Credits", .credits, "Names roll up the frame at a steady pace. Write “Role: Name” on each line; a longer clip rolls more slowly.",
        tags: ["end", "names", "scroll", "film", "cast", "crew"],
        [("Title", "Paper Boats"), ("Credits", "Director: Ada Holm\nCamera: Ben Ito\nSound: Carla Reyes\nEditing: Dev Nair\nMusic: The Quiet Kilns\n\nThank you: everyone at the harbor hall")], duration: 12, least: 0.1) { b in
        let rows = (b.says(1) ?? "").components(separatedBy: "\n").map { row -> (role: String, name: String) in
            guard let at = row.firstIndex(where: { $0 == ":" || $0 == "\t" }) else { return ("", row.trimmingCharacters(in: .whitespaces)) }
            return (row[..<at].trimmingCharacters(in: .whitespaces), row[row.index(after: at)...].trimmingCharacters(in: .whitespaces))
        }
        let some = b.says(1) != nil, gap = 46 * b.u, half = (b.inner - gap) / 2, one = Face(400, leading: 172), two = Face(700, leading: 172)
        func column(_ list: [String], _ f: Face, _ size: Double, _ room: Double) -> Copy? { b.fit(list.joined(separator: "\n"), f, size, room: room, lines: list.count, height: .infinity) }
        var left = some && rows.contains { !$0.role.isEmpty } ? column(rows.map(\.role), one, 46, half) : nil, right = some ? column(rows.map(\.name), two, left == nil ? 44 : 46, left == nil ? b.inner : half) : nil
        if let l = left, let r = right {
            let size = min(l.size, r.size) / b.u
            if size < 26 {
                // Too long to stand side by side: each name below its role.
                left = nil
                right = column(rows.flatMap { $0.role.isEmpty ? [$0.name] : ["", $0.role, $0.name] }, two, 44, b.inner)
            } else { left = column(rows.map(\.role), one, size, half); right = column(rows.map(\.name), two, size, half) }
        }
        let title = b.fit(0, Face(800, tracking: -1, leading: 104), 110, lines: 3), space = title == nil || right == nil ? 0 : 130 * b.u
        let high = (title?.height ?? 0) + space + (right?.height ?? 0), way = b.h / 2 + high / 2 + 60 * b.u, y = high / 2 - (right?.height ?? 0)
        // One helper carries all of them: its two keyframes are the whole movement.
        let roll = b.add(.null, "Roll", size: .zero)
        b.track(roll, "position", [(0, .point(Vec2(0, way)), .even), (Board.end, .point(Vec2(0, -way)), .end)])
        b.attach(b.type("Title", title, y: (title?.height ?? 0) / 2 - high / 2), to: roll)
        func put(_ name: String, _ c: Copy?, x: Double, edge: Board.Edge, _ color: RGBA) {
            let list = c?.blocks(atMost: left == nil ? 4 : 2) ?? []
            for (n, part) in list.enumerated() { b.attach(b.type(list.count > 1 ? "\(name) \(n + 1)" : name, part.copy.tight, x: x, y: y + part.y, edge: edge, color), to: roll) }
        }
        put("Roles", left, x: -gap / 2, edge: .right, soft)
        put("Names", right, x: left == nil ? 0 : gap / 2, edge: left == nil ? .middle : .left, .white)
    }

    private static let card: TitlePreset = .make(
        "creditCard", "Credit Card", .credits, "One credit in the middle of the frame: small job, large name. Put several behind each other for opening credits.",
        tags: ["opening", "directed by", "name", "film", "single"], [("Job", "Directed by"), ("Name", "Ada Holm")], duration: 4, least: 2.6) { b in
        let a = b.fit(0, Face(650, tracking: 14, leading: 140, upper: true), 40, lines: 2), c = b.fit(1, Face(650, width: 108, tracking: -0.5, leading: 108), 120, lines: 3)
        let y = b.stack([a, c], gaps: [54])
        // Both come a little closer all the time, so the still card feels alive.
        for (name, copy, at, color, wait) in [("Job", a, y[0], soft, 0.0), ("Name", c, y[1], RGBA.white, 0.25)] {
            let i = b.type(name, copy, y: at, color, free: true, from: wait, until: wait * 0.5, in: .move("blurIn", 1.2), out: .move("fadeOut", 0.7))
            b.key(i, "scale", [(0, 97, .even), (Board.end, 102, .end)])
        }
    }

    // MARK: Social

    private static let follow: TitlePreset = .make(
        "followButton", "Follow Button", .social, "A button pops up, a pointer clicks it, and it says something else.",
        tags: ["subscribe", "like", "click", "cursor", "channel", "button"], [("Before", "Follow"), ("After", "Following")], duration: 4, least: 3) { b in
        // One size and one line for both, whatever they say.
        let face = Face(800, tracking: -0.5, leading: 110), room = b.inner - 160 * b.u
        let size = [0, 1].compactMap { b.fit($0, face, 60, room: room, least: 0.02)?.size }.min().map { $0 / b.u } ?? 60
        guard let a = b.fit(b.says(0) ?? b.says(1), face, size, room: room, least: 0.02), let c = b.fit(b.says(1) ?? b.says(0), face, size, room: room, least: 0.02) else { return }
        let u = b.u, y = b.h * (b.tall ? 0.18 : 0.3), high = max(a.height, c.height) + 78 * u, click = 1.45, more = RGBA(hex: 0xF3F0F8)
        func pill(_ t: Copy) -> Value { .point(Vec2((t.width + 116 * u).rounded(), high.rounded())) }
        let button = b.bar("Button", at: Vec2(0, y), size: pill(a).point, b.accent, round: high / 2)
        b.track(button, "shapeSize", [(click, pill(a), .attack), (click + 0.22, pill(c), .end)])
        b.track(button, "fill", [(click, .color(b.accent), .fade), (click + 0.12, .color(more), .end)])
        b.key(button, "scale", [(0, 0, .attack), (0.24, 109, .swing), (0.44, 97.5, .swing), (0.6, 100, .end), (click - 0.06, 100, .turn), (click + 0.02, 90, .attack), (click + 0.2, 105, .swing), (click + 0.4, 100, .end), (-0.32, 100, .turn), (-0.2, 107, .depart), (Board.end, 0, .end)])
        b.attach(b.type("Before", a, y: 0, Board.ink(on: b.accent), until: b.design(b.duration) - click), to: button)
        b.attach(b.type("After", c, y: 0, dark, from: click), to: button)
        // Where the pointer clicks, and a ring that spreads from there.
        let spot = Vec2(min(a.width, c.width) * 0.5 + 6 * u, y + high * 0.2), ring = b.add(.shape, "Click", at: spot, size: Vec2(210, 210) * u, ["shape": "ellipse", "fill": .color(.clear), "stroke": .color(.white), "strokeWidth": .number(6 * u)], from: click, until: 0.4)
        b.key(ring, "scale", [(0, 12, .settle), (0.55, 100, .end)])
        b.key(ring, "opacity", [(0, 90, .fade), (0.5, 0, .end)])
        let shape: [Vec2] = [Vec2(0, 0), Vec2(0, 86), Vec2(20, 67), Vec2(33, 97), Vec2(48, 90), Vec2(35, 61), Vec2(62, 61)].map { Vec2($0.x / 0.62, $0.y) }
        let arrow = Vec2(62, 100) * u, pointer = b.add(.shape, "Pointer", at: spot + arrow * 0.5, size: arrow, ["shape": "path", "path": .outline(Outline(shape.map { PathPoint($0) })), "fill": .color(.white), "stroke": .color(dark), "strokeWidth": .number(5 * u), "round": .number(3 * u)], from: 0.5, until: 0.45)
        // It turns and shrinks around its tip.
        b.clips[pointer].props["anchor"] = Prop(.point(arrow * -0.5))
        let away = spot + Vec2(b.w * 0.24 + 200 * u, b.h * 0.24 + 160 * u)
        b.track(pointer, "position", [(0, .point(away), .settle), (0.78, .point(spot), .end), (-0.75, .point(spot), .depart), (Board.end, .point(away), .end)])
        b.key(pointer, "scale", [(click - 0.6, 100, .turn), (click - 0.5, 82, .turn), (click - 0.36, 100, .end)])
        b.key(pointer, "opacity", [(0, 0, .fade), (0.15, 100, .end), (-0.15, 100, .fade), (Board.end, 0, .end)])
        b.clips[pointer].motionBlur = true
    }

    private static let place: TitlePreset = .make(
        "locationTag", "Location", .social, "A map pin drops in and the place's name comes out of it.",
        tags: ["map", "pin", "travel", "city", "where", "vlog"], [("Place", "Lisbon"), ("Region", "Portugal")], duration: 4) { b in
        let high = 118 * b.u, wide = high * 0.74, gap = 30 * b.u, room = b.inner - wide - gap
        let a = b.fit(0, Face(800, tracking: -1, leading: 102), 76, room: room, lines: 2), c = b.fit(1, Face(600, leading: 125), 44, room: room, lines: 2), list = [a, c].compactMap { $0 }
        let tall = list.map(\.height).reduce(0, +) + (list.count > 1 ? 26 * b.u : 0), y = b.ground - max(high, tall) / 2, at = b.stack([a, c], gaps: [26], y: y), x = b.left + wide / 2
        let drop = Outline([PathPoint(Vec2(50, 100), into: Vec2(9, -13), out: Vec2(-9, -13)), PathPoint(Vec2(0, 37), into: Vec2(0, 23), out: Vec2(0, -20.4)), PathPoint(Vec2(50, 0), into: Vec2(-27.6, 0), out: Vec2(27.6, 0)), PathPoint(Vec2(100, 37), into: Vec2(0, -20.4), out: Vec2(0, 23))])
        b.type("Place", a, x: x + wide / 2 + gap, y: at[0], edge: .left, free: true, from: 0.35, until: 0.12, in: .type(.letters(-0.5, 0, own: 0.6, gap: 0.03)), out: .type(.letters(-0.3, 0, own: 0.3, gap: 0.012) { $0.ease = "easeOut" }))
        b.type("Region", c, x: x + wide / 2 + gap, y: at[1], edge: .left, soft, free: true, from: 0.55, until: 0.2, in: .move("fadeIn", 0.5), out: .move("fadeOut", 0.25))
        let pin = b.add(.shape, "Pin", at: Vec2(x, y), size: Vec2(wide, high), ["shape": "path", "path": .outline(drop), "fill": .color(b.accent)])
        // It falls onto its tip, gives in and straightens up again.
        b.clips[pin].props["anchor"] = Prop(.point(Vec2(0, high / 2)))
        let rest = Vec2(x, y + high / 2)
        b.track(pin, "position", [(0, .point(rest - Vec2(0, 420 * b.u)), .fall), (0.3, .point(rest), .rise), (0.43, .point(rest - Vec2(0, 34 * b.u)), .fall), (0.56, .point(rest), .end)])
        b.track(pin, "scale", [(0, .point(Vec2(90, 114)), .even), (0.28, .point(Vec2(92, 112)), .attack), (0.35, .point(Vec2(116, 80)), .swing), (0.48, .point(Vec2(97, 105)), .swing), (0.6, .point(Vec2(104, 95)), .swing), (0.76, .point(Vec2(100, 100)), .end), (-0.3, .point(Vec2(100, 100)), .turn), (-0.2, .point(Vec2(106, 106)), .depart), (Board.end, .point(.zero), .end)])
        b.key(pin, "opacity", [(0, 0, .fade), (0.1, 100, .end)])
        let hole = b.add(.shape, "Hole", at: Vec2(0, high * (0.37 - 0.5)), size: Vec2(wide, wide) * 0.38, ["shape": "ellipse", "fill": .color(.white)])
        b.attach(hole, to: pin)
        b.key(hole, "opacity", [(0, 0, .fade), (0.1, 100, .end)])
    }

    private static let quote: TitlePreset = .make(
        "quoteCard", "Quote Card", .social, "A quotation on a white card with a large mark and the name below.",
        tags: ["citation", "card", "testimonial", "review", "text", "saying"], [("Quote", "You don\u{2019}t make the pot. You help it find out what it is."), ("Author", "Ada Holm")], duration: 6, least: 3) { b in
        let pad = Vec2(b.tall ? 70 : 92, 88) * b.u, wide = min(b.inner, 1240 * b.u), room = wide - 2 * pad.x
        let a = b.fit(0, Face("Georgia", 400, leading: 136), 64, room: room, lines: b.tall ? 7 : 5, height: b.h * 0.5), n = b.fit(1, Face(700, leading: 120), 36, room: room, lines: 2)
        let gap = a == nil || n == nil ? 0 : 62 * b.u, size = Vec2(max(a?.width ?? 0, n?.width ?? 0, wide * 0.55) + 2 * pad.x, (a?.height ?? 0) + gap + (n?.height ?? 0) + 2 * pad.y), top = -size.y / 2 + pad.y, left = -size.x / 2 + pad.x
        let i = b.bar("Card", at: .zero, size: size, RGBA(hex: 0xFBFAFD), round: 30 * b.u)
        // Everything on it follows the card.
        b.slide(i, from: Vec2(0, b.h / 2 + size.y / 2 + 180 * b.u), 0.9, out: 0.5)
        b.key(i, "rotation", [(0, 5, .settle), (1, 0, .end), (-0.5, 0, .depart), (Board.end, -4, .end)])
        b.clips[i].motionBlur = true
        if a != nil {
            let mark = b.fit("\u{201C}", Face("Georgia", 700), 300)
            let m = b.type("Mark", mark, x: left - 14 * b.u, y: -size.y / 2 + 72 * b.u, edge: .left, b.accent, from: 0.3)
            b.key(m, "scale", [(0, 0, .attack), (0.26, 112, .swing), (0.48, 100, .end)])
            b.attach(m, to: i)
        }
        b.attach(b.type("Quote", a, x: left, y: top + (a?.height ?? 0) / 2, edge: .left, dark, from: 0.25, in: .type(.words(0, 0.25, own: 0.6, gap: 0.05))), to: i)
        b.attach(b.type("Author", n, x: left, y: size.y / 2 - pad.y - (n?.height ?? 0) / 2, edge: .left, dark.faded(0.62), from: 0.9, in: .move("fadeIn", 0.6)), to: i)
    }

    private static let countdown: TitlePreset = .make(
        "countdownNumber", "Countdown", .social, "Counts down to one while a ring runs out, with a last word if you like. The clip's length is shared evenly.",
        tags: ["timer", "3 2 1", "number", "seconds", "start", "ring"], [("Number", "3"), ("Last Word", "Go!")], duration: 4, least: 0.1) { b in
        let last = b.says(1), most = max(1, Int(b.duration / 0.12) - (last == nil ? 0 : 1)), n = (Int((b.says(0) ?? "3").filter(\.isNumber)) ?? 3).limited(1, min(99, most)), steps = n + (last == nil ? 0 : 1)
        let step = b.duration / Double(steps), size = min(b.w, b.h) * 0.46, line = 16 * b.u, face = Face(900, tracking: -3, leading: 100), inside = size - 4 * line
        func at(_ k: Int, _ more: Double = 0) -> Double { b.design(Double(k) * step + min(more, step * 0.8)) }
        for (name, color) in [("Track", RGBA(1, 1, 1, 0.22)), ("Ring", b.accent)] {
            let i = b.add(.shape, name, size: Vec2(size, size), ["shape": "ellipse", "fill": .color(.clear), "stroke": .color(color), "strokeWidth": .number(line)])
            if name == "Ring" { b.key(i, "trimEnd", (0..<n).flatMap { [(at($0), 100, .even), (at($0 + 1) - b.design(b.comp.frame), 0, .step)] } + [(at(n), last == nil ? 0 : 100, .end)]) }
            var grow: [(Double, Double, Curve)] = [(0, 70, .settle), (min(0.4, at(0, 0.4)), 100, .end)], light: [(Double, Double, Curve)] = [(0, 0, .fade), (min(0.15, at(0, 0.15)), 100, .end)]
            if last != nil { grow += [(at(n), 100, .settle), (at(n, 0.5), 134, .end)]; light += [(at(n), 100, .fade), (at(n, 0.35), 0, .end)] } else { light += [(-0.12, 100, .fade), (Board.end, 0, .end)] }
            b.key(i, "scale", grow)
            b.key(i, "opacity", light)
        }
        // Each one lands and slowly draws back until the next. All numbers are as large as the widest.
        let eights = b.fit(String(repeating: "8", count: String(n).count), face, 330, room: inside * 0.86)
        let i = b.type("Number", eights.map { Copy(text: String(n), face: face, size: $0.size, room: b.w, lines: $0.lines, capital: $0.capital) }, y: 0, until: last == nil ? 0 : b.design(b.duration) - at(n))
        b.track(i, "text", (0..<n).map { (at($0), .text(String(n - $0)), .step) })
        b.key(i, "scale", (0..<n).flatMap { k -> [(Double, Double, Curve)] in [(at(k), 142, .settle), (at(k, 0.3), 100, .even)] } + [(Board.end, last == nil ? 94 : 142, .end)])
        let light: [(Double, Double, Curve)] = [(0, 0, .fade), (min(0.1, at(0, 0.1)), 100, .end)], dark: [(Double, Double, Curve)] = [(-0.12, 100, .fade), (Board.end, 0, .end)]
        b.key(i, "opacity", last == nil ? light + dark : light)
        let word = b.type("Last Word", b.fit(1, face, 330, height: b.h * 0.5, least: 0.1), y: 0, from: at(n))
        b.key(word, "scale", [(0, 142, .settle), (min(0.3, b.design(step * 0.8)), 100, .even), (Board.end, 94, .end)])
        b.key(word, "opacity", dark)
    }

    private static let progress: TitlePreset = .make(
        "progressBar", "Progress Bar", .social, "A thin bar that fills up from the first to the last moment. Make it as long as the video; delete the label if you don't need it.",
        tags: ["time", "loading", "retention", "timeline", "watch"], [("Label", "Wait for it")], duration: 10, least: 1) { b in
        // At the top in videos for phones: their apps cover the lower part.
        let thick = 14 * b.u, y = b.h * (b.tall ? -0.4 : 0.435), size = Vec2(b.inner, thick)
        let back = b.bar("Track", at: Vec2(0, y), size: size, RGBA(1, 1, 1, 0.28), round: thick / 2, out: .move("fadeOut", 0.2))
        b.grow(back, from: .left, 0.5, out: nil)
        let i = b.bar("Progress", at: Vec2(0, y), size: size, b.accent, round: thick / 2, out: .move("fadeOut", 0.2))
        b.track(i, "shapeSize", [(0, .point(Vec2(0, thick)), .even), (Board.end, .point(size), .end)])
        b.track(i, "position", [(0, .point(Vec2(b.left, y)), .even), (Board.end, .point(Vec2(0, y)), .end)])
        b.type("Label", b.fit(0, Face(700, leading: 120), 42, lines: 2), x: b.left, y: y + (b.tall ? 58 : -52) * b.u, edge: .left, free: true, from: 0.2, in: .move("fadeIn", 0.4), out: .move("fadeOut", 0.2))
    }

    private static let end: TitlePreset = .make(
        "endCard", "End Card", .social, "A dark last page with a thank-you and two empty frames for your next videos.",
        tags: ["outro", "end screen", "thanks", "next video", "channel"], [("Title", "Thanks for watching"), ("Line", "A new film every Sunday")], duration: 8, least: 2.4) { b in
        let a = b.fit(0, Face(800, tracking: -1.5, leading: 100), 108, lines: 2), c = b.fit(1, Face(500, leading: 125), 50, lines: 2), gap = 44 * b.u
        let text = [a, c].compactMap { $0 }.map(\.height).reduce(0, +) + (a != nil && c != nil ? 40 * b.u : 0), space = text > 0 ? 84 * b.u : 0
        // Side by side, or below each other in tall frames, and never larger than there is room.
        let most = (b.h * (b.tall ? 0.8 : 0.84) - text - space - (b.tall ? gap : 0)) / (b.tall ? 2 : 1), wide = min(b.tall ? b.inner : (b.inner - gap) / 2, max(10, most) * 16 / 9), size = Vec2(wide, wide * 9 / 16)
        let whole = text + space + size.y * (b.tall ? 2 : 1) + (b.tall ? gap : 0), top = -whole / 2, y = b.stack([a, c], gaps: [40], y: top + text / 2)
        let page = b.bar("Page", at: .zero, size: b.comp.size, dark)
        b.slide(page, from: Vec2(0, b.h * 1.02), 0.85, out: 0.5)
        for n in 0..<2 {
            let side = Double(n) - 0.5, at = b.tall ? Vec2(0, top + text + space + size.y / 2 + Double(n) * (size.y + gap)) : Vec2(side * (wide + gap), whole / 2 - size.y / 2)
            b.bar("Video \(n + 1)", at: at, size: size, RGBA(1, 1, 1, 0.07), round: 22 * b.u, ["stroke": .color(n == 0 ? b.accent : RGBA(1, 1, 1, 0.4)), "strokeWidth": .number(4 * b.u)], from: 0.5 + 0.12 * Double(n), until: 0.3, in: .move("softPop", 0.7), out: .move("fadeOut", 0.3))
        }
        b.type("Title", a, y: y[0], from: 0.3, until: 0.25, in: .type(.words(0, 0.5, own: 0.9, gap: 0.08)), out: .move("fadeOut", 0.3))
        b.type("Line", c, y: y[1], soft, from: 0.55, until: 0.3, in: .move("fadeIn", 0.7), out: .move("fadeOut", 0.25))
    }
}

private extension Int {
    func limited(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), Swift.max(lo, hi)) }
}
