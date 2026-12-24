import EditCore

/// Flat screens seen from close by.
extension RetroEffects {
    static let pocketConsole = EffectDef(
        "pocketConsole", "Pocket Console", .retro,
        about: "The little screen of an early pocket game: big square dots in four shades of pea green or a few pale colors, with gaps, soft shadows and slow smearing motion.",
        tags: ["handheld", "game", "game boy", "nintendo", "8-bit", "dot matrix", "green", "four colors", "retro gaming", "lcd", "dither", "video game", "retro game", "art", "1980s", "90s", "bitmap", "screen", "pixel game"],
        params: [
            .px("cell", "Dot Size", 7.5, 2...120, "7.5 gives 144 dots from top to bottom", slider: 3...30),
            .percent("contrast", "Contrast", 90, 0...100, "How far the four shades lie apart, like the wheel on its side"),
            .percent("light", "Brightness", 50, 0...100, "Which shades the picture mostly uses"),
            .percent("dither", "Dither", 60, 0...100, "Checkered mixtures of two shades"),
            .percent("ghost", "Ghosting", 55, 0...100, "The dots change slowly, so moving things smear"),
            .percent("grid", "Dot Gaps", 65, 0...100, "The thin lines and shadows between the dots"),
            .choice("palette", "Screen", "pea", [("pea", "Pea Green"), ("silver", "Silver"), ("glow", "Night Glow"), ("amber", "Amber"), ("color", "Pale Colors"), ("own", "Own Colors")], "Which console it is played on"),
            .color("dark", "Dark Color", "#1E1A4B").when("palette", "own"),
            .color("bright", "Bright Color", "#F6C9D9").when("palette", "own"),
        ],
        presets: [
            EffectPreset("Silver Edition", ["palette": "silver", "cell": 6.75, "ghost": 35, "grid": 50]),
            EffectPreset("Under the Blanket", ["palette": "glow", "ghost": 45]),
            EffectPreset("Color Edition", ["palette": "color", "cell": 6.75, "ghost": 35, "grid": 55, "contrast": 100]),
            EffectPreset("Weak Batteries", ["contrast": 18, "light": 60, "ghost": 90, "grid": 75]),
            EffectPreset("Tiny Screen, Big Dots", ["cell": 16, "dither": 85, "grid": 90]),
            EffectPreset("Bubble Gum", ["palette": "own", "dark": "#3B1C5A", "bright": "#FFC4DD"]),
        ],
        passes: [.blur(scale: 0.25) { _ in 70 }, .run("shades"), .run("columns", scale: 0.25), .run("panel")],
        memory: .frames { p, _, _ in p["ghost"] > 0 ? [-1.0 / 30, -2.0 / 30, -3.5 / 30, -6.0 / 30] : [] },
        shader: """
        // A whole number of dots each way, never finer than this render.
        static float2 dotSize(FX fx, P p) { return fx.size / max(round(fx.size / max(p.cell, 1.0)), 1.0); }
        static float3 shade(FX fx, P p, int when, float2 cell, float2 d) {
          float4 c = 0.0;
          for (int k = 0; k < 4; k++) { float2 at = (cell + 0.5 + 0.25 * float2(k & 1 ? 1.0 : -1.0, k & 2 ? 1.0 : -1.0)) * d / fx.size; c += (when < 0 ? fx.src(at) : fx.echo(when, at)) * 0.25; }
          float3 eye = float3(0.30, 0.59, 0.11), l = plain(c); float near = dot(plain(fx.pass(0, (cell + 0.5) * d / fx.size)), eye); bool colors = p.palette == 4;
          if (!colors) l = dot(l, eye);
          // Few shades: what stands out from its surroundings gets more of them.
          l = saturate(l + (l - near) * (colors ? 0.25 : 0.55) + (0.5 - near) * 0.12); l = pow(l, mix(1.6, 0.5, p.light)); l = mix(l, smoothstep(0.06, 0.90, l), colors ? 0.5 : 0.85);
          uint2 b = uint2(int2(cell) & 3); float t = (float(((b.x ^ b.y) & 1) * 8 + (b.y & 1) * 4 + (((b.x ^ b.y) >> 1) & 1) * 2 + ((b.y >> 1) & 1)) + 0.5) / 16.0, n = colors ? 5.0 : 3.0;
          return floor(saturate(l) * n + mix(0.5, t, p.dither)) / n;
        }
        // rgb: darkness of the dot now, with what is left of the moments before. a: is there a picture?
        float4 shades(FX fx, P p) {
          float2 d = dotSize(fx, p), cell = floor(fx.pos / d); float3 v = shade(fx, p, -1, cell, d);
          if (p.ghost > 0.0) { float4 w = float4(0.75, 0.5, 0.3, 0.16) * p.ghost; for (int k = 0; k < 4; k++) v += shade(fx, p, k, cell, d) * w[k]; v /= 1.0 + dot(w, 1.0); }
          return float4(1.0 - v, smoothstep(0.4, 0.6, fx.src((cell + 0.5) * d / fx.size).a));
        }
        // Dark dots pull a little at everything in their column.
        float4 columns(FX fx, P p) { float s = 0.0; for (int i = 0; i < 24; i++) s += luma(fx.pass(1, float2(fx.uv.x, (float(i) + 0.5) / 24.0)).rgb); return s / 24.0; }
        static float3 lit(FX fx, float2 at, float2 d) { float4 c = fx.passT[1].sample(smpNearest, fx.map((floor(at / d) + 0.5) * d / fx.size)); return c.rgb * c.a; }
        // How much of the dot covers this pixel.
        static float dotAt(float2 at, float2 d, float gap) { float2 f = (fract(at / d) - 0.5) * d; return edge(sdBox(f, d * 0.5 - gap, min(d.x, d.y) * 0.06)); }
        // From the empty screen to the darkest dot.
        static float3 tone(P p, float3 inks) {
          // Color screens had no light of their own: pale, and a little green.
          if (p.palette == 4) { float3 v = 1.0 - saturate(inks); v = mix(v, v.gbr * 0.5 + v.brg * 0.5, 0.14); return mix(float3(0.085, 0.095, 0.120), float3(0.780, 0.820, 0.730), v); }
          float3 a, b, c, e; float ink = inks.x;
          if (p.palette == 0) { a = float3(0.655, 0.690, 0.225); b = float3(0.480, 0.560, 0.180); c = float3(0.235, 0.390, 0.215); e = float3(0.070, 0.205, 0.120); }
          else if (p.palette == 1) { a = float3(0.780, 0.795, 0.740); b = float3(0.560, 0.575, 0.535); c = float3(0.320, 0.335, 0.320); e = float3(0.095, 0.100, 0.105); }
          else if (p.palette == 2) { a = float3(0.300, 0.960, 0.800); b = float3(0.130, 0.690, 0.640); c = float3(0.040, 0.390, 0.430); e = float3(0.010, 0.130, 0.190); }
          else if (p.palette == 3) { a = float3(1.000, 0.760, 0.300); b = float3(0.840, 0.500, 0.130); c = float3(0.500, 0.240, 0.060); e = float3(0.170, 0.065, 0.020); }
          else { a = p.bright.rgb; e = p.dark.rgb; b = mixColor(a, e, 0.36); c = mixColor(a, e, 0.70); }
          float k = saturate(ink) * 3.0; return k < 1.0 ? mix(a, b, k) : (k < 2.0 ? mix(b, c, k - 1.0) : mix(c, e, k - 2.0));
        }
        float4 panel(FX fx, P p) {
          float2 d = dotSize(fx, p), q = fx.pos / fx.px; float least = min(d.x, d.y), gap = least * 0.075; float3 own = lit(fx, fx.pos, d);
          float there = fx.passT[1].sample(smpNearest, fx.map((floor(fx.pos / d) + 0.5) * d / fx.size)).a;
          // The dots float above the back of the screen and throw a shadow on it.
          float2 off = float2(0.16, 0.24) * d; float3 shadow = 0.0;
          for (int k = 0; k < 4; k++) { float2 o = fx.pos - off * (0.6 + 0.28 * float(k)); shadow += 0.25 * lit(fx, o, d) * dotAt(o, d, gap * 0.5); }
          float reach = mix(0.35, 1.0, p.contrast), base = (1.0 - reach) * 0.16 + (fx.pass(2, fx.uv).x - 0.4) * 0.085 * p.contrast;
          float3 between = max(own * (1.0 - p.grid), 0.34 * p.grid * mix(own, shadow, smoothstep(2.0, 4.0, least)));
          // Dots too small to be told apart keep the brightness their gaps would give them.
          float cover = mix(0.72, dotAt(fx.pos, d, gap), smoothstep(2.0, 4.0, least)), ink = luma(mix(between, own, cover));
          float3 v = mix(tone(p, between * reach + base), tone(p, own * reach + base), cover);
          // The back is brushed metal, and light falls on it from above.
          float2 m = fx.centered() / max(fx.aspect, 1.0) * 1.6; v *= 1.0 + (0.035 * (vnoise(float2(q.x / 2.0, q.y / 60.0)) - 0.5) + 0.05 * (fbm(q / 330.0, 2) - 0.5)) * (1.0 - ink) + 0.10 * (-m.y) - 0.13 * dot(m, m);
          return premul(saturate(v), there);
        }
        """)

