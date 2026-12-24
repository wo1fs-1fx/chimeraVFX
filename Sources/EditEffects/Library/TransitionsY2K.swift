import EditCore

/// Transitions from the first years of home video editing: shiny borders, bubbles, windows and slide shows.
enum TransitionsY2K {
    static let all: [EffectDef] = [starWipe, heartWipe, chromeSweep, bubblePop, slideshowSpin, windowOpen, matrixDissolve]

    private static let kit = TransitionKit.shader + """
    // A four-pointed glint around (0, 0), about 1 large.
    static float glint(float2 q) { float2 a = abs(q); return (exp(-a.x * 26.0 - a.y * 3.2) + exp(-a.y * 26.0 - a.x * 3.2) + 0.9 * exp(-dot(q, q) * 60.0)) * smoothstep(1.2, 0.5, max(a.x, a.y)); }
    // Polished metal facing n: it mirrors a bright sky over dark ground, in its own color, and a lamp at the upper left in white.
    static float3 polished(float3 n, float3 tint) {
      float up = -2.0 * n.z * (n.y * 0.88 + n.x * 0.42); float3 ground = mix(float3(0.07, 0.05, 0.05), float3(0.66, 0.56, 0.48), smoothstep(-0.04, -0.95, up)), sky = mix(float3(1.10, 1.08, 1.04), float3(0.42, 0.56, 0.78), smoothstep(0.02, 0.95, up)), v = mix(ground, sky, smoothstep(-0.05, 0.05, up));
      return mix(tint * tint, mix(tint, float3(1.0), 0.45), v) * v + pow(max(dot(n, normalize(float3(-0.42, -0.62, 0.66))), 0.0), 60.0) * 0.9;
    }

    """

    /// Wipes in the shape of something with a raised border. Each defines the shape, the border's surface and what flies off it.
    private static let bordered = kit + TransitionEffects.shapes + """
    // e runs from 0, nothing, to 1, the shape is as large as full and covers the frame. How far inside it a place is, in pixels.
    static float depth(FX fx, P p, float2 pos, float e, float full);
    static float3 surface(P p, float3 n);
    static float4 wiped(FX fx, P p, bool open, float full, thread float& near) {
      float t = within(fx), e = open ? t : 1.0 - t, half_ = shutter(fx, 0.5); float4 inner = open ? fx.to(fx.uv) : fx.from(fx.uv), outer = open ? fx.from(fx.uv) : fx.to(fx.uv);
      // Motion blur softens the edges by as far as they move while the shutter is open; the metal between them stays crisp.
      float d = depth(fx, p, fx.pos, e, full), soft = 1.0 + abs(depth(fx, p, fx.pos, min(e + half_, 1.0), full) - d); near = max(d, -d - p.border);
      float in_ = clamp(d / soft + 0.5, 0.0, 1.0), ring = clamp(0.5 - d / soft, 0.0, 1.0) * clamp((d + p.border) / soft + 0.5, 0.0, 1.0) * min(p.border, 1.0);
      // The border throws a shadow on both pictures.
      float4 c = mix(outer, inner, in_); c.rgb *= 1.0 - 0.4 * min(p.border / (30.0 * fx.px), 1.0) * exp(-max(near, 0.0) / (26.0 * fx.px)) * min(hump(t) * 8.0, 1.0); if (ring <= 0.0) return c;
      // It rises towards its middle line; its sides face where the distance changes.
      float2 g = float2(depth(fx, p, fx.pos + float2(1.0, 0.0), e, full), depth(fx, p, fx.pos + float2(0.0, 1.0), e, full)) - d; g /= max(length(g), 1e-3); float3 metal = 0.0;
      for (int i = 0; i < 4; i++) {
        float across = clamp((0.25 * (float(i) - 1.5) - d) / max(p.border, 1.0), 0.0, 1.0), tilt = 1.0 - 2.0 * across; tilt = sign(tilt) * pow(abs(tilt), 0.7) * 0.86;
        metal += surface(p, float3(g * tilt, sqrt(1.0 - tilt * tilt))) * (1.0 - 0.55 * clamp(p.border / 14.0 - 0.3, 0.0, 1.0) * smoothstep(0.07, 0.0, min(across, 1.0 - across)));
      }
      return mix(c, float4(metal * 0.25, 1.0) * max(inner.a, outer.a), ring);
    }

    """

    private static let move = ParamSpec.choice("move", "Move", "open", [("open", "Opens on the New"), ("close", "Closes on the Old")])

