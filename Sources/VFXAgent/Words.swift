import Foundation
import VFXCore
import VFXRender

/// What people call things that have another name in the library. The library's own tags find a lot; here are the words that several
/// effects claim or none does, each with the one that people mean by it.
enum Words {
    private static let filters = """
        colorAdjust: color, colour, color correction, color correct, color grading, grading, brightness, contrast, exposure, saturation, adjust, adjustment, color adjustment, lumetri, basic correction, levels adjust
        colorWheels: wheels, three way, lift gamma gain
        hueSaturation: hue, hue shift, hsl
        whiteBalance: temperature, tint, warmth, warm, warmer, cool, cooler
        blackWhite: black and white, black white, b&w, bw, grayscale, greyscale, gray, grey, monochrome, desaturate, noir
        oldPhoto: sepia
        tealOrange: teal and orange, orange teal, orange and teal, blockbuster
        invert: negative, inverted
        gaussianBlur: blur, blurry, blurred, gaussian, defocus
        directionalBlur: motion blur, linear blur
        zoomBlur: radial blur
        spinBlur: rotation blur, circular blur
        lensBlur: bokeh, bokeh blur, camera blur
        tiltShift: miniature
        softFocus: diffusion, pro mist, promist, dreamy
        smoothSkin: skin, beauty, retouch
        reduceNoise: denoise, denoiser, noise reduction, remove noise
        sharpen: sharp, sharpness, unsharp mask
        neonEdges: neon, neon glow, glowing edges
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
        pixelate: pixel, pixels, pixelated, mosaic, 8 bit, 8-bit, pixel art, censor
        findEdges: edges, edge detection
        textArt: ascii, ascii art
        oilPaint: oil, oil painting, painting, painted, paint
        watercolor: water color, watercolour, aquarelle
        pencilSketch: sketch, pencil, drawing, hand drawn, handdrawn
        inkDrawing: ink, line art
        vhs: vcr, tape, video tape, videotape, retro tape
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
    private static let sounds = """
        equalizer: eq
        voiceBoost: voice, voice enhance, enhance voice, speech, podcast
        noiseGate: gate
        lowCut: high pass, highpass, rumble
        ducking: duck, auto duck, sidechain
        muffled: low pass, lowpass
        telephone: phone, radio, walkie talkie
        pan8D: 8d, 8d audio
        pitch: pitch shift
        tapeWobble: lofi, lo-fi, wow and flutter
        vinyl: record, crackle
        """
    private static let transitions = """
        crossfade: fade, dissolve, cross dissolve, mix, blend, smooth, default
        dipToColor: dip, fade to black, fade through black, dip to black, black, fade from black, fade out, fade in, fade to white, dip to white, fade through white
        blurDissolve: blur
        wipe: linear wipe, swipe
        clockWipe: clock, radial wipe
        iris: circle, circle wipe, circle open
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
        inkBleed: ink
        paintSwipe: paint, brush
        cube: 3d cube
        flip: card flip
        pageCurl: page, page turn, page flip, page peel
        glassShatter: shatter, glass, break
        doors: door
        split: split screen
        morphFlow: morph, morph cut
        pixelMelt: pixels, pixelate, pixel
        mosaicFlip: mosaic
        beatPunch: punch, beat, punch zoom
        starWipe: star
        heartWipe: heart
        warpSpeed: warp
        matrixDissolve: matrix
        """
    private static let generators = """
        gradient: color gradient, background gradient, linear gradient, radial gradient
        meshGradient: mesh, animated gradient, moving gradient
        clouds: fractal noise, perlin noise, sky
        starfield: stars, space, galaxy, night sky
        confetti: party
        sparks: embers, particles, particle
        bokehLights: bokeh, lights
        dust: dust particles
        snow: snowfall, snowflakes
        rain: rainfall
        fire: flames, flame
        fog: mist, smoke
        audioBars: visualizer, audio visualizer, music visualizer, spectrum, audio spectrum, equalizer, bars
        audioWave: waveform, audio waveform, oscilloscope, wave
        audioRing: circle visualizer, radial visualizer
        countdown: timer, count down
        progressRing: progress
        codeRain: matrix, digital rain
        synthHorizon: synthwave, retrowave, outrun
        tvStatic: static, tv noise, noise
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
        Golden Reel: cinematic, cinema, movie, film look, filmic, kodak
        Soft Negative: fuji, portrait film, analog, analogue
        Teal Punch: teal and orange, orange and teal, teal orange, blockbuster, action, hollywood
        Honey Hour: golden hour, golden, sunset, sunny, summer
        North Light: cold, blue, winter, icy
        Quiet Natural: neutral, natural, subtle
        Clear Morning: bright, fresh, airy
        Neon Alley: neon, cyberpunk, city night
        Old Postcard: retro, old, old photo, 70s, nostalgic
        Attic Reel: old film, super 8, 60s
        Faded Denim: faded, matte, washed out
        Silver: bw, b&w, black white, monochrome, grayscale, greyscale
        Hard Shadow: noir, film noir, high contrast
        Tea Stain: sepia
        Cloud Nine: dream, soft, romantic, wedding
        Party Flash: y2k, flash, disposable camera, digicam
        Carnival: vivid, vibrant, colorful, colourful, pop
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
        let pool = EffectRegistry.shared.all.filter { kinds?.contains($0.kind) ?? true }
        for k in forms(name) { if let d = pool.first(where: { Easing.key($0.id) == k || Easing.key($0.name) == k }) { return d } }
        if let d = effect(name, kinds) { return d }
        guard let d = EffectRegistry.shared.find(name, kinds: kinds) else { return nil }
        let others = EffectRegistry.shared.search(name, kinds: kinds).filter { $0.id != d.id }.prefix(5)
        if !others.isEmpty { note?("“\(name)” fits several, and \(d.id) was used. Others: \(others.map(\.id).joined(separator: ", ")).") }
        return d
    }

    /// Where something is found that was looked for in the wrong place: " “Rise” is a motion: use apply_motion."
    static func elsewhere(_ name: String, except command: String) -> String {
        let k = Easing.key(name)
        func same(_ id: String, _ n: String) -> Bool { !k.isEmpty && (Easing.key(id) == k || Easing.key(n) == k) }
        let r = PresetRegistry.shared
        var found: (name: String, what: String, command: String)?
        if let d = EffectRegistry.shared.all.first(where: { same($0.id, $0.name) }) {
            let how: [EffectDef.Kind: (String, String)] = [.filter: ("an effect", "add_effect"), .audio: ("a sound effect", "add_effect"), .generator: ("a generator, which makes a picture of its own", "add_generator"), .transition: ("a transition for a cut", "add_transition")]
            if let h = how[d.kind] { found = (d.name, h.0, h.1) }
        }
        if found?.command == command { found = nil }
        if let m = r.motions.first(where: { same($0.id, $0.name) }), found == nil { found = (m.name, "a motion", "apply_motion") }
        if let t = r.titles.first(where: { same($0.id, $0.name) }), found == nil { found = (t.name, "a title", "add_title") }
        if let s = r.stacks.first(where: { same($0.id, $0.name) }), found == nil { found = (s.name, "a stack of effects", "apply_stack") }
        if let l = LookStore.shared.all.first(where: { same($0.id, $0.name) }), found == nil { found = (l.name, "a look", "apply_look") }
        guard let f = found, f.command != command else { return "" }
        return " “\(f.name)” is \(f.what): use \(f.command)."
    }

    /// The entry that is usually meant by a word.
    static func effect(_ word: String, _ kinds: Set<EffectDef.Kind>?) -> EffectDef? {
        for kind in [EffectDef.Kind.filter, .audio, .transition, .generator] where kinds?.contains(kind) ?? true {
            for w in forms(word) { if let id = tables[kind]?[w], let d = EffectRegistry.shared[id] { return d } }
        }
        return nil
    }

    /// The word as it is, and without what goes without saying: "VHS effect", "whip transition".
    private static func forms(_ s: String) -> [String] {
        let k = Easing.key(s)
        return [k] + ["effect", "effects", "filter", "transition", "generator"].filter { k.hasSuffix($0) && k.count > $0.count }.map { String(k.dropLast($0.count)) }
    }

    private static let looksByWord = read(looks)

    /// The look that is usually meant by a word like "cinematic". One that is really called that goes first.
    static func look(_ word: String) -> Look? {
        let k = Easing.key(word), all = LookStore.shared.all
        for w in [k, k.hasSuffix("look") ? String(k.dropLast(4)) : k] {
            if let l = all.first(where: { Easing.key($0.name) == w || Easing.key($0.id) == w }) ?? looksByWord[w].flatMap({ n in all.first { $0.name == n } }) { return l }
        }
        return nil
    }

    static var allLooks: [(word: String, name: String)] { looksByWord.map { ($0.key, $0.value) } }

    /// Every entry these words lead to, for a test that they all exist.
    static var all: [(word: String, id: String, kind: EffectDef.Kind)] { tables.flatMap { t in t.value.map { ($0.key, $0.value, t.key) } } }
}
