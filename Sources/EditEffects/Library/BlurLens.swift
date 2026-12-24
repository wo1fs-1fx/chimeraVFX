import EditCore

/// Blurs with real bokeh: a lens blur, and three whose strength changes across the picture.
enum BlurLens {
    static let all: [EffectDef] = [lens, tiltShift, focusSpot, gradient]

    /// The steps they share. The effect adds `NET` (points from the middle to the edge of the opening), `CHANGES` (whether the blur differs from place
    /// to place), `wide(fx, p)` (0…1, how far out of focus a place is) and `opening(p, q)` (the distance to the edge of the opening, negative inside; its radius is 1).
    private static let passes: [Pass] = [
        .run("spots", scale: 0.25), .blur(scale: 0.25) { max($0["radius"], 12) }, .run("lights", scale: 0.5), .run("net", scale: 0.5),
        .run("across", scale: 0.5), .run("down", scale: 0.5), .run("effect")]

    /// What every lens needs, the one behind a person too: finding lamps, and drawing the opening of the lens for every point. `size` is the opening's radius in pixels.
    static let bokeh = LightKit.light + """
    float opening(P p, float2 q);
    // A lamp is found by its light in a square of 4 reference pixels, the same for every size this is drawn in: `cell` is that light around a point.
    static float3 cell(FX fx, float2 uv) {
      float3 c = 0.0; float a = 0.0; for (int i = 0; i < 4; i++) { float4 s = fx.src(uv + (float2(i & 1, i >> 1) * 2.0 - 1.0) * fx.unit()); c += toLinear(plain(s)) * s.a; a += s.a; }
      return c / max(a, 0.01);
    }
    static float2 inCell(int i, int n, FX fx, float side) { return fx.uv + ((float2(i % n, i / n) + 0.5) / float(n) - 0.5) * side * fx.texel(); }
    // A lamp (y) is much brighter than what is around it (near). A bright sky isn't.
    static float lamp(float y, float near) { return smoothstep(1.6, 2.8, y / (near + 0.03)) * smoothstep(0.12, 0.6, y); }
    // The opening as a net of points a few whole pixels apart, then two short smears exactly as wide as the net's gaps.
    // That adds up to a filled, even shape: no dots, no noise.
    static float2 grain(FX fx) { return 1.0 / (float2(fx.prevT.get_width(), fx.prevT.get_height()) * fx.padS); }
    // Where the blur changes across the picture, gaps only double: a smear for the wider gap evens out the narrower one too.
    static float gap(float r) { return CHANGES ? exp2(ceil(log2(max(r / float(NET), 1.0)))) : max(1.0, ceil(r / float(NET))); }
    static float4 netted(FX fx, P p, float size) {
      float2 t = grain(fx); float r = size / fx.size.y / t.y; if (r < 0.3) return fx.prev();
      float g = gap(r); int m = int(ceil(r / g)); float4 c = 0.0; float n = 0.0;
      for (int y = -m; y <= m; y++) for (int x = -m; x <= m; x++) {
        float2 q = float2(x, y) * g; float d = opening(p, q / r), w = clamp(0.5 - d * r / g, 0.0, 1.0);
        if (w <= 0.0) continue;
        w *= 1.0 + 3.0 * RING * smoothstep(-0.34, -0.12, d);
        c += around(fx, fx.uv - q * t) * w; n += w;
      }
      return c / n;
    }
    static float4 between(FX fx, float size, float2 dir) {
      float2 t = grain(fx); float g = gap((CHANGES ? 1.1 : 1.0) * size / fx.size.y / t.y); if (g < 1.5) return fx.prev();
      float4 c = 0.0;
      for (float x = 1.0 - g; x < g; x += 1.0) c += around(fx, fx.uv + dir * x * t) * (g - abs(x));
      return c / (g * g);
    }

    """

    private static let shared = bokeh + """
    float wide(FX fx, P p);
    // How much light there is in bright spots (r) and how bright the place is (g); blurred, they tell what is nearby.
    float4 spots(FX fx, P p) {
      int n = clamp(int(1.0 / fx.px + 0.5), 1, 4); float4 sum = 0.0;
      for (int i = 0; i < n * n; i++) {
        float2 uv = inCell(i, n, fx, 4.0); float3 v = cell(fx, uv); float y = toGamma(glare(v)), k = smoothstep(0.4, 1.0, y);
        sum += float4(k * k * glare(v), y, 0.0, 1.0) * fx.src(uv).a;
      }
      return sum / float(n * n);
    }
    // Light at half size. Lamps get back what the camera clipped, enough to light up a whole shape: one alone a lot, many side by side less.
    float4 lights(FX fx, P p) {
      float4 c = 0.0, near = max(fx.prev(), 0.0); near /= max(near.a, 0.01);
      float few = max(1.0 - sqrt(near.r), 0.0), gain = 110.0 * p.highlights * p.highlights * few * few / (1.0 + 90.0 * p.highlights * near.r);
      int n = clamp(int(0.5 / fx.px + 0.5), 1, 2);
      for (int i = 0; i < n * n; i++) {
        float2 uv = inCell(i, n, fx, 2.0); float4 s = fx.src(uv); float y = toGamma(glare(cell(fx, uv)));
        c += float4(toLinear(plain(s)) * (1.0 + gain * lamp(y, near.g)), 1.0) * s.a;
      }
      return c / float(n * n);
    }
    float4 net(FX fx, P p) { return netted(fx, p, p.radius * wide(fx, p)); }
    float4 across(FX fx, P p) { return between(fx, p.radius * wide(fx, p), float2(1, 0)); }
    float4 down(FX fx, P p) { return between(fx, p.radius * wide(fx, p), float2(0, 1)); }
    static float4 focused(FX fx, P p) { return mix(fx.src(), asPicture(fx.prev()), smoothstep(0.8, 3.0, p.radius * wide(fx, p))); }

    """