    static let starWipe = EffectDef(
        "starWipe", "Star Wipe", .transition, kind: .transition,
        about: "A star with a shiny raised border grows until the next picture fills the frame, with glitter flying off it, the classic of home video and school films.",
        tags: ["2000s", "y2k", "gold", "glitter", "sparkle", "cheesy", "party", "retro"],
        params: [
            .px("border", "Border", 62, 0...400, "Width of the shiny edge", slider: 0...200),
            .color("color", "Border Color", "#FFC02E", "The metal of the border, and the glitter"),
            .percent("sparkles", "Sparkles", 100, 0...300, "Glitter that the border leaves behind"),
            .integer("points", "Points", 5, 3...12, "How many tips the star has"),
            .angle("turn", "Turn", 72, "How far the star turns on its way", -1440...1440),
            move, TransitionKit.center(),
        ],
        presets: [EffectPreset("Silver Disco", ["color": "#D6E2F5", "sparkles": 230, "points": 8, "turn": 120]), EffectPreset("Bubblegum", ["color": "#FF5DB1", "border": 120]), EffectPreset("Plain Star", ["border": 0, "sparkles": 0]), EffectPreset("Closing Star", ["move": "close", "turn": 144])],
        length: 1, shader: bordered + """
        static float notched(P p) { return mix(0.48, 0.72, clamp((float(p.points) - 5.0) / 6.0, 0.0, 1.0)); }
        static float depth(FX fx, P p, float2 pos, float e, float full) {
          float size = mix(-p.border / fx.size.y - 0.003, full, pow(e, 1.5)), s = max(size, 1e-3), sector = TAU / float(p.points);
          float2 q = turn(pos / fx.size.y - p.center * float2(fx.aspect, 1.0) + 1e-6, p.turn * (1.0 - e)); float a = abs(fract(clockAngle(q) / sector + 0.5) - 0.5) * sector;
          // The nearest edge runs from a tip to the notch beside it.
          float2 tip = float2(0.0, s), w = length(q) * float2(sin(a), cos(a)) - tip, side = float2(sin(sector * 0.5), cos(sector * 0.5)) * notched(p) * s - tip;
          return ((w.x * side.y - w.y * side.x > 0.0 ? 1.0 : -1.0) * length(w - side * clamp(dot(w, side) / dot(side, side), 0.0, 1.0)) + min(size, 0.0)) * fx.size.y;
        }
        static float3 surface(P p, float3 n) { return polished(n, p.color.rgb); }
        float4 effect(FX fx, P p) {
          float t = within(fx), near; if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          bool open = p.move == 0; float full = covering(fx, p.center, 3, p.points, notched(p)), light = 0.0; float4 c = wiped(fx, p, open, full, near);
          // Glitter lights up as the border passes and dies away behind it.
          for (int k = 0; k < 2; k++) {
            float cell = (k == 0 ? 150.0 : 84.0) * fx.px; float2 id0 = floor(fx.pos / cell);
            for (int i = 0; i < 9; i++) {
              float2 id = id0 + float2(i % 3, i / 3) - 1.0; float3 h = hash32(id + float(k) * 40.0), g = hash32(id + 91.0); float2 at = (id + 0.1 + 0.8 * h.xy) * cell; float gone = depth(fx, p, at, open ? t : 1.0 - t, full); gone = (open ? gone + p.border : -gone) / (330.0 * fx.px * (0.4 + g.x));
              if (gone <= 0.0 || gone >= 1.0 || h.z * 1.6 > p.sparkles) continue;
              float beat = 0.5 + 0.5 * sin(fx.time * (16.0 + 12.0 * g.y) + g.z * TAU); light += glint((fx.pos - at - float2(0.0, 26.0 * fx.px * gone * gone)) / (cell * (0.35 + 0.5 * g.z * g.z))) * beat * smoothstep(0.0, 0.12, gone) * (1.0 - gone);
            }
          }
          c.rgb += mix(p.color.rgb, float3(1.0), 0.55) * light * 1.5 * min(p.sparkles + 0.4, 1.6) * smoothstep(1.0, 0.9, t) * c.a; return c;
        }
        """)

    static let heartWipe = EffectDef(
        "heartWipe", "Heart Wipe", .transition, kind: .transition,
        about: "A heart with a glossy candy border beats and grows until the next picture fills the frame, with little hearts rising from it, for weddings, love stories and jokes.",
        tags: ["love", "wedding", "valentine", "romance", "2000s", "y2k", "cute", "pink"],
        params: [
            .px("border", "Border", 58, 0...400, "Width of the glossy edge", slider: 0...200),
            .color("color", "Color", "#FF2E74", "The border, its glow and the little hearts"),
            .percent("beat", "Heartbeat", 100, 0...300, "How strongly it beats while it grows"),
            .percent("hearts", "Little Hearts", 100, 0...300, "How many rise from the border"),
            .percent("glow", "Glow", 70, 0...300, "Light around the border"),
            move, TransitionKit.center(),
        ],
        presets: [EffectPreset("Wedding", ["color": "#FFD9E4", "border": 34, "glow": 100, "beat": 40]), EffectPreset("Neon", ["color": "#FF2BD0", "border": 14, "glow": 200, "hearts": 0]), EffectPreset("Red Velvet", ["color": "#C20E2C", "border": 110, "hearts": 40]), EffectPreset("The End", ["move": "close"])],
        length: 1, shader: bordered + """
        static float depth(FX fx, P p, float2 pos, float e, float full) {
          float2 x = (e - float2(0.30, 0.42)) / 0.042, y = (e - float2(0.64, 0.76)) / 0.042; float beat = dot(exp(-x * x), float2(1.0, 0.7)) + dot(exp(-y * y), float2(0.8, 0.5));
          float size = mix(-p.border / fx.size.y - 0.003, full, pow(e, 1.4)) * (1.0 + 0.16 * p.beat * beat), s = max(size, 1e-3); float2 q = pos / fx.size.y - p.center * float2(fx.aspect, 1.0);
          return (min(size, 0.0) - s * sdHeart(q / s - float2(0.0, 0.1))) * fx.size.y;
        }
        // Candy: its own color all around, a soft window mirrored at the top, a warm light from below.
        static float3 surface(P p, float3 n) {
          float3 c = p.color.rgb; float lit = dot(n, float3(-0.38, -0.56, 0.74)), top = smoothstep(0.80, 0.93, lit), low = pow(max(dot(n, float3(0.35, 0.70, 0.62)), 0.0), 8.0);
          return c * (0.42 + 0.68 * max(lit, 0.0)) + mix(c, float3(1.0), 0.4) * low * 0.35 + top * 0.62;
        }
        float4 effect(FX fx, P p) {
          float t = within(fx), near; if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          bool open = p.move == 0; float e = open ? t : 1.0 - t, calm = smoothstep(0.0, 0.08, t) * smoothstep(1.0, 0.88, t), full = covering(fx, p.center, 4, 1, 0.0); float4 c = wiped(fx, p, open, full, near);
          // Beyond 100 % the border itself shines as well, like a neon tube.
          float3 light = near < 0.0 ? mix(p.color.rgb, float3(1.0), 0.6) * max(p.glow - 1.0, 0.0) : p.color.rgb * p.glow * (0.5 * exp(-near / (24.0 * fx.px)) + 0.25 * exp(-near / (110.0 * fx.px))); c.rgb += light * c.a * calm;
          // Little hearts come off the border, rise, sway and shrink.
          for (int k = 0; k < 2; k++) {
            float cell = (k == 0 ? 210.0 : 130.0) * fx.px, rise = fx.time * (k == 0 ? 230.0 : 150.0) * fx.px; float2 id0 = floor((fx.pos + float2(0.0, rise)) / cell);
            for (int i = 0; i < 9; i++) {
              float2 id = id0 + float2(i % 3, i / 3) - 1.0; float3 h = hash32(id + 17.0 + float(k) * 40.0), g = hash32(id + 91.0); float2 at = (id + 0.2 + 0.6 * h.xy) * cell - float2(sin(fx.time * 4.0 + h.x * 9.0) * 0.12 * cell, rise);
              float gone = depth(fx, p, at, e, full); gone = (open ? gone + p.border : -gone) / (420.0 * fx.px * (0.5 + g.x)); if (gone <= 0.0 || gone >= 1.0 || h.z * 1.7 > p.hearts) continue;
              float r = cell * (0.16 + 0.20 * g.y) * smoothstep(0.0, 0.18, gone) * sqrt(1.0 - gone); float2 q = turn(fx.pos - at, sin(fx.time * 5.0 + g.z * TAU) * 0.35) / max(r, 1e-3); float d = sdHeart(q * 0.55 + float2(0.0, -0.05)) / 0.55;
              float3 one = mix(p.color.rgb, float3(1.0), 0.5 * g.z) * (1.0 - 0.28 * smoothstep(-0.5, 0.9, q.y)) + 0.7 * smoothstep(0.30, 0.12, length((q - float2(-0.42, -0.42)) * float2(1.0, 1.4))); c = mix(c, float4(one, 1.0) * c.a, clamp(0.5 - d * r, 0.0, 1.0) * calm);
            }
          }
          return c;
        }
        """)

