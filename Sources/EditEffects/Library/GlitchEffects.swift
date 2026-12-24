import EditCore

enum GlitchEffects {
    static let all: [EffectDef] = [
        digitalGlitch, rgbSplit, datamosh, pixelSort, badCompression, signalLoss, bitCrush, corruptFile, hologram, sliceShift, scanJitter, interference, terminalFeed,
    ]

    /// What most of these effects share.
    static let tools = """
    // Another number for each copy of an effect and each variation, small enough for exact hashes.
    static float salt(FX fx, int seed) { return fract(fx.seed * 0.1371) * 89.0 + float(seed) * 3.71; }
    // The picture somewhere else: titles have clear room around them, pictures that fill the frame are mirrored at their edges.
    static float4 pick(FX fx, float2 uv) { return fx.src(uv, fx.margin ? 0 : 2); }
    // Lines of uneven height: which one holds y (in lines), and how far into it.
    static float2 uneven(float y, float vary, float s) {
      float i = floor(y), a = i + (hash12(float2(i, s)) - 0.5) * vary, b = i + 1.0 + (hash12(float2(i + 1.0, s)) - 0.5) * vary;
      if (y < a) { b = a; i -= 1.0; a = i + (hash12(float2(i, s)) - 0.5) * vary; }
      else if (y >= b) { a = b; i += 1.0; b = i + 1.0 + (hash12(float2(i + 1.0, s)) - 0.5) * vary; }
      return float2(i, (y - a) / max(b - a, 1e-3));
    }

    """

    static let rgbSplit = EffectDef(
        "rgbSplit", "RGB Split", .glitch,
        about: "Pulls the red, green and blue parts of the picture apart, so edges get colored fringes. Use it for hits, tension and a cheap-lens or 3D-glasses look.",
        tags: ["chromatic aberration", "color fringe", "3d glasses", "anaglyph", "channel shift", "lens", "aberration", "chroma shift", "rgb shift", "color split", "separation"],
        params: [
            .px("amount", "Amount", 20, 0...400, "How far the colors are pulled apart", slider: 0...100),
            .choice("mode", "Direction", "straight", [("straight", "Straight"), ("center", "From the Center")], "All one way, or growing outward like a cheap lens"),
            .angle("angle", "Angle", 0, "0 pulls sideways, 90 up and down").when("mode", "straight"),
            .spot("center", "Center", 50, 50, "Stays sharp; the colors spread away from it").when("mode", "center"),
            .choice("colors", "Colors", "redBlue", [("redBlue", "Red & Blue"), ("redCyan", "Red & Cyan"), ("greenMagenta", "Green & Magenta")], "Which colors part"),
            .percent("smear", "Smear", 0, 0...100, "Turns the hard copies into soft color streaks"),
            .percent("clean", "Clean Middle", 0, 0...100, "Keeps the middle sharp and splits only toward the edges"),
            .percent("jumps", "Jumps", 40, 0...100, "How often the split leaps to another strength and angle; 0 stands still"),
            .number("speed", "Jump Speed", 10, 1...60, .times, "Chances to jump per second", slider: 2...30).when("jumps", over: 0),
        ],
        presets: [
            EffectPreset("Subtle Lens", ["amount": 9, "mode": "center", "smear": 60, "jumps": 0]),
            EffectPreset("3D Glasses", ["amount": 18, "colors": "redCyan", "jumps": 0]),
            EffectPreset("Color Streaks", ["amount": 60, "smear": 100, "mode": "center", "jumps": 25]),
            EffectPreset("Nervous", ["amount": 26, "jumps": 90, "speed": 16, "colors": "greenMagenta"]),
        ],
        animated: true,
        margin: { $0["amount"] * (1.6 + $0["jumps"] * 0.02) },
        shader: tools + """
        float4 effect(FX fx, P p) {
          float k = floor(fx.time * p.speed), jump = step(hash12(float2(k, 3.1)), p.jumps);
          float2 r = hash22(float2(k, 7.7)), q = fx.centered(p.mode == 1 ? p.center : float2(0.5));
          float2 d;
          if (p.mode == 0) { float a = p.angle + jump * (r.y - 0.5) * 1.6; d = float2(cos(a), sin(a)); }
          else d = q * 2.0;
          d *= p.amount * mix(1.0, 0.25 + 2.0 * r.x, jump) * mix(1.0, smoothstep(0.05, 0.95, length(q) * 1.6), p.clean) / fx.size;
          float3 at = p.colors == 0 ? float3(-1.0, 0.0, 1.0) : (p.colors == 1 ? float3(-1.0, 1.0, 1.0) : float3(1.0, -1.0, 1.0)) * 0.7;
          // Smeared: each color is an average along its own part of the way.
          int n = p.smear > 0.0 ? 9 : 1; float3 c = 0.0, a = 0.0;
          for (int i = 0; i < n; i++) {
            float o = n == 1 ? 0.0 : ((float(i) + 0.5) / float(n) - 0.5) * p.smear * 1.2;
            float4 x = pick(fx, fx.uv + d * (at.r + o)), y = pick(fx, fx.uv + d * (at.g + o)), z = pick(fx, fx.uv + d * (at.b + o));
            c += float3(x.r, y.g, z.b); a += float3(x.a, y.a, z.a);
          }
          return float4(c, max3(a.x, a.y, a.z)) / float(n);
        }
        """)

