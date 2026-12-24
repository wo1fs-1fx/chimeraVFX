import EditCore

/// Pictures and words wrapped around solid shapes.
extension DistortEffects {
    static let shape3d = EffectDef(
        "shape3d", "3D Shape", .distort,
        about: "Wraps the picture around a turning ball, can or cube with light and shadow. Words run around it in a ring, front and back.",
        tags: ["sphere", "ball", "globe", "planet", "cylinder", "can", "cube", "box", "dice", "rotate", "spin", "ring", "3d", "orbit", "360"],
        params: [
            .choice("shape", "Shape", "ball", [("ball", "Ball"), ("can", "Can"), ("cube", "Cube")], "What the picture is wrapped around"),
            .percent("size", "Size", 78, 5...400, "How large the shape is, compared with the frame", slider: 20...150),
            .angle("turn", "Turn", 0, "Where it is turned to; keyframe it for moves of your own", -36000...36000),
            .angle("spin", "Spin", 36, "How far it turns by itself in a second", -3600...3600),
            .angle("tilt", "Tilt", 16, "Leans it towards the viewer or away", -90...90),
            .percent("light", "Light", 70, 0...100, "Shine and shadow; 0 is flat"),
            .choice("behind", "Behind", "blur", [("blur", "Blurred Picture"), ("clear", "Clear"), ("color", "One Color")], "What is seen around it. Titles always stay clear"),
            .color("color", "Color", "#15161C", "The color behind it").when("behind", "color"),
            .spot("center", "Center", 50, 50, "Where it floats"),
        ],
        presets: [
            EffectPreset("Little World", ["size": 60, "spin": 22, "tilt": 24, "light": 100, "behind": "color", "color": "#05060C"]),
            EffectPreset("Turning Cube", ["shape": "cube", "size": 74, "spin": 45, "tilt": 22]),
            EffectPreset("Advertising Column", ["shape": "can", "size": 84, "tilt": 5, "spin": 30]),
            EffectPreset("Word Ring", ["shape": "can", "size": 92, "tilt": 26, "spin": -50, "light": 45, "behind": "clear"]),
            EffectPreset("Close Orbit", ["size": 230, "spin": 12, "tilt": -24, "light": 85, "center": .point(Vec2(50, 125))]),
        ],
        passes: [.blur(scale: 0.125, input: -1) { _ in 60 }, .run("effect")],
        animated: true, still: { $0["spin"] == 0 },
        margin: { min($0["size"] * 8, 1000) },
        shader: bends + """
        struct Hit { float2 uv; float3 n; float depth; float face; }; // face: 0 the picture, 1 the end of a can or cube, -1 nothing
        // Where a ray meets the shape for the first or the last time. Shapes are about two wide around the middle.
        static Hit meet(float3 o, float3 d, int shape, float2 half_, bool back, bool open) {
          Hit h; h.face = -1.0; h.uv = 0.0; h.n = float3(0, 0, 1); h.depth = 0.0;
          if (shape == 0) {
            float b = dot(o, d), q = b * b - dot(o, o) + 1.0; if (q < 0.0) return h;
            h.depth = back ? -b + sqrt(q) : -b - sqrt(q); h.n = o + d * h.depth; h.face = 0.0;
            h.uv = float2(atan2(h.n.x, h.n.z) / PI + 0.5, 0.5 - asin(clamp(h.n.y, -1.0, 1.0)) / PI * 1.12); return h;
          }
          if (shape == 1) {
            float a = dot(d.xz, d.xz), b = dot(o.xz, d.xz), q = b * b - a * (dot(o.xz, o.xz) - 1.0);
            if (q > 0.0) {
              float t = (back ? -b + sqrt(q) : -b - sqrt(q)) / a; float3 v = o + d * t;
              if (abs(v.y) <= half_.y) { h.depth = t; h.n = float3(v.x, 0.0, v.z); h.face = 0.0; h.uv = float2(atan2(v.x, v.z) / PI + 0.5, 0.5 - 0.5 * v.y / half_.y); return h; }
            }
            if (open) return h;
            float side = (d.y < 0.0) != back ? 1.0 : -1.0, t = (side * half_.y - o.y) / d.y; float3 v = o + d * t; if (dot(v.xz, v.xz) > 1.0) return h;
            h.depth = t; h.n = float3(0.0, side, 0.0); h.face = 1.0; h.uv = 0.5 + 0.5 * v.xz; return h;
          }
          float3 r = float3(half_.x, half_.y, half_.x), k = 1.0 / d, a = (-r - o) * k, b = (r - o) * k, lo = min(a, b), hi = max(a, b);
          float in_ = max3(lo.x, lo.y, lo.z), out = min3(hi.x, hi.y, hi.z); if (in_ > out) return h;
          float t = back ? out : in_; float3 v = o + d * t, w = abs(v / r); h.depth = t;
          if (w.y > w.x && w.y > w.z) { h.n = float3(0.0, sign(v.y), 0.0); h.face = 1.0; h.uv = 0.5 + 0.5 * v.xz / half_.x; }
          else if (w.x > w.z) { h.n = float3(sign(v.x), 0.0, 0.0); h.face = 0.0; h.uv = float2(0.5 - 0.5 * v.z * h.n.x / half_.x, 0.5 - 0.5 * v.y / half_.y); }
          else { h.n = float3(0.0, 0.0, sign(v.z)); h.face = 0.0; h.uv = float2(0.5 + 0.5 * v.x * h.n.z / half_.x, 0.5 - 0.5 * v.y / half_.y); }
          return h;
        }
        static float3 swing(float3 v, float tilt, float turned) { v.yz = turn(v.yz, tilt); v.xz = turn(v.xz, turned); return v; }
        float4 effect(FX fx, P p) {
          bool words = loose(fx); if (framed(fx)) return fx.src();
          float turned = p.turn + p.spin * fx.time, wide = fx.aspect;
          // The four sides of a cube and the front of a can are as wide as the picture.
          float2 half_ = float2(1.0, (p.shape == 1 ? PI * 0.5 : 1.0) / wide); if (p.shape == 1) half_.y = min(half_.y, 1.6);
          // At 100 % the shape just fits into the frame, whichever side of it touches first. A ring of words may be as wide as the frame.
          float2 room_ = p.shape == 0 ? float2(1.02) : p.shape == 1 ? float2(1.02, half_.y + 0.1) : float2(1.26, half_.y + 0.42); if (words) room_.y = min(room_.y, 1.0);
          float scale = 0.5 * p.size * min(wide / room_.x, 1.0 / room_.y); const float far = 4.2;
          float4 sum = 0.0; const int n = 8; float3 toLight = normalize(float3(-0.55, 0.75, 0.75));
          for (int i = 0; i < n; i++) {
            float2 jitter = float2(float(i) + 0.5, float((i * 3) % n) + 0.5) / float(n) - 0.5;
            float2 q = (fx.pos + jitter - p.center * fx.size) / fx.size.y / scale; float3 d = normalize(float3(q.x, -q.y, -far));
            float3 o2 = swing(float3(0.0, 0.0, far), -p.tilt, turned), d2 = swing(d, -p.tilt, turned); float4 c = 0.0;
            for (int s = 0; s < 2; s++) {
              Hit h = meet(o2, d2, p.shape, half_, s == 1, words); if (h.face < 0.0) { if (words) continue; break; }
              // Around half of a ball or can goes the picture, then its mirror image, so that there is no seam; words come twice instead.
              // A word on the back of a cube is turned around to stay readable: the change happens where that side is seen edge-on.
              float2 uv = h.uv; if (s == 1 && p.shape == 2) uv.x = 1.0 - uv.x;
              float4 v = h.face > 0.5 ? (words ? float4(0.0) : fx.pass(0, uv)) : fx.src(fx.wrap(uv, words ? 3 : 2), words ? 0 : 1); if (!words) v.a = 1.0;
              // Light in the room, not on the shape: it stays where it is while the shape turns.
              float3 normal = h.n; normal.xz = turn(normal.xz, -turned); normal.yz = turn(normal.yz, p.tilt); if (s == 1) normal = -normal;
              float lit = dot(normal, toLight), gloss = pow(max(dot(normalize(toLight - d), normal), 0.0), 46.0), rim_ = pow(1.0 - saturate(dot(normal, -d)), 3.0);
              float3 rgb = plain(v) * mix(1.0, 0.30 + 0.95 * smoothstep(-0.35, 1.0, lit), p.light); rgb += (gloss * 0.42 + rim_ * 0.10 * saturate(lit + 0.4)) * p.light * (words ? 0.4 : 1.0);
              if (s == 1) rgb *= mix(1.0, 0.45, 0.4 + 0.6 * p.light);
              c += premul(clamp(rgb, 0.0, 1.0), v.a) * (1.0 - c.a); if (c.a > 0.99) break;
            }
            sum += c;
          }
          sum /= float(n); if (words || p.behind == 1) return sum;
          float2 q = (fx.pos - p.center * fx.size) / fx.size.y / scale - float2(0.06, 0.16); float shade = 1.0 - 0.5 * p.light * exp(-2.2 * max(dot(q, q) - 0.45, 0.0));
          float3 rest = p.behind == 2 ? p.color.rgb : plain(fx.pass(0, fx.uv)) * 0.62; return sum + float4(rest * shade, 1.0) * (1.0 - sum.a);
        }
        """)
}