    static let chromeSweep = EffectDef(
        "chromeSweep", "Chrome Sweep", .transition, kind: .transition,
        about: "A polished chrome bar sweeps across with a bright flare and leaves the next picture behind it, as in sports shows, car ads and music videos of the 2000s.",
        tags: ["metal", "silver", "bar", "wipe", "shiny", "y2k", "2000s", "flare", "sports"],
        params: [
            .px("width", "Bar Width", 210, 10...1500, "How wide the bar is", slider: 30...600),
            TransitionKit.direction(12),
            .color("color", "Metal", "#DCE6F5", "Silver, gold, blue steel"),
            .percent("mirror", "Reflections", 55, 0...100, "How much of the pictures you see in the metal"),
            .percent("flare", "Flare", 100, 0...300, "The bright star that runs along the bar"),
            .choice("shape", "Shape", "ribs", [("ribs", "Tube with Rails"), ("tube", "Round Tube"), ("blade", "Blade"), ("three", "Three Tubes")], "The profile of the bar"),
            TransitionKit.motionBlur(30),
        ],
        presets: [EffectPreset("Gold", ["color": "#FFC445", "angle": -20]), EffectPreset("Blue Metal", ["color": "#5F92E8", "shape": "three", "width": 260]), EffectPreset("Razor", ["shape": "blade", "width": 90, "flare": 170, "angle": 30]), EffectPreset("Falling Bar", ["angle": 90, "shape": "tube", "width": 160])],
        length: 0.9, shader: kit + """
        // The metal at x, -1 to 1 across the bar: which way it faces there (-1 to 1), and how deep it lies in a groove (w: 0 in the open, 1 in the gap).
        static float2 profile(int shape, float x) {
          float a = abs(x), v = x, gap = smoothstep(0.93, 1.0, a);
          if (shape == 0) { v = a < 0.72 ? x / 0.72 : (a - 0.86) / 0.14 * sign(x); gap = max(gap, smoothstep(0.05, 0.0, abs(a - 0.72))); }
          else if (shape == 2) v = x < 0.0 ? -0.62 + 0.25 * x : 0.62 + 0.25 * x;
          else if (shape == 3) { float y = (x + 1.0) * 1.5; v = fract(y) * 2.0 - 1.0; gap = max(gap, smoothstep(0.90, 1.0, abs(v))); }
          return float2(clamp(v, -0.985, 0.985), gap);
        }
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          float2 d = float2(cos(p.angle), sin(p.angle)), n = float2(-d.y, d.x), q = fx.pos - fx.size * 0.5; float len = dot(abs(d), fx.size), way = len + p.width + 8.0, half_ = p.width * 0.5, open = shutter(fx, p.blur) * way, s0 = dot(q, d) - (t - 0.5) * way, y = dot(q, n);
          float4 a = fx.from(fx.uv), b = fx.to(fx.uv); float body = max(a.a, b.a), new_ = 0.0, bar = 0.0; float3 metal = 0.0;
          const int N = 12;
          for (int i = 0; i < N; i++) {
            float s = s0 + open * ((float(i) + speck(fx)) / float(N) - 0.5), k = clamp(half_ - abs(s) + 0.5, 0.0, 1.0); new_ += clamp(0.5 - s, 0.0, 1.0); if (k <= 0.0) continue;
            float2 f = profile(p.shape, clamp(s / half_, -1.0, 1.0)); float z = sqrt(1.0 - f.x * f.x); float3 m = polished(normalize(float3(d * f.x + n * 0.10 * sin(y / fx.size.y * 2.2 + s0 / fx.size.y * 3.0), z)), p.color.rgb);
            // Each side of the metal mirrors the picture it faces, squeezed towards the edge.
            float2 at = fx.uv + d * (f.x / (z + 0.25) * 300.0 * fx.px) / fx.size; float4 r = f.x < 0.0 ? fx.to(at, 2) : fx.from(at, 2);
            m = mix(m, plain(r) * (0.35 + 0.95 * luma(m)) * mix(float3(1.0), p.color.rgb, 0.5) + 0.25 * m, p.mirror * 0.75 * smoothstep(0.02, 0.35, abs(f.x)) * r.a); metal += m * mix(1.0, 0.12, f.y) * k; bar += k;
          }
          float calm = smoothstep(0.0, 0.10, t) * smoothstep(1.0, 0.90, t), off = max(abs(s0) - half_, 0.0); bar /= float(N); float4 c = mix(a, b, new_ / float(N)); c.rgb *= 1.0 - 0.45 * exp(-off / (34.0 * fx.px)) * calm;
          c = c * (1.0 - bar) + float4(metal / float(N), bar) * body;
          // The flare runs along the bar while it crosses the frame.
          float2 u = float2(s0 + half_ * 0.35, y - (t - 0.5) * 0.85 * dot(abs(n), fx.size)) / (420.0 * fx.px); float r = length(u), twinkle = 0.85 + 0.15 * sin(fx.time * 40.0);
          float flare = glint(turn(u, 0.35)) * 0.95 + 0.45 * glint(turn(u, 1.1) * 1.8) + 0.55 * exp(-r * r * 90.0) + 0.17 * exp(-r * 4.2) + 0.40 * exp(-abs(u.x) * 60.0) * exp(-abs(u.y) * 0.9); float3 ring = rainbow(r * 2.2 - 0.25) * smoothstep(0.10, 0.0, abs(r - 0.42)) * 0.10;
          c.rgb += (mix(p.color.rgb, float3(1.0), 0.6) * flare * twinkle + ring) * p.flare * calm * c.a; return c;
        }
        """)

