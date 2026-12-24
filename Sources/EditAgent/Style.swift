import EditCore
import EditRender
import Foundation

/// A style in plain words, turned into what the library has for it: "old camcorder, slow push in, a bit warmer, snow". So nobody has to
/// know the library's names to give a picture a look, small models above all.
enum Style {
    enum Kind: String { case effect, stack, look, grade, motion, overlay, turn }

    /// One thing that was asked for, and the commands that do it.
    struct Part {
        /// As it was said.
        var words: String
        var kind: Kind
        /// What people read: “VHS Tape”
        var name: String
        /// Without the clips they are for.
        var ops: [[String: JSON]]
        /// An everyday word, which in a longer text may be about something else: “snow”, “party”.
        var isCommon = false
        /// What was said about it, too, and the setting that is about: “tracking 78%”.
        var said: [(id: ID, text: String)] = []
        var details: [String] { said.map(\.text) }
        /// Settings that are to be more or less than they are. The numbers in `ops` are for a clip that has nothing of it yet.
        var than: [ID: Dose] = [:]
        /// The setting that was spoken of last without a word for how much: “noise, but not too strong”.
        fileprivate(set) var last: ParamSpec?
        /// Percent of a stack: it has no setting for that.
        private(set) var share: Double?
        /// What was said about how much there should be of all of it: “very cinematic”, “more vintage”.
        fileprivate(set) var asked: Dose?
        /// Of what is to be left out: only that much less of it.
        var less: Dose?
        /// Effects of it that are to be left out: “cinematic without grain”.
        private(set) var lacks: [String] = []
        /// What it came to beside its name: “stronger than usual”.
        fileprivate(set) var came = ""
        /// Other words for it that came as well: “bright, high key”.
        var also: [String] = []
        /// “Warm” and “high contrast” say how it is to be, and are done once. “Warmer” and “more contrast” change what is there each time.
        fileprivate var isState: Bool { asked?.isThan != true && !isChange && (kind != .grade || !([words] + also).flatMap(Op.words).contains { $0.hasSuffix("er") || $0 == "too" || Style.above.contains($0) || Style.below.contains($0) }) }
        /// A value of the look, “contrast 20”, and not a change of it, with what there is to say about how it was read.
        fileprivate(set) var isValue = false, note: String?
        /// “Contrast +10%”: so much more than there is.
        fileprivate(set) var isChange = false

        init(words: String, kind: Kind, name: String, ops: [[String: JSON]], isCommon: Bool = false) { self.words = words; self.kind = kind; self.name = name; self.ops = ops; self.isCommon = isCommon }

        /// The effect or the generator, when it is nothing but one.
        var def: EffectDef? { ops.count == 1 ? (ops[0]["effect"] ?? ops[0]["generator"])?.text.flatMap { EffectRegistry.shared[$0] } : nil }

        mutating func set(_ s: ParamSpec, _ v: Double, _ d: Dose? = nil) {
            let v = Style.even(s, v)
            ops[0]["settings"] = .object((ops[0]["settings"]?.object ?? [:]).merging([s.id: .number(v)]) { $1 })
            said.removeAll { $0.id == s.id }
            said.append((s.id, "\(s.name.lowercased()) \(s.describe(.number(v)))"))
            than[s.id] = d.flatMap { $0.isThan ? $0 : nil }
            last = d?.much == .some ? s : nil
        }

        /// What its name says about its settings, as add_effect reads it: “pinch”, “blue glow”.
        mutating func take(_ more: [String: JSON], of d: EffectDef) {
            for (n, v) in more.sorted(by: { $0.key < $1.key }) {
                if n == "preset" {
                    ops[0]["preset"] = v
                    said.removeAll { $0.id == "preset" }
                    said.insert(("preset", "the preset \(v.text ?? "")"), at: 0)
                } else if let s = d.param(n), let x = try? Read.value(v, s, old: s.def, Read.Scene(frame: .zero), note: { _ in }) {
                    ops[0]["settings"] = .object((ops[0]["settings"]?.object ?? [:]).merging([n: JSON.from(x)]) { $1 })
                    said.removeAll { $0.id == n }
                    said.append((n, "\(s.name.lowercased()) \(s.describe(x))"))
                }
            }
        }

        /// So much of it: 50% of a glow lets through half of it, 200% is twice as strong.
        mutating func take(_ percent: Double) {
            if let v = pace {
                // “Slow motion at 25%” plays at a quarter of the speed, “50% fast motion” half as fast again.
                if percent > 0, percent != 100 { play(v < 1 ? (percent < 100 ? percent / 100 : 100 / percent) : percent < 100 ? 1 + percent / 100 : percent / 100) }
            } else if kind == .grade {
                ops = ops.map { o in o.mapValues { v in v.double.map { .number($0 < 0 ? -percent : percent) } ?? v } }
                said.append(("", "\(percent.short)%"))
            } else if percent > 100, kind != .motion {
                if let s = strength { set(s, s.def.number * percent / 100) }
            } else { mix(percent) }
        }

        /// More or less of it than usual: heavy grain, a subtle shake.
        mutating func take(_ d: Dose) {
            if ![.none, .some].contains(d.much) { asked = d }
            if let v = pace { return [.lots, .twice].contains(d.much) ? play(v < 1 ? 0.25 : 4) : [.little, .half].contains(d.much) ? play(v < 1 ? 0.75 : 1.5) : () }
            switch (kind, d.much) {
            case (_, .none), (_, .some): break
            case (.grade, _): ops = ops.map { Style.scaled($0, d.much == .twice ? 2 : [.more, .lots].contains(d.much) ? 1.7 : 0.5) }
            case (_, .more), (_, .lots), (_, .twice): if let s = strength { set(s, Style.amount(s, d.much == .twice ? .twice : .lots), d) } else if kind == .motion { mix(d.much == .twice ? 200 : 170) }
            default: if let s = def.flatMap(Settings.whole) { set(s, Style.amount(s, d.much, bit: d.bit), d) } else { mix(50, d) }
            }
        }

        /// Words that say nothing but how much are about the setting before them, or all of it: “glow, not too strong”. Gives whether these are such words.
        mutating func take(bare w: [String], plain: Bool) -> Bool {
            guard let d = Style.dose(among: w, plain: plain), d.much != .none, w.allSatisfy({ (Style.filler.contains($0) || Style.isMuch($0) || Style.links.contains($0)) && (Style.paces[$0] == nil || pace != nil) }) else { return false }
            if let s = last { set(s, Style.amount(s, d.much, bit: d.bit), d) } else { take(d) }
            return true
        }

        /// What more and less come to for an effect that has these values.
        mutating func count(from now: [String: Prop], _ d: EffectDef) {
            for s in d.params.filter({ $0.id != "mix" }) + [d.param("mix")].compactMap({ $0 }) { if let how = than[s.id] { set(s, Style.amount(s, how.much, now: now[s.id]?.value.number ?? s.def.number, bit: how.bit), how) } }
        }

        /// “More glow”: as it comes where there is none, and more than there is where there is one.
        mutating func want(_ d: Dose) {
            if d.bit, strength.map({ def.flatMap(Settings.whole)?.id == $0.id }) ?? true { take(Dose(much: .little)) }
            if let s = strength { than[s.id] = d }
            asked = d
        }

        /// It is to be stronger than it comes or than it is, and has no one setting for that.
        var boost: Dose? { strength == nil && kind != .grade ? asked.flatMap { [.more, .lots, .twice].contains($0.much) ? $0 : nil } : nil }

        /// How it is without what was said about how much of all of it, and about the setting that would be changed for that.
        mutating func forget(_ main: ParamSpec? = nil) {
            let ids = ["mix", "", main?.id ?? ""]
            for id in ids { said.removeAll { $0.id == id }; than[id] = nil }
            (share, asked) = (nil, nil)
            ops = ops.map { o in
                var o = o
                if let s = o["settings"]?.object { o["settings"] = .object(s.filter { !ids.contains($0.key) }) }
                (o["strength"], o["amount"]) = (nil, nil)
                return o
            }
        }

        /// How fast it plays: 0.5 is slow motion.
        var pace: Double? { kind == .turn ? (ops[0]["set"]?["slowMotion"] ?? ops[0]["set"]?["speed"])?.double.flatMap { $0 == 1 ? nil : $0 } : nil }
        mutating func play(_ speed: Double) {
            let v = ((speed * 20).rounded() / 20).clamped(0.05, 20)
            ops[0]["set"] = .object([v < 1 ? "slowMotion" : "speed": .number(v)])
            name = v == 1 ? "normal speed" : v < 1 ? "\((v * 100).short)% of the speed" : "\(v.short) times the speed"
        }

        /// The movement, when it is one of the library.
        var move: MotionPreset? { kind == .motion ? ops.lazy.compactMap { $0["motion"]?.text.flatMap { PresetRegistry.shared.motion($0) } }.first : nil }

        /// A transition. It has no strength.
        fileprivate var isCut: Bool { kind == .motion && move == nil }

        /// “Fade to black and white”: an effect that comes, or goes, with its mix.
        fileprivate var isDrain: Bool { ops.contains { $0["op"] == "animate" } }

        /// “A slow fade in”, “a fast glitch”. Gives whether it has a speed or a length of its own.
        mutating func take(fast: Bool) -> Bool {
            // (It takes as long as the clip as it comes, and nothing is slower.)
            if isDrain { if fast { last(1) }; return true }
            // (“Half speed” says itself how slow.)
            if let v = pace { if fast == (v > 1), !Op.words(words).contains(where: { Style.times[$0] != nil }) { play(v < 1 ? 0.25 : 4) }; return fast == (v > 1) }
            if kind == .motion {
                var long: Double?, round = false
                ops = ops.map { o in
                    var o = o
                    let m = o["motion"]?.text.flatMap { PresetRegistry.shared.motion($0) }
                    // (A move of the camera is slow as it comes, and about a fast one the command says that it takes as long as the clip.)
                    if m?.timed == false { if fast { o["duration"] = 1 }; return o }
                    round = m?.whole ?? false
                    long = ((m?.duration ?? 1) * (fast ? 0.5 : round ? 2 : 3) * 10).rounded() / 10
                    o["duration"] = .number(long ?? 1)
                    return o
                }
                said.removeAll { $0.id == "duration" }
                if let long { said.append(("duration", round ? "\(Show.seconds(long)) a round" : "a duration of \(Show.seconds(long))")) }
                return true
            }
            guard let s = def?.params.first(where: { $0.kind == .number && ["speed", "rate", "pace"].contains($0.id) }) else { return false }
            set(s, Style.amount(s, fast ? .lots : .little))
            return true
        }

        /// “Fade in over 2 seconds”
        mutating func last(_ seconds: Double) {
            ops = ops.map { o in o["motion"] != nil || o["transition"] != nil || o["op"] == "animate" ? o.merging(["duration": .number(seconds)]) { $1 } : o }
            said.removeAll { $0.id == "duration" }
            // (About a move of the camera the command says that it takes as long as the clip.)
            if move?.timed != false { said.append(("duration", move?.whole == true ? "\(Show.seconds(seconds)) a round" : "a duration of \(Show.seconds(seconds))")) }
        }

        /// How far a zoom is to go: “zoom in by 20%”, “zoom in to 120%”. (The amount of the movement is a part of how far it usually goes: 20% of that would be a zoom of 3%.)
        private(set) var goal: (percent: Double, isTo: Bool, from: Double?)?
        /// The same with the words around the number.
        fileprivate mutating func take(_ percent: Double, _ link: [String]) {
            // “Slow down by 20%” leaves 80%.
            if let v = pace, v < 1, percent < 100, words.hasSuffix("down"), !link.contains("to"), !link.contains("at") { take(100 - percent) }
            else if ["Slow Push In", "Slow Pull Out", "Punch Zoom"].contains(move?.name), !link.contains("strength"), !link.contains("intensity"), percent != 100 || link.contains("by") {
                goal = (percent, link.contains("to") || percent > 100, nil)
                said.removeAll { $0.id == "mix" }
                said.append(("mix", "a zoom \(goal?.isTo ?? false ? "to" : "of") \(percent.short)%"))
            } else { take(percent) }
        }
        /// “Zoom in from 100% to 120%”. The numbers say which way it goes. Gives whether this is a zoom.
        fileprivate mutating func take(from a: Double, to z: Double) -> Bool {
            guard let name = move?.name, ["Slow Push In", "Slow Pull Out", "Punch Zoom"].contains(name), a >= 0, z > 0, a != z else { return false }
            goal = (z, true, a)
            said.removeAll { $0.id == "mix" }
            said.append(("mix", "a zoom from \(a.short)% to \(z.short)%"))
            if name != "Punch Zoom", let way = Style.part("motion \(z > a ? "Slow Push In" : "Slow Pull Out")"), way.name != name { (self.name, ops) = (way.name, way.ops) }
            return true
        }
        fileprivate mutating func goes(_ a: Double, _ z: Double) { said = said.map { $0.id == "mix" ? ("mix", "a zoom from \(a.short)% to \(z.short)%") : $0 } }

        /// The setting that makes it stronger.
        fileprivate var strength: ParamSpec? { def.flatMap { Settings.main($0) }.flatMap { $0.id != "mix" && [.number, .angle].contains($0.kind) && !$0.integer ? $0 : nil } }

        /// Less of what bends or moves the picture is a smaller move: mixed with the picture as it was, everything would be there twice.
        private mutating func mix(_ percent: Double, _ how: Dose? = nil) {
            if goal != nil || isCut { return }
            // (“To black and white at 50%” goes half of the way. A soft one isn't less of it.)
            if isDrain {
                guard how == nil else { return }
                let ends = ["from", "to"].map { ((ops[1][$0]?.double ?? 0) * percent / 100).tidy }
                ops[1].merge(["from": .number(ends[0]), "to": .number(ends[1])]) { $1 }
                return said = said.map { $0.id == "mix" ? ("mix", "its mix going from \(ends[0].short)% to \(ends[1].short)%") : $0 }
            }
            // A fade or a turn is there or not: a softer one takes longer, and a stronger turn is a faster one.
            if let m = move, !Style.isGraded(m) { _ = take(fast: m.whole && percent > 100); return }
            if let d = def, [.distort, .blur, .time].contains(d.category), let s = Settings.whole(d) { return set(s, s.def.number * percent / 100, how) }
            // (A sound can't always be mixed with how it was: it gets less of everything.)
            if let d = def, d.param("mix") == nil { return (d.param("blend").map { [$0] } ?? d.params.filter { $0.kind == .number && $0.unit == .percent && $0.range?.lowerBound == 0 }).forEach { set($0, $0.def.number * percent / 100, how) } }
            ops = ops.map { Style.scaled($0, percent / 100) }
            if kind == .stack { share = percent }
            than["mix"] = def == nil ? nil : how.flatMap { $0.isThan ? $0 : nil }
            said.removeAll { $0.id == "mix" }
            if kind != .turn { said.append(("mix", "\(kind == .look ? "strength" : kind == .motion ? "amount" : "mix") \(percent.short)%")) }
        }

        /// The look it puts on.
        var look: String? { ops.lazy.compactMap { $0["look"]?.text }.first }

        /// What a word for colors does to a look that is there or named beside it: “cold, vintage” is the old postcard, and cooler. (Not when the look itself was named.)
        var tone: Part? {
            guard kind == .look, ops.count == 1, let n = look, Easing.key(n) != Easing.key(words), var p = Style.tones[n].flatMap({ Style.part("grade " + $0) }) else { return nil }
            if let s = ops[0]["strength"]?.double { p.ops = p.ops.map { Style.scaled($0, s / 100) } }
            (p.words, p.also) = (words, also)
            return p
        }

        /// “Not mirrored”: the way it was filmed.
        var back: Part? {
            let ways: [String: (String, JSON)] = ["mirrored": ("not mirrored", ["mirrored": false]), "upside down": ("upright", ["rotation": 0]), "backwards": ("forwards", ["reversed": false])]
            return kind == .turn ? { Part(words: "not \(words)", kind: .turn, name: $0.0, ops: [["op": "set", "set": $0.1]]) }(ways[name] ?? ("normal speed", ["speed": 1])) : nil
        }

        /// Without these commands and effects. nil when nothing is left of it.
        func leaving(out types: Set<ID>, look: Bool = false) -> Part? {
            var p = self
            p.ops = ops.filter { o in !(look && o["look"] != nil || o["effect"]?.text.map(types.contains) ?? false) }
            guard let o = p.ops.first else { return nil }
            p.lacks = (defs + ops.compactMap { $0["effect"]?.text.flatMap { EffectRegistry.shared[$0] } }).filter { types.contains($0.id) }.map(\.name).reduce(into: []) { l, n in if !l.contains(n) { l.append(n) } }
            if p.ops.count == ops.count { return p }
            p.name = p.ops.compactMap { $0["look"]?.text ?? $0["effect"]?.text.flatMap { EffectRegistry.shared[$0]?.name } }.joined(separator: " + ")
            if o["effect"] != nil { p.kind = .effect }
            return p
        }

        /// What it is made of.
        var defs: [EffectDef] {
            ops.flatMap { o in
                (o["effect"] ?? o["generator"])?.text.flatMap { EffectRegistry.shared[$0] }.map { [$0] } ?? o["stack"]?.text.flatMap { PresetRegistry.shared.stack($0) }?.effects.compactMap { EffectRegistry.shared[$0.type] } ?? []
            }
        }
        /// It is little or nothing without movement: a camera move, falling snow, a glitch that comes and goes, trails behind what moves.
        var moves: Bool {
            kind == .motion || kind == .overlay || defs.contains { d in
                if case .none = d.memory { return d.animated && (d.poster != 1 || d.category == .glitch) }
                return d.category == .time || d.category == .glitch
            }
        }
        /// The second of the clip where it shows well.
        var moment: Double { defs.map(\.poster).max() ?? 1 }
        /// It is about the screen or the tape the video plays from, so titles belong under it, too. Grain and dust are on the picture.
        var isScreen: Bool { [.effect, .stack].contains(kind) && defs.contains { [.retro, .glitch].contains($0.category) && !["filmGrain", "dustScratches", "filmBurn", "disposableCamera"].contains($0.id) } }

        var json: JSON {
            ["words": .string(words), "kind": .string(kind.rawValue), "name": .string(name), "category": .string(kind == .effect ? defs.first?.category.rawValue ?? "" : kind.rawValue),
             "ops": .array(ops.map { .object($0) }), "moves": .bool(moves), "moment": .number(moment), "screen": .bool(isScreen)]
        }
    }

    // MARK: What people say

    /// Words that are no name in the library, or whose name is less than what people mean by them. The first line that has a word counts.
    private static let meanings = """
        stack Matinee: cinematic, cinema, movie, hollywood, epic, movie trailer, trailer, blockbuster
        look Golden Reel + effect filmGrain: film, film look, filmic, analog, analogue, 35mm, kodak, kodachrome, ektachrome, film photo, shot on film, on film
        look Soft Negative: portra, kodak portra, portra 400, kodak portra 400, kodak gold, kodak gold 200, fuji 400h, fuji pro 400h
        look North Light + effect halation: cinestill, cinestill 800t, 800t
        look Old Postcard + effect filmGrain: vintage, nostalgic, nostalgia, 70s, 1970s, seventies, aged, old
        stack Found Postcard: old photo, old photograph, old picture, antique, antique photo
        effect vhs: 80s, 1980s, eighties, retro, videotape, lofi, lo fi
        effect camcorder: 90s, 1990s, nineties, home video, old home video, old video, date stamp, time stamp, timestamp, date and time, date and time stamp
        effect homeMovie: 50s, 60s, 1950s, 1960s, fifties, sixties, old home movie
        stack Silent Movie: 20s, 1920s, twenties, silent film, silent movie, old movie, charlie chaplin
        stack Mall Photo Booth 2003: 2000s, early 2000s, y2k, 2003, early 00s, 00s
        stack After School TV: music video, 2000s music video, y2k music video
        look Hard Shadow + effect filmGrain: noir, film noir, detective movie, sin city
        look Midnight Blue + effect vignette: moody, dark and moody, gloomy, mysterious, gritty, low key, low key lighting
        look After the Rain + effect filmGrain + effect vignette + effect flicker: horror, scary, creepy, spooky, haunted, halloween, horror movie
        effect dayForNight: night, at night, nighttime, night time, moonlight
        stack Neon Noir: cyberpunk, blade runner, futuristic
        stack Dream Diary: dreamy, dream, dreamlike, ethereal, memory, flashback, fairy tale, fairytale, magical
        look Blush + effect softFocus: romantic, wedding, soft and romantic
        look Blush: pastel colors, pastel tones, pastel colours, soft colors, wes anderson, cute, kawaii
        look Carnival: vivid, vibrant, colorful, colourful, punchy, pop, bold colors, bright colors, strong colors, velvia, fuji velvia, fujichrome
        look Honey Hour: warm, cozy, cosy, autumn, warm colors, warm tones, warm colours
        look Glacier: cold, icy, frosty, winter, cold colors, cold tones
        look North Light: cool colors, cool tones, cool colours, blue, bluish
        look Faded Denim: faded, washed out, matte, faded colors
        look After the Rain: muted, muted colors, desaturated
        look Quiet Natural: natural, natural colors, natural colours, neutral, neutral colors
        effect goldenHour: golden hour, sunset, sunset light, evening sun, evening light, sunny, golden light, golden, summer
        stack Acid Garden: trippy, psychedelic, lsd, acid, acid trip, hallucination
        stack Warehouse Party: rave, nightclub, club, techno, warehouse party
        stack Dial-Up Video: low quality, bad quality, low res, lowres, deep fried, meme, old youtube, early youtube, early internet
        effect oilPaint: oil painting, painting, painted, painterly, van gogh, vincent van gogh
        effect brushStrokes: monet, claude monet, impressionist, impressionism, impressionistic, acrylic, acrylic painting
        stack Museum Wall: rembrandt, renaissance, renaissance painting, baroque, old master, caravaggio
        effect screenPrint: warhol, andy warhol, silk screen, silkscreen
        effect comicBook: lichtenstein, roy lichtenstein, marvel
        effect stencil: banksy, street art, graffiti
        effect gouache: ghibli, studio ghibli, matisse, hockney, illustration, illustrated
        effect cartoon: cartoonish, disney, pixar, animated movie, animated film
        effect blockPrint: hokusai, ukiyo e, woodcut, linocut, woodblock, woodblock print
        effect penHatching: manga
        effect pencilSketch: drawn, sketched, pencil drawing, leonardo da vinci, da vinci
        effect inkDrawing: line drawing
        effect wordArt: 3d text, 3d title, 3d titles, 3d letters, 3d lettering
        effect toyBricks: lego, legos, lego bricks
        effect blocks3d: minecraft, voxel, voxels
        effect pocketConsole: gameboy, game boy
        effect dither: dithered, dithering, 1 bit
        effect homeComputer: commodore 64, c64, ms dos, old computer
        effect terminalFeed: hacker, hacker terminal
        effect duotone + effect crt: vaporwave, synthwave, retrowave, outrun
        effect thermal: predator, heat camera
        effect blackWhite: no color, no colour, no colors, no colours, without color, without colour, without colors, without colours, colorless, colourless
        effect autoEnhance: enhance, enhanced, better, nicer, improve, improved, professional, clean, crisp, better colors, fix the colors, fix the lighting, color correction, colour correction, correct the colors
        effect tealOrange: teal shadows and orange highlights, orange highlights and teal shadows, teal shadows orange highlights
        effect cutout: without background, no background, without the background, transparent background, remove the background, remove its background, cut out, background removed
        effect backgroundBlur: blur the background, blurred background, blurry background, background blur, blur background, out of focus background, portrait mode, portrait mode blur
        effect bling: sparkly, sparkles, sparkling, glittering
        effect shake: shake, shaking, shaky
        effect sharpen: sharper, crisper, less blurry
        effect softFocus: softer, soft, soft light
        effect filmGrain: grainier, more grain, high iso
        effect cinemaBars: letterboxed, letterboxing, cinemascope
        effect fillBars: blurred bars, blurry bars, blur bars, blur the bars, blurred black bars, blurred side bars, blurred sides, blurry sides, blur the sides, blurred borders, blur fill, blurred fill, blurry fill
        effect vertigo: dolly zoom, vertigo zoom, hitchcock zoom
        overlay snow: snow, snowing, falling snow, snow falling, snowy, christmas, winter wonderland
        overlay snow/Blizzard: blizzard, snowstorm, snow storm, heavy snow
        overlay snow/Falling Ash: falling ash, ash falling
        overlay rain: rain, raining, rainy, falling rain, rain falling
        overlay rain/Cloudburst: heavy rain, pouring rain, downpour
        overlay rain + overlay lightning: storm, stormy, thunderstorm
        overlay confetti: confetti, falling confetti, birthday, celebration
        overlay confetti/Gold: gold confetti, golden confetti
        overlay confetti/Money Rain: money rain, raining money, rain of money, falling money, flying money
        overlay petals: petals, falling petals, flower petals, cherry blossoms, cherry blossom, sakura
        overlay petals/Autumn Leaves: falling leaves, leaves falling, autumn leaves, falling autumn leaves, fall leaves, leaves
        overlay petals/Rose Petals: rose petals, falling rose petals, red petals
        overlay hearts/Soap Bubbles: soap bubbles, floating bubbles, bubbles
        overlay hearts: hearts, floating hearts, valentine, valentines, valentines day
        overlay fire: fire, flames, burning, on fire, in flames
        overlay sparks: sparks, embers, flying sparks
        overlay fog: fog, foggy, mist, misty, smoke, smoky
        overlay dust/Fairy Dust: fairy dust, pixie dust
        overlay dust: dust, dust particles, floating dust, dusty
        overlay bokehLights: bokeh lights
        overlay lightning: lightning, thunder
        overlay fireworks: fireworks, new year, new years eve
        overlay laserBeams: lasers, laser beams, laser show
        overlay speedLines: speed lines, anime lines
        overlay discoLights: disco, disco ball, disco lights
        overlay codeRain: matrix, digital rain, code rain
        turn upside down: upside down, turned around, flip vertically
        turn mirrored: mirrored, mirror it, mirror this, flip, flipped, flip horizontally, mirror image
        turn half the speed and twice as long: slow motion, slow mo, slowmo, slowed, slowed down, slow down, slowing down, speed down, half speed, half the speed, half as fast
        turn twice the speed and half as long: fast motion, sped up, speed up, speeding up, double speed, twice as fast, twice the speed, double the speed
        turn backwards: backwards, backward, reversed, in reverse, reverse
        turn normal speed: normal speed, original speed, regular speed, real speed, real time
        grade exposure 30: brighter, lighter, bright, more light, light up, lighten up, brighten up, high key, high key lighting
        grade exposure -30: darker, dark, dimmer, dim down, less bright, less light
        grade temperature 35: warmer, warm up
        grade temperature -35: cooler, colder, cool down, less warm
        grade contrast 35: more contrast, contrasty, high contrast, higher contrast, stronger contrast
        grade contrast -30: less contrast, low contrast, lower contrast, flatter
        grade saturation 40: more colorful, more colourful, more saturated, more saturation, more color, more colour, more colors, more colours, more vivid, saturate
        grade saturation -40: less colorful, less colourful, less saturated, less saturation, less color, less colour, less colors, less colours, fewer colors
        grade vibrance 30: more vibrance
        grade vibrance -30: less vibrance
        grade blacks -30: deeper blacks, deep blacks, crushed blacks, deeper shadows, deep shadows, darker shadows, crushed shadows
        grade shadows 30: lighter shadows, brighter shadows, lifted shadows, lift shadows, lift the shadows, raise shadows, raise the shadows, open shadows
        grade highlights 30: brighter highlights
        grade highlights -30: darker highlights
        motion Slow Push In: push in, zoom in, slow zoom in, slow zoom, zoom, zooming, zooming in, zooms in, slowly zoom in, slowly zooming in, dolly in, dolly shot, drone shot, aerial shot, move closer, moves closer, moving closer, push
        motion Slow Pull Out: pull out, zoom out, slow zoom out, zooming out, zooms out, slowly zoom out, pull back, pulls back, pulling back, dolly out
        motion Pan Right: pan, panning, slow pan, camera pan, pan across, panning right, slow pan right, pan to the right, slow pan to the right, pans right, left to right, from left to right, tracking shot
        motion Pan Left: panning left, slow pan left, pan to the left, slow pan to the left, pans left, right to left, from right to left
        motion Pan Up: tilt up, panning up, slow pan up, slow tilt up, crane shot, crane up
        motion Pan Down: tilt down, panning down, slow pan down, slow tilt down
        motion Drift: drift, drifting, slow movement, gentle movement, subtle movement, slight movement, slow motion camera, alive
        motion Parallax Float: parallax, 3d, 3d effect, 3d movement, depth, 3d photo
        motion Handheld: handheld, hand held, handheld camera, shaky cam, shaky camera, wobbly camera
        motion Float: floating, hover, hovering
        motion Sway: swaying, swing, swinging, rocking
        motion Bounce Drop: bouncy, bouncy animation, bouncy movement, bouncy entrance
        motion Breathe: breathe, breathing, pulsing, pulsating
        motion Spin: spin, spinning, rotate, rotating
        motion Fade In + motion Fade Out: fade in and out, fades in and out
        """

