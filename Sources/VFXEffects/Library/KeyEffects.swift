import VFXCore

/// Making parts of a picture clear: by color, by brightness, by cleaning up an edge. What finds people and things by itself is in SubjectEffects.swift.
enum KeyEffects {
    static let all: [EffectDef] = [greenScreen, colorKey, lumaKey, removeBlack, matteCleanup, cutout, backgroundBlur, sticker, keepSubjectColor]

    /// How many rounds `moved` takes: short steps keep corners and thin parts clean.
    @Sendable static func rounds(_ v: ParamValues) -> Int { max(1, Int((abs(v["shrink"]) / 7).rounded(.up))) }

    /// Shader helpers the keys share.
    static let tools = """
    // A color without its gray: the direction is the hue, the length the strength.
    static float2 chroma(float3 c) { return float2(c.r - 0.5 * (c.g + c.b), 0.8660254 * (c.g - c.b)); }
    // How much of a screen color is in a color: 1 for the screen itself, 0 for grays and for hues more than 60° away.
    static float screenIn(float2 q, float2 screen) {
      float2 k = screen / max(dot(screen, screen), 1e-5);
      return max(dot(q, k) - 0.57735 * abs(q.x * k.y - q.y * k.x), 0.0);
    }
    // One of a few rounds that pull the edge in (r above 0) or push it out, r pixels in all. New parts take the colors next to them.
    static float4 moved(FX fx, float r) {
      float4 c = fx.prev(), sum = c * c.a; float a = c.a; r /= float(fx.iters); if (abs(r) < 0.01) return c;
      for (int i = 0; i < 16; i++) {
        float t = (float(i) + 0.5 * float(fx.iter % 2)) * TAU / 16.0; float4 s = fx.prev(fx.uv + float2(cos(t), sin(t)) * abs(r) / fx.size);
        sum += s * s.a; a = r > 0.0 ? min(a, s.a) : max(a, s.a);
      }
      return premul(plain(r > 0.0 || c.a > 0.99 ? c : sum), a);
    }
    // A picture (own) whose edge was softened: inside it keeps its own detail, farther out it takes the colors spread by the blur.
    static float4 softened(float4 own, float4 soft) {
      float3 spread = plain(soft), rgb = own.a > 1e-3 ? mix(spread, own.rgb / own.a, smoothstep(0.0, 0.6, own.a)) : spread;
      return premul(rgb, soft.a);
    }

    """