    static let bubblePop = EffectDef(
        "bubblePop", "Bubbles", .transition, kind: .transition,
        about: "Glossy bubbles rise and fill the frame, then pop one after another and leave the next picture, fresh, bright and playful.",
        tags: ["soap", "glass", "water", "y2k", "2000s", "aqua", "glossy", "kids", "fun", "summer"],
        params: [
            .px("size", "Bubble Size", 330, 40...1500, "The largest ones; the others are smaller", slider: 100...800),
            .color("color", "Color", "#7FD8FF", "The color of the bubbles"),
            .percent("gloss", "Gloss", 100, 0...200, "Highlights and bright rims"),
            .percent("film", "Rainbow", 60, 0...200, "The colors of a soap film"),
            .percent("lens", "Glass", 50, 0...200, "How strongly the bubbles bend the picture"),
            .choice("from", "Come From", "below", [("below", "Below"), ("middle", "The Middle"), ("random", "Everywhere")], "Where the bubbles appear first"),
            .seed(),
        ],
        presets: [EffectPreset("Soap", ["color": "#FFFFFF", "film": 160, "gloss": 80]), EffectPreset("Candy", ["color": "#FF8AD0", "size": 240, "from": "random"]), EffectPreset("Fizz", ["size": 120, "color": "#FFE39A", "film": 20]), EffectPreset("Giant Drops", ["size": 680, "lens": 140, "from": "middle"])],
        length: 1.2, shader: kit + """
        struct Bubble { float2 at; float r, z, born, pop; };
        // Bubbles sit on a shaken honeycomb, close enough to cover everything when all are there. Small ones float on top.
        static Bubble bubble(FX fx, P p, float2 id, float gap, float t) {
          float3 h = hash32(id + float(p.seed) * 3.7), g = hash32(id + 57.0); Bubble b; b.at = float2(id.x + 0.5 * fract(id.y * 0.5) * 2.0 + (h.x - 0.5) * 0.24, id.y * 0.866 + (h.y - 0.5) * 0.24) * gap; float2 at = b.at / fx.size;
          float order = clamp(p.from == 0 ? 1.0 - at.y : (p.from == 1 ? length((at - 0.5) * float2(fx.aspect, 1.0)) / length(float2(fx.aspect, 1.0) * 0.5) : g.x), 0.0, 1.0);
          b.born = 0.30 * order + 0.07 * h.z; b.pop = 0.55 + 0.34 * mix(order, g.y, 0.55); float x = max((t - b.born) / 0.19, 0.0), full = gap * (0.75 + 0.27 * g.z * g.z); b.z = -full / gap + 0.01 * h.x; b.r = full * (1.0 - exp(-5.5 * x) * cos(8.0 * x)); return b;
        }
        static float4 inside(FX fx, P p, Bubble b, float body) {
          float2 q = (fx.pos - b.at) / max(b.r, 1e-3); float r = min(length(q), 1.0), rim = r * r * r; float2 uv = (b.at + q * b.r * mix(1.0, 0.62 + 0.5 * rim, p.lens)) / fx.size; float4 c = fx.to(uv, 2) * max(fx.inside(uv), filled(fx).y); body = max(body, c.a);
          float3 tint = p.color.rgb; float a = atan2(q.y, q.x), up = dot(q, float2(-0.62, -0.78)) / max(r, 1e-3);
          c.rgb *= mix(float3(1.0), tint, 0.30 + 0.45 * rim) * (1.0 - 0.30 * smoothstep(0.55, 1.0, r) * smoothstep(-0.6, 0.9, up));
          float3 light = tint * (0.07 + 0.70 * pow(r, 7.0)) + rainbow(r * 1.6 + a / TAU + 0.35 * vnoise(q * 2.2 + b.z * 90.0)) * p.film * 0.42 * rim;
          // A window at the upper left, its echo at the lower right, a soft light inside.
          float2 w = float2(r - 0.74, (1.0 - up) * 0.9), v = float2(r - 0.80, (1.0 + up) * 1.6);
          light += p.gloss * (0.85 * smoothstep(0.13, 0.07, length(float2(w.x, max(w.y - 0.05, 0.0)))) + 0.32 * smoothstep(0.10, 0.04, length(v)) + tint * 0.30 * exp(-dot(q - float2(0.30, 0.42), q - float2(0.30, 0.42)) * 6.0)); c.rgb += light * body; return c;
        }
        float4 effect(FX fx, P p) {
          float t = within(fx), gap = max(p.size, 8.0) / 1.7; float2 id0 = float2(0.0, round(fx.pos.y / (0.866 * gap))); Bubble top, next; top.z = next.z = -9.0; float drops = 0.0, shade = 0.0; Bubble all[9];
          for (int i = 0; i < 9; i++) {
            float row = id0.y + float(i / 3) - 1.0; Bubble b = bubble(fx, p, float2(round(fx.pos.x / gap - 0.5 * fract(row * 0.5) * 2.0) + float(i % 3) - 1.0, row), gap, t); float off = length(fx.pos - b.at), x = (t - b.pop) / 0.075;
            if (x > 0.0) {
              // What is left of a popped one: a ring of droplets that flies apart.
              if (x < 1.0) { float2 q = fx.pos - b.at; float a = atan2(q.y, q.x) / TAU * 22.0, k = hash12(float2(floor(a), b.z * 999.0)), far = b.r * (0.92 + 0.42 * x * (0.5 + k)); drops = max(drops, smoothstep(1.0, 0.45, length(float2((fract(a) - 0.5) * TAU * far / 22.0, off - far)) / (b.r * 0.055 * (0.4 + k) * (1.0 - x) + 0.01)) * step(0.25, k)); }
              b.r = 0.0;
            }
            all[i] = b; if (off > b.r + 0.5 || b.r <= 0.0) continue;
            if (b.z > top.z) { next = top; top = b; } else if (b.z > next.z) next = b;
          }
          // Under all bubbles lies the old picture, and the new one from the moment all are there.
          float4 a = fx.from(fx.uv), b = fx.to(fx.uv), c = t < 0.52 ? a : b; if (next.z > -8.0) c = inside(fx, p, next, a.a);
          if (top.z > -8.0) c = mix(c, inside(fx, p, top, a.a), clamp(top.r - length(fx.pos - top.at) + 0.5, 0.0, 1.0));
          for (int i = 0; i < 9; i++) if (all[i].r > 0.0 && all[i].z > top.z) shade = max(shade, exp(-(length(fx.pos - all[i].at - gap * 0.03) - all[i].r) / (gap * 0.07)) * min(all[i].r / gap * 2.0, 1.0));
          c.rgb *= 1.0 - 0.38 * min(shade, 1.0); c.rgb += mix(p.color.rgb, float3(1.0), 0.6) * drops * 0.75 * c.a; return c;
        }
        """)

