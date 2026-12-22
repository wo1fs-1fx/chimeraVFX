import Foundation
import VFXCore
import VFXRender

/// What people call things that have another name in the library. The library's own tags find a lot; here are the words that several
/// effects claim or none does, each with the one that people mean by it.
enum Words {
    private static let filters = """
        colorAdjust: color, colour, color correction, color correct, color grading, grading, brightness, contrast, exposure, saturation, adjust, adjustment, color adjustment, lumetri, basic correction, levels adjust
        colorWheels: wheels, three way, lift gamma gain, color balance
        hueSaturation: hue, hue shift, hsl
        whiteBalance: temperature, tint, warmth, warm, warmer, cool, cooler
        blackWhite: black and white, black white, b&w, bw, grayscale, greyscale, gray, grey, monochrome, desaturate, noir
        oldPhoto: sepia
        tealOrange: teal and orange, orange teal, orange and teal, blockbuster
        invert: negative, inverted
        autoEnhance: enhance, auto color, auto colour, auto levels, auto contrast, auto tone, auto correct
        colorMatch: match color, match colour, match colors, shot match
        dehaze: defog, remove haze, haze removal
        deflicker: remove flicker, flicker removal, anti flicker
        gaussianBlur: blur, blurry, blurred, gaussian, defocus
        directionalBlur: linear blur
        realMotionBlur: motion blur, shutter
        zoomBlur: radial blur
        spinBlur: rotation blur, circular blur
        lensBlur: bokeh, bokeh blur, camera blur
        tiltShift: miniature
        softFocus: diffusion, pro mist, promist, dreamy
        smoothSkin: skin, beauty, retouch, skin smoothing, skin smoother
        reduceNoise: denoise, denoiser, noise reduction, remove noise
        sharpen: sharp, sharpness, unsharp mask
        neonEdges: neon, neon glow, glowing edges
        portraitLight: relight, relighting, face light, studio light
        lightRays: god rays, rays, volumetric light, sunbeams, sun rays
        lensFlare: flare, lens flares, sun flare
        lightLeak: leak, leaks, light leaks
        strobe: strobe light, strobing
        wave: wavy, waves
        twirl: swirl, twist
        bulge: pinch, spherize, sphere
        fisheye: fish eye, gopro, wide angle
        lensDistortion: barrel distortion, barrel
        turbulence: turbulent displace, turbulent displacement, distort, distortion
        cornerPin: perspective
        shake: camera shake, earthquake, handheld
        beatPulse: pulse
        heatHaze: heat, heatwave, heat wave
        motionTile: tile, tiles
        cartoon: anime, toon, cel shading
        comicBook: comic, comics, pop art
        pixelate: pixel, pixels, pixelated, mosaic, 8 bit, 8-bit, pixel art
        censor: blur face, face blur, hide face, pixelate face, blur faces, anonymize
        findEdges: edges, edge detection, edge detect
        textArt: ascii, ascii art
        oilPaint: oil, oil painting, painting, painted, paint
        watercolor: water color, watercolour, aquarelle
        pencilSketch: sketch, pencil, drawing, hand drawn, handdrawn
        inkDrawing: ink, line art
        vhs: vcr, tape, old tape, video tape, old video tape, videotape, retro tape
        crt: tv, old tv, retro tv, television, monitor, scan lines, scanlines
        securityCam: cctv, security camera, surveillance
        filmGrain: grain, grainy, noise, film noise
        dustScratches: dust, scratches, scratch
        oldFilm: old movie, silent film, silent movie, vintage film, 1920s
        homeMovie: super 8, 8mm, super 8 film
        camcorder: home video, handycam, hi8, minidv, 90s camcorder
        halftone: dots
        newsprint: newspaper
        rgbSplit: chromatic aberration, chromatic, aberration, rgb shift, rgb, color split, color fringing, anaglyph
        digitalGlitch: glitch, glitchy, glitches, glitch effect
        digicam: digital camera, y2k
        hologram: holographic
        thermal: heat map, heatmap, heat vision
        greenScreen: chroma key, chromakey, chroma, keying, key, blue screen, bluescreen, remove green
        cutout: remove background, background removal, background remover, remove bg, isolate, isolate subject, person cutout, rotoscope, roto
        backgroundBlur: blur background, blurred background, portrait mode, portrait, depth of field
        motionEcho: echo
        trails: trail, motion trails, light trails
        velocity: speed ramp, time remap, time remapping, velocity edit
        motionExtraction: motion detection, extract motion
        stopMotion: claymation, low frame rate, low fps, posterize time
        dropShadow: shadow, shadows
        outline: stroke, contour
        roundCorners: rounded, rounded corners, round, corner radius
        border: frame, photo frame
        vignette: vignetting, dark edges, darken edges
        cinemaBars: letterbox, black bars, cinematic bars, widescreen, movie bars, bars
        instantPhoto: polaroid
        gridRepeat: grid
        floorReflection: reflection
        """
    /// With the preset that is meant behind the effect.
    private static let sounds = """
        voiceIsolation: remove noise, noise removal, noise reduction, reduce noise, denoise, denoiser, background noise, hiss, hum, noise, isolate voice, isolation, clean up, clean up voice, clean voice, clean audio
        voiceIsolation Without the Voice: karaoke, remove vocals, instrumental, remove voice, vocal remover
        voiceBoost: voice, voice enhance, enhance voice, speech, podcast, studio voice, louder, better voice
        equalizer: eq
        equalizer Bass Boost: bass, more bass, bass booster
        robot: robot voice
        noiseGate: gate
        lowCut: high pass, highpass, rumble
        lowCut Wind: wind, wind noise
        ducking: duck, auto duck, sidechain
        muffled: low pass, lowpass
        muffled Next Room: next door, through a wall, other room
        muffled Outside the Club: club next door, club, party next door
        telephone: phone, phone call
        telephone Radio: radio, old radio, am radio
        telephone Laptop Speaker: small speaker, tiny speaker
        reverb Slowed + Reverb: slowed reverb, slowed and reverb
        reverb Hall: stadium, arena, concert hall
        reverb Cathedral: church
        echo: echo sound, delay
        pan8D: 8d, 8d audio
        pitch: pitch shift
        pitch Deep: deep voice, deeper, low voice
        pitch Chipmunk: high voice, squeaky
        tapeWobble: wow and flutter, tape
        tapeWobble Lo-Fi Beats: lofi, lo-fi
        stereoWidth Wide: widen, wider
        vinyl: record, crackle
        """
    private static let transitions = """
        crossfade: fade, dissolve, cross dissolve, mix, blend, smooth, default, distance, simple
        dipToColor: dip, fade black, fade white, fade to black, fade through black, dip to black, black, fade from black, fade out, fade in, fade to white, dip to white, fade through white
        blurDissolve: blur, hblur
        lumaDissolve: luma, luma fade, fade grays
        wipe: linear wipe, swipe, smooth left, smooth right, smooth up, smooth down, wipe tl, wipe tr, wipe bl, wipe br, diag tl, diag tr, diag bl, diag br, diagonal
        slide: cover, slide over
        clockWipe: clock, radial wipe
        iris: circle, circle wipe, circle open, circle close, circle crop, rect crop
        barnDoors: barn door, horz open, horz close, vert open, vert close
        blinds: slice, slices, hl slice, hr slice, vu slice, vd slice, venetian blinds, shutters
        stretchPan: stretch, squeeze h, squeeze v, squeeze
        zoomThrough: zoom, zoom in, smooth zoom
        crossZoom: zoom blur
        whipPan: whip, pan, fast pan, camera pan, swish, swish pan
        spin: rotate, rotation
        flashCut: flash, white flash, camera flash
        glitchCut: glitch, digital glitch
        tapeRoll: vhs, tape, vcr
        staticBurst: static, tv static, noise
        filmBurnCut: film burn, burn
        lightLeakCut: light leak, leak
        lensFlareCut: flare, lens flare
        inkBleed: ink, smoke
        paintSwipe: paint, brush
        cube: 3d cube
        flip: card flip
        pageCurl: page, page turn, page flip, page peel
        glassShatter: shatter, glass, break
        doors: door, doorway
        tubeOff: tv off, turn off, power off, switch off, crt off
        split: split screen
        morphFlow: morph, morph cut
        pixelMelt: pixels, pixelate, pixel, pixelize, pixelise
        mosaicFlip: mosaic
        beatPunch: punch, beat, punch zoom
        starWipe: star
        heartWipe: heart
        warpSpeed: warp
        matrixDissolve: matrix
        """
    private static let generators = """
        gradient: color gradient, background gradient, gradient background, linear gradient, radial gradient
        meshGradient: mesh, animated gradient, moving gradient
        clouds: fractal noise, perlin noise, sky
        starfield: stars, space, galaxy, night sky
        confetti: party
        sparks: embers, particles, particle, sparkles, sparkle
        bokehLights: bokeh, lights
        dust: dust particles
        snow: snowfall, snowflakes
        rain: rainfall
        fire: flames, flame
        fog: mist, smoke
        audioBars: visualizer, audio visualizer, music visualizer, spectrum, audio spectrum, equalizer, bars
        audioWave: waveform, audio waveform, oscilloscope, wave
        audioRing: circle visualizer, radial visualizer
        countdown: timer, count down, clock, stopwatch, film leader
        lavaLamp: lava
        bubblesY2K: bubbles, bubble
        progressRing: progress
        codeRain: matrix, matrix rain, digital rain, green code
        synthHorizon: synthwave, retrowave, outrun, retro sun, synthwave sunset, vaporwave sunset, mountains
        tvStatic: static, tv noise, noise, noise texture, snow noise
        paperTexture: paper
        lightning: electricity, thunder
        laserBeams: lasers, laser
        speedLines: anime lines
        gridLines: grid
        dotGrid: dots
        checkerboard: checkers, checker
        hearts: love
        petals: sakura, cherry blossom, flowers
        """