    static let greenScreen = EffectDef(
        "greenScreen", "Green Screen", .key,
        about: "Removes a green or blue screen behind a person and leaves them on a clear background, with hair, motion blur and natural skin; put another clip below.",
        tags: ["chroma key", "keying", "blue screen", "transparent", "background removal", "composite", "remove", "chroma", "replace background", "blue"],
        params: [
            .color("key", "Screen Color", "#2FB04C", "Pick it from the screen, near the person"),
            .percent("tolerance", "Tolerance", 25, 0...100, "How different from the screen color a part may be and still disappear: up for folds and noise"),
            .percent("softness", "Softness", 80, 0...100, "How gradual edges are: up keeps fine hair and motion blur, down makes them hard"),
            .percent("spill", "Remove Spill", 80, 0...100, "Takes the screen's glow off edges, clothes and skin"),
            .percent("dark", "Keep Dark Parts", 75, 0...100, "Up keeps dark hair and clothes solid, down removes shadows on the screen"),
            .px("shrink", "Shrink Edge", 0, 0...40, "Pulls the edge in, to lose a thin rim", slider: 0...10),
            .px("soften", "Soften Edge", 0, 0...60, "Blurs the edge a little", slider: 0...12),
            .choice("view", "View", "result", [("result", "Result"), ("matte", "Matte"), ("spill", "Spill")], "Matte: white stays, black is clear. Spill: where the glow of the screen was taken away"),
        ],
        presets: [
            EffectPreset("Blue Screen", ["key": "#2456C8"]), EffectPreset("Fine Hair", ["tolerance": 12, "softness": 92, "dark": 90]),
            EffectPreset("Wrinkled Screen", ["tolerance": 60, "softness": 55, "dark": 45, "shrink": 1, "soften": 1.5]), EffectPreset("Hard Edge", ["tolerance": 45, "softness": 15, "shrink": 1]),
        ],
        // The light on a screen is never even, so its color is looked up wherever it shows and spread behind the person (steps 0 and 1).
        // The person's own colors are spread outward the same way (2 and 3). At the edge every pixel is then a mix of two known colors.
        passes: [.run("screen", scale: 0.25), .blur(scale: 0.25) { _ in 48 }, .run("solid", scale: 0.25), .blur(scale: 0.25) { _ in 70 },
                 .run("cut"), .run("shrunk", times: rounds), .blur { $0["soften"] }, .run("finish")],
        stage: .greenScreen,
        shader: tools + """
        static float hiOf(float3 c) { return max3(c.r, c.g, c.b); }
        static float3 channel(P p) { float3 k = p.key.rgb; return k.g >= max(k.r, k.b) ? float3(0, 1, 0) : (k.b >= k.r ? float3(0, 0, 1) : float3(1, 0, 0)); }
        // Where the green (or blue) of a color lies next to its other two: 0 at the lower one, 1 at the higher one. For green that is 0.4 in
        // skin and most hair, more in blond hair and above 1 in anything green. Their blue lies below both.
        static float place(float3 v, P p) { float3 k = channel(p), o = v * (1.0 - k); float hi = hiOf(o), lo = dot(o, 1.0) - hi; return (dot(v, k) - lo) / max(hi - lo, 0.03); }
        static float usual(P p) { float3 k = channel(p); return k.g > 0.0 ? 0.42 : (k.b > 0.0 ? -0.6 : 1.0); }
        static float above(float3 v, P p, float at) { float3 k = channel(p), o = v * (1.0 - k); float hi = hiOf(o), lo = dot(o, 1.0) - hi; return dot(v, k) - lo - at * (hi - lo); }
        // Between fine hairs the screen shows brightest, so bright neighbors count most: the hair doesn't darken what is taken for the screen.
        float4 screen(FX fx, P p) {
          float3 k = p.key.rgb, sum = 0.0; float2 want = chroma(k) / max(hiOf(k), 0.08); float n = 1e-6, most = 0.0;
          for (int i = 0; i < 9; i++) {
            float a = float(i) * TAU / 8.0; float4 c = fx.src(fx.uv + (i < 8 ? float2(cos(a), sin(a)) * 5.0 : float2(0.0)) * fx.unit()); float3 v = plain(c);
            float w = smoothstep(0.55, 0.85, screenIn(chroma(v) / max(hiOf(v), 0.08), want)) * smoothstep(0.03, 0.10, length(chroma(v))) * c.a, g = w * pow(hiOf(v), 6.0);
            sum += v * g; n += g; most = max(most, w);
          }
          return float4(sum / n, 1.0) * most;
        }
        static float3 screenAt(FX fx, P p) { float4 s = fx.pass(1, fx.uv) + 0.0004 * float4(p.key.rgb, 1.0); return s.rgb / s.a; }
        // Colors that surely belong to the person: no screen in them and none around them, and no more green than is natural.
        float4 solid(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c); float2 k = chroma(screenAt(fx, p)); float w = c.a * (1.0 - smoothstep(0.05, 0.2, screenIn(chroma(v), k)));
          for (int i = 0; i < 8; i++) { float a = float(i) * TAU / 8.0; w *= 1.0 - smoothstep(0.25, 0.55, screenIn(chroma(plain(fx.src(fx.uv + float2(cos(a), sin(a)) * 13.0 * fx.unit()))), k)); }
          return float4(v, 1.0) * w * exp(-30.0 * max(above(v, p, usual(p)), 0.0) / max(hiOf(v), 0.05));
        }
        // Video keeps color at half the size of brightness. Neighbors of the same brightness share theirs, so the edge follows the sharp picture.
        // `calm` is what to add for a brightness without noise.
        static float3 cleaned(FX fx, float3 v, thread float& calm) {
          float2 q = chroma(v), d = max(fx.px, 1.0) * 1.3 / fx.size; float n = 1.0, y = luma(v); calm = 0.0;
          for (int i = 0; i < 8; i++) {
            float a = float(i) * TAU / 8.0; float3 s = plain(fx.src(fx.uv + float2(cos(a), sin(a)) * d)); float e = luma(s) - y, w = exp(-e * e * 260.0) * 0.8;
            q += chroma(s) * w; calm += e * w; n += w;
          }
          q /= n; calm /= n; float3 c = float3(q.x * 2.0, -q.x + 1.7320508 * q.y, -q.x - 1.7320508 * q.y) / 3.0;
          return c + y - luma(c);
        }
        float4 cut(FX fx, P p) {
          float4 c = fx.src(), f = fx.pass(3, fx.uv); if (c.a < 1e-4) return 0.0;
          // An edge lets the screen's light through and a lens adds it up, so this is worked out in linear light. Only what has little of the
          // screen is judged as the eye does: a white shirt lit by the screen must stay solid.
          float calm; float3 full = cleaned(fx, plain(c), calm), g = max(full + calm, 0.0), sg = screenAt(fx, p), v = toLinear(g), s = toLinear(sg), own = toLinear(f.rgb / max(f.a, 1e-5));
          float t = screenIn(chroma(g), chroma(sg)); t += (screenIn(chroma(v), chroma(s)) - t) * smoothstep(0.15, 0.6, t);
          float same = min(t * hiOf(s) / max(hiOf(v), 0.01), 1.1), x = mix(max(same, t), t, p.dark * (2.0 - p.dark)), near = fx.pass(1, fx.uv).a;
          float known = smoothstep(0.0001, 0.002, f.a) * smoothstep(0.0, 0.05, near);
          // Far from any screen something a little green is probably just that: eyes, a print on a shirt.
          x *= mix(0.6, 1.0, max(smoothstep(0.0, 0.05, near), smoothstep(0.3, 0.55, x)));
          // How far along from the screen's color to the person's? Trusted where the pixel really lies on that way, and near the screen only.
          float3 way = own - s; float along = clamp(dot(v - s, way) / max(dot(way, way), 1e-5), 0.0, 1.0);
          float off = length(v - s - way * along) / max(hiOf(s), 0.5 * length(way)), sure = known * exp(-off * off * 25.0);
          x = mix(x, 1.0 - along, sure);
          float hi = mix(1.0, 0.4, p.tolerance), lo = hi * (1.0 - 0.97 * p.softness), a = 1.0 - clamp((x - lo) / max(hi - lo, 0.01), 0.0, 1.0);
          // The screen's light is taken out of the color: what shines through, and what fell on the person, seen by more green than their own
          // colors nearby have. Far from the screen that is less strict, so green eyes stay green.
          float at = clamp(place(own, p), min(usual(p) * 0.67, usual(p) * 2.0), 1.2), rim = smoothstep(0.0, 0.02, near);
          float to = mix(max(at, 1.0), at, rim * p.spill), lit = max(above(v, p, to), 0.0) / max(above(s, p, to), 0.02);
          float through = min(min(mix(1.0 - a, 1.0, sure * p.spill), x), 0.97), gone = max(through, lit * mix(p.spill * p.spill, min(p.spill * 1.25, 1.0), rim));
          float3 rest = toGamma(max(toLinear(max(full, 0.0)) - s * gone, 0.0) / (1.0 - through));
          rest = max(rest, rest - channel(p) * above(rest, p, usual(p)) * smoothstep(0.0, 0.3, gone));
          // Half-clear parts take the person's color nearby at their own brightness, the faintest ones its brightness too.
          own = toGamma(own); rest = mix(rest, own * clamp(luma(rest) / max(luma(own), 0.02), 0.7, 1.6), known * exp(-off * off * 6.0) * smoothstep(0.02, 0.3, gone));
          rest = mix(rest, own, known * (1.0 - smoothstep(0.05, 0.4, a)));
          return premul(clamp(rest, 0.0, 1.0), a * c.a);
        }
        float4 shrunk(FX fx, P p) { return moved(fx, p.shrink); }
        float4 finish(FX fx, P p) {
          float4 own = fx.pass(5, fx.uv), r = p.soften > 0.01 * fx.px ? softened(own, fx.prev()) : own; float3 was = plain(fx.src());
          if (p.view == 1) return float4(float3(r.a), 1.0);
          if (p.view == 2) return float4(float3(0.25 * luma(was)) + float3(0.1, 1.0, 0.3) * max(dot(was - plain(r), channel(p)), 0.0) * r.a * 4.0, 1.0);
          return r;
        }
        """)