    static let slideshowSpin = EffectDef(
        "slideshowSpin", "Slideshow Spin", .transition, kind: .transition,
        about: "The next picture whirls in from nothing and lands with a shadow, as in the first presentation programs, for wonderfully unserious videos.",
        tags: ["presentation", "slides", "rotate", "spin in", "2000s", "office", "meme", "retro", "newspaper"],
        params: [
            .number("turns", "Turns", 1.5, -10...10, .none, "Negative values turn the other way", slider: -4...4),
            .choice("move", "Move", "in", [("in", "New One Spins In"), ("out", "Old One Spins Away")], "The new picture arrives, or the old one leaves"),
            .percent("shadow", "Shadow", 70, 0...100, "What the turning picture throws on the one behind"),
            .px("border", "Frame", 14, 0...300, "A paper edge around the picture", slider: 0...80),
            .color("color", "Frame Color", "#FFFFFF", "The line around the picture").when("border", over: 0),
            .integer("steps", "Jumps", 0, 0...30, "Moves in this many jumps, as slow computers did; 0 is smooth"),
            TransitionKit.motionBlur(45), TransitionKit.center("Where it comes from, or goes to"),
        ],
        presets: [EffectPreset("Slow Computer", ["steps": 9, "turns": 1, "border": 0]), EffectPreset("Newspaper", ["turns": 4, "border": 0, "shadow": 100]), EffectPreset("Photo Print", ["turns": 0.5, "border": 40]), EffectPreset("Throw It Away", ["move": "out", "turns": -1.5, "center": .point(Vec2(84, 80))])],
        length: 0.9, shader: kit + """
        // It whirls while it is small and has nearly straightened up when it lands.
        static float whirl(P p, float s) { return p.turns * TAU * pow(max(1.0 - s, 0.0), 1.6); }
        // The picture as a card: s from 0, gone, to 1, fills the frame.
        static float4 card(FX fx, P p, float s, bool next, float dir) {
          if (s <= 0.0) return 0.0; float2 c = mix(p.center - 0.5, float2(0.0), s) * fx.size, half_ = fx.size * 0.5 * s, q = turn(fx.pos - fx.size * 0.5 - c, -whirl(p, s) * dir); float k = clamp(0.5 - sdBox(q, half_, 0.0), 0.0, 1.0);
          float2 uv = q / (fx.size * s) + 0.5; float4 v = next ? fx.to(uv, 1) : fx.from(uv, 1); float frame_ = p.border * min(s * 3.0, 1.0) * smoothstep(1.0, 0.8, s);
          v = mix(v, float4(p.color.rgb, 1.0) * v.a, clamp(frame_ + 0.5 - min(half_.x - abs(q.x), half_.y - abs(q.y)), 0.0, 1.0) * min(frame_, 1.0) * p.color.a); return v * k;
        }
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          float2 full = filled(fx); bool in_ = p.move == 0; if (p.steps > 0) t = floor(t * float(p.steps) + 0.5) / float(p.steps); float open = p.steps > 0 ? 0.0 : shutter(fx, p.blur) * 1.3;
          // One picture lies still while the other moves over it. A title can't hide what is below, so then both move.
          float4 sum = 0.0; bool stay = in_ ? full.y > 0.5 : full.x > 0.5;
          const int N = 14;
          for (int i = 0; i < N; i++) {
            float u = clamp(t + open * ((float(i) + speck(fx)) / float(N) - 0.5), 0.0, 1.0); float4 a = card(fx, p, 1.0 - u, false, -1.0), b = card(fx, p, u, true, 1.0);
            sum += in_ ? over(b, stay ? float4(0.0) : a) : over(a, stay ? float4(0.0) : b);
          }
          sum /= float(N); if (!stay) return sum;
          // The higher the picture floats, the farther away and softer its shadow falls.
          float s = in_ ? t : 1.0 - t, high = 1.0 - s, soft = (14.0 + 60.0 * high) * fx.px; float2 c = mix(p.center - 0.5, float2(0.0), s) * fx.size + float2(16.0, 24.0) * fx.px * (0.6 + 2.0 * high), q = turn(fx.pos - fx.size * 0.5 - c, -whirl(p, s) * (in_ ? 1.0 : -1.0)); float k = smoothstep(soft, -soft, sdBox(q, fx.size * 0.5 * s, 0.0));
          float4 below = in_ ? fx.from(fx.uv) : fx.to(fx.uv); below.rgb *= 1.0 - 0.6 * p.shadow * k * smoothstep(0.0, 0.1, s); return over(sum, below);
        }
        """)

