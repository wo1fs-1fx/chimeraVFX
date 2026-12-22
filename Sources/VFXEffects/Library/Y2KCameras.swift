import VFXCore

/// Cameras of around 2000. All but the first run the picture through the block coder of Bad Compression.
extension Y2KEffects {
    static let digicam = EffectDef(
        "digicam", "Early Digicam", .y2k,
        about: "A pocket digital camera of the early 2000s: hard flash that falls off into the dark, burnt-out highlights, a color cast, speckled shadows, oversharpened edges and an orange date.",
        tags: ["2000s", "flash", "party", "date stamp", "ccd", "point and shoot", "nostalgia", "y2k", "snapshot", "camera", "digital camera", "photo", "flash photo", "old camera", "indie sleaze", "weirdcore", "early 2000s", "night out"],
        params: [
            .percent("flash", "Flash", 60, 0...100, "Light from the camera: bright in the middle, dark behind"),
            .percent("harsh", "Harshness", 55, 0...100, "Hard contrast and highlights that burn out"),
            .percent("sharp", "Sharpening", 60, 0...150, "Bright and dark lines around edges"),
            .percent("noise", "Color Noise", 50, 0...100, "Colored speckles, mostly in the shadows"),
            .choice("cast", "Color Cast", "green", [("none", "None"), ("green", "Cool Green"), ("magenta", "Magenta"), ("blue", "Blue"), ("yellow", "Lamp Yellow")], "The white balance it got wrong"),
            .percent("tint", "Cast Strength", 50, 0...100, "How wrong the white balance is").when("cast", "green", "magenta", "blue", "yellow"),
            .percent("smear", "Light Smear", 40, 0...100, "Thin upright streaks through bright lights"),
            .text("date", "Date", "'03 08 14", "Printed in orange at the bottom right; empty for none"),
        ],
        presets: [
            EffectPreset("House Party", ["flash": 90, "harsh": 75, "cast": "magenta", "noise": 60, "date": "'04 10 31"]),
            EffectPreset("Mall Trip", ["flash": 15, "harsh": 45, "cast": "green", "tint": 85, "smear": 70, "date": "2002/11/23 16:05"]),
            EffectPreset("Beach Day", ["flash": 0, "harsh": 90, "cast": "blue", "tint": 45, "noise": 25, "sharp": 80, "date": "07/19/2001"]),
            EffectPreset("Dim Bedroom", ["flash": 0, "harsh": 25, "cast": "yellow", "tint": 80, "noise": 100, "sharp": 40, "date": ""]),
        ],
        passes: [.run("exposed", scale: 0.5), .blur(scale: 0.5) { _ in 2.6 }, .run("streaks", scale: 0.25, input: 0), .blur(scale: 0.25, input: 0) { _ in 26 }, .run("photo")],
        assets: [.glyphs { p in pixelText(p.text("date")) }], animated: true,
        shader: ink + """
        // The picture under the camera's own light, with its contrast and its wrong white.
        static float3 shot(FX fx, P p, float2 uv) {
          float2 q = (uv - float2(0.5, 0.47)) * fx.size / min(fx.size.x, fx.size.y); float fall = 1.0 / (1.0 + 3.4 * dot(q, q));
          float3 c = toLinear(plain(fx.src(uv))) * mix(float3(1.0), (0.10 + 2.15 * fall) * float3(0.97, 1.0, 1.07), p.flash);
          float3 white = p.cast == 1 ? float3(0.80, 1.08, 0.98) : (p.cast == 2 ? float3(1.12, 0.84, 1.08) : (p.cast == 3 ? float3(0.80, 0.96, 1.26) : (p.cast == 4 ? float3(1.20, 1.0, 0.60) : float3(1.0))));
          c = toGamma(c * mix(float3(1.0), white, p.tint) * (1.0 + 0.45 * p.harsh)); c = contrastAround(c, 1.0 + 0.42 * p.harsh, 0.46);
          // Shadows never get quite black, and keep the cast.
          return c + (0.035 + 0.05 * p.tint * (white - 0.8)) * (1.0 - clamp(c * 2.0, 0.0, 1.0));
        }
        float4 exposed(FX fx, P p) { float a = fx.src().a; return float4(shot(fx, p, fx.uv) * a, a); }
        // A light too strong for the sensor spills over into its whole column.
        float4 streaks(FX fx, P p) {
          float3 s = 0.0; for (int i = 0; i < 40; i++) { float y = (float(i) + 0.5) / 40.0; float3 c = fx.pass(0, float2(fx.uv.x, y)).rgb; s += smoothstep(1.12, 1.6, luma(c)) * exp(-3.0 * abs(y - fx.uv.y)) * mix(c, float3(1.0), 0.5); }
          return float4(s / 40.0, 1.0);
        }
        float4 photo(FX fx, P p) {
          float a = fx.src().a; float3 c = shot(fx, p, fx.uv), soft = plain(fx.pass(1, fx.uv)), v = c;
          // Color is stored in small blocks, coarser than the light.
          float2 b = max(float2(1.0), 7.0 * fx.px); float3 low = plain(fx.pass(1, (floor(fx.pos / b) + 0.5) * b / fx.size)); v += 0.6 * ((low - luma(low)) - (v - luma(v))) * step(0.01, luma(low));
          v += (luma(c) - luma(soft)) * 1.9 * p.sharp;
          // Purple rims where dark meets a burnt-out light.
          float hot = smoothstep(0.9, 1.25, luma(plain(fx.pass(3, fx.uv))) * 0.5 + luma(soft) * 0.5) * (1.0 - smoothstep(0.5, 0.95, luma(c))); v += float3(0.30, 0.05, 0.46) * hot * p.harsh;
          v += (fx.pass(2, fx.uv).rgb * float3(3.4, 2.7, 3.6)) * p.smear + max(fx.pass(3, fx.uv).rgb - 0.75, 0.0) * 0.35 * p.harsh;
          // Speckles: soft colored blotches and fine grain, strongest in the dark.
          float k = floor(fx.time * 15.0), dark = 1.0 - 0.8 * smoothstep(0.1, 0.85, luma(v)); float2 g = fx.pos / fx.px;
          float3 blot = float3(vnoise(float3(g / 5.5, k * 7.3)), vnoise(float3(g / 6.5 + 40.0, k * 7.3)), vnoise(float3(g / 5.0 + 80.0, k * 7.3))) - 0.5, fine = hash33(float3(floor(fx.pos / max(1.0, 1.8 * fx.px)), k)) - 0.5;
          v += (blot * float3(0.34, 0.20, 0.42) + fine * 0.13) * dark * p.noise;
          v = clamp(v, 0.0, 1.0);
          // The date, with the glow of light that burnt it in. Titles and cutouts have no corner to print it on.
          float size = 5.2 * fx.px, full = letters(fx, 0) * 6.0 - 1.0; float2 q = (fx.pos - fx.size + float2(78.0, 70.0) * fx.px) / size + float2(full, 7.0); float near_ = 0.0, wide = 0.0;
          if (q.x > -3.0 && q.y > -3.0 && q.y < 10.0 && fx.src(1.0 - 3.0 / fx.size).a > 0.5) for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
            float2 n = floor(q) + float2(x, y); float2 d = n + 0.5 - q; float w = ink(fx, 0, n) * exp(-dot(d, d) * 2.4); near_ += w; wide += ink(fx, 0, n) * exp(-dot(d, d) * 0.5);
          }
          v = mix(v, float3(1.0, 0.50, 0.10), clamp(wide * 0.14, 0.0, 0.5)); v = mix(v, mix(float3(1.0, 0.46, 0.06), float3(1.0, 0.80, 0.38), smoothstep(0.8, 1.5, near_)), smoothstep(0.35, 0.8, near_));
          return premul(clamp(v, 0.0, 1.0), a);
        }
        """)