    static let colorKey = EffectDef(
        "colorKey", "Color Key", .key,
        about: "Makes one color of the picture clear, whatever it is: a white wall, a blue sky, the background of a logo.",
        tags: ["remove color", "transparent", "eyedropper", "logo", "isolate", "remove", "white background"],
        params: [
            .color("color", "Color", "#5A3A8E", "Pick it from the picture: colors like this one disappear"),
            .percent("tolerance", "Tolerance", 28, 0...100, "How different a color may be and still disappear"),
            .percent("softness", "Softness", 25, 0...100, "How gradually parts fade next to the range"),
            .percent("brightness", "Brightness Counts", 40, 0...100, "Down removes light and dark shades of the color alike"),
            .percent("clean", "Clean Edges", 80, 0...100, "Takes the removed color out of half-clear edges"),
            .px("shrink", "Shrink Edge", 0, -20...40, "Pulls the edge in, or pushes it out below 0", slider: -5...10),
            .toggle("invert", "Keep Only This Color", false, "Everything else disappears"),
            .choice("view", "View", "result", [("result", "Result"), ("matte", "Matte")], "Matte: white stays, black is clear"),
        ],
        presets: [
            EffectPreset("White Paper", ["color": "#FFFFFF", "tolerance": 18, "softness": 40, "brightness": 100]),
            EffectPreset("Black Paper", ["color": "#000000", "tolerance": 22, "softness": 40, "brightness": 100]),
            EffectPreset("Blue Sky", ["color": "#5B93D6", "tolerance": 30, "softness": 35, "brightness": 25]),
        ],
        passes: [.run("cut"), .run("shrunk", times: rounds), .run("finish")],
        showcase: ["color": "#D9527A", "tolerance": 40, "softness": 35],
        shader: tools + """
        float4 cut(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c), a = rgb2oklab(clamp(v, 0.0, 1.0)), b = rgb2oklab(p.color.rgb), d = a - b;
          float far = length(float3(d.x * p.brightness * 1.2, d.yz * 1.6)), lo = p.tolerance * p.tolerance * 0.9, w = 0.004 + p.softness * p.softness * 0.7;
          float k = smoothstep(lo, lo + w, far); if (p.invert) k = 1.0 - k;
          // Half-clear parts are a mix of the color and what stays.
          float3 rest = p.invert ? v : clamp((v - p.color.rgb * (1.0 - k) * p.clean) / max(1.0 - (1.0 - k) * p.clean, 0.02), 0.0, 1.0);
          return premul(rest, k * c.a);
        }
        float4 shrunk(FX fx, P p) { return moved(fx, p.shrink); }
        float4 finish(FX fx, P p) { float4 c = fx.prev(); return p.view == 1 ? float4(float3(c.a), 1.0) : c; }
        """)