    static let windowOpen = EffectDef(
        "windowOpen", "Window Open", .transition, kind: .transition,
        about: "Outlines zoom out of a corner of the desktop, a window opens with the next picture in it, and is maximized until it fills the frame.",
        tags: ["desktop", "computer", "operating system", "2000s", "y2k", "vaporwave", "popup", "cursor", "retro", "interface"],
        params: [
            .choice("look", "Look", "glossy", [("classic", "Classic Gray"), ("glossy", "Glossy"), ("flat", "Flat and Dark")], "The style of the frame"),
            .color("color", "Color", "#2F6BE4", "Of the title bar"),
            .text("title", "Title", "My Video", "Written in the bar at the top of the window"),
            .percent("size", "Window Size", 58, 10...95, "Before it is maximized"),
            .percent("pause", "Pause", 35, 0...100, "How long the window waits before it is maximized"),
            .integer("outlines", "Outlines", 5, 0...12, "Frames that zoom ahead of the window"),
            .toggle("pointer", "Mouse Pointer", true, "It clicks where the window comes from, then on the button at the top right"),
            .spot("center", "Opens From", 13, 82, "The place the window grows from, such as an icon"),
        ],
        presets: [EffectPreset("Office Computer", ["look": "classic", "color": "#0B2A83"]), EffectPreset("Pink Dream", ["look": "classic", "color": "#FF5FC4", "title": "a e s t h e t i c", "size": 46]), EffectPreset("Lime", ["color": "#58B51F"]), EffectPreset("Night Mode", ["look": "flat", "color": "#23262F", "pointer": false])],
        assets: [.lines { p, _ in [.init(p.text("title"), at: Vec2(0, 50), anchor: Vec2(0, 0.5), size: 27, weight: 650)] }],
        length: 0.9, shader: kit + """
        // A box from its middle and half its size.
        static float box(float2 pos, float4 b) { return sdBox(pos - b.xy, b.zw, 0.0); }
        // One of three signs, about 1 large: 0 line, 1 frame, 2 cross.
        static float sign_(int k, float2 q) { return k == 0 ? sdBox(q - float2(0.0, 0.75), float2(0.8, 0.14), 0.0) : (k == 1 ? max(abs(sdBox(q, float2(0.86, 0.80), 0.0)) - 0.12, -1e3) : min(sdSegment(q, float2(-0.75), float2(0.75)), sdSegment(q, float2(-0.75, 0.75), float2(0.75, -0.75))) - 0.17); }
        // An arrow whose tip is at (0, 0).
        static float arrow(float2 q) {
          const float2 v[7] = { float2(0.0, 0.0), float2(0.0, 17.0), float2(4.0, 13.3), float2(6.7, 19.4), float2(9.3, 18.2), float2(6.6, 12.3), float2(12.0, 12.0) }; float d = 1e9, s = 1.0;
          for (int i = 0, j = 6; i < 7; j = i, i++) { float2 e = v[j] - v[i], w = q - v[i], b = w - e * clamp(dot(w, e) / dot(e, e), 0.0, 1.0); d = min(d, dot(b, b)); bool3 c = bool3(q.y >= v[i].y, q.y < v[j].y, e.x * w.y > e.y * w.x); if (all(c) || all(!c)) s = -s; }
          return s * sqrt(d);
        }
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          // First the outlines run, then the window is there and waits, then it grows to the size of the frame.
          float px = fx.px, wait = 0.30 + 0.38 * p.pause, bar = 46.0 * px, rim = (p.look == 2 ? 2.0 : 7.0) * px, big = easeInOut((t - wait) / (1.0 - wait)); big = big * (0.4 + 0.6 * big); float2 full = fx.size * 0.5; float4 small = float4(full + float2(0.0, bar * 0.5), full * p.size), w = mix(small, float4(full, full), big), icon = float4(p.center * fx.size, 34.0 * px, 24.0 * px); float up = clamp((t - 0.27) / 0.05, 0.0, 1.0);
          float4 c = fx.from(fx.uv); float3 tint = p.color.rgb;
          if (up > 0.0) {
            float4 at = float4(w.xy, w.zw * mix(0.92, 1.0, up)), outer = float4(at.x, at.y - bar * 0.5, at.zw + rim + float2(0.0, bar * 0.5)); float2 q = fx.pos - outer.xy, v = outer.zw - abs(q); float round_ = p.look == 1 ? 14.0 * px : (p.look == 2 ? 10.0 * px : 0.0), edge_ = sdBox(q, outer.zw, round_ * (1.0 - big)), y = (fx.pos.y - (outer.y - outer.w)) / (bar + rim);
            c.rgb *= 1.0 - up * (1.0 - big) * 0.42 * smoothstep(46.0 * px, -30.0 * px, sdBox(q - float2(10.0, 18.0) * px, outer.zw, 0.0));
            float3 face; float in_ = min(v.x, v.y), title = step(0.0, y) * step(y, 1.0);
            if (p.look == 0) {
              // Gray plastic with light from the upper left.
              face = float3(0.78, 0.77, 0.74); bool low = v.x < v.y ? q.x > 0.0 : q.y > 0.0; if (in_ < 3.0 * px) face = low ? float3(0.36) : float3(0.97);
              if (title > 0.5 && in_ > rim * 0.8 && y < 0.94) face = mix(tint, mix(tint, float3(1.0), 0.45), clamp((q.x + outer.z) / (outer.z * 2.0), 0.0, 1.0));
            } else if (p.look == 1) {
              // A bright band at the top, darker right below it, light again at the lower edge.
              face = tint * mix(1.0, 0.72, clamp(y, 0.0, 1.0)); if (title > 0.5) face = mix(face, float3(1.0), 0.60 * smoothstep(0.02, 0.10, y) * smoothstep(0.46, 0.20, y) + 0.16 * smoothstep(0.55, 1.0, y)); face = mix(face, tint * 0.35, smoothstep(2.2 * px, 0.6 * px, -edge_));
            } else { face = tint * (title > 0.5 ? 1.0 : 0.8); face = mix(face, float3(0.55), 0.6 * smoothstep(1.6 * px, 0.6 * px, -edge_)); }
            float left = outer.x - outer.z, mid = outer.y - outer.w + (bar + rim) * 0.5;
            // The title, then three buttons at the right end.
            float2 from_ = float2(fx.pos.x - left - 20.0 * px, fx.pos.y - mid + fx.size.y * 0.5) / fx.size; float room = step(fx.pos.x, outer.x + outer.z - 150.0 * px); bool pale = luma(face) > 0.72; if (p.look == 1 && !pale) face *= 1.0 - 0.5 * fx.aux(0, from_ - 2.0 * fx.unit()).a * room; face = mix(face, float3(pale ? 0.08 : 1.0), fx.aux(0, from_).a * room * title);
            for (int k = 0; k < 3; k++) {
              float2 b = fx.pos - float2(outer.x + outer.z - rim - (25.0 + 38.0 * float(2 - k)) * px, mid); float r = 15.0 * px, d = sdBox(b, float2(r), p.look == 1 ? 6.0 * px : 0.0), m = sign_(k, b / (6.8 * px)) * 6.8 * px; bool down = k == 1 && t > wait - 0.05 && t < wait + 0.06;
              if (p.look == 0) { float3 g = float3(0.80, 0.79, 0.76); if (d > -2.2 * px) g = (b.x + b.y > 0.0) != down ? float3(0.38) : float3(0.98); face = mix(face, mix(g, float3(0.05), clamp(0.5 - m, 0.0, 1.0)), clamp(0.5 - d, 0.0, 1.0)); }
              else if (p.look == 1) { float3 g = k == 2 ? float3(0.90, 0.24, 0.16) : mix(tint, float3(1.0), 0.12); g = mix(g * 0.8, mix(g, float3(1.0), 0.65), smoothstep(0.9, -0.9, b.y / r)) * (down ? 0.6 : 1.0); g = mix(g, float3(1.0), 0.8 * smoothstep(-0.4 * px, -1.4 * px, d) * smoothstep(-3.0 * px, -1.6 * px, d)); face = mix(face, mix(g, float3(1.0), clamp(0.5 - m, 0.0, 1.0)), clamp(0.5 - d, 0.0, 1.0)); }
              else face = mix(mix(face, float3(1.0), down ? 0.25 * clamp(0.5 - d, 0.0, 1.0) : 0.0), float3(0.92), clamp(0.5 - m, 0.0, 1.0));
            }
            float2 uv = (fx.pos - at.xy) / (at.zw * 2.0) + 0.5; float4 s = mix(float4(face, 1.0), fx.to(uv, 1), clamp(0.5 - box(fx.pos, at), 0.0, 1.0)); if (p.look == 0) s.rgb = mix(s.rgb, float3(0.30), clamp(0.5 - abs(box(fx.pos, at)) + 1.0 * px, 0.0, 1.0) * (1.0 - big));
            c = mix(c, s, clamp(0.5 - edge_, 0.0, 1.0) * up);
          }
          // Outlines, one after another, light with a dark side so they show on anything.
          for (int k = 0; k < p.outlines; k++) { float u = t / 0.30 * 1.5 - 0.5 * float(k) / max(float(p.outlines - 1), 1.0); if (u <= 0.0 || u >= 1.0) continue; float4 b = mix(icon, float4(small.x, small.y - bar * 0.5, small.zw + float2(rim, rim + bar * 0.5)), easeInOut(u)); float d = abs(box(fx.pos, b)); c = mix(c, float4(float3(0.05), 1.0), 0.5 * clamp(3.0 * px - d, 0.0, 1.0)); c = mix(c, float4(1.0), clamp(1.6 * px - d + 0.3, 0.0, 1.0)); }
          if (p.pointer) {
            // The pointer goes from where it clicked first to the middle button.
            float2 b = float2(small.x + small.z - 63.0 * px, small.y - small.w - (bar + rim) * 0.5 + rim * 0.5), at = mix(icon.xy, b, easeInOut((t - 0.12) / max(wait - 0.18, 0.05))); float d = arrow((fx.pos - at) / (2.5 * px)) * 2.5 * px, show = smoothstep(0.0, 0.03, t) * smoothstep(wait + 0.20, wait + 0.10, t);
            c = mix(c, float4(float3(0.0), 1.0), 0.35 * show * smoothstep(9.0 * px, -4.0 * px, arrow((fx.pos - at - float2(4.0, 7.0) * px) / (2.5 * px)) * 2.5 * px)); c = mix(c, float4(float3(clamp(0.5 - d - 2.6 * px, 0.0, 1.0)), 1.0), clamp(0.5 - d, 0.0, 1.0) * show);
          }
          return c;
        }
        """)