    /// What the small cameras share: the coder, frames that are held, and a small picture with noise of its own pixels.
    private static let small: String = GlitchEffects.coder + """
    // Noise that belongs to the pixels of the small picture.
    static float3 speck(FX fx, P p, float2 uv, float rate) { return hash33(float3(floor(fx.map(uv) * fx.size / fx.padS / pixelOf(fx, p)), floor(fx.time * rate) + 3.0)) - 0.5; }
    static float smallPixel(FX fx, float lines) { return max(min(fx.size.x, fx.size.y) / lines, 1.0); }

    """
    /// The frame that stands still until the next one is due, and the one before it.
    private static func held(_ fps: Double, _ time: Double, _ count: Int = 2) -> [Double] {
        let step = 1 / max(fps, 0.5), since = time - (time / step + 1e-6).rounded(.down) * step
        return (0..<count).map { -min(time, since + Double($0) * step) }
    }

    static let flipPhone = EffectDef(
        "flipPhone", "Flip Phone Camera", .y2k,
        about: "Video from a folding phone of the early 2000s: a tiny, soft, washed-out picture in blocks, with frames that lag and smear. The camera display with battery and signal can be shown over it.",
        tags: ["2000s", "mobile", "low quality", "3gp", "cell phone", "pixelated", "nostalgia", "y2k", "camera", "old phone", "quality loss", "old mobile", "phone video", "first phone", "phone"],
        params: [
            .number("lines", "Resolution", 144, 48...480, .none, "Lines of picture; early phones had 144 or fewer", slider: 72...240),
            .percent("washed", "Washed Out", 65, 0...100, "Pale blacks, weak color and a sickly tint"),
            .percent("blocks", "Compression", 45, 0...100, "Blocks and crawling edges from a tiny file"),
            .percent("noise", "Noise", 40, 0...100, "Speckles from a poor sensor"),
            .number("fps", "Frames per Second", 10, 1...30, .none, "Fewer frames hang longer"),
            .percent("lag", "Ghosting", 45, 0...100, "Movement leaves a copy of the frame before"),
            .toggle("smooth", "Smooth Pixels", true, "Joins the pixels softly; off shows them as squares"),
            .toggle("display", "Camera Display", false, "Battery, signal and a recording clock, as on the phone's own screen"),
        ],
        presets: [
            EffectPreset("On Its Own Screen", ["smooth": false, "display": true, "lines": 160]),
            EffectPreset("Concert Clip", ["lines": 120, "blocks": 80, "noise": 80, "washed": 35, "fps": 8]),
            EffectPreset("Sent by Message", ["lines": 96, "blocks": 65, "fps": 6, "lag": 80]),
            EffectPreset("Better Model", ["lines": 240, "blocks": 25, "noise": 25, "fps": 15, "washed": 45]),
        ],
        passes: GlitchEffects.coderSteps + [.run("show")],
        assets: [.glyphs { p in pixelText(p.bool("display") ? "0123456789: REC" : "") }, .glyphs { p in pixelText(p.bool("display") ? "OptionsBack" : "") }],
        memory: .frames { p, _, time in held(p["fps"], time) }, animated: true,
        shader: small + ink + """
        static float pixelOf(FX fx, P p) { return smallPixel(fx, p.lines); }
        static float4 incoming(FX fx, P p, float2 uv) {
          float4 now = fx.echo(0, uv), s = mix(now, fx.echo(1, uv), p.lag * 0.5); float3 c = plain(s), n = speck(fx, p, uv, p.fps); float l = luma(c), w = p.washed;
          // Weak colors, green in the shadows and pink in the light, over a gray that should have been black.
          c = mix(float3(l), c, 1.0 - 0.42 * w) * mix(float3(1.0), float3(1.03, 0.96, 0.98), w); c = pow(max(c, 0.0), float3(1.0 - 0.18 * w)) * (1.0 - 0.16 * w) + float3(0.085, 0.105, 0.12) * w;
          c = c * (1.0 + 0.16 * w) + (l * 0.05 * w); c += (n * float3(0.14, 0.10, 0.17) + n.x * 0.10) * p.noise * (1.1 - 0.6 * l);
          float2 q = uv - 0.5; c *= 1.0 - 0.38 * w * dot(q, q) * 1.6;
          return premul(clamp(c, 0.0, 1.0), s.a);
        }
        static float4 coarse(FX fx, P p, int2 block, int2 freq) { float a = 0.1 + 7.0 * p.blocks * p.blocks * (0.7 + 0.6 * hash12(float2(block))); return float4(a, a * 1.3, 0.7 * p.blocks, 0.0); }
        static float box(float2 q, float2 from, float2 size) { return step(from.x, q.x) * step(from.y, q.y) * step(q.x, from.x + size.x) * step(q.y, from.y + size.y); }
        float4 show(FX fx, P p) {
          float4 c = decoded(fx, p, 4, fx.uv, p.smooth);
          if (!p.display) return c;
          // The phone's display, drawn in the picture's own pixels: q counts from the left or right edge, whichever is nearer.
          float s = pixelOf(fx, p); float2 n = floor(fx.size / s), q = floor(fx.pos / s) + 0.5; float r = n.x - q.x, low = n.y - q.y, on = 0.0, dim = 0.0;
          dim = max(step(q.y, 13.0), step(low, 13.0));
          // Signal bars, and a battery that is slowly running out.
          for (int i = 0; i < 4; i++) on = max(on, box(q, float2(4.0 + 3.0 * float(i), 8.0 - 2.0 * float(i)), float2(2.0, 3.0 + 2.0 * float(i))) * (i < 3 || fract(fx.time * 0.3) < 0.7 ? 1.0 : 0.3));
          float frame = box(float2(r, q.y), float2(4.0, 3.0), float2(16.0, 8.0)) - box(float2(r, q.y), float2(5.0, 4.0), float2(14.0, 6.0)); on = max(on, max(frame, box(float2(r, q.y), float2(20.0, 5.0), float2(2.0, 4.0))));
          for (int i = 0; i < 2; i++) on = max(on, box(float2(r, q.y), float2(6.0 + 4.0 * float(i), 5.0), float2(3.0, 4.0)));
          float3 ink_ = float3(0.93, 0.97, 1.0); float mid = floor(n.x * 0.5) - 27.0, text = 0.0, rec = 0.0;
          if (q.y > 3.0 && q.y < 11.0 && q.x > mid && q.x < mid + 54.0) { int n = int(fx.time), i = int(q.x - mid) / 6; int row[9] = {12, 13, 14, 11, n / 600 % 10, n / 60 % 10, 10, n / 10 % 6, n % 10}; text = ink(fx, 0, float2(q.x - mid + float(row[i] - i) * 6.0, q.y - 3.0)); rec = i < 3 ? 1.0 : 0.0; }
          if (low > 2.0 && low < 11.0) { float row = 10.0 - low; if (q.x > 4.0 && q.x < 46.0) text = max(text, ink(fx, 1, float2(q.x - 4.0, row))); if (r > 4.0 && r < 28.0) text = max(text, ink(fx, 1, float2(69.0 - r, row))); }
          if (rec > 0.5 && fract(fx.time) > 0.6) text *= 0.35;
          c.rgb = mix(c.rgb, float3(0.05, 0.09, 0.20) * c.a, dim * 0.62); c.rgb = mix(c.rgb, (rec > 0.5 ? float3(1.0, 0.32, 0.30) : ink_) * c.a, max(on, text));
          return c;
        }
        """)