    static let lens = EffectDef(
        "lensBlur", "Lens Blur", .blur,
        about: "Out of focus like a real lens: lamps and sparkles open up into glowing discs, hexagons, hearts or stars.",
        tags: ["bokeh", "defocus", "depth of field", "camera", "heart", "star", "out of focus", "lights", "city lights", "blurry lights", "blurry", "field"],
        params: [
            .px("radius", "Radius", 34, 0...300, "The size of the shapes that lights turn into", slider: 0...120),
            .choice("shape", "Shape", "disc", [("disc", "Disc"), ("hexagon", "Hexagon"), ("ring", "Ring"), ("heart", "Heart"), ("star", "Star")], "The shape of the lens opening"),
            .percent("highlights", "Highlights", 60, 0...100, "How brightly small lights shine as shapes"),
            .percent("ring", "Edge Ring", 25, 0...100, "A brighter rim around each shape"),
            .angle("rotation", "Rotation", 0, "Turns the shapes").when("shape", "hexagon", "heart", "star"),
            .percent("squeeze", "Squeeze", 0, 0...100, "Makes the shapes tall and narrow, like a widescreen movie lens"),
        ],
        presets: [
            EffectPreset("City Discs", ["radius": 60, "highlights": 80, "ring": 35]),
            EffectPreset("Hexagons", ["radius": 46, "shape": "hexagon", "highlights": 75, "ring": 40, "rotation": 12]),
            EffectPreset("Hearts", ["radius": 50, "shape": "heart", "highlights": 85, "ring": 0]),
            EffectPreset("Stars", ["radius": 54, "shape": "star", "highlights": 90, "ring": 0]),
            EffectPreset("Movie Ovals", ["radius": 48, "highlights": 75, "ring": 30, "squeeze": 70]),
        ],
        passes: passes, margin: { $0["radius"] * 1.2 },
        shader: "constant int NET = 9;\nconstant bool CHANGES = false;\n#define RING p.ring\n" + shared + """
        float wide(FX fx, P p) { return 1.0; }
        float opening(P p, float2 q) {
          q.x /= 1.0 - 0.55 * p.squeeze; q = turn(q, -p.rotation);
          if (p.shape == 0) return length(q) - 1.0;
          if (p.shape == 1) { q = abs(q); return max(q.x * 0.866 + q.y * 0.5, q.y) - 0.9; }
          if (p.shape == 2) return max(length(q) - 1.0, 0.55 - length(q));
          if (p.shape == 3) return sdHeart(q * 0.62) / 0.62;
          return sdStar(q, 1.0, 5, 0.55);
        }
        float4 effect(FX fx, P p) { return focused(fx, p); }
        """)

    static let tiltShift = EffectDef(
        "tiltShift", "Tilt Shift", .blur,
        about: "Keeps a band of the picture sharp and lets the rest go soft, which makes streets and landscapes look like a tiny model.",
        tags: ["miniature", "toy", "model", "depth of field", "band", "diorama", "tiny", "small", "small world", "field"],
        params: [
            .px("radius", "Blur", 34, 0...200, "How soft it gets away from the band", slider: 0...100),
            .spot("center", "Position", 50, 56, "The middle of the sharp band"),
            .angle("angle", "Angle", 0, "Turns the band"),
            .percent("width", "Sharp Width", 12, 0...100, "How much of the height stays sharp"),
            .percent("softness", "Softness", 38, 1...150, "How gradually it goes out of focus"),
            .percent("highlights", "Highlights", 45, 0...100, "How brightly small lights shine in the soft parts"),
            .percent("color", "Color", 30, 0...100, "Stronger color, like painted models"),
        ],
        presets: [
            EffectPreset("Toy Town", ["radius": 46, "width": 8, "softness": 26, "color": 60]),
            EffectPreset("Subtle", ["radius": 18, "width": 24, "softness": 60, "color": 10]),
            EffectPreset("Standing Band", ["angle": 90, "width": 26, "softness": 30, "color": 0]),
        ],
        passes: passes, margin: { $0["radius"] },
        shader: "constant int NET = 8;\nconstant bool CHANGES = true;\n#define RING 0.12\n" + shared + """
        float wide(FX fx, P p) {
          float d = abs(dot(fx.centered(p.center), float2(-sin(p.angle), cos(p.angle))));
          return smoothstep(0.0, 1.0, (d - p.width * 0.5) / p.softness);
        }
        float opening(P p, float2 q) { return length(q) - 1.0; }
        float4 effect(FX fx, P p) {
          float4 c = focused(fx, p); float3 v = plain(c);
          v = mix(v, v * v * (3.0 - 2.0 * v), 0.35 * p.color);
          return premul(clamp(saturateColor(v, 1.0 + 0.8 * p.color), 0.0, 1.0), c.a);
        }
        """)

