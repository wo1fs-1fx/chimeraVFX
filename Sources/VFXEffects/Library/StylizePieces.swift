import VFXCore

/// Pictures in pieces that move: a broken mirror, and a picture that flies apart.
extension StylizeEffects {
    static let shards = EffectDef(
        "shards", "Shards", .stylize,
        about: "Shows the picture in a broken mirror: cracks run out from one point, and every piece reflects a slightly different view.",
        tags: ["mirror", "broken", "crack", "shatter", "smashed", "splinter", "fracture", "glass"],
        params: [
            .px("shift", "Shift", 55, 0...800, "How different the view in each piece is; keyframe it from 0 to break the mirror", slider: 0...250),
            .integer("cracks", "Cracks", 11, 3...40, "How many long cracks run out from the middle"),
            .percent("tilt", "Tilt", 55, 0...100, "How differently the pieces catch the light"),
            .percent("edges_", "Bright Edges", 60, 0...100, "Light in the cut edges of the glass"),
            .px("gap", "Gaps", 2, 0...80, "Space between the pieces", slider: 0...24),
            .percent("missing", "Missing Pieces", 0, 0...100, "Pieces that have fallen out"),
            .spot("at", "Hit At", 62, 38, "Where the mirror was hit"),
            .color("back", "Behind", "#08090C", "What shows where glass is missing; make it clear to see through"),
            .seed(),
        ],
        presets: [
            EffectPreset("Hairline", ["shift": 14, "gap": 1, "tilt": 25, "cracks": 9]),
            EffectPreset("Smashed", ["shift": 120, "cracks": 19, "tilt": 80, "missing": 12, "gap": 4]),
            EffectPreset("Big Pieces", ["cracks": 5, "shift": 90]),
            EffectPreset("Falling Out", ["missing": 40, "gap": 7, "shift": 70, "cracks": 14]),
        ],
        shader: """
        struct Shard { float2 id, middle, out; float side, wide; };  // out is the way to the nearest edge, side how far it is
        static float2 heading(float k, float n, float seed) { float i = fmod(k + n, n), a = (k + 0.75 * (hash12(float2(i, seed)) - 0.5) + hash11(seed + 3.0)) / n * TAU; return float2(cos(a), sin(a)); }
        static void cut(thread Shard& s, float d, float2 way) { if (d < s.side) { s.side = d; s.out = way; } }
        // The piece around v, which is measured from the point of the hit; 1 is half of the picture's diagonal.
        static Shard shardAt(float2 v, float n, float seed) {
          // Long cracks run outwards. Between two of them, shorter ones go across, further apart the further out they are.
          float turn_ = fract(atan2(v.y, v.x) / TAU - hash11(seed + 3.0) / n) * n, k = floor(turn_), f = turn_ - k;
          if (f < 0.75 * (hash12(float2(k, seed)) - 0.5)) k -= 1.0; else if (f > 1.0 + 0.75 * (hash12(float2(fmod(k + 1.0, n), seed)) - 0.5)) k += 1.0;
          float2 a = heading(k, n, seed), b = heading(k + 1.0, n, seed); k = fmod(k + n, n);
          Shard s = Shard { float2(k, 0.0), 0.0, 0.0, 1e9, 1.0 };
          cut(s, a.x * v.y - a.y * v.x, float2(a.y, -a.x)); cut(s, v.x * b.y - v.y * b.x, float2(-b.y, b.x));
          float in = 0.0, out = 2.6, r = 0.055;
          for (int j = 0; j < 7; j++) {
            float3 h = hash33(float3(k, float(j), seed)); r *= 1.72;
            if (h.z < 0.22 && j > 0) continue;
            float2 p1 = a * r * (0.80 + 0.4 * h.x), p2 = b * r * (0.80 + 0.4 * h.y), way = normalize(float2(p2.y - p1.y, p1.x - p2.x)); float d = dot(v - p1, way);
            if (d < 0.0) { cut(s, -d, way); out = r; break; }
            cut(s, d, -way); in = r; s.id.y = float(j + 1);
          }
          // Some of these pieces are broken again, somewhere near their middle.
          s.middle = normalize(a + b) * 0.5 * (in + min(out, 1.6)); s.wide = min(length(a - b) * length(s.middle), min(out, 1.6) - in);
          for (int i = 0; i < 3; i++) {
            float3 h = hash33(float3(s.id, seed + float(i) * 7.0));
            if (h.x > 0.75 || s.wide < 0.05) break;
            float2 way = float2(cos(h.y * TAU), sin(h.y * TAU)); float d = dot(v - s.middle, way) - (h.z - 0.5) * 0.3 * s.wide, e = d < 0.0 ? -1.0 : 1.0;
            cut(s, abs(d), -way * e); s.middle += way * e * 0.27 * s.wide; s.wide *= 0.68; s.id += float2(41.0, 17.0) * (float(i) + 1.0) * e;
          }
          return s;
        }
        float4 effect(FX fx, P p) {
          float unit = 0.5 * length(fx.size), seed = float(p.seed) * 1.37; Shard s = shardAt((fx.pos - p.at * fx.size) / unit + 1e-4, float(p.cracks), seed);
          float side = s.side * unit; float3 rnd = hash33(float3(s.id, seed + 31.0)); float2 tilt = rnd.xy * 2.0 - 1.0, light = float2(-0.57, -0.82); float facing = dot(s.out, light);
          // The view in this piece: moved, turned and a little closer or further away.
          float2 middle = s.middle * unit + p.at * fx.size, o = turn(fx.pos - middle, tilt.x * tilt.y * 2.2 * p.shift / fx.size.y) * (1.0 + (rnd.z - 0.5) * 0.9 * p.shift / fx.size.y);
          float2 uv = (middle + o + tilt * p.shift) / fx.size;
          // Ground edges bend the view and split its colors.
          float bevel = smoothstep(9.0 * fx.px, 0.0, side - p.gap * 0.5) * p.edges_ * step(0.001, p.shift + p.gap); float2 bend = s.out * bevel * 12.0 * fx.px / fx.size;
          float4 c = fx.src(uv + bend, 2); c.r = fx.src(uv + bend * 1.6, 2).r; c.b = fx.src(uv + bend * 0.4, 2).b;
          float3 rgb = plain(c);
          // The light slides over each piece from one side to the other.
          float slide = dot(fx.pos - middle, tilt) / (length(tilt) * s.wide * unit + 1.0), lit = p.tilt * (0.60 * dot(tilt, light) + 0.35 * slide) * smoothstep(0.0, 12.0 * fx.px, p.shift + p.gap);
          if (lit > 0.0) lit *= 1.5 * smoothstep(-0.6, 0.7, slide);
          rgb = lit > 0.0 ? 1.0 - (1.0 - rgb) * (1.0 - 0.30 * min(lit, 1.0)) : rgb * (1.0 + 0.75 * max(lit, -1.0));
          rgb = facing > 0.0 ? mix(rgb, float3(1.0), bevel * facing * 0.45) : rgb * (1.0 + bevel * facing * 0.45);
          rgb += p.edges_ * smoothstep(2.2 * fx.px, 0.3 * fx.px, side - p.gap * 0.5) * (0.25 + 0.75 * hash12(s.id + floor(s.out * 5.0))) * (0.35 + 0.65 * abs(facing));
          float4 glass = premul(clamp(rgb, 0.0, 1.0), c.a);
          // Where glass is missing, the wall behind lies in the shadow of the pieces around it.
          bool gone = fract(rnd.z * 17.3 + rnd.x) < p.missing; float a = fx.src().a;
          float4 behind = premul(p.back.rgb * (1.0 - 0.7 * smoothstep(26.0 * fx.px, 0.0, side) * (0.4 + 0.6 * max(0.0, facing))), p.back.a) * a;
          return mix(behind, glass, gone ? 0.0 : clamp(side - p.gap * 0.5 + (p.gap > 0.0 ? 0.5 : 1.0), 0.0, 1.0));
        }
        """)