    private static let looks = """
        Golden Reel: cinematic, warm cinematic, cinematic warm, cinema, movie, film look, filmic, kodak, 90s, 1990s
        Soft Negative: fuji, portrait film, analog, analogue
        Teal Punch: teal and orange, orange and teal, teal orange, blockbuster, action, hollywood
        Honey Hour: golden hour, golden, sunset, sunny, summer
        North Light: cold, blue, winter, icy
        Quiet Natural: neutral, natural, subtle, documentary, low contrast, desaturated, muted
        Clear Morning: bright, fresh, airy, instagram
        Neon Alley: neon, cyberpunk, city night, 80s, 1980s, synthwave
        Midnight Blue: dark, moody, horror, scary, thriller, night, day for night
        Terracotta: autumn, fall, earthy, desert
        Office Green: matrix, green, toxic
        Old Postcard: retro, old, old photo, 70s, nostalgic
        Attic Reel: old film, super 8, 60s
        Faded Denim: faded, matte, washed out
        Silver: bw, b&w, black white, monochrome, grayscale, greyscale
        Hard Shadow: noir, film noir, high contrast
        Tea Stain: sepia
        Cloud Nine: dream, soft, romantic, wedding
        Party Flash: y2k, flash, disposable camera, digicam
        Carnival: vivid, vibrant, colorful, colourful, saturated, pop
        """

