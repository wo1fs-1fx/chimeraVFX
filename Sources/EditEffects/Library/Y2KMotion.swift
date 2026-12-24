import EditCore

/// Small pictures on the move: the bouncing logo of idle screens, and the copies a hung program leaves behind.
extension Y2KEffects {
    static let bouncingLogo = EffectDef(
        "bouncingLogo", "Bouncing Logo", .y2k,
        about: "The clip or word shrinks and drifts from edge to edge like the logo on an idle disc player, with a new color at every bounce. You choose the second in which it hits the corner exactly.",
        tags: ["screensaver", "screen saver", "dvd logo", "disc player", "bounce", "idle", "corner hit", "logo", "meme", "float", "y2k", "2000s", "bouncing", "dvd", "screen savers", "standby"],
        params: [
            .percent("size", "Size", 36, 5...100, "How large the clip or word is while it travels", slider: 10...80),
            .px("speed", "Speed", 330, 0...4000, "How far it flies in a second", slider: 60...1200),
            .angle("angle", "Direction", 38, "0 only goes sideways, 90 only up and down"),
            .number("corner", "Corner Hit At", 4, 0...600, .seconds, "The second in which it lands exactly in the corner", slider: 0...20),
            .percent("tint", "New Colors", 100, 0...100, "How far each bounce recolors it; 0 keeps its own colors"),
            .choice("colors", "Color Set", "bright", [("bright", "Bright"), ("neon", "Neon"), ("pastel", "Pastel")], "The colors it goes through").when("tint", over: 0),
            .toggle("black", "Black Screen", false, "Covers what lies below with black, as on an idle television"),
        ],
        presets: [
            EffectPreset("Own Colors", ["tint": 0]),
            EffectPreset("Tiny and Fast", ["size": 16, "speed": 900, "colors": "neon"]),
            EffectPreset("Slow Giant", ["size": 62, "speed": 120, "colors": "pastel"]),
            EffectPreset("Up and Down", ["angle": 90, "speed": 500, "size": 45]),
        ],
        passes: [.blur { max(0, 90 / max($0["size"], 5) - 0.9) }, .run("rows", scale: 0.25), .run("extent", scale: 0.25), .run("fly")],
        animated: true, still: { $0["speed"] == 0 }, stage: .title, poster: 2.2, showcase: ["black": true],
        shader: """
        static int cellOf(FX fx, int wide) { int2 t = int2(floor(fx.map(fx.uv) * floor(fx.size / fx.padS * 0.25 + 0.5))); return t.x + t.y * wide; }
        constant int ROWS = 160;
        // Where there is something to see in one row of the picture, and how bright it gets.
        float4 rows(FX fx, P p) {
          int n = cellOf(fx, int(floor(fx.size.x / fx.padS.x * 0.25 + 0.5))); if (n >= ROWS) return 0.0;
          float lo = 1.0, hi = 0.0, top = 0.0, y = (float(n) + 0.5) / float(ROWS);
          for (int i = 0; i < 240; i++) { float x = (float(i) + 0.5) / 240.0; float4 c = fx.src(float2(x, y)); if (c.a < 0.1) continue; lo = min(lo, x); hi = max(hi, x); top = max(top, max3(c.r, c.g, c.b) / c.a); }
          return float4(lo, hi, top, 1.0);
        }
        // The box around all of it, so that the letters touch the edges and not the empty space around them. Second cell: the brightest light.
        float4 extent(FX fx, P p) {
          int wide = int(fx.prevT.get_width()), n = cellOf(fx, wide); if (n > 1) return 0.0;
          float4 b = float4(1.0, 1.0, 0.0, 0.0); float top = 0.0;
          for (int i = 0; i < ROWS; i++) { float4 r = fx.prevT.read(uint2(i % wide, i / wide)); if (r.y <= r.x) continue; float y = (float(i) + 0.5) / float(ROWS); b = float4(min(b.x, r.x), min(b.y, y), max(b.z, r.y), max(b.w, y)); top = max(top, r.z); }
          return n == 0 ? b : float4(top);
        }
        constant float3 sets[21] = {
          float3(0.05, 0.82, 1.0), float3(1.0, 0.25, 0.72), float3(1.0, 0.88, 0.10), float3(0.25, 0.92, 0.36), float3(1.0, 0.50, 0.10), float3(0.42, 0.45, 1.0), float3(1.0, 0.24, 0.24),
          float3(0.0, 1.0, 0.95), float3(1.0, 0.0, 0.85), float3(0.75, 1.0, 0.0), float3(0.58, 0.20, 1.0), float3(1.0, 0.35, 0.0), float3(0.0, 1.0, 0.45), float3(1.0, 0.05, 0.40),
          float3(0.65, 0.87, 1.0), float3(1.0, 0.74, 0.86), float3(1.0, 0.94, 0.66), float3(0.72, 0.95, 0.76), float3(1.0, 0.80, 0.64), float3(0.80, 0.74, 1.0), float3(1.0, 0.70, 0.68) };
        float4 fly(FX fx, P p) {
          float4 b = fx.passT[2].read(uint2(0, 0)), back = p.black ? float4(0.0, 0.0, 0.0, fx.inside(fx.uv)) : float4(0.0); if (b.z <= b.x) return back;
          float2 half_ = (b.zw - b.xy) * 0.5 * fx.size * p.size, dir = abs(float2(cos(p.angle), sin(p.angle))); dir *= step(0.01, dir); float2 room = max(fx.size * 0.5 - half_, 0.0) * step(0.001, dir), way = dir * p.speed * (fx.time - p.corner);
          // One trip leads from wall to wall. All of them are counted from the corner.
          float2 trips = select(float2(0.0), way / (2.0 * max(room, 1.0)), room > 1.0), at = fx.size * 0.5 + room * (abs(fract(trips * 0.5) * 2.0 - 1.0) * 2.0 - 1.0);
          float2 rim = clamp(half_ + 1.5 * fx.px + 0.5 - abs(fx.pos - at), 0.0, 1.0); float4 s = fx.pass(0, (fx.pos - at) / (fx.size * p.size) + (b.xy + b.zw) * 0.5) * rim.x * rim.y;
          int hits = int(floor(trips.x + 0.0001) + floor(trips.y + 0.0001)); float3 own = plain(s), c = sets[p.colors * 7 + ((hits % 7) + 7) % 7] * clamp(max3(own.r, own.g, own.b) / max(fx.passT[2].read(uint2(1, 0)).r, 0.02), 0.0, 1.0);
          return over(premul(mix(own, c, p.tint), s.a), back);
        }
        """)