    /// Words of the lists that people also use for what is in a picture, or for the video itself. In a whole sentence they are taken for a
    /// style only when they are said like one: “snow effect”, “add snow”, “make it warm”.
    private static let common: Set<String> = Set("""
        old film movie trailer night party snow rain fire dust fog mist smoke storm dark light bright warm cool cold blue pink pop action summer winter autumn sunset sunny christmas birthday halloween
        valentine valentines newyear newyearseve celebration wedding love hearts heart petals flowers club dream memory cute clean better nicer professional soft sharp golden gold ice water paper poster
        stamp sticker bubbles blizzard leaves page border frame framing grid mirror wave waves ripple bend tile tiles scan wall noise grain paint painting drawing sketch illustration musicvideo homevideo oldvideo oldphoto oldpicture
        oldphotograph oldmovie movietrailer antique color colour colors skin face key keying echo trail trails velocity shadow shadows outline stroke contour round rounded reflection portrait perspective pinch
        sphere negative temperature tint warmth exposure contrast brightness saturation adjust adjustment wheels gray grey dots monitor television tv tape pixel pixels news game gaming fashion modern
        natural nature neutral fresh city citynight space sky stars star magic magical epic depth alive push 3d matrix meme club hacker fish radio record speech voice phone gate
        trip flash strobe lightning sparks fireworks lasers beauty retouch slowdown speedup projector canvas chalk melt tunnel page spotlight flicker haze bloom fax receipt scatter bulge fan high low flat matte bars strip
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Words around a style that show it is meant as one.
    private static let after: Set<String> = ["look", "looks", "looking", "effect", "effects", "style", "styled", "filter", "vibe", "vibes", "feel", "feeling", "aesthetic", "overlay", "grade", "grading", "mood", "tones", "colors", "colours", "version", "ish"]
    private static let before: Set<String> = ["add", "adding", "into", "like", "as", "apply", "look", "looks", "looking", "feel", "feels", "style", "more", "much", "bit", "slightly", "little", "effect", "lots"]
    /// What a style can be on, or be named after.
    private static let things: Set<String> = ["clip", "clips", "video", "videos", "photo", "photos", "picture", "pictures", "pic", "pics", "image", "images", "footage", "shot", "shots", "song", "track", "music", "montage", "movie", "trip", "folder", "scene", "project"]
    private static let few: Set<String> = ["bit", "little", "slightly", "slight", "subtle", "subtly", "gentle", "gently", "touch", "hint", "lightly", "faint", "mild", "mildly", "light", "soft"]
    private static let many: Set<String> = ["very", "really", "super", "extremely", "extreme", "much", "strong", "strongly", "heavy", "heavily", "intense", "lots", "lot", "way", "ultra", "extra", "incredibly", "insanely", "highly", "totally", "completely", "fully", "absolutely"]
    /// The same about a single setting: high saturation, less noise.
    private static let more = many.subtracting(["way"]).union(["high", "more", "stronger", "strongest", "heavier", "severe", "bad", "big", "bold", "massive", "maximum", "max", "plenty", "tons", "full", "clear", "clearly", "visible"])
    private static let fewer = few.union(["low", "less", "weak", "weaker", "weakly", "reduced", "small", "tiny", "minimal"])
    /// Behind a setting they only say once more that something is wrong with the picture: tracking errors.
    private static let trouble: Set<String> = ["error", "errors", "problem", "problems", "trouble", "issue", "issues", "glitch", "glitches", "artifact", "artifacts", "line", "lines", "mark", "marks", "failure", "failures", "color", "colors", "colour", "colours"]
    /// Beside a style they say what it is anyway: an old VHS tape, a real CRT television.
    private static let same: Set<String> = ["old", "older", "real", "true", "classic", "typical", "authentic", "proper", "tape", "tv", "television", "screen", "monitor", "camera", "era", "time", "times", "days", "type", "tone", "touch"]
    private static let not: Set<String> = ["no", "without", "not", "remove", "less", "minus", "dont", "drop", "lose", "never", "delete", "disable"]
    /// “Not too strong a glow” is a glow, but “no strong glow” is none.
    private static let nots: Set<String> = ["not", "dont", "isnt", "arent", "shouldnt"]
    /// These are meant from what is there.
    private static let above: Set<String> = ["more", "stronger", "heavier", "higher", "bigger", "larger", "greater", "increased", "increase", "raise", "boost"], below: Set<String> = ["less", "weaker", "fewer", "lower", "smaller", "reduced", "decreased", "reduce", "decrease"]
    private static let times: [String: Much] = ["half": .half, "twice": .twice, "double": .twice]
    private static let paces = ["slow": false, "slowly": false, "fast": true, "quick": true, "quickly": true, "rapid": true, "rapidly": true]
    /// Whether a word is about how much.
    private static func isMuch(_ w: String) -> Bool { times[w] != nil || [not, nots, more, fewer, above, below].contains { $0.contains(w) } }
    /// What comes behind “zoom in slightly” when that is all about the zoom. (“Fade in a little later” is about later.)
    private static let joins: Set<String> = ["by", "to", "at", "with", "without", "and", "but", "then", "plus", "for", "on", "in", "from", "into", "over", "during", "while", "until", "around", "about"]
    /// Between “not” and how much: not too strong, not such a heavy one.
    private static let links: Set<String> = ["too", "so", "that", "such", "as", "quite", "all", "a", "an", "the", "of", "any", "way", "just", "only", "be", "is", "it", "its", "them", "make", "made", "look", "looking", "get", "have", "visible", "clear", "clearly"]
    /// Behind a style these belong to it: a Wes Anderson movie, a pop art poster.
    private static let kinds: Set<String> = ["film", "movie", "painting", "drawing", "illustration", "sketch", "poster", "paper", "trailer", "memory", "dream", "light", "scene"]
    /// Between “make” and a style: make it, this whole picture, … warm.
    private static let what: Set<String> = things.union(few).union(many).union(["it", "this", "that", "these", "those", "them", "the", "my", "everything", "all", "whole", "look", "more", "so", "a"])
    /// Words that say nothing about the style.
    private static let filler: Set<String> = Set("""
        a an the it its this that these those them my your our of to in on at for with and or but then plus also please make makes made making give gives turn put get have has want would like can could be is are
        some something kind sort very really so too more most just all everything over under across through from into as by i me we you now new again same one nice good great cool slow slowly quick quickly fast rapid rapidly percent even far quite rather
        """.split(whereSeparator: \.isWhitespace).map(String.init)).union(after).union(before).union(things).union(few).union(many)

    /// Phrases without spaces and signs, with what they mean.
    private static let table: [String: Part] = {
        var out: [String: Part] = [:]
        for line in meanings.split(separator: "\n") {
            let p = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2 else { continue }
            let made = p[0].components(separatedBy: " + ").compactMap(part)
            guard let first = made.first else { continue }
            // Several things that are one style: what it is called is its first one, or the words themselves.
            for w in p[1].components(separatedBy: ", ") where out[Easing.key(w)] == nil {
                out[Easing.key(w)] = Part(words: w, kind: first.kind, name: made.map(\.name).joined(separator: " + "), ops: made.flatMap(\.ops), isCommon: common.contains(Easing.key(w)))
            }
        }
        // “Higher contrast”, “low brightness”
        for t in tuned {
            for (list, to) in [(["more", "high", "higher", "strong", "stronger", "extra", "much", "hard", "harder", "rich", "richer", "increase", "raise", "boost"], t.up), (["less", "low", "lower", "weak", "weaker", "little", "soft", "softer", "reduce", "decrease", "no", "without"], t.down)] {
                guard let to, let p = out[Easing.key(to)] else { continue }
                // (Soft warmth is some.)
                for w in list where !w.hasPrefix("soft") || !["temperature", "exposure"].contains(t.id) { for n in t.names where out[Easing.key(w + n)] == nil { out[Easing.key(w + n)] = p } }
                if t.id == "saturation" { for w in ["increase", "raise", "boost", "stronger", "richer", "reduce", "decrease", "weaker"] where list.contains(w) { for n in ["color", "colors", "colour", "colours"] { out[w + n] = p } } }
            }
        }
        return out
    }()

    /// "effect vhs", "grade exposure 30", "overlay petals/Autumn Leaves"
    private static func part(_ s: String) -> Part? {
        let w = s.split(separator: " ", maxSplits: 1).map(String.init)
        guard w.count == 2, let kind = Kind(rawValue: w[0]) else { return nil }
        switch kind {
        case .effect: return EffectRegistry.shared[w[1]].map { effect($0) }
        case .overlay:
            let n = w[1].components(separatedBy: "/")
            guard let d = EffectRegistry.shared[n[0]] else { return nil }
            guard n.count > 1 else { return overlay(d) }
            return d.presets.first { $0.name == n[1] }.map { overlay(d, $0) }
        case .stack: return PresetRegistry.shared.stack(w[1]).map(stack)
        case .look: return Words.look(w[1]).map(look)
        case .motion: return PresetRegistry.shared.motion(w[1]).map(motion)
        case .turn:
            let ways: [String: JSON] = ["mirrored": ["mirrored": true], "upside down": ["rotation": 180], "backwards": ["reversed": true], "half the speed and twice as long": ["slowMotion": 0.5], "normal speed": ["speed": 1]]
            return Part(words: "", kind: .turn, name: w[1], ops: [["op": "set", "set": ways[w[1]] ?? ["speed": 2]]])
        case .grade:
            let v = w[1].split(separator: " ").map(String.init)
            guard v.count == 2, let n = Double(v[1]) else { return nil }
            let names = ["exposure": ("brighter", "darker"), "temperature": ("warmer", "cooler"), "contrast": ("more contrast", "less contrast"), "saturation": ("stronger colors", "weaker colors"), "fade": ("more faded", "less faded"), "vibrance": ("more vibrance", "less vibrance"), "blacks": ("lifted blacks", "deeper blacks"), "shadows": ("lighter shadows", "darker shadows"), "highlights": ("brighter highlights", "darker highlights")]
            return names[v[0]].map { Part(words: "", kind: .grade, name: n > 0 ? $0.0 : $0.1, ops: [["op": "apply_look", v[0]: .number(n)]]) }
        }
    }

    private static func effect(_ d: EffectDef, _ more: [String: JSON] = [:]) -> Part {
        var p = Part(words: "", kind: .effect, name: d.name, ops: [["op": "add_effect", "effect": .string(d.id)]])
        p.take(more, of: d)
        return p
    }
    private static func overlay(_ d: EffectDef, _ p: EffectPreset? = nil) -> Part {
        var o: [String: JSON] = ["op": "add_generator", "generator": .string(d.id)]
        if let p { o["preset"] = .string(p.name) }
        // (“Gold” alone doesn't say what is falling.)
        return Part(words: "", kind: .overlay, name: p.map { $0.name.contains(" ") ? $0.name : "\(d.name) (\($0.name))" } ?? d.name, ops: [o])
    }
    /// Two words, of which the first says which kind it is: white petals, neon rain.
    private static func overlay(_ word: String, _ k: String) -> Part? {
        guard !filler.contains(word), let p = table[k], p.kind == .overlay, p.ops.count == 1, p.ops[0]["preset"] == nil, let d = p.ops[0]["generator"]?.text.flatMap({ EffectRegistry.shared[$0] }), let s = d.preset(for: SearchWords(word)) else { return nil }
        var kind = overlay(d, s)
        kind.isCommon = p.isCommon
        return kind
    }
    private static func stack(_ s: EffectStack) -> Part { Part(words: "", kind: .stack, name: s.name, ops: [["op": "apply_stack", "stack": .string(s.name)]]) }
    private static func look(_ l: Look) -> Part { Part(words: "", kind: .look, name: l.name, ops: [["op": "apply_look", "look": .string(l.name)]]) }
    private static func motion(_ m: MotionPreset) -> Part { Part(words: "", kind: .motion, name: m.name, ops: [["op": "apply_motion", "motion": .string(m.name)]]) }

    /// What these words are the name of. Only that: “old barn” is nothing.
    private static func named(_ k: String) -> Part? {
        if let p = table[k] { return p }
        let r = PresetRegistry.shared
        var p: Part?
        if let m = r.motions.first(where: { Easing.key($0.name) == k || Easing.key($0.id) == k }) { p = motion(m) }
        else if !["transition", "color", "colors", "colour", "colours"].contains(k), let d = Words.known(k, [.filter]), d.id != ChimeraFX.effect {
            // “Dim” and “cool tone” are about the colors, and those are one look. “Contrast” alone doesn't say whether there is to be more or less.
            if let a = Words.about(k, d), a.setting != "colorize" {
                guard let v = a.value.flatMap(Double.init), let g = part("grade \(a.setting) \(v < 0 ? "-" : "")\(a.setting == "temperature" ? 35 : 30)") else { return nil }
                p = g
            } else { p = effect(d, Words.more(k, d)) }
        }
        else if let n = Words.allStacks.first(where: { $0.word == k })?.name, let s = r.stack(n) { p = stack(s) }
        else if let s = r.stacks.first(where: { Easing.key($0.name) == k }) { p = stack(s) }
        // (“Glow, subtle” is about the glow, though there is a look for that word.)
        else if !few.contains(k), !many.contains(k), let l = Words.look(k) { p = look(l) }
        else if let d = EffectRegistry.shared.all.first(where: { $0.isOverlay && Easing.key($0.name) == k }) { p = overlay(d); p?.isCommon = true; return p }
        p?.isCommon = common.contains(k)
        return p
    }

    /// An effect with what it is to be like in its name: “blue glow”, “tint it red”, “horizontal blur”, “golden glow”, “VHS Clean Playback”.
    private static func styled(_ words: [String]) -> Part? {
        for n in 1..<max(1, words.count) {
            for (name, ready) in [(words[..<n], words[n...]), (words[n...], words[..<n])] {
                // (“Soft glow” is little of it.)
                guard case let k = Easing.key(ready.joined()), readies.contains(k), ready.count > 1 || !ready.contains(where: { isMuch($0) || filler.contains($0) }), let p = named(Easing.key(name.joined())), p.kind == .effect, p.ops[0]["preset"] == nil, let d = p.def,
                      let s = d.presets.first(where: { Easing.key($0.name) == k }) else { continue }
                return effect(d, ["preset": .string(s.name)])
            }
        }
        let w = words.filter { !["it", "this", "everything", "in", "with", "a"].contains($0) }
        guard w.count > 1, let a = w.first, let z = w.last, !filler.contains(a), !filler.contains(z), !w.contains(where: { isMuch($0) || ["and", "or", "plus", "&"].contains($0) }) else { return nil }
        guard w.contains(where: Words.colors.contains) || Way.take(w).way != nil, case let s = w.joined(separator: " "), let d = Words.turned(s, [.filter]), d.id != ChimeraFX.effect,
              table[w.filter { !Words.colors.contains($0) }.joined()].map({ $0.def?.id == d.id }) ?? true else { return nil }
        let more = Words.more(s, d).filter { d.param($0.key)?.kind != .color }
        if more["preset"] == nil, let c = w.first(where: Words.colors.contains), let color = tint(d, c, [:]) { return effect(d, more.merging(color) { a, _ in a }) }
        return more.isEmpty ? nil : effect(d, more)
    }
    /// An effect in a color. Of several the dark one is said first: teal and orange, blue and pink. `has` is what is set.
    private static func tint(_ d: EffectDef, _ color: String, _ has: [String: JSON]) -> [String: JSON]? {
        let free = d.params.filter { $0.kind == .color && has[$0.id] == nil }
        guard let s = free.first(where: { ["dark", "shadows"].contains($0.id) }) ?? free.first else { return nil }
        return [s.id: .string(color)].merging(d.param("colorize") == nil ? [:] : ["colorize": true]) { a, _ in a }
    }
    /// What the presets of the effects are called.
    private static let readies = Set(EffectRegistry.shared.all.filter { $0.kind == .filter }.flatMap { $0.presets.map { Easing.key($0.name) } })

    private static let ends: Set<String> = ["start", "end", "beginning", "ending"]
    /// Where “up” and “down” are no direction.
    private static let ownPairs: Set<String> = ["slowdown", "speedup", "closeup"]
    /// (That is how something was filmed.)
    private static func isClose(_ words: String) -> Bool { words.range(of: #"^((extreme|tight) )?close[- ]?ups?\b"#, options: .regularExpression) != nil }

    /// What comes, goes, slides and fades is a movement, whatever effect has such a word among its tags: “slide in from the left”, “fades”.
    private static func movement(_ w: [String]) -> Part? {
        guard let a = w.first, let z = w.last, w != ["dissolve"], !filler.contains(a), !ends.contains(a), paces[z] == nil, !zip(w, w.dropFirst()).contains(where: { ownPairs.contains($0 + $1) || paces[$0] != nil && ["motion", "mo"].contains($1) }), !["and", "the", "a", "an", "with", "of", "to", "from", "by", "it"].contains(z) else { return nil }
        // (“Zoom in slightly” is a zoom, and little of it. What scales up slightly doesn't pop in.)
        if w.count > 1, few.contains(z) || many.contains(z) { return a == "scale" && !w.contains("down") && z.hasSuffix("ly") ? table["zoomin"] : nil }
        let main = w.filter { paces[$0] == nil && !(few.contains($0) && $0.hasSuffix("ly")) }, bare = main.joined(separator: " ")
        if main.count < w.count, let p = table[main.joined()], p.kind == .motion { return p }
        let w = w.filter { paces[$0] == nil }, s = w.joined(separator: " ")
        let sure = MotionWords.sure(bare) ?? MotionWords.unclear(bare)?.from, names = sure.map { [$0] } ?? MotionWords.meant(s)
        let ways: Set<String> = ["in", "out", "off", "up", "down", "away", "from", "to", "left", "right"], goes: Set<String> = ["Fade In", "Fade Out", "Slide from Left", "Slide to Left", "Rise", "Rise Out", "Drop", "Drop Out", "Bounce Drop", "Pop Out"]
        // (“Focus”, “lines” and “stretch” are effects, too: alone only a word for coming and going is sure.)
        // “Glow pulse” are two things.
        guard let first = names.first, w.count > 1 ? (sure != nil || !ways.isDisjoint(with: w)) && !w.allSatisfy({ named($0) != nil }) : goes.contains(first) && !["intro", "outro"].contains(s) else { return nil }
        let parts = names.compactMap { PresetRegistry.shared.motion($0) }.map(motion)
        return parts.isEmpty ? nil : Part(words: "", kind: .motion, name: parts.map(\.name).joined(separator: " + "), ops: parts.flatMap(\.ops))
    }

    /// “Fade to black and white”: the colors go, and nothing ends in black.
    private static func drain(_ w: [String]) -> Part? {
        guard w.count > 2, case let s = w.joined(separator: " "), s.range(of: #"^(slowly |gradually )?fad(e|es|ing)( slowly| gradually)?( in| out)? (to|into|from) (an? )?\#(gray)$"#, options: .regularExpression) != nil else { return nil }
        let (a, z) = w.contains("from") ? (100.0, 0.0) : (0, 100)
        var p = Part(words: "", kind: .effect, name: EffectRegistry.shared["blackWhite"]?.name ?? "", ops: [["op": "add_effect", "effect": "blackWhite"], ["op": "animate", "property": "blackWhite.mix", "from": .number(a), "to": .number(z)]])
        p.said = [("mix", "its mix going from \(a.short)% to \(z.short)%")]
        return p
    }
    /// How people say black and white.
    private static let gray = #"(?:black (?:and|&|n) white|b ?& ?w|bw|monochrome|gr[ae]y(?:scale)?|colou?rless)"#

    /// What is done at a cut or at the end of the video: “crossfade”, “wipe left”, “fade to black”.
    private static func cut(_ w: [String]) -> Part? {
        let s = w.joined(separator: " ")
        guard let a = w.first, !filler.contains(a) else { return nil }
        if s.range(of: #"^(fad(e|es|ing)|dips?)( slowly)?( in| out)?( slowly)? (to|from) (black|white)$"#, options: .regularExpression) != nil {
            let out = w.contains("to")
            return Part(words: "", kind: .motion, name: "Fade \(out ? "to" : "from") \(w[w.count - 1].capitalized)", ops: [["op": "add_transition", "transition": .string("fade \(out ? "to" : "from") \(w[w.count - 1])"), "side": .string(out ? "end" : "start")]])
        }
        // (“Split panels” and “stretch” are effects first. A transition is meant by its whole name, and by words for nothing else.)
        let d = Words.known(s, [.transition]), sure = ["cross", "wipe"].contains { a.hasPrefix($0) } || s == "dissolve" || w.contains("transition")
        return (sure ? d ?? Words.turned(s, [.transition]) : d.flatMap { w.count > 1 && Easing.key($0.name) == Easing.key(s) ? $0 : nil }).map { Part(words: "", kind: .motion, name: $0.name, ops: [["op": "add_transition", "transition": .string(s)]]) }
    }

    /// What takes away all of a kind: “no effects”, “stop the movement”, and who has some of it. The words in `also` say so themselves: “original colors”.
    private static let offs: [(kind: Kind?, names: Set<String>, also: Set<String>, what: String, none: String, op: String, more: [String: JSON], has: (Clip, Finder) -> Bool)] = [
        (nil, ["sound", "sounds", "audio", "music", "voice", "voices", "mute", "muted", "silence", "silent"], ["mute", "muted", "silence", "silent", "stop"], "To switch the sound off", "sound", "set", ["set": ["muted": true]], { k, f in f.project.isHeard(k, in: f.comp) }),
        (.motion, ["transition", "transitions"], ["stop", "clear", "reset"], "To take transitions off", "transition", "remove_transition", [:], { k, _ in k.transitionIn != nil || k.transitionOut != nil }),
        (.motion, ["movement", "movements", "motion", "animation", "animations", "keyframes"], ["stop", "clear", "reset"], "To take all movement off", "movement", "clear_animation", [:], { k, _ in k.props.values.contains { !$0.keys.isEmpty || $0.expression != nil } }),
        (.look, ["grade", "grading", "look", "looks", "color", "colour", "colors", "colours"], ["original", "default", "normal", "reset"], "To take the look off", "look", "remove_effect", ["effect": "look"], { k, _ in k.effects.contains { $0.type == ChimeraFX.effect } }),
        (.effect, ["effect", "effects", "filter", "filters", "style", "styles", "everything", "none", "nothing", "original", "default", "normal", "reset"], ["none", "nothing", "original", "default", "normal", "reset", "clear", "stop"], "To take all effects off", "effects", "remove_effect", ["effect": "all"], { k, _ in k.effects.contains { EffectRegistry.shared[$0.type]?.kind != .generator } })]

    /// “Take the snow out”, “turn off the sound”, “get rid of the glow”
    private static let taking: Set<String> = ["take", "turn", "switch", "get"], away: Set<String> = ["out", "off", "away", "rid"]

    /// What to say about words for something that isn't done by a style: a frame that is held, captions, the opacity. With `none` only what no clip has was to go, and the text names that.
    /// `beside`: what comes at the same time.
    private static func elsewhere(_ words: String, _ call: Call?, _ f: Finder?, beside: [Part] = []) -> (text: String, none: Bool)? {
        let w = Array(Op.words(words).drop { ["a", "an", "the"].contains($0) }), said = w.joined(separator: " "), clip = call?["clip"] ?? "all", all = f.flatMap { f in try? f.clips() }
        let quiet = filler.subtracting(paces.keys).union(taking).union(away).union(["other", "else", "extra", "camera", "any"]), rest = w.filter { !quiet.contains($0) && !isMuch($0) }
        let own = rest.count == 1 ? ["faster": "speed", "slower": "speed", "louder": "volume", "quieter": "volume"][rest[0]] : nil
        // (“More speed” is about the speed, but “more zoom” about a movement.)
        let isStyle = rest.count < w.count && named(rest.joined()) != nil, bare = isStyle || !w.contains(where: isMuch) ? "" : rest.joined(separator: " ")
        if let own, let some = all?.filter({ own == "volume" ? $0.kind.hasAudio : $0.kind.hasSourceTime }), let k = some.first, some.allSatisfy({ $0.speed == k.speed }) {
            let on = some.count == all?.count ? clip : .string(some.map(\.id).joined(separator: ", "))
            return ("“\(words)” is no style. \(own == "volume" ? "How loud it is" : rest[0] == "faster" ? "Twice as fast" : "Half as fast"): \(Show.call("set", ["clip": on, "set": [own: own == "volume" ? .string(rest[0]) : .number((k.speed * (rest[0] == "faster" ? 2 : 0.5)).tidy)]])).", false)
        }
        let goes = dose(among: w)?.no != nil || !taking.isDisjoint(with: w) && !away.isDisjoint(with: w)
        // “Fast cuts”, “cut to the beat”
        if w.contains(where: ["cut", "cuts", "cutting", "edits", "editing"].contains), said.range(of: "^(?:\(cuts))$", options: .regularExpression) != nil {
            if goes { return ("", true) }
            // (A montage takes the place of files as they are, but not of what somebody has cut and changed.)
            if let f, w.contains(where: { paces[$0] == true || ["beat", "beats", "music", "rhythm", "song"].contains($0) }), f.comp.id == f.project.mainComp.id, f.comp.clips.allSatisfy({ k in k.media != nil && !f.comp.isLocked(k) && k.effects.isEmpty && k.masks.isEmpty && k.props.isEmpty && k.speed == 1 && k.transitionIn == nil && k.transitionOut == nil }) { return ("“\(words)” is no style. A montage of short shots from the files of the project: \(Show.call("cut_to_beat", ["project": .string(f.project.id)])).", false) }
            let k = all?.first { k in k.duration > 1 && !(f?.comp.isLocked(k) ?? false) }
            return ("“\(words)” is no style. \(k.map { "To cut a clip in two: \(Show.call("split", ["clip": .string($0.id), "at": .number((($0.start + $0.duration / 2) * 10).rounded() / 10)]))" } ?? "split cuts a clip in two").", false)
        }
        if let a = Habits.advice(own ?? (["speed", "volume", "opacity", "transparency", "scale", "size", "position"].contains(bare) ? bare : said), instead: "style") { return ("“\(words)” is no style. \(a)", false) }
        let unseen = isSound(all ?? []) ? seen(words, all ?? []) : nil
        if w.count == 1, said.hasSuffix("k") || said.hasSuffix("kelvin"), Double(said.prefix { $0.isNumber || $0 == "." }) ?? 0 >= 1000 { return (unseen ?? "“\(words)” is no style: colors are only made warmer or colder than they are, with \(Show.call("style", ["clip": clip, "style": "warmer"])) or \(Show.call("style", ["clip": clip, "style": "cooler"])).", false) }
        if ["transition", "transitions"].contains(said), !isSound(all ?? []) { return ("“\(words)” is no style. For the cuts between clips: \(Show.call("add_transition", ["clip": "all"])).", false) }
        // “Bigger” and “top left” are about the clip in the frame.
        if let n = ["bigger", "larger", "smaller"].first(where: { said == $0 }) ?? (isClose(said) ? "bigger" : nil) { return (unseen ?? "“\(words)” is no style. The size in the frame: \(Show.call("set", ["clip": clip, "set": ["scale": .string(n == "smaller" ? n : "bigger")]])).", false) }
        let isLower = said.hasSuffix("lower third") || said.hasSuffix("lower thirds"), place = isLower ? "lower third" : said
        if let spot = ParamSpec.namedSpot(place), named(said) == nil, !isLower || !(all ?? []).isEmpty && (all ?? []).allSatisfy({ $0.kind == .text }) {
            let isMiddle = spot == Vec2(50, 50), some = (all ?? []).filter(\.kind.isVisual)
            if unseen == nil, isMiddle, !some.isEmpty, some.allSatisfy({ $0.prop("position").keys.isEmpty && $0.prop("position").value.point == .zero }) { return ("“\(words)” is no style, and \(Finder.some(some, 4)) \(some.count == 1 ? "is" : "are") in the middle already.", false) }
            // (What fills the frame has no other place in it.)
            let fills = !isMiddle && some.contains { ![.text, .shape].contains($0.kind) && $0.prop("scale").value.point.x >= 100 }
            return (unseen ?? "“\(words)” is no style. The place in the frame\(fills ? ", for a smaller picture" : ""): \(Show.call("set", ["clip": clip, "set": .object((fills ? ["scale": 40] : [:]).merging(["position": .string(place)]) { $1 })])).", false)
        }
        // “Contrast” can be more of it or less.
        if !w.contains(where: isMuch), let t = tuned.first(where: { $0.isBare && $0.names.contains(rest.joined(separator: " ")) }) {
            if let unseen { return (unseen, false) }
            func style(_ s: String) -> String { Show.call("style", ["clip": clip, "style": .string(s)]) }
            return ("“\(words)” doesn't say how much: \(t.up.flatMap { up in t.down.map { "\(style(up)) or \(style($0))" } } ?? style("\(t.names[0]) \(t.id.hasPrefix("levels") ? "1.2" : "90")")).", false)
        }
        if ["color", "colors", "colour", "colours"].contains(said) { return (unseen ?? "“\(words)” doesn't say how much: \(Show.call("style", ["clip": clip, "style": "more saturation"])) or \(Show.call("style", ["clip": clip, "style": "less saturation"])).", false) }
        if said.range(of: "^(colou?r ?)?(grade[sd]?|grading)$", options: .regularExpression) != nil { return (unseen ?? "“\(words)” doesn't say which: \(Show.call("style", ["clip": clip, "style": "film look"])) or \(Show.call("style", ["clip": clip, "style": "warmer, more contrast"])).", false) }
        // “Crop the top”, “crop to square”
        let isCrop = w.contains { $0.hasPrefix("crop") }, sharp = isCrop && goes ? ["left", "right", "top", "bottom"].map { "crop\($0.capitalized)" }.filter { n in (all ?? []).contains { ClipProps.spec(n, $0.kind) != nil && $0.prop(n) != Prop(.number(0)) } } : []
        if isCrop, goes { return sharp.isEmpty ? ("crop", true) : ("“\(words)” is no style. To take the crop off: \(Show.call("set", ["clip": clip, "set": .object(sharp.reduce(into: [:]) { $0[$1] = 0 })])).", false) }
        let crop = isCrop ? words.range(of: #"\d+(\.\d+)? ?[:x/] ?\d+(\.\d+)?"#, options: .regularExpression).map { words[$0].replacingOccurrences(of: "[x/]", with: ":", options: .regularExpression).filter { $0 != " " } } ?? w.lazy.compactMap { ["vertical": "9:16", "portrait": "9:16", "square": "1:1", "landscape": "16:9"][$0] }.first : nil
        if isCrop, crop == nil {
            let some = all?.filter { ClipProps.spec("cropTop", $0.kind) != nil }, on = some.map { $0.count == all?.count ? clip : .string($0.map(\.id).joined(separator: ", ")) } ?? clip
            if let all, some?.isEmpty ?? false { return (unseen ?? "“\(words)” is no style, and \(Finder.some(all, 4)) can't be cropped.", false) }
            let sides = ["left", "right", "top", "bottom"].filter { s in w.contains(s) || w.contains { $0.hasPrefix("side") } && ["left", "right"].contains(s) }, v = w.lazy.compactMap(Double.init).first { $0 > 0 && $0 < 50 } ?? 10
            return (unseen ?? "“\(words)” is no style. To cut \(sides.isEmpty ? "the edges" : "that") off, in percent: \(Show.call("set", ["clip": on, "set": .object((sides.isEmpty ? ["left", "right", "top", "bottom"] : sides).reduce(into: [:]) { $0["crop\($1.capitalized)"] = .number(v) })])).", false)
        }
        let form = crop ?? (words.contains(":") ? words : rest.count == 1 ? ["vertical": "9:16", "square": "1:1"][rest[0]] : rest.count == 2 && rest[1] == "format" ? ["vertical": "9:16", "portrait": "9:16", "square": "1:1", "landscape": "16:9"][rest[0]] : nil)
        if !goes, let form, let p = bars(form) {
            let bars = unseen == nil ? " Bars that leave this shape of the picture: \(Show.call("add_effect", .object(p.ops[0].filter { $0.key != "op" }.merging(["clip": clip]) { a, _ in a })))." : ""
            return ("“\(words)” is no style.\(bars) The shape of the whole project: \(Show.call("update_project", ["format": .string(form)])).", false)
        }
        if w.last == "fps", let n = w.dropLast().last.flatMap({ Double($0) }) { return ("“\(words)” is no style\(f?.comp.fps == n ? ", and the project has that already" : ". The pictures per second of the project: \(Show.call("update_project", ["fps": .number(n)]))").", false) }
        if !goes, w.contains("background"), rest.count == 2, let c = rest.first(where: Words.colors.contains) {
            return ("“\(words)” is no style\(f.map { $0.comp.background == RGBA(c) } ?? false ? ", and the color behind all clips is \(c) already" : ". The color behind all clips: \(Show.call("update_project", ["background": .string(c)]))").", false)
        }
        /// The effects among these that are there, by their ids.
        func remove(_ what: String, _ name: String, _ isOne: (EffectDef) -> Bool) -> (text: String, none: Bool) {
            guard let f, let all else { return ("", false) }
            let there = all.map { k in (clip: k, ids: k.effects.filter { EffectRegistry.shared[$0.type].map(isOne) ?? false }.map(\.id)) }.filter { !$0.ids.isEmpty }, ids = there.flatMap(\.ids), shut = there.map(\.clip).filter(f.comp.isLocked)
            if ids.isEmpty { return (name, true) }
            let way = Show.call("remove_effect", ["clip": .string(there.map(\.clip.id).joined(separator: ", ")), "effect": ids.count == 1 ? .string(ids[0]) : .list(ids)])
            return ("“\(words)” is no style. \(what): \(shut.count == there.count ? "\(f.unlock(shut)), then " : "")\(way).", false)
        }
        // “No sound effects”, “no reverb”
        if goes, !offs[0].names.isDisjoint(with: w), w.contains(where: ["effect", "effects", "filter", "filters"].contains), rest.allSatisfy(offs[0].names.contains) { return remove("To take the sound effects off", "sound effects") { $0.kind == .audio } }
        if goes, !rest.isEmpty, named(rest.joined()) == nil, let d = Words.known(rest.joined(separator: " "), [.audio]) { return remove("To take \(d.name) off", d.name) { $0.id == d.id } }
        if let o = offs.first(where: { o in w.contains { o.names.contains($0) } && (goes || w.contains { o.also.contains($0) }) && rest.allSatisfy { o.names.contains($0) || o.also.contains($0) } }) {
            guard let f, let all else { return ("“\(words)” is no style. \(o.what): \(Show.call(o.op, .object(o.more.merging(["clip": clip]) { a, _ in a }))).", false) }
            let some = Titles.whole(all, f.comp).filter { o.has($0, f) }, shut = some.filter(f.comp.isLocked), colors = beside.contains { [.look, .grade].contains($0.kind) }, moves = o.kind == .motion && beside.contains { $0.kind == .motion }
            // (What was there is taken off by “replace” already.)
            if o.kind == .look || o.kind == .effect, !beside.isEmpty, call?["replace"]?.bool == true { return ("", true) }
            // What comes at the same time isn't what was to go. (And a look comes in place of the one that is there.)
            if o.kind == .look, colors, some.isEmpty || beside.contains(where: { $0.kind == .look }) { return ("", true) }
            if o.kind == .effect, !beside.isEmpty { return remove("To take off what was there", "other effects") { d in d.kind != .generator && !(colors && d.id == ChimeraFX.effect) && !beside.contains { $0.defs.contains { $0.id == d.id } } } }
            if some.isEmpty { return ((moves ? "other " : "") + o.none, true) }
            if moves { return ("The \(o.none) that was there stayed.", false) }
            let way = Show.call(o.op, .object(o.more.merging(["clip": call.map(Effects.isAll) ?? true ? "all" : some.count == all.count ? clip : .string(some.map(\.id).joined(separator: ", "))]) { a, _ in a }))
            return ("“\(words)” is no style. \(o.what): \(shut.count == some.count ? "\(f.unlock(shut)), then " : "")\(way).", false)
        }
        // (“Original sound” is no reason for sound waves.)
        if !goes, w.contains(where: ["sound", "sounds", "audio", "voice", "voices"].contains), rest.allSatisfy({ offs[0].names.contains($0) || ["original", "clean", "better", "loud", "quiet", "natural"].contains($0) }) { return ("“\(words)” is no style. Sound effects: \(Show.call("list_effects", ["kind": "sounds"])).", false) }
        // “A fancy font”
        let hand = w.contains { ["handwritten", "handwriting", "cursive", "script"].contains($0) }, even = w.contains { $0.hasPrefix("monospace") }, inUse = (all ?? []).filter { $0.kind == .text }
        if !goes, !inUse.isEmpty, hand || even || w.contains(where: ["font", "fonts", "typeface"].contains), let font = (hand ? ["Bradley Hand", "Snell Roundhand"] : even ? ["Menlo", "Courier New"] : ["Futura", "Georgia", "Archivo"]).first(where: { n in Read.hasFont(n) && !inUse.contains { $0.prop("font").value.text == n } }) {
            return ("“\(words)” is no style. For another font: \(Show.call("set", ["clip": .string(inUse.map(\.id).joined(separator: ", ")), "set": ["font": .string(font)]])).", false)
        }
        if !goes, said.contains("letter spac") || said.contains("letterspac"), let k = inUse.first {
            return ("“\(words)” is no style. The space between the letters: \(Show.call("set", ["clip": .string(inUse.map(\.id).joined(separator: ", ")), "set": ["tracking": .number(k.prop("tracking").value.number + (w.contains(where: below.contains) ? -5 : 10))]])).", false)
        }
        // “Bold text” is no effect that makes letters of the picture.
        let texts: Set<String> = ["text", "texts", "title", "titles", "lettering", "letters", "headline", "words"], written = all?.contains { $0.kind == .text } ?? false
        if goes, !rest.isEmpty, rest.allSatisfy({ texts.contains($0) || ["caption", "captions", "subtitle", "subtitles"].contains($0) }) { return ("A style adds no texts\(written ? ", and those that are there stay" : "").", false) }
        if !goes, isLower || w.contains(where: texts.contains) && rest.allSatisfy({ texts.contains($0) || Words.colors.contains($0) || ["bold", "large", "small", "simple", "animated", "screen"].contains($0) }) {
            let look = letters(words).parts.reduce(into: [String: JSON]()) { $0.merge($1.ops[0]["set"]?.object ?? [:]) { $1 } }
            return ("“\(words)” is no style. \(written && !isLower ? look.isEmpty ? "How a text looks is changed by set, with “font”, “size”, “color” and “weight”" : "For the letters: \(Show.call("set", ["clip": .string((all ?? []).filter { $0.kind == .text }.map(\.id).joined(separator: ", ")), "set": .object(look)]))" : "Words on the picture are clips of their own: \(Show.call("add_title", ["title": isLower ? Words.title(place).map { .string($0.name) } ?? .null : .null, "texts": ["<your words>"], "at": 0, "duration": 3]))").", false)
        }
        // “Freeze the last frame”
        let still = w.contains(where: ["freeze", "freezes", "frozen"].contains) && rest.allSatisfy { ["freeze", "freezes", "frozen", "frame", "frames", "still", "moment", "last", "first", "end", "start", "beginning"].contains($0) } ? Op.find("freeze_frame") : nil
        if let op = still ?? Op.find(said), ["freeze_frame", "speed_ramp"].contains(op.name) {
            let film = (all ?? []).filter { k in (still == nil ? k.kind.hasSourceTime : [.video, .comp].contains(k.kind)) && !(f?.comp.isLocked(k) ?? false) }, last = still != nil && w.contains { ["last", "end"].contains($0) }
            var given: [String: JSON] = [:]
            if let k = last ? film.max(by: { $0.end < $1.end }) : film.min(by: { $0.start < $1.start }) {
                given["clip"] = .string(k.id)
                if last { given["at"] = .number(k.end) } else if still != nil, w.contains(where: { ["first", "start", "beginning"].contains($0) }) { given["at"] = .number(k.start) }
            }
            let ready = (try? Missing.example(op, given, f)).flatMap { try? JSON.parse($0) }?.object
            return ("“\(words)” is a command of its own: \(ready.map { o in Show.call(op.name, .object(o.filter { $0.key != "op" })) } ?? op.name).", false)
        }
        return goes || isStyle ? nil : (belongs(said, clip, all) ?? belongs(bare, clip, all)).map { ($0, false) }
    }

    private static func isSound(_ all: [Clip]) -> Bool { !all.isEmpty && all.allSatisfy { $0.kind == .audio } }
    private static func seen(_ words: String, _ all: [Clip]) -> String { "“\(words)” is for pictures, and \(Finder.some(all, 4)) \(all.count == 1 ? "is" : "are") sound." }

    /// Something of the library that is no style: a sound effect, the design of a title, a transition, a background.
    private static func belongs(_ words: String, _ clip: JSON, _ all: [Clip]?) -> String? {
        let place = Words.place(words, except: "style")
        if place.map({ $0.what == "a sound effect" && $0.sure }) ?? (Words.preset(words, [.audio]) != nil && Words.preset(words, [.filter]) == nil) || isSound(all ?? []), let s = Words.sound(words) {
            let some = all?.filter(\.kind.hasAudio)
            if let some, some.isEmpty { return "“\(words)” is a sound effect, and \(Finder.some(all ?? [], 4)) can't be heard." }
            var o: [String: JSON] = ["clip": some.map { $0.count < all?.count ?? 0 && clip != "all" ? .string($0.map(\.id).joined(separator: ", ")) : clip } ?? clip, "effect": .string(s.def.name)]
            // (“Bass” is an equalizer that is set for that.)
            if let p = s.preset { o["preset"] = .string(p.name) }
            return "“\(words)” is a sound effect: \(Show.call("add_effect", .object(o)))."
        }
        guard let p = place, p.sure else { return nil }
        let name = JSON.string(p.name)
        switch p.command {
        case "add_title": return "“\(words)” is a title: \(Show.call("add_title", ["title": name, "texts": ["<your words>"]]))."
        // (Texts have no cuts between them, so it is for one of them.)
        case "add_transition": return "“\(words)” is a transition for a cut: \(Show.call("add_transition", ["clip": all.flatMap { l in l.contains { $0.lane == 0 } ? nil : l.first.map { .string($0.id) } } ?? clip, "transition": name]))."
        case "add_generator":
            let own = "a picture of its own: \(Show.call("add_generator", ["generator": name]))."
            guard all?.contains(where: \.kind.isVisual) ?? true, let q = nearest(words), let o = q.ops.first, let op = o["op"]?.text, op != "add_generator" else { return "“\(words)” is \(own)" }
            return "“\(words)” can be the \(q.kind == .stack ? "effects" : q.kind == .motion ? "movement" : q.kind.rawValue) \(q.name): \(Show.call(op, .object(o.filter { $0.key != "op" }.merging(["clip": clip]) { a, _ in a }))). Or \(own)"
        default: return nil
        }
    }

    /// What comes nearest to words that are no name, by what the library says about its things. nil when that would be a guess.
    private static func nearest(_ words: String) -> Part? {
        // (“Spice it up” and “close in” have nothing to do with an LCD close-up.)
        let core = words.split(separator: " ").filter { !["up", "down", "close"].contains($0) }.joined(separator: " "), q = SearchWords(core), r = PresetRegistry.shared
        guard !q.isEmpty, !["only", "iso", "fps", "color", "colors", "colour", "colours", "font", "fonts"].contains(words) else { return nil }
        // “Make it red” is no effect that leaves only the red.
        if Words.colors.subtracting(["black", "white", "gray", "grey", "silver"]).contains(words), let d = EffectRegistry.shared["hueSaturation"] { return effect(d, tint(d, words, [:]) ?? [:]) }
        var hits: [(part: Part, score: Int)] = []
        // (One that changes nothing before something is set is no style.)
        if let h = EffectRegistry.shared.ranked(core, kinds: [.filter]).first(where: { !Effects.idle.contains($0.def.id) }) { hits.append((effect(h.def, h.def.presets.first { Easing.key($0.name) == Easing.key(words) }.map { ["preset": .string($0.name)] } ?? [:]), h.score)) }
        if let h = SearchText.ranked(r.stacks.map { ($0, SearchText($0)) }, q).first { hits.append((stack(h.item), h.fit.score)) }
        if let h = SearchText.ranked(LookStore.shared.all.map { ($0, SearchText($0.name, id: $0.id, groups: [$0.category])) }, q).first { hits.append((look(h.item), h.fit.score)) }
        // (“Upside down” is no pan down, and northern lights are no bokeh lights: these have to have all of the words.)
        if let h = SearchText.ranked(EffectRegistry.shared.all.filter(\.isOverlay).map { ($0, SearchText($0)) }, q).first, h.fit.found == q.count { hits.append((overlay(h.item, h.item.preset(for: q)), h.fit.score)) }
        if let h = SearchText.ranked(r.motions.filter { [.camera, .loop].contains($0.group) }.map { ($0, SearchText($0)) }, q).first, h.fit.found == q.count { hits.append((motion(h.item), h.fit.score)) }
        // At least one of the words is a name or a tag; a word somewhere in a description is not enough.
        return hits.filter { $0.score >= 8 }.max { $0.score < $1.score }?.part
    }

    /// What the looks that are only words for colors do to another one.
    private static let tones = ["Honey Hour": "temperature 35", "Glacier": "temperature -35", "North Light": "temperature -25", "Carnival": "saturation 40", "After the Rain": "saturation -40", "Faded Denim": "fade 30"]

    // MARK: Values

    /// What can be set to a number, by the names people have for it: a value of the look, a setting of an effect, a property of the clip. And what the table calls more and less of it.
    private static let tuned: [(names: [String], id: String, up: String?, down: String?, isBare: Bool)] = [
        (["brightness", "exposure", "lightness", "luminance"], "exposure", "brighter", "darker", true), (["contrast"], "contrast", "more contrast", "less contrast", true),
        (["saturation"], "saturation", "more saturation", "less saturation", true), (["vibrance"], "vibrance", "more vibrance", "less vibrance", true),
        (["warmth", "color temperature", "colour temperature", "temperature"], "temperature", "warmer", "cooler", true),
        (["hue shift", "hue rotation", "hue"], "hueSaturation.hue", nil, nil, true), (["gamma correction", "gamma"], "levels.middle", nil, nil, true),
        (["highlights"], "highlights", "brighter highlights", "darker highlights", false), (["shadows"], "shadows", nil, nil, false), (["midtones"], "midtones", nil, nil, false), (["whites"], "whites", nil, nil, false), (["blacks"], "blacks", nil, nil, false), (["tint"], "tint", nil, nil, false),
        (["opacity"], "set.opacity", nil, nil, false), (["volume"], "set.volume", nil, nil, false), (["scale"], "set.scale", nil, nil, false), (["rotation", "rotated", "rotate"], "set.rotation", nil, nil, false), (["speed"], "set.speed", nil, nil, false)]

    /// The first of these with a number: “contrast 20”, “brightness: +20%”, “20% saturation”.
    private static func value(in text: String, exact: Bool) -> (range: Range<String.Index>, name: String, number: Double, part: Part)? {
        let names = tuned.filter { !exact || $0.up != nil && $0.id != "temperature" }.flatMap(\.names).joined(separator: "|"), n = #"([+\-−]? ?\d+(?:\.\d+)?) ?(percent|stops?|degrees?|deg|°|x)?(?![a-z0-9])"#
        for (way, at) in [(#"\b("# + names + #")(?: (?:to|at|of|is|by))?(?: ?[:=])? ?"# + n, (1, 2, 3)), (#"(?<![a-z0-9.])"# + n + " (" + names + #")\b"#, (3, 1, 2))] {
            guard let x = try? NSRegularExpression(pattern: way) else { continue }
            for m in x.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                func group(_ i: Int) -> String { Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
                let name = group(at.0), number = group(at.1).replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: " ", with: "")
                guard let r = Range(m.range, in: text), let t = tuned.first(where: { $0.names.contains(name) }), let v = Double(number) else { continue }
                let signs = CharacterSet(charactersIn: ",;\n"), before = text[..<r.lowerBound].components(separatedBy: signs).last ?? "", after = text[r.upperBound...].components(separatedBy: signs).first ?? ""
                // “More contrast by 20%” is a change of it.
                if above.union(below).contains(Op.words(before).last ?? "") { continue }
                // “VHS at 50% opacity” is about the VHS, and a tint of 40% is one of some color.
                if t.id == "tint", !number.hasPrefix("+"), !number.hasPrefix("-"), text.range(of: #"\bvalue\d"#, options: .regularExpression) == nil { continue }
                if t.id.hasPrefix("set.") || t.id == "tint", !Op.words(before + " " + after).allSatisfy({ filler.contains($0) || ["set", "play"].contains($0) }) { continue }
                if let p = tune(t.id, name, number, group(at.2), String(text[r]).replacingOccurrences(of: " percent", with: "%")) { return (r, name, v, p) }
            }
        }
        return nil
    }

    private static func tune(_ id: String, _ name: String, _ number: String, _ unit: String, _ said: String) -> Part? {
        let to = id.split(separator: ".").map(String.init), sign = unit == "percent" ? "%" : ""
        guard let v = Double(number) else { return nil }
        if to.count == 1 {
            // (apply_look knows what people mean by 150% and by one stop.)
            var note: String?
            let k = ["brightness", "warmth"].contains(name) ? name : id
            guard let x = (try? Effects.described([k: .string(number + (sign.isEmpty && !unit.isEmpty ? " " + unit : sign))], { note = $0 }))?[k].flatMap({ Read.number($0)?.value }) else { return nil }
            let isChange = sign == "%" && "+-".contains(number.prefix(1))
            var p = Part(words: said, kind: .grade, name: isChange ? "\(abs(x).short) \(x > 0 ? "more" : "less") \(id)" : "\(id) \(x > 0 ? "+" : "")\(x.short)", ops: [["op": "apply_look", id: .number(x)]])
            (p.isValue, p.isChange, p.note) = (!isChange, isChange, note)
            return p
        }
        if to[0] == "set" {
            let isTurn = to[1] == "rotation"
            // (“Volume +20%” would be a change of what each clip has.)
            if !isTurn, number.hasPrefix("+") || number.hasPrefix("-") { return nil }
            if to[1] != "speed" {
                var note: String?
                guard let s = ClipProps.spec(to[1], .video), let x = try? Read.value(.string(number + sign), s, old: s.def, Read.Scene(frame: .zero), note: { note = $0 }) else { return nil }
                let end = "\((s.kind == .point ? x.point.x : x.number).short)\(isTurn ? "°" : "%")"
                var p = Part(words: said, kind: .turn, name: "\(to[1]) \(end)", ops: [["op": "set", "set": .object([to[1]: .string(end)])]])
                p.note = note
                return p
            }
            guard v > 0, var p = part("turn half the speed and twice as long") else { return nil }
            p.words = said
            p.play(!sign.isEmpty || v > 10 ? v / 100 : v)
            return p
        }
        guard let d = EffectRegistry.shared[to[0]], let s = d.param(to[1]) else { return nil }
        var p = effect(d)
        p.set(s, v)
        p.words = said
        return p
    }

    /// Not how something looks, but its shape, how many pictures it has in a second and how it was filmed: “2.39:1”, “24 fps”, “ISO 800”, “f/1.8”.
    private static let shapes = #"(?:\b(?:aspect )?ratio(?: of)?:? ?)?(?<![\d.:/])((?:16|18|21) ?[:x/] ?9|9 ?[:x/] ?16|4 ?[:x/] ?[35]|[23] ?: ?[1-4]|5 ?: ?4|1 ?: ?1|[12]\.\d{1,2} ?: ?1|2\.39|2\.35|2\.40|2\.76|1\.85)(?![\d.:/]| ?percent)(?: aspect)?(?: ratio)?"#
    private static let rates = #"(?<![\d.])(\d+(?:\.\d+)?) ?(?:fps|frames (?:per|a) second)\b"#, camera = #"\b(iso ?\d+|f ?/ ?\d+(?:\.\d+)?)\b|(?<![\d.])(1 ?/ ?\d{2,})(?!\d)"#

    /// Cuts of the film and of the frame: “fast cuts”, “cut to the beat”, “crop to 9:16”. (A glitch cut is a transition, and a paper cut an effect.)
    private static let cuts = #"\b((?:(?:no|not|without|fast|quick|rapid|jump|hard|smooth|sharp|match|more|many|some|any|paced)[ -])*(?:cuts|cutting|edits|editing)\b(?: (?:to|on|with|in) (?:the )?(?:beats?|music|rhythm|song)\b)?|cut (?:it|this|to|on|with|in|the)\b(?: (?:the|it|this|in|into|half|two|pieces|beats?|music|rhythm|song|end|start|beginning|off)\b)*|(?:(?:no|not|without) )?crop(?:ped|ping|s)?\b(?: (?:and (?=(?:the )?(?:left|right|top|bottom|sides?)\b))?(?:it|this|the|to|a|an|in|into|from|at|by|off?|on|as|both|all|top|bottom|left|right|sides?|edges?|square|vertical|portrait|landscape|format|video|clip|picture|\d+(?:\.\d+)?(?: ?[:x/] ?\d+(?:\.\d+)?)?|percent)\b)*)"#

    /// The bars that leave this shape of a picture.
    private static func bars(_ shape: String) -> Part? {
        guard let d = EffectRegistry.shared["cinemaBars"], let s = d.param("ratio"), case let n = shape.split(separator: ":").compactMap({ Double($0) }), let a = n.first else { return nil }
        let isReady = (try? Read.value(.string(shape), s, old: s.def, Read.Scene(frame: .zero), note: { _ in })) != nil
        return effect(d, isReady ? ["ratio": .string(shape)] : ["ratio": "custom", "custom": .number((a / (n.count > 1 ? n[1] : 1) * 100).rounded() / 100)])
    }

    /// “10”, “10 px” and “10px” behind an effect whose main setting has that unit, and where that ends: “blur 10”, “pixelate 20 px”, “blur with 10 px radius”.
    private static func size(_ w: [String], _ from: Int, _ s: ParamSpec, of d: EffectDef) -> (Double, end: Int)? {
        var j = from
        while j < w.count, ["at", "to", "by", "of", "with", "strength", "radius", "size", "amount"].contains(w[j]) { j += 1 }
        guard let n = measure(w, j, ["", "px", "°", "x", "s", "hz"]), n.unit != "%" else { return nil }
        // (“20 px feather” is about that.)
        if let (o, end) = about(n, w, d, any: true) { return o.id == s.id ? (n.value, end) : nil }
        return (n.value, n.end < w.count && ["strength", "radius", "size", "amount", "width", "thickness"].contains(w[n.end]) ? n.end + 1 : n.end)
    }

    /// A number with its unit: “80”, “80 percent”, “20 px”, “20px”.
    private static func measure(_ w: [String], _ i: Int, _ units: Set<String> = ["", "px", "°"]) -> (value: Double, unit: String, end: Int)? {
        guard i < w.count, let n = Read.number(.string(w[i])), units.contains(n.unit) else { return nil }
        let next = n.unit.isEmpty && i + 1 < w.count ? ["percent": "%", "px": "px", "pt": "px", "pixel": "px", "pixels": "px", "deg": "°", "degree": "°", "degrees": "°"][w[i + 1]] : nil
        return (n.value, next ?? n.unit, next == nil ? i + 1 : i + 2)
    }

    /// The setting that a number stands in front of: “20 px radius”. (In “50 noise 80” the 80 is the one for the noise.)
    private static func about(_ n: (value: Double, unit: String, end: Int), _ w: [String], _ d: EffectDef, any: Bool) -> (ParamSpec, end: Int)? {
        named(w, n.end, d, any: any).flatMap { s in measure(w, s.end).map { named(w, $0.end, d, any: any) != nil } ?? true ? s : nil }
    }

    /// Whether a number in front of a setting is in what that is measured in. (“3 lines” are three of them, and no 3%.)
    private static func fits(_ n: (value: Double, unit: String, end: Int), _ s: ParamSpec) -> Bool {
        n.unit.isEmpty ? s.unit != .percent || n.value == 0 || n.value >= 5 : n.unit == s.unit.rawValue
    }

    /// The setting that these words name, and where they end.
    private static func named(_ w: [String], _ i: Int, _ d: EffectDef, any: Bool) -> (ParamSpec, end: Int)? {
        (i + 1 < w.count ? setting(w[i] + w[i + 1], d, any: any).map { ($0, i + 2) } : nil) ?? (i < w.count ? setting(w[i], d, any: any).map { ($0, i + 1) } : nil)
    }

    /// “2 seconds”, “1.5 s” and “2s” among these words.
    private static func seconds(_ w: [String], _ r: [Int]) -> (Double, at: Range<Int>)? {
        let names: Set<String> = ["s", "sec", "secs", "second", "seconds"]
        for i in r {
            guard let n = Read.number(.string(w[i])), n.value > 0 else { continue }
            if names.contains(n.unit) { return (n.value, i..<i + 1) }
            if n.unit.isEmpty, i + 1 < w.count, names.contains(w[i + 1]) { return (n.value, i..<i + 2) }
        }
        return nil
    }

    // MARK: Letters

    private static let letterWords: Set<String> = ["text", "texts", "letter", "letters", "lettering", "title", "titles", "subtitle", "subtitles", "caption", "captions", "word", "words", "headline", "heading", "font", "fonts", "typeface", "type"]
    /// Beside what is said about letters these say nothing of their own.
    private static let linking: Set<String> = ["a", "an", "the", "it", "its", "this", "make", "makes", "set", "turn", "give", "have", "use", "be", "is", "are", "should", "to", "in", "of", "as", "at", "color", "colour", "colored", "coloured", "size", "sized", "weight", "style", "styled", "family", "transform", "align", "aligned", "alignment", "all", "very", "really",
        "and", "with", "but", "plus", "tint", "tinted", "position", "positioned", "placed", "corner", "screen", "frame"]
    /// They say what letters are like, but nothing that can be set.
    private static let vague: Set<String> = ["clean", "minimal", "minimalist", "modern", "simple", "elegant", "sans", "serif", "stylish", "professional", "basic", "plain", "readable", "legible", "pretty", "beautiful"]
    private static let faces: [String: (name: String, value: JSON)] = ["bold": ("weight", "bold"), "semibold": ("weight", "semibold"), "extrabold": ("weight", "extrabold"), "thin": ("weight", "thin"), "italic": ("italic", true), "italics": ("italic", true), "centered": ("align", "center"), "centred": ("align", "center"),
        "uppercase": ("case", "upper"), "allcaps": ("case", "upper"), "caps": ("case", "upper"), "capitals": ("case", "upper"), "capitalletters": ("case", "upper"), "lowercase": ("case", "lower"), "bigger": ("size", "bigger"), "larger": ("size", "bigger"), "smaller": ("size", "smaller")]

    /// A color at the beginning of these words: “hot pink”, and “light blue” or “dark red”, which have no name of their own.
    private static func color(_ w: ArraySlice<String>) -> (color: RGBA, count: Int)? {
        func one(_ s: String?) -> RGBA? { s.flatMap { ["and", "text", "transparent", "clear", "none"].contains($0) || !Settings.isColor(.string($0)) ? nil : Read.color(.string($0)) } }
        guard let first = w.first else { return nil }
        guard w.count > 1, let next = w.dropFirst().first else { return one(first).map { ($0, 1) } }
        if let c = one(first + next) { return (c, 2) }
        if let c = one(next) {
            func mixed(_ to: RGBA, _ k: Double) -> RGBA { RGBA(c.r + (to.r - c.r) * k, c.g + (to.g - c.g) * k, c.b + (to.b - c.b) * k) }
            if ["light", "pale", "pastel", "soft"].contains(first) { return (mixed(RGBA(1, 1, 1), 0.5), 2) }
            if ["dark", "deep"].contains(first) { return (mixed(RGBA(0, 0, 0), 0.45), 2) }
            if ["warm", "cool", "cold"].contains(first) { return (mixed(first == "warm" ? RGBA(1, 0.7, 0.35) : RGBA(0.5, 0.75, 1), 0.25), 2) }
            if ["bright", "vivid"].contains(first) { return (c, 2) }
        }
        return one(first).map { ($0, 1) }
    }

    static func isAboutLetters(_ words: String) -> Bool { !letters(words).parts.isEmpty }

    /// “Wide letter spacing” gives no number, and to a picture “pop” and “handwriting” are something else than to letters.
    private static let ownWords: [(way: String, with: String)] = [
        (#"(?:wide|loose|airy)(?:ly)?[- ]+(?:letter[- ]?)?(?:spac(?:ing|ed)|tracking)(?: letters)?|(?:letter[- ]?spac(?:ing|ed)|tracking)[: ]+(?:is |to )?(?:wide|loose|airy)|(?:letters? )?spaced[- ]out"#, "letter spacing 20"),
        (#"(?:tight|narrow)(?:ly)?[- ]+(?:letter[- ]?)?(?:spac(?:ing|ed)|tracking)(?: letters)?|(?:letter[- ]?spac(?:ing|ed)|tracking)[: ]+(?:is |to )?(?:tight|narrow)"#, "letter spacing -4"),
        (#"tracking(?=[ :=]*-?\d)"#, "letter spacing"), (#"typewriter (?:font|typeface|letters)"#, "monospace"), ("handwriting", "handwritten"), (#"(?<!color |colors |colour |colours )pop(?! ?(?:in|out|up|art|of|colou?rs?)\b)"#, "pop in")]
    private static func toLetters(_ s: String) -> String { ownWords.reduce(s) { $0.replacingOccurrences(of: "(?i)\\b(?:\($1.way))\\b", with: $1.with, options: .regularExpression) } }

    /// What is said about the letters of a text: “bold red”, “font: Helvetica, size 72”, “white text on a black box”. On other clips these words are about something else.
    /// Gives the rest of what was said as well, a word for a size that says no number, and words that can't be set. (A shape has only a color.)
    private static func letters(_ given: String, isShape: Bool = false) -> (parts: [Part], rest: String, big: String?, spare: [String]) {
        var parts: [Part] = [], rest: [String] = [], big: String?, spare: [String] = []
        let all = Words.colors.sorted().joined(separator: "|"), units: Set<String> = ["px", "pt", "pixels", "points"], places: Set<String> = ["top", "bottom", "left", "right", "center", "centre", "middle", "upper", "lower"], boxes: Set<String> = ["background", "box", "backdrop"]
        func put(_ words: String, _ name: String, _ set: String, _ v: JSON) { let set = isShape && set == "color" ? "fill" : set; parts.removeAll { $0.ops[0]["set"]?[set] != nil }; parts.append(Part(words: words, kind: .turn, name: name, ops: [["op": "set", "set": .object([set: v])]])) }
        let pair = "(?i)\\b(\(all)) ?(?:and|&|to|into|/|-) ?(\(all))\\b"
        // “White on black”
        let given = toLetters(given).replacingOccurrences(of: #"(?<!\w)-(?=\d)"#, with: "−", options: .regularExpression).replacingOccurrences(of: #"(?i)[:=] ?(true|yes)\b"#, with: "", options: .regularExpression).replacingOccurrences(of: "(?i)\\b(\(all))( [a-z]+)? on (?:an? )?(\(all))\\b(?! (?:background|box|backdrop))", with: "$1$2, $3 background", options: .regularExpression)
        // (A black and white text is one without colors.)
        for piece in given.components(separatedBy: CharacterSet(charactersIn: ",;\n{}()")).flatMap({ s in s.range(of: pair, options: .regularExpression) != nil ? [s] : s.replacingOccurrences(of: #"(?i) (and|with|but|plus|on) "#, with: "\n$1 ", options: .regularExpression).components(separatedBy: "\n") }) {
            let w = piece.split { !$0.isLetter && !$0.isNumber && !"#.%−".contains($0) }.map(String.init), low = w.map { $0.lowercased() }
            var found: [(at: Range<Int>, name: String, set: String, value: JSON)] = [], odd: [Int] = [], airs: [Int] = [], i = 0, large: String?
            let aligns = low.contains { ["align", "aligned", "alignment"].contains($0) }, isBox = low.contains(where: boxes.contains)
            // “Arial”, “Helvetica Neue Bold”
            func isFont(_ r: Range<Int>) -> Bool { let s = low[r].joined(); return named(s) == nil && Read.hasFont(s) }
            var font: Range<Int>?
            for i in low.indices where font == nil { font = [4, 3, 2, 1].map { i..<i + $0 }.first { $0.upperBound <= low.count && isFont($0) } }
            while i < low.count {
                if let font, font.lowerBound == i { found.append((font, "font \(w[font].joined(separator: " "))", "font", .string(w[font].joined(separator: " ")))); i = font.upperBound; continue }
                let two = i + 1 < low.count ? low[i] + low[i + 1] : "", before = i > 0 ? low[i - 1] : "", next = i + 1 < low.count ? low[i + 1] : "", number = Read.number(.string(low[i]))
                if let n = [2, 1].first(where: { faces[$0 == 2 ? two : low[i]] != nil }), let k = faces[n == 2 ? two : low[i]] {
                    let isMore = k.value == "bold" && ["very", "extra"].contains(before)
                    found.append((i..<i + n, k.name == "size" ? "\(k.value == "bigger" ? "larger" : "smaller") letters" : k.name == "align" ? "align center" : isMore ? "extra bold" : w[i..<i + n].joined(separator: " ").lowercased(), k.name, isMore ? "extrabold" : k.value)); i += n
                } else if ["letterspacing", "lineheight", "linespacing"].contains(two), i + 2 < low.count, let n = Read.number(.string(low[i + 2].replacingOccurrences(of: "−", with: "-")))?.value {
                    let isLine = low[i] == "line", v = isLine && n < 4 ? n * 100 : n
                    found.append((i..<i + 3, isLine ? "line height \(v.short)%" : "tracking \(v.short)", isLine ? "leading" : "tracking", .number(v))); i += 3
                } else if places.contains(low[i]), aligns || !(before == "on" || next == "third") {
                    let end = aligns ? i + 1 : (i..<low.count).first { !places.contains(low[$0]) } ?? low.count, at = low[i..<end].joined(separator: " ")
                    found.append((i..<end, "\(aligns ? "align" : "position") \(at)", aligns ? "align" : "position", .string(at))); i = end
                } else if let (c, n) = color(low[i...]) {
                    let own = boxes.contains(before)
                    found.append((i..<i + n, "\(own ? "background" : "color") \(c.hex)", own ? "boxColor" : "color", .string(c.hex))); i += n
                } else if boxes.contains(low[i]), let c = found.last, c.at.upperBound == i, c.set == "color" {
                    found[found.count - 1] = (c.at.lowerBound..<i + 1, c.name.replacingOccurrences(of: "color", with: "background"), "boxColor", c.value); i += 1
                } else if let n = number, ["", "px", "pt"].contains(n.unit), n.value >= 4, before == "size" || !n.unit.isEmpty || units.contains(next) || low.count == 1 && n.value >= 12 && !parts.isEmpty {
                    let end = units.contains(next) ? i + 2 : i + 1
                    found.append((i..<end, "size \(n.value.short) px", "size", .number(n.value))); i = end
                } else if low[i] == "weight", let n = Double(next), n >= 100 { found.append((i..<i + 2, "weight \(next)", "weight", .number(n))); i += 2 }
                else if ["big", "large", "huge", "small", "tiny"].contains(low[i]) { large = low[i]; i += 1 }
                else if vague.contains(low[i]) || isBox && ["on", "semi", "transparent", "semitransparent", "solid", "rounded"].contains(low[i]) { airs.append(i); i += 1 }
                else { if !letterWords.contains(low[i]), !linking.contains(low[i]), !boxes.contains(low[i]) { odd.append(i) }; i += 1 }
            }
            // “Semi-transparent black box”
            if isBox, low.contains(where: { $0.hasSuffix("transparent") }), let j = found.firstIndex(where: { $0.set == "boxColor" }), let c = found[j].value.text { (found[j].name, found[j].value) = (found[j].name + " at 65%", .string(c + "A6")); airs.removeAll { ["semi", "transparent", "semitransparent"].contains(low[$0]) } }
            airs.removeAll { low[$0] == "on" }
            // “Blue to purple gradient”
            if found.count == 2, found.allSatisfy({ $0.set == "color" }), !low.contains("black") || !low.contains("white"), odd.allSatisfy({ ["and", "from", "into", "gradient", "fade", "fading"].contains(low[$0]) }) {
                put(piece.trimmingCharacters(in: .whitespaces).lowercased(), "a gradient from \(low[found[0].at].joined(separator: " ")) to \(low[found[1].at].joined(separator: " "))", "gradient", .array(found.map(\.value)))
                continue
            }
            // “Font: Comic Sans”, which isn't here by that name.
            if font == nil, let f = low.firstIndex(where: { ["font", "typeface"].contains($0) }), case let own = (odd + airs).sorted(), let a = own.first, a > f, own == Array(a..<a + own.count), own.count <= 3 {
                found.append((a..<a + own.count, "font \(w[a..<a + own.count].joined(separator: " "))", "font", .string(w[a..<a + own.count].joined(separator: " ")))); (odd, airs) = ([], [])
            }
            if low.contains(where: { not.contains($0) || nots.contains($0) }) {
                // “Not bold” is said of what it is to be instead.
                let back: [String: JSON] = ["weight": "regular", "italic": false, "case": "asTyped"]
                if found.count == 1, let v = back[found[0].set], odd.allSatisfy({ not.contains(low[$0]) || nots.contains(low[$0]) }) { put("not \(found[0].name)", "not \(found[0].name)", found[0].set, v); continue }
                (found, large, airs, odd) = ([], nil, [], [0])
            }
            if Set(found.map(\.set)).count < found.count || isShape && (large != nil || found.contains { $0.set != "color" }) { (found, large, airs, odd) = ([], nil, [], [0]) }
            if odd.isEmpty, !found.isEmpty || large != nil {
                for x in found { let said = low[x.at].joined(separator: " "); put(["size", "font", "tracking", "leading"].contains(x.set) && x.value != "bigger" && x.value != "smaller" || x.value == "extrabold" ? x.name : said, x.name, x.set, x.value) }
                big = large ?? big
                spare += airs.map { low[$0] }
            } else if let c = found.first(where: { $0.set == "color" }), case let own = c.at.upperBound..<low.count, let n = own.first(where: { letterWords.contains(low[$0]) }), n == own.lowerBound || named(low[own.lowerBound]) == nil {
                // “Glowing red text” is a red text that glows, but “red glow text” one with a red glow.
                put(low[c.at].joined(separator: " "), c.name, "color", c.value)
                for x in found where own.contains(x.at.lowerBound) && x.at.lowerBound < n { put(low[x.at].joined(separator: " "), x.name, x.set, x.value) }
                spare += airs.map { low[$0] }
                rest.append((Array(w[..<c.at.lowerBound]) + own.filter { $0 != n && odd.contains($0) }.map { w[$0] }).filter { !vague.contains($0.lowercased()) }.joined(separator: " "))
            } else { rest.append(piece) }
        }
        // (“Modern, white” is no glass, as it would be on a picture.)
        if !parts.isEmpty { rest.removeAll { s in let w = Op.words(s); if w.isEmpty || !w.allSatisfy(vague.contains) { return false }; spare += w; return true } }
        return (parts, rest.joined(separator: ", "), big, spare)
    }

    // MARK: Reading

    /// What was asked for, what was asked to be left out, and the words nothing was found for.
    /// `exact`: the text is a whole sentence with other things in it, so only names count, and unknown words are nobody's business.
    /// `spare`: words beside a style that was found which say something about it that can't be set.
    static func read(_ text: String, exact: Bool = false) -> (parts: [Part], without: [Part], unknown: [String], spare: [String]) {
        var parts: [Part] = [], without: [Part] = [], unknown: [String] = [], spare: [String] = []
        // (Said twice, it is as it was said more fully.)
        func add(_ p: Part) {
            guard let i = parts.firstIndex(where: { $0.name == p.name }) else { return parts.append(p) }
            let names = [parts[i].words] + parts[i].also + [p.words]
            if !p.said.isEmpty { parts[i] = p }
            parts[i].also = names.reduce(into: []) { l, n in if n != parts[i].words, !l.contains(n) { l.append(n) } }
        }
        var text = clean(text.lowercased()), values: [String: (name: String, number: Double, part: Part)] = [:]
        while let v = value(in: text, exact: exact) {
            let k = "value\(values.count)"
            values[k] = (v.name, v.number, v.part)
            text.replaceSubrange(v.range, with: " \(k) ")
        }
        /// Takes these out of the text.
        func found(_ way: String) -> [String] {
            guard !exact, let x = try? NSRegularExpression(pattern: way) else { return [] }
            let all = x.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in (1..<m.numberOfRanges).lazy.compactMap { Range(m.range(at: $0), in: text) }.first.map { String(text[$0]) } }
            text = x.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
            return all
        }
        // “Fast cuts” and “crop the top” take nothing out of the picture.
        unknown += found(cuts) + found(#"\b((?:(?:minimal|minimalist|simple|clean|modern|animated|elegant|professional|sleek) )*lower thirds?)\b"#) + found(#"\b((?:[a-z]+ )?letter[- ]?spac(?:ing|ed))\b"#)
        // “Remove all effects and make it warm” are two things.
        unknown += found(#"\b((?:no|without|remove|delete|clear|drop|strip|take off|get rid of)(?: all| any| of| the| its| other| old| existing)* (?:effects|filters)|(?:take|turn|switch)(?: all| of| the| its| other| old)* (?:effects|filters) (?:off|away|out))\b"#)
        // (The LCD Close-Up is an effect, and a CRT has a preset of that name.)
        if !text.contains("crt") { unknown += found(#"(?<!lcd )\b((?:(?:extreme|tight) )?close[- ]?ups?(?: (?:shot )?(?:of|on) (?:(?:the|a|his|her|my|their) )?[a-z]+)?)\b"#) }
        // “Cinematic color grading” is about the look that is named.
        unknown += found(#"\b((?:no|without|less|more|remove)(?: the| any)? (?:colou?r[- ]?)?(?:grade[sd]?|grading))\b"#)
        let grading = found(#"\b((?:colou?r[- ]?)?(?:grade[sd]?|grading))\b"#)
        let kelvin = found(#"\b(?:(?:colou?r )?temp(?:erature)?(?: of)? )?(\d{4,5} ?k(?:elvin)?)\b"#), forms = found(shapes).map { String($0.filter { $0 != " " }.map { "x/".contains($0) ? ":" : $0 }) }, rate = found(rates).map { "\($0) fps" }
        // (“At 0:05” is no 5% of anything.)
        spare += found(camera) + found(#"(?<![\d:])(\d{1,2}:\d{2})(?![\d:])"#)
        var phrases: [(text: String, isAside: Bool)] = [("", false)]
        for c in text { if ",;!?:()[]{}\"“”„\n/+|".contains(c) { phrases.append(("", "([{:".contains(c))) } else { phrases[phrases.count - 1].text.append(c) } }
        // “Subtle, cinematic”: what only says how much is about what comes next.
        for i in phrases.indices.dropLast() where !exact && phrases[..<i].allSatisfy({ $0.text.allSatisfy(\.isWhitespace) }) {
            let w = Op.words(phrases[i].text)
            if w.contains(where: { few.contains($0) || many.contains($0) }), w.allSatisfy({ (few.contains($0) || many.contains($0)) && named($0) == nil }) { phrases[i + 1].text = phrases[i].text + " " + phrases[i + 1].text; phrases[i].text = "" }
        }
        for (phrase, isAside) in phrases {
            let w = phrase.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "&" && $0 != "." }).map(String.init), and: Set = ["and", "with", "plus"]
            var i = 0, from = 0, rest: [Int] = [], found = false, used: Set<Int> = [], also: Dose?, went = without.count
            // “VHS (Clean Playback)”, “glow (Golden)”, but “glow, golden” are two things.
            if !exact, let d = parts.last?.def, let s = d.presets.first(where: { Easing.key($0.name) == Easing.key(w.joined()) }), isAside || w.count > 1 || named(w[0]) == nil && !isMuch(w[0]) && nearest(w[0]) == nil { parts[parts.count - 1].take(["preset": .string(s.name)], of: d); continue }
            // (“1 second crossfade”)
            var times: Set<Int> = []
            while !exact, let t = seconds(w, w.indices.filter { !times.contains($0) }) { times.formUnion(t.at) }
            /// What these words stand for.
            func means(_ r: Range<Int>) -> Part? {
                if let p = r.count == 1 ? values[w[r.lowerBound]]?.part : nil { return p }
                if let p = named(w[r].joined()) ?? (r.count == 2 ? overlay(w[r.lowerBound], w[r.lowerBound + 1]) : nil) { return p }
                // (One word only where it is all there is: a slide projector doesn't slide in.)
                return exact || r.count == 1 && w.indices.contains { !r.contains($0) && !filler.contains(w[$0]) && !isMuch(w[$0]) && !times.contains($0) } ? nil : drain(Array(w[r])) ?? movement(Array(w[r])) ?? cut(Array(w[r])) ?? styled(Array(w[r]))
            }
            /// A style begins here.
            func starts(_ j: Int) -> Bool { j < w.count && (1...min(6, w.count - j)).contains { means(j..<j + $0) != nil } }
            /// These words stand beside an “and”, and stand for something: “with snow and rain”, “snow and neon rain”.
            func isListed(_ r: Range<Int>) -> Bool {
                let before = r.lowerBound > 0 && and.contains(w[r.lowerBound - 1]), after = r.upperBound < w.count && and.contains(w[r.upperBound])
                return (before || after) && means(r) != nil
            }
            /// Says something of its own, and is no other style, by itself or with the word beside it.
            func isOther(_ j: Int) -> Bool {
                if used.contains(j) || filler.contains(w[j]) || Words.colors.contains(w[j]) { return false }
                return !(isListed(j..<j + 1) || j > 0 && isListed(j - 1..<j + 1) || j + 1 < w.count && isListed(j..<j + 2))
            }
            /// A setting of the effect before, with a number.
            func number(_ i: Int) -> (ParamSpec, Double, end: Int)? {
                guard let d = parts.last?.def else { return nil }
                // “VHS, 80% noise”, “glow, a 20 px radius”
                if i == 0 || and.contains(w[i - 1]) || w[i - 1] == "a", let n = measure(w, i), let (s, end) = about(n, w, d, any: true), fits(n, s) { return (s, n.value, end) }
                for n in [2, 1] where i + n < w.count {
                    guard let s = setting(w[i..<i + n].joined(), d, any: true) else { continue }
                    var j = i + n
                    while j < w.count, trouble.contains(w[j]) || ["at", "to", "of", "is", "by"].contains(w[j]) { j += 1 }
                    guard let x = measure(w, j), x.unit != "%" || s.unit == .percent else { continue }
                    return (s, x.value, x.unit == s.unit.rawValue ? x.end : j + 1)
                }
                return nil
            }
            /// “Duotone red and blue”: the colors of an effect that has several. Gives where they end.
            func paint(_ p: inout Part, _ from: Int) -> Int {
                guard !exact, let d = p.def, p.ops[0]["preset"] == nil, d.params.filter({ $0.kind == .color }).count > 1 else { return from }
                var j = from
                while let k = (j..<w.count).first(where: { !["and", "with", "in", "to", "&"].contains(w[$0]) }), Words.colors.contains(w[k]), let more = Style.tint(d, w[k], p.ops[0]["settings"]?.object ?? [:]) {
                    p.take(more, of: d)
                    used.formUnion(j...k)
                    j = k + 1
                }
                return j
            }
            // “Duotone, blue and pink”
            if var p = parts.last, w.allSatisfy({ Words.colors.contains($0) || ["and", "with", "in", "&"].contains($0) }), w.contains(where: Words.colors.contains), paint(&p, 0) == w.count { parts[parts.count - 1] = p; continue }
            // “Freeze frame” isn't about frames. (But “no silent movie” is about a silent movie.)
            let whole = w.drop { $0 == "add" || and.contains($0) }.joined(separator: " ")
            func isName(_ k: String) -> Bool { table[k] != nil || named(k).map { Easing.key($0.name) == k } ?? false }
            // (“Slide in gently” is “slide in”.)
            let core = w.count - w.reversed().prefix { few.contains($0) || many.contains($0) || $0 == "a" }.count
            if !exact, elsewhere(whole, nil, nil) != nil, means(0..<w.count) == nil, core == 0 || means(0..<core) == nil, !w.indices.contains(where: { i in !not.contains(w[i]) && (2...6).contains { i + $0 <= w.count && isName(w[i..<i + $0].joined()) } }) { unknown.append(whole); continue }
            while i < w.count {
                if let v = values[w[i]] {
                    // “Duotone with contrast 80%” is about the duotone.
                    if let d = parts.last?.def, let s = d.params.first(where: { $0.kind == .number && [Easing.key($0.id), Easing.key($0.name)].contains(Easing.key(v.name)) }) { parts[parts.count - 1].set(s, v.number) } else { add(v.part) }
                    (found, also) = (true, nil)
                    used.insert(i)
                    i += 1
                    from = i
                    continue
                }
                // “VHS, noise 80%”: that is the noise of the tape.
                if !exact, let (s, v, end) = number(i) { parts[parts.count - 1].set(s, v); found = true; used.formUnion(i..<end); i = end; from = i; continue }
                if !exact, w[i] == "freeze" { let n = i + 1 < w.count && w[i + 1].hasPrefix("frame") ? 2 : 1; unknown.append(w[i..<i + n].joined(separator: " ")); i += n; from = i; continue }
                // (“VHS, reduce noise” is about the noise of the tape, though there is an effect of that name.)
                let isOwn = !exact && above.union(below).contains(w[i]) && i + 1 < w.count && parts.last?.def.flatMap { setting(w[i + 1], $0) } != nil
                let n = isOwn ? nil : (1...min(6, w.count - i)).reversed().first { n in
                    // “a soft glow” is a glow: a word for how much is no style of its own in front of one.
                    n > 1 ? means(i..<i + n) != nil : !((few.contains(w[i]) || many.contains(w[i])) && starts(i + 1)) && means(i..<i + 1) != nil
                }
                // “A cool edit” isn't about colors.
                guard let n, n > 1 || w[i] != "cool", var p = means(i..<i + n) else { rest.append(i); i += 1; continue }
                let lead = Array(w[from..<i].suffix(5)), next = i + n < w.count ? w[i + n] : ""
                // “Without glow and vignette”, “no glow or vignette” are about both, but “no glow and a vignette” isn't.
                let goes = [.effect, .overlay].contains(p.kind) && !lead.isEmpty && lead.allSatisfy { ["and", "or", "nor", "the", "any"].contains($0) } && (also?.no != "no" || lead.contains { ["or", "nor"].contains($0) })
                // “Too dark” is what is wrong with it now.
                let over = lead.contains("too") && !lead.contains { not.contains($0) || nots.contains($0) }
                let how = over ? Dose(much: .less) : dose(among: lead, plain: true) ?? (goes ? also : nil)
                also = nil
                // “VHS, less noise”: that is the noise of the tape.
                if let l = parts.last, l.def != nil, let how, how.no != nil || how.isThan {
                    var q = l
                    let took = details(&q, w, (from..<i).first { !and.contains(w[$0]) && !["but", "also", "just", "or"].contains(w[$0]) } ?? i, isStyle: { _ in true }, exact)
                    if took.contains(i), let end = took.max() { parts[parts.count - 1] = q; found = true; used.formUnion(took); i = end + 1; from = i; also = how; continue }
                }
                // “It looks old” is a style, an old camcorder is a camcorder.
                if n == 1, w[i] == "old", !next.isEmpty, !after.contains(next) { i += 1; continue }
                if n == 1, found, lead.isEmpty, kinds.contains(w[i]) || after.contains(w[i]) || w[i] == "tint" { i += 1; from = i; continue }
                // Alone between two commas it can only be the style, unless it is what the video is of or made from.
                let alone = !(0..<i).contains { isOther($0) || ["of", "from", "my", "our"].contains(w[$0]) } && !(i + n..<w.count).contains(where: isOther) && !things.contains(next)
                // “No snow”, “take the snow out”, “get rid of the snow”. (“A not too strong glow” is one, but “not too dark” wants nothing to be darker.)
                let gone = how.map { $0.much == .none || $0.much == .less && lead.last != "weaker" || $0.much == .half && !lead.contains("as") || $0.isFirm || $0.no != nil && p.kind == .grade } ?? false
                    || lead.contains(where: taking.contains) && away.contains { $0 == next || lead.contains($0) }
                var no = gone && p.ops[0]["effect"] != "cutout", words = w[i..<i + n].joined(separator: " ")
                // “Less dark” is a little brighter.
                // “Less blue” is a little warmer, whatever look is there.
                if let t = over || how?.much == .less && how?.no == nil ? p.tone : nil { p = t }
                if p.kind == .grade, how?.much == .less || how?.much == .half, let v = p.ops[0].first(where: { $0.value.double != nil }), let q = part("grade \(v.key) \(-(v.value.double ?? 0) / 2)") { (p, no, words) = (q, false, "\(over ? "too" : "less") \(words)") }
                if exact, p.isCommon, !alone, !no, !said(lead, next) { i += n; continue }
                p.words = words
                found = true
                used.formUnion(i..<i + n)
                var end = i + n
                if no { p.less = how.flatMap { $0.much == .none ? nil : Dose(much: $0.much == .half ? .half : .less, bit: $0.bit) }; without.append(p); also = how ?? Dose(much: .none, no: "off") } else {
                    // Words for how much right behind a movement are about that, and a number says it better: “zoom in slightly by 10%”, “zoom in a little with a vignette”.
                    if !exact, p.kind == .motion || p.pace != nil, let l = (end..<w.count).first(where: { !few.contains(w[$0]) && !many.contains(w[$0]) && paces[w[$0]] == nil && !["a", "just", "only"].contains(w[$0]) }), l > end, joins.contains(w[l]) || Double(w[l]) != nil, !(end..<l).contains(where: starts) {
                        let j = (end..<l).first { paces[w[$0]] != nil }
                        if let j, let fast = paces[w[j]], !p.take(fast: fast) { spare.append(w[j]) }
                        if j != nil || share(w, i, l) != nil || p.take(bare: Array(w[end..<l]), plain: false) { used.formUnion(end..<l); end = l }
                    }
                    if !exact, let d = p.def, let s = Settings.main(d), [.number, .angle].contains(s.kind), s.unit != .percent, let (v, last) = size(w, end, s, of: d) { p.set(s, v); used.formUnion(end..<last); end = last }
                    else if !exact, let (a, z, last) = ends(w, end), p.take(from: a, to: z) { used.formUnion(end..<last); end = last }
                    else if !p.isCut, let (share, last) = share(w, i, end, plain: !exact && ![.motion, .turn].contains(p.kind)) { p.take(share, Array(w[end..<last])); used.formUnion(last > end ? end..<last : i - 2..<i); end = last }
                    else if let how, how.much == .more { p.want(how) }
                    else if let how, how.much == .twice || how.isThan && p.kind != .grade { p.take(how) }
                    else if lead.contains("soft"), let s = p.def.flatMap({ Settings.softness($0) }), let v = try? Read.value(.string(lead.contains("very") ? "very soft" : "soft"), s, old: s.def, Read.Scene(frame: .zero), note: { _ in }) { p.set(s, v.number) }
                    else if how?.much == .little || lead.contains(where: few.contains) || p.kind == .motion && w[i..<i + n].contains(where: { few.contains($0) && $0.hasSuffix("ly") }) { p.take(Dose(much: .little)) }
                    // “Heavy grain”, “a really old VHS tape”; but “is there a way to make it VHS” isn't about how much.
                    else if p.kind == .grade ? lead.contains(where: many.contains) : lead.last(where: { !same.contains($0) && !["a", "an", "the", "of"].contains($0) }).map({ $0 != "way" && many.contains($0) }) ?? false { p.take(Dose(much: .lots)) }
                    end = paint(&p, end)
                    let more = details(&p, w, end, isStyle: starts, exact, any: !exact), tail = Array(w[end...])
                    used.formUnion(more)
                    // “A slow fade in”, “zoom in fast” (but “glitch, slow motion” are two things)
                    if !exact, let j = (from..<i).last(where: { paces[w[$0]] != nil }) ?? (p.kind == .motion ? (i..<i + n).first { paces[w[$0]] != nil } : nil) ?? (end..<w.count).first(where: { paces[w[$0]] != nil && !starts($0) && w[end..<$0].allSatisfy(isMuch) }), let fast = paces[w[j]] { if !p.take(fast: fast) { spare.append(w[j]) }; used.insert(j) }
                    // “A 2 second fade in”, “fade in over 2 seconds”
                    if !exact, p.kind == .motion || p.isDrain, let (s, at) = seconds(w, (from..<i).filter { !used.contains($0) }) ?? seconds(w, Array(end..<((end..<w.count).first(where: starts) ?? w.count))) { p.last(s); used.formUnion(at) }
                    // “Blurry but not too much”
                    if more.isEmpty, let a = tail.first, !and.contains(a) || dose(among: tail)?.no != nil, p.take(bare: tail, plain: exact) { used.formUnion(end..<w.count); end = w.count }
                    if let l = more.max() { rest += (end..<l).filter { !more.contains($0) }; also = dose(among: Array(w[end..<l])).flatMap { $0.no != nil || $0.much == .less || $0.much == .half ? $0 : nil }; end = l + 1 }
                    add(p)
                }
                i = end
                from = i
            }
            // “VHS, with strong tracking errors”, “glitch, really heavy”
            if !found, var p = parts.last {
                let took = details(&p, w, 0, isStyle: { _ in false }, exact)
                var bare = took.isEmpty && p.take(bare: w, plain: exact)
                // “VHS, 50%”
                if !bare, took.isEmpty, !p.isCut, let (v, _) = share(w, 0, 0, plain: !exact) { p.take(v, w); bare = true }
                // “Glitch, really fast”; what isn't to be too fast is slow, and nothing comes too slow.
                if !exact, !bare, took.isEmpty, let t = w.first(where: { paces[$0] != nil }), let fast = paces[t], w.allSatisfy({ filler.contains($0) || isMuch($0) || links.contains($0) }) {
                    let not = dose(among: w)?.no != nil
                    if !(not && !fast), !p.take(fast: fast && !not) { spare.append(t) }
                    bare = true
                }
                if !exact, p.kind == .motion || p.isDrain, let (s, at) = seconds(w, Array(w.indices)) { p.last(s); used.formUnion(at) }
                parts[parts.count - 1] = p
                if bare { continue }
                found = !took.isEmpty
                rest.removeAll(where: took.contains)
            }
            var odd = rest.filter { !used.contains($0) }.map { w[$0] }.filter { !filler.contains($0) && !isMuch($0) && !(["play", "set"].contains($0) && found) && !(ends.contains($0) && parts.last?.kind == .motion) && !(without.count > went && (taking.contains($0) || away.contains($0))) }
            if exact { continue }
            // (“Contrast” says something, but not how much.)
            func isBare(_ s: String) -> Bool { tuned.contains { $0.isBare && $0.names.contains(s) } }
            unknown += odd.filter(isBare)
            odd.removeAll(where: isBare)
            if odd.isEmpty { continue }
            // Beside a style that was found the other words only say more about it: “arcade CRT”.
            if found {
                var left = odd.filter { !same.contains($0) }
                // “A thick white border”, “duotone blue and pink”
                while let l = parts.last, let d = l.def, let c = left.first(where: Words.colors.contains), l.ops[0]["preset"] == nil, case let has = l.ops[0]["settings"]?.object ?? [:], let more = tint(d, c, has),
                      d.params.contains(where: { $0.kind == .color && has[$0.id] != nil }) || d.preset(for: SearchWords(left.joined(separator: " "))) == nil {
                    parts[parts.count - 1].take(more, of: d)
                    left.remove(at: left.firstIndex(of: c) ?? 0)
                }
                if left.isEmpty { continue }
                if let p = parts.last, p.ops[0]["preset"] == nil, let s = p.def?.preset(for: SearchWords(left.joined(separator: " "))) {
                    parts[parts.count - 1].ops[0]["preset"] = .string(s.name)
                    parts[parts.count - 1].said.insert(("preset", "the preset \(s.name)"), at: 0)
                } else { spare += left }
                continue
            }
            let words = odd.filter { Double($0) == nil }.joined(separator: " ")
            // (“No sound” is no reason for sound waves.)
            if words.isEmpty { spare += odd } else if let no = dose(among: w)?.no { unknown.append("\(no) \(words)") } else if var p = nearest(words) {
                p.words = words
                if let (v, _) = odd.contains(where: { Double($0) != nil }) ? share(w, 0, 0) : nil { p.take(v) } else { spare += odd.filter { Double($0) != nil } }
                if let how = dose(among: w, plain: true) { if how.much == .more { p.want(how) } else { p.take(how) } }
                if let t = w.first(where: { paces[$0] != nil }), let fast = paces[t], !p.take(fast: fast) { spare.append(t) }
                add(p)
            } else { unknown.append(words) }
        }
        for form in forms {
            guard let bars = bars(form) else { continue }
            // Only a cinema has pictures that are wider than a screen. Any other shape can be the one of the project, too.
            if let i = parts.firstIndex(where: { $0.def?.id == "cinemaBars" }) { parts[i].take(bars.ops[0]["settings"]?.object ?? [:], of: bars.def!) }
            else if let a = form.split(separator: ":").first, a.contains(".") || a == "21" { var p = bars; p.words = form; add(p) } else { unknown.append(form) }
        }
        // The date over a tape is written by its own recorder: that is no second camera.
        if let i = parts.firstIndex(where: { $0.def?.id == "camcorder" && $0.said.isEmpty && ($0.words.contains("stamp") || $0.words.contains("date")) }), let j = parts.firstIndex(where: { ["vhs", "securityCam"].contains($0.def?.id ?? "") }), let d = parts[j].def {
            if d.id == "vhs", !parts[j].said.contains(where: { $0.id == "display" }) { parts[j].take(["display": "record"], of: d) }
            parts[j].also += [parts[i].words] + parts[i].also
            parts.remove(at: i)
        }
        // (Beside slow motion it says how that was filmed.)
        if parts.contains(where: { $0.pace != nil }) { spare += rate } else { unknown += rate }
        unknown += kelvin.map { $0.filter { $0 != " " } }
        if !parts.contains(where: { p in [.look, .grade].contains(p.kind) || p.defs.contains { $0.category == .color || $0.id == ChimeraFX.effect } }) { unknown += grading.prefix(1) }
        return (parts, without, unknown, spare)
    }

    /// What a preset is called says nothing about its effect, so it is offered and not put on.
    private static func ready(_ words: String, _ call: Call, _ all: [Clip]) -> String? {
        guard !isClose(words), let d = Words.preset(words, [.filter]), let s = d.presets.first(where: { Easing.key($0.name) == Easing.key(words) }) else { return nil }
        return isSound(all) ? seen(words, all) : "“\(words)” is a preset of the effect \(d.name): \(Show.call("add_effect", ["clip": call["clip"] ?? "all", "effect": .string(d.id), "preset": .string(s.name)]))."
    }

    /// One way to write numbers: “50 percent”.
    private static func clean(_ s: String) -> String {
        let names = "(" + tuned.filter { $0.up != nil }.flatMap(\.names).joined(separator: "|") + "|colou?rs?)"
        // “Increase the contrast”, “turn the brightness down”, “more contrast and saturation”. (A point stands between two sentences, but not in 1.5.)
        let count: [(String, String)] = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "ten": 10].map { (#"\b\#($0.key) (?=seconds?\b)"#, "\($0.value) ") }
        // “Grain: subtle” is a subtle grain, and “mood: dreamy” only dreamy.
        let much = few.union(many).union(["low", "medium", "high", "none"]).sorted().joined(separator: "|"), heads = "style|look|looks|lighting|effects?|filters?|mood|vibe|feel|feeling|atmosphere|aesthetic|tones?|colou?rs?|colou?r (?:grade|grading|palette|tone)|grade|grading|texture|motion|movement|animation|camera|overlays?"
        let hue = "(\(Words.colors.subtracting(["black", "white", "gray", "grey", "silver"]).sorted().joined(separator: "|")))"
        let bars = "(?:bars?|sides?|borders?|gaps?|spaces?)", copy = #"blur(?:red|ry)?\b(?: (?:copy|version|background|duplicate|video|clip|picture|image|footage|of|the|its|this|it|itself|same)\b)"#
        // (“brightness(1.2) hue-rotate(20deg)” is how pages of the web say it.)
        let ways: [(String, String)] = [("[’'`]", ""), (#""([^"]*)" ?: ?"#, "$1: "), (#": ?"([^"]*)""#, ": $1"), (#"^\s*filter ?: ?"#, ""), (#"(?<=[a-z]) ?[:=] ?(?=[+-]?\d)"#, " "), (#"(?<=[a-z]) ?[:=] ?(?=(?:\#(much))\b)"#, " "), (#"\b(?:\#(heads)) ?[:=](?= ?[a-z#])"#, ", "), (#"\btransitions? ?[:=] ?([a-z ]+)"#, "$1 transition"),
                (#"\b\#(names) (high|higher|low|lower)(?= ?(?:$|[,;.\n]|and\b))"#, "$2 $1"), (#"\bhue-rotate\b"#, "hue shift"), (#"\bsaturate(?= ?\(? ?\d)"#, "saturation"), (#"\b([a-z-]+)\( ?(-?[\d.]+ ?(?:%|deg|px)?) ?\)"#, "$1 $2,"), ("%", " percent "), (#"\bhalf a second\b"#, "0.5 seconds"), (#"\b(over|in|of|for|within) a second\b"#, "$1 1 second"), (#"\bhalf (of )?(the |its )?(strength|intensity|opacity)\b"#, "50 percent $3"), (#"(?<!\d)\.|\.(?!\d)"#, ";"),
                // “Speed the clip up”, “cool it down”: what it is about stands in between.
                (#"\b(slow|speed|cool|warm|light|lighten|brighten|dim)(?:s|ing|ed)? (?:it|this|that|them|things|everything|(?:the |this |my |whole |entire )+(?:video|clip|footage|scene|shot|movie|film|picture|image|photo|colou?rs?|thing)) (up|down)\b"#, "$1 $2"),
                (#"\bslow down (?:the |its |this )?(?=(?:zoom|fade|pan|slide|push|pull|spin)\b)"#, "slow "), (#"\bspeed up (?:the |its |this )?(?=(?:zoom|fade|pan|slide|push|pull|spin)\b)"#, "fast "),
                (#"\bslow down (?:(?:by|to) (?:a )?half\b(?! (?:the |of |its |normal |original )*speed)|(?:by )?(?:2 ?x|(?:2|two) times)\b)"#, "half speed"), (#"\bslow down (?:by )?(?:4 ?x|(?:4|four) times)\b"#, "slow motion at 25 percent"),
                (#"(?<=percent) +(?:of )?(?:the |its )?(?:normal |original |usual |regular )?speed\b"#, " speed"), (#"\b(half|twice|double) (?:of )?(?:the |its )?(?:normal |original |usual |regular )speed\b"#, "$1 the speed"), (#"\b(?:slow down|speed up) to (?:a |one )?(?=(?:half|double|twice|quarter|three[- ]quarters?|[13]/[24])\b|\d+ +percent speed\b)"#, ""),
                (#"\b(?:three[- ]quarters?|3/4)[- ](?:of )?(?:the |its )?(?:normal |original )?speed\b"#, "slow motion at 75 percent"), (#"\b(?:(?:a |one )?quarter|1/4)[- ](?:of )?(?:the |its )?(?:normal |original )?speed\b"#, "slow motion at 25 percent"), (#"\b1/2 (?:of )?(?:the |its )?(?:normal |original )?speed\b"#, "half speed"),
                (#"\bspeed up (?:by |to )?(\d+(?:\.\d+)?) ?(?:x|times)\b|\bslow down (?:by |to )?(0?\.\d+)(?: ?x|\b)"#, "speed $1$2x"),
                (#"\b(?:remove|delete|erase|take (?:out|away)|get rid of|without|no) (?:the |its |this |that )?(\#(Words.colors.sorted().joined(separator: "|"))) (?:background|backdrop|bg)\b"#, "remove $1 background"),
                // “Rounded corners with a white border” are two things, and the color is that of the border.
                (#"\b(round(?:ed)? (?:corners|edges)) (?:with|and|in|plus) ((?:[a-z0-9#-]+ ){0,4}(?:border|frame|outline)\b)"#, "$1, $2"),
                (#"\bcrush(?:ing)? (?:the |its )?(blacks|shadows)\b"#, "deeper $1"), (#"\b(?:brighten|lighten)(?: up)? (?:the |its )?shadows\b"#, "lighter shadows"),
                // What fills the bars is a blurred copy of the picture, and the picture itself stays sharp.
                (#"\bfill(?:s|ed|ing)?(?: in| up)?(?: the| its| all| both| empty| black| side)* (?:\#(bars)|frame|screen|rest)(?: (?:on|at|of|around)(?: the| both| all)* (?:sides?|edges?|left and right|top and bottom|frame|video|clip|picture))?(?: with| using| by)(?: an?| the| its| some| enlarged| zoomed| bigger)* \#(copy)*"#, "fill the bars"),
                (#"\b(?:black |empty |side )*(?:\#(bars)|frame|screen|rest) (?:are |that are )?filled(?: in| up)? (?:with|by)(?: an?| the| its)* \#(copy)*|\b\#(copy)+ (?:in|inside|behind) (?:the |its |both |black |empty |side )*\#(bars)\b"#, "fill the bars"),
                // Beside a size “scale up” is a zoom that stays there, and doesn't pop in.
                (#"\b(?:scal(?:e|es|ing)(?: (?:it|this|the (?:clip|video|picture|image|photo|footage)))? up|grow(?:s|ing)?)(?=(?: [a-z]+ly)?(?: (?:to|by|from))? +\d+(?:\.\d+)? *percent)"#, "zoom in"),
                (#"\bscal(?:e|es|ing)(?: (?:it|this|the (?:clip|video|picture|image|photo|footage)))? down(?=(?: [a-z]+ly)?(?: (?:to|by|from))? +\d+(?:\.\d+)? *percent)"#, "zoom out"), (#"\bscal(?:e|es|ing)(?: up)?(?: from)? +(?=\d+(?:\.\d+)?(?: *percent|x)? +to +\d)"#, "zoom from "),
                (#"\b(fad(?:e|es|ing)) from colou?rs? (?=(?:in)?to\b)"#, "$1 "), (#"\b(fad(?:e|es|ing) from \#(gray)) (?:in)?to (?:full )?colou?rs?\b"#, "$1"),
                (#"\b(fad(?:e|es|ing))(?: out| away)? (?:it|this|(?:the |this |its |all )*(?:clip|video|picture|image|photo|footage|colou?rs?)) (?=(?:in)?to (?:an? )?(?:\#(gray)|black|white)\b)"#, "$1 "),
                (#"\b(?:fad(?:e|es|ing) (?:(?:out|away) (?:the |its |all )*colou?rs?|(?:the |its |all )*colou?rs? (?:out|away))|colou?rs? fad(?:e|es|ing) (?:out|away))\b(?! (?:in)?to\b)"#, "fade to black and white"), (#"\b(?:fad(?:e|es|ing) in (?:the |its |all )*colou?rs?|colou?rs? fad(?:e|es|ing) in)\b(?! to\b)"#, "fade from black and white"),
                (#"\b(increase|raise|boost|reduce|decrease|lower) (?:the|its) "#, "$1 "), (#"\b(?:tone|dial) (?:it |this |that |them )?(?:down|back)\b(?: the| its)?"#, "less"), (#"\b(?:dial|crank|turn) (?:it|this|that|them) up\b"#, "more"),
                (#"\b(?:turn|bring|pump|crank) up (?:the |its )?(?=\#(names)\b)"#, "more "), (#"\b(?:turn|bring) down (?:the |its )?(?=\#(names)\b)"#, "less "),
                (#"\b(?:(?:turn|bring|pump|crank) )?(?:the |its )?\#(names) up\b"#, "more $1"), (#"\b(?:(?:turn|bring) )?(?:the |its )?\#(names) down\b"#, "less $1"),
                (#"\b(?:lots|a lot|plenty|tons) of (?=\#(names)\b)"#, "much "), (#"\ba (?:little|(?:little )?bit of|touch of|hint of) (?=\#(names)\b)|\b(?:soft|subtle|gentle|slight|mild) (?=warmth\b)"#, "a little more "), (#"\b(more|less|higher|lower|high|low|increase|raise|boost|reduce|decrease) \#(names) (?:and|&) (?=\#(names)\b)"#, "$1 $2 and $1 "), (#"\btinted\b"#, "tint"),
                (#"\b(?:twice|double) the (brightness|exposure|contrast|saturation)\b"#, "$1 200 percent"), (#"\bhalf (?:the )?(brightness|exposure|contrast|saturation)\b"#, "$1 -50"),
                (#"\b(?:the )?same (?:colou?rs?|look|grade|grading|tones?) (?:as|like|of) (?:clip )?(?=[cm]\d+\b)"#, "match "), (#"\b(?:make (?:it|this|them) )?looks? like (?:clip )?(?=[cm]\d+\b)"#, "match "),
                // “Black and white except red”, “black and white with red accents” and “only the red stays” keep one color.
                (#"\b(?:everything |all )?(?:is |in )?\#(gray)(?: picture| image| video| footage)?,? ?(?:(?:except|but|apart from|other than)(?: for)?|(?:and |with )?only)(?: the| a| some| only)* \#(hue)\b(?: (?:parts?|things?|objects?|details?|colou?rs?|accents?|stays?|remains?|left|kept|visible|in colou?r))*"#, "color pop $1"),
                (#"\b\#(gray)(?: picture| image| video| footage)?(?:,| with|, with)(?: the| a| some| one| small| bright)* \#(hue) (?:accents?|details?|highlights?|elements?|pops?|parts?|objects?)\b"#, "color pop $1"),
                (#"\bcolou?r splash(?: (?:of|in|with))? \#(hue)\b|\b\#(hue) colou?r splash\b"#, "color pop $1$2"),
                (#"\b(?:keep )?only(?: the| keep)* \#(hue)\b(?: (?:stays?|remains?|left|kept|visible|in colou?r|parts?|things?))*"#, "color pop $1"),
                (#"\b(blu|purpl)e?-?ish\b"#, "$1e"), (#"\b(red|green|yellow|pink|orange|brown)d?-?ish\b"#, "$1"), (" {2,}", " ")]
        return (count + ways).reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    }

    // MARK: How much

    enum Much { case none, little, half, less, some, more, twice, lots }

    /// What some words together say about how much: “not too strong” is little, “a bit less” a little less than now, and “no” nothing at all.
    struct Dose {
        var much: Much, bit = false
        /// The word that says no, if there is one, and where the words end.
        var no: String?, end = 0
        var isThan: Bool { [.half, .less, .more, .twice].contains(much) }
        /// It is about something that is to go: “without”, “no heavy grain”. “Not too heavy” is about something that is to come.
        var isFirm: Bool { no.map { !Style.nots.contains($0) } ?? false }
    }

    /// The words about how much that begin here, read together: “not”, “too” and “strong” each for itself were nothing, and then a lot.
    /// `plain`: only those that hardly mean anything else.
    private static func dose(_ w: [String], _ from: Int, plain: Bool = false) -> Dose? {
        let lots = plain ? many.subtracting(["way"]) : more, less = plain ? few : fewer
        var much: Much?, no: String?, bit = false, soft = false, end = from, j = from
        while j < w.count {
            let t = w[j]
            if t != "less", not.contains(t) || nots.contains(t) { if no != nil || much != nil { break }; no = t }
            else if above.contains(t) { (bit, much) = (much == .little, much == .less ? .less : .more) }
            else if below.contains(t) { (bit, much) = (much == .little, .less) }
            else if let k = times[t] { much = k }
            else if less.contains(t) || lots.contains(t), much == .half || much == .twice {}
            else if less.contains(t) { much = much == .more ? .less : much == .less ? .more : .little }
            else if lots.contains(t) && !(no != nil && links.contains(t)) { if much != .more, much != .less { much = .lots } }
            else if no != nil || much != nil, links.contains(t) { soft = soft || ["too", "so", "that", "such"].contains(t); j += 1; continue }
            else { break }
            j += 1
            end = j
        }
        guard end > from else { return nil }
        guard let no else { return much.map { Dose(much: $0, bit: bit, end: end) } }
        let all: Much
        switch much {
        case nil: all = soft && nots.contains(no) ? .little : .none
        case .more?: all = w[from..<end].contains("more") ? .none : .little
        case .lots?: all = .little
        default: all = .some
        }
        return Dose(much: all, no: no, end: end)
    }

    /// The last words about how much among these.
    private static func dose(among w: [String], plain: Bool = false) -> Dose? {
        var j = 0, last: Dose?
        while j < w.count { if let d = dose(w, j, plain: plain) { (last, j) = (d, d.end) } else { j += 1 } }
        return last
    }

    /// How much of a setting that is, from what it is without a word about it. More and less are meant from `now`, and never go the other way.
    fileprivate static func amount(_ s: ParamSpec, _ much: Much, now: Double? = nil, bit: Bool = false) -> Double {
        let was = now ?? s.def.number, end = s.range?.upperBound ?? 100, top = min(end, s.unit == .percent ? max(100, was * 2) : (was > 0 ? was : end * 0.2) * 2.5)
        switch much {
        case .none: return 0
        case .little: return was > 0 ? was * 0.4 : top * 0.2
        case .half: return was / 2
        case .twice: return min(end, was * 2)
        case .less: return was * (bit ? 0.7 : 0.4)
        case .some: return was + (top - was) * 0.35
        case .more: return max(was, was + (top - was) * (bit ? 0.25 : 0.7))
        case .lots: return was + (top - was) * 0.7
        }
    }

    /// Without more digits than anybody needs, and inside its range.
    fileprivate static func even(_ s: ParamSpec, _ v: Double) -> Double {
        let r = s.range ?? 0...100
        return (s.unit == .percent ? v.rounded() : (v * 10).rounded() / 10).clamped(r.lowerBound, r.upperBound)
    }

    /// The setting a word names, when it is a plain amount: the tracking, the noise and the bleeding of a tape. `any`: sizes and lengths by their own names, too.
    private static func setting(_ word: String, _ d: EffectDef, any: Bool = false) -> ParamSpec? {
        let all = d.params.filter { $0.kind == .number && $0.unit == .percent && $0.range?.lowerBound == 0 }, stem = SearchWords.other(word) ?? word
        if any, let s = d.params.first(where: { $0.kind == .number && $0.range?.lowerBound ?? 0 >= 0 && (Easing.key($0.id) == word || Easing.key($0.name) == word) }) { return s }
        if let s = all.first(where: { Easing.key($0.id) == word || Easing.key($0.name) == word }) { return s }
        guard stem.count > 3 else { return nil }
        return all.first { s in s.id.count < stem.count + 5 && Easing.key(s.id).hasPrefix(stem) }
    }

    /// “50% VHS”, “VHS at 50%”: how much of it, and where the words about it end.
    /// `plain`: without a sign, too, where nothing else comes: “VHS 50”. (“Glow 2” can be two of them.)
    private static func share(_ w: [String], _ from: Int, _ end: Int, plain: Bool = false) -> (Double, end: Int)? {
        if from > 1, w[from - 1] == "percent", let v = Double(w[from - 2]) { return (v, end) }
        var j = end
        while j < w.count, ["at", "to", "by", "with", "strength", "intensity", "opacity", "about", "around", "only", "just", "but", "tint"].contains(w[j]) || after.contains(w[j]) { j += 1 }
        if plain, j + 1 == w.count, let v = Double(w[j]), (5...100).contains(v) { return (v, j + 1) }
        guard j + 1 < w.count, w[j + 1] == "percent", let v = Double(w[j]) else { return nil }
        // “With 50% noise” is about the noise.
        let next = j + 2 < w.count ? w[j + 2] : ""
        if ["strength", "intensity", "opacity"].contains(next) { return (v, j + 3) }
        return next.isEmpty || !w[end..<j].contains("with") ? (v, j + 2) : nil
    }

    /// “From 100% to 120%”, “from 1x to 1.2x”: both ends of a zoom in percent, and where that stops.
    private static func ends(_ w: [String], _ from: Int) -> (Double, Double, end: Int)? {
        guard from < w.count, let a = measure(w, w[from] == "from" ? from + 1 : from, ["", "x"]), a.end < w.count, let b = measure(w, w[a.end] == "to" ? a.end + 1 : a.end, ["", "x"]), ["", "%", "x"].contains(a.unit), ["", "%", "x"].contains(b.unit) else { return nil }
        // (“From 2 to 5 seconds” is when, and in “120% 50% opacity” the other one is about something else.)
        guard w[a.end] == "to" || b.end == w.count && a.unit == "%", b.end == w.count || !["s", "sec", "secs", "second", "seconds", "minutes", "frames"].contains(w[b.end]) else { return nil }
        let k = a.unit == "x" || b.unit == "x" || a.unit.isEmpty && b.unit.isEmpty && max(a.value, b.value) < 10 ? 100.0 : 1
        return (a.value * k, b.value * k, b.end)
    }

    /// What stands behind an effect about it: “with strong tracking errors”, “without flicker and noise”, “with noise at 80%”. Gives the words it took.
    private static func details(_ p: inout Part, _ w: [String], _ from: Int, isStyle: (Int) -> Bool, _ exact: Bool, any: Bool = false) -> Set<Int> {
        guard let d = p.def else { return [] }
        var used: Set<Int> = [], how = Dose(much: .some), open = false, given: Double?, at: [Int] = [], j = from
        while j < w.count {
            let t = w[j]
            // (“Big letters” in a sentence about other things are nobody's noise.)
            if t == "with" || t == "having" { (open, how) = (true, Dose(much: .some)) }
            else if let x = dose(w, j) { (open, how, j) = (true, x, x.end); continue }
            else if ["and", "plus"].contains(t) { if !open { break } }
            else if let n = measure(w, j), !exact || ["", "%"].contains(n.unit) {
                let from = j
                j = n.end
                if n.unit == "%" { (given, at) = (n.value, Array(from..<j)) }
                // “With 20 px radius”, “with 80 noise”. (In another unit nothing is set.)
                else if !exact, let (s, end) = about(n, w, d, any: any) { if fits(n, s) { (given, at) = (n.value, Array(from..<j)) } else { j = end } }
                continue
            }
            else if open || given != nil, let (s, after) = named(w, j, d, any: any) {
                var end = after
                while end < w.count, trouble.contains(w[end]) { end += 1 }
                var k = end
                while k < w.count, ["at", "to", "of", "about", "around"].contains(w[k]) { k += 1 }
                if given == nil, let n = measure(w, k), !exact || n.unit == "%" { given = n.value; end = n.unit == "%" || n.unit == s.unit.rawValue ? n.end : k + 1 }
                p.set(s, given ?? amount(s, how.much, bit: how.bit), given == nil ? how : nil)
                used.formUnion(Array(j..<end) + at)
                (given, at) = (nil, [])
                // (“Less noise and flicker” is less of both, but “strong errors and noise” only says that there is noise.)
                if how.no == nil, how.much != .less, how.much != .half { how = Dose(much: .some) }
                j = end
                continue
            }
            else if !filler.contains(t), isStyle(j) || exact { break }
            j += 1
        }
        return used
    }

    /// What words say about the settings of one effect: "strong tracking errors", "heavy noise, no flicker". Only with a word for how much.
    /// `now` is what it has, for “more” and “less”; `left` are the words nothing came of.
    static func settings(_ text: String, of d: EffectDef, now: [String: Prop]? = nil) -> (values: [String: JSON], said: String, left: [String])? {
        var p = effect(d), left: [String] = [], named: (spec: ParamSpec, words: String)?
        for phrase in clean(text).components(separatedBy: CharacterSet(charactersIn: ",;\n")) where !Easing.key(phrase).isEmpty {
            let verbs = ["increase": "more", "raise": "more", "boost": "more", "reduce": "less", "decrease": "less", "lower": "less"], said = phrase.trimmingCharacters(in: .whitespaces)
            let w = ["with"] + phrase.split(separator: " ").flatMap { Double($0) == nil ? Op.words(String($0)) : [String($0)] }.map { verbs[$0] ?? (Words.hue.contains($0) && d.param("saturation") != nil ? "saturation" : $0) }
            guard w.contains(where: { isMuch($0) || Double($0) != nil }) else {
                // “Large radius” means the same in a list as on its own.
                if w.count > 2, let s = setting(w[w.count - 1], d, any: true), case let how = w[1..<(w.count - 1)].joined(separator: " "), Read.degree(how) != nil,
                   let v = try? Read.value(.string(how), s, old: s.def, Read.Scene(frame: .zero), note: { _ in }) { p.set(s, v.number) }
                else if named == nil, let s = setting(w.dropFirst().joined(), d, any: true) { named = (s, said) } else { left.append(said) }
                continue
            }
            if !details(&p, w, 0, isStyle: { _ in false }, false, any: true).isEmpty { continue }
            // “Noise, but not too strong”
            if let n = named { p.last = n.spec }
            if let (v, _) = share(w, 0, 1) { if let n = named { p.set(n.spec, v) } else { p.take(v) } } else if !p.take(bare: w, plain: false) { left.append(said); continue }
            named = nil
        }
        if let named { left.append(named.words) }
        if let now { p.count(from: now, d) }
        guard let s = p.ops[0]["settings"]?.object, !s.isEmpty else { return nil }
        return (s, Read.list(p.details), left)
    }

    /// An everyday word is meant as a style by what stands around it.
    private static func said(_ lead: [String], _ next: String) -> Bool {
        if after.contains(next) { return true }
        if things.contains(next) { return false }
        let near = lead.suffix(3)
        if near.contains(where: before.contains) { return true }
        // make it / this / the whole thing … warm
        guard let i = lead.lastIndex(where: { ["make", "makes", "making", "made"].contains($0) }) else { return false }
        let between = lead[(i + 1)...]
        // “Make a video of …” says what to make, not how it should look.
        return between.first != "a" && between.first != "an" && between.allSatisfy(what.contains)
    }

    /// Whether a movement can be stronger and weaker.
    private static func isGraded(_ m: MotionPreset) -> Bool {
        let k = Clip(id: "c1", kind: m.kinds.contains(.video) ? .video : .text, name: "", duration: 5), c = Comp(id: "main", name: "")
        func with(_ amount: Double) -> JSON { var n = k; m.apply(&n, MotionPreset.Context(comp: c, size: c.size, duration: m.duration, amount: amount)); return JSON.from(n) }
        return with(1) != with(2)
    }

    /// The same, weaker or stronger.
    fileprivate static func scaled(_ o: [String: JSON], _ k: Double) -> [String: JSON] {
        var o = o
        switch o["op"]?.text {
        case "apply_look": if o["look"] != nil { o["strength"] = .number(100 * k) } else { for (n, v) in o { if let d = v.double { o[n] = .number(d * k) } } }
        case "apply_motion": o["amount"] = .number(min(10, k))
        case "add_effect", "add_generator": o["settings"] = .object((o["settings"]?.object ?? [:]).merging(["mix": .number(100 * k)]) { $1 })
        default: break
        }
        return o
    }

    // MARK: The command

    static func run(_ call: Call) throws -> CommandResult {
        let text = try call.text("style") ?? "", replace = try call.flag("replace") ?? false
        let project = call.has("clip") ? try call.project() : try? call.project(), f = try project.map { try call.finder($0) }, all = f.flatMap { f in try? f.clips() } ?? [], exact = try call.flag("exact") ?? false
        let own = !exact && call.has("clip") && !all.isEmpty && all.allSatisfy { [.text, .shape].contains($0.kind) } ? letters(text, isShape: all.contains { $0.kind == .shape }) : nil
        var (read, without, unknown, spare) = own.map { $0.parts.isEmpty && $0.big == nil } ?? true ? read(own != nil ? toLetters(text) : text, exact: exact) : read(own?.rest ?? "")
        if let own { read.insert(contentsOf: own.parts, at: 0); if !own.parts.isEmpty { spare += own.spare } }
        if let b = own?.big, case let isSmall = ["small", "tiny"].contains(b) {
            let way = "To make the letters \(isSmall ? "smaller" : "bigger"): \(Show.call("set", ["clip": call["clip"] ?? "all", "set": ["size": isSmall ? "smaller" : "bigger"]]))."
            if read.isEmpty, without.isEmpty, unknown.isEmpty { throw CommandError("“\(b)” doesn't say how \(isSmall ? "small" : "big"). \(way)") }
            call.warn("“\(b)” doesn't say how \(isSmall ? "small" : "big"), so the size stayed. \(way)")
        }
        // To a sound a “cathedral” is what the ear knows by that name, and “muted” is not about colors.
        if call.has("clip"), isSound(all), case let heard = read.filter({ $0.def == nil && ($0.words == "muted" || Words.sound($0.words) != nil) }).map(\.words), !heard.isEmpty { read.removeAll { heard.contains($0.words) }; unknown += heard }
        // “Match the colors of c4” is about the file that c4 shows, and without one this effect changes nothing.
        var match: String?
        if call.has("clip"), !isSound(all), let f, let i = read.firstIndex(where: { $0.def?.id == "colorMatch" }), let d = read[i].def {
            if let m = model(Op.words(text), f) {
                read[i].take(["from": .string(m.file.id)], of: d)
                read[i].said.removeAll { $0.id == "from" }; read[i].said.append(("from", "the colors of \(m.file.label)"))
                spare.removeAll { m.word.contains($0) }; unknown.removeAll { m.word.contains($0) }
            } else if replace || Op.words(text).contains(where: { f.comp.clip($0) != nil }) || !all.allSatisfy({ k in k.effects.contains { $0.type == d.id && !($0.params["from"]?.value.text ?? "").isEmpty } }) {
                let on = f.comp.clips.filter { k in f.project.item(k.media).map { $0.kind != .audio } ?? false }, other = on.first { k in !all.contains { $0.id == k.id } } ?? (all.count > 1 ? on.first : nil)
                match = "“\(read[i].words)” needs another picture whose colors are taken\(other.map { ", like that of \($0.label): \(Show.call("style", ["clip": call["clip"] ?? "all", "style": .string("match the colors of \($0.id)")]))" } ?? ". It can be brought in with import_media")."
                read.remove(at: i)
            }
        }
        // (A name of several words goes first: a “Space Trip” is no space.)
        let told = unknown.map { s in (words: s, other: (s.contains(" ") ? ready(s, call, all).map { ($0, false) } : nil) ?? elsewhere(s, call, f, beside: read) ?? ready(s, call, all).map { ($0, false) }) }, odd = told.filter { $0.other == nil }.map(\.words), none = told.compactMap { $0.other.flatMap { $0.none && !$0.text.isEmpty ? $0.text : nil } }
        // Nothing but what isn't there was to be taken off: that is no mistake.
        let isNone = none.count == told.count && read.isEmpty && without.isEmpty && !none.isEmpty
        let bare = none.isEmpty ? nil : "\(Finder.some(all, 4)) \(all.count == 1 ? "has" : "have") no \(Read.list(none.reduce(into: []) { l, n in if !l.contains(n) { l.append(n) } }, "or"))."
        let other = ([match].compactMap { $0 } + told.compactMap { $0.other.flatMap { $0.none ? nil : $0.text } } + (isNone ? [] : [bare].compactMap { $0 })).joined(separator: " ")
        if !odd.isEmpty, f == nil || !call.has("clip") || !read.isEmpty || !without.isEmpty { call.warn("Nothing in the library fits \(Read.list(odd.map { "“\($0)”" }, "or")). list_effects without a query shows all names.") }
        // (“Glitch text” on texts says nothing that isn't so.)
        let idle = spare.filter { s in !(["text", "texts", "title", "titles", "letters", "lettering"].contains(s) && !all.isEmpty && all.allSatisfy { $0.kind == .text }) }
        if !idle.isEmpty { call.warn("\(Read.list(idle.map { "“\($0)”" })) \(idle.count == 1 ? "was" : "were") left out: nothing here can be set by \(idle.count == 1 ? "that word" : "these words").") }
        let data: [String: JSON] = ["parts": .array(read.map(\.json)), "without": .array(without.map(\.json)), "unknown": .list(unknown + spare)]
        guard let f, call.has("clip") else {
            if !other.isEmpty { call.warn(other) }
            guard !read.isEmpty else { return CommandResult(without.isEmpty ? "Nothing in “\(text)” is a style the library knows." : "Nothing was changed: “\(text)” only takes something away. “clip” says from what, like \(Show.call("style", ["clip": "all", "style": .string(text)])).", data: .object(data)) }
            var ready: [String: JSON] = ["clip": "all", "style": .string(text)]
            // What there is can be asked before there is a project: Chimera's Head does.
            if let project { ready["project"] = .string(project.id) }
            return CommandResult("This fits: \(read.map { what($0) }.joined(separator: "; ")).\(without.isEmpty ? "" : " To be left out: \(Read.list(without.map(\.name))).") Nothing was changed: “clip” says where it goes, like \(Show.call("style", .object(ready)))", data: .object(data))
        }
        guard !read.isEmpty || !without.isEmpty else {
            if isNone, let bare { return CommandResult("Nothing was changed: \(bare)", data: .object(data)) }
            let pace = Op.words(text).contains { paces[$0] != nil } ? Habits.advice("speed", instead: "style").map { "“\(text)” is no style. \($0)" } : nil
            // “Stronger” says how much, but not of what.
            let w = Op.words(clean(text.lowercased())), last = all.compactMap { k in k.effects.last { EffectRegistry.shared[$0.type]?.kind != .generator } }.last.flatMap { e in e.type == ChimeraFX.effect ? Show.look(e).flatMap { Words.look($0) == nil ? nil : $0 } : EffectRegistry.shared[e.type]?.name }
            // (“Too much” wants less.)
            let d = dose(among: w), isLess = (d.map { [.none, .little, .half, .less].contains($0.much) } ?? false) != (w.contains("too") && d?.no == nil)
            if other.isEmpty, pace == nil, w.contains(where: isMuch), w.allSatisfy({ isMuch($0) || filler.contains($0) || links.contains($0) }) { throw CommandError(isSound(all) ? "“\(text)” says how much, but not of what." : "“\(text)” says how much, but not of what. \(last.map { "For the \($0) that is there" } ?? "Like"): \(Show.call("style", ["clip": call["clip"] ?? "all", "style": .string("\(isLess ? "less" : "more") \(last.map { $0.lowercased() } ?? "contrast")")])).") }
            throw CommandError(other.isEmpty ? pace ?? "Nothing in the library fits “\(text)”. Try other words, or look with list_effects." : other)
        }
        if !other.isEmpty { call.warn(other) }
        read.compactMap(\.note).forEach { call.warn($0) }
        let part = try timed(read, without, text, replace: replace, f, call), plan = try Plan(call, part?.on ?? f, read, part == nil ? without : [], first: part?.make)
        plan.make(replace: replace)
        if !plan.ops.isEmpty { try call.engine.together(plan.ops, call, label: "Style: \((read + without).map(\.name).joined(separator: ", "))") }
        let p = try? call.project(), now = p?.comp(f.comp.id) ?? f.comp
        Edits.tellMoved(f.comp, now, but: Set(all.map(\.id)), call)
        if let p { Effects.noise(read.map(\.words), all.compactMap { now.clip($0.id) }, p, call) }
        return plan.answer(now, data, p.map { Editing.length(f.comp.duration, now, $0) } ?? "")
    }

    /// For a part of its clip what changes the picture is on an adjustment clip over that part, as with add_effect, and a movement starts and ends with it.
    /// Gives that clip among the others, and the command that makes it.
    private static func timed(_ read: [Part], _ without: [Part], _ text: String, replace: Bool, _ f: Finder, _ call: Call) throws -> (on: Finder, make: JSON?)? {
        guard !read.isEmpty, call.rest.keys.contains(where: { Effects.times[Easing.key($0)] != nil }), case let on = try f.clips(), let k = on.first else { return nil }
        // (From 0 to 20 of a blur can only be its value.)
        let reach = try Effects.reach(call), when = call.rest.filter { Effects.times[Easing.key($0.key)] != nil && reach[$0.key] == nil }, odd = call.rest.keys.filter { when[$0] == nil }.sorted()
        if when.isEmpty { return nil }
        func isOwn(_ p: Part) -> Bool { [.motion, .turn].contains(p.kind) }
        let off = without.isEmpty ? [] : ["Nothing was taken off. That is only possible for a whole clip: \(call.again(["style": .string(without.map { "\($0.less == nil ? "no" : "less") \($0.words)" }.joined(separator: ", "))]))."]
        func note() -> String { (call.warnings + read.map { "\(what($0))." } + off).joined(separator: " ") }
        let own = read.filter(isOwn), looks = read.filter { !isOwn($0) }
        // (What takes the shake out of footage does nothing over it.)
        if looks.contains(where: { $0.def?.stage == .shaky }) { return nil }
        if looks.isEmpty {
            // (What a clip is all the time, like mirrored, has no times. And how far a zoom goes, apply_motion can't be told.)
            guard own.allSatisfy({ $0.move != nil && $0.goal == nil }), when.allSatisfy({ (try? f.time($1, $0, in: k)) != nil }) else { return nil }
            let (a, b) = try Effects.stretch(when, of: k, f, call), ops = own.flatMap(\.ops), said = Set(when.keys.compactMap { Effects.times[Easing.key($0)] })
            var more: [String: JSON] = ["motion": .string(ops.compactMap { $0["motion"]?.text }.joined(separator: ", "))]
            more["amount"] = ops[0]["amount"]
            if said != ["duration"] { more["at"] = .number(a.tidy) }
            if said != ["at"] { more["duration"] = .number((b - a).tidy) }
            _ = call.takeRest { when[$0] != nil }
            if let x = call.handed(to: "apply_motion", without: "style", more, note()) { throw x }
        }
        // (An echo of a sound is another effect than that of a picture.)
        let ops = isSound(on) ? looks.map { ["effect": .string($0.words)] } : looks.flatMap(\.ops)
        if !own.isEmpty {
            var (moves, rest): ([String], [String]) = ([], [])
            for s in text.components(separatedBy: CharacterSet(charactersIn: ",;+")).map({ $0.trimmingCharacters(in: .whitespaces) }) {
                let p = Style.read(s).parts, w = p.filter(isOwn).map(\.words)
                if w.isEmpty { rest.append(s) } else if p.allSatisfy(isOwn) { moves.append(s) } else {
                    moves += w
                    rest.append(w.reduce(s) { $0.replacingOccurrences(of: $1, with: "", options: .caseInsensitive) }.replacingOccurrences(of: #"(?i)^\s*(and|with)\b|\b(and|with)\s*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces))
                }
            }
            if moves.isEmpty { (moves, rest) = (own.map(\.words), looks.map(\.words)) }
            func again(_ s: [String], _ more: [String: JSON]) -> String { call.again(["style": .string(s.filter { !$0.isEmpty }.joined(separator: ", "))].merging(more) { a, _ in a }) }
            // (How long alone is said of the movement.)
            if when.keys.allSatisfy({ Effects.times[Easing.key($0)] == "duration" }), own.allSatisfy({ $0.move != nil }) { throw CommandError("How long it lasts can be said of the movement, in a call of its own: \(again(moves, when)). Then the rest: \(again(rest, [:])).") }
            // (Only an accent can be anywhere in a clip.)
            let isAccent = own.allSatisfy { $0.move?.group == .emphasis }, then = " Then\(isAccent ? "" : ", for \(on.count == 1 ? "the whole clip" : "all of these clips")"): \(again(moves, isAccent ? when : [:]))."
            do { if case let fx = ops.filter({ $0["generator"] == nil }), !fx.isEmpty, try Effects.part(fx, call) == nil { return nil } } catch let e as CommandError { throw CommandError(e.message + then) }
            throw CommandError("An effect for a part of a clip is a call of its own: \(again(rest, when)).\(then)")
        }
        if read.allSatisfy({ $0.kind == .overlay }) {
            let fx = read.flatMap(\.ops).map { o in JSON.object(["type": o["generator"], "settings": o["settings"], "preset": o["preset"]].compactMapValues { $0 }) }
            if let x = call.handed(to: "add_effect", without: "style", ["effect": fx.count == 1 ? fx[0] : .array(fx)], note()) { throw x }
        }
        guard let x = try Effects.part(ops, call) else { return nil }
        var p = f.project, new = Clip(id: p.newID("c"), kind: .adjustment, name: (read.count > 2 ? [read[0].name] : read.map(\.name)).joined(separator: " + "), lane: k.lane + 1, start: x.args["at"]?.double ?? 0, duration: x.args["duration"]?.double ?? 0)
        // (Sent once more it is there.)
        let old = f.comp.clips.first { $0.kind == .adjustment && $0.lane > k.lane && $0.name == new.name && abs($0.start - new.start) < f.comp.frame && abs($0.duration - new.duration) < f.comp.frame }
        new = old ?? new
        if old == nil { p.edit(f.comp.id) { $0.clips.append(new) } }
        ([x.note] + off).forEach(call.warn)
        if replace, k.effects.contains(where: { EffectRegistry.shared[$0.type]?.kind != .generator }) { call.warn("The effects that \(k.id) has stay under it.") }
        if !odd.isEmpty { call.warn("style doesn't take \(Read.list(odd.map { "“\($0)”" }, "or")), so \(odd.count == 1 ? "it was" : "they were") ignored.") }
        call.put(.string(new.id), as: "clip")
        let make: [String: JSON] = x.args.filter { ["at", "duration", "lane", "comp"].contains($0.key) }.merging(["op": "add_adjustment", "name": .string(new.name)]) { $1 }
        return (try call.finder(p), old.map { _ in Optional<JSON>.none } ?? .some(.object(make)))
    }

    /// The file whose colors are wanted: “match the colors of c4”, “color match with hills60”.
    private static func model(_ w: [String], _ f: Finder) -> (word: [String], file: MediaItem)? {
        for i in w.indices.dropFirst() where ["of", "to", "with", "from", "like", "as", "match", "clip", "video", "image", "file", "shot"].contains(w[i - 1]) && !filler.contains(w[i]) {
            if let k = f.comp.clip(w[i]) { return f.project.item(k.media).map { ([w[i]], $0) } }
            for n in [3, 2, 1] where i + n <= w.count {
                let m = f.item(w[i..<i + n].joined(separator: " ")).filter { $0.kind != .audio }
                if m.count == 1 { return (Array(w[i..<i + n]), m[0]) }
            }
        }
        return nil
    }

    /// A part in words: “warm → the look Honey Hour”. What only means itself, like “warmer”, is said once.
    private static func what(_ p: Part) -> String {
        if [.grade, .turn].contains(p.kind), p.also.isEmpty, Easing.key(p.words) == Easing.key(p.name) { return full(p) }
        let cut = p.ops.first?["op"] == "add_transition"
        return "\(([p.words] + p.also).joined(separator: " and ")) → \([.grade, .turn].contains(p.kind) ? "" : "the \(cut ? "transition" : p.kind == .stack ? "effects" : p.kind == .motion ? "movement" : p.kind.rawValue) ")\(full(p))"
    }
    private static func full(_ p: Part) -> String { p.name + (p.details.isEmpty ? "" : " with \(Read.list(p.details))") + (p.lacks.isEmpty ? "" : " without \(Read.list(p.lacks))") + (p.came.isEmpty ? "" : ", \(p.came)") }

    // MARK: On clips

    /// What a style comes to on the clips there are. What is there already isn't put on a second time, all that is said about colors is one look, and the
    /// answer says what the clips have afterwards.
    private final class Plan {
        private(set) var ops: [JSON] = []
        private let call: Call, f: Finder, clips: [Clip], all: Bool, from: Double, to: Double, without: [Part], out: Set<ID>
        private var parts: [Part]
        /// The effects of each clip, and those that this style puts on. (They have no id yet.)
        private var on: [ID: [Effect]] = [:]
        /// The looks that this style puts on, as JSON.
        private var worn: [ID: String] = [:]
        /// What a look can bring that is an effect as well, and what it is called there.
        private static let within = ["filmGrain": "grain", "vignette": "vignette", "glow": "glow", "bloom": "glow", "halation": "halation", "lightLeak": "light leak", "rgbSplit": "fringing", "sharpen": "sharpness"]
        /// What each part came to on its clips, and whether something was to be done for that.
        private var came: [[(clip: Clip, text: String, new: Bool)]] = []
        private var gone: [(name: String, clip: Clip)] = [], none: [String] = []
        /// Where there was to be more of a part, and whether there is more of it to have.
        private var much: [(part: Int, clip: Clip, got: Bool)] = []

        /// The command that makes the clip which all of this is for, when it isn't there yet.
        private let first: JSON?

        init(_ call: Call, _ f: Finder, _ parts: [Part], _ without: [Part], first: JSON? = nil) throws {
            // What lies over clips doesn't change them, so a lock doesn't keep it away.
            let named = try f.clips(), over = !parts.isEmpty && without.isEmpty && parts.allSatisfy { $0.kind == .overlay }
            guard let from = named.map(\.start).min(), let to = named.map(\.end).max() else { throw CommandError("There are no clips to change.") }
            (self.call, self.f, self.from, self.to, self.without, self.first) = (call, f, from, to, without, first)
            clips = try over ? named : f.unlocked(named)
            all = Effects.isAll(call)
            let out = Set(without.filter { $0.kind == .effect && $0.less == nil }.compactMap { $0.def?.id })
            self.out = out
            self.parts = parts.filter { p in !without.contains { $0.less == nil && $0.name == p.name } }.compactMap { $0.leaving(out: out) } + without.compactMap { $0.less != nil && $0.pace != nil ? nil : $0.back }
            for k in clips { on[k.id] = k.effects }
        }

        func make(replace: Bool) {
            // (What a generator shows is its effect.)
            // (Without anything new nothing is replaced.)
            let some = parts.filter { p in !without.contains { $0.back?.name == p.name } }, others = clips.filter { k in k.effects.contains { e in EffectRegistry.shared[e.type]?.kind != .generator && !without.contains { $0.defs.contains { $0.id == e.type } } } }
            if replace, some.isEmpty, !others.isEmpty { call.warn("“replace” is for a style that comes in place of the effects, so the other effects stayed. To take all of them off: \(Show.call("remove_effect", ["clip": Plan.ids(all ? [] : clips), "effect": "all"])).") }
            var fits = parts.map(self.fits)
            // What gets nothing new keeps what it has: the sound under it all, a title beside pictures that get a frame.
            let new = zip(parts, fits).filter { p, _ in some.contains { $0.name == p.name } }.flatMap { p, fit in fit.filter { p.kind == .overlay ? $0.kind.isVisual : !Effects.isSmall($0, for: p.def, beside: fit) } }
            for k in clips where replace && new.contains(where: { $0.id == k.id }) {
                let old = k.effects.filter { EffectRegistry.shared[$0.type]?.kind != .generator }
                if !old.isEmpty { off(old, k); on[k.id] = k.effects.filter { e in !old.contains { $0.id == e.id } } }
            }
            came = Array(repeating: [], count: parts.count)
            // With nothing else to do the command itself says why it can't be done.
            if fits.allSatisfy(\.isEmpty) { fits = parts.map { _ in clips.filter { all && $0.kind.isVisual } }.map { $0.isEmpty ? clips : $0 } }
            for (i, fit) in fits.enumerated() where !fit.isEmpty {
                if parts[...i].filter({ $0.look != nil || $0.kind == .grade }).count == 1, parts[i].look != nil || parts[i].kind == .grade { colors(fit) }
                for o in parts[i].ops { put(i, o, fit) }
            }
            tellOdd(fits)
            for (i, p) in parts.enumerated() {
                let full = much.filter { $0.part == i && !$0.got }.map(\.clip), some = full.count < came[i].count
                // (An effect can still look like more with other settings.)
                if !full.isEmpty { call.warn("“\(p.words)” is at full strength\(some ? " on \(Finder.some(full))" : "")\(p.def.map { ". Its other settings: \(Show.call("describe_effect", ["effect": .string($0.id)]))" } ?? ", so it can't get any stronger\(some ? " there" : "")").") }
            }
            without.forEach(leave)
            if let first, !ops.isEmpty { ops.insert(first, at: 0) }
        }

        // MARK: Clips

        /// The clips a part is for. “All” is about the pictures of the video: sound goes on as it is, and titles keep their colors and stay the right way round.
        private func fits(_ p: Part) -> [Clip] {
            var seen = clips.filter(\.kind.isVisual)
            if all, seen.contains(where: { $0.kind != .adjustment }) { seen.removeAll { $0.kind == .adjustment } }
            let footage = seen.filter { [.video, .image, .comp, .adjustment].contains($0.kind) }
            var fit = seen
            switch p.kind {
            case .overlay: return clips
            // (Some effects are something for the ear, too.)
            case .effect, .stack: if seen.isEmpty, let d = p.def, Plan.heard(p.words, d) != nil { fit = clips }
            case .look, .grade: if all, clips.count > 1, !footage.isEmpty { fit = footage }
            case .turn:
                let set = p.ops[0]["set"]?.object ?? [:]
                if set["volume"] != nil { fit = clips.filter(\.kind.hasAudio) } else if set["slowMotion"] ?? set["speed"] ?? set["reversed"] != nil { fit = clips.filter { $0.kind.hasSourceTime && (!all || $0.kind != .audio) } } else if all, !footage.isEmpty { fit = footage }
            case .motion:
                let moves = p.ops.compactMap { $0["motion"]?.text.flatMap { PresetRegistry.shared.motion($0) } }
                // (A sound fades with its volume.)
                if moves.isEmpty { if seen.isEmpty { fit = clips } } else { fit = clips.filter { k in moves.contains { $0.kinds.contains(k.kind) || !all && k.kind == .audio && ["Fade In", "Fade Out"].contains($0.name) } } }
            }
            return fit
        }

        /// Who doesn't get what. That “all” leaves out sound goes without saying.
        private func tellOdd(_ fits: [[Clip]]) {
            var odd: [(clips: [Clip], looks: Bool, words: [String])] = []
            for (p, fit) in zip(parts, fits) {
                let rest = clips.filter { k in !fit.contains { $0.id == k.id } && !(all && [.audio, .null, .adjustment].contains(k.kind)) }, looks = all && [.look, .grade].contains(p.kind)
                if fit.isEmpty { call.warn("\(Finder.some(clips, 4)) can't have “\(p.words)” and stayed without it."); continue }
                if rest.isEmpty || p.ops.isEmpty || all && !looks && (p.kind != .turn || p.ops[0]["set"]?["volume"] != nil) { continue }
                if let i = odd.firstIndex(where: { $0.looks == looks && $0.clips.map(\.id) == rest.map(\.id) }) { odd[i].words.append("“\(p.words)”") } else { odd.append((rest, looks, ["“\(p.words)”"])) }
            }
            for o in odd {
                let one = o.clips.count == 1, who = Finder.some(o.clips, all ? 4 : 14)
                if o.looks { call.warn("A look is for footage: \(who) kept \(one ? "its" : "their") colors.") }
                else if all { call.warn("\(Read.list(o.words)) \(o.words.count == 1 ? "is" : "are") for footage, so \(who) stayed without \(o.words.count == 1 ? "it" : "them").") }
                else { call.warn("\(who) can't have \(Read.list(o.words, "or")) and stayed without \(o.words.count == 1 ? "it" : "them").") }
            }
        }

        private func send(_ op: String, _ to: [Clip], _ more: [String: JSON]) {
            var o = more
            o["op"] = .string(op)
            if !to.isEmpty { o["clip"] = to.count == 1 ? .string(to[0].id) : .list(to.map(\.id)) }
            // (What has no clip to go by has to know which group these are in.)
            if to.isEmpty, f.comp.id != f.project.main { o["comp"] = .string(f.comp.id) } else if let c = call["comp"] { o["comp"] = c }
            ops.append(.object(o))
        }

        /// Clips as they stand in a call.
        private static func ids(_ list: [Clip]) -> JSON { list.isEmpty ? "all" : .string(list.map(\.id).joined(separator: ", ")) }

        private func note(_ i: Int, _ p: Part, _ k: Clip, new: Bool) {
            if let j = came[i].firstIndex(where: { $0.clip.id == k.id }) { came[i][j].new = came[i][j].new || new } else { came[i].append((k, Style.what(p), new)) }
        }

        private func ask(_ i: Int, _ k: Clip, _ got: Bool) { if let j = much.firstIndex(where: { $0.part == i && $0.clip.id == k.id }) { much[j].got = much[j].got || got } else { much.append((i, k, got)) } }

        /// “Very cinematic” is more of each effect than usual, and “more cinematic” more than there is. nil for one that has no setting for that or can't have more.
        private func more(_ b: Dose, _ type: ID, _ usual: [String: Value], _ now: Effect?) -> (set: [String: JSON], new: Bool)? {
            guard type != "cinemaBars", let d = EffectRegistry.shared[type] else { return nil }
            var set: [String: JSON] = [:], any = false
            // (What only half of it can be seen of gets clearer first.)
            for s in [d.param("mix"), Settings.main(d)].compactMap({ $0 }) where [.number, .angle].contains(s.kind) && !s.integer && (set.isEmpty || b.much != .more) {
                let own = usual[s.id]?.number ?? s.def.number, was = now.map { $0.params[s.id]?.value.number ?? s.def.number } ?? own, from = b.much == .more ? was : own, v = max(was, Style.even(s, Style.amount(s, b.much, now: from, bit: b.bit)))
                if v > from { any = true }
                if v > was { set[s.id] = .number(v) }
            }
            return any || !set.isEmpty ? (set, !set.isEmpty) : nil
        }
        private static func stronger(_ b: Dose) -> String { b.much == .more ? "stronger than before" : "stronger than usual" }

        // MARK: Putting on

        private func put(_ i: Int, _ o: [String: JSON], _ fit: [Clip]) {
            var o = o, p = parts[i]
            let op = o.removeValue(forKey: "op")?.text ?? ""
            switch op {
            case "apply_look": return
            case "add_effect": return effect(i, o, fit)
            case "apply_stack": return stack(i, o, fit)
            case "add_generator": return overlay(i, o)
            case "set" where p.boost?.much == .more && p.pace != nil:
                // “More slow motion” is slower than it plays now.
                return fit.forEach { k in
                    var q = p
                    if let v = p.pace, let b = p.boost, v < 1 ? k.speed < 1 : k.speed > 1 { q.play(k.speed * (v < 1 ? (b.bit ? 0.75 : 0.5) : b.bit ? 1.5 : 2)) }
                    send(op, [k], ["set": q.ops[0]["set"] ?? [:]])
                    note(i, q, k, new: true)
                }
            case "set" where o["set"]?["rotation"] == 0 || o["set"]?["speed"] == 1:
                // Only what is upside down is turned back: ten degrees are somebody's own.
                let odd = fit.filter { k in o["set"]?["speed"] != nil ? k.speed != 1 : k.prop("rotation").keys.isEmpty && abs(k.prop("rotation").value.number.truncatingRemainder(dividingBy: 360)).rounded() == 180 }
                if !odd.isEmpty { send(op, odd, o) }
                return fit.forEach { k in note(i, p, k, new: odd.contains { $0.id == k.id }) }
            case "add_transition":
                let end = o["side"] == "end"
                if o["side"] == nil { if all { o["clip"] = "all"; send(op, [], o) } else { send(op, fit, o) } }
                else if let k = end ? fit.max(by: { $0.end < $1.end }) : fit.min(by: { $0.start < $1.start }) {
                    var q = p
                    q.name += end ? " at its end" : " at its start"
                    if all { q.name = p.name + (end ? " at the end of the video" : " at the start of the video"); o["side"] = nil; o["at"] = end ? "end" : 0; send(op, [], o) } else { send(op, [k], o) }
                    return note(i, q, k, new: true)
                }
            default:
                if let goal = p.goal, let m = p.move, fit.contains(where: { m.kinds.contains($0.kind) }) {
                    // (It usually goes further the longer the clip is.)
                    var steps: [(times: Double, clips: [Clip])] = [], odd: [(from: Double, to: Double, clips: [Clip])] = []
                    for k in fit {
                        let (size, by) = far(m, k), isOut = m.name == "Slow Pull Out", want = goal.from.map { isOut ? $0 / goal.percent - 1 : goal.percent / $0 - 1 } ?? (goal.isTo ? goal.percent / size - 1 : goal.percent / 100), times = want > 0 && want.isFinite && by > 0 ? min(10, want / by) : 1
                        let end = (size * (1 + by * times) * 10).rounded() / 10, from = goal.from ?? size, to = goal.from == nil ? (size * (1 + want) * 10).rounded() / 10 : goal.percent
                        var q = p
                        q.goes(isOut ? end : size, isOut ? size : end)
                        // (It starts from the size that the clip has, or ends there.)
                        if abs(times * by - want) > 0.002 || goal.from != nil && abs((isOut ? to : from) - size) > 0.05 { if let j = odd.firstIndex(where: { $0.from == from && $0.to == to }) { odd[j].clips.append(k) } else { odd.append((from, to, [k])) } }
                        if let j = steps.firstIndex(where: { abs($0.times - times) < 1e-6 }) { steps[j].clips.append(k) } else { steps.append((times, [k])) }
                        note(i, q, k, new: true)
                    }
                    for x in odd { call.warn("\(m.name) can't go \(goal.from == nil ? "" : "from \(x.from.short)% ")to \(x.to.short)% on \(Finder.some(x.clips)). For that: \(Show.call("animate", ["clip": Plan.ids(x.clips), "property": "scale", "from": .number((x.from * 10).rounded() / 10), "to": .number(x.to)])).") }
                    let others = ops
                    ops = []
                    steps.forEach { send(op, $0.clips, o.merging(["amount": .number(min(10, $0.times))]) { $1 }) }
                    // (First of all: another speed gives the clip another length, and stretches the movement with it.)
                    // But movements stay in their order, for the last one is the one that counts.
                    let i = others.firstIndex { ($0["set"]?["slowMotion"] ?? $0["set"]?["speed"]) != nil } ?? others.count
                    let isBefore = { (n: Int) in n < i || others[n]["motion"]?.text.flatMap { PresetRegistry.shared.motion($0) }?.whole == true }
                    ops = others.indices.filter(isBefore).map { others[$0] } + ops + others.indices.filter { !isBefore($0) }.map { others[$0] }
                    return
                }
                // “More zoom” is more than the zoom that is there.
                if op == "apply_motion", let b = p.boost, b.much == .more, let m = o["motion"]?.text.flatMap({ PresetRegistry.shared.motion($0) }), case let there = fit.compactMap({ k in amount(m, k).map { (k, $0) } }), !there.isEmpty {
                    for (k, now) in there {
                        var q = p
                        q.forget()
                        let v = min(1000, (now * (b.bit ? 1.3 : 1.7) * 100).rounded())
                        q.take(v)
                        send(op, [k], q.ops.first { $0["motion"] == o["motion"] }?.filter { $0.key != "op" } ?? o)
                        note(i, q, k, new: true)
                    }
                    let rest = fit.filter { k in !there.contains { $0.0.id == k.id } }
                    return rest.isEmpty ? () : put(i, o.merging(["op": .string(op)]) { $1 }, rest)
                }
                // (Coming and going take half of a clip at most.)
                if let long = o["duration"]?.double, let m = o["motion"]?.text.flatMap({ PresetRegistry.shared.motion($0) }), !m.whole, let most = fit.map({ $0.duration * (m.group == .emphasis ? 1 : 0.5) }).min(), most < long {
                    o["duration"] = .number(most)
                    p.said = p.said.map { $0.id == "duration" ? ("duration", "a duration of \(Show.seconds(most))") : $0 }
                }
                // (A sound fades with its volume when nothing else is moved with it.)
                let sounds = op == "apply_motion" ? fit.filter { $0.kind == .audio } : [], pictures = fit.filter { k in !sounds.contains { $0.id == k.id } }
                if !pictures.isEmpty { send(op, pictures, o) }
                sounds.forEach { send(op, [$0], o) }
                let on = Plan.ids(all ? [] : fit)
                if op == "apply_motion", MotionWords.isBareFade(p.words) { call.warn("“\(p.words)” was read as Fade In, at the start. For a fade at the end: \(Show.call("apply_motion", ["clip": on, "motion": "fade out"])).") }
                if op == "apply_motion", let (from, to) = MotionWords.unclear(p.words) { call.warn("“\(p.words)” was read as “\(from)”: it comes in from there. To send it off there at its end: \(Show.call("apply_motion", ["clip": on, "motion": .string(to)])).") }
            }
            for k in fit { note(i, p, k, new: true) }
        }

        /// Where the effect is, what was said about it changes that one: a second one would lie over it, and the first could still be seen.
        private func effect(_ i: Int, _ o: [String: JSON], _ fit: [Clip]) {
            guard var d = o["effect"]?.text.flatMap({ EffectRegistry.shared[$0] }) else { return }
            // (Bars and the display of a camera lie over all of them once.)
            let small = ["cinemaBars", "viewfinder"].contains(d.id) ? [] : fit.filter { Effects.isSmall($0, for: d, beside: fit) }, fit = fit.filter { k in !small.contains { $0.id == k.id } }
            if !small.isEmpty { call.warn("\(d.name) is a frame for whole pictures, so \(Finder.some(small)) didn't get it.") }
            var p = parts[i], new = o
            // A sound gets what goes by that name for the ear, and that has settings of its own.
            if fit.allSatisfy({ $0.kind == .audio }), let s = Plan.heard(p.words, d) {
                var usual = Style.effect(d), own = Style.effect(s)
                own.words = p.words
                if let a = p.asked { if a.much == .more { usual.want(a); own.want(a) } else { usual.take(a); own.take(a) } }
                let odd = p.said.filter { x in !usual.said.contains { $0.id == x.id } }.map(\.text)
                if !odd.isEmpty { call.warn("\(Read.list(odd)) \(odd.count == 1 ? "is" : "are") about \(d.name), which is for pictures. \(Finder.some(fit)) \(fit.count == 1 ? "has" : "have") the sound effect \(s.name)\(own.said.isEmpty ? " as it comes" : "").") }
                (p, d, new) = (own, s, own.ops[0].filter { $0.key != "op" })
                new["preset"] = [p.words, d.id, o["effect"]?.text ?? ""].lazy.compactMap { n in s.presets.first { Easing.key($0.name) == Easing.key(n) } }.first.map { .string($0.name) }
                parts[i] = p
            }
            // Bars and the display of a camera lie over several clips once.
            if fit.count > 1, ["cinemaBars", "viewfinder"].contains(d.id), let k = over([d.id]).first, k.start < from + f.comp.frame, k.end > to - f.comp.frame, let e = there(d.id, k) {
                let (q, new) = change(p, o, e, d, k)
                return fit.forEach { note(i, q, $0, new: new) }
            }
            var lack: [Clip] = [], strong: [(clip: Clip, effect: String, set: [String: JSON])] = []
            for k in fit {
                let e = there(d.id, k)
                if let e { let (q, new) = change(p, o, e, d, k); note(i, q, k, new: new) } else { lack.append(k); note(i, p, k, new: true) }
                guard let b = p.boost else { continue }
                // “More moody” where there is only a vignette, or nothing yet, is as it comes.
                if b.much == .more, e == nil || p.def == nil && p.look != nil && look(k) != p.look { ask(i, k, true); continue }
                if p.def != nil { ask(i, k, (e?.params["mix"]?.value.number ?? 100) < 100); continue }
                // One of several effects has a setting of its own for that.
                let m = more(b, d.id, [:], e)
                ask(i, k, m != nil)
                guard let m, let j = came[i].firstIndex(where: { $0.clip.id == k.id }) else { continue }
                if m.new { strong.append((k, e.flatMap { $0.id.isEmpty ? nil : $0.id } ?? d.id, m.set)) }
                if !came[i][j].text.hasSuffix(Plan.stronger(b)) { came[i][j].text += ", \(Plan.stronger(b))" }
                came[i][j].new = came[i][j].new || m.new
            }
            defer { for s in strong { send("set_effect", [s.clip], ["effect": .string(s.effect), "settings": .object(s.set)]) } }
            if lack.isEmpty { return }
            send("add_effect", lack, new)
            for k in lack { on[k.id, default: []].append(Effect(id: "", type: d.id, params: (o["settings"]?.object ?? [:]).compactMapValues { $0.double.map { Prop(.number($0)) } })) }
        }

        /// “VHS” for the ear is the wobble of a tape.
        private static func heard(_ words: String, _ d: EffectDef) -> EffectDef? { [words, d.id].lazy.compactMap { Words.known($0, [.audio]) ?? Words.preset($0, [.audio]) }.first }

        private func there(_ type: ID, _ k: Clip) -> Effect? { (on[k.id] ?? k.effects).last { $0.type == type && $0.enabled && $0.mask == nil } }

        /// The settings that were spoken of, on an effect that is there. More and less are meant from what it has.
        private func change(_ p: Part, _ o: [String: JSON], _ e: Effect, _ d: EffectDef, _ k: Clip) -> (Part, new: Bool) {
            guard p.def != nil else { return (p, false) }
            var q = p
            if let b = p.boost {
                q.forget()
                if let s = d.param("mix"), let now = e.params["mix"]?.value.number, now < 100 { q.set(s, b.much == .more ? Style.amount(s, .more, now: now, bit: b.bit) : 100) }
            } else if let b = p.asked, b.much == .more, let main = p.strength, main.id != "mix", p.than[main.id] != nil, let s = d.param("mix"), let now = e.params["mix"]?.value.number, now < 100 {
                // More of what shows only in part shows more of it.
                q.forget(main)
                q.set(s, Style.amount(s, .more, now: now, bit: b.bit))
            }
            q.count(from: e.params, d)
            let s = q.ops[0]["settings"]?.object ?? [:], ready = o["preset"]?.text.flatMap { n in d.presets.first { $0.name == n } }
            func now(_ id: ID) -> Value? { e.params[id]?.value ?? d.param(id)?.def }
            // (With a preset every setting is what that says.)
            let isReady = ready.map { r in d.params.allSatisfy { s[$0.id] != nil || now($0.id) == (r.values[$0.id] ?? $0.def) } } ?? true
            if isReady, s.allSatisfy({ n, v in v.double.map { now(n)?.number == $0 } ?? (now(n).map { JSON.from($0) } == v) }) { return (q, false) }
            var more: [String: JSON] = ["effect": .string(e.id.isEmpty ? d.id : e.id)]
            if !s.isEmpty { more["settings"] = .object(s) }
            more["preset"] = o["preset"]
            send("set_effect", [k], more)
            if let j = on[k.id]?.lastIndex(where: { $0.id == e.id && $0.type == e.type }) { on[k.id]?[j].params.merge(s.compactMapValues { $0.double.map { Prop(.number($0)) } }) { $1 } }
            return (q, true)
        }

        private func stack(_ i: Int, _ o: [String: JSON], _ fit: [Clip]) {
            guard let s = o["stack"]?.text.flatMap({ PresetRegistry.shared.stack($0) }) else { return }
            // The bars of the cinema leave a strip of a picture that isn't wide.
            let tall = f.comp.width * 2 < f.comp.height * 3, want = s.effects.filter { !out.contains($0.type) && !(tall && $0.type == "cinemaBars") }
            var new: [Clip] = [], p = parts[i], strong: [(clip: Clip, effect: String, set: [String: JSON])] = [], weak: [Clip] = [], odd: [(clip: Clip, effect: String)] = []
            func isSmall(_ k: Clip, _ type: ID, _ list: [Clip]) -> Bool { Effects.isSmall(k, for: EffectRegistry.shared[type], beside: list) }
            if p.share != nil, want.contains(where: { $0.type == "cinemaBars" }) { p.said = p.said.map { ($0.id, $0.text + ", except for the bars") } }
            for k in fit {
                let had = self.had(s, k), lack = want.filter { e in !had.contains { $0.type == e.type } && !isSmall(k, e.type, fit) }
                if !lack.isEmpty { odd += want.filter { isSmall(k, $0.type, fit) }.compactMap { EffectRegistry.shared[$0.type] }.map { (k, $0.name) } }
                if had.isEmpty { new.append(k) } else { for e in lack { send("add_effect", [k], ["effect": .string(e.type), "settings": .object(e.params.mapValues(\.json))]) } }
                on[k.id, default: []] += lack.map { Effect(id: "", type: $0.type, params: $0.params.mapValues { Prop($0) }) }
                var q = p, isNew = !lack.isEmpty
                if let b = p.boost, b.much != .more || !had.isEmpty {
                    q.forget()
                    let all = want.compactMap { e in there(e.type, k).flatMap { now in more(b, e.type, e.params, now).map { (now, $0) } } }
                    for (e, m) in all where m.new { strong.append((k, e.id.isEmpty ? e.type : e.id, m.set)); isNew = true }
                    if !all.isEmpty { q.came = Plan.stronger(b) }
                    ask(i, k, !all.isEmpty)
                } else if p.share != nil { weak.append(k); isNew = true }
                note(i, q, k, new: isNew)
            }
            if !new.isEmpty {
                send("apply_stack", new, o)
                for e in s.effects {
                    // (Sent without the pictures, titles get the frames as well.)
                    let off = new.filter { k in !isSmall(k, e.type, new) && (isSmall(k, e.type, fit) || !want.contains { $0.type == e.type }) }
                    if !off.isEmpty { send("remove_effect", off, ["effect": .string(e.type)]) }
                }
            }
            // (With pictures beside them apply_stack says so itself.)
            let isTold = new.contains { ![.text, .shape].contains($0.kind) }
            Effects.leftOut(odd.filter { o in !isTold || !new.contains { $0.id == o.clip.id } }, call)
            for s in strong { send("set_effect", [s.clip], ["effect": .string(s.effect), "settings": .object(s.set)]) }
            if let share = p.share, !weak.isEmpty { for e in want where e.type != "cinemaBars" { if case let weak = weak.filter({ !isSmall($0, e.type, fit) }), !weak.isEmpty { send("set_effect", weak, ["effect": .string(e.type), "settings": ["mix": .number(share * (e.params["mix"]?.number ?? 100) / 100)]]) } } }
        }

        /// What a clip has of a stack: with its settings, and with others when something beside it is just as it comes, or when most of it is only weaker or stronger.
        private func had(_ s: EffectStack, _ k: Clip) -> [Effect] {
            let fx = (on[k.id] ?? []).filter { $0.enabled && $0.mask == nil }
            func same(_ e: (type: String, params: [String: Value]), but some: Set<ID> = []) -> Effect? {
                fx.last { f in f.type == e.type && Set(f.params.keys).union(e.params.keys).subtracting(some).allSatisfy { f.params[$0] == e.params[$0].map { Prop($0) } } }
            }
            let much = s.effects.filter { e in EffectRegistry.shared[e.type].map { same(e, but: Set([Settings.main($0), Settings.whole($0)].compactMap { $0?.id } + ["mix"])) != nil } ?? false }.count
            return s.effects.contains { same($0) != nil } || much >= min(3, s.effects.count) ? s.effects.compactMap { e in same(e) ?? fx.last { $0.type == e.type } } : []
        }

        /// Clips over this stretch that show one of these.
        private func over(_ types: Set<ID>) -> [Clip] { f.comp.clips.filter { k in k.enabled && k.start < to - f.comp.frame && k.end > from + f.comp.frame && k.effects.contains { types.contains($0.type) && $0.enabled } && [.adjustment, .solid].contains(k.kind) } }

        /// What is locked has to be unlocked before that.
        private func way(_ list: [Clip], _ call: String) -> String {
            let shut = list.filter(f.comp.isLocked)
            return shut.isEmpty ? call : "\(f.unlock(shut)), then \(call)"
        }
        private func stay(_ shut: [Clip]) {
            let one = shut.count == 1
            call.warn("\(Finder.some(shut)) \(one ? "is" : "are") locked and stayed as \(one ? "it was" : "they were"). To unlock \(one ? "it" : "them"): \(f.unlock(shut)).")
        }

        private func overlay(_ i: Int, _ o: [String: JSON]) {
            guard let d = o["generator"]?.text.flatMap({ EffectRegistry.shared[$0] }) else { return }
            let boost = parts[i].boost, single = parts[i].def != nil
            let ready = o["preset"]?.text.flatMap { n in d.presets.first { $0.name == n } }?.values ?? [:], old = over([d.id])
            let whole = old.filter { $0.start < from + f.comp.frame && $0.end > to - f.comp.frame }, same = whole.first { k in ready.allSatisfy { there(d.id, k)?.params[$0.key]?.value == $0.value } }
            // “Heavy snow” is the snow that is there, only heavier, when nobody has changed anything about that.
            if let k = same ?? whole.first(where: { k in !f.comp.isLocked(k) && there(d.id, k).map { Effects.isAsItCame($0, d) } ?? false }), let e = there(d.id, k) {
                var q = parts[i], new = false
                if !f.comp.isLocked(k) {
                    (q, new) = change(q, same == nil ? o : o.filter { $0.key != "preset" }, e, d, k)
                    if let boost {
                        let m = single ? nil : more(boost, d.id, ready, e)
                        if let m { q.came = Plan.stronger(boost); if m.new { new = true; send("set_effect", [k], ["effect": .string(e.id.isEmpty ? d.id : e.id), "settings": .object(m.set)]) } }
                        clips.forEach { ask(i, $0, m != nil || single && (e.params["mix"]?.value.number ?? 100) < 100) }
                    }
                } else if !q.than.isEmpty || !q.said.isEmpty || boost != nil { q.said = []; stay([k]) }
                return clips.forEach { note(i, q, $0, new: new) }
            }
            if !old.isEmpty { call.warn("\(Finder.some(old)) \(old.count == 1 ? "lies" : "lie") there as well. To take \(old.count == 1 ? "it" : "them") out: \(way(old, Show.call("delete_clips", ["clip": Plan.ids(old)]))).") }
            var o = o
            o["at"] = .number(from)
            o["how"] = "connect"
            // (Slowed down in the same breath the clip is longer than it is now.)
            if parts.contains(where: { $0.kind == .turn && $0.ops[0]["set"]?["mirrored"] == nil }), let z = clips.max(by: { $0.end < $1.end }) { o["end"] = .string("end of \(z.id)") } else { o["duration"] = .number(to - from) }
            var q = parts[i]
            if let boost, boost.much != .more {
                let m = single ? nil : more(boost, d.id, ready, nil)
                if let m { q.came = Plan.stronger(boost); o["settings"] = .object((o["settings"]?.object ?? [:]).merging(m.set) { $1 }) }
                clips.forEach { ask(i, $0, m != nil) }
            }
            send("add_generator", [], o)
            clips.forEach { note(i, q, $0, new: true) }
        }

        // MARK: Colors

        /// The name of the look a clip has.
        private func look(_ k: Clip) -> String? { there(ChimeraFX.effect, k)?.params["look"].flatMap { (try? JSON.parse($0.value.text))?["name"]?.text } }

        /// A clip has one look, and the next would take its place. So all that is said about its colors changes one: the first that isn't only a word for colors,
        /// and where a clip has one and only such words came, that one.
        private func colors(_ fit: [Clip]) {
            let list = parts.indices.filter { parts[$0].look != nil || parts[$0].kind == .grade }, looks = list.filter { parts[$0].look != nil }
            let main = looks.first { parts[$0].tone == nil } ?? looks.first, name = main.flatMap { parts[$0].look }
            var left: [Int] = []
            for i in looks where i != main && parts[i].tone == nil {
                let n = parts[i].look ?? ""
                // (“Vintage, old postcard” is one look with two names.)
                if let main, n == name { parts[main].also.append(parts[i].words) } else if fit.contains(where: \.kind.isVisual) { call.warn("A clip has one look, so “\(n)” was left out. To have it instead: \(Show.call("apply_look", ["clip": Plan.ids(all ? [] : fit), "look": .string(n)])).") }
                left.append(i)
            }
            var groups: [(main: Bool, was: String?, clips: [Clip])] = []
            for k in fit {
                let was = look(k), stays = was != nil && was != name && main.map { parts[$0].tone != nil } ?? true
                if let i = groups.firstIndex(where: { $0.main != stays && $0.was == was }) { groups[i].clips.append(k) } else { groups.append((!stays, was, [k])) }
            }
            for g in groups {
                var sum: [String: Double] = [:], by: [String: Int] = [:], more: Set<String> = []
                if g.main, let main {
                    var o = parts[main].ops.first { $0["look"] != nil } ?? [:]
                    o["op"] = nil
                    let has = g.was == name, boost = parts[main].boost.flatMap { has || $0.much != .more ? $0 : nil }
                    var p = parts[main], own: [String: [Clip]] = [:]
                    if let boost {
                        p.forget()
                        (o["strength"], p.asked) = (nil, boost)
                        // “Very warm” is warm and warmer than that.
                        if let t = p.tone {
                            for (n, v) in t.ops[0] {
                                guard let v = v.double else { continue }
                                func part(_ j: String?) -> Double? { j.flatMap { try? JSON.parse($0) }.map { ChimeraFX.amount(of: n, in: $0) } }
                                let usual = part(Words.look(name ?? "")?.json) ?? 0, now = has ? part(there(ChimeraFX.effect, g.clips[0])?.params["look"]?.value.text) ?? usual : usual
                                let d = boost.much == .more ? v * (boost.bit ? 0.5 : 1) : usual + v - now
                                if d * v > abs(v) / 2 { sum[n, default: 0] += d.rounded(); more.insert(n) }
                            }
                            p.came = t.name
                        } else {
                            // Any other look can't be more than whole.
                            for k in g.clips {
                                let s = ParamSpec.percent("strength", "", 100, 0...100), v = has ? there(ChimeraFX.effect, k)?.params["strength"]?.value.number ?? 100 : 100
                                ask(main, k, v < 100)
                                if v < 100 { own[Style.even(s, boost.much == .more ? Style.amount(s, .more, now: v, bit: boost.bit) : 100).short, default: []].append(k) }
                            }
                        }
                    }
                    if has { o["look"] = nil }
                    // (What it has already is no change.)
                    if has, let v = o["strength"]?.double, g.clips.allSatisfy({ abs((there(ChimeraFX.effect, $0)?.params["strength"]?.value.number ?? 100) - v) < 0.5 }) { o["strength"] = nil }
                    if !o.isEmpty { send("apply_look", g.clips, o) }
                    if !has { for k in g.clips { worn[k.id] = Words.look(name ?? "")?.json } }
                    for (v, list) in own.sorted(by: { $0.key < $1.key }) { send("apply_look", list, ["strength": .number(Double(v) ?? 100)]) }
                    for k in g.clips {
                        var q = p
                        let v = own.first { $0.value.contains { $0.id == k.id } }?.key
                        if let v { q.said.append(("mix", "strength \(v)%")) }
                        came[main].append((k, Style.what(q) + (has ? "" : g.was.map { " in place of \($0 == "Grade" ? "its grade" : "“\($0)”")" } ?? ""), !o.isEmpty || !sum.isEmpty || v != nil))
                    }
                }
                for i in list where !left.contains(i) && !(g.main && i == main) {
                    if parts[i].isValue, let (n, v) = parts[i].ops[0].first(where: { $0.value.double != nil }) {
                        // A value is one, however often it is sent.
                        let lack = g.clips.filter { k in g.main && g.was != name || (there(ChimeraFX.effect, k)?.params["look"].flatMap { try? JSON.parse($0.value.text) }.map { abs(ChimeraFX.amount(of: n, in: $0) - (v.double ?? 0)) > 0.5 } ?? true) }
                        if !lack.isEmpty { send("apply_look", lack, [n: Effects.exact(v)]) }
                        for k in g.clips { came[i].append((k, Style.what(parts[i]), lack.contains { $0.id == k.id })) }
                        more.insert(n)
                        continue
                    }
                    let p = parts[i].tone ?? parts[i], times = parts[i].boost.map { $0.much == .more ? 1 : $0.much == .twice ? 2 : 1.7 } ?? 1
                    for (n, v) in p.ops[0] {
                        guard let v = v.double.map({ $0 * times }) else { continue }
                        // The later one of two opposites counts.
                        if let old = sum[n], old * v < 0, let j = by[n] { call.warn("“\(parts[j].words)” and “\(parts[i].words)” are opposites, so only the second was done."); came[j].removeAll { c in g.clips.contains { $0.id == c.clip.id } }; sum[n] = v } else { sum[n, default: 0] += v }
                        by[n] = i
                        if !parts[i].isState { more.insert(n) }
                    }
                    for k in g.clips { came[i].append((k, Style.what(p), true)) }
                }
                // (What is as warm already as “warm” makes it isn't made warmer by saying so again.)
                func value(_ n: String, _ j: String?) -> Double { j.flatMap { try? JSON.parse($0) }.map { ChimeraFX.amount(of: n, in: $0) } ?? 0 }
                let plain = LookStore.shared.all.first { $0.name == (g.main ? name : g.was) }?.json
                var adds: [(amounts: [String: Double], clips: [Clip])] = []
                for k in g.clips {
                    let old = g.main && g.was != name ? plain : there(ChimeraFX.effect, k)?.params["look"]?.value.text
                    let own = sum.reduce(into: [String: Double]()) { l, s in
                        let d = more.contains(s.key) ? s.value : (value(s.key, plain) + s.value).clamped(-100, 100) - value(s.key, old)
                        if d * s.value > 0, abs(d) > 0.5 { l[s.key] = d }
                    }
                    if let i = adds.firstIndex(where: { $0.amounts == own }) { adds[i].clips.append(k) } else { adds.append((own, [k])) }
                    for i in list where i != main || !g.main {
                        guard !parts[i].isValue, let j = came[i].firstIndex(where: { $0.clip.id == k.id && $0.new }), let p = parts[i].tone ?? parts[i] as Part?, !p.ops[0].contains(where: { own[$0.key] != nil }) else { continue }
                        came[i][j] = (k, ([p.words] + p.also).joined(separator: " and "), false)
                    }
                }
                for a in adds where !a.amounts.isEmpty { send("apply_look", a.clips, a.amounts.mapValues { .string(($0 < 0 ? "-=" : "+=") + "\(abs($0).tidy)%") }) }
                if !g.main, let was = g.was, let main, let n = name, came[main].contains(where: { $0.clip.id == g.clips[0].id && $0.new }) { call.warn("\(Finder.some(g.clips)) \(g.clips.count == 1 ? "keeps its" : "keep their") \(was == "Grade" ? "grade" : "look “\(was)”"), and “\(parts[main].words)” changes it. To have “\(n)” instead: \(Show.call("apply_look", ["clip": Plan.ids(g.clips), "look": .string(n)])).") }
            }
            for i in left { if let p = parts[i].leaving(out: [], look: true) { parts[i] = p } else { parts[i].ops = [] } }
        }

        // MARK: Taking off

        private func off(_ old: [Effect], _ k: Clip) {
            send("remove_effect", [k], ["effect": .list(old.map(\.id))])
            gone += old.map { (clips.count == 1 ? Show.named($0, k) : k.called($0), k) }
        }

        /// The size a zoom starts from on this clip, or ends at when it goes out, and which part of that it usually adds.
        private func far(_ m: MotionPreset, _ k: Clip) -> (size: Double, by: Double) {
            // (A title moves as a whole.)
            let title = Titles.parts(k.id, f.comp), size = Sizing.natural(k, f.project, f.comp)
            var one = Carrier.of(title) ?? Titles.asOne(k, f.comp)
            if !title.isEmpty, !Carrier.isOne(one) { one.props["scale"] = nil }
            MotionPreset.remove(m.group, from: &one, comp: f.comp, size: size)
            let scale = one.prop("scale")
            one.props["scale"] = nil
            m.apply(&one, MotionPreset.Context(comp: f.comp, size: size, duration: one.duration))
            let ends = (one.props["scale"]?.keys ?? []).map(\.v.point.x)
            return (scale.keys.isEmpty ? max(1, abs(scale.value.point.x)) : 100, (ends.max() ?? 100) / (ends.min() ?? 100) - 1)
        }

        /// How strong this movement is on a clip that has it: 1 is as it comes. nil when the clip moves in another way or not at all.
        private func amount(_ m: MotionPreset, _ k: Clip) -> Double? {
            let size = Sizing.natural(k, f.project, f.comp)
            guard let now = MotionPreset.applied(m.group, to: k, comp: f.comp, size: size), now.preset.id == m.id else { return nil }
            var bare = k
            MotionPreset.remove(m.group, from: &bare, comp: f.comp, size: size)
            var one = bare
            m.apply(&one, MotionPreset.Context(comp: f.comp, size: size, duration: now.duration))
            // (What else moves on the clip isn't this movement.)
            let own = one.props.keys.filter { one.props[$0] != bare.props[$0] }
            func way(_ k: Clip) -> Double {
                own.reduce(0) { sum, id in
                    guard let a = k.props[id]?.keys.first?.v, let z = k.props[id]?.keys.last?.v else { return sum }
                    return sum + abs(z.number - a.number) + abs(z.point.x - a.point.x) + abs(z.point.y - a.point.y)
                }
            }
            return way(one) > 0 && way(k) > 0 ? way(k) / way(one) : 1
        }

        /// What was to be left out goes, and what was to be less gets weaker. A clip of its own and a movement stay, and the call for them is told.
        private func leave(_ w: Part) {
            let on = Plan.ids(all ? [] : clips)
            var weak: [(clip: Clip, text: String, new: Bool)] = []
            defer { if !weak.isEmpty { came.append(weak) } }
            func mine(_ k: Clip) -> [Effect] {
                let fx = self.on[k.id] ?? []
                if w.kind == .stack { return w.ops[0]["stack"]?.text.flatMap { PresetRegistry.shared.stack($0) }.map { had($0, k) } ?? [] }
                if let l = w.look, look(k) != l { return [] }
                let types = Set(w.defs.map(\.id) + (k.kind == .audio ? w.defs.compactMap { Plan.heard(w.words, $0)?.id } : [])).union(w.look == nil ? [] : [ChimeraFX.effect])
                return fx.filter { types.contains($0.type) }
            }
            func weaker(_ e: Effect, _ k: Clip) {
                guard let how = w.less, let d = EffectRegistry.shared[e.type] else { return }
                var q = e.type == ChimeraFX.effect ? w : d.kind == .generator ? Style.overlay(d) : Style.effect(d)
                q.words = "less \(w.words)"
                if w.kind == .stack { q.kind = .stack }
                if e.type == ChimeraFX.effect {
                    let v = Style.even(ParamSpec.percent("strength", "", 100, 0...100), (e.params["strength"]?.value.number ?? 100) * (how.much == .half ? 0.5 : how.bit ? 0.7 : 0.4))
                    send("apply_look", [k], ["strength": .number(v)])
                    weak.append((k, "\(q.words) → the look \(w.look ?? "") with strength \(v.short)%", true))
                    return
                }
                q.take(how)
                let (p, new) = change(q, q.ops[0], e, d, k)
                if w.kind == .stack, let i = weak.firstIndex(where: { $0.clip.id == k.id }) { weak[i] = (k, "\(weak[i].text), \(Style.full(p))", weak[i].new || new) } else { weak.append((k, Style.what(p), new)) }
            }
            var found = false
            switch w.kind {
            case .effect, .stack, .look:
                for k in clips {
                    let fx = mine(k)
                    if fx.isEmpty { continue }
                    found = true
                    if w.less != nil { fx.forEach { weaker($0, k) }; continue }
                    let old = fx.filter { !$0.id.isEmpty }
                    if !old.isEmpty { off(old, k) }
                }
                // “Less noise” can be about the noise of a tape that is there.
                if !found, w.kind == .effect {
                    for k in clips {
                        for e in self.on[k.id] ?? [] where e.enabled && e.type != w.def?.id {
                            guard let d = EffectRegistry.shared[e.type], let s = Style.setting(Easing.key(w.words), d), (e.params[s.id]?.value ?? s.def).number > 0 else { continue }
                            var q = Style.effect(d)
                            q.words = "\(w.less == nil ? "no" : "less") \(w.words)"
                            q.set(s, 0, w.less ?? Dose(much: .none))
                            let (p, new) = change(q, q.ops[0], e, d, k)
                            weak.append((k, Style.what(p), new))
                            found = true
                        }
                    }
                }
                // “Noir without grain”: the look brings some itself, and stays without it.
                if w.kind == .effect, w.less == nil || !found, let n = w.def.flatMap({ Plan.within[$0.id] }) {
                    for k in clips {
                        guard let look = (worn[k.id] ?? there(ChimeraFX.effect, k)?.params["look"]?.value.text).flatMap({ try? JSON.parse($0) }), case let now = ChimeraFX.amount(of: n, in: look), abs(now) > 0.5 else { continue }
                        let v = w.less.map { (now * ($0.much == .half ? 0.5 : $0.bit ? 0.7 : 0.4)).rounded() } ?? 0, name = look["name"]?.text ?? "Grade"
                        send("apply_look", [k], [n: Effects.exact(.number(v))])
                        found = true
                        if let i = parts.firstIndex(where: { $0.look != nil && $0.lacks.contains(w.name) }), let j = came[i].firstIndex(where: { $0.clip.id == k.id }) { came[i][j].new = true; continue }
                        weak.append((k, "\(w.less == nil ? "no" : "less") \(w.words) → \(name == "Grade" ? "its grade" : "the look \(name)") \(w.less == nil ? "without \(n)" : "with \(n) \(v.short)%")", true))
                    }
                }
                // (“Replace” has taken it off with the rest.)
                if !found { found = clips.contains { k in k.effects.contains { e in w.defs.contains { $0.id == e.type } && self.on[k.id]?.contains { $0.id == e.id } == false } } }
                if !found, case let there = over(Set(w.defs.map(\.id))).filter({ k in !clips.contains { $0.id == k.id } }), let e = there.first?.effects.first(where: { e in w.defs.contains { $0.id == e.type } }) {
                    found = true
                    let one = there.count == 1, name = one ? Show.named(e, there[0]) : there[0].called(e)
                    call.warn("\(name) is on \(Finder.some(there)), which \(one ? "lies" : "lie") over it, and stayed. To take it off there: \(way(there, Show.call("remove_effect", ["clip": Plan.ids(there), "effect": .string(one ? e.id : e.type)]))).")
                }
            case .overlay:
                let there = over(Set(w.defs.map(\.id))), one = there.count == 1
                found = !there.isEmpty
                if w.less != nil {
                    for k in there where !f.comp.isLocked(k) { if let e = k.effects.first { weaker(e, k) } }
                    if case let shut = there.filter(f.comp.isLocked), !shut.isEmpty { stay(shut) }
                } else if found {
                    call.warn("\(Finder.some(there)) \(one ? "is a clip of its" : "are clips of their") own and stayed. To take \(one ? "it" : "them") out: \(way(there, Show.call("delete_clips", ["clip": Plan.ids(there)]))).")
                }
            case .motion:
                let cut = w.ops[0]["op"] == "add_transition"
                // “Less zoom” is a smaller move, where it is this one.
                if let how = w.less, let m = w.ops[0]["motion"]?.text.flatMap({ PresetRegistry.shared.motion($0) }) {
                    for k in clips {
                        guard let now = amount(m, k) else { continue }
                        var q = w
                        q.words = "less \(w.words)"
                        if Style.isGraded(m) { q.take((now * (how.much == .half ? 0.5 : how.bit ? 0.7 : 0.4) * 100).rounded()) } else { _ = q.take(fast: !m.whole) }
                        send("apply_motion", [k], q.ops[0].filter { $0.key != "op" })
                        weak.append((k, Style.what(q), true))
                        found = true
                    }
                }
                if found {} else if cut ? clips.contains(where: { $0.transitionIn != nil || $0.transitionOut != nil }) : clips.contains(where: { $0.props.values.contains { !$0.keys.isEmpty || $0.expression != nil } }) {
                    found = true
                    call.warn("A \(cut ? "transition" : "movement") stays with a style. To take \(cut ? "it" : "all movement") off: \(Show.call(cut ? "remove_transition" : "clear_animation", ["clip": on])).")
                }
            case .turn:
                // “Not mirrored” is done with the rest. “Less slow motion” is nearer to the normal speed.
                guard let how = w.less, let v = w.pace else { return }
                for k in clips where v < 1 ? k.speed < 1 : k.speed > 1 {
                    var q = w
                    q.words = "less \(w.words)"
                    q.play(pow(k.speed, how.bit ? 0.75 : 0.5))
                    send("set", [k], ["set": q.ops[0]["set"] ?? [:]])
                    weak.append((k, Style.what(q), true))
                    found = true
                }
            case .grade:
                guard let (n, v) = w.ops[0].first(where: { $0.value.double != nil }), let q = Style.part("grade \(n) \(-(v.double ?? 0))") else { return }
                found = true
                call.warn("“\(w.name)” was left out. For the opposite: \(Show.call("style", ["clip": on, "style": .string("a bit \(q.name)")])).")
            }
            let name = w.kind == .turn ? w.words : w.kind != .motion ? w.name : w.ops[0]["op"] == "add_transition" ? "transition" : "movement"
            if !found, !parts.contains(where: { $0.lacks.contains(w.name) }), !none.contains(name) { none.append(name) }
        }

        // MARK: The answer

        /// `long`: how long the video is now, when that changed.
        func answer(_ now: Comp, _ data: [String: JSON], _ long: String) -> CommandResult {
            // Clips that got the same are one sentence.
            let same = now.clips == f.comp.clips
            // (The new clip had no effect when it was made.)
            if first != nil { call.hush(to: call.warnings.filter { !$0.hasPrefix("An adjustment clip does nothing until") }) }
            var lines: [(clips: [Clip], new: Bool, text: [String])] = []
            /// Whether a clip is beside a cut with a transition.
            func isCut(_ k: Clip) -> Bool { now.clip(k.id).map { n in n.transitionIn != nil || n.transitionOut != nil || now.clips.contains { $0.lane == n.lane && $0.transitionIn != nil && abs($0.start - n.end) < now.frame } } ?? false }
            /// What this part set on the clip is as it was.
            func isSame(_ p: Part?, _ k: Clip) -> Bool {
                guard let p, p.ops.count == 1, p.ops[0]["op"] == "set", let set = p.ops[0]["set"]?.object, let n = now.clip(k.id) else { return false }
                return set.keys.allSatisfy { ClipProps.spec($0, k.kind) != nil && n.prop($0) == k.prop($0) } || set["gradient"] != nil && n.prop("color") == k.prop("color") && n.prop("fill2") == k.prop("fill2")
            }
            for (i, all) in came.enumerated() {
                // (A crossfade for all of it isn't on the texts.)
                let part = i < parts.count && parts[i].ops.first?["op"] == "add_transition" && all.contains { isCut($0.clip) } ? all.filter { isCut($0.clip) } : all
                var own: [(text: String, new: Bool, clips: [Clip])] = []
                for c in part { let new = c.new && !same && !isSame(i < parts.count ? parts[i] : nil, c.clip); if let i = own.firstIndex(where: { $0.text == c.text && $0.new == new }) { own[i].clips.append(c.clip) } else { own.append((c.text, new, [c.clip])) } }
                for o in own { if let i = lines.firstIndex(where: { $0.new == o.new && $0.clips.map(\.id) == o.clips.map(\.id) }) { lines[i].text.append(o.text) } else { lines.append((o.clips, o.new, [o.text])) } }
            }
            let meant = clips.filter { k in lines.contains { $0.clips.contains { $0.id == k.id } } || gone.contains { $0.clip.id == k.id } }, ids = JSON.list((meant.isEmpty ? clips : meant).map(\.id)), data = data.merging(["clips": ids]) { a, _ in a }
            let lack = none.isEmpty ? "" : " There was no \(Read.list(none, "or")) to take off."
            if same {
                if lines.isEmpty { return CommandResult("Nothing was changed\(none.isEmpty ? "" : ": \(clips.count > 4 ? "none of these \(clips.count) clips has" : clips.count == 1 ? "\(Finder.some(clips)) has no" : "\(Finder.some(clips)) have no") \(Read.list(none, "or"))").", data: .object(data)) }
                return CommandResult("Nothing was changed: \(lines.map { "\(Finder.some($0.clips)) \($0.clips.count == 1 ? "has" : "have") all of that already: \($0.text.joined(separator: "; "))" }.joined(separator: "; ")).\(lack)", data: .object(data))
            }
            var text = lines.filter(\.new).map { "\(Finder.some($0.clips)): \($0.text.joined(separator: "; "))." } + lines.filter { !$0.new }.map { "Already on \(Finder.some($0.clips)): \($0.text.joined(separator: "; "))." }
            if !gone.isEmpty {
                let names = gone.reduce(into: [String]()) { l, g in if !l.contains(g.name) { l.append(g.name) } }
                text.append("Taken off: \(names.map { n in clips.count == 1 ? n : "\(n) from \(Show.ids(gone.filter { $0.name == n }.map(\.clip.id)))" }.joined(separator: clips.count == 1 ? ", " : "; ")).")
            }
            let bare = clips.filter { $0.kind == .adjustment && !$0.effects.isEmpty && now.clip($0.id)?.effects.isEmpty == true }
            if !bare.isEmpty { call.warn("\(Finder.some(bare)) \(bare.count == 1 ? "has" : "have") no effect any more, so nothing of \(bare.count == 1 ? "it" : "them") can be seen. To take \(bare.count == 1 ? "it" : "them") out: \(Show.call("delete_clips", ["clip": Plan.ids(bare)])).") }
            // (The steps have said what they made, and nobody sees their answers.)
            let old = Set(f.comp.clips.flatMap { [$0.id] + $0.effects.map(\.id) }), above = now.clips.filter { !old.contains($0.id) }
            let fx = clips.map { k in (clip: k.id, ids: now.clip(k.id)?.effects.map(\.id).filter { !old.contains($0) } ?? []) }.filter { !$0.ids.isEmpty }
            let made = [fx.isEmpty ? nil : "the effect\(fx.count == 1 && fx[0].ids.count == 1 ? "" : "s") \(Show.made(fx))", above.isEmpty ? nil : Finder.some(above)].compactMap { $0 }
            return CommandResult(text.joined(separator: " ") + (made.isEmpty ? "" : " New: \(made.joined(separator: " and ")).") + lack + long, data: .object(data))
        }
    }

    /// Every phrase of the table with what it stands for, for a test that all of it exists.
    static var all: [(line: String, parts: Int, wanted: Int)] {
        meanings.split(separator: "\n").map { l in
            let made = l.split(separator: ":")[0].trimmingCharacters(in: .whitespaces).components(separatedBy: " + ")
            return (String(l), made.compactMap(part).count, made.count)
        }
    }
}