    static let oldWebcam = EffectDef(
        "oldWebcam", "Old Webcam", .y2k,
        about: "A cheap webcam on top of a glowing monitor: small and noisy, lit by the screen, with colors and brightness that never settle and frames that drag. For video diaries and late-night chats.",
        tags: ["2000s", "chat", "vlog", "video call", "computer", "low quality", "noise", "nostalgia", "y2k", "camera", "old video", "selfie", "bedroom", "diary", "low light", "stream"],
        params: [
            .number("lines", "Resolution", 200, 60...600, .none, "Lines of picture", slider: 96...360),
            .percent("screen", "Screen Light", 60, 0...100, "Cold light from the monitor; the room behind goes dark"),
            .percent("drift", "Color Drift", 55, 0...100, "The white balance keeps wandering between green and pink"),
            .percent("hunt", "Exposure Hunting", 45, 0...100, "Brightness swells and falls as the camera tries to adjust"),
            .percent("noise", "Noise", 55, 0...100, "Grain, stripes and stuck pixels"),
            .percent("blocks", "Compression", 30, 0...100, "Blocks from a slow connection"),
            .number("fps", "Frames per Second", 12, 1...30, .none, "Fewer frames hang longer"),
        ],
        presets: [
            EffectPreset("Late Night Chat", ["screen": 100, "noise": 85, "drift": 40, "hunt": 30]),
            EffectPreset("Window Behind", ["screen": 0, "hunt": 100, "noise": 35, "drift": 70]),
            EffectPreset("Bad Connection", ["lines": 110, "blocks": 90, "fps": 4, "noise": 40]),
            EffectPreset("Good Light", ["screen": 20, "noise": 20, "drift": 25, "hunt": 15, "lines": 300, "blocks": 15, "fps": 20]),
        ],
        passes: GlitchEffects.coderSteps + [.run("show")],
        memory: .frames { p, _, time in held(p["fps"], time, 3) }, animated: true,
        shader: small + """
        static float pixelOf(FX fx, P p) { return smallPixel(fx, p.lines); }
        static float4 incoming(FX fx, P p, float2 uv) {
          float hold = floor(fx.time * p.fps + 1e-3) / p.fps, t = hold;
          // Long exposures in a dark room: the last frames are still there.
          float4 s = fx.echo(0, uv) * 0.6 + fx.echo(1, uv) * 0.27 + fx.echo(2, uv) * 0.13; float3 c = toLinear(plain(s));
          // The monitor lights what is near and in the middle; the room gets darker as the camera adjusts to it.
          float2 q = (uv - float2(0.5, 0.62)) * fx.size / min(fx.size.x, fx.size.y); float near_ = exp(-dot(q, q) * 2.6), flick = 0.93 + 0.14 * vnoise(float2(t * 1.3, 7.0));
          c *= mix(float3(1.0), 0.20 + 2.3 * near_ * flick * float3(0.78, 1.0, 1.38), p.screen);
          c *= exp2(p.hunt * (2.0 * vnoise(float2(t * 0.55, 1.0)) - 0.75 + 0.35 * sin(t * 2.1)));
          c = toGamma(c); float2 w = (float2(vnoise(float2(t * 0.35, 20.0)), vnoise(float2(t * 0.27, 30.0))) - 0.5) * p.drift;
          c *= 1.0 + float3(w.x * 0.55 + 0.05 * p.drift, -w.x * 0.45 + 0.05 * p.drift, w.y * 0.6 - 0.06 * p.drift); float l = luma(c);
          // A flat, milky curve that ends in hard whites, weak color, and the monitor's blue over everything.
          c = mix(float3(l), c, 0.68) * mix(float3(1.0), float3(0.84, 0.99, 1.15), p.screen); c = (1.0 - exp(-c * 1.75)) * 1.13 + float3(0.055, 0.065, 0.085); c = contrastAround(c, 1.06, 0.55);
          float2 cell = floor(fx.map(uv) * fx.size / fx.padS / pixelOf(fx, p)); float3 n = speck(fx, p, uv, p.fps); float dark = 1.15 - 0.8 * clamp(l, 0.0, 1.0);
          float stripe = (hash12(float2(cell.x, 3.0)) - 0.5) * 0.06 + (hash12(float2(cell.y, floor(fx.time * p.fps))) - 0.5) * 0.06, stuck = step(0.9993, hash12(cell + 9.0));
          c += (n * float3(0.30, 0.20, 0.38) + n.y * 0.14 + stripe) * p.noise * dark + stuck * p.noise * float3(0.5, 0.2, 0.6);
          c *= 1.0 - 0.25 * smoothstep(0.35, 1.0, length(q * float2(0.8, 1.0)));
          return premul(clamp(c, 0.0, 1.0), s.a);
        }
        static float4 coarse(FX fx, P p, int2 block, int2 freq) { float a = 0.1 + 8.0 * p.blocks * p.blocks * (0.7 + 0.6 * hash12(float2(block))); return float4(a, a * 1.4, 0.6 * p.blocks, 0.0); }
        float4 show(FX fx, P p) {
          // The camera sharpens what little it has.
          float2 e = pixelOf(fx, p) / fx.size; float4 c = decoded(fx, p, 4, fx.uv, true);
          float4 around = 0.25 * (decoded(fx, p, 4, fx.uv + float2(e.x, 0.0), true) + decoded(fx, p, 4, fx.uv - float2(e.x, 0.0), true) + decoded(fx, p, 4, fx.uv + float2(0.0, e.y), true) + decoded(fx, p, 4, fx.uv - float2(0.0, e.y), true));
          return float4(clamp(c.rgb + (c.rgb - around.rgb) * 0.8, 0.0, c.a), c.a);
        }
        """)