    private static let titles = """
        Clean Line: lower third, lower thirds, name, name tag, name plate, speaker, speaker name
        Solid Bar: bar, name bar
        News Banner: news, breaking news, banner, news ticker, ticker
        Speech Bubble: bubble
        Plain Subtitle: subtitle, subtitles, caption, captions, sub, subs, closed captions
        Word Pop: animated captions, word by word, tiktok captions, reels captions, shorts captions, pop captions, social captions
        Boxed Captions: caption box, boxed subtitle
        Karaoke: lyrics, sing along, word highlight, highlighted captions
        Word Slam: kinetic, kinetic text, kinetic typography, typography, slam, words
        Rolling Credits: credits, end credits, credit roll, credits roll, scrolling credits
        Credit Card: opening credits
        Follow Button: subscribe, subscribe button, follow, like and subscribe, call to action, cta
        Location: place, geotag
        Quote Card: quote
        Countdown: count down, countdown timer
        Progress Bar: progress, loading bar
        End Card: end, ending, the end, end title, thanks for watching
        Clean Title: title, simple, minimal, plain, modern, default, heading, main title, opener, intro, opening, title card
        Big Headline: headline, big, large, big title, bold
        Thin and Wide: thin, wide, elegant, luxury, fashion, wedding
        Line Reveal: reveal, line
        Boxed Title: box, boxed
        Outline Stack: outline, outlined, stacked
        Cinematic: cinema, movie, film, movie title, film title, trailer, epic
        Chapter: section, part, episode
        Glitch Title: glitch, glitchy, digital, vhs
        Chrome Y2K: chrome, y2k, metallic, 2000s
        Arcade: 8 bit, pixel, game, gaming, video game, retro game
        Neon Sign: neon
        Retro Sunset: retro, synthwave, retrowave, vaporwave, 80s, outrun
        Paper Label: paper, label, handmade, scrapbook
        Typewriter: typing, type writer, terminal
        """
    private static let stacks = """
        Basement Tape: vhs, home video, old tape, tape, video tape, camcorder, 90s, found footage, retro
        Late Night Channel: tv, old tv, bad tv, static, bad reception, crt
        Broken Signal: glitch, glitchy, digital glitch, corrupted, cyber
        Mall Photo Booth 2003: y2k, photo booth, digicam, 2003, 2000s
        After School TV: music video
        Holographic Folder: holographic, holo, iridescent
        Warehouse Party: rave, club, party, techno, nightclub
        Light Show 1967: psychedelic, 60s, hippie, liquid light
        Acid Garden: trippy, trip, acid
        Disco Cathedral: disco, kaleidoscope
        Dream Diary: dream, dreamy, soft, memory, memories, flashback, romantic, wedding
        Summer Reel: super 8, 8mm, home movie, vacation, holiday, summer
        Silent Movie: silent film, old movie, old film, 1920s
        Matinee: cinematic, cinema, movie, film, film look, hollywood, blockbuster
        Last Day of August: golden hour, sunset, warm
        Neon Noir: neon, cyberpunk, noir, night city
        Zine Page: photocopy, zine, xerox, punk
        Street Flyer: poster, flyer, halftone
        Sunday Comics: comic, comics, comic book, cartoon, pop art
        Found Postcard: postcard, vintage, old photo, 70s
        Museum Wall: oil painting, painting, painted
        Arcade Cabinet: arcade, 8 bit, pixel, pixel art, game, gaming, video game
        Dial-Up Video: low quality, bad quality, compressed, early internet, low res, webcam
        """