    static let focusSpot = EffectDef(
        "focusSpot", "Focus Spot", .blur,
        about: "Everything outside an oval goes out of focus, to lead the eye to a face or an object.",
        tags: ["selective focus", "depth of field", "iris", "attention", "portrait", "vignette blur", "field"],
        params: [
            .px("radius", "Blur", 36, 0...200, "How soft it gets outside", slider: 0...100),
            .spot("center", "Center", 50, 50, "The middle of the sharp part"),
            .percent("size", "Size", 46, 2...200, "How high the sharp oval is"),
            .percent("stretch", "Stretch", 100, 20...500, "100 is a circle; more makes it wider, less makes it slimmer"),
            .angle("angle", "Angle", 0, "Turns the oval; a circle looks the same all the way round"),
            .percent("softness", "Softness", 60, 1...200, "How gradually it goes out of focus"),
            .percent("highlights", "Highlights", 45, 0...100, "How brightly small lights shine in the soft part"),
            .percent("darken", "Darken Outside", 20, 0...100, "Dims what is out of focus"),
        ],
        presets: [
            EffectPreset("Portrait", ["size": 70, "stretch": 75, "softness": 80, "center": .point(Vec2(50, 42))]),
            EffectPreset("Peephole", ["radius": 60, "size": 30, "softness": 25, "darken": 65]),
            EffectPreset("Wide Focus", ["size": 50, "stretch": 260, "softness": 90, "darken": 0]),
        ],
        passes: passes, margin: { $0["radius"] },
        shader: "constant int NET = 8;\nconstant bool CHANGES = true;\n#define RING 0.12\n" + shared + """
        float wide(FX fx, P p) {
          float2 q = turn(fx.centered(p.center), -p.angle) / (0.5 * p.size * float2(p.stretch, 1.0));
          return smoothstep(0.0, 1.0, (length(q) - 1.0) / p.softness);
        }
        float opening(P p, float2 q) { return length(q) - 1.0; }
        float4 effect(FX fx, P p) {
          // It gets dark more slowly than it gets soft, or the oval shows as a bright disc on a plain sky.
          float2 q = turn(fx.centered(p.center), -p.angle) / (0.5 * p.size * float2(p.stretch, 1.0));
          float4 c = focused(fx, p); return float4(c.rgb * (1.0 - p.darken * smoothstep(0.0, 1.0, (length(q) - 0.7) / (2.0 * p.softness + 0.3))), c.a);
        }
        """)

    static let gradient = EffectDef(
        "gradientBlur", "Gradient Blur", .blur,
        about: "A blur that grows towards one side: soft ground for captions, a soft foreground, or a title that melts away.",
        tags: ["progressive blur", "caption background", "fade", "variable blur", "lower third"],
        params: [
            .px("radius", "Blur", 50, 0...250, "How soft it is at the far side", slider: 0...120),
            .angle("angle", "Towards", 90, "Where it gets soft: 90 is down, 0 right, 180 left, -90 up"),
            .percent("start", "Starts At", 30, -50...150, "Where the blur begins, across the picture"),
            .percent("end", "Full At", 90, -50...150, "Where the blur is strongest"),
            .percent("highlights", "Highlights", 40, 0...100, "How brightly small lights shine in the soft part"),
            .percent("darken", "Darken", 0, 0...100, "Dims the soft side, so white text stands out"),
        ],
        presets: [
            EffectPreset("Caption Ground", ["start": 55, "end": 85, "radius": 60, "darken": 45]),
            EffectPreset("Soft Sky", ["angle": -90, "start": 35, "end": 95]),
            EffectPreset("Melt Right", ["angle": 0, "start": 25, "end": 100, "radius": 90]),
        ],
        passes: passes, margin: { $0["radius"] },
        shader: "constant int NET = 8;\nconstant bool CHANGES = true;\n#define RING 0.12\n" + shared + """
        float wide(FX fx, P p) {
          float2 dir = float2(cos(p.angle), sin(p.angle)); float half_ = 0.5 * (abs(dir.x) * fx.aspect + abs(dir.y));
          float x = 0.5 + 0.5 * dot(fx.centered(), dir) / half_, span = p.end - p.start;
          return smoothstep(0.0, 1.0, (x - p.start) / (abs(span) < 0.01 ? 0.01 : span));
        }
        float opening(P p, float2 q) { return length(q) - 1.0; }
        float4 effect(FX fx, P p) { float4 c = focused(fx, p); return float4(c.rgb * (1.0 - p.darken * wide(fx, p)), c.a); }
        """)
}