    static let scatter = EffectDef(
        "scatter", "Scatter", .stylize,
        about: "The picture or title breaks into small pieces that fly away. Keyframe the amount from 100 to 0 to put it together.",
        tags: ["disintegrate", "particles", "dust", "dissolve", "explode", "shatter", "blow away", "assemble", "title"],
        params: [
            .percent("amount", "Amount", 30, 0...100, "0 is the whole picture, 100 is all gone"),
            .choice("from", "From", "right", [("left", "Left"), ("right", "Right"), ("top", "Top"), ("bottom", "Bottom"), ("outside", "Outside In"), ("burst", "Burst")], "Which part flies away first"),
            .spot("at", "Center", 50, 50).when("from", "outside", "burst"),
            .px("size", "Piece Size", 13, 2...200, "How big the pieces are", slider: 4...60),
            .choice("shape", "Pieces", "squares", [("squares", "Squares"), ("triangles", "Triangles"), ("dots", "Dots")]),
            .px("distance", "Distance", 420, 0...3000, "How far the pieces fly", slider: 50...1200),
            .percent("spread", "Loose Part", 55, 5...150, "How much of the picture is in the air at once"),
            .percent("wild", "Tumble", 55, 0...100, "Pieces that spin, turn over and drift sideways"),
            .seed(),
        ],
        presets: [
            EffectPreset("Fine Dust", ["size": 5, "shape": "dots", "distance": 520, "wild": 80]),
            EffectPreset("Paper", ["size": 38, "wild": 85, "distance": 500]),
            EffectPreset("Burst", ["from": "burst", "amount": 32, "size": 20, "shape": "triangles", "distance": 1100]),
            EffectPreset("Crumbling", ["from": "bottom", "size": 17, "wild": 30, "distance": 620, "shape": "triangles", "amount": 24]),
        ],
        passes: [.blur(scale: 0.125, input: -1) { $0["size"] * 0.9 + 20 }, .run("reach", scale: 0.125), .run("effect")],
        margin: { min(1000, $0["distance"] * 0.9) },
        stage: .cutout,
        shader: """
        // Pieces are sorted into layers. Those of one layer fly alike, so their flight can be followed back from any spot of the picture to the place they left.
        constant int layers = 18;
        static float2 layerAt(P p, int k) { return float2(1.25 - 0.95 * (float(k) + 0.5) / float(layers), hash11(float(k) * 1.7 + float(p.seed) * 3.1) * 2.0 - 1.0); }  // speed, drift to the side
        struct Flight { float2 dir, grow; float t, apart; };  // which way; how t changes from place to place; how far along, 0 at rest and 1 gone; how much ways part
        static Flight flightAt(FX fx, P p, float2 from) {
          Flight f; float2 r = from - p.at * fx.size; float d = max(length(r), 1e-3), span = 0.62 * length(fx.size), order; f.apart = p.from < 4 ? 0.0 : 1.0 / d;
          if (p.from == 5) { f.dir = r / d; f.t = p.amount; f.grow = 0.0; return f; }
          if (p.from == 4) { f.dir = r / d; order = 1.0 - d / span; }
          else { f.dir = p.from == 0 ? float2(-1, 0) : p.from == 1 ? float2(1, 0) : p.from == 2 ? float2(0, -1) : float2(0, 1); span = dot(abs(f.dir), fx.size); order = 0.5 - dot(f.dir, from - 0.5 * fx.size) / span; }
          // The front is uneven, not a straight line.
          float2 q = from / fx.px; float a = q.x / 61.0 + q.y / 37.0 + float(p.seed), b = q.x / 47.0 - q.y / 83.0, uneven = 0.13 * min(p.spread, 1.0) * min(1.0, 420.0 * fx.px / max(p.distance, 1.0));
          f.t = (p.amount * (1.0 + p.spread) - mix(order, 0.5 + 0.25 * (sin(a) + sin(b)), uneven)) / p.spread;
          f.grow = ((1.0 - uneven) * f.dir / span - uneven * 0.25 / fx.px * (cos(a) * float2(1.0 / 61.0, 1.0 / 37.0) + cos(b) * float2(1.0 / 47.0, -1.0 / 83.0))) / p.spread;
          return f;
        }
        static float2x2 outer(float2 a, float2 b) { return float2x2(a * b.x, a * b.y); }
        // How far a piece has come, and how that changes from place to place. Slow at first, then faster and faster.
        static float2 moved(FX fx, P p, Flight f, float2 from, float2 layer, thread float2x2& change) {
          float t = max(f.t, 0.0), far = p.distance * t * sqrt(t), wave = max(170.0 * fx.px, 0.5 * p.distance), a = (0.7 * from.x + from.y) / wave + layer.y * 9.0;
          float2 side = float2(-f.dir.y, f.dir.x), way = f.dir * layer.x + side * 0.42 * p.wild * (layer.y + 0.8 * sin(a));
          change = outer(way, 1.5 * p.distance * sqrt(t) * f.grow) + outer(side * 0.336 * p.wild * far * cos(a) / wave, float2(0.7, 1.0)) + outer(float2(-way.y, way.x) * far * f.apart, side);
          return way * far;
        }
        // Newton's method: where was the piece that is here now? Returns by how much the answer is off.
        static float backTo(FX fx, P p, float2 here, float2 layer, thread float2& from, thread Flight& f) {
          float2 miss = 0.0; from = here; f = flightAt(fx, p, from);
          // A start that is a little too far, but never by much.
          float along = dot(f.grow, f.dir); if (along > 0.0 && f.t > 0.0) from -= f.dir * max(0.0, f.t - pow(f.t / (along * p.distance * layer.x + 1e-4), 0.6667)) / along;
          for (int i = 0; i < 5; i++) {
            float2x2 m; f = flightAt(fx, p, from); miss = here - from - moved(fx, p, f, from, layer, m); if (i == 4 || dot(miss, miss) < 0.04) break;
            m[0].x += 1.0; m[1].y += 1.0; from += float2(m[1].y * miss.x - m[1].x * miss.y, m[0].x * miss.y - m[0].y * miss.x) / max(determinant(m), 0.25);
          }
          return length(miss);
        }
        // Which layers have something to show in this part of the picture, as bits: most of the room around a title stays empty.
        float4 reach(FX fx, P p) {
          float2 bits = 0.0; float near = p.size + 16.0;
          for (int k = 0; k < layers; k++) {
            float2 from; Flight f; float off = backTo(fx, p, fx.pos, layerAt(p, k), from, f); float2 out = abs(from - 0.5 * fx.size) - 0.5 * fx.size;
            if (off < near && f.t - near * length(f.grow) < 1.0 && max(out.x, out.y) < near && fx.pass(0, from / fx.size).a > 0.0004) bits[k / 9] += float(1 << (k % 9));
          }
          return float4(bits, 0.0, 0.0);
        }
        float4 effect(FX fx, P p) {
          if (p.amount <= 0.0) return fx.src();
          float size = max(p.size, 2.0), seed = float(p.seed) * 3.1; float4 sum = 0.0; float2x2 m;
          if (p.from < 5 && flightAt(fx, p, (floor(fx.pos / size) + 0.5) * size).t <= 0.0 && flightAt(fx, p, fx.pos).t <= 0.0) return fx.src();
          uint2 half_ = uint2(fx.passT[1].sample(smpNearest, fx.map(fx.uv)).rg + 0.5);
          for (uint left = half_.x | half_.y << 9; left != 0 && sum.a < 0.995; left &= left - 1) {
            int k = ctz(left); float2 layer = layerAt(p, k), from; Flight f; if (backTo(fx, p, fx.pos, layer, from, f) > size) continue;
            // A cell of the picture is one piece, or two triangles that go their own ways.
            float2 cell = floor(from / size), middle = (cell + 0.5) * size; bool other = hash12(cell + seed) < 0.5; float t = -1.0; float2 o0 = 0.0;
            for (int h = 0; h < (p.shape == 1 ? 2 : 1); h++) {
              float3 rnd = hash33(float3(cell, seed + 5.0 + 50.0 * float(h))); if (int(rnd.x * float(layers)) != k) continue;
              // The piece itself is stiff: all of it goes where its middle goes.
              if (t < 0.0) { f = flightAt(fx, p, middle); t = clamp(f.t, 0.0, 1.0); o0 = fx.pos - middle - moved(fx, p, f, middle, layer, m); }
              float spin = (rnd.y - 0.5) * 9.0 * p.wild * t, flip = cos((rnd.z - 0.5) * 14.0 * p.wild * t), c = cos(spin), s = sin(spin), loose = smoothstep(0.0, 0.25, t);
              float small = (1.0 - 0.65 * t * t) * (p.shape == 1 ? mix(1.0, 0.72, loose) : 1.0 / (abs(c) + abs(s)));
              // A triangle turns around its own middle.
              float2 own = p.shape == 1 ? float2(other ? -1.0 : 1.0, -1.0) * (h == 0 ? 1.0 : -1.0) * size / 6.0 : 0.0, o = o0 - own * (1.0 - loose);
              o = float2(c * o.x + s * o.y, c * o.y - s * o.x) / small; o.x /= max(abs(flip), 0.08); o += own;
              float side = 0.5 * size - max(abs(o.x), abs(o.y));
              if (p.shape == 1) side = min(side, ((other ? -o.x : o.x) - o.y) * (h == 0 ? 0.7071 : -0.7071) - 0.5 * (1.0 - smoothstep(0.0, 0.06, t)));
              if (p.shape == 2) side = mix(side, 0.5 * size - length(o), smoothstep(0.0, 0.12, t));
              float k_ = mix(step(-0.51, side), clamp(side * small + 0.5, 0.0, 1.0), smoothstep(0.0, 0.06, t)) * (1.0 - smoothstep(0.70, 1.0, t));
              if (k_ <= 0.0) continue;
              float4 v = fx.src((middle + clamp(o, -0.5 * size, 0.5 * size)) / fx.size, 0);
              // They glint as they turn over.
              float turned = p.wild * smoothstep(0.0, 0.2, t) * (abs(flip) - 0.55); v.rgb = turned < 0.0 ? v.rgb * (1.0 + 0.8 * turned) : v.rgb + (v.a - v.rgb) * 0.35 * turned;
              sum += v * k_ * (1.0 - sum.a);
            }
          }
          // The room around the picture ends somewhere: pieces that get there fade first.
          float2 rest = (0.5 - abs(fx.map(fx.uv) - 0.5)) * fx.size / fx.padS; return fx.margin ? sum * smoothstep(0.0, 60.0 * fx.px, min(rest.x, rest.y)) : sum;
        }
        """)
}