    private static func read(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        for l in s.split(separator: "\n") {
            let p = l.split(separator: ":", maxSplits: 1).map(String.init)
            if p.count == 2 { for w in p[1].split(separator: ",") { out[Easing.key(String(w))] = p[0].trimmingCharacters(in: .whitespaces) } }
        }
        return out
    }
    private static let tables: [EffectDef.Kind: [String: String]] = [.filter: read(filters), .audio: read(sounds), .transition: read(transitions), .generator: read(generators)]

    /// The entry a name stands for: by its id or name, then by what people call it, then by the words it is tagged with.
    static func find(_ name: String, kinds: Set<EffectDef.Kind>? = nil, note: ((String) -> Void)? = nil) -> EffectDef? {
        guard !Easing.key(name).isEmpty else { return nil }
        if let d = known(name, kinds) { return d }
        guard let d = EffectRegistry.shared.find(name, kinds: kinds) else { return nil }
        let others = EffectRegistry.shared.search(name, kinds: kinds).filter { $0.id != d.id }.prefix(5)
        if !others.isEmpty { note?("“\(name)” fits several, and \(d.id) was used. Others: \(others.map(\.id).joined(separator: ", ")).") }
        return d
    }

    /// The entry of this name, or the one people mean by it.
    static func known(_ name: String, _ kinds: Set<EffectDef.Kind>?) -> EffectDef? {
        let pool = EffectRegistry.shared.all.filter { kinds?.contains($0.kind) ?? true }
        for k in forms(name) { if let d = pool.first(where: { Easing.key($0.id) == k || Easing.key($0.name) == k }) { return d } }
        return effect(name, kinds)
    }