    static let digitalGlitch = EffectDef(
        "digitalGlitch", "Digital Glitch", .glitch,
        about: "Bursts of broken data: blocks and bars jump aside, colors come apart, pieces freeze into streaks. Works on titles as well as pictures.",
        tags: ["glitch", "error", "corrupted", "broken", "cyberpunk", "hack", "distortion", "datamosh", "hacked", "virus", "text glitch", "video glitch", "malfunction", "glitch effect"],
        params: [
            .percent("amount", "Amount", 80, 0...100, "How much breaks in a burst, and how far it jumps"),
            .percent("often", "How Often", 60, 0...100, "How much of the time it glitches; 100 never stops"),
            .px("size", "Block Size", 72, 4...400, "Height of a typical block", slider: 12...160),
            .percent("colors", "Color Shift", 75, 0...100, "Color fringes and pieces in wrong colors"),
            .percent("damage", "Damage", 35, 0...100, "Pieces that turn into streaks, big pixels and noise"),
            .number("speed", "Speed", 12, 1...60, .times, "New patterns per second", slider: 2...30),
            .seed(),
        ],
        presets: [
            EffectPreset("Small Twitches", ["amount": 30, "often": 35, "size": 24, "damage": 10, "seed": 12]),
            EffectPreset("System Failure", ["amount": 95, "often": 90, "size": 70, "damage": 75, "colors": 90]),
            EffectPreset("Thin Lines", ["amount": 70, "often": 70, "size": 10, "damage": 20, "speed": 18]),
            EffectPreset("Big Blocks", ["amount": 75, "often": 65, "size": 150, "damage": 30, "speed": 7]),
        ],
        animated: true,
        margin: { ($0["size"] * 0.045 + 0.8) * $0["amount"] + 20 }, poster: 1.13,
        shader: tools + """
        float4 effect(FX fx, P p) {
          float s = salt(fx, p.seed), k = floor(fx.time * p.speed), size = max(p.size, 2.0);
          // Bursts: stretches of a third of a second that glitch or don't. Within one, every step has its own strength.
          float w = floor(fx.time * 3.0 + hash11(s) * 0.9), on = step(hash12(float2(w, s + 1.7)), p.often);
          float amount = p.amount * on * (0.5 + 0.5 * hash12(float2(k, s + 5.3)));
          if (amount <= 0.0) return fx.src();
          float2 pos = fx.pos, at = pos; float hit = 0.0;
          // Bars: a few wide ones, and thin ones that tear at their edges.
          for (int i = 0; i < 3; i++) {
            float h = max(1.0, size * (i == 0 ? 3.0 : (i == 1 ? 0.9 : 0.14)));
            float2 b = uneven(pos.y / h + 9.0 * hash12(float2(k, s + float(i))) + 50.0, 0.9, s + k + float(i) * 11.0);
            float3 r = hash33(float3(b.x, k + float(i) * 31.0, s));
            if (r.x < amount * (i == 2 ? 0.16 : 0.34)) { at.x += (r.y - 0.5) * (size * 3.0 + 70.0 * fx.px) * amount * (r.z < 0.3 ? 2.6 : 1.2); hit = max(hit, 0.3 + 0.7 * r.z); }
          }
          // Damage comes in patches of whole blocks, in three sizes, that take their picture from somewhere near.
          float2 cell = size * float2(4.0, 2.0), shift = hash22(float2(k, s)) * cell * 4.0, id = 0.0; float of = 0.0; // which of the three
          for (; of < 3.0; of += 1.0) { id = floor((pos + shift) / cell); if (of > 1.5 || hash13(float3(id, k + s + of)) < 0.4) break; cell *= 0.5; }
          float4 r = float4(hash33(float3(id, k + s + 7.3 * of)), hash13(float3(id.yx, k + s + 4.0)));
          float zone = vnoise(float3(((id + 0.5) * cell - shift) / (size * float2(2.0, 0.8) + float2(230.0, 80.0) * fx.px), k * 5.7 + s));
          float3 tint = 0.0; bool bits = false;
          if (zone > 1.0 - amount * 0.62 && r.x < 0.75) {
            at += (floor(r.yz * float2(7.0, 3.0)) - float2(3.0, 1.0)) * cell * float2(0.5, 0.25); hit = max(hit, r.w);
            if (r.w < p.damage * 0.8) {
              float kind = fract(r.w * 57.0);
              if (kind < 0.5) at.x = (floor(at.x / (size * 9.0)) + r.y) * size * 9.0;       // one column, held as a streak
              else if (kind < 0.88) { float c = max(2.0, size * 0.22); at = (floor(at / c) + 0.5) * c; }
              else bits = true;
            }
            if (fract(r.x * 41.0) < p.colors * 0.45) tint = hash33(float3(id, k + 9.0));
          }
          float split = p.colors * amount * size * (0.1 + 0.55 * hit) / fx.size.x;
          float2 uv = at / fx.size; float4 c = pick(fx, uv), a = pick(fx, uv + float2(split, 0.0)), b = pick(fx, uv - float2(split, 0.0));
          c = float4(a.r, c.g, b.b, max3(a.a, c.a, b.a));
          float3 v = plain(c);
          if (bits) { float2 q = floor(pos / max(1.0, size * 0.08)); v = mix(v, v.gbr * 0.4 + 0.9 * step(0.62, hash13(float3(q * float2(0.34, 1.0), k))), 0.85); }
          if (tint.x > 0.0) v = tint.x < 0.3 ? v.brg : (tint.x < 0.55 ? 1.0 - v.gbr : (tint.x < 0.8 ? mix(float3(0.1, 0.0, 0.35), float3(0.1, 1.0, 0.95), luma(v) * 1.3) : mix(float3(0.2, 0.0, 0.1), float3(1.0, 0.25, 0.75), luma(v) * 1.5)));
          return premul(v, c.a);
        }
        """)