    /// When a downloaded clip runs dry: from 0.9 to 2.3 seconds of every five.
    private static func stalled(_ p: ParamValues, _ time: Double) -> Double? {
        switch p.text("buffer") {
        case "always": return time
        case "sometimes": let at = time.truncatingRemainder(dividingBy: 5); return at >= 0.9 && at < 2.3 ? at - 0.9 : nil
        default: return nil
        }
    }

    static let downloadedVideo = EffectDef(
        "downloadedVideo", "Downloaded Video", .y2k,
        about: "A postage-stamp video file from the early web, blown up to full size: blocks, few frames, parts that stick in place, and a spinner when the connection runs dry.",
        tags: ["2000s", "web", "internet", "buffering", "low bitrate", "dial-up", "streaming", "pixelated", "nostalgia", "y2k", "early internet", "old web video", "youtube", "old", "quality loss", "loading", "low quality", "stuck", "lag"],
        params: [
            .percent("amount", "Compression", 50, 0...100, "How small the file had to be"),
            .number("lines", "Resolution", 144, 40...480, .none, "Lines of picture", slider: 60...240),
            .number("fps", "Frames per Second", 10, 1...30, .none, "Fewer frames hang longer"),
            .percent("sticky", "Sticky Blocks", 45, 0...100, "Blocks that skip a frame and lag behind"),
            .choice("buffer", "Buffering", "sometimes", [("never", "Never"), ("sometimes", "Now and Then"), ("always", "Always")], "Stops the picture and shows a spinner"),
            .text("message", "Message", "Buffering", "Written under the spinner").when("buffer", "sometimes", "always"),
            .toggle("smooth", "Smooth Pixels", true, "Joins the pixels softly; off shows them as squares"),
        ],
        presets: [
            EffectPreset("Dial-Up", ["amount": 90, "lines": 72, "fps": 4, "sticky": 80]),
            EffectPreset("Movie Trailer", ["amount": 35, "lines": 200, "fps": 15, "sticky": 20, "buffer": "never"]),
            EffectPreset("Hard Pixels", ["smooth": false, "lines": 90, "amount": 45, "buffer": "never"]),
            EffectPreset("Never Loads", ["buffer": "always", "amount": 75]),
        ],
        passes: GlitchEffects.coderSteps + [.run("show")],
        assets: [.lines { p, t in
            guard let since = stalled(p, t), !p.text("message").isEmpty else { return [] }
            let percent = p.text("buffer") == "always" ? 99 : min(99, Int(since * 71))
            return [.init("\(p.text("message"))… \(percent)%", at: Vec2(50, 65), anchor: Vec2(0.5, 0.5), size: 40, font: "Verdana", weight: 700)]
        }],
        memory: .frames { p, _, time in
            let still = stalled(p, time) ?? 0, from = p.text("buffer") == "always" ? 0 : time - still
            return held(p["fps"], from).map { $0 - (time - from) }
        }, animated: true,
        shader: small + """
        // Seconds since the picture stopped, or -1 while it plays.
        static float stopped(FX fx, P p) { float at = fmod(fx.time, 5.0) - 0.9; return p.buffer == 2 ? fx.time : (p.buffer == 1 && at >= 0.0 && at < 1.4 ? at : -1.0); }
        static float clock_(FX fx, P p) { float s = stopped(fx, p); return floor((fx.time - max(s, 0.0)) * p.fps + 1e-3); }
        static float pixelOf(FX fx, P p) { return smallPixel(fx, p.lines); }
        static float4 incoming(FX fx, P p, float2 uv) {
          float2 block = floor(fx.map(uv) * fx.size / fx.padS / pixelOf(fx, p) / 16.0);
          float4 s = hash13(float3(block, clock_(fx, p))) < p.sticky * 0.7 ? fx.echo(1, uv) : fx.echo(0, uv); float3 c = plain(s); float l = luma(c);
          // Video levels shown as computer levels: grayish blacks, dull whites.
          c = mix(float3(l), c, 0.95) * 0.89 + 0.055; return premul(c, s.a);
        }
        static float4 coarse(FX fx, P p, int2 block, int2 freq) {
          // Right after a stop everything is coarser, then the picture recovers.
          float a = p.amount, after = p.buffer == 1 ? fmod(fx.time + 2.7, 5.0) : 9.0; a = 0.12 + 11.0 * a * a * (0.6 + 0.8 * hash12(float2(block))) * (1.0 + 2.5 * exp(-after * 2.5));
          return float4(a, a * 0.8, 0.0, 0.0);
        }
        float4 show(FX fx, P p) {
          float4 c = decoded(fx, p, 4, fx.uv, p.smooth); float s = stopped(fx, p);
          if (s < 0.0) return c;
          float2 q = fx.pos / fx.px - fx.size / fx.px * float2(0.5, 0.5); c.rgb *= 0.9;
          // Twelve spokes, the brightest one step further twelve times a second.
          float turn_ = atan2(q.x, -q.y) / TAU * 12.0, spoke = floor(turn_ + 0.5), age = fmod(floor(s * 12.0) - spoke + 24.0, 12.0) / 12.0; float2 d = turn(q, -spoke / 12.0 * TAU);
          float on = edge((sdSegment(d, float2(0.0, -38.0), float2(0.0, -66.0)) - 7.0) * fx.px) * mix(1.0, 0.22, pow(age, 0.6)), words = fx.aux(0, fx.uv).a, soft = exp(-max(length(q) - 66.0, 0.0) / 70.0) * 0.3;
          // The sign stands over a title's letters and between them alike.
          float sign = max(on, words); c.rgb *= 1.0 - soft; return float4(mix(c.rgb, float3(1.0), sign), max(c.a, sign));
        }
        """)
}