    /// "wipe left", "slideUp", "push from the right": a transition and which way it goes. (0 is to the right, 90 down.)
    static func transition(_ name: String) -> (def: EffectDef, angle: Double)? {
        var k = Easing.key(name)
        guard let (side, angle) = [("left", 180.0), ("right", 0), ("up", -90), ("down", 90), ("top", -90), ("bottom", 90)].first(where: { k.hasSuffix($0.0) && k.count > $0.0.count }) else { return nil }
        k.removeLast(side.count)
        if k.hasSuffix("the") { k.removeLast(3) }
        let back = k.hasSuffix("from")
        if back { k.removeLast(4) } else if k.hasSuffix("to") || k.hasSuffix("in") { k.removeLast(2) }
        guard let d = known(k, [.transition]), d.param("angle") != nil else { return nil }
        return (d, back ? (abs(angle) == 90 ? -angle : 180 - angle) : angle)
    }

    /// Something of the library that another command puts in place.
    struct Place {
        let name: String, what: String, command: String
        /// The argument of the command that names it.
        var arg: String { command.drop { $0 != "_" }.dropFirst().description }
    }

    /// Where something is that was looked for in the wrong place: “Rise” is a motion, for apply_motion.
    /// `onto` a clip nothing goes that is a clip of its own.
    static func place(_ name: String, except command: String, onto: Bool = false) -> Place? {
        let k = Easing.key(name), r = PresetRegistry.shared
        guard !k.isEmpty else { return nil }
        var all: [Place] = []
        func look(_ list: [(id: String, name: String)], _ what: String, _ command: String) {
            all += list.filter { Easing.key($0.id) == k || Easing.key($0.name) == k }.map { Place(name: $0.name, what: what, command: command) }
        }
        for (kind, what, c) in [(EffectDef.Kind.filter, "an effect", "add_effect"), (.audio, "a sound effect", "add_effect"), (.generator, "a generator, which makes a picture of its own", "add_generator"), (.transition, "a transition for a cut", "add_transition")] {
            look(EffectRegistry.shared.all.filter { $0.kind == kind }.map { ($0.id, $0.name) }, what, c)
        }
        look(r.motions.map { ($0.id, $0.name) }, "a motion", "apply_motion")
        if !onto { look(r.titles.map { ($0.id, $0.name) }, "a title", "add_title") }
        look(r.stacks.map { ($0.id, $0.name) }, "a stack of effects", "apply_stack")
        look(LookStore.shared.all.map { ($0.id, $0.name) }, "a look", "apply_look")
        return all.first { $0.command != command }
    }

    /// The same as a sentence, or nothing: " “Rise” is a motion: use apply_motion."
    static func elsewhere(_ name: String, except command: String) -> String { place(name, except: command).map { " “\($0.name)” is \($0.what): use \($0.command)." } ?? "" }

