import EditCore

/// Pictures cut from colored paper.
extension StylizeEffects {
    static let paperLayers = EffectDef(
        "paperLayers", "Paper Layers", .stylize,
        about: "Cuts the picture out of sheets of colored paper and stacks them, with soft shadows between them, like a paper cut in a deep frame.",
        tags: ["paper cut", "papercut", "paper cutout", "craft", "collage", "origami", "layered", "shadow box", "3d", "illustration", "flat", "depth", "diorama"],
        params: [
            .integer("count", "Sheets", 7, 2...20, "How many sheets of paper lie on each other"),
            .px("smooth_", "Smoothness", 16, 1...120, "Rounder, simpler shapes", slider: 2...60),
            .choice("colors", "Colors", "own", [("own", "From the Picture"), ("sunset", "Sunset"), ("ocean", "Ocean"), ("forest", "Forest"), ("candy", "Candy"), ("two", "Two Colors")], "The colors of the paper"),
            .color("dark", "Front Color", "#14213D", "The color of the front sheet").when("colors", "two"),
            .color("light", "Back Color", "#FCE8C8", "The color of the sheet at the back").when("colors", "two"),
            .toggle("flip", "Lights in Front", false, "Puts the bright parts in front instead of the dark ones"),
            .px("depth", "Depth", 18, 0...200, "How far the sheets are apart: the longer their shadows", slider: 0...50),
            .px("sway", "Sway", 0, 0...300, "The sheets slide over each other, as if the camera moved", slider: 0...60),
            .percent("grain", "Paper Grain", 45, 0...100, "How rough the paper is"),
        ],
        presets: [
            EffectPreset("Sunset Valley", ["colors": "sunset", "count": 6, "smooth_": 24]),
            EffectPreset("Deep Ocean", ["colors": "ocean", "count": 9, "smooth_": 20, "depth": 24]),
            EffectPreset("White on White", ["colors": "two", "dark": "#FFFFFF", "light": "#DAD5CB", "count": 8, "depth": 30, "smooth_": 20]),
            EffectPreset("Candy Shop", ["colors": "candy", "count": 5, "smooth_": 32, "flip": true, "depth": 26]),
            EffectPreset("Moving Forest", ["colors": "forest", "count": 7, "smooth_": 20, "sway": 34, "depth": 26]),
        ],
        // 1: the picture in calm areas. 2: with round corners. 3: how much of it is darker than each brightness. 4: which sheet lies where.
        passes: [.blur(scale: 0.5, input: -1) { $0["smooth_"] * 0.3 }, .run("calm", scale: 0.35, times: { _ in 2 }), .blur(scale: 0.5) { $0["smooth_"] * 0.42 }, .run("counts", scale: 0.06), .run("sheets"), .run("effect")],
        animated: true, still: { $0["sway"] == 0 },
        showcase: ["depth": 30, "smooth_": 24],
        shader: TrippyEffects.kit + PaintKit.paper + PaintKit.flow + PaintKit.calm + """
        float4 calm(FX fx, P p) { float4 c = calmColor(fx, fx.prevT, float4(1, 0, 0, 0), max((fx.iter == 0 ? 1.0 : 1.5) * p.smooth_, 2.0), 140.0); return premul(c.rgb, fx.prev().a * step(0.003, c.a)); }
        static float brightness(float4 c) { return c.a > 0.003 ? rgb2oklab(c.rgb / c.a).x : 0.0; }
        float4 counts(FX fx, P p) {
          float n = 0.0, all = 0.0;
          for (int y = 0; y < 22; y++) for (int x = 0; x < 40; x++) { float4 c = fx.pass(2, (float2(x, y) + 0.5) / float2(40.0, 22.0)); all += c.a; n += c.a * smoothstep(-0.03, 0.01, fx.uv.x - brightness(c)); }
          return float4(all > 0.1 ? n / all : fx.uv.x, 0.0, 0.0, 1.0);
        }
        // How far down the stack, 0 at the front and 1 at the back. Every sheet should show about as much of itself, even in a very dark or bright picture.
        static float deep(FX fx, P p, float2 uv) {
          float4 c = fx.pass(2, uv); float l = brightness(c), d = mix(smoothstep(0.0, 1.0, l), fx.pass(3, float2(clamp(l, 0.01, 0.99), 0.5)).x, 0.62);
          if (p.flip) d = 1.0 - d;
          d *= smoothstep(0.42, 0.98, c.a); // letters get a stack of rims
          return clamp(d, 0.0, 0.9999);
        }
        // The same with steep slopes made steeper: where dark meets light, all sheets in between are cut along one line instead of showing as thin slivers.
        static float cut(FX fx, P p, float2 uv) {
          float r = max(p.smooth_ * 0.95, 1.5), d = deep(fx, p, uv); float2 e = 1.5 / fx.size;
          float2 g = float2(deep(fx, p, uv + float2(e.x, 0)) - deep(fx, p, uv - float2(e.x, 0)), deep(fx, p, uv + float2(0, e.y)) - deep(fx, p, uv - float2(0, e.y))); float l = length(g); if (l < 1e-4) return d;
          g *= r / l / fx.size; float a = deep(fx, p, uv - g), b = deep(fx, p, uv + g), t = (d - a) / max(b - a, 1e-4);
          return mix(d, mix(a, b, smoothstep(0.36, 0.64, t)), smoothstep(0.10, 0.34, b - a) * step(0.0, t) * step(t, 1.0));
        }
        float4 sheets(FX fx, P p) {
          card(fx); float a = fx.time * 0.9; float2 way = p.sway * float2(cos(a), 0.45 * sin(a * 1.31 + 0.7)) / fx.size; float d = cut(fx, p, fx.uv);
          if (p.sway > 0.0) for (int i = 0; i < 4; i++) d = mix(d, cut(fx, p, fx.uv - way * (0.6 - d)), 0.8);
          d *= float(p.count); return float4(abs(d - round(d)) < 0.012 ? round(d) : d, 0.0, 0.0, 1.0); // an even area right between two sheets would be speckled
        }
        static float3 stops(float3 a, float3 b, float3 c, float3 d, float3 e, float t) { t *= 4.0; return t < 1.0 ? mix(a, b, t) : t < 2.0 ? mix(b, c, t - 1.0) : t < 3.0 ? mix(c, d, t - 2.0) : mix(d, e, t - 3.0); }
        static float3 colorOf(FX fx, P p, float k) {
          float t = (p.count > 1 ? k / float(p.count - 1) : 0.0), r = hash11(k * 7.3 + 2.0) - 0.5; float3 c;
          if (p.colors == 0) {
            // What the picture shows on this sheet around here.
            float4 w = 0.0; for (int i = 0; i < 14; i++) { float a = float(i) * 2.39996, q = sqrt((float(i) + 0.5) / 14.0) * 44.0 * fx.px; float2 uv = fx.wrap(fx.uv + float2(cos(a), sin(a)) * q / fx.size, 2); w += fx.pass(2, uv) * (0.002 + smoothstep(1.1, 0.4, abs(fx.pass(4, uv).x - k - 0.5))); }
            float3 lab = rgb2oklab(plain(w)); float at = p.flip ? 1.0 - t : t; c = oklab2rgb(float3(mix(0.24, 0.93, at) + 0.14 * (lab.x - 0.5), lab.yz * (1.75 - 0.6 * at))); }
          else if (p.colors == 1) c = stops(float3(0.17, 0.08, 0.27), float3(0.48, 0.13, 0.36), float3(0.89, 0.29, 0.33), float3(0.98, 0.60, 0.36), float3(1.0, 0.88, 0.66), t);
          else if (p.colors == 2) c = stops(float3(0.03, 0.13, 0.27), float3(0.05, 0.31, 0.46), float3(0.13, 0.55, 0.63), float3(0.49, 0.79, 0.76), float3(0.96, 0.95, 0.86), t);
          else if (p.colors == 3) c = stops(float3(0.07, 0.17, 0.15), float3(0.13, 0.33, 0.24), float3(0.36, 0.53, 0.29), float3(0.72, 0.76, 0.47), float3(0.98, 0.94, 0.79), t);
          else if (p.colors == 4) c = stops(float3(0.36, 0.16, 0.55), float3(0.85, 0.28, 0.60), float3(1.0, 0.55, 0.62), float3(1.0, 0.80, 0.55), float3(0.80, 0.96, 0.92), t);
          else c = mixColor(p.dark.rgb, p.light.rgb, t);
          return clamp(c * (1.0 + 0.05 * r), 0.0, 1.0);
        }
        // One sheet as seen here: its color, the shadows of the sheets above it, the light on its cut edge, the paper.
        static float3 sheet(FX fx, P p, float k, float f, float2 slope, float2 grain) {
          const float2 light = float2(-0.6, -0.8); float reach = p.depth * min(k, 4.0), dark = 0.0, shift = hash12(floor(fx.pos)); const int n = 18;
          for (int i = 0; i < n && reach > 0.5; i++) {
            float x = (float(i) + shift) / float(n), r = x * x * reach, side = (fract(float(i) * 0.618034 + 0.3) - 0.5) * 0.9;
            float above = k - floor(fx.prev(fx.uv + (light * r + float2(-light.y, light.x) * r * side) / fx.size).x), far = above * p.depth;
            if (above > 0.5 && r < far) dark += 4.0 * x * reach / far * (1.0 - r / far);
          }
          dark = min(dark / float(n), 1.0); float3 c = colorOf(fx, p, k) * (1.0 - 0.52 * dark * (0.6 + 0.4 * dark));
          float g = max(length(slope), 1e-5), rim = (k + 1.0 - f) / g / fx.px; float2 out = slope / g; // to the cut edge, in reference pixels
          float facing = dot(out, light) * smoothstep(0.0, 0.004, g) * (k + 1.5 > float(p.count) ? 0.0 : 1.0);
          c += (facing > 0.0 ? (1.0 - c) * 0.38 * facing : c * 0.22 * facing) * smoothstep(2.6, 1.0, rim) * min(p.depth / (4.0 * fx.px), 1.0);
          return c * (1.0 + p.grain * (0.13 * (grain.x - 0.5) + 0.10 * (grain.y - 0.5)));
        }
        float4 effect(FX fx, P p) {
          float a = fx.src().a, f = fx.prev(fx.uv).x; card(fx); float2 slope = float2(dfdx(f), dfdy(f)); float wide = clamp(abs(slope.x) + abs(slope.y), 1e-4, 1.0), k = floor(f + wide * 0.5), low = floor(f - wide * 0.5);
          k = min(k, float(p.count) - 1.0); low = max(low, 0.0); float2 q = fx.pos / fx.px;
          float2 grain = float2(tooth(q + k * 37.0, fx.px), fbm(float2(q.x * 0.035 + k * 5.0, q.y * 0.17), 3));
          float3 c = sheet(fx, p, k, f, slope, grain);
          if (low < k) c = mix(sheet(fx, p, low, f, slope, grain), c, clamp((f + wide * 0.5 - k) / wide, 0.0, 1.0));
          return premul(clamp(c, 0.0, 1.0), a);
        }
        """)
}