    static let windowTrail = EffectDef(
        "windowTrail", "Window Trail", .y2k,
        about: "The clip in the window of a frozen computer: dragged around, it leaves copy after copy behind. Also as the bouncing cards of a won card game, or as a storm of error messages.",
        tags: ["lag", "frozen window", "not responding", "error", "solitaire", "winning cards", "cascade", "copies", "crash", "webcore", "desktop", "meme", "y2k", "90s", "2000s", "windows", "popups", "message box", "virus", "dragged window", "error message", "trails", "windows of errors", "freeze", "glitched"],
        params: [
            .choice("path", "Movement", "drag", [("drag", "Dragged Around"), ("cards", "Bouncing Cards"), ("stairs", "One After Another")], "How the copies come about"),
            .percent("size", "Size", 36, 5...100, "How large the picture in the window is", slider: 10...70),
            .choice("look", "Look", "window", [("window", "Window"), ("card", "Playing Card"), ("plain", "Only the Clip")], "What surrounds the picture"),
            .text("title", "Title", "Not Responding", "Written in the title bar").when("look", "window"),
            .number("speed", "Speed", 1, 0...10, .times, "Speed of the movement", slider: 0...3),
            .number("rate", "Copies a Second", 30, 1...120, .none, "More of them stand closer together", slider: 2...60),
            .integer("copies", "Copies That Stay", 90, 0...240, "The oldest ones go first"),
            .choice("behind", "Behind", "desktop", [("desktop", "Empty Desktop"), ("table", "Green Table"), ("picture", "The Picture"), ("clear", "See-Through")], "What shows around the copies"),
        ],
        presets: [
            EffectPreset("Winning Cards", ["path": "cards", "look": "card", "size": 17, "rate": 40, "copies": 240, "behind": "table"]),
            EffectPreset("Error Storm", ["path": "stairs", "size": 24, "rate": 9, "copies": 240, "title": "Error"]),
            EffectPreset("Dragged Photo", ["look": "card", "size": 30, "rate": 14, "behind": "picture"]),
            EffectPreset("Trail of Words", ["look": "plain", "size": 50, "rate": 18, "copies": 40, "behind": "clear"]),
        ],
        passes: [.blur { max(0, 90 / max($0["size"], 5) - 0.9) }, .run("places", scale: 0.25), .run("desk")],
        assets: [.lines { p, _ in p.text("look") == "window" ? [.init(p.text("title"), at: Vec2(0, 0), size: 37.5, font: "Tahoma", weight: 700)] : [] }],
        animated: true, poster: 2.6,
        shader: windowParts + """
        // The window's size, in pixels of the old screen. The picture stands at `inset`.
        static float2 whole(FX fx, P p, float u) { return round(fx.size * p.size / u) + (p.look == 0 ? float2(8.0, 30.0) : (p.look == 1 ? float2(10.0) : float2(0.0))); }
        // Its middle at a moment, as a share of the room it has: -1 to 1.
        static float2 drag(float t) { float s = t * 1.15 + 0.35 * sin(t * 1.7) + 5.2; return float2(0.72 * sin(1.31 * s) + 0.24 * sin(3.4 * s + 1.0), 0.70 * sin(1.93 * s + 1.4) + 0.26 * sin(4.1 * s)); }
        static float2 cards(float t, float seed) {
          float each = 1.55, j = floor(t / each), s = t - j * each, fall = 0.36, g = 2.0 / (fall * fall), v = g * fall; float3 h = hash31(j + seed + 3.0);
          float x = -0.9 + 0.6 * fmod(j, 4.0) + (h.x < 0.5 ? -1.0 : 1.0) * (0.75 + 1.6 * h.y) * s, y = 0.5 * g * s * s; if (s < fall) return float2(x, y * 2.0 - 1.0);
          s -= fall; v *= 0.70 + 0.16 * h.z; for (int i = 0; i < 12 && s > 2.0 * v / g; i++) { s -= 2.0 * v / g; v *= 0.70 + 0.16 * h.z; }
          return float2(x, 1.0 - 2.0 * (v * s - 0.5 * g * s * s));
        }
        // The places of the copies, the newest first: left and top edge, and whether there is one.
        float4 places(FX fx, P p) {
          float2 size = floor(fx.size / fx.padS * 0.25 + 0.5); int2 c = int2(floor(fx.map(fx.uv) * size)); int i = c.x + c.y * int(size.x); if (i > p.copies) return 0.0;
          float u = 3.0 * fx.px, now = floor(fx.time * p.rate + 1e-3), k = now - float(max(i - 1, 0)); if (k < 0.0) return 0.0;
          float2 win = whole(fx, p, u) * u, at; float t = i == 0 ? fx.time : k / p.rate;
          if (p.path == 2) { // down the screen in steps, then a little further right
            float2 room = max(fx.size - win, 1.0), step_ = float2(17.0, 22.0) * u; float per = max(floor(room.y / step_.y), 2.0), line = floor(k / per), wide = max(room.x - per * step_.x, 40.0 * u);
            at = float2(fmod(line * 61.0 * u, wide), 0.0) + fmod(k, per) * step_;
          } else {
            float2 q = p.path == 0 ? drag(t * p.speed) : cards(t * p.speed, fmod(fx.seed, 97.0)); float2 room = p.path == 0 ? max(fx.size - win * 0.6, 0.0) : fx.size - win;
            at = fx.size * 0.5 + q * room * 0.5 - win * 0.5;
          }
          return float4(p.look == 2 ? at : round(at / u) * u, 1.0, 1.0);
        }
        // Words get a dark edge, or many of them would melt into one.
        static float4 bare(FX fx, float2 at, float2 e) {
          float4 s = fx.pass(0, at); if (s.a < 0.01) return 0.0;
          float in_ = min(min(fx.pass(0, at + e).a, fx.pass(0, at - e).a), min(fx.pass(0, at + e * float2(1, -1)).a, fx.pass(0, at - e * float2(1, -1)).a)); return float4(s.rgb * mix(0.22, 1.0, clamp(in_ / s.a, 0.0, 1.0)), s.a);
        }
        static float4 window(FX fx, P p, float2 q, float2 win, float u) {
          if (p.look == 1) {
            float d = soft(q, float4(0.0, 0.0, win), 4.0); float4 s = fx.pass(0, (q - 5.0) / (win - 10.0)); float in_ = box(q, float4(5.0, 5.0, win - 5.0), u);
            float3 c = mix(float3(1.0), s.rgb + (1.0 - s.a), in_); c = mix(c, float3(0.08), clamp((d + 1.0) * u + 0.5, 0.0, 1.0)); return float4(c, 1.0) * edge(d * u);
          }
          float4 body = float4(0.0, 0.0, win), view = float4(4.0, 26.0, win.x - 4.0, win.y - 4.0); float3 face = 0.755, c = relief(float3(0.0), face, q, body, u, false);
          c = mix(c, mix(float3(0.02, 0.05, 0.50), float3(0.10, 0.55, 0.86), clamp(q.x / win.x, 0.0, 1.0)), box(q, float4(4.0, 4.0, win.x - 4.0, 22.0), u));
          c = mix(c, float3(1.0), words(fx, q, float2(8.0, 13.2), float2(0.0, 0.6 * 12.5 * u), float4(4.0, 1.0, win.x - 24.0, 23.0), u));
          float4 b = float4(win.x - 22.0, 6.0, win.x - 6.0, 20.0); c = relief(c, face, q, b, u, false); c = mix(c, float3(0.05), edge(mark(2, q - float2(win.x - 14.5, 12.5)) * u));
          float4 s = fx.pass(0, (q - view.xy) / (view.zw - view.xy)); c = mix(c, s.rgb + (1.0 - s.a) * 0.02, box(q, view, u));
          return float4(c, 1.0);
        }
        float4 desk(FX fx, P p) {
          texture2d<float> t = fx.passT[1]; int wide = int(t.get_width()); float u = 3.0 * fx.px; float2 win = whole(fx, p, u); float4 sum = 0.0;
          for (int i = 0; i <= p.copies; i++) {
            float4 at = t.read(uint2(i % wide, i / wide)); if (at.z < 0.5) break;
            float2 q = (fx.pos - at.xy) / u; if (any(q < 0.0) || any(q > win)) continue;
            sum += (p.look == 2 ? bare(fx, q / win, 0.7 / win) : window(fx, p, q, win, u)) * (1.0 - sum.a); if (sum.a > 0.995) break;
          }
          float2 v = fx.uv - 0.5; float4 back = p.behind == 0 ? float4(0.18, 0.545, 0.545, 1.0) : (p.behind == 1 ? float4(float3(0.03, 0.42, 0.20) * (1.0 - 0.7 * dot(v, v)), 1.0) : (p.behind == 2 ? fx.src() : float4(0.0)));
          return over(sum, back) * (p.behind == 3 ? 1.0 : fx.inside(fx.uv));
        }
        """)
}