    /// The entry that is usually meant by a word.
    static func effect(_ word: String, _ kinds: Set<EffectDef.Kind>?) -> EffectDef? {
        for kind in [EffectDef.Kind.filter, .audio, .transition, .generator] where kinds?.contains(kind) ?? true {
            for w in forms(word) { if let id = tables[kind]?[w]?.prefix(while: { $0 != " " }), let d = EffectRegistry.shared[String(id)] { return d } }
        }
        return nil
    }

    /// What a word means to the ear: a sound effect, and the preset of it that goes by that name, like “Chipmunk” or “Next Room”.
    static func sound(_ name: String) -> (def: EffectDef, preset: EffectPreset?)? {
        let all = EffectRegistry.shared.all.filter { $0.kind == .audio }
        func preset(_ d: EffectDef, _ n: String) -> EffectPreset? { d.presets.first { Easing.key($0.name) == Easing.key(n) } }
        for w in forms(name) {
            if let d = all.first(where: { Easing.key($0.id) == w || Easing.key($0.name) == w }) { return (d, preset(d, w)) }
            if let said = tables[.audio]?[w], let d = EffectRegistry.shared[String(said.prefix { $0 != " " })] { return (d, preset(d, String(said.dropFirst(d.id.count))) ?? preset(d, w)) }
            let named = all.compactMap { d in preset(d, w).map { (d, $0) } }
            if named.count == 1 { return named[0] }
        }
        return find(name, kinds: [.audio]).map { ($0, nil) }
    }

    /// The word as it is, without what goes without saying ("VHS effect", "whip transition"), and without a small ending ("glitchy", "sparkles").
    private static func forms(_ s: String) -> [String] {
        let k = Easing.key(s), bare = [k] + ["effect", "effects", "filter", "transition", "generator"].filter { k.hasSuffix($0) && k.count > $0.count }.map { String(k.dropLast($0.count)) }
        if s.contains(" and ") { return forms(s.replacingOccurrences(of: " and ", with: " ")) + bare }
        return bare + bare.filter { $0.count > 4 && ($0.hasSuffix("y") || $0.hasSuffix("s")) }.map { String($0.dropLast()) }
    }

    private static let looksByWord = read(looks)

    /// The look that is usually meant by a word like "cinematic". One that is really called that goes first.
    static func look(_ word: String) -> Look? {
        let k = Easing.key(word), all = LookStore.shared.all
        for w in [k, k.hasSuffix("look") ? String(k.dropLast(4)) : k] {
            if let l = all.first(where: { Easing.key($0.name) == w || Easing.key($0.id) == w }) ?? looksByWord[w].flatMap({ n in all.first { $0.name == n } }) { return l }
        }
        // "dark and moody", "warm vintage": the first word that says something.
        let parts = Op.words(word)
        return parts.count > 1 && parts.count < 5 ? parts.lazy.compactMap { looksByWord[$0] }.first.flatMap { n in all.first { $0.name == n } } : nil
    }

    private static let titlesByWord = read(titles), stacksByWord = read(stacks)

    /// The title design that is usually meant by a word like "lower third".
    static func title(_ word: String) -> TitlePreset? {
        pick(word, PresetRegistry.shared.titles, titlesByWord, \.id, \.name, \.tags, ["title", "text", "caption", "captions", "design", "style", "template"]) ?? PresetRegistry.shared.title(word)
    }

    /// The same for captions: their own designs go first.
    static func caption(_ word: String) -> TitlePreset? {
        let own: [TitlePreset] = PresetRegistry.shared.titles.filter { $0.group == .caption }
        return pick(word, own, titlesByWord, \.id, \.name, \.tags, ["caption", "captions", "subtitle", "subtitles", "style"]) ?? title(word)
    }

    /// The stack of effects that is usually meant by a word like "home video".
    static func stack(_ word: String) -> EffectStack? {
        pick(word, PresetRegistry.shared.stacks, stacksByWord, \.id, \.name, \.tags, ["stack", "look", "style", "effect", "effects", "preset", "vibe"]) ?? PresetRegistry.shared.stack(word)
    }