    static let lumaKey = EffectDef(
        "lumaKey", "Luma Key", .key,
        about: "Makes the bright or the dark parts of the picture clear, for ink on paper, silhouettes, smoke and titles filmed off a wall.",
        tags: ["brightness", "transparent", "matte", "white background", "black background", "silhouette"],
        params: [
            .choice("remove", "Remove", "bright", [("bright", "Bright Parts"), ("dark", "Dark Parts")], "Which parts become clear"),
            .percent("level", "Level", 40, 0...100, "The brightness where parts start to disappear"),
            .percent("softness", "Softness", 20, 0...100, "How gradually they do"),
            .px("smooth", "Smoothing", 1, 0...60, "Evens out noise in the edge", slider: 0...12),
            .percent("clean", "Clean Edges", 50, 0...100, "Takes the white or black that was removed out of half-clear edges"),
            .px("shrink", "Shrink Edge", 0, -20...40, "Pulls the edge in, or pushes it out below 0", slider: -5...10),
            .choice("view", "View", "result", [("result", "Result"), ("matte", "Matte")], "Matte: white stays, black is clear"),
        ],
        presets: [
            EffectPreset("Ink on Paper", ["remove": "bright", "level": 45, "softness": 45]),
            EffectPreset("Lights in the Dark", ["remove": "dark", "level": 25, "softness": 50]),
            EffectPreset("Silhouette", ["remove": "bright", "level": 25, "softness": 5, "smooth": 3]),
        ],
        passes: [.blur { $0["smooth"] }, .run("cut"), .run("shrunk", times: rounds), .run("finish")],
        shader: tools + """
        float4 cut(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c); float y = luma(plain(fx.prev())), w = 0.004 + p.softness * 0.5, gone = p.remove == 0 ? 1.0 : 0.0;
          float k = p.remove == 0 ? 1.0 - smoothstep(p.level, min(p.level + w, 1.0) + 1e-4, y) : smoothstep(max(p.level - w, 0.0) - 1e-4, p.level, y);
          // Half-clear parts are a mix of white (or black) and what stays.
          float mixed = (1.0 - k) * p.clean; return premul(clamp((v - gone * mixed) / max(1.0 - mixed, 0.02), 0.0, 1.0), k * c.a);
        }
        float4 shrunk(FX fx, P p) { return moved(fx, p.shrink); }
        float4 finish(FX fx, P p) { float4 c = fx.prev(); return p.view == 1 ? float4(float3(c.a), 1.0) : c; }
        """)

