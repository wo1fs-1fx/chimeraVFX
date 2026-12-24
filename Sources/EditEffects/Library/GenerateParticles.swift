import EditCore

/// Things that fly: confetti, petals, hearts, sparks, soft lights, and fire.
extension GenerateEffects {
    /// For effects made of many separate pieces. The shader before it has to define
    /// `count(FX, P)`, how many there are, and `reach(FX, P, i)`: the middle of piece i (in frame heights from the center) and its radius.
    static let tiles = """
    // The picture is cut into small tiles. Each notes which pieces touch it, the nearest (last) first, so a pixel only has to draw those.
    static float4 touching(FX fx, P p, int skip) {
      float2 half_ = 0.5 * float2(abs(dfdx(fx.pos.x)), abs(dfdy(fx.pos.y))) / fx.size.y, q = fx.centered(); float4 ids = float4(-1.0); int found = 0;
      for (int i = count(fx, p) - 1; i >= 0; i--) {
        float3 s = reach(fx, p, i); float2 d = max(abs(q - s.xy) - half_, 0.0); if (dot(d, d) > s.z * s.z) continue;
        if (found >= skip) ids[found - skip] = float(i); if (++found == skip + 4) break;
      }
      return ids;
    }
    float4 tilesA(FX fx, P p) { return touching(fx, p, 0); }
    float4 tilesB(FX fx, P p) { return touching(fx, p, 4); }
    static float4 listed(FX fx, int step) {
      texture2d<float> t = fx.passT[step]; float2 size = float2(t.get_width(), t.get_height());
      return t.read(uint2(clamp(fx.map(fx.uv) * size, float2(0.0), size - 1.0)));
    }
    """

    /// The steps that go with it; the last one draws.
    static func tiled(_ draw: String) -> [Pass] { [.run("tilesA", scale: 1.0 / 16), .run("tilesB", scale: 1.0 / 16), .run(draw)] }