    /// By its real name, then by what people call it, then by its tags; all of that again without what goes without saying ("neon title").
    private static func pick<T>(_ word: String, _ all: [T], _ words: [String: String], _ id: KeyPath<T, String>, _ name: KeyPath<T, String>, _ tags: KeyPath<T, [String]>, _ endings: [String]) -> T? {
        let k = Easing.key(word)
        guard !k.isEmpty else { return nil }
        for w in [k] + endings.filter({ k.hasSuffix($0) && k.count > $0.count }).map({ String(k.dropLast($0.count)) }) {
            if let t = all.first(where: { Easing.key($0[keyPath: id]) == w || Easing.key($0[keyPath: name]) == w }) { return t }
            if let n = words[w], let t = all.first(where: { $0[keyPath: name] == n }) { return t }
            if let t = all.first(where: { $0[keyPath: tags].contains { Easing.key($0) == w } }) { return t }
        }
        return nil
    }

    /// What these words lead to, for a test that all of it exists.
    /// Whether a word means a look, or a stack of effects, without any doubt.
    static func isLook(_ w: String) -> Bool { looksByWord[Easing.key(w)] != nil }
    static func isStack(_ w: String) -> Bool { stacksByWord[Easing.key(w)] != nil }

    static var allLooks: [(word: String, name: String)] { looksByWord.map { ($0.key, $0.value) } }
    static var allTitles: [(word: String, name: String)] { titlesByWord.map { ($0.key, $0.value) } }
    static var allStacks: [(word: String, name: String)] { stacksByWord.map { ($0.key, $0.value) } }

    // MARK: Did you mean

    /// " Did you mean “Glow”?", or nothing when no name comes close.
    static func meant(_ s: String, _ names: [String]) -> String { near(s, names).map { " Did you mean “\($0)”?" } ?? "" }

    /// The name that was probably meant: one with a slip or two in it, or a part of one. Short words have to be nearly right, and
    /// another number is not a slip: who asks for c9 doesn't mean c2.
    static func near(_ s: String, _ names: [String]) -> String? {
        let k = Easing.key(s), numbers = k.filter(\.isNumber)
        guard k.count > 1 else { return nil }
        let allowed = k.count < 4 ? k.count - 2 : max(2, k.count / 3)
        var best: (name: String, off: Int)?
        for n in names {
            let x = Easing.key(n)
            if !numbers.isEmpty, x.filter(\.isNumber) != numbers, x.contains(where: \.isNumber) { continue }
            let off = Slug.distance(x, k)
            if off <= allowed, off < best?.off ?? .max { best = (n, off) }
        }
        if let best { return best.name }
        guard k.count > 2 else { return nil }
        return names.filter { Easing.key($0).contains(k) }.min { $0.count < $1.count } ?? names.filter { $0.count > 2 && k.contains(Easing.key($0)) }.max { $0.count < $1.count }
    }

    /// Every entry these words lead to, for a test that they all exist.
    static var all: [(word: String, id: String, kind: EffectDef.Kind)] { tables.flatMap { t in t.value.map { ($0.key, String($0.value.prefix { $0 != " " }), t.key) } } }
    static var allPresets: [(word: String, preset: String)] { (tables[.audio] ?? [:]).filter { $0.value.contains(" ") }.map { ($0.key, String($0.value.drop { $0 != " " }.dropFirst())) } }
}

public extension EffectDef {
    /// The preset somebody means who looks for this effect by such words. Sounds also have names that people gave them: "karaoke" is
    /// Voice Isolation without the voice.
    func preset(meant query: String) -> EffectPreset? {
        if kind == .audio, let s = Words.sound(query), s.def.id == id, let p = s.preset { return p }
        return preset(for: SearchWords(query))
    }
}