    static let removeBlack = EffectDef(
        "removeBlack", "Remove Black", .key,
        about: "Turns black into transparency and keeps every glow, for fire, sparks, smoke, light leaks and dust filmed on black.",
        tags: ["unmultiply", "un-multiply", "transparent", "overlay", "fire", "light leak", "dust", "black background"],
        params: [
            .percent("black", "Black Level", 2, 0...50, "Dark gray up to here counts as black too: hides noise and the edge of the clip"),
            .percent("strength", "Strength", 100, 25...400, "How solid the bright parts are"),
            .percent("color", "Color", 0, -100...100, "Paler or stronger colors"),
        ],
        presets: [EffectPreset("Solid Fire", ["strength": 190, "black": 4]), EffectPreset("Dirty Black", ["black": 12]), EffectPreset("Faint Dust", ["strength": 60, "color": -100, "black": 5])],
        showcase: ["black": 14, "strength": 160],
        shader: """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = max(plain(c) - p.black, 0.0) / (1.0 - p.black);
          // Light added over black is as solid as its strongest channel. That keeps the color full and lets the rest shine through.
          v = max(saturateColor(v, 1.0 + p.color), 0.0); float a = max3(v.r, v.g, v.b);
          return float4(a > 1e-4 ? v / a : v, 1.0) * min(a * p.strength, 1.0) * c.a;
        }
        """)

    static let matteCleanup = EffectDef(
        "matteCleanup", "Matte Cleanup", .key,
        about: "Improves the edge of anything with a clear background, such as a keyed person, a cutout or a logo: pull it in, push it out, soften or harden it.",
        tags: ["alpha", "choke", "spread", "feather", "edge", "erode", "dilate", "refine"],
        params: [
            .px("shrink", "Shrink or Grow", 3, -60...60, "Above 0 pulls the edge in, below 0 pushes it out", slider: -20...20),
            .px("soften", "Soften", 4, 0...120, "Blurs the edge and leaves the inside sharp", slider: 0...40),
            .percent("contrast", "Edge Contrast", 0, 0...100, "Makes a soft edge harder again: together with Soften it smooths a ragged outline"),
            .percent("clear", "Clean Clear Parts", 0, 0...100, "Haze up to this much disappears"),
            .percent("solid", "Fill Solid Parts", 0, 0...100, "Closes thin spots inside"),
            .choice("view", "View", "result", [("result", "Result"), ("matte", "Matte")], "Matte: white stays, black is clear"),
        ],
        presets: [
            EffectPreset("Smooth Outline", ["shrink": 0, "soften": 14, "contrast": 85]), EffectPreset("Feather", ["shrink": 10, "soften": 24]),
            EffectPreset("Thicker", ["shrink": -6, "soften": 1]), EffectPreset("Tidy Key", ["shrink": 1, "soften": 1.5, "clear": 12, "solid": 15]),
        ],
        passes: [.run("levels"), .run("shrunk", times: rounds), .blur { $0["soften"] }, .run("finish")], margin: { max(0, -$0["shrink"]) + $0["soften"] }, stage: .cutout,
        showcase: ["shrink": 9, "soften": 30],
        shader: tools + """
        float4 levels(FX fx, P p) {
          float4 c = fx.src(); float lo = p.clear * 0.98, a = clamp((c.a - lo) / max(1.0 - p.solid * 0.98 - lo, 0.02), 0.0, 1.0);
          return premul(plain(c), a);
        }
        float4 shrunk(FX fx, P p) { return moved(fx, p.shrink); }
        float4 finish(FX fx, P p) {
          float4 own = fx.pass(1, fx.uv), c = p.soften > 0.01 * fx.px ? softened(own, fx.prev()) : own;
          float w = max(0.5 * (1.0 - p.contrast), min(fwidth(c.a) * 0.6, 0.5)), a = p.contrast > 0.0 ? clamp((c.a - 0.5) / (2.0 * w) + 0.5, 0.0, 1.0) : c.a;
          return p.view == 1 ? float4(float3(a), 1.0) : premul(plain(c), a);
        }
        """)
}