    static let matrixDissolve = EffectDef(
        "matrixDissolve", "Random Bars", .transition, kind: .transition,
        about: "Thin bars of the next picture light up at random places until none of the old one is left, as whole lines like in old slide shows or as short pieces that rain down.",
        tags: ["lines", "stripes", "strips", "matrix", "digital", "rain", "presentation", "2000s", "code"],
        params: [
            .px("size", "Bar Width", 16, 1...400, "How thick one bar is", slider: 2...120),
            .choice("way", "Bars", "level", [("level", "Side by Side, Level"), ("upright", "Upright")], "Which way the bars lie"),
            .percent("length", "Length", 100, 2...100, "100 are whole lines, less breaks them into pieces"),
            .percent("sweep", "Sweep", 0, 0...100, "0 is random everywhere, 100 goes from one end to the other"),
            .percent("slide", "Slide", 25, 0...200, "How far the bars shift as they arrive"),
            .percent("flash", "Flash", 60, 0...200, "Bars light up as they arrive"),
            .color("color", "Flash Color", "#BFE3FF", "How new pieces light up").when("flash", over: 0),
            .seed(),
        ],
        presets: [EffectPreset("Slide Show", ["flash": 0, "slide": 0, "size": 10]), EffectPreset("Green Rain", ["way": "upright", "length": 16, "sweep": 65, "color": "#38FF6A", "flash": 160, "size": 14, "slide": 40]), EffectPreset("Wide Bars", ["size": 90, "slide": 120, "flash": 30]), EffectPreset("Comb", ["way": "upright", "size": 40, "slide": 100, "sweep": 50, "flash": 0])],
        length: 0.8, shader: kit + """
        float4 effect(FX fx, P p) {
          bool level = p.way == 0; float2 s = level ? fx.size : fx.size.yx, q = level ? fx.pos : fx.pos.yx; float wide = max(1.0, p.size), bar = floor(q.y / wide), h = hash12(float2(bar, float(p.seed) * 1.7)), len = p.length < 0.995 ? max(p.length * s.x, 4.0) : 1e6;
          // q.x runs along the bars. Pieces start anywhere on their line.
          float piece = floor(q.x / len + h * 7.0), mid = len < 1e5 ? clamp((piece + 0.5 - h * 7.0) * len / s.x, 0.0, 1.0) : (bar + 0.5) * wide / s.y, order = mix(hash12(float2(bar, piece) + float(p.seed) * 3.1), clamp(mid, 0.0, 1.0) * 0.85 + 0.15 * h, p.sweep);
          const float arrive = 0.22; float k = clamp((within(fx) * (1.0 + arrive) - order) / arrive, 0.0, 1.0), rest = (1.0 - k) * (1.0 - k); if (k <= 0.0) return fx.from(fx.uv); if (k >= 1.0) return fx.to(fx.uv);
          // Every bar comes from its own side and is bright at first.
          float2 off = float2((hash12(float2(bar, 9.0)) < 0.5 ? -1.0 : 1.0) * rest * p.slide * 0.35, 0.0); if (!level) off = off.yx; float2 uv = fx.uv + off; float4 b = fx.to(uv, 2) * max(fx.inside(uv), filled(fx).y), c = mix(fx.from(fx.uv), b, smoothstep(0.0, 0.25, k));
          float light = p.flash * rest * smoothstep(0.0, 0.12, k); c.rgb = mix(c.rgb, p.color.rgb * c.a, min(light * 0.55, 1.0)) + p.color.rgb * c.a * light * 0.35; return c;
        }
        """)
}
