import VFXCore

extension RetroEffects {
    /// Text for the date display of a film camera. Each letter becomes three quarter block characters on a `.glyphs` sheet, whose quarters are
    /// its seven bars and its points; `bars` in the shader reads them back exactly at every size.
    private static func barText(_ text: String) -> (letters: String, font: String) {
        // Bars: 1 top, 2 upper right, 4 lower right, 8 bottom, 16 lower left, 32 upper left, 64 middle. 128 a stroke above, 256 a point below, 512 a colon.
        let table: [Character: Int] = [
            "0": 63, "1": 6, "2": 91, "3": 79, "4": 102, "5": 109, "6": 125, "7": 7, "8": 127, "9": 111, "A": 119, "B": 124, "C": 57, "D": 94, "E": 121, "F": 113, "G": 61, "H": 118,
            "I": 6, "J": 30, "K": 117, "L": 56, "M": 55, "N": 84, "O": 63, "P": 115, "Q": 103, "R": 80, "S": 109, "T": 120, "U": 62, "V": 28, "W": 126, "X": 118, "Y": 110, "Z": 91,
            "-": 64, "_": 8, "'": 128, "’": 128, ".": 256, ",": 256, "/": 64, ":": 512,
        ]
        let quarters = Array(" ▘▝▀▖▌▞▛▗▚▐▜▄▙▟█")
        var out = ""
        for letter in text.uppercased().prefix(20) {
            let bits = table[letter] ?? 0
            for k in 0..<3 { out.append(quarters[bits >> (4 * k) & 15]) }
        }
        return (out, "Menlo")
    }