    static let confetti = EffectDef(
        "confetti", "Confetti", .generate, kind: .generator,
        about: "Tumbling paper confetti and streamers that rain down, burst from a point or shoot out of both lower corners, for birthdays, wins and grand finales.",
        tags: ["party", "celebration", "birthday", "winner", "new year", "burst", "streamers", "particles", "overlay", "year's eve", "graduation", "money", "cash", "dollars", "make it rain", "jackpot", "rain of money"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "How many pieces"),
            .choice("mode", "From", "fall", [("fall", "Falling"), ("burst", "Burst"), ("cannons", "Two Cannons")], "Where the pieces come from"),
            .percent("size", "Size", 100, 30...300, "How large the pieces are"),
            .number("speed", "Speed", 1, 0.1...4, .times, "Low values are slow motion", slider: 0.1...2),
            .percent("power", "Power", 100, 20...250, "How far the burst flies").when("mode", "burst", "cannons"),
            .number("again", "Again After", 0, 0...20, .seconds, "0 goes off once, at the start of the clip").when("mode", "burst", "cannons"),
            .spot("center", "Burst Point", 50, 55, "Where it bursts").when("mode", "burst"),
            .choice("shapes", "Pieces", "mix", [("mix", "Mixed"), ("paper", "Paper"), ("dots", "Dots"), ("streamers", "Streamers"), ("stars", "Stars"),
                ("hearts", "Hearts"), ("bills", "Money")], "What is thrown"),
            .seed(),
            .color("color1", "Color 1", "#FF3D6E", "One of the four colors the pieces come in").in("Colors"),
            .color("color2", "Color 2", "#FFC93C", "One of the four colors the pieces come in").in("Colors"),
            .color("color3", "Color 3", "#29C7F2", "One of the four colors the pieces come in").in("Colors"),
            .color("color4", "Color 4", "#7A4DFF", "One of the four colors the pieces come in").in("Colors"),
        ],
        presets: [
            EffectPreset("Big Burst", ["mode": "burst", "amount": 90]),
            EffectPreset("Party Cannons", ["mode": "cannons", "amount": 85, "again": 3]),
            EffectPreset("Gold", ["color1": "#F7D774", "color2": "#D9A62E", "color3": "#FFF3C4", "color4": "#B57F1E", "amount": 75]),
            EffectPreset("Streamers", ["shapes": "streamers", "amount": 45, "size": 130]),
            EffectPreset("Pastel Dots", ["shapes": "dots", "color1": "#FFB3C7", "color2": "#FFE5A8", "color3": "#B5E8FF", "color4": "#D5C2FF", "speed": 0.6]),
            EffectPreset("Money Rain", ["shapes": "bills", "color1": "#A9C79A", "color2": "#8FB583", "color3": "#BFD3A8", "color4": "#9CBF93", "size": 170,
                "amount": 72, "speed": 0.8]),
        ],
        passes: tiled("draw"),
        animated: true,
        shader: kit + """
        struct Piece { float2 at; float r, spin, tilt, soft, seen; int kind; float4 color; float3 h; };
        static int count(FX fx, P p) { return int(p.amount * p.amount * 480.0 * clamp(fx.aspect / 1.78, 0.5, 1.5) / max(1.0, sqrt(p.size))); }
        static Piece piece(FX fx, P p, int i) {
          Piece o; float t = fx.time * p.speed, f = float(i), n = float(max(count(fx, p), 1)), k = (f + 0.5) / n;
          o.h = hash31(f * 1.37 + float(p.seed) * 7.7 + 1.0); float3 e = hash31(f * 2.11 + float(p.seed) * 3.3 + 70.0); o.seen = 1.0;
          if (p.mode == 0) {
            // Nearer pieces are larger and faster. Each time one leaves at the bottom it comes back somewhere else.
            const float tall = 1.24;
            float way = e.x + t * mix(0.15, 0.34, k) * (0.8 + 0.4 * o.h.x) / tall, turn_ = floor(way), sway = t * (1.2 + 1.5 * e.y) + e.z * TAU;
            o.at = float2((hash12(float2(f, turn_ + 3.0)) - 0.5) * (fx.aspect + 0.15) + 0.030 * sin(sway) + 0.012 * sin(sway * 2.3),
                (way - turn_ - 0.5) * tall + 0.012 * cos(sway * 2.0));
            o.r = 0.0145 * mix(0.55, 1.55, k * k); o.soft = smoothstep(0.82, 1.0, k) * 0.30;
          } else {
            // Thrown hard, stopped by the air within a second, then sinking slowly.
            float age = p.again > 0.05 ? fmod(t, p.again * p.speed) : t, drag = 1.7 + 1.5 * e.x, gone = (1.0 - exp(-drag * age)) / drag,
                sink = 0.13 + 0.15 * e.y;
            float2 from, v;
            if (p.mode == 1) {
              float a = o.h.x * TAU; v = float2(cos(a), sin(a) * 0.92 - 0.55) * (0.35 + 2.3 * pow(o.h.y, 0.7)); from = fx.centered() - fx.centered(p.center);
            } else {
              float left = i % 2 == 0 ? -1.0 : 1.0, a = -(0.62 + 0.62 * o.h.x); v = float2(-left * cos(a), sin(a)) * (1.0 + 2.7 * o.h.y);
              from = float2(left * (0.5 * fx.aspect + 0.02), 0.52);
            }
            o.at = from + v * p.power * gone + float2(0.022 * sin(age * (2.0 + 2.0 * e.z) + e.x * TAU) * min(age, 1.0), sink * (age - gone));
            o.r = 0.0140 * mix(0.65, 1.35, k); o.soft = 0.0; o.seen = smoothstep(0.0, 0.04, age);
          }
          float slow = p.mode == 0 ? 1.0 : 0.8; o.r *= p.size; o.spin = e.z * TAU + t * (e.x - 0.5) * 2.6 * slow;
          o.tilt = e.y * TAU + t * (2.2 + 5.0 * o.h.z) * slow * (e.x > 0.5 ? 1.0 : -1.0);
          o.kind = p.shapes == 0 ? (o.h.z < 0.62 ? 1 : (o.h.z < 0.86 ? 2 : 3)) : p.shapes; int c = int(e.z * 3.999);
          o.color = c == 0 ? p.color1 : (c == 1 ? p.color2 : (c == 2 ? p.color3 : p.color4)); return o;
        }
        static float3 reach(FX fx, P p, int i) {
          Piece o = piece(fx, p, i); return float3(o.at, o.seen < 0.01 ? -1.0 : o.r * (o.kind == 3 ? 3.4 : (o.kind == 6 ? 2.2 : 1.3)) * (1.0 + o.soft));
        }
        """ + tiles + """
        static float4 paint(FX fx, P p, int i) {
          Piece o = piece(fx, p, i); float unit = 1.0 / (fx.size.y * o.r); float2 q = turn(fx.centered() - o.at, -o.spin) / o.r;
          float face = cos(o.tilt), wide = max(abs(face), 0.07), d, light; float3 ink = o.color.rgb;
          if (o.kind == 6) {
            // A bill, bent a little by the air: frame, portrait and figures only hinted at, as one sees them in flight.
            float bend = 0.22 * sin(o.tilt * 0.7 + o.h.x * TAU); q.y = (q.y - bend * (q.x * q.x - 1.2)) / wide; d = max(abs(q.x) - 1.90, (abs(q.y) - 0.82) * wide);
            float fine = max(unit / wide, 0.05), frame = max(abs(q.x) - 1.68, abs(q.y) - 0.60), oval = length(q / float2(0.44, 0.52)) - 1.0,
                corner = length(abs(q) - float2(1.42, 0.38)) - 0.13;
            float print = max(0.55 * smoothstep(fine, 0.0, abs(frame)), 0.62 * smoothstep(fine * 2.0, 0.0, oval)) ;
            print = max(print, 0.60 * smoothstep(fine, -fine, corner)); print = max(print, 0.16 * step(frame, 0.0) * (0.5 + 0.5 * sin(q.y * 34.0)) * step(unit, 0.09));
            ink = mix(min(ink * 1.12 + 0.05, 1.0), ink * float3(0.22, 0.34, 0.26), print); light = (face > 0.0 ? 0.74 : 0.62) + 0.30 * abs(face) - 0.20 * bend * q.x;
          } else if (o.kind == 3) {
            // A curled streamer: a ribbon along a wave that shows its two sides in turn.
            float x = q.x * 2.1 + fx.time * p.speed * 2.0 + o.h.x * 9.0, y = 0.55 * sin(x), side = cos(x);
            d = max((abs(q.y - y) / sqrt(1.0 + 1.33 * side * side) - 0.16 - 0.10 * abs(side)), abs(q.x) - 2.9); light = 0.70 + 0.42 * side;
          } else {
            // Tilting around its long side makes it look narrower. It shines when it faces the light and is darker from behind.
            q.y /= wide;
            d = o.kind == 2 ? (length(q) - 0.80) * wide : (o.kind == 4 ? (sdStar(q, 1.05, 5, 0.50) - 0.06) * wide
                : (o.kind == 5 ? sdHeart(q * 0.54 + float2(0.0, 0.02)) / 0.54 * wide : max(abs(q.x) - 0.98, (abs(q.y) - 0.62) * wide)));
            light = (face > 0.0 ? 0.62 : 0.50) + 0.42 * abs(face) + 0.55 * pow(abs(face), 24.0) * step(0.0, face);
          }
          float a = o.soft > 0.0 ? smoothstep(o.soft + unit, -o.soft - unit, d) * (1.0 - 0.35 * o.soft) : clamp(0.5 - d / unit, 0.0, 1.0);
          float3 c = ink * light + max(light - 1.0, 0.0) * 0.5; return premul(min(c, 1.0), a * o.color.a * o.seen);
        }
        float4 draw(FX fx, P p) {
          float4 o = float4(0.0);
          for (int s = 0; s < 2; s++) {
            float4 ids = listed(fx, s); for (int k = 0; k < 4 && ids[k] >= 0.0 && o.a < 0.995; k++) o = over(o, paint(fx, p, int(ids[k] + 0.5)));
          }
          return o;
        }
        """)

    static let petals = EffectDef(
        "petals", "Falling Petals", .generate, kind: .generator,
        about: "Blossom petals, rose petals or autumn leaves that sail down turning in the wind, for weddings, spring, autumn and romantic scenes.",
        tags: ["cherry blossom", "sakura", "rose", "autumn", "fall", "spring", "wedding", "flowers", "overlay", "falling leaves"],
        params: [
            .percent("amount", "Amount", 62, 0...100, "How many"),
            .choice("kind", "Kind", "blossom", [("blossom", "Blossom"), ("rose", "Rose Petals"), ("leaf", "Leaves")], "What falls from the sky"),
            .percent("size", "Size", 100, 30...300, "How large they are"),
            .number("speed", "Speed", 1, 0...5, .times, "How fast they fall", slider: 0...3),
            .percent("wind", "Wind", 35, -200...200, "Carries them sideways"),
            .percent("blur", "Near Blur", 60, 0...100, "How far out of focus the near ones are"),
            .color("color1", "Color 1", "#FFD3E2", "They come in mixtures of the two"),
            .color("color2", "Color 2", "#FF9DBF", "They come in mixtures of the two"),
            .seed(),
        ],
        presets: [
            EffectPreset("Rose Petals", ["kind": "rose", "color1": "#D3133A", "color2": "#8E0A26", "size": 125, "wind": 15]),
            EffectPreset("Autumn Leaves", ["kind": "leaf", "color1": "#E8912D", "color2": "#B23A1E", "size": 140, "wind": 60]),
            EffectPreset("White Wedding", ["color1": "#FFFFFF", "color2": "#F3E6DA", "amount": 40, "speed": 0.7]),
            EffectPreset("Blossom Storm", ["amount": 95, "wind": 170, "speed": 1.8, "size": 80]),
        ],
        passes: tiled("draw"),
        animated: true,
        shader: kit + """
        struct Piece { float2 at; float r, spin, tilt, roll, soft; float3 h; };
        static int count(FX fx, P p) { return int(p.amount * p.amount * 330.0 * clamp(fx.aspect / 1.78, 0.5, 1.5) / max(1.0, sqrt(p.size))); }
        static Piece piece(FX fx, P p, int i) {
          Piece o; float t = fx.time * p.speed + 11.0, f = float(i), k = (f + 0.5) / float(max(count(fx, p), 1));
          o.h = hash31(f * 1.71 + float(p.seed) * 5.9 + 2.0); float3 e = hash31(f * 2.33 + float(p.seed) * 2.9 + 90.0);
          float near = smoothstep(0.86, 1.0, k); o.r = p.size * (0.0195 * mix(0.6, 1.5, k * k) * (0.8 + 0.4 * e.x) + 0.030 * near);
          o.soft = near * p.blur * 0.55;
          // They sail to and fro like a pendulum and tilt into every turn. Once out of the frame they come back on another line.
          float tall = 1.2 + 4.0 * o.r, way = e.y + t * mix(0.075, 0.17, k) * (0.8 + 0.4 * o.h.x) * (1.0 + 0.8 * near) / tall, turn_ = floor(way),
              swing = t * (1.0 + 0.9 * e.z) + e.x * TAU, wide = fx.aspect + 0.2 + 4.0 * o.r;
          float x = hash12(float2(f, turn_ + 5.0)) + p.wind * t * mix(0.05, 0.11, k) / wide;
          o.at = float2((fract(x) - 0.5) * wide + 0.040 * sin(swing) * (0.6 + 0.8 * o.h.y), (way - turn_ - 0.5) * tall + 0.016 * cos(swing * 2.0));
          o.spin = o.h.z * TAU + 0.9 * sin(swing + 0.6) + t * (e.z - 0.5) * 0.9; o.tilt = 0.95 * cos(swing) + t * (o.h.y - 0.5) * 1.6 + e.x * 6.0;
          o.roll = 0.7 * sin(swing * 0.7 + e.y * 6.0); return o;
        }
        static float3 reach(FX fx, P p, int i) { Piece o = piece(fx, p, i); return float3(o.at, o.r * 1.15 * (1.0 + o.soft)); }
        """ + tiles + """
        static float4 paint(FX fx, P p, int i) {
          Piece o = piece(fx, p, i); float unit = 1.0 / (fx.size.y * o.r), face = cos(o.tilt), wide = face < 0.0 ? min(face, -0.12) : max(face, 0.12);
          float2 q = turn(fx.centered() - o.at, -o.spin) / o.r; q.x /= wide;
          float3 a = p.color1.rgb, b = p.color2.rgb, base = mixColor(a, b, o.h.x); float d, x = q.x, y = q.y, vein = 0.0;
          if (p.kind == 0) {
            // Narrow where it grew, broad and notched at the end.
            float half_ = 0.66 * sqrt(max(1.0 - y * y, 0.0)) * (1.0 - 0.42 * y); d = max(abs(x) - half_, -y - 0.96 + 0.30 * exp(-x * x * 60.0));
            d = max(d, abs(y) - 1.0); base = mix(base, b * float3(0.95, 0.72, 0.80), 0.75 * smoothstep(-0.1, 1.0, y));
            base = mix(base, float3(1.0), 0.25 * smoothstep(0.1, -0.9, y));
            vein = 0.035 * snoise(float3(x * 9.0 / (0.5 + half_), y * 0.8, o.h.y * 40.0)) * smoothstep(-0.9, 0.3, y);
          } else if (p.kind == 1) {
            float half_ = 0.86 * sqrt(max(1.0 - y * y, 0.0)) * (1.0 - 0.22 * y) * (1.0 + 0.05 * sin(y * 7.0 + o.h.y * 9.0));
            d = max(abs(x) - half_, -y - 0.92 + 0.10 * cos(x * 5.0 + o.h.z * 6.0)); d = max(d, abs(y) - 1.0); base *= mix(1.12, 0.55, smoothstep(-0.5, 1.0, y));
            vein = 0.04 * snoise(float3(x * 9.0, y * 0.9, o.h.y * 40.0));
          } else {
            // A pointed leaf with a stalk, side veins and a toothed rim.
            float l = clamp(y * 0.5 + 0.5, 0.0, 1.0), half_ = 0.56 * pow(l, 0.62) * pow(max(1.0 - l, 0.0), 0.42) * 1.9
                * (1.0 + 0.10 * abs(fract(y * 6.0) - 0.5)), rib = abs(fract(y * 4.2 - abs(x) * 2.4) - 0.5);
            d = min(max(abs(x) - half_, abs(y) - 0.94), max(abs(x) - 0.035, abs(y - 0.98) - 0.18));
            vein = -0.22 * smoothstep(0.05, 0.0, abs(x)) - 0.10 * smoothstep(0.10, 0.0, rib);
            base = mixColor(base, float3(0.95, 0.75, 0.25), 0.35 * smoothstep(0.5, -0.1, abs(x) / max(half_, 0.05)));
          }
          // Cupped like a real petal, so light slides over it; from behind it is thinner and lets light through.
          float3 n = normalize(float3(x * 0.75 + o.roll * 0.5, y * 0.35, 0.9)); float s = sin(o.tilt);
          n = float3(n.x * face + n.z * s, n.y, -n.x * s + n.z * face);
          float lit = dot(normalize(float3(turn(n.xy, o.spin), n.z)), normalize(float3(-0.45, -0.70, 0.60)));
          float light = face > 0.0 ? 0.74 + 0.36 * max(lit, 0.0) + 0.10 * lit : 0.80 + 0.22 * abs(lit); float3 c = base * (light + vein);
          if (p.kind == 1) c += 0.16 * pow(max(lit, 0.0), 8.0);
          float soft = o.soft, px = unit / max(abs(wide), 0.3), k = soft > 0.01 ? smoothstep(soft + px, -soft - px, d) * (1.0 - 0.35 * soft)
              : clamp(0.5 - d / px, 0.0, 1.0);
          return premul(clamp(c, 0.0, 1.0), k * mix(p.color1.a, p.color2.a, o.h.x) * 0.98);
        }
        float4 draw(FX fx, P p) {
          float4 o = float4(0.0);
          for (int s = 0; s < 2; s++) {
            float4 ids = listed(fx, s); for (int k = 0; k < 4 && ids[k] >= 0.0 && o.a < 0.995; k++) o = over(o, paint(fx, p, int(ids[k] + 0.5)));
          }
          return o;
        }
        """)

    static let hearts = EffectDef(
        "hearts", "Floating Hearts", .generate, kind: .generator,
        about: "Hearts, stars or bubbles that pop up at the bottom and float away to the top, over the whole frame or as a stream of reactions in a corner.",
        tags: ["love", "valentine", "likes", "reactions", "live", "bubbles", "cute", "romantic", "overlay"],
        params: [
            .percent("amount", "Amount", 45, 0...100, "How many"),
            .choice("kind", "Kind", "heart", [("heart", "Hearts"), ("star", "Stars"), ("bubble", "Bubbles")], "What floats up"),
            .percent("size", "Size", 100, 25...400, "How large they are"),
            .number("speed", "Speed", 1, 0...5, .times, "How fast they rise", slider: 0...3),
            .percent("from", "From", 50, 0...100, "Where they rise: 0 is the left edge, 100 the right. Counts once Spread is below 100"),
            .percent("spread", "Spread", 100, 0...100, "How much of the width they fill"),
            .percent("gloss", "Gloss", 60, 0...100, "0 is flat, higher values shine like candy"),
            .seed(),
            .color("color1", "Color 1", "#FF4D7E", "One of the three colors they come in").in("Colors"),
            .color("color2", "Color 2", "#FF9AC1", "One of the three colors they come in").in("Colors"),
            .color("color3", "Color 3", "#C94DFF", "One of the three colors they come in").in("Colors"),
        ],
        presets: [
            EffectPreset("Live Reactions", ["from": 88, "spread": 14, "amount": 60, "size": 85, "speed": 1.8, "gloss": 0]),
            EffectPreset("Gold Stars", ["kind": "star", "color1": "#FFD34D", "color2": "#FFF0B3", "color3": "#FFAE2B"]),
            EffectPreset("Soap Bubbles", ["kind": "bubble", "color1": "#BFEFFF", "color2": "#E2C9FF", "color3": "#FFFFFF", "size": 160, "speed": 0.7, "gloss": 100]),
            EffectPreset("Paper Hearts", ["gloss": 0, "color1": "#FFFFFF", "color2": "#FFC9D9", "color3": "#FF6F91", "amount": 65]),
        ],
        passes: tiled("draw"),
        animated: true,
        shader: kit + """
        struct Piece { float2 at; float r, spin, seen; float3 h; };
        static int count(FX fx, P p) {
          return int(p.amount * p.amount * 210.0 * mix(0.35, 1.0, p.spread) * clamp(fx.aspect / 1.78, 0.5, 1.5) / max(1.0, sqrt(p.size)));
        }
        static Piece piece(FX fx, P p, int i) {
          Piece o; float t = fx.time * p.speed + 9.0, f = float(i), k = (f + 0.5) / float(max(count(fx, p), 1));
          o.h = hash31(f * 1.93 + float(p.seed) * 6.1 + 3.0); float3 e = hash31(f * 2.71 + float(p.seed) * 3.7 + 40.0);
          float way = e.x + t * mix(0.11, 0.22, o.h.x) * mix(0.8, 1.25, k), turn_ = floor(way), a = way - turn_, r = hash12(float2(f, turn_ + 2.0)),
              swing = t * (0.9 + e.y) + e.z * TAU;
          float x = 0.5 + (p.from - 0.5) * (1.0 - p.spread) + (r - 0.5) * p.spread; x = mix(p.from, x, max(p.spread, 0.02));
          o.r = p.size * mix(0.016, 0.042, pow(o.h.y, 1.6)) * mix(0.8, 1.2, k);
          // A quick pop at the start, a slow sway on the way, and a fade near the top.
          float pop = min(a / 0.05, 1.0); pop = pop * (1.0 + 1.1 * (1.0 - pop) * pop);
          o.at = float2((x - 0.5) * (fx.aspect + 0.05) + (0.020 + 0.05 * a) * sin(swing) * mix(1.5, 1.0, p.spread), 0.5 + o.r * 0.6 - a * (1.06 + o.r));
          o.r *= pop;
          o.spin = 0.30 * sin(swing * 0.8 + 1.0) + (p.kind == 1 ? t * (e.y - 0.5) * 1.4 : (o.h.z - 0.5) * 0.5);
          o.seen = smoothstep(1.0, 0.72, a) * mix(0.75, 1.0, k); return o;
        }
        static float3 reach(FX fx, P p, int i) { Piece o = piece(fx, p, i); return float3(o.at, o.seen < 0.01 ? -1.0 : o.r * 1.15); }
        """ + tiles + """
        static float4 paint(FX fx, P p, int i) {
          Piece o = piece(fx, p, i); float unit = 1.0 / (fx.size.y * o.r); float2 q = turn(fx.centered() - o.at, -o.spin) / o.r; float pick = o.h.z * 3.0;
          float4 color = pick < 1.0 ? p.color1 : (pick < 2.0 ? p.color2 : p.color3);
          if (p.kind == 2) {
            // Soap: almost nothing in the middle, colors running along the rim, two small windows.
            float r = length(q), rim = pow(clamp(r, 0.0, 1.0), 7.0), body = clamp((1.0 - r) / unit + 0.5, 0.0, 1.0);
            float3 film = mix(color.rgb, rainbow(r * 1.6 + atan2(q.y, q.x) / TAU + o.h.x + fx.time * 0.1), 0.35 * p.gloss);
            float2 w = q - float2(-0.42, -0.45);
            float shine = smoothstep(1.0, 0.4, length(turn(w, 0.8) / float2(0.24, 0.12)))
                + 0.6 * smoothstep(1.0, 0.3, length(turn(q - float2(0.42, 0.48), 0.8) / float2(0.20, 0.07)));
            float a = 0.10 + 0.70 * rim + shine * 0.85 * p.gloss;
            return premul(mix(film, float3(1.0), clamp(shine * p.gloss, 0.0, 1.0)), clamp(a, 0.0, 1.0) * body * color.a * o.seen);
          }
          float d = p.kind == 0 ? sdHeart(q * 0.54 + float2(0.0, 0.02)) / 0.54 : sdStar(q, 0.92, 5, 0.52) - 0.07; float3 c = color.rgb;
          // Candy: lighter on top, darker at the lower rim, with a soft window.
          float up = clamp(0.5 - q.y * 0.55, 0.0, 1.0), rim = smoothstep(-0.32, 0.0, d); c = mix(c, c * mix(0.72, 1.08, up), p.gloss);
          c = mix(c, c * 0.80, rim * p.gloss * (1.0 - up)); float2 w = q - (p.kind == 0 ? float2(-0.44, -0.40) : float2(-0.18, -0.36));
          c = mix(c, float3(1.0), p.gloss * (0.85 * smoothstep(1.0, 0.35, length(turn(w, 0.7) / float2(0.22, 0.12))) + 0.22 * smoothstep(0.25, -0.75, q.y)
              * smoothstep(-0.10, -0.22, d)));
          return premul(c, clamp(0.5 - d / unit, 0.0, 1.0) * color.a * o.seen);
        }
        float4 draw(FX fx, P p) {
          float4 o = float4(0.0);
          for (int s = 0; s < 2; s++) {
            float4 ids = listed(fx, s); for (int k = 0; k < 4 && ids[k] >= 0.0 && o.a < 0.995; k++) o = over(o, paint(fx, p, int(ids[k] + 0.5)));
          }
          return o;
        }
        """)

    static let sparks = EffectDef(
        "sparks", "Sparks", .generate, kind: .generator,
        about: "Glowing embers that whirl upward from a fire below the frame, or a fountain of sparks, for campfires, battles and epic titles.",
        tags: ["embers", "fire", "glow", "particles", "campfire", "forge", "magic", "epic", "overlay", "battle"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "How many sparks"),
            .choice("mode", "From", "bottom", [("bottom", "The Bottom Edge"), ("fountain", "A Point")], "Embers from below, or a fountain"),
            .spot("source", "Source", 50, 85, "Where the fountain is").when("mode", "fountain"),
            .percent("size", "Size", 100, 30...400, "How large the sparks are"),
            .number("speed", "Speed", 1, 0...5, .times, "How fast they fly", slider: 0...3),
            .percent("trails", "Trails", 90, 0...300, "How long a line each spark draws"),
            .percent("swirl", "Swirl", 60, 0...150, "How much the hot air throws them about"),
            .percent("glow", "Glow", 100, 0...250, "Light around the sparks; 0 is flat"),
            .seed(),
            .color("hot", "Hot", "#FFE08A", "When they start").in("Colors"),
            .color("cool", "Cooling", "#FF4A12", "Before they go out").in("Colors"),
        ],
        presets: [
            EffectPreset("Campfire", ["amount": 35, "speed": 0.7, "trails": 30, "size": 80]),
            EffectPreset("Fire Storm", ["amount": 100, "speed": 1.8, "trails": 130, "swirl": 110, "glow": 140]),
            EffectPreset("Spark Fountain", ["mode": "fountain", "amount": 90, "trails": 170, "hot": "#FFF6D8", "cool": "#FFA02E", "speed": 1.3]),
            EffectPreset("Blue Magic", ["hot": "#E8F7FF", "cool": "#3C7BFF", "speed": 0.45, "trails": 20, "swirl": 120, "size": 120]),
        ],
        passes: [.run("tilesA", scale: 1.0 / 16), .run("tilesB", scale: 1.0 / 16), .run("draw"),
                 .blur(scale: 0.5) { _ in 9 }, .blur(scale: 0.25, input: 2) { _ in 46 }, .run("shine")],
        animated: true,
        shader: kit + """
        static int count(FX fx, P p) { return int(p.amount * p.amount * 420.0 * (p.mode == 1 ? 1.0 : clamp(fx.aspect / 1.78, 0.5, 1.5))); }
        // Where spark i is when it is `a` old (0..1), in frame heights from the center.
        static float2 path(FX fx, P p, float a, float life, float3 h, float3 e) {
          if (p.mode == 1) {
            float dir = -PI * 0.5 + (h.x - 0.5) * 1.5, v = 0.55 + 0.95 * h.y, s = a * life, gone = (1.0 - exp(-1.1 * s)) / 1.1;
            return (p.source - 0.5) * float2(fx.aspect, 1.0) + float2(cos(dir), sin(dir)) * v * gone + float2(0.0, 0.42 * s * s)
                + p.swirl * 0.03 * a * float2(sin(s * 7.0 + e.x * TAU), cos(s * 6.0 + e.y * TAU));
          }
          float rise = a * (0.45 + 0.85 * h.y), s = a * life; float2 o = float2((h.x - 0.5) * (fx.aspect + 0.1), 0.53 - rise);
          o.x += p.swirl * (0.075 * sin(rise * 5.0 + s * 0.8 + e.x * TAU) * a + 0.030 * sin(rise * 13.0 - s * 1.7 + e.y * TAU) * sqrt(a)
              + 0.07 * a * sin(o.x * 4.0 + 2.0 * sin(o.y * 3.1 + fx.time * 0.5) + fx.time * 0.4));
          o.y += p.swirl * 0.020 * sin(rise * 17.0 + e.z * TAU) * a; return o;
        }
        struct Spark { float2 a, b; float r, heat, light; };
        static Spark spark(FX fx, P p, int i) {
          float f = float(i), t = fx.time * p.speed + 7.0;
          float3 h = hash31(f * 1.31 + float(p.seed) * 8.3 + 4.0), e = hash31(f * 2.93 + float(p.seed) * 1.9 + 60.0);
          float life = p.mode == 1 ? 0.7 + 1.0 * e.z : 1.6 + 2.6 * e.z, way = t / life + e.x, n = floor(way), a = way - n;
          h = fract(h + hash31(n * 0.77 + f)); Spark o; float back = p.trails * 0.045 / life; o.a = path(fx, p, a, life, h, e);
          o.b = path(fx, p, max(a - back, 0.0), life, h, e); o.r = 0.0019 * p.size * (0.5 + 1.9 * h.z * h.z * h.z); o.heat = pow(1.0 - a, 1.4);
          // They flicker as they burn, and go out one by one.
          float flick = 0.65 + 0.35 * sin(t * (9.0 + 14.0 * e.y) + e.x * 40.0);
          o.light = smoothstep(0.0, 0.05, a) * smoothstep(1.0, 0.55, a) * flick * (0.45 + 1.1 * h.z); return o;
        }
        static float3 reach(FX fx, P p, int i) {
          Spark s = spark(fx, p, i); return float3((s.a + s.b) * 0.5, length(s.a - s.b) * 0.5 + max(s.r, 1.0 / fx.size.y) * 2.4);
        }
        """ + tiles + """
        // The many that are too small or too far to draw a line: fine specks behind, and a few right in front of the lens, out of focus.
        static float3 specks(FX fx, P p, float2 q, float3 hot, float3 cool, float unit) {
          float t = fx.time * p.speed, up = 0.5 - q.y, air = snoise(float3(q * 1.3, t * 0.22)); float3 sum = 0.0;
          for (int i = 0; i < 4; i++) {
            bool near = i == 3; float k = float(i), cell = (near ? 0.36 : 0.075 - 0.014 * k) * max(1.0, sqrt(p.size));
            float2 g = q + float2(0.0, t * (near ? 0.34 : 0.17 - 0.035 * k));
            g.x += p.swirl * (0.11 * air * up + (near ? 0.0 : 0.016 * sin(q.y * 15.0 + q.x * (4.0 - 3.0 * k) + t * (1.1 + 0.4 * k) + k * 2.0)));
            g = g / cell + k * 7.7 + float(p.seed) * 3.1;
            float2 id = floor(g); float3 h = hash33(float3(id, k + 3.0)), e = hash33(float3(id, k + 30.0));
            if (h.z > p.amount * (near ? 0.50 : 0.85)) continue;
            // Each goes out at a height of its own.
            float end = 0.15 + e.x * sqrt(e.x), age = up / end, r = p.size * (near ? 0.007 + 0.007 * e.y : 0.0005 + 0.0010 * e.y * e.y),
                wide = max(min(r, cell * 0.2), unit * 0.75), l = length((g - id - 0.5 - (h.xy - 0.5) * 0.5) * cell) / wide;
            float body = near ? smoothstep(1.2, 0.7, l) * 0.16 : exp(-l * l * 1.3) * 1.5, heat = clamp(near ? 0.4 : 1.1 - age * 1.2, 0.0, 1.0);
            sum += mix(cool, hot, heat) * body * min(r / wide, 1.0) * smoothstep(1.0, 0.7, age) * (0.6 + 0.4 * sin(t * (6.0 + 9.0 * e.z) + e.y * 40.0));
          }
          return sum;
        }
        float4 draw(FX fx, P p) {
          float3 sum = 0.0, hot = toLinear(p.hot.rgb), cool = toLinear(p.cool.rgb); float2 q = fx.centered(); float unit = 1.0 / fx.size.y;
          if (p.mode == 0) sum = specks(fx, p, q, hot, cool, unit);
          for (int l = 0; l < 2; l++) { float4 ids = listed(fx, l); for (int k = 0; k < 4 && ids[k] >= 0.0; k++) {
            Spark s = spark(fx, p, int(ids[k] + 0.5)); float2 d = s.b - s.a;
            float along = clamp(dot(q - s.a, d) / max(dot(d, d), 1e-9), 0.0, 1.0), wide = max(s.r * mix(1.0, 0.60, along), unit * 0.75),
                away = length(q - s.a - d * along) / wide;
            sum += mix(cool, hot, clamp(s.heat * 1.25 - 0.25 * along, 0.0, 1.0)) * exp(-away * away * 1.3) * s.light * mix(1.0, 0.20, along)
                * min(s.r / wide, 1.0) * (1.6 + 2.6 * s.heat);
          } }
          return float4(sum, 1.0);
        }
        float4 shine(FX fx, P p) {
          // The glow around a spark is redder than the spark itself.
          float3 cool = toLinear(p.cool.rgb), tint = mix(float3(1.0), cool / max(max3(cool.r, cool.g, cool.b), 1e-3), 0.50);
          float3 c = fx.pass(2, fx.uv).rgb * 1.7 + (fx.pass(3, fx.uv).rgb * 1.7 + fx.pass(4, fx.uv).rgb * 2.6) * tint * p.glow;
          return lightOver(toGamma(1.0 - exp(-c)));
        }
        """)

    static let bokehLights = EffectDef(
        "bokehLights", "Bokeh Lights", .generate, kind: .generator,
        about: "Large soft discs of light that drift and shimmer like city lights out of focus, romantic and festive over footage or behind titles.",
        tags: ["blur", "lights", "city", "night", "christmas", "party", "glow", "romantic", "overlay", "defocus", "orbs"],
        params: [
            .percent("amount", "Amount", 55, 0...100, "How many lights"),
            .percent("size", "Size", 100, 25...300, "How large the discs are"),
            .percent("bright", "Brightness", 100, 0...250, "How bright the lights are"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast they drift", slider: 0...4),
            .percent("soft", "Softness", 30, 0...100, "Blurs the edges of the discs"),
            .percent("rim", "Bright Rim", 45, 0...100, "Real lenses leave a brighter ring"),
            .percent("twinkle", "Shimmer", 50, 0...100, "Lights swell and fade"),
            .choice("shape", "Shape", "circle", [("circle", "Circle"), ("hexagon", "Hexagon"), ("heart", "Heart"), ("star", "Star")], "What every light looks like"),
            .seed(),
            .color("color1", "Color 1", "#FFB04A", "One of the three colors the lights come in").in("Colors"),
            .color("color2", "Color 2", "#FF4F8B", "One of the three colors the lights come in").in("Colors"),
            .color("color3", "Color 3", "#4FB8FF", "One of the three colors the lights come in").in("Colors"),
        ],
        presets: [
            EffectPreset("Champagne", ["color1": "#FFD58A", "color2": "#FFF0D0", "color3": "#E8A94F", "soft": 45, "amount": 70]),
            EffectPreset("Festive", ["color1": "#FF3B30", "color2": "#34E06B", "color3": "#FFC93C", "size": 80, "amount": 75, "twinkle": 90]),
            EffectPreset("Night Drive", ["shape": "hexagon", "color1": "#FF7A2E", "color2": "#FF2D55", "color3": "#38D1FF", "soft": 10, "rim": 70,
                "size": 130, "amount": 45]),
            EffectPreset("Sweet Hearts", ["shape": "heart", "color1": "#FF5C8A", "color2": "#FFB3CF", "color3": "#FF7A5C", "soft": 20, "size": 120]),
        ],
        animated: true,
        shader: kit + """
        // Distance to the rim in units of the radius, 0 in the middle and 1 at the edge.
        static float disc(float2 d, int shape) {
          if (shape == 0) return length(d);
          if (shape == 1) { d = abs(turn(d, 0.26)); return max(d.x * 0.866 + d.y * 0.5, d.y) * 1.08; }
          if (shape == 2) return 1.0 + sdHeart(d * 0.52 + float2(0.0, 0.03)) / 0.36;
          return 1.0 + (sdStar(d, 0.95, 5, 0.66) - 0.05) / 0.62;
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(); float t = fx.time * p.speed, unit = 1.0 / fx.size.y, seed = float(p.seed) * 6.3;
          float3 sum = 0.0, a = toLinear(p.color1.rgb), b = toLinear(p.color2.rgb), c = toLinear(p.color3.rgb); const int N = 5;
          for (int i = 0; i < N; i++) {
            float k = float(i) / float(N - 1), cell = mix(0.16, 0.50, k) * p.size;
            float2 g = turn(q, float(i) * 0.9) + t * 0.010 * (0.6 + k) * float2(sin(float(i) * 2.4 + 0.5), cos(float(i) * 2.4 + 0.5));
            g = g / cell + float(i) * 9.1 + seed; float2 id = floor(g);
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
              float2 n = id + float2(x, y); float3 h = hash33(float3(n, float(i) + seed)), e = hash33(float3(n, float(i) + seed + 30.0));
              if (h.z > p.amount * p.amount * 0.9 + p.amount * 0.1) continue;
              float r = mix(0.22, 0.44, e.x) * cell, blur = max((0.04 + 0.75 * p.soft) * (0.5 + 0.8 * e.y), 1.2 * unit / r);
              float2 at = n + 0.5 + (h.xy - 0.5) * 0.8 + 0.06 * float2(sin(t * (0.3 + 0.3 * e.z) + h.x * TAU), cos(t * (0.25 + 0.3 * e.x) + h.y * TAU)),
                  d = turn((g - at) * cell / r, -float(i) * 0.9);
              if (dot(d, d) > 4.0) continue;
              float l = disc(d, p.shape), body = smoothstep(1.0 + blur, 1.0 - blur, l),
                  ring = exp(-pow((l - 0.93 + blur * 0.4) / (0.07 + blur * 0.6), 2.0)) * smoothstep(1.0 + blur, 1.0 - blur * 0.3, l),
                  shimmer = mix(1.0, 0.15 + 1.35 * pow(0.5 + 0.5 * sin(t * (0.5 + 1.1 * e.y) + e.z * TAU), 1.6), p.twinkle);
              float pick = fract(e.x * 7.7 + e.y * 3.1) * 3.0; float3 color = pick < 1.0 ? a : (pick < 2.0 ? b : c);
              sum += color * (body * (0.55 + 0.25 * l * l) * (1.0 - 0.35 * p.rim) + ring * p.rim * 0.9) * shimmer * (0.10 + 0.42 * e.z * e.z)
                  * mix(1.0, 0.65, k);
            }
          }
          return lightOver(toGamma(1.0 - exp(-sum * p.bright * 1.5)));
        }
        """)

    static let fire = EffectDef(
        "fire", "Fire", .generate, kind: .generator,
        about: "Real-looking flames that blaze up from the bottom edge, for intense titles, drops, dares and disaster scenes.",
        tags: ["flames", "burning", "hot", "hell", "inferno", "blaze", "torch", "overlay", "danger", "heat", "campfire", "bonfire"],
        params: [
            .percent("height", "Height", 60, 5...200, "How far up the flames reach"),
            .percent("bright", "Brightness", 100, 0...250, "How bright the flames are"),
            .percent("size", "Flame Size", 100, 30...300, "Small and busy, or large and slow"),
            .number("speed", "Speed", 1, 0...4, .times, "Low values look like slow motion", slider: 0...2),
            .percent("turbulence", "Turbulence", 60, 0...150, "How wildly the flames twist"),
            .percent("glow", "Glow", 80, 0...200, "Light on everything around"),
            .color("core", "Core", "#FFF1B0", "The hottest part"),
            .color("flame", "Flame", "#FF8A1F", "The hot body of the flames"),
            .color("edge", "Edge", "#C81E05", "Where they cool down, at the rims and tips"),
            .seed(),
        ],
        presets: [
            EffectPreset("Inferno", ["height": 120, "bright": 140, "size": 140, "turbulence": 100, "glow": 130]),
            EffectPreset("Low Flames", ["height": 28, "size": 60, "bright": 90]),
            EffectPreset("Gas Flame", ["core": "#E6F6FF", "flame": "#3E9BFF", "edge": "#1B2BD6", "height": 45, "turbulence": 25, "speed": 1.4]),
            EffectPreset("Witch Fire", ["core": "#F4FFC9", "flame": "#4DE34A", "edge": "#0B7A4C", "turbulence": 90, "speed": 0.8]),
        ],
        passes: [.run("burn", scale: 0.5), .blur(scale: 0.25) { _ in 30 }, .blur(scale: 0.125, input: 0) { _ in 170 }, .run("show")],
        animated: true, poster: 2,
        shader: kit + """
        // One sheet of flames: noise pulled long and driven upward, the finer the faster, bent sideways more and more with height.
        static float sheet(float2 q, float t, float rise, float high, float wild) {
          float up = max(q.y, 0.0), loose = smoothstep(0.0, 0.7, up);
          q.x += wild * (0.30 * loose * snoise(float3(q.x * 0.8, q.y * 0.75 - rise * 0.75, t * 0.25))
              + 0.085 * snoise(float3(q.x * 2.3, q.y * 1.5 - rise * 1.1, t * 0.5)) + 0.032 * snoise(float3(q.x * 6.0, q.y * 3.4 - rise * 1.6, t * 0.8)));
          float a = snoise(float3(q.x * 1.9, q.y * 0.62 - rise * 0.85, t * 0.25)), b = snoise(float3(q.x * 4.4, q.y * 1.45 - rise * 1.25, t * 0.4)),
              c = snoise(float3(q.x * 10.0, q.y * 3.1 - rise * 1.7, t * 0.7)), d = snoise(float3(q.x * 23.0, q.y * 6.4 - rise * 2.2, t));
          // Tongues of different length; thin bright threads run through them.
          float tall = high * (0.86 + 0.44 * snoise(float3(q.x * 0.75, 3.0, t * 0.45)) + 0.10 * a), threads = 1.0 - abs(b + 0.5 * c);
          up /= max(tall, 0.02);
          // The widest noise counts less toward the tips: flames that tear off are small, not whole sheets.
          float n = 0.52 + 0.34 * a * mix(1.0, 0.45, smoothstep(0.35, 1.0, up)) + 0.22 * b + 0.13 * c + 0.07 * d; return n + 0.16 * threads * threads - up * 0.82 - 1.7 * max(up - 0.85, 0.0) - 0.10 * smoothstep(0.12, 0.0, max(q.y, 0.0));
        }
        float4 burn(FX fx, P p) {
          float t = fx.time * p.speed, s = 0.62 * p.size, high = p.height / s, rise = t * 1.7 / sqrt(p.size);
          float2 q = float2(fx.centered().x, 1.0 - fx.uv.y) / s + float2(float(p.seed) * 7.3, 0.0);
          float front = sheet(q, t, rise, high, p.turbulence), back = sheet(q * float2(0.8, 0.86) + float2(31.0, 0.05), t * 0.9 + 9.0, rise * 0.8, high * 1.05,
              p.turbulence) - 0.10;
          return float4(max(front, 0.0), max(back, 0.0), 0.0, 1.0);
        }
        static float3 color(float h, P p) {
          return toLinear(p.edge.rgb) * smoothstep(0.0, 0.30, h) * 0.55 + toLinear(p.flame.rgb) * pow(smoothstep(0.06, 0.72, h), 1.7) * 1.9
              + toLinear(p.core.rgb) * pow(smoothstep(0.38, 1.0, h), 1.8) * 2.8;
        }
        float4 show(FX fx, P p) {
          float2 h = fx.pass(0, fx.uv).rg; float near = fx.pass(1, fx.uv).r, far = fx.pass(2, fx.uv).r;
          float3 c = color(h.x, p) + color(h.y * 0.66, p) * 0.8 * exp(-h.x * 5.0), warm = mix(toLinear(p.flame.rgb), toLinear(p.edge.rgb), 0.45);
          c += warm * (near * 0.30 + far * 0.50) * p.glow; return lightOver(toGamma(1.0 - exp(-c * p.bright * 1.15)));
        }
        """)
}
