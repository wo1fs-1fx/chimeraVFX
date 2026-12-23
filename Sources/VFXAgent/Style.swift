import Foundation
import VFXCore
import VFXRender

/// A style in plain words, turned into what the library has for it: "old camcorder, slow push in, a bit warmer, snow". So nobody has to
/// know the library's names to give a picture a look, small models above all.
enum Style {
    enum Kind: String { case effect, stack, look, grade, motion, overlay, turn }

    /// One thing that was asked for, and the commands that do it.
    struct Part {
        /// As it was said.
        var words: String
        let kind: Kind
        /// What people read: “VHS Tape”
        let name: String
        /// Without the clips they are for.
        var ops: [[String: JSON]]
        /// An everyday word, which in a longer text may be about something else: “snow”, “party”.
        var isCommon = false

        /// What it is made of.
        private var defs: [EffectDef] {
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
        look Golden Reel + effect filmGrain: film, film look, filmic, analog, analogue, 35mm, kodak, film photo, shot on film, on film
        look Old Postcard + effect filmGrain: vintage, nostalgic, nostalgia, 70s, 1970s, seventies, aged, old
        stack Found Postcard: old photo, old photograph, old picture, antique, antique photo
        effect vhs: 80s, 1980s, eighties, retro, videotape
        effect camcorder: 90s, 1990s, nineties, home video, old home video, old video
        effect homeMovie: 50s, 60s, 1950s, 1960s, fifties, sixties, old home movie
        stack Silent Movie: 20s, 1920s, twenties, silent film, silent movie, old movie, charlie chaplin
        stack Mall Photo Booth 2003: 2000s, early 2000s, y2k, 2003, early 00s, 00s
        stack After School TV: music video, 2000s music video, y2k music video
        look Hard Shadow + effect filmGrain: noir, film noir, detective movie
        look Midnight Blue + effect vignette: moody, dark and moody, gloomy, mysterious, gritty
        look After the Rain + effect filmGrain + effect vignette + effect flicker: horror, scary, creepy, spooky, haunted, halloween, horror movie
        effect dayForNight: night, at night, nighttime, night time, moonlight
        stack Neon Noir: cyberpunk, blade runner, futuristic
        stack Dream Diary: dreamy, dream, dreamlike, ethereal, memory, flashback, fairy tale, fairytale, magical
        look Blush + effect softFocus: romantic, wedding, soft and romantic
        look Blush: pastel colors, pastel tones, pastel colours, soft colors, wes anderson, cute, kawaii
        look Carnival: vivid, vibrant, colorful, colourful, punchy, pop, bold colors, bright colors, strong colors
        look Honey Hour: warm, cozy, cosy, autumn, warm colors, warm tones, warm colours
        look Glacier: cold, icy, frosty, winter, cold colors, cold tones
        look North Light: cool colors, cool tones, cool colours, blue, bluish
        look Faded Denim: faded, washed out, matte, faded colors
        look After the Rain: muted, muted colors, desaturated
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
        effect toyBricks: lego, legos, lego bricks
        effect blocks3d: minecraft, voxel, voxels
        effect pocketConsole: gameboy, game boy
        effect dither: dithered, dithering, 1 bit
        effect homeComputer: commodore 64, c64, ms dos, old computer
        effect terminalFeed: hacker, hacker terminal
        effect duotone + effect crt: vaporwave, synthwave, retrowave, outrun
        effect thermal: predator, heat camera
        effect autoEnhance: enhance, enhanced, better, nicer, improve, improved, professional, clean, crisp, better colors, fix the colors, fix the lighting
        effect cutout: without background, no background, without the background, transparent background, remove the background, remove its background, cut out, background removed
        effect backgroundBlur: blur the background, blurred background, blurry background, background blur, blur background, out of focus background, portrait mode, portrait mode blur
        effect bling: sparkly, sparkles, sparkling, glittering
        effect shake: shake, shaking, shaky
        effect sharpen: sharper, crisper, less blurry
        effect softFocus: softer, soft, soft light
        effect filmGrain: grainier, more grain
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
        turn half the speed and twice as long: slow motion, slow mo, slowmo, slowed, slowed down, half speed
        turn twice the speed and half as long: fast motion, sped up, double speed, twice as fast
        turn backwards: backwards, backward, reversed, in reverse, reverse
        grade exposure 30: brighter, lighter, bright, more light
        grade exposure -30: darker, dark, dimmer, less bright, less light
        grade temperature 35: warmer
        grade temperature -35: cooler, colder, less warm
        grade contrast 35: more contrast, contrasty, high contrast, higher contrast, stronger contrast
        grade contrast -30: less contrast, low contrast, lower contrast, flatter
        grade saturation 40: more colorful, more colourful, more saturated, more saturation, more color, more colour, more vivid
        grade saturation -40: less colorful, less colourful, less saturated, less saturation, less color, less colour
        motion Slow Push In: push in, zoom in, slow zoom in, slow zoom, zoom, zooming, zooming in, zooms in, slowly zoom in, slowly zooming in, dolly in, move closer, moves closer, moving closer, push
        motion Slow Pull Out: pull out, zoom out, slow zoom out, zooming out, zooms out, slowly zoom out, pull back, pulls back, pulling back, dolly out
        motion Pan Right: pan, panning, slow pan, camera pan, pan across, panning right, slow pan right, pan to the right, slow pan to the right, pans right, left to right, from left to right
        motion Pan Left: panning left, slow pan left, pan to the left, slow pan to the left, pans left, right to left, from right to left
        motion Pan Up: tilt up, panning up, slow pan up, slow tilt up
        motion Pan Down: tilt down, panning down, slow pan down, slow tilt down
        motion Drift: drift, drifting, slow movement, gentle movement, subtle movement, slight movement, slow motion camera, alive
        motion Parallax Float: parallax, 3d, 3d effect, 3d movement, depth, 3d photo
        motion Handheld: handheld, hand held, handheld camera, shaky cam, shaky camera, wobbly camera
        motion Float: floating, hover, hovering
        motion Sway: swaying, swing, swinging, rocking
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
        trip flash strobe lightning sparks fireworks lasers beauty retouch projector canvas chalk melt tunnel page spotlight flicker haze bloom fax receipt scatter bulge fan high low flat matte bars strip
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Words around a style that show it is meant as one.
    private static let after: Set<String> = ["look", "looks", "looking", "effect", "effects", "style", "styled", "filter", "vibe", "vibes", "feel", "feeling", "aesthetic", "overlay", "grade", "grading", "mood", "tones", "colors", "colours", "version", "ish"]
    private static let before: Set<String> = ["add", "adding", "into", "like", "as", "apply", "look", "looks", "looking", "feel", "feels", "style", "more", "much", "bit", "slightly", "little", "effect", "lots"]
    /// What a style can be on, or be named after.
    private static let things: Set<String> = ["clip", "clips", "video", "videos", "photo", "photos", "picture", "pictures", "pic", "pics", "image", "images", "footage", "shot", "shots", "song", "track", "music", "montage", "movie", "trip", "folder", "scene", "project"]
    private static let few: Set<String> = ["bit", "little", "slightly", "slight", "subtle", "subtly", "gentle", "gently", "touch", "hint", "lightly", "faint", "mild", "mildly", "light", "soft"]
    private static let many: Set<String> = ["very", "really", "super", "extremely", "extreme", "much", "strong", "strongly", "heavy", "heavily", "intense", "lots", "lot", "way"]
    private static let not: Set<String> = ["no", "without", "not", "remove", "less", "minus", "dont", "drop", "lose", "never"]
    /// Behind a style these belong to it: a Wes Anderson movie, a pop art poster.
    private static let kinds: Set<String> = ["film", "movie", "painting", "drawing", "illustration", "sketch", "poster", "paper", "trailer", "memory", "dream", "light", "scene"]
    /// Between “make” and a style: make it, this whole picture, … warm.
    private static let what: Set<String> = things.union(few).union(many).union(["it", "this", "that", "these", "those", "them", "the", "my", "everything", "all", "whole", "look", "more", "so", "a"])
    /// Words that say nothing about the style.
    private static let filler: Set<String> = Set("""
        a an the it its this that these those them my your our of to in on at for with and or but then plus also please make makes made making give gives turn put get have has want would like can could be is are
        some something kind sort very really so too more most just all everything over under across through from into as by i me we you now new again same one nice good great cool slow slowly quick quickly fast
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
        return out
    }()

    /// "effect vhs", "grade exposure 30", "overlay petals/Autumn Leaves"
    private static func part(_ s: String) -> Part? {
        let w = s.split(separator: " ", maxSplits: 1).map(String.init)
        guard w.count == 2, let kind = Kind(rawValue: w[0]) else { return nil }
        switch kind {
        case .effect: return EffectRegistry.shared[w[1]].map(effect)
        case .overlay:
            let n = w[1].components(separatedBy: "/")
            guard let d = EffectRegistry.shared[n[0]] else { return nil }
            guard n.count > 1 else { return overlay(d) }
            return d.presets.first { $0.name == n[1] }.map { overlay(d, $0) }
        case .stack: return PresetRegistry.shared.stack(w[1]).map(stack)
        case .look: return Words.look(w[1]).map(look)
        case .motion: return PresetRegistry.shared.motion(w[1]).map(motion)
        case .turn:
            let ways: [String: JSON] = ["mirrored": ["flip": true], "upside down": ["rotation": 180], "backwards": ["reversed": true], "half the speed and twice as long": ["slowMotion": 0.5]]
            return Part(words: "", kind: .turn, name: w[1], ops: [["op": "set", "set": ways[w[1]] ?? ["speed": 2]]])
        case .grade:
            let v = w[1].split(separator: " ").map(String.init)
            guard v.count == 2, let n = Double(v[1]) else { return nil }
            let names = ["exposure": ("brighter", "darker"), "temperature": ("warmer", "cooler"), "contrast": ("more contrast", "less contrast"), "saturation": ("stronger colors", "weaker colors")]
            return names[v[0]].map { Part(words: "", kind: .grade, name: n > 0 ? $0.0 : $0.1, ops: [["op": "apply_look", v[0]: .number(n)]]) }
        }
    }

    private static func effect(_ d: EffectDef) -> Part { Part(words: "", kind: .effect, name: d.name, ops: [["op": "add_effect", "effect": .string(d.id)]]) }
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
        else if let d = Words.known(k, [.filter]), d.id != ChimeraFX.effect { p = effect(d) }
        else if let n = Words.allStacks.first(where: { $0.word == k })?.name, let s = r.stack(n) { p = stack(s) }
        else if let s = r.stacks.first(where: { Easing.key($0.name) == k }) { p = stack(s) }
        else if let l = Words.look(k) { p = look(l) }
        p?.isCommon = common.contains(k)
        return p
    }

    /// What comes nearest to words that are no name, by what the library says about its things. nil when that would be a guess.
    private static func nearest(_ words: String) -> Part? {
        let q = SearchWords(words), r = PresetRegistry.shared
        guard !q.isEmpty else { return nil }
        var hits: [(part: Part, score: Int)] = []
        if let h = EffectRegistry.shared.ranked(words, kinds: [.filter]).first { hits.append((effect(h.def), h.score)) }
        if let h = SearchText.ranked(r.stacks.map { ($0, SearchText($0)) }, q).first { hits.append((stack(h.item), h.fit.score)) }
        if let h = SearchText.ranked(LookStore.shared.all.map { ($0, SearchText($0.name, id: $0.id, groups: [$0.category])) }, q).first { hits.append((look(h.item), h.fit.score)) }
        // (“Upside down” is no pan down, and northern lights are no bokeh lights: these have to have all of the words.)
        if let h = SearchText.ranked(EffectRegistry.shared.all.filter(\.isOverlay).map { ($0, SearchText($0)) }, q).first, h.fit.found == q.count { hits.append((overlay(h.item, h.item.preset(for: q)), h.fit.score)) }
        if let h = SearchText.ranked(r.motions.filter { [.camera, .loop].contains($0.group) }.map { ($0, SearchText($0)) }, q).first, h.fit.found == q.count { hits.append((motion(h.item), h.fit.score)) }
        // At least one of the words is a name or a tag; a word somewhere in a description is not enough.
        return hits.filter { $0.score >= 8 }.max { $0.score < $1.score }?.part
    }

    // MARK: Reading

    /// What was asked for, what was asked to be left out, and the words nothing was found for.
    /// `exact`: the text is a whole sentence with other things in it, so only names count, and unknown words are nobody's business.
    static func read(_ text: String, exact: Bool = false) -> (parts: [Part], without: [Part], unknown: [String]) {
        var parts: [Part] = [], without: [Part] = [], unknown: [String] = []
        func add(_ p: Part) { if !parts.contains(where: { $0.name == p.name }) { parts.append(p) } }
        let plain = text.lowercased().replacingOccurrences(of: "[’'`]", with: "", options: .regularExpression)
        for phrase in plain.components(separatedBy: CharacterSet(charactersIn: ",;.!?:()[]{}\"“”„\n/+|")) {
            let w = phrase.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "&" }).map(String.init), and: Set = ["and", "with", "plus"]
            var i = 0, from = 0, rest: [String] = [], found = false, used: Set<Int> = []
            /// What these words stand for.
            func means(_ r: Range<Int>) -> Part? { named(w[r].joined()) ?? (r.count == 2 ? overlay(w[r.lowerBound], w[r.lowerBound + 1]) : nil) }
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
            while i < w.count {
                let n = (1...min(6, w.count - i)).reversed().first { n in
                    // “a soft glow” is a glow: a word for how much is no style of its own in front of one.
                    n > 1 ? means(i..<i + n) != nil : !((few.contains(w[i]) || many.contains(w[i])) && i + 1 < w.count && named(w[i + 1]) != nil) && named(w[i]) != nil
                }
                // “A cool edit” isn't about colors.
                guard let n, n > 1 || w[i] != "cool", var p = means(i..<i + n) else { rest.append(w[i]); i += 1; continue }
                let lead = Array(w[from..<i].suffix(5)), next = i + n < w.count ? w[i + n] : ""
                // “It looks old” is a style, an old camcorder is a camcorder.
                if n == 1, w[i] == "old" && !next.isEmpty && !after.contains(next) || found && lead.isEmpty && kinds.contains(w[i]) { i += 1; from = i; continue }
                // Alone between two commas it can only be the style, unless it is what the video is of or made from.
                let alone = !(0..<i).contains { isOther($0) || ["of", "from", "my", "our"].contains(w[$0]) } && !(i + n..<w.count).contains(where: isOther) && !things.contains(next)
                // “No snow”, “take the snow out”, “get rid of the snow”
                let gone = lead.contains(where: not.contains) || lead.contains(where: ["take", "turn", "switch", "get"].contains) && ["out", "off", "away", "rid"].contains { $0 == next || lead.contains($0) }
                let no = gone && p.ops[0]["effect"] != "cutout"
                if exact, p.isCommon, !alone, !no, !said(lead, next) { i += n; continue }
                p.words = w[i..<i + n].joined(separator: " ")
                if no { without.append(p) } else {
                    if lead.contains(where: few.contains) { p.ops = p.ops.map { scaled($0, 0.5) } } else if p.kind == .grade, lead.contains(where: many.contains) { p.ops = p.ops.map { scaled($0, 1.7) } }
                    add(p)
                }
                found = true
                used.formUnion(i..<i + n)
                i += n
                from = i
            }
            // (Beside a style that was found the other words only say more about it.)
            let odd = rest.filter { !filler.contains($0) && !not.contains($0) && Double($0) == nil }.joined(separator: " ")
            if exact || found || odd.isEmpty { continue }
            if var p = nearest(odd) { p.words = odd; add(p) } else { unknown.append(odd) }
        }
        return (parts, without, unknown)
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

    /// The same, weaker or stronger.
    private static func scaled(_ o: [String: JSON], _ k: Double) -> [String: JSON] {
        var o = o
        switch o["op"]?.text {
        case "apply_look": if o["look"] != nil { o["strength"] = .number(100 * k) } else { for (n, v) in o { if let d = v.double { o[n] = .number(d * k) } } }
        case "apply_motion": o["amount"] = .number(k)
        case "add_effect", "add_generator": o["settings"] = ["mix": .number(100 * k)]
        default: break
        }
        return o
    }

    // MARK: The command

    static func run(_ call: Call) throws -> CommandResult {
        let text = try call.text("style") ?? "", (parts, without, unknown) = read(text, exact: try call.flag("exact") ?? false), replace = try call.flag("replace") ?? false
        if !unknown.isEmpty { call.warn("Nothing in the library fits \(Read.list(unknown.map { "“\($0)”" }, "or")). list_effects without a query shows all names.") }
        let data: [String: JSON] = ["parts": .array(parts.map(\.json)), "without": .array(without.map(\.json)), "unknown": .list(unknown)]
        func what(_ p: Part) -> String { "\(p.words) → \([.grade, .turn].contains(p.kind) ? p.name : "the \(p.kind == .stack ? "effects" : (p.kind == .motion ? "movement" : p.kind.rawValue)) \(p.name)")" }
        guard call.has("clip") else {
            guard !parts.isEmpty else { return CommandResult("Nothing in “\(text)” is a style the library knows.", data: .object(data)) }
            var ready: [String: JSON] = ["clip": "all", "style": .string(text)]
            // What there is can be asked before there is a project: Chimera's Head does.
            if let p = try? call.project() { ready["project"] = .string(p.id) }
            return CommandResult("This fits: \(parts.map(what).joined(separator: "; ")). Nothing was changed: “clip” says where it goes, like \(Show.call("style", .object(ready)))", data: .object(data))
        }
        guard !parts.isEmpty else { throw CommandError("Nothing in the library fits “\(text)”. Try other words, or look with list_effects.") }
        let p = try call.project(), f = try call.finder(p), clips = try f.clips(), ids = JSON.list(clips.map(\.id)), comp = call["comp"]
        guard let start = clips.map(\.start).min(), let end = clips.map(\.end).max() else { throw CommandError("There are no clips to change.") }
        var ops: [JSON] = replace && clips.contains(where: { !$0.effects.isEmpty }) ? [["op": "remove_effect", "clip": ids, "effect": "all"]] : []
        for part in parts {
            for var o in part.ops {
                if part.kind == .overlay { o["at"] = .number(start); o["duration"] = .number(end - start); o["how"] = "connect" } else { o["clip"] = ids }
                ops.append(.object(o))
                // The bars of the cinema leave a strip of a picture that isn't wide.
                if let s = o["stack"]?.text, PresetRegistry.shared.stack(s)?.effects.contains(where: { $0.type == "cinemaBars" }) ?? false, f.comp.width * 2 < f.comp.height * 3 { ops.append(["op": "remove_effect", "clip": ids, "effect": "cinemaBars"]) }
            }
        }
        if let comp { ops = ops.map { o in .object((o.object ?? [:]).merging(["comp": comp]) { a, _ in a }) } }
        try call.engine.together(ops, call, label: "Style: \(parts.map(\.name).joined(separator: ", "))")
        // (The steps have said what they made, and nobody sees their answers.)
        let now = (try? call.project())?.comp(f.comp.id), old = Set(f.comp.clips.flatMap { [$0.id] + $0.effects.map(\.id) }), over = now?.clips.filter { !old.contains($0.id) } ?? []
        let fx = clips.map { k in (clip: k.id, ids: now?.clip(k.id)?.effects.map(\.id).filter { !old.contains($0) } ?? []) }.filter { !$0.ids.isEmpty }
        let made = [fx.isEmpty ? nil : "the effect\(fx.count == 1 && fx[0].ids.count == 1 ? "" : "s") \(Show.made(fx))", over.isEmpty ? nil : Finder.some(over)].compactMap { $0 }
        return CommandResult("\(Finder.some(clips)): \(parts.map(what).joined(separator: "; ")).\(made.isEmpty ? "" : " New: \(made.joined(separator: " and ")).")", data: .object(data.merging(["clips": ids]) { a, _ in a }))
    }

    /// Every phrase of the table with what it stands for, for a test that all of it exists.
    static var all: [(line: String, parts: Int, wanted: Int)] {
        meanings.split(separator: "\n").map { l in
            let made = l.split(separator: ":")[0].trimmingCharacters(in: .whitespaces).components(separatedBy: " + ")
            return (String(l), made.compactMap(part).count, made.count)
        }
    }
}