    static let sliceShift = EffectDef(
        "sliceShift", "Slices", .glitch,
        about: "Cuts the picture into strips and pushes them aside. Clean and graphic; keyframe the shift from high to 0 to assemble a picture or title.",
        tags: ["strips", "cut", "shred", "bars", "displace", "offset", "blinds", "slices", "cut up", "split"],
        params: [
            .px("shift", "Shift", 140, 0...2000, "How far the strips move", slider: 0...600),
            .px("size", "Strip Size", 54, 2...1000, "Thickness of a strip", slider: 6...300),
            .angle("angle", "Angle", 0, "0 cuts across, 90 cuts from top to bottom"),
            .choice("pattern", "Pattern", "random", [("random", "Random"), ("alternate", "Left & Right"), ("wave", "Wave"), ("stairs", "Stairs")], "How the strips are pushed"),
            .percent("vary", "Uneven", 70, 0...100, "Strips of different thickness"),
            .percent("share", "Strips Moved", 60, 0...100, "The others stay where they are"),
            .choice("motion", "Motion", "glide", [("still", "Still"), ("glide", "Glide"), ("jump", "Jump")], "Strips stand still, slide, or leap to new places"),
            .number("speed", "Speed", 0.4, 0.05...30, .times, "Moves per second", slider: 0.1...10).when("motion", "glide", "jump"),
            .percent("shade", "Edge Shadow", 30, 0...100, "A soft shadow between strips, like cut paper"),
        ],
        presets: [
            EffectPreset("Cut Paper", ["shift": 60, "size": 120, "vary": 80, "share": 80, "shade": 70, "motion": "still"]),
            EffectPreset("Zigzag", ["shift": 40, "size": 26, "pattern": "alternate", "vary": 0, "share": 100, "shade": 0]),
            EffectPreset("Fine Wave", ["shift": 120, "size": 10, "pattern": "wave", "vary": 0, "share": 100, "shade": 0, "speed": 0.25]),
            EffectPreset("Falling Columns", ["shift": 160, "size": 70, "angle": 90, "share": 90]),
            EffectPreset("Nervous Cuts", ["shift": 220, "size": 40, "share": 35, "motion": "jump", "speed": 8, "shade": 0]),
        ],
        animated: true,
        margin: { $0["shift"] * 1.05 },
        shader: tools + """
        // How far a strip is pushed, in shifts.
        static float pushOf(float id, FX fx, P p) {
          float r = hash12(float2(id, 2.3)), t = p.motion == 0 ? 0.0 : fx.time * p.speed, k = p.motion == 2 ? floor(t) : 0.0;
          if (hash12(float2(id, 5.9 + k)) >= p.share) return 0.0;
          float o = p.pattern == 0 ? (hash12(float2(id, 11.3 + k)) < 0.5 ? -1.0 : 1.0) * (0.35 + 0.65 * hash12(float2(id, 17.1 + k))) : (p.pattern == 1 ? (fract(id * 0.5) < 0.25 ? -1.0 : 1.0)
            : (p.pattern == 2 ? sin(id * p.size / (90.0 * fx.px) - (p.motion == 1 ? t * TAU : k)) : fract(id / 6.0) * 2.4 - 1.0));
          if (p.motion == 1 && p.pattern != 2) o *= cos(t * TAU + (p.pattern == 0 ? r * TAU : id * 0.35));
          return p.motion == 2 && p.pattern != 0 ? o * (0.4 + 0.6 * hash12(float2(k, 3.0))) : o;
        }
        float4 effect(FX fx, P p) {
          float2 along = float2(cos(p.angle), sin(p.angle)), across = float2(-along.y, along.x);
          float size = max(p.size, 1.0), y = dot(fx.pos - 0.5 * fx.size, across) / size + 200.0;
          float2 s = uneven(y, p.vary * 0.9, 4.4); float o = pushOf(s.x, fx, p);
          float4 c = pick(fx, fx.uv - along * o * p.shift / fx.size);
          // The strip above casts its shadow on this one where they have moved apart.
          float gap = abs(pushOf(s.x - 1.0, fx, p) - o), soft = min(size * 0.45, 16.0 * fx.px);
          c.rgb *= 1.0 - p.shade * 0.75 * smoothstep(0.0, 0.25, gap) * exp(-3.0 * s.y * size / soft);
          return c;
        }
        """)

