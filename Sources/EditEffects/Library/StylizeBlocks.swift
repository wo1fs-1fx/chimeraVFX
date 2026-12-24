import EditCore

/// The picture as a field of real blocks, seen in space.
extension StylizeEffects {
    static let blocks3d = EffectDef(
        "blocks3d", "3D Blocks", .stylize,
        about: "Builds the picture from hundreds of blocks or pins that rise where it is bright, seen from the side in real space. They can roll in waves and jump to the beat.",
        tags: ["voxel", "minecraft", "isometric", "cubes", "towers", "pin art", "pins", "city", "columns", "skyline", "relief", "3d", "music", "bars", "game"],
        params: [
            .px("cell", "Block Size", 26, 6...400, "How wide a block is", slider: 8...80),
            .percent("height", "Height", 100, -400...400, "How high the bright parts rise; below 0 the dark parts rise instead", slider: -100...200),
            .choice("shape", "Shape", "square", [("square", "Blocks"), ("round", "Round Pins")], "What the picture is built from"),
            .choice("view", "View", "fill", [("fill", "Fill the Frame"), ("island", "Floating Island")], "Fill the frame with blocks, or see the whole picture float in space with nothing around it"),
            .angle("tilt", "Tilt", 40, "0 looks straight down on the picture, more looks at it from the side", 0...80),
            .angle("turn", "Turn", 20, "Walks around the blocks; keyframe it for a flight of the camera", -36000...36000),
            .percent("waves", "Waves", 20, 0...300, "Slow waves lift and lower the blocks", slider: 0...150),
            .number("speed", "Wave Speed", 1, -20...20, .times, "How fast the waves roll", slider: 0...4).when("waves", over: 0),
            .percent("beat", "Beat Jump", 0, 0...300, "How far the blocks jump on every beat marker and when the sound is loud", slider: 0...150),
        ],
        presets: [
            EffectPreset("Floating Island", ["view": "island", "cell": 20, "tilt": 54, "turn": 38, "height": 80]),
            EffectPreset("Pin Board", ["shape": "round", "cell": 17, "tilt": 28, "turn": -14, "height": 90, "waves": 0]),
            EffectPreset("Skyscrapers", ["cell": 40, "height": 190, "tilt": 34, "turn": 45, "waves": 8]),
            EffectPreset("Rolling Sea", ["cell": 18, "height": 25, "waves": 130, "tilt": 52, "turn": -20, "speed": 1.4]),
            EffectPreset("Dance Floor", ["cell": 60, "height": 50, "waves": 40, "beat": 100, "tilt": 45, "turn": 45, "speed": 2]),
        ],
        passes: [.blur(scale: 0.5, input: -1) { $0["cell"] * 0.3 }, .run("field", scale: 0.5), .run("effect")],
        animated: true, still: { ($0["waves"] == 0 || $0["speed"] == 0) && $0["beat"] == 0 },
        margin: { 60 + min(abs($0["height"]) + $0["waves"] + $0["beat"], 500) * 2 },
        follows: EffectNeed.whenBeat(),
        shader: TrippyEffects.kit + """
        // Whole blocks across and down.
        static float2 count_(FX fx, P p) { return max(round(fx.size / max(p.cell, 3.0)), 1.0); }
        static float tall(FX fx) { return 0.135 * min(fx.aspect, 1.0); }
        // For every block its color and how high it is, in heights of the frame; below 0 there is none.
        float4 field(FX fx, P p) {
          float2 n = count_(fx, p), i = floor(fx.uv * n), uv = (i + 0.5) / n; float4 c = fx.pass(0, uv); bool cut = card(fx) > 0.0 && fx.margin; float l = luma(plain(c)), t = fx.time * p.speed; float2 g = uv * float2(fx.aspect, 1.0);
          float high = p.height < 0.0 ? (1.0 - l) * -p.height : l * p.height;
          float wave_ = 0.5 + 0.28 * sin(g.x * 7.0 - t * 1.7 + 2.0 * sin(g.y * 3.1 + t * 0.4)) + 0.22 * sin(dot(g, float2(3.7, 8.3)) + t * 1.3);
          float jump = p.beat * hit(fx) * hash12(i + 0.37); return float4(plain(c), cut && c.a < 0.35 ? -1.0 : 0.012 + tall(fx) * (high + p.waves * wave_ + jump));
        }
        static float4 at_(FX fx, float2 i, float2 n, bool only) {
          float2 uv = (i + 0.5) / n; if (only && (min(uv.x, uv.y) < 0.0 || max(uv.x, uv.y) > 1.0)) return float4(0.0, 0.0, 0.0, -1.0); return fx.pass(1, fx.wrap(uv, 2));
        }
        static float4 seen(FX fx, P p, float2 pos) {
          bool only = p.view == 1 || fx.margin; float2 n = count_(fx, p), wide = float2(fx.aspect, 1.0); float s = sin(p.tilt), c = cos(p.tilt), far = 2.4, top = 0.02 + tall(fx) * (abs(p.height) + p.waves + p.beat * (hit(fx) + 0.01));
          float2 q = (pos - 0.5 * fx.size) / fx.size.y * float2(1.0, -1.0); float middle = 0.3 * top;
          if (p.view == 1 && !fx.margin) {
            // Far enough away that every corner is in the frame.
            float2 low = 1e3, high = -1e3;
            for (int i = 0; i < 8; i++) { float3 v = float3(turn(float2(i & 1 ? 0.5 : -0.5, i & 2 ? 0.5 : -0.5) * wide, -p.turn), i & 4 ? top * 0.7 : 0.0); float deep = far - (v.z - middle) * c + v.y * s; float2 e = float2(v.x, v.y * c + (v.z - middle) * s) * far / deep; low = min(low, e); high = max(high, e); }
            float2 fit = (high - low) / (wide * 0.94); q = q * max(fit.x, fit.y) + 0.5 * (low + high);
          } else if (!fx.margin) q *= mix(1.0, 0.8, s);
          // From the eye through this pixel; x and y count blocks.
          float3 eye = float3(0.0, -s, c) * far + float3(0.0, 0.0, middle), look_ = float3(q.x, q.y * c + far * s, q.y * s - far * c); eye.xy = turn(eye.xy, p.turn); look_.xy = turn(look_.xy, p.turn);
          float2 unit_ = n / wide * float2(1.0, -1.0); float3 o = float3(eye.xy * unit_ + 0.5 * n, eye.z), d = float3(look_.xy * unit_, look_.z); d.xy = select(d.xy, float2(1e-5), abs(d.xy) < 1e-5);
          float2 inv = 1.0 / d.xy, way = sign(d.xy); float t = max((top - o.z) / d.z, 0.0), end = -o.z / d.z; float2 i = floor(o.xy + d.xy * t); float before = -1.0, hit_ = -1.0; float3 normal = float3(0.0, 0.0, 1.0); float4 b = 0.0; const float gap = 0.035;
          for (int k = 0; k < 56 && t < end; k++) {
            b = at_(fx, i, n, only); float2 next = (i + max(way, 0.0) - o.xy) * inv; float out = min(next.x, next.y);
            if (b.a >= 0.0) {
              if (p.shape == 0) {
                float2 a1 = (i + gap - o.xy) * inv, a2 = (i + 1.0 - gap - o.xy) * inv, near = min(a1, a2), back = max(a1, a2); float in_ = max(near.x, near.y), leave = min(back.x, back.y);
                if (in_ < leave) {
                  float up = (b.a - o.z) / d.z;
                  if (o.z + d.z * in_ <= b.a) { hit_ = in_; normal = near.x > near.y ? float3(-way.x, 0.0, 0.0) : float3(0.0, way.y, 0.0); break; } // y counts down
                  if (up < leave) { hit_ = up; normal = float3(0.0, 0.0, 1.0); break; }
                }
              } else {
                float2 v = o.xy - i - 0.5; float aa = dot(d.xy, d.xy), bb = dot(v, d.xy), rest = bb * bb - aa * (dot(v, v) - 0.46 * 0.46);
                if (rest > 0.0) {
                  rest = sqrt(rest); float in_ = (-bb - rest) / aa, leave = (-bb + rest) / aa, up = (b.a - o.z) / d.z;
                  if (o.z + d.z * in_ <= b.a) { hit_ = in_; float2 e = normalize(v + d.xy * in_); normal = float3(e.x, -e.y, 0.0); break; }
                  if (up < leave) { hit_ = up; normal = float3(0.0, 0.0, 1.0); break; }
                }
              }
            }
            before = b.a; t = out; if (next.x < next.y) i.x += way.x; else i.y += way.y;
          }
          float ground = 1.0; if (hit_ < 0.0) { hit_ = end; float2 g = floor(o.xy + d.xy * end); b = at_(fx, g, n, only); if (b.a < 0.0) return 0.0; ground = 0.22; i = g; before = 0.0; }
          float3 at = o + d * hit_; float size_ = wide.y / n.y;
          // The light comes from the upper left and stays there while the view goes around.
          float3 sun = normalize(float3(turn(float2(-0.62, 0.42), p.turn), 0.78)); float lit = max(dot(normal, sun), 0.0);
          float shade = 0.0; { float3 l = float3(sun.xy * unit_, sun.z); l /= max(length(l.xy), 1e-4); float2 way2 = sign(l.xy), inv2 = 1.0 / select(l.xy, float2(1e-5), abs(l.xy) < 1e-5), j = i; float3 from = at + float3(normal.x, -normal.y, normal.z) * float3(0.02, 0.02, 0.001);
            for (int k = 0; k < 12; k++) { float2 next = (j + max(way2, 0.0) - from.xy) * inv2; float go = min(next.x, next.y); if (next.x < next.y) j.x += way2.x; else j.y += way2.y; float z = from.z + l.z * go; if (z > top) break; float h = at_(fx, j, n, only).a; shade = max(shade, smoothstep(0.0, 0.5 * size_ + 0.12 * go * size_, h - z)); } }
          // Deep down between the blocks little light arrives.
          float open_ = normal.z > 0.5 ? 1.0 : smoothstep(-0.4 * size_, 2.2 * size_, at.z - max(before, 0.0)); float2 f = at.xy - i, e = min(f - gap, 1.0 - gap - f);
          float ridge = normal.z > 0.5 ? (p.shape == 0 ? smoothstep(0.075, 0.03, min(e.x, e.y)) : smoothstep(0.37, 0.43, length(f - 0.5))) : smoothstep(0.09 * size_, 0.03 * size_, b.a - at.z);
          float3 rgb = b.rgb * ground * mix(0.34, 1.0, open_) * (0.42 + 0.90 * lit * (1.0 - 0.85 * shade)) + ridge * ground * 0.13 * (0.3 + lit) * (1.0 - 0.7 * shade) * (0.35 + b.rgb);
          return float4(saturate(rgb), 1.0);
        }
        float4 effect(FX fx, P p) {
          float room = card(fx); if (room <= 0.0) return 0.0;
          float4 sum = 0.0; for (int i = 0; i < 4; i++) sum += seen(fx, p, fx.pos + float2(float(i) * 0.25 - 0.375, float((i * 2 + i / 2 + 1) % 4) * 0.25 - 0.375));
          return sum * 0.25 * (fx.margin ? 1.0 : room) * (p.view == 1 || fx.margin ? 1.0 : fx.src().a);
        }
        """)
}