    static let disposableCamera = EffectDef(
        "disposableCamera", "Disposable Camera", .retro,
        about: "Snapshots from a cardboard film camera of the nineties: a hard flash in the middle and darkness behind, a cheap plastic lens, grain, a light leak and an orange date. Moving, or as a series of photos.",
        tags: ["party", "flash photo", "film camera", "point and shoot", "single use", "snapshot", "35mm", "analog", "light leak", "date stamp", "90s", "2000s", "nostalgia", "photo dump", "lomo", "toy camera", "indie sleaze", "friends", "photo", "film photo", "vintage", "dump"],
        params: [
            .percent("flash", "Flash", 60, 0...100, "Hard light from the camera: the middle shines, the rest sinks into the dark"),
            .choice("film", "Film", "warm", [("warm", "Warm"), ("green", "Green"), ("night", "Purple Night"), ("expired", "Expired"), ("mono", "Black and White")], "How the film sees colors"),
            .percent("fade", "Faded", 30, 0...100, "Milky blacks and tired colors"),
            .percent("grain", "Grain", 50, 0...200, "Coarse, colorful grain of fast film", slider: 0...100),
            .percent("lens", "Plastic Lens", 55, 0...100, "Soft, dark corners and colored edges"),
            .percent("leak", "Light Leak", 35, 0...100, "Light that crept through the cardboard at one side"),
            .text("date", "Date", "'97  8 23", "Burnt in at the bottom right; empty for none"),
            .number("rate", "Photos a Second", 0, 0...12, .none, "Holds the picture like a series of photos, each with its own flash; 0 keeps it moving", slider: 0...6),
        ],
        presets: [
            EffectPreset("House Party", ["flash": 95, "film": "warm", "grain": 65, "leak": 15, "date": "'98 12 31"]),
            EffectPreset("Road Trip", ["flash": 0, "film": "green", "fade": 45, "leak": 75, "lens": 75, "date": ""]),
            EffectPreset("After Midnight", ["flash": 80, "film": "night", "grain": 95, "leak": 25, "date": "'01  3 17"]),
            EffectPreset("Found in a Drawer", ["flash": 25, "film": "expired", "fade": 80, "grain": 75, "leak": 60, "date": "'94  7  9"]),
            EffectPreset("Photo Dump", ["rate": 2.5, "flash": 75, "leak": 45]),
            EffectPreset("School Paper", ["film": "mono", "flash": 50, "fade": 20, "grain": 80, "leak": 0, "date": ""]),
        ],
        passes: [.run("exposed", scale: 0.5), .blur(scale: 0.5) { _ in 7 }, .blur(scale: 0.25, linear: true, input: 0) { _ in 54 }, .run("photo")],
        assets: [.glyphs { p in barText(p.text("date")) }],
        memory: .frames { p, _, time in [p["rate"] > 0 ? RetroKit.hold(p["rate"], time) : 0] },
        animated: true,
        shader: RetroKit.film + """
        // Which photo of the series this is; without a series the picture just runs.
        static float shotOf(FX fx, P p) { return p.rate > 0.0 ? floor(fx.time * max(p.rate, 0.5) + 0.01) : 0.0; }
        static float2 round_(FX fx, P p, float2 uv, float k) { float2 q = uv - 0.5; float r = dot(q, q); return 0.5 + q * (1.0 - k * p.lens * (0.5 - r)); }
        // The scene in linear light, lit by the flash.
        static float3 lit(FX fx, P p, float2 uv) {
          float n = shotOf(fx, p); float2 q = (uv - 0.5 - (hash21(n + 2.0) - 0.5) * 0.12 * step(0.5, n)) * fx.size / min(fx.size.x, fx.size.y); float r = dot(q, q);
          // Next to an edge the lens looks past the letter or cut-out: there it takes what is right here.
          float4 s = fx.echo(0, uv); s += fx.echo(0, fx.uv) * (1.0 - s.a); float3 c = toLinear(plain(s));
          return c * mix(float3(1.06), float3(1.0, 1.0, 1.06) * (0.075 + 3.0 / (1.0 + 7.5 * r + 26.0 * r * r)), p.flash);
        }
        float4 exposed(FX fx, P p) { float a = fx.echo(0, fx.uv).a; return float4(clamp(toGamma(lit(fx, p, round_(fx, p, fx.uv, 0.10))), 0.0, 1.6) * a, a); }

        // One letter of the date, one wide and two high: how far the next glowing bar is.
        static bool barOn(FX fx, int bit) { int n = bit >> 2; return fx.auxT[0].read(uint2(n * 64 + ((bit & 1) != 0 ? 41 : 23), (bit & 2) != 0 ? 50 : 22)).a > 0.5; }
        static float bars(FX fx, float2 q) {
          int all = int(fx.auxT[0].get_width() / 192); float d = 9.0; q.x += (q.y - 1.0) * 0.12;
          for (int k = -1; k <= 1; k++) {
            int i = int(floor(q.x / 1.55)) + k; if (i < 0 || i >= all) continue;
            float2 f = q - float2(float(i) * 1.55 + 0.25, 0.0); int b = i * 12;
            constexpr float g = 0.09; if (barOn(fx, b)) d = min(d, sdSegment(f, float2(g, 0.0), float2(1.0 - g, 0.0)));
            if (barOn(fx, b + 1)) d = min(d, sdSegment(f, float2(1.0, g), float2(1.0, 1.0 - g))); if (barOn(fx, b + 2)) d = min(d, sdSegment(f, float2(1.0, 1.0 + g), float2(1.0, 2.0 - g)));
            if (barOn(fx, b + 3)) d = min(d, sdSegment(f, float2(g, 2.0), float2(1.0 - g, 2.0))); if (barOn(fx, b + 4)) d = min(d, sdSegment(f, float2(0.0, 1.0 + g), float2(0.0, 2.0 - g)));
            if (barOn(fx, b + 5)) d = min(d, sdSegment(f, float2(0.0, g), float2(0.0, 1.0 - g))); if (barOn(fx, b + 6)) d = min(d, sdSegment(f, float2(g, 1.0), float2(1.0 - g, 1.0)));
            if (barOn(fx, b + 7)) d = min(d, sdSegment(f, float2(0.8, 0.0), float2(0.8, 0.35))); if (barOn(fx, b + 8)) d = min(d, length(f - float2(0.5, 2.0)) - 0.04);
            if (barOn(fx, b + 9)) d = min(d, min(length(f - float2(0.5, 0.6)), length(f - float2(0.5, 1.4))) - 0.04);
          }
          return d;
        }
        // Light through a gap in the cardboard: a soft flame from one side, white at the edge, then yellow, orange and deep red.
        static float3 leakLight(FX fx, P p, float n) {
          float3 h = hash31(n + fract(fx.seed * 0.0137) * 40.0 + 1.0); float t = p.rate > 0.0 ? n * 3.1 : fx.time * 0.22; float2 uv = fx.uv;
          float side = h.y < 0.55 ? 1.0 - uv.x : (h.y < 0.90 ? uv.x : uv.y * 0.8), along_ = h.y < 0.90 ? uv.y : uv.x;
          float reach = p.leak * (0.10 + 0.62 * vnoise(float2(along_ * 1.5 + h.x * 30.0, t)) * smoothstep(1.05, 0.25, abs(along_ - 0.15 - 0.7 * h.z)) + 0.12 * vnoise(float2(along_ * 6.0, t * 1.7 + 9.0)));
          float d = side / max(reach, 1e-3), heat = exp(-2.0 * d * d) * min(p.leak * 2.0, 1.0);
          return float3(1.0, 0.20, 0.05) * heat + float3(0.55, 0.50, 0.12) * heat * heat + float3(0.4, 0.55, 0.6) * pow(heat, 5.0) * p.leak;
        }
        float4 photo(FX fx, P p) {
          float n = shotOf(fx, p), a = fx.echo(0, fx.uv).a; float2 at = round_(fx, p, fx.uv, 0.10), q = fx.centered() / float2(max(fx.aspect, 1.0), max(1.0 / fx.aspect, 1.0)); float r = dot(q, q) * 4.0;
          // Sharp in the middle, soft and fringed toward the corners.
          float3 v = float3(lit(fx, p, round_(fx, p, fx.uv, 0.106)).r, lit(fx, p, at).g, lit(fx, p, round_(fx, p, fx.uv, 0.094)).b); v = toGamma(v);
          float4 s = fx.pass(1, fx.uv); v = mix(v, plain(s), clamp((0.25 + 0.85 * smoothstep(0.12, 0.75, r)) * p.lens, 0.0, 1.0));
          // Strong light comes back from the back of the film as a warm glow.
          float3 glow = plain(fx.pass(2, fx.uv)); v += max(glow - 0.42, 0.0) * float3(0.42, 0.17, 0.08);
          v *= 1.0 - (0.10 + 0.52 * p.lens) * smoothstep(0.20, 1.35, r);

          // Film: a soft shoulder, then its own idea of shadows and lights.
          v = 1.0 - exp(-v * 1.28); v = v * 1.36; float l = luma(v); v = mix(v, smoothstep(-0.04, 1.02, v), 0.65);
          float3 low, high_, mid; float color = 1.12;
          switch (p.film) {
            case 0: low = float3(0.012, 0.020, 0.030); high_ = float3(1.02, 0.965, 0.83); mid = float3(1.08, 1.0, 0.88); break;
            case 1: low = float3(0.0, 0.034, 0.030); high_ = float3(0.97, 1.0, 0.91); mid = float3(0.93, 1.07, 0.96); break;
            case 2: low = float3(0.052, 0.008, 0.070); high_ = float3(1.0, 0.93, 0.95); mid = float3(1.03, 0.90, 1.10); break;
            case 3: low = float3(0.085, 0.028, 0.050); high_ = float3(1.0, 0.95, 0.84); mid = float3(1.08, 0.97, 0.93); color = 0.80; break;
            default: low = 0.02; high_ = float3(1.0, 0.985, 0.95); mid = 1.0; color = 0.0;
          }
          v = pow(max(v, 0.0), 1.0 / mid); v = max(saturateColor(v, color * (1.0 - 0.45 * p.fade)), 0.0);
          low = low * (0.5 + 1.2 * p.fade) + p.fade * 0.085; v = low + v * (high_ * (1.0 - 0.06 * p.fade) - low);

          float3 g = grain(fx, 3.1, 0.6, p.rate > 0.0 ? n + 0.5 : filmFrame(fx, 18.0)); v += mix(float3(g.x), g, p.film == 4 ? 0.0 : 0.55) * p.grain * 0.20 * (0.35 + 0.65 * grainy(l)) * (1.25 - l * 0.6);
          v = blendScreen(clamp(v, 0.0, 1.0), clamp(p.leak > 0.0 ? leakLight(fx, p, n) : float3(0.0), 0.0, 1.0));
          // Each photo of a series begins with the flash itself.
          if (p.rate > 0.0) v += p.flash * 0.9 * exp(-(fx.time - n / max(p.rate, 0.5)) * 26.0);

          // The date burns through the back of the film. Words and cut-outs have no corner to hold it.
          float size = 15.0 * fx.px, wide = float(fx.auxT[0].get_width() / 192) * 1.55; float2 d = (fx.pos - fx.size + float2(74.0, 62.0) * fx.px) / size + float2(wide, 2.0);
          if (all(d > float2(-3.0)) && d.y < 5.0 && min(min(fx.echo(0, float2(0.01)).a, fx.echo(0, float2(0.99)).a), min(fx.echo(0, float2(0.01, 0.99)).a, fx.echo(0, float2(0.99, 0.01)).a)) > 0.5) {
            float e = bars(fx, d), aa = 0.6 / size; v = blendScreen(clamp(v, 0.0, 1.0), clamp(float3(1.0, 0.20, 0.02) * (0.62 * exp(-e * 5.5) + 0.20 * exp(-e * 1.5)), 0.0, 1.0));
            v = mix(v, float3(1.0, 0.52, 0.12), smoothstep(0.115 + aa, 0.115 - aa, e)); v = mix(v, float3(1.0, 0.83, 0.42), 0.8 * smoothstep(0.075 + aa, 0.02 - aa, e));
          }
          return premul(clamp(v, 0.0, 1.0), a);
        }
        """)
}
