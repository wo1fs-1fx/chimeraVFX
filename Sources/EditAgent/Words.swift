import EditCore
import EditRender
import Foundation

/// What people call things that have another name in the library. The library's own tags find a lot; here are the words that several
/// effects claim or none does, each with the one that people mean by it.
enum Words {
    private static let filters = """
        colorAdjust: color, colour, color correction, color correct, color grading, color grade, grade, grading, adjust, adjustment, color adjustment, lumetri, basic correction, brightness contrast
        colorAdjust.exposure: brightness, exposure, lightness, luminance
        colorAdjust.exposure=0.6: brighten, brighter, bright, lighten, lighter
        colorAdjust.exposure=-0.6: darken, darker, dim
        colorAdjust.contrast: contrast
        colorAdjust.saturation: saturation, saturate
        colorAdjust.vibrance: vibrance
        colorAdjust.temperature: temperature, color temperature, warmth
        colorAdjust.temperature=30: warm, warmer, warm tone, warm filter, warming, summer, sunny, autumn
        colorAdjust.temperature=-30: cool, cooler, cold, colder, cool tone, cooling, winter, wintry, icy
        colorAdjust Punchy: punchy
        colorWheels: wheels, three way, lift gamma gain, color balance
        levels: levels adjust
        levels.middle: gamma, gamma correction
        hueSaturation: hsl, hsv
        hueSaturation.hue: hue, hue shift, hue rotate, hue rotation, rotate hue
        hueSaturation.colorize=true: tint, color tint, colorize, colourize, color overlay, colour overlay, monotone
        whiteBalance: wb, auto white balance, color cast
        blackWhite: black and white, black white, b&w, bw, grayscale, greyscale, gray, grey, monochrome, desaturate, noir, schwarz weiß, schwarz weiss, noir et blanc, blanco y negro, bianco e nero, preto e branco
        oldPhoto: sepia, western, wild west
        dayForNight: night, horror, scary, spooky
        liquidChrome: chrome, metallic, metal, liquid metal
        tealOrange: teal and orange, orange teal, orange and teal, blockbuster
        invert: negative, inverted, invert colors, inverted colors
        autoEnhance: enhance, auto color, auto colour, auto levels, auto contrast, auto tone, auto correct
        colorMatch: match color, match colour, match colors, shot match
        dehaze: defog, remove haze, haze removal
        deflicker: remove flicker, flicker removal, anti flicker
        gaussianBlur: blur, blurry, blurred, gaussian, defocus, box blur, fast box blur, fast blur, soft blur
        directionalBlur: linear blur
        realMotionBlur: motion blur, shutter
        zoomBlur: radial blur
        spinBlur: rotation blur, circular blur
        lensBlur: bokeh, bokeh blur, camera blur
        tiltShift: miniature
        softFocus: diffusion, pro mist, promist, dreamy, dream, romantic
        smoothSkin: skin, beauty, retouch, skin smoothing, skin smoother
        reduceNoise: denoise, denoiser, noise reduction, remove noise, noise removal, remove grain
        sharpen: sharp, sharper, sharpness, unsharp mask
        neonEdges: neon, neon glow, glowing edges
        portraitLight: relight, relighting, face light, studio light
        lightRays: god rays, rays, volumetric light, sunbeams, sun rays
        lensFlare: flare, lens flares, sun flare
        lightLeak: leak, leaks, light leaks
        strobe: strobe light, strobing
        wave: wavy, waves, wave warp, sine wave
        twirl: swirl, twist
        bulge: pinch, spherize, sphere
        fisheye: fish eye, gopro, wide angle
        lensDistortion: barrel distortion, barrel
        turbulence: turbulent displace, turbulent displacement, distort, distortion, distorted
        cornerPin: perspective
        shake: camera shake, earthquake, handheld, shaky, shaky cam, shaky camera
        steady: stabilize, stabilise, stabilizer, stabiliser, stabilization, stabilisation, warp stabilizer, warp stabiliser, video stabilization, deshake, anti shake, remove shake
        beatPulse: pulse, beat
        heatHaze: heat, heatwave, heat wave
        motionTile: tile, tiles
        cartoon: anime, toon, cel shading
        comicBook: comic, comics, pop art
        pixelate: pixel, pixels, pixelated, mosaic, 8 bit, pixel art, pixelize, pixelise, pixelation
        hideFaces: blur face, face blur, hide face, pixelate face, blur faces, hide faces, anonymize, anonymise, anonymize faces, face censor, censor face, censor faces
        findEdges: edges, edge detection, edge detect
        textArt: ascii, ascii art
        oilPaint: oil, oil painting, painting, painted, paint
        watercolor: water color, watercolour, aquarelle
        pencilSketch: sketch, pencil, drawing, hand drawn, handdrawn
        inkDrawing: ink, line art
        vhs: vcr, tape, old tape, video tape, old video tape, videotape, retro tape, retro, vaporwave, 90s, nineties
        broadcast80s: 80s, eighties
        bling: sparkle, sparkles, sparkling
        crt: tv, old tv, old television, retro tv, television, monitor, scan lines, scanlines, tv scanlines, tv lines
        securityCam: cctv, security camera, surveillance
        filmGrain: grain, grainy, noise, film noise
        dustScratches: dust, scratches, scratch
        oldFilm: old movie, silent film, silent movie, vintage film, 1920s
        filmTone: film, film look, filmic, film stock, film print, film emulation, celluloid, cinematic, cinema, cinema look, movie, movie look, hollywood, epic, trailer
        homeMovie: super 8, 8mm, super 8 film
        camcorder: home video, handycam, hi8, minidv, 90s camcorder
        halftone: dots
        newsprint: newspaper
        rgbSplit: chromatic aberration, chromatic, aberration, rgb shift, rgb, color split, color fringing, anaglyph
        digitalGlitch: glitch, glitchy, glitches, glitch effect
        digicam: digital camera, y2k, 2000s
        cyberHud: sci-fi, scifi, hud
        hologram: holographic
        thermal: heat map, heatmap, heat vision
        greenScreen: chroma key, chromakey, chroma, keying, key, blue screen, bluescreen, remove green, remove green background, keylight
        greenScreen Blue Screen: remove blue background
        colorKey White Paper: remove white background
        removeBlack: remove black background
        cutout: remove background, background removal, background remover, remove bg, isolate, isolate subject, person cutout, rotoscope, roto
        backgroundBlur: blur background, blurred background, portrait mode, portrait, depth of field
        motionEcho: echo
        trails: trail, motion trails, light trails, ghosting
        longExposure: light painting, slow shutter
        velocity: speed ramp, time remap, time remapping, velocity edit
        motionExtraction: motion detection, extract motion
        stopMotion: claymation, low frame rate, low fps, posterize time
        dropShadow: shadow, shadows
        outline: stroke, contour
        roundCorners: rounded, rounded corners, round, corner radius
        border: frame, photo frame, picture frame
        vignette: vignetting, dark edges, darken edges
        cinemaBars: letterbox, black bars, cinematic bars, widescreen, movie bars, bars
        instantPhoto: polaroid
        gridRepeat: grid
        floorReflection: reflection
        glow: outer glow
        haze: fog, foggy, mist, misty, smoke, smog
        """
    private static let sounds = """
        voiceIsolation: remove noise, noise removal, noise reduction, reduce noise, denoise, denoiser, background noise, remove background noise, hiss, hum, noise, isolate voice, isolation, clean up, clean up voice, clean voice, clean audio
        voiceIsolation Without the Voice: karaoke, remove vocals, instrumental, remove voice, vocal remover
        voiceBoost: voice, voice enhance, enhance voice, speech, podcast, studio voice, louder, better voice
        equalizer: eq, treble
        equalizer Bass Boost: bass, more bass, bass booster
        compressor: limiter, compression, compress
        robot: robot voice, vocoder
        noiseGate: gate
        lowCut: high pass, highpass, rumble
        lowCut Wind: wind, wind noise
        ducking: duck, auto duck, sidechain
        muffled: low pass, lowpass
        muffled Next Room: next door, through a wall, other room
        muffled Outside the Club: club next door, club, party next door
        telephone: phone, phone call, walkie talkie
        telephone Radio: radio, old radio, am radio
        telephone Laptop Speaker: small speaker, tiny speaker
        reverb: room
        reverb Slowed + Reverb: slowed reverb, slowed and reverb, slowed
        reverb Hall: hall, stadium, arena, concert hall
        reverb Cathedral: church
        echo: echo sound, delay
        pan8D: 8d, 8d audio
        pitch: pitch shift
        pitch.semitones=4: nightcore, higher pitch, pitch up, higher voice
        pitch.semitones=-4: lower pitch, pitch down
        pitch Deep: deep voice, deeper, low voice
        pitch Chipmunk: high voice, squeaky
        tapeWobble: wow and flutter, tape
        tapeWobble Lo-Fi Beats: lofi, lo-fi
        stereoWidth: stereo
        stereoWidth Wide: widen, wider
        vinyl: record, crackle
        """
    private static let transitions = """
        crossfade: fade, dissolve, cross dissolve, mix, blend, smooth, default, distance, simple, cross, x fade, crossing, fade cross, cross blend
        dipToColor: dip, color, colour, fade to black, fade through black, dip to black, black, fade from black, fade out, fade in, fade to white, dip to white, fade through white
        dipToColor.color=#808080: fadegrays
        blurDissolve: blur, cross blur, motion blur, blur fade, hblur
        wipe: linear wipe, swipe, soft wipe, smooth wipe, gradient wipe, fade wipe
        wipe.angle=45: diagonal, diagonal wipe
        clockWipe: clock, radial wipe
        iris: circle, circle wipe, circle open, circle close, iris wipe, circle crop, round wipe, rectcrop
        zoomThrough: zoom, zoom in, smooth zoom, zoom out, seamless zoom, push in
        crossZoom: zoom blur, radial blur
        whipPan: whip, pan, fast pan, camera pan, swish, swish pan, whoosh, swoosh
        spin: rotate, rotation
        flashCut: flash, white flash, camera flash
        glitchCut: glitch, digital glitch, rgb split, rgb shift, chromatic aberration
        tapeRoll: vhs, tape, vcr, rewind
        staticBurst: static, tv static, noise
        filmBurnCut: film burn, burn
        lightLeakCut: light leak, leak
        lensFlareCut: flare, lens flare
        inkBleed: ink, smoke
        paintSwipe: paint, brush
        cube: 3d cube, cube spin, cube turn, cube rotate, rotating cube
        flip: card flip, flip over, turn over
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
        slide: cover, uncover, reveal, slide over, sliding
        blinds: venetian blinds, venetian, shutters, slices, slice, hlslice, hrslice, vuslice, vdslice
        cameraShutter: shutter
        barnDoors: barn door, curtain, curtains, horzopen, vertopen, horzclose, vertclose
        lumaDissolve: luma, luma fade, luma wipe, luminance
        stripSlide: strips
        flickerCut: flicker, strobe, stutter
        ripplePool: ripple, water, water drop
        stretchPan: stretch, squeeze, rubber, squeezeh, squeezev
        slideshowSpin: newspaper, spinning newspaper
        additiveDissolve: film dissolve
        rgbSwipe: rgb, color split, colour split
        halftoneCut: halftone, dots, halftone dots
        ditherCut: dither, dithering, dithered
        kaleidoCut: kaleidoscope, kaleido
        heatWave: heat, heat haze
        chromeSweep: chrome
        filmRoll: film, film strip, movie
        checkerWipe: checker, checkers, checkerboard, chessboard
        """
    private static let generators = """
        gradient: color gradient, background gradient, gradient background, linear gradient, radial gradient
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
        Golden Reel: cinematic, warm cinematic, cinematic warm, cinema, movie, film look, film, warm film, film stock, filmic, kodak, 90s, 1990s
        Soft Negative: fuji, portra, portra 400, portrait, portrait film, negative, analog, analogue
        Long Take: cold cinematic, cinematic cold, cool cinematic, cinematic cool, muted cinematic, cinematic muted
        Teal Punch: teal and orange, orange and teal, teal orange, orange teal, blue orange, orange blue, blockbuster, action, hollywood
        Honey Hour: golden hour, golden, sunset, sunny, summer, warm bright, bright warm
        Candle Room: warm dark, dark warm, warm moody, moody warm
        North Light: cold, blue, winter, icy
        Glacier: cold bright, bright cold
        After the Rain: desaturated, muted
        Quiet Natural: neutral, natural, subtle, documentary
        Clear Morning: bright, fresh, airy, instagram, high key
        Neon Alley: neon, cyberpunk, city night, 80s, 1980s, synthwave
        Midnight Blue: dark, moody, gloomy, mysterious, horror, scary, thriller, night, day for night, low key, cold dark, dark cold
        Terracotta: autumn, fall, earthy, earth, desert
        Office Green: matrix, green, toxic
        Old Postcard: retro, old, old photo, 70s, nostalgic
        Attic Reel: old film, vintage film, super 8, 60s
        Faded Denim: faded, matte, washed out, cold vintage, cool vintage
        Silver: bw, b&w, black white, monochrome, grayscale, greyscale
        Hard Shadow: noir, film noir
        Tea Stain: sepia
        Cloud Nine: dream, soft, romantic, wedding, pastel
        Blush: wes anderson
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

    /// Lines of "id: words". An effect can have the setting a word is about after a dot, with what it has to be ("colorAdjust.temperature=30: warm"),
    /// or the preset that is meant after a space ("reverb Cathedral: church").
    static func read(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        for l in s.split(separator: "\n") {
            let p = l.split(separator: ":", maxSplits: 1).map(String.init)
            if p.count == 2 { for w in p[1].split(separator: ",") { out[Easing.key(String(w))] = p[0].trimmingCharacters(in: .whitespaces) } }
        }
        return out
    }
    private static let tables: [EffectDef.Kind: [String: String]] = [.filter: read(filters), .audio: read(sounds), .transition: read(transitions), .generator: read(generators)]

    /// The entry a name stands for: by its id or name, then by what people call it, then without what it says about the settings ("wipe left"),
    /// then by the words it is tagged with.
    static func find(_ name: String, kinds: Set<EffectDef.Kind>? = nil, note: ((String) -> Void)? = nil) -> EffectDef? {
        guard !Easing.key(name).isEmpty else { return nil }
        if let d = known(name, kinds) ?? ready(name, kinds)?.def ?? turned(name, kinds, note: note) { return d }
        if !Effects.common.contains(Easing.key(name)), let d = preset(name, kinds) { return d }
        if let d = within(name, kinds) { note?("“\(name)” has “\(d.name)” in it, so that was taken."); return d }
        // (“Hard” is in Shards, and what fits anything says nothing.)
        guard !Effects.common.contains(Easing.key(name)), let d = EffectRegistry.shared.find(name, kinds: kinds).flatMap({ stands(name, in: $0) ? $0 : EffectRegistry.shared.all.first { kinds?.contains($0.kind) ?? true && stands(name, in: $0) } }) else { return nil }
        let others = EffectRegistry.shared.search(name, kinds: kinds).filter { $0.id != d.id }.prefix(5)
        if !others.isEmpty { note?("“\(name)” fits several, and \(d.id) was used. Others: \(others.map(\.id).joined(separator: ", ")).") }
        return d
    }

    /// The one whose whole name of several words is in what was said: “cinematic teal and orange”. (Not in “remove film grain”.)
    static func within(_ name: String, _ kinds: Set<EffectDef.Kind>?) -> EffectDef? {
        func words(_ s: String) -> [String] { Op.words(s).filter { $0 != "and" } }
        let w = name.utf8.count < 200 ? words(name) : []
        guard w.count > 2, !denies(name), Set(w).isDisjoint(with: ["remove", "delete", "reduce", "stop", "fix", "undo", "off", "anti"]) else { return nil }
        let hits = EffectRegistry.shared.all.filter { d in
            let n = words(d.name)
            return kinds?.contains(d.kind) ?? true && n.count > 1 && n.count < w.count && w.indices.contains { w[$0...].starts(with: n) }
        }
        return hits.count == 1 ? hits[0] : nil
    }

    /// Whether the name or a tag of an entry has this in it as whole words, or a word that begins with enough of it: “pixel” is in Pixelate.
    private static func stands(_ name: String, in d: EffectDef) -> Bool {
        let k = Easing.key(name)
        return d.tags.contains { Easing.key($0) == k } || [d.name, d.id].map(Op.words).contains { w in w.indices.contains { i in (i..<w.count).contains { w[i...$0].joined() == k } || k.count > 3 && w[i...].joined().hasPrefix(k) } }
    }

    /// “Strong vignette”, “more contrast” and “grain, a little”: how much, and of what. What is really called like that is no part of something: “Light Leak”.
    /// (“Less grain” is about some that is there. Only of what counts both ways from 0 there can be less.)
    static func portion(_ name: String, _ kinds: Set<EffectDef.Kind>) -> (how: String, of: String)? {
        // (“Strong colors” are a lot of color. What soft ones are is another question.)
        func thing(_ how: String, _ of: String) -> String { hue.contains(of) && Set(Op.words(how)).isDisjoint(with: ["soft", "light", "subtle", "gentle", "mild", "small"]) ? "saturation" : of }
        // (“Soft Vignette” is also a preset of the tool that takes a background away, which nobody means by it.)
        return portion(name) { how, of in
            let of = thing(how, of)
            guard !["edge", "edges", "key"].contains(of), let d = known(of, kinds), case let a = about(of, d), a?.value == nil, a != nil || !Effects.idle.contains(d.id), d.kind != .generator || Settings.main(d)?.id != "mix" else { return false }
            return Read.degree(how) != nil || Read.change(how) ?? 0 > 1 || a.flatMap { d.param($0.setting) }.flatMap { Read.step(how, $0) } != nil
        }.flatMap { p in known(name, kinds) == nil && preset(name, kinds).map({ $0.id != known(p.of, kinds)?.id }) ?? true && !(place(name, except: "")?.sure ?? false) ? (p.how, thing(p.how, p.of)) : nil }
    }

    static let hue: Set<String> = ["color", "colors", "colour", "colours"]

    /// The same of anything that `fits`.
    static func portion(_ name: String, _ fits: (_ how: String, _ of: String) -> Bool) -> (how: String, of: String)? {
        let w = name.utf8.count < 200 ? Op.words(name.replacingOccurrences(of: "[&+]", with: " and ", options: .regularExpression)) : []
        guard w.count > 1, w.count < 9 else { return nil }
        let all = (1..<w.count).flatMap { n in [(w[..<n].joined(separator: " "), w[n...].drop { $0 == "of" }.joined(separator: " ")), (w[n...].joined(separator: " "), w[..<n].joined(separator: " "))] }
        // (“VHS and louder” are two things.)
        return all.first { how, of in (Read.degree(how) != nil || Read.change(how) != nil && !of.hasPrefix("and ") && !of.hasSuffix(" and")) && fits(how, of) }
    }

    /// The entry that has a preset of this name, when it is just one: "creepy fog", "chipmunk".
    static func preset(_ name: String, _ kinds: Set<EffectDef.Kind>?) -> EffectDef? {
        let k = Easing.key(name), all = EffectRegistry.shared.all.filter { d in kinds?.contains(d.kind) ?? true && d.presets.contains { Easing.key($0.name) == k } }
        return all.count == 1 ? all[0] : nil
    }

    /// “Hall reverb”, and “Glow “Dreamy”” as the answers write it: an entry and one of its presets, each by its name. (“Hard Shadow” is what a look is called.)
    static func ready(_ name: String, _ kinds: Set<EffectDef.Kind>?) -> (def: EffectDef, preset: String)? {
        let w = name.utf8.count < 200 ? Op.words(name) : [], k = w.joined(), r = PresetRegistry.shared
        guard w.count > 1, w.count < 9, known(name, kinds) == nil, !(LookStore.shared.all.map(\.name) + r.stacks.map(\.name) + r.motions.map(\.name) + r.titles.map(\.name) + EffectRegistry.shared.all.map(\.name)).contains(where: { Easing.key($0) == k }) else { return nil }
        for n in 1..<w.count {
            for (how, of) in [(w[..<n], w[n...]), (w[n...], w[..<n])] {
                if let d = known(of.joined(separator: " "), kinds), let p = d.presets.first(where: { Easing.key($0.name) == how.joined() }) { return (d, p.name) }
            }
        }
        return nil
    }

    /// The entry of this name, or the one people mean by it.
    static func known(_ name: String, _ kinds: Set<EffectDef.Kind>?) -> EffectDef? {
        let pool = EffectRegistry.shared.all.filter { kinds?.contains($0.kind) ?? true }
        // (An effect of the user's own can be called like one of ours. Its id is what it was promised under.)
        for k in forms(name) { if let d = pool.first(where: { Easing.key($0.id) == k }) ?? pool.first(where: { Easing.key($0.name) == k }) { return d } }
        if let s = styled(name), let d = pool.first(where: { $0.kind == .filter && isCalled($0, s) }) { return d }
        return effect(name, kinds)
    }

    /// “Remove the black background”, “white bg removal” and “remove background black”: the color of what is to go. (“Remove the background with white” wants that color in its place.)
    private static func gone(_ w: [String]) -> String? {
        let off = ["remove", "removes", "removed", "removing", "removal", "remover", "delete", "erase", "without", "no"]
        guard w.count < 9, !Set(w).isDisjoint(with: off), let i = w.firstIndex(where: ["background", "backdrop", "bg"].contains) else { return nil }
        return [w[..<i].last, w[(i + 1)...].first { !off.contains($0) }].compactMap { $0 }.first(where: colors.contains)
    }

    /// The words before the last one of “night vision look” and “comic book style”: an effect that is really called that is meant, and no color grade.
    static func styled(_ s: String) -> String? {
        let w = Op.words(s)
        guard w.count > 1, ["look", "looks", "style", "vibe", "aesthetic"].contains(w[w.count - 1]) else { return nil }
        let name = w.dropLast().joined(separator: " "), keys = [Easing.key(s), Easing.key(name)]
        return LookStore.shared.all.contains { keys.contains(Easing.key($0.name)) } ? nil : name
    }

    /// The look that is meant by the name of an effect: “cinematic”, and also “warm look”, where “warm” alone is a color.
    static func lookCalled(_ s: String) -> Look? {
        guard let n = styled(s), !EffectRegistry.shared.all.contains(where: { $0.kind == .filter && isCalled($0, n) }) else { return known(s, [.filter, .audio]) == nil ? look(s) : nil }
        return anyLook(s)
    }

    private static func isCalled(_ d: EffectDef, _ name: String) -> Bool { let k = forms(name); return k.contains(Easing.key(d.id)) || k.contains(Easing.key(d.name)) }

    static let colors: Set<String> = ["black", "white", "gray", "grey", "red", "orange", "yellow", "gold", "green", "teal", "cyan", "blue", "navy", "purple", "violet", "pink", "magenta", "brown", "silver"]
    private static let fillers: Set<String> = ["to", "through", "from", "into", "via", "the", "a", "with", "in"]

    /// The words of a name without the direction and the color in it, and what those are.
    private static func parts(_ name: String) -> (rest: [String], way: Way?, color: String?) {
        let (rest, way) = Way.take(Way.words(name))
        guard let c = rest.first(where: colors.contains) else { return (rest, way, nil) }
        return (rest.filter { $0 != c && !fillers.contains($0) }, way, c)
    }

    /// "wipe left", "slideup", "horizontal blur", "dip to red": the entry without what the name says about its settings.
    static func turned(_ name: String, _ kinds: Set<EffectDef.Kind>?, note: ((String) -> Void)? = nil) -> EffectDef? {
        let (rest, way, color) = parts(name), head = rest.joined(separator: " "), cuts = kinds == [.transition]
        guard way != nil || color != nil else { return nil }
        if color != nil {
            if cuts, ["", "fade", "dissolve", "dip", "cut"].contains(head) { return EffectRegistry.shared["dipToColor"] }
            if way == nil { return known(head, kinds).flatMap { d in d.params.contains { $0.kind == .color } ? d.id == "cutout" && gone(Op.words(name)) != nil ? EffectRegistry.shared["colorKey"] : d : nil } }
        }
        guard let way, !head.isEmpty else { return nil }
        // (A soft wipe is "smooth left" for some.)
        let found = [head, "\(head) wipe", head == "motion blur" ? "linear blur" : ""].compactMap { known($0, kinds) ?? (cuts ? EffectRegistry.shared.find($0, kinds: kinds) : nil) }
        if let d = found.first(where: { !way.values($0).isEmpty }) { return d }
        guard let d = found.first, cuts || way.side != nil || way.level != nil else { return nil }
        if way.side != nil || way.level != nil { note?("“\(d.name)” has no direction, so that part of “\(name)” was ignored.") }
        return d
    }

    /// Motion blur follows what moves in the picture. Who gives an angle or a length means the one that goes in a direction.
    static func fitting(_ name: String, _ settings: [String: JSON]) -> String {
        let way: Set<String> = ["angle", "direction", "length", "distance"]
        return Easing.key(name) == "motionblur" && settings.keys.contains { way.contains(Easing.key($0)) } ? "linear blur" : name
    }

    /// What a name says about the settings of the entry it leads to: "slide from left", "iris out", "fade to white", "star iris", or one of its presets.
    static func more(_ name: String, _ d: EffectDef) -> [String: JSON] {
        let k = Easing.key(name)
        if let a = about(name, d), let v = a.value { return [a.setting: .string(v)] }
        if let e = entry(name, [d.kind]), e.def.id == d.id, e.more.hasPrefix(" ") { return ["preset": .string(String(e.more.dropFirst()))] }
        guard Easing.key(d.id) != k, Easing.key(d.name) != k, d.kind == .transition || !d.tags.contains(where: { Easing.key($0) == k }) || d.presets.contains(where: { Easing.key($0.name) == k }) else { return [:] }
        if let p = d.presets.first(where: { Easing.key($0.name) == k })?.name ?? ready(name, [d.kind]).flatMap({ $0.def.id == d.id ? $0.preset : nil }) { return ["preset": .string(p)] }
        let (rest, way, color) = parts(name), own = Set(Way.words(d.name) + Way.words(d.id))
        var out: [String: JSON] = [:]
        if d.kind == .transition { for w in rest where !own.contains(w) { for s in d.params where s.kind == .choice { if let o = s.options.first(where: { $0.id == (w == "reveal" ? "uncover" : w) }) { out[s.id] = .string(o.id) } } } }
        // (Directions stay words, so the answer can say them.)
        for v in way?.values(d) ?? [] { out[v.spec.id] = way?.said(v.spec).map { .string($0) } ?? v.value }
        if let color, !own.contains(color), let s = d.params.first(where: { $0.kind == .color }) { out[s.id] = .string(color) }
        return out
    }

    /// Something of the library that another command puts in place.
    struct Place {
        let name: String, what: String, command: String
        /// What to ask that command for: as it was written when there is a direction, a color or a preset in it.
        let said: String
        /// It is really called that, or a word that hardly means anything else.
        var sure = true
        /// The argument of the command that names it.
        var arg: String { command.drop { $0 != "_" }.dropFirst().description }
        /// “Rise” is a motion: use apply_motion {"clip": "<the clip>", "motion": "Rise"}. The command alone was followed by its name as the value.
        var hint: String {
            let clip: JSON? = ["add_generator": nil, "add_title": nil, "add_transition": .some("<the clip after the cut>")][command] ?? .some("<the clip>")
            return "“\(name)” is \(what): use \(Show.call(command, .object([arg: .string(command == "add_transition" ? said : name), "clip": clip, "texts": command == "add_title" ? ["<your words>"] : nil].compactMapValues { $0 })))."
        }
    }

    /// Where something is that was looked for in the wrong place: “Rise” is a motion, for apply_motion. What is really called that goes first, then
    /// what people call that: one word can mean something on several lists. `onto` a clip no title goes, as it is a clip of its own.
    static func place(_ name: String, except command: String, onto: Bool = false) -> Place? {
        guard name.utf8.count < 400 else { return nil }
        let key = Easing.key(name), r = PresetRegistry.shared
        guard !key.isEmpty else { return nil }
        func same(_ id: String, _ n: String) -> Bool { Easing.key(id) == key || Easing.key(n) == key }
        let how: [EffectDef.Kind: (what: String, command: String)] = [.filter: ("an effect", "add_effect"), .audio: ("a sound effect", "add_effect"), .generator: ("a generator, which makes a picture of its own", "add_generator"), .transition: ("a transition for a cut", "add_transition")]
        // (A cut comes last: on a clip a flash is rather a movement.)
        let cuts: Set<EffectDef.Kind> = [.transition], others = Set(how.filter { $0.value.command != command }.keys)
        func found(_ d: EffectDef?) -> Place? { d.flatMap { d in how[d.kind].map { Place(name: d.name, what: $0.what, command: $0.command, said: more(name, d).isEmpty ? d.name : name) } } }
        func entry(_ kinds: Set<EffectDef.Kind>) -> Place? { found(EffectRegistry.shared.all.first { kinds.contains($0.kind) && same($0.id, $0.name) }) }
        func other(_ n: String?, _ what: String, _ c: String) -> Place? { c == command ? nil : n.map { Place(name: $0, what: what, command: c, said: $0) } }
        if let p = entry(others.subtracting(cuts)) ?? other(r.motions.first { same($0.id, $0.name) }?.name, "a motion", "apply_motion") ?? (onto ? nil : other(r.titles.first { same($0.id, $0.name) }?.name, "a title", "add_title")) { return p }
        if let p = other(r.stacks.first { same($0.id, $0.name) }?.name, "a stack of effects", "apply_stack") ?? other(LookStore.shared.all.first { same($0.id, $0.name) }?.name, "a look", "apply_look") ?? entry(others.intersection(cuts)) { return p }
        // (On a clip, “soft” and “simple” fit anything: they are no look, title or cut.)
        if onto, Read.degree(name) != nil { return nil }
        let common = onto && Effects.common.contains(key)
        if let p = found(known(name, others.subtracting(cuts)) ?? ready(name, others.subtracting(cuts))?.def) ?? other(looksByWord[key], "a look", "apply_look") ?? other(stacksByWord[key] ?? styled(name).map(Easing.key).flatMap { looksByWord[$0] == nil ? stacksByWord[$0] : nil }, "a stack of effects", "apply_stack") { return p }
        let head = parts(name).rest.joined(separator: " "), moves = MotionWords.meant(name)
        // (A fade with a color in it goes through that color. “Fade” alone is the one from picture to picture.)
        let dip = others.contains(.transition) && !head.isEmpty ? turned(name, cuts).flatMap { $0.id == "dipToColor" ? $0 : nil } : nil
        // (“Fade in and out” is two of them, and apply_motion knows it.)
        var meant = other(moves.count > 1 ? name : moves.first, "a motion", "apply_motion") ?? (common ? nil : other(titlesByWord[key], "a title", "add_title")) ?? look(name).flatMap { l in other(l.name, "a look", "apply_look").map { Place(name: $0.name, what: $0.what, command: $0.command, said: Effects.dosed(name) == nil ? $0.said : name) } } ?? (common ? nil : found(effect(name, others) ?? dip ?? known(head, others)))
        meant?.sure = false
        return meant
    }

    /// The same as a sentence, or nothing: " “Rise” is a motion: use apply_motion."
    static func elsewhere(_ name: String, except command: String) -> String { place(name, except: command).map { " " + $0.hint } ?? "" }

    /// The entry that is usually meant by a word.
    static func effect(_ word: String, _ kinds: Set<EffectDef.Kind>?) -> EffectDef? { entry(word, kinds)?.def }

    /// With what its line says after the id: ".temperature=30" or " Cathedral".
    private static func entry(_ word: String, _ kinds: Set<EffectDef.Kind>?) -> (def: EffectDef, more: Substring)? {
        // (A “cinematic look” is one: only what is no word for a look can be an effect's.)
        let plain = styled(word).flatMap { looksByWord[Easing.key($0)] == nil ? forms($0) : nil } ?? []
        for kind in [EffectDef.Kind.filter, .audio, .transition, .generator] where kinds?.contains(kind) ?? true {
            for w in forms(word) + (kind == .filter ? plain : []) { if let l = tables[kind]?[w], case let id = l.prefix(while: { $0 != "." && $0 != " " }), let d = EffectRegistry.shared[String(id)] { return (d, l.dropFirst(id.count)) } }
        }
        return nil
    }

    /// The setting an effect was named by ("contrast", "warm"), with what it has to be for that.
    static func about(_ name: String, _ d: EffectDef) -> (setting: String, value: String?)? {
        if d.id == "equalizer", let s = ["bass": "low", "morebass": "low", "treble": "high"][Easing.key(name)] { return (s, nil) }
        guard let e = entry(name, [d.kind]), e.def.id == d.id, e.more.hasPrefix("."), case let p = e.more.dropFirst().split(separator: "=").map(String.init), let s = p.first else { return nil }
        return (s, p.count > 1 ? p[1] : nil)
    }

    /// What a word means to the ear: a sound effect, and the preset of it that goes by that name, like “Chipmunk” or “Next Room”.
    static func sound(_ name: String) -> (def: EffectDef, preset: EffectPreset?)? {
        find(name, kinds: [.audio]).map { d in (d, more(name, d)["preset"]?.text.flatMap { n in d.presets.first { $0.name == n } }) }
    }

    /// The word as it is, and without what goes without saying ("VHS effect", "whip transition", "dust and scratches") or a small ending ("glitchy", "sparkles").
    private static func forms(_ s: String) -> [String] {
        let k = Easing.key(s), bare = Op.words(s).filter { !["and", "a", "the", "add", "some"].contains($0) }.joined()
        let ends = ["effect", "effects", "filter", "transition", "generator"].filter { k.hasSuffix($0) && k.count > $0.count }.map { String(k.dropLast($0.count)) }
        let all = [k] + ends + (bare == k || bare.isEmpty ? [] : [bare]) + (gone(Op.words(s)).map { ["remove\($0)background"] } ?? [])
        return all + all.filter { $0.count > 4 && ($0.hasSuffix("y") || $0.hasSuffix("s")) }.map { String($0.dropLast()) }
    }

    private static let looksByWord = read(looks)
    /// These can be said of a movement or an effect, too.
    private static let looksAskedFor = ["spring": "Clear Morning", "dramatic": "Teal Punch", "cute": "Blush", "ethereal": "Cloud Nine", "dreamy": "Cloud Nine", "evening": "Honey Hour", "sunrise": "Honey Hour", "cozy": "Honey Hour", "cosy": "Honey Hour", "candlelight": "Candle Room"]

    /// The look that is usually meant by a word like "cinematic". One that is really called that goes first, and the user's own before ours.
    /// - Parameter asked: Somebody wants a look, and not an effect that this may be, too.
    static func look(_ word: String, asked: Bool = false) -> Look? {
        let k = Easing.key(word), list = LookStore.shared.all, all = list.filter { $0.origin == .mine } + list.filter { $0.origin == .builtIn }
        func by(_ w: String) -> String? { looksByWord[w] ?? (asked ? looksAskedFor[w] : nil) }
        for w in [k, k.hasSuffix("look") ? String(k.dropLast(4)) : k] {
            if let l = all.first(where: { Easing.key($0.name) == w || Easing.key($0.id) == w }) ?? (by(w) ?? (w == k ? nil : looksAskedFor[w])).flatMap({ n in all.first { $0.name == n } }) { return l }
        }
        guard word.utf8.count < 400, !denies(word) else { return nil }
        // "the Golden Reel look, please"
        let parts = Op.words(word), said = styled(word) ?? word
        if let l = all.first(where: { l in let n = Op.words(l.name); return n.count > 1 && parts.indices.contains { parts[$0...].starts(with: n) } }) { return l }
        // "dark and moody", "warm vintage": the first word that says something. (Not in the name of an effect: “Night Vision” is one.)
        guard parts.count > 1, parts.count < (asked ? 9 : 5), !EffectRegistry.shared.all.contains(where: { $0.kind == .filter && isCalled($0, said) }) else { return nil }
        // (One word is not enough when others say something else: “subtle vignette” and “cinematic zoom” are none, unless somebody calls them a look.)
        let some = parts.filter { !["a", "an", "the", "and", "very", "more", "with", "of", "effect"].contains($0) }
        let named = some.filter { !["look", "looks", "style", "grade", "grading", "filter", "vibe", "mood", "feel", "tone", "tones", "colors", "colours", "aesthetic", "atmosphere"].contains($0) }
        let own = named.filter { $0 == "light" || Read.degree($0) == nil }, telling = own.isEmpty ? named : own
        // (Several words that are one: “high contrast black and white”.)
        let long = stride(from: telling.count, to: 1, by: -1).lazy.compactMap { n in (0...(telling.count - n)).lazy.compactMap { looksByWord[telling[$0..<($0 + n)].joined()] }.first.map { (name: $0, words: n) } }.first
        let hits = long.map { [$0.name] } ?? telling.compactMap(by)
        // (“Silent film” is an effect, and no look for “film”.)
        guard let n = hits.first(where: { !isOpposite($0, parts) }), long?.words == telling.count || known(said, [.filter]) == nil,
              asked || named.count < some.count || long?.words ?? hits.count == telling.count || Set(hits).count < hits.count else { return nil }
        return all.first { $0.name == n }
    }

    /// What such words want, and the looks that are the opposite of it: “warm and moody” is no blue night.
    private static let opposites: [(words: Set<String>, looks: Set<String>)] = [
        (["warm", "warmer", "golden", "orange", "sunny", "earth", "earthy"], ["North Light", "Glacier", "After the Rain", "Midnight Blue", "Moon Garden", "Party Flash", "Chrome Dream", "Office Green"]),
        (["cold", "colder", "cool", "cooler", "icy", "blue"], ["Honey Hour", "Candle Room", "Terracotta", "Golden Reel", "Old Postcard", "Attic Reel", "Sodium Glow", "Tea Stain"]),
        (["dark", "darker", "night"], ["Clear Morning", "Daylight Studio", "Cloud Nine", "Glacier", "Party Flash"]),
        (["bright", "brighter", "airy"], ["Midnight Blue", "Moon Garden", "Candle Room", "Sodium Glow", "Hard Shadow"]),
        (["desaturated", "muted"], ["Carnival", "Teal Punch", "Cross Current", "Neon Alley", "Party Flash", "Clear Morning"]),
        (["vivid", "vibrant", "colorful", "colourful", "saturated"], ["After the Rain", "Faded Denim", "Silver", "Hard Shadow", "Tea Stain"])]

    static func isOpposite(_ look: String, _ words: [String]) -> Bool { opposites.contains { $0.looks.contains(look) && !$0.words.isDisjoint(with: words) } }

    /// “Not too dark” and “less saturated” want the opposite of the word that says something in them.
    static func denies(_ s: String) -> Bool { s.utf8.count < 400 && !Set(Op.words(s)).isDisjoint(with: ["no", "not", "without", "less", "never", "too"]) }

    /// The same, or a look that has these words in it, one of the category, or one that is spelled nearly like that. (“Off” isn't in Office Green.)
    static func anyLook(_ word: String) -> Look? {
        guard word.utf8.count < 400 else { return nil }
        // (“Night to day” wants the day.)
        if let to = word.range(of: " to ", options: [.caseInsensitive, .backwards]), look(String(word[..<to.lowerBound])) != nil { return anyLook(String(word[to.upperBound...])) }
        if let l = look(word, asked: true) { return l }
        let all = Op.words(word), some = all.filter { !["look", "grade", "grading", "color", "colors", "colour", "colours", "tone", "tones", "mood", "feel", "vibe", "style"].contains($0) }, said = some.joined(separator: " ")
        guard !denies(word), !noLook(word), some.contains(where: { $0.count > 2 && !Effects.vague.contains($0) }) else { return nil }
        if some.count < all.count, let l = look(said, asked: true) { return l }
        return LookStore.shared.find(said).flatMap { Easing.key($0.name).contains(Easing.key(said)) ? nil : $0 } ?? Library.looks(fitting: said).first
    }

    /// Whether one is really called that.
    static func isLook(_ word: String) -> Bool { let k = Easing.key(word); return LookStore.shared.all.contains { Easing.key($0.name) == k || Easing.key($0.id) == k } }

    /// “None”, “no look” and “original colors”: the one that is on is to go.
    static func noLook(_ s: String) -> Bool {
        guard s.utf8.count < 400 else { return false }
        let gone: Set<String> = ["none", "no", "off", "nothing", "without", "remove", "delete", "false", "null"], plain: Set<String> = ["original", "normal", "reset", "ungraded"]
        let w = Set(Op.words(s)).subtracting(["look", "looks", "filter", "grade", "grading", "effect", "the", "any"]), kind = w.subtracting(["color", "colors"])
        return !isLook(s) && (!w.isEmpty && w.isSubset(of: gone) || !kind.isEmpty && kind.isSubset(of: plain))
    }

    private static let titlesByWord = read(titles), stacksByWord = read(stacks)

    /// The title design that is usually meant by a word like "lower third".
    static func title(_ word: String) -> TitlePreset? {
        pick(word, PresetRegistry.shared.titles, titlesByWord, \.id, \.name, \.tags, ["title", "text", "caption", "captions", "design", "style", "template"]) ?? PresetRegistry.shared.title(word).flatMap { t in
            // “Rome” stands in “Chrome Y2K”, and isn't meant by it.
            Op.words(t.name).contains { w in Op.words(word).first.map(w.hasPrefix) ?? false } ? t : nil
        }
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

    // MARK: Curves

    /// Curves as easings.net and GSAP know them, for the way in, the way out and both; "power2" and "cubic" are the same.
    private static let families: [String: [CubicEase]] = [
        "sine": [CubicEase(0.12, 0, 0.39, 0), CubicEase(0.61, 1, 0.88, 1), CubicEase(0.37, 0, 0.63, 1)],
        "quad": [CubicEase(0.11, 0, 0.5, 0), CubicEase(0.5, 1, 0.89, 1), CubicEase(0.45, 0, 0.55, 1)],
        "cubic": [CubicEase(0.32, 0, 0.67, 0), CubicEase(0.33, 1, 0.68, 1), CubicEase(0.65, 0, 0.35, 1)],
        "quart": [CubicEase(0.5, 0, 0.75, 0), CubicEase(0.25, 1, 0.5, 1), CubicEase(0.76, 0, 0.24, 1)],
        "quint": [CubicEase(0.64, 0, 0.78, 0), CubicEase(0.22, 1, 0.36, 1), CubicEase(0.83, 0, 0.17, 1)],
        "circ": [CubicEase(0.55, 0, 1, 0.45), CubicEase(0, 0.55, 0.45, 1), CubicEase(0.85, 0, 0.15, 1)],
    ]
    /// Those of Material Design and CSS.
    private static let single: [String: CubicEase] = [
        "sharp": CubicEase(0.4, 0, 0.6, 1), "standard": CubicEase(0.2, 0, 0, 1), "material": CubicEase(0.4, 0, 0.2, 1), "fastoutslowin": CubicEase(0.4, 0, 0.2, 1), "linearoutslowin": CubicEase(0, 0, 0.2, 1),
        "fastoutlinearin": CubicEase(0.4, 0, 1, 1), "emphasized": CubicEase(0.05, 0.7, 0.1, 1), "swift": CubicEase(0.55, 0, 0.1, 1), "swiftout": CubicEase(0.55, 0, 0.1, 1), "stepstart": CubicEase(0, 1, 0, 1),
    ]
    private static let curves = read("""
        easyEase: smooth step, auto, bezier, slow in slow out, eased, normal, soft
        glide: slow, long
        snappy: exponential, quick
        elastic: rubber, rubber band
        overshoot: bouncy
        steps: stepped, stop motion
        linear: power0
        """)

    /// A curve by any of its names: "easeOutCubic", "power3.inOut", "back.out(1.7)", "swing", or by what its words say. `note` tells what was left out.
    static func curve(_ s: String, note: ((String) -> Void)? = nil) -> EaseCurve? { called(s, note) ?? saying(String(s.prefix { $0 != "(" })) }

    private static func called(_ s: String, _ note: ((String) -> Void)? = nil) -> EaseCurve? {
        let head = String(s.prefix { $0 != "(" }), k = Easing.key(head)
        let ways = [("inout", 2), ("out", 1), ("in", 0)], bare = k.replacingOccurrences(of: "ease", with: "")
        let found = ways.lazy.compactMap { w, i in bare.hasPrefix(w) ? (String(bare.dropFirst(w.count)), i) : bare.hasSuffix(w) ? (String(bare.dropLast(w.count)), i) : nil }.first
        // Without "in" or "out" it is the way GSAP reads it: quick at first, then slowing down. "swing" is jQuery's.
        var (family, way) = bare == "swing" ? ("sine", 2) : found ?? (bare, 1)
        if family.hasPrefix("power"), let n = Int(family.dropFirst(5)), 1...4 ~= n { family = ["quad", "cubic", "quart", "quint"][n - 1] }
        if way == 1, k.hasPrefix("ease"), found == nil { way = 2 }
        if let c = families[family] { return EaseCurve(id: "custom", name: "ease\(["In", "Out", "InOut"][way])\(family.prefix(1).uppercased() + family.dropFirst())", shape: .bezier(c[way])) }
        if let c = single[k] ?? single[bare] { return EaseCurve(id: "custom", name: head.trimmingCharacters(in: .whitespaces), shape: .bezier(c)) }
        let plain = head == s
        guard let e = (plain ? nil : Easing.named(head)) ?? Easing.named(s) ?? curves[k].flatMap(Easing.named) else { return nil }
        if !plain, e.id != "custom" { note?("The numbers in “\(s)” were ignored: \(e.id) \(e.about).") }
        return e
    }

    /// What the words of a name say when nothing is called that: "soft start and end", "constant speed", "sinusoidal ease out",
    /// "kCAMediaTimingFunctionEaseInEaseOut".
    private static func saying(_ s: String) -> EaseCurve? {
        let w = Op.words(s), set = Set(w)
        func has(_ x: String...) -> Bool { !set.isDisjoint(with: x) }
        if has("instant", "instantly", "jump", "jumps", "cut", "hold", "discrete", "immediate", "immediately") { return Easing.named("hold") }
        if has("linear", "constant", "uniform", "even", "evenly", "steady", "no", "without") { return Easing.named("linear") }
        // Which end is soft; a quick start is a soft end.
        var quick = false, start = false, end = false
        for x in w {
            if ["fast", "quick", "quickly", "hard", "sudden"].contains(x) { quick = true }
            if ["slow", "slowly", "soft", "softly", "gentle", "gently", "smooth", "smoothly", "easy", "ease"].contains(x) { quick = false }
            if ["in", "start", "beginning", "begin", "accelerate", "acceleration"].contains(x) { if quick { end = true } else { start = true } }
            if ["out", "end", "ending", "finish", "stop", "decelerate", "deceleration"].contains(x) { if quick { start = true } else { end = true } }
        }
        let side = start && end ? "InOut" : start ? "In" : end ? "Out" : ""
        let also = ["sinusoidal": "sine", "quadratic": "quad", "exponential": "expo", "circular": "circ", "quartic": "quart", "quintic": "quint"]
        let plain: Set<String> = ["ease", "easing", "in", "out", "accelerate", "decelerate", "default"]
        if let own = w.lazy.map({ also[$0] ?? $0 }).first(where: { !plain.contains($0) && (families[$0] != nil || Easing.named($0) != nil) }) { return called(own + side) ?? called(own) }
        if !side.isEmpty { return Easing.named("ease" + side) }
        if has("cinematic", "smootherstep", "silky", "buttery") { return Easing.named("smooth") }
        if has("rough", "jitter", "jittery") { return Easing.named("stutter") }
        return has("bezier", "natural", "organic", "gradual", "gradually", "sigmoid", "easing", "both", "true", "yes") || has("s") && has("curve") ? Easing.named("easyEase") : nil
    }

    // MARK: By name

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

    /// The presets of sound effects, too.
    static var allPresets: [(word: String, name: String)] { (tables[.audio] ?? [:]).compactMap { w, l in l.firstIndex(of: " ").map { (w, String(l[l.index(after: $0)...])) } } }
    /// The same for the other words.
    static var allLooks: [(word: String, name: String)] { looksByWord.map { ($0.key, $0.value) } }
    static var allTitles: [(word: String, name: String)] { titlesByWord.map { ($0.key, $0.value) } }
    static var allStacks: [(word: String, name: String)] { stacksByWord.map { ($0.key, $0.value) } }

    // MARK: Did you mean

    /// " Did you mean “Glow”?", or nothing when no name comes close.
    static func meant(_ s: String, _ names: [String]) -> String { near(s, names).map { " Did you mean “\($0)”?" } ?? "" }
    static func near(_ s: String, _ names: [String]) -> String? { Slug.near(s, names) }

    /// Every entry these words lead to, for a test that they all exist.
    static var all: [(word: String, id: String, kind: EffectDef.Kind)] { tables.flatMap { t in t.value.map { ($0.key, String($0.value.prefix { $0 != "." && $0 != " " }), t.key) } } }
}

public extension EffectDef {
    /// The preset of an effect that somebody means who looks for it by such words. (For all effects at once, as what the words mean takes a
    /// while to find out.) Sounds also have names that people gave them: "karaoke" is Voice Isolation without the voice.
    static func presets(meant query: String) -> (EffectDef) -> EffectPreset? {
        let words = SearchWords(query), sound = Words.sound(query)
        return { d in (d.id == sound?.def.id ? sound?.preset : nil) ?? d.preset(for: words) }
    }
}