    static let lcdPixels = EffectDef(
        "lcdPixels", "LCD Close-Up", .retro,
        about: "A flat screen filmed from so near that the picture falls apart into glowing red, green and blue pixels; tilt it for a macro shot with blurred edges.",
        tags: ["subpixels", "rgb", "macro", "monitor", "display", "pixels", "led wall", "screen", "moire", "close-up", "tv", "billboard", "phone screen"],
        params: [
            .px("size", "Pixel Size", 16, 2...400, "How near the camera is", slider: 4...90),
            .choice("layout", "Pixel Shape", "bars", [("bars", "Bars"), ("chevrons", "Chevrons"), ("diamonds", "Diamonds"), ("lamps", "Round Lamps")], "Bars and chevrons are monitors, diamonds are phones, round lamps are big stage walls"),
            .percent("gap", "Dark Gaps", 35, 0...90, "The black grid around the colors"),
            .percent("bright", "Keep Brightness", 40, 0...100, "0 shows pure dots of color and gets darker, 100 stays as bright as the picture"),
            .percent("glow", "Glow", 45, 0...200, "Light that spills over from pixel to pixel"),
            .angle("tilt", "Tilt", 0, "Looks at the screen from the side", -65...65),
            .percent("blur", "Focus Blur", 60, 0...200, "How quickly a tilted screen gets blurred in front and behind").when("tilt", over: 0),
            .angle("turn", "Turn", 0, "Turns the grid of pixels", -180...180),
        ],
        presets: [
            EffectPreset("Macro Shot", ["size": 40, "tilt": 48, "turn": 10, "glow": 70, "blur": 90]),
            EffectPreset("Phone Screen", ["layout": "diamonds", "size": 22, "gap": 40]),
            EffectPreset("Stage Wall", ["layout": "lamps", "size": 13, "gap": 45, "glow": 110, "bright": 35]),
            EffectPreset("Office Monitor", ["layout": "chevrons", "size": 26, "gap": 25, "glow": 25]),
            EffectPreset("Fine", ["size": 7, "gap": 25, "bright": 70, "glow": 30]),
        ],
        passes: [.blur(scale: 0.5, linear: true) { 0.30 * $0["size"] }, .run("dots"), .blur(scale: 0.25, linear: true) { 5 + 0.9 * $0["size"] }, .run("finish")],
        margin: { $0["glow"] > 0 ? 10 + 2 * $0["size"] : 0 },
        shader: """
        // A row of bars from `lo` to `hi` in every unit, seen through a window `w` wide: exact at any distance, so it never shimmers.
        static float bars(float x, float lo, float hi, float w) {
          float2 t = x + float2(0.5, -0.5) * w, f = floor(t) * (hi - lo) + clamp(fract(t) - lo, 0.0, hi - lo); return (f.x - f.y) / w;
        }
        // How large a lamp or diamond is, as a part of its cell.
        static float lamp(P p) { return (p.layout == 2 ? 0.30 : 0.215) * (1.0 - p.gap * 0.55); }
        float4 dots(FX fx, P p) {
          // A plane turned about its upright middle, seen from some way off. The camera goes near enough to fill its view.
          float2 q = fx.centered(); float depth = 0.0, near = 1.0, zoom = 1.0;
          if (abs(p.tilt) > 0.001 && !fx.margin) {
            float s = sin(p.tilt), c = cos(p.tilt), far = 1.7 * max(fx.aspect, 1.0), z = 1.0 / (c - q.x * s / far); zoom = c - 0.5 * fx.aspect * abs(s) / far; depth = q.x * z * s; near = z * c; q = q * z * float2(1.0, c);
          }
          float cell_ = max(p.size, 1.0) / fx.size.y; float2 g = turn(q, -p.turn) / cell_, at = g;
          float w = 1.0 / (cell_ * fx.size.y / near), soft = abs(depth) * p.blur * 0.055 / cell_; w = clamp(sqrt(w * w + soft * soft), 1e-3, 40.0);
          float2 cell = floor(at); float3 m = 0.0; float full, r = 0.0, gx = p.gap * 0.42, gy = p.gap * 0.28;
          if (p.layout == 1) at.x += (0.25 - abs(fract(at.y) - 0.5)) * 0.62;
          if (p.layout < 2) {
            float y = bars(at.y, gy * 0.5, 1.0 - gy * 0.5, w);
            for (int k = 0; k < 3; k++) m[k] = bars(at.x, (float(k) + gx * 0.5) / 3.0, (float(k) + 1.0 - gx * 0.5) / 3.0, w) * y;
            full = (1.0 - gx) / 3.0 * (1.0 - gy); cell.x = floor(at.x);
          } else { r = lamp(p); full = p.layout == 2 ? 2.0 * r * r * 1.32 : PI * r * r; }
          // The middle of this pixel, in the picture.
          float blend = smoothstep(0.5, 1.6, w); float2 uv = mix(turn((cell + 0.5) * cell_, p.turn), q, blend) * zoom / float2(fx.aspect, 1.0) + 0.5;
          float4 c = fx.pass(0, uv); float3 v = toLinear(plain(c)); v *= 1.0 + 0.10 * (hash12(cell) - 0.5) * (1.0 - blend);
          // A lit third has to be three times as bright. Where that is too much for the screen the gaps fill in.
          float gain = 1.0 / full; float3 room = clamp((1.0 / max(v, 1e-3) - 1.0) / (gain - 1.0), mix(1.0, 0.16, p.bright), 1.0);
          // Dots and gaps look darker than their average when a picture is made smaller, so what is too small for them gets a little darker as well.
          float3 mean = full * pow(1.0 + room * (gain - 1.0), 0.4545) + (1.0 - full) * pow(max(1.0 - room, 0.0), 0.4545);
          if (p.layout < 2) return premul(toGamma(v * mix(float3(1.0), m * gain, room) * mix(float3(1.0), pow(mean, 0.7), smoothstep(0.1, 0.7, w))), c.a);
          // Lamps about as small as a pixel are lit in sixteen places of it, or some would slip through and the colors be false.
          int n = r < w * 1.3 ? 4 : 1; float a = max(w / float(n), 0.02); float3 lit = 0.0;
          for (int j = 0; j < n * n; j++) {
            float2 f = fract(at + ((float2(j % n, j / n) + 0.5) / float(n) - 0.5) * w);
            for (int k = 0; k < 3; k++) {
              float d;
              if (p.layout == 2) { // green between red and blue, which are larger
                float s = k == 1 ? 0.78 : 1.0; float2 o = k == 0 ? float2(0.25, 0.25) : (k == 2 ? float2(0.75, 0.75) : float2(0.75, 0.25)); float2 e = abs(fract(f - o + 0.5) - 0.5), e2 = abs(fract(f - (1.0 - o.yx) + 0.5) - 0.5);
                d = (e.x + e.y) - r * 1.15 * s; if (k == 1) d = min(d, (e2.x + e2.y) - r * 1.15 * s);
              } else { float2 o = k == 0 ? float2(0.27, 0.32) : (k == 1 ? float2(0.73, 0.32) : float2(0.5, 0.71)); d = length(fract(f - o + 0.5) - 0.5) - r; }
              m[k] = smoothstep(a * 0.6, -a * 0.6, d);
            }
            lit += toGamma(v * mix(float3(1.0), m * gain, room));
          }
          return premul(mix(lit / float(n * n), toGamma(v) * mean, smoothstep(0.7, 1.3, w)), c.a);
        }
        float4 finish(FX fx, P p) {
          float4 c = fx.pass(1, fx.uv), g = fx.pass(2, fx.uv); float3 spill = toLinear(g.rgb);
          // Lamps too small to be seen have lost light on the way here; together they give as much as the picture itself.
          if (p.layout >= 2 && (abs(p.tilt) <= 0.001 || fx.margin)) spill = mix(spill, toLinear(fx.pass(0, fx.uv).rgb), smoothstep(1.7, 1.2, lamp(p) * max(p.size, 1.0)) * c.a);
          float3 halo = toGamma(spill * 0.55 * p.glow), v = toGamma(toLinear(c.rgb) + spill * 0.55 * p.glow);
          return float4(saturate(v), saturate(max(c.a, max3(halo.r, halo.g, halo.b))));
        }
        """)
}