    static let scanJitter = EffectDef(
        "scanJitter", "Scan Jitter", .glitch,
        about: "The lines of the picture lose their place and shake sideways, as when a screen can't hold the signal. From a light tremble to a torn picture.",
        tags: ["tearing", "sync", "shake", "scanline", "horizontal", "unstable", "crt", "screen tearing", "vertical sync", "distorted"],
        params: [
            .px("amount", "Amount", 28, 0...600, "How far single lines are thrown", slider: 0...120),
            .px("line", "Line Height", 3, 1...60, "Thickness of one thrown line", slider: 1...16).when("amount", over: 0),
            .px("sway", "Sway", 24, 0...600, "Slow waves that bend the whole picture", slider: 0...120),
            .percent("tear", "Tearing", 75, 0...100, "Now and then a wide band breaks away"),
            .percent("roll", "Rolling", 0, 0...100, "The picture slips up or down and catches itself again"),
            .percent("fringe", "Color Fringe", 40, 0...100, "Colors come apart where lines are thrown far"),
            .number("speed", "Speed", 1, 0...5, .times, "How fast it all moves; 0 stands still"),
        ],
        presets: [
            EffectPreset("Light Tremble", ["amount": 5, "sway": 3, "tear": 10, "fringe": 15]),
            EffectPreset("Torn", ["amount": 40, "sway": 40, "tear": 100, "fringe": 80, "line": 4]),
            EffectPreset("Lost Hold", ["amount": 14, "sway": 30, "tear": 50, "roll": 80]),
            EffectPreset("Slow Bend", ["amount": 0, "sway": 70, "tear": 0, "fringe": 60, "speed": 0.4]),
        ],
        animated: true,
        margin: { $0["amount"] * 1.2 + $0["sway"] + $0["tear"] * 1.4 + 4 },
        shader: tools + """
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed, k = floor(t * 24.0), h = max(p.line, 1.0);
          float y = fx.pos.y; float2 uv = fx.uv;
          // Rolling: quick slips, with a rest between them.
          float slot = floor(t * 0.9), f = fract(t * 0.9), slip = step(1.0 - p.roll, hash11(slot + 3.0));
          float roll = slip * smoothstep(0.0, 0.35, f) * (hash11(slot) < 0.3 ? -1.0 : 1.0) * (1.0 + 0.04 * exp(-11.0 * max(f - 0.35, 0.0)) * sin(f * 60.0) * step(0.35, f));
          if (slip > 0.0 && !fx.margin) { uv.y = fract(uv.y + roll); y = uv.y * fx.size.y; }
          float row = floor(y / h), v = (row + 0.5) * h / fx.px;
          // Single lines, thrown harder in some places than in others.
          float r = hash12(float2(row, k)) - 0.5, zone = vnoise(float2(v * 0.012, t * 3.0)); zone = 0.25 + 2.2 * zone * zone * zone;
          float x = r * abs(r) * 4.0 * p.amount * zone;
          x += p.sway * (sin(v * 0.006 + t * 2.1) * 0.6 + (vnoise(float2(v * 0.013, t * 1.3)) - 0.5) * 1.3);
          // A band that breaks away and leans back into place.
          for (int i = 0; i < 2; i++) {
            float n = floor(t * 1.7 + float(i) * 0.5); float3 q = hash33(float3(n, float(i), 5.0)); float life = fract(t * 1.7 + float(i) * 0.5);
            float from = q.x * 1080.0, high = 40.0 + 200.0 * q.y, in_ = step(from, v) * step(v, from + high);
            x += in_ * step(1.0 - p.tear, q.z) * (hash11(n + 9.0) < 0.5 ? -1.0 : 1.0) * 140.0 * fx.px * p.tear * exp(-3.0 * (v - from) / high) * (1.0 - life) * (0.8 + 0.4 * hash12(float2(row, k)));
          }
          uv.x += x / fx.size.x;
          float c = x * p.fringe * 0.35 / fx.size.x; float4 g = pick(fx, uv), a = pick(fx, uv + float2(c, 0.0)), b = pick(fx, uv - float2(c, 0.0));
          return float4(a.r, g.g, b.b, max3(a.a, g.a, b.a));
        }
        """)
}
