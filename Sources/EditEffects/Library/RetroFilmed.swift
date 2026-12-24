import EditCore

extension RetroEffects {
    static let filmedScreen = EffectDef(
        "filmedScreen", "Filmed Screen", .retro,
        about: "As if someone had held a phone up to a screen: waves of color where its dots meet the camera's, a dark bar that rolls through, a slanted view, reflections and an unsteady hand. For bootlegs, found footage and pictures inside pictures.",
        tags: ["moire", "phone recording", "bootleg", "cam rip", "monitor", "tv", "screen recording", "refresh lines", "found footage", "handheld", "leak", "rainbow lines", "reaction video", "filming a tv", "camera footage", "footage", "pirated movie", "cinema", "television"],
        params: [
            .percent("moire", "Color Waves", 55, 0...100, "Curved bands of color, where the dots of the screen and of the camera nearly match"),
            .choice("kind", "Screen", "flat", [("flat", "Flat Screen"), ("tube", "Tube Television")], "Tubes bulge, show dark waves instead of colored ones and flicker"),
            .number("angle", "From the Side", 9, -50...50, .degrees, "How far to the side the camera stands"),
            .number("zoom", "Closeness", 112, 40...400, .percent, "Below 100 the edge of the screen and the dark room come into view", slider: 60...220),
            .percent("shake", "Unsteady Hand", 40, 0...100, "How much the camera sways"),
            .percent("band", "Rolling Bar", 35, 0...100, "Dark bars that wander over the picture, because screen and camera don't keep the same time"),
            .percent("glare", "Reflections", 35, 0...100, "A window and a lamp mirrored in the glass"),
            .percent("glow", "Blooming Lights", 45, 0...100, "The camera is dazzled by bright parts"),
        ],
        presets: [
            EffectPreset("In the Back Row", ["zoom": 74, "angle": -13, "moire": 25, "band": 55, "glare": 0, "glow": 70, "shake": 60]),
            EffectPreset("Living Room Television", ["kind": "tube", "zoom": 82, "angle": 15, "band": 70, "glare": 60, "moire": 60]),
            EffectPreset("Nose to the Glass", ["zoom": 210, "moire": 100, "angle": 18, "band": 20, "glare": 20]),
            EffectPreset("Only the Waves", ["zoom": 100, "angle": 0, "shake": 0, "glare": 0, "band": 0, "moire": 85, "glow": 0]),
        ],
        passes: [.blur(scale: 0.25, linear: true) { _ in 46 }, .run("filmed")],
        animated: true, margin: { 60 + $0["shake"] * 0.6 + abs($0["angle"]) * 6 + max($0["zoom"] - 100, 0) * 8 },
        shader: """
        // Where the camera looks at on the screen, from -0.5 to 0.5 of its height, and how far away that is.
        static float3 seen(FX fx, P p, float2 q, float t) {
          float2 sway = float2(vnoise(float2(t * 0.55, 3.0)) + 0.35 * vnoise(float2(t * 2.3, 9.0)), vnoise(float2(t * 0.62, 17.0)) + 0.35 * vnoise(float2(t * 2.6, 5.0))) - 0.67; sway *= p.shake;
          q = turn(q, (vnoise(float2(t * 0.4, 31.0)) - 0.5) * 0.05 * p.shake) + sway * 0.035;
          // The screen stands turned in front of the camera; the ray through this pixel meets it somewhere.
          float a = p.angle + sway.x * 0.05, b = 0.35 * abs(p.angle) * 0.4 + sway.y * 0.05, ca = cos(a), sa = sin(a), cb = cos(b), sb = sin(b); constexpr float f = 1.7;
          float3 x = float3(ca, 0.0, -sa), y = float3(sa * sb, cb, ca * sb), z = cross(x, y), ray = float3(q, f); float far = f / max(p.zoom, 0.05); float3 hit = ray * (far * z.z / max(dot(ray, z), 0.05)) - float3(0.0, 0.0, far);
          float2 s = float2(dot(hit, x), dot(hit, y)); if (p.kind == 1) { float2 w = s / float2(0.5 * fx.aspect, 0.5); s *= 1.0 + 0.035 * dot(w.yx, w.yx); } return float3(s, hit.z + far);
        }
        static bool whole(FX fx) { return min(min(fx.src(float2(0.02)).a, fx.src(float2(0.98)).a), min(fx.src(float2(0.02, 0.98)).a, fx.src(float2(0.98, 0.02)).a)) > 0.5; }
        float4 filmed(FX fx, P p) {
          float t = fx.time; float2 q = fx.centered(); float3 at = seen(fx, p, q, t); float2 uv = at.xy / float2(fx.aspect, 1.0) + 0.5; bool room = whole(fx); if (room && fx.margin && !(fx.inside(fx.uv) > 0.0)) return 0.0;
          float2 half_ = float2(fx.aspect, 1.0) * 0.5; float off = sdBox(at.xy, half_, p.kind == 1 ? 0.035 : 0.006), on = room ? smoothstep(0.0012, -0.0012, off) : 1.0;

          // The phone doesn't focus quite right.
          float2 k = 1.1 * fx.px / fx.size; float4 c = 0.0; for (int i = 0; i < 4; i++) c += fx.src(uv + k * float2(i & 1 ? 1.0 : -1.0, i & 2 ? 1.0 : -1.0), room ? 2 : 0) * 0.25; float a = c.a; float3 v = plain(c);

          // Dots of the screen against dots of the camera: what is left is the difference of their counts, slow waves that bend with the view.
          // The three colors of a dot sit side by side, so their waves do, too.
          float dots = p.kind == 1 ? 486.0 : 1080.0; float2 n = at.xy * dots, m = q * dots / max(p.zoom, 0.05) * (1.004 + 0.022 * dot(q, q)) + float2(0.0, t * 0.9), w = n - m; float rough = fwidth(w.x) + fwidth(w.y), calm = smoothstep(0.9, 0.35, rough);
          float3 hue = cos(TAU * (w.x + 0.35 * w.y + float3(0.0, 0.333, 0.667))), dark = float3(cos(TAU * w.y)); float cross_ = cos(TAU * (w.x * 2.0 - w.y));
          float3 wave = p.kind == 1 ? dark * 0.75 + hue * 0.22 : hue * (0.62 + 0.38 * cross_) + dark * 0.30; v = toLinear(v);
          float seen_ = p.moire * calm * (p.kind == 1 ? 0.62 : 0.42); v *= 1.0 + wave * seen_;

          // The screen draws from top to bottom, the camera reads in another time: parts of the picture are caught while they fade.
          float bar = fract(uv.y * 0.85 - t * (p.kind == 1 ? 0.43 : 0.21)), shade = smoothstep(0.0, 0.10, bar) * smoothstep(p.kind == 1 ? 0.62 : 0.50, 0.30, bar); v *= 1.0 - p.band * (p.kind == 1 ? 0.62 : 0.40) * shade;
          v *= 1.0 + p.band * 0.05 * (hash11(floor(t * 30.0)) - 0.5) * (p.kind == 1 ? 2.0 : 1.0);
          // Its black glows a little, seen from the side more, and there its colors shift.
          float slant = clamp(abs(p.angle) * 1.2 + 0.25 * length(at.xy - q), 0.0, 1.0); v = v * mix(float3(1.0), float3(0.90, 0.97, 1.02), slant) + float3(0.0052, 0.0060, 0.0090) * (1.0 + 2.0 * slant);
          v *= on;

          if (room) {
            // The glass mirrors a window with a cross in it, and a lamp, in front of it all and with a sway of their own.
            float2 g = turn(at.xy * float2(0.92, 1.0) + (at.xy - q) * 1.4 - float2(0.27 * fx.aspect, -0.16), -0.13); g.x += g.y * 0.24;
            float pane = smoothstep(0.030, -0.030, sdBox(g, float2(0.150, 0.205), 0.01)) * (1.0 - 0.75 * smoothstep(0.018, 0.004, min(abs(g.x), abs(g.y + 0.03)))) * (0.75 + 0.5 * vnoise(g * 9.0)); float2 l = at.xy + float2(0.34 * fx.aspect, 0.22) + (at.xy - q) * 0.9;
            float lamp = exp(-dot(l, l) * 260.0) + 0.16 * exp(-dot(l, l) * 14.0), smear = 0.6 + 0.8 * vnoise(at.xy * float2(3.0, 9.0) + 4.0);
            v += p.glare * smoothstep(0.0, -0.01, off) * (float3(0.62, 0.78, 1.0) * pane * 0.085 + float3(1.0, 0.76, 0.46) * lamp * 0.42 + float3(0.7, 0.8, 1.0) * 0.007 * smear);
            // Around the screen its frame, and a room that only the screen lights up.
            float rim = smoothstep(0.0, 0.004, off) * smoothstep(0.050, 0.046, off), wall = smoothstep(0.046, 0.052, off); float3 around = 0.0; for (int i = 0; i < 9; i++) around += toLinear(plain(fx.pass(0, float2(0.18 + 0.32 * float(i % 3), 0.18 + 0.32 * float(i / 3))))) / 9.0; around = mix(around, toLinear(plain(fx.pass(0, clamp(uv, 0.1, 0.9)))), 0.35 * exp(-max(off, 0.0) * 14.0));
            float3 spill = around * exp(-max(off, 0.0) * 5.0);
            v += rim * (float3(0.0045, 0.0045, 0.0052) + spill * 0.030 * smoothstep(0.03, 0.0, off) + 0.012 * smoothstep(0.004, 0.0, abs(off - 0.047))) + wall * (float3(0.0016, 0.0017, 0.0022) + spill * 0.075 * (0.8 + 0.4 * vnoise(q * 5.0)));
          }
          // Bright light spreads in the small lens.
          float3 bloom = toLinear(plain(fx.pass(0, room ? clamp(uv, 0.0, 1.0) : uv))) * (room ? exp(-max(off, 0.0) * 34.0) : 1.0); v += p.glow * (max(bloom - 0.05, 0.0) * 0.52 + bloom * bloom * 0.5);
          v = v * 1.10 / (1.0 + 0.10 * v); v = toGamma(v); float r = length(q) / length(half_); v *= 1.0 - 0.20 * r * r * (room ? 1.0 : 0.0);
          float3 h = hash33(float3(floor(fx.pos / fx.px / 1.5), floor(t * 24.0))) - 0.5; v += (h.x + 0.5 * h * float3(1.0, 0.6, 1.0)) * 0.035 * (1.0 - 0.5 * luma(v));
          return premul(clamp(v, 0.0, 1.0), room ? 1.0 : a) * (room && fx.margin ? fx.inside(fx.uv) : 1.0);
        }
        """)
}
