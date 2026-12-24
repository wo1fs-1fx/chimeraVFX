import EditCore

/// Frames that put the picture into a thing: the screen of a phone or a laptop, a heart, a flower.
enum FrameObjects {
    static let all: [EffectDef] = [deviceFrame, shapeFrame]

    /// Metal that they share.
    private static let kit = PaperEffects.paper + """
    // The picture behind a window: as large as it can be while it still fills it, times `closer`. `at` is counted in pixels from the window's middle.
    static float4 seen(FX fx, float2 at, float2 win, float2 focus, float closer) {
      float zoom = max(win.x / fx.size.x, win.y / fx.size.y) * 2.0 * max(closer, 0.05); float2 most = max(fx.size * 0.5 - win / zoom, 0.0);
      float2 uv = (clamp((focus - 0.5) * fx.size, -most, most) + at / zoom) / fx.size + 0.5, e = 0.25 / zoom / fx.size; // the four look at one pixel's worth of the picture
      return (fx.src(uv + e, 1) + fx.src(uv - e, 1) + fx.src(uv + float2(e.x, -e.y), 1) + fx.src(uv + float2(-e.x, e.y), 1)) * 0.25;
    }
    """

    static let deviceFrame = EffectDef(
        "deviceFrame", "Phone and Screens", .frame,
        about: "Shows the picture on a modern phone, tablet, laptop or in a browser window, for app demos, product videos and screen recordings.",
        tags: ["mockup", "phone frame", "device", "smartphone", "mobile", "laptop", "computer", "tablet", "browser", "website", "app", "screen recording", "product demo", "monitor"],
        params: [
            .choice("device", "Device", "phone", [("phone", "Phone"), ("lying", "Phone, Lying"), ("tablet", "Tablet"), ("laptop", "Laptop"), ("browser", "Browser Window")], "The upright phone suits tall video, all others suit wide video"),
            .percent("size", "Size", 90, 10...200, "How much of the frame it takes", slider: 30...120),
            .angle("tilt", "Tilt", 0, "How crooked it stands", -180...180),
            .spot("focus", "Show", 50, 50, "The part of the picture on the screen, where it doesn't fit as a whole").when("device", "phone", "lying", "tablet", "laptop"),
            .text("address", "Address", "www.my-website.com", "Written in the bar at the top").when("device", "browser"),
            .color("body", "Device Color", "#2A2B31", "The metal, or the bar of the browser"),
            .percent("gloss", "Reflection", 25, 0...100, "Light on the glass").when("device", "phone", "lying", "tablet", "laptop"),
            .percent("shadow", "Shadow", 60, 0...100, "Lifts it off what is behind it"),
            .choice("behind", "Behind", "picture", [("picture", "Blurred Picture"), ("light", "Bright Studio"), ("dark", "Dark Studio"), ("clear", "See-Through")], "See-Through shows the clip below"),
        ],
        presets: [
            EffectPreset("Laptop, Bright Studio", ["device": "laptop", "behind": "light", "body": "#C4C6CC", "size": 92]),
            EffectPreset("Browser Window", ["device": "browser", "behind": "light", "body": "#F3F4F7", "size": 84]),
            EffectPreset("Lying Phone", ["device": "lying", "behind": "dark", "size": 84, "body": "#6E7280"]),
            EffectPreset("Silver Tablet", ["device": "tablet", "behind": "picture", "body": "#D5D7DC", "tilt": -4, "size": 86]),
            EffectPreset("Only the Phone", ["behind": "clear", "size": 97, "gloss": 10]),
        ],
        passes: [.blur(scale: 0.125, input: -1) { _ in 70 }, .run("effect")],
        // The address is as large as in a window that fills the frame; the shader brings it to size.
        assets: [.lines { p, _ in [.init(p.text("address"), at: Vec2(50, 50), anchor: Vec2(0.5, 0.5), size: 27, color: .white, font: "Helvetica Neue", weight: 500)] }],
        margin: { _ in 120 },
        showcase: ["focus": .point(Vec2(65, 50))],
        shader: kit + """
        // A device at one place: its body, the way from the middle of the screen, half the screen's size, the distances to the screen and to what is
        // cut out of it, and to the thing as a whole, for its shadow.
        struct Look { float4 body; float2 at, win; float screen, hole, whole; };
        // Metal in the light from the top left; n is the way its surface looks.
        static float3 alloy(float3 color, float2 n) { float k = 0.5 - 0.5 * dot(n, float2(0.5, 0.87)); return color * (0.55 + 0.7 * k) + 0.16 * k * k * k; }
        static float3 lens(float2 q, float r) { return float3(0.05, 0.06, 0.10) * cover(length(q) - r); }
        // A flat device: a rim of metal, a black border, the screen.
        static Look slab(P p, float2 q, float2 half_, float r, float rim, float border, float round_) {
          Look k; float d = card(q, half_, r, round_), glass = card(q, half_ - rim, max(r - rim, 0.0), round_);
          float2 n = normalize(float2(card(q + float2(1.0, 0.0), half_, r, round_), card(q + float2(0.0, 1.0), half_, r, round_)) - d + 1e-5);
          float3 m = alloy(p.body.rgb, n) + 0.12 * smoothstep(1.4, 0.0, abs(d + rim * 0.5) / max(rim * 0.35, 0.5)); // a fine highlight runs along it
          k.body = float4(clamp(mix(m, float3(0.012, 0.012, 0.015), cover(glass)), 0.0, 1.0), 1.0) * cover(d);
          k.win = half_ - rim - border; k.screen = card(q, k.win, max(r - rim - border, 0.0), round_); k.at = q; k.hole = 1e4; k.whole = d; return k;
        }
        // Lying ones are drawn upright, a quarter turn away.
        static Look phone(P p, float2 q, float2 box, bool lying) {
          float H = lying ? min(box.x, box.y / 0.49) : min(box.y, box.x / 0.49); float2 b = lying ? float2(-q.y, q.x) : q, half_ = float2(0.243, 0.5) * H;
          Look k = slab(p, b, half_, 0.078 * H, 0.0062 * H, 0.0105 * H, 0.5);
          // Its buttons: a long one at the right, a short one and two for the volume at the left.
          float side = b.x > 0.0 ? 1.0 : -1.0, keys; float2 s = float2(abs(b.x) - half_.x, b.y), thick = float2(0.0042, 0.0) * H;
          if (side > 0.0) keys = card(s + float2(0.0, 0.135 * H), thick + float2(0.0, 0.046 * H), 0.002 * H, 0.0);
          else keys = min(card(s + float2(0.0, 0.255 * H), thick + float2(0.0, 0.015 * H), 0.002 * H, 0.0), card(float2(s.x, abs(s.y + 0.148 * H) - 0.036 * H), thick + float2(0.0, 0.028 * H), 0.002 * H, 0.0));
          k.body = over(k.body, float4(alloy(p.body.rgb, float2(side, 0.0)) * 0.85, 1.0) * cover(keys));
          k.hole = card(b + float2(0.0, 0.4615 * H), float2(0.0425, 0.0122) * H, 0.0122 * H, 0.0); // the camera
          k.at = q; if (lying) k.win = k.win.yx; return k;
        }
        static Look tablet(P p, float2 q, float2 box, bool lying) {
          float H = lying ? min(box.x, box.y / 0.75) : min(box.y, box.x / 0.75); float2 b = lying ? float2(-q.y, q.x) : q;
          Look k = slab(p, b, float2(0.375, 0.5) * H, 0.040 * H, 0.0045 * H, 0.0235 * H, 0.3); k.body.rgb += lens(b + float2(0.0, 0.4835 * H), 0.0042 * H);
          k.at = q; if (lying) k.win = k.win.yx; return k;
        }
        static Look laptop(P p, float2 q, float2 box) {
          float H = min(box.y / 1.05, box.x / 1.88); q.y += 0.024 * H; float2 half_ = float2(0.80, 0.5) * H; // of the lid
          Look k = slab(p, q, half_, 0.032 * H, 0.004 * H, 0.020 * H, 0.2); k.body.rgb += lens(q + float2(0.0, 0.4875 * H), 0.0034 * H); k.win.y -= 0.004 * H; k.screen = card(q, k.win, 0.006 * H, 0.0);
          // It stands on a base that is wider, with round corners only below and a dip to open it.
          float2 h = float2(0.94, 0.0235) * H, b = q - float2(0.0, half_.y + h.y - 0.006 * H); float d = max(-b.y - h.y, card(b + float2(0.0, h.y), float2(h.x, h.y * 2.0), h.y * 1.35, 0.0));
          float y = clamp(b.y / h.y * 0.5 + 0.5, 0.0, 1.0), dip = card(b + float2(0.0, h.y), float2(0.125, 0.0125) * H, 0.010 * H, 0.0);
          // Seen from the front: a bright upper edge, darker towards the table, with soft reflections at both ends.
          float3 m = p.body.rgb * (1.08 - 0.62 * y * y) + 0.15 * smoothstep(0.16, 0.0, y) + 0.10 * exp(-pow((abs(b.x) - 0.80 * H) / (0.05 * H), 2.0)) * (1.0 - y); m *= 1.0 - (0.18 + 0.27 * y) * cover(dip);
          k.body = over(float4(clamp(m, 0.0, 1.0), 1.0) * cover(d), k.body); if (q.y > half_.y - 0.006 * H) k.screen = 1e4;
          k.whole = min(k.whole + 14.0, (length((q - float2(0.0, 0.549 * H)) / float2(0.95, 0.05)) - H) * 0.05); return k; // most of its shadow lies on the table
        }
        // A window as wide as the picture, with a bar on top.
        static Look browser(FX fx, P p, float2 q, float2 box) {
          float bar = 0.046 * max(1.0, 0.9 / fx.aspect + 0.5), W = min(box.x, box.y / (1.0 / fx.aspect + bar)), top = bar * W;
          Look k; k.win = float2(0.5, 0.5 / fx.aspect) * W; float2 half_ = k.win + float2(0.0, top * 0.5); k.at = q - float2(0.0, top * 0.5); k.hole = 1e4; k.whole = card(q, half_, 0.011 * W, 0.3); k.screen = max(k.whole, -k.at.y - k.win.y);
          bool bright = luma(p.body.rgb) > 0.5; float3 ink = bright ? float3(0.20, 0.21, 0.25) : float3(0.88, 0.89, 0.93); float2 b = q + float2(half_.x, half_.y - top * 0.5), m = float2(q.x, b.y); // from its left end, and from its middle
          float3 c = p.body.rgb * (1.0 - 0.05 * clamp(b.y / top + 0.5, 0.0, 1.0)); float line = max(fx.px, 1.0); c = mix(c, ink, 0.14 * min(fx.px, 1.0) * cover(abs(b.y - top * 0.5 + line * 0.5) - line * 0.5));
          const float3 dots[3] = { float3(0.98, 0.38, 0.35), float3(0.98, 0.75, 0.25), float3(0.25, 0.78, 0.38) };
          for (int i = 0; i < 3; i++) c = mix(c, dots[i], cover(length(b - float2((0.5 + 0.44 * float(i)) * top, 0.0)) - 0.125 * top));
          for (int i = 0; i < 2; i++) { // back, and forward, which is still pale
            float2 a = b - float2((2.05 + 0.52 * float(i)) * top, 0.0), tip = float2(-0.10 * top, 0.0), end = float2(0.07, 0.17) * top; if (i == 1) a.x = -a.x; a.y = abs(a.y);
            c = mix(c, ink, (i == 0 ? 0.75 : 0.35) * cover(sdSegment(a, tip, end) - 0.032 * top));
          }
          float2 field = float2(min(0.21 * W, 0.5 * W - 3.4 * top), 0.30 * top); c = mix(c, bright ? c * 0.91 : c + 0.07, cover(card(m, field, 0.17 * top, 0.0)));
          float text = fx.aux(0, 0.5 + m / fx.size * (27.0 * fx.px / (0.33 * top))).a * step(abs(m.x), field.x - 0.2 * top) * step(abs(m.y), field.y);
          k.body = float4(clamp(mix(c, ink, 0.9 * text), 0.0, 1.0), 1.0) * cover(k.whole); return k;
        }
        static Look look(FX fx, P p, float2 q) {
          float2 box = fx.size * p.size; bool wide = fx.size.x > fx.size.y;
          return p.device_ < 2 ? phone(p, q, box, p.device_ == 1) : (p.device_ == 2 ? tablet(p, q, box, wide) : (p.device_ == 3 ? laptop(p, q, box) : browser(fx, p, q, box)));
        }
        float4 effect(FX fx, P p) {
          if (loose(fx)) return fx.src(); // a title is no picture for a screen
          float2 q = turn(fx.pos - fx.size * 0.5, -p.tilt), room_ = (fx.uv - 0.5) * float2(1.1, 1.0) + float2(0.0, 0.14); float u = fx.px; Look k = look(fx, p, q);
          float3 v = plain(seen(fx, k.at, k.win, p.device_ == 4 ? float2(0.5) : p.focus, 1.0));
          // The light of a window runs across the glass.
          float ray = dot(k.at, float2(0.62, 0.78)) / max(k.win.x, k.win.y), light = 0.5 * smoothstep(0.35, -1.05, ray) + 0.5 * smoothstep(-0.62, -0.60, ray) * smoothstep(-0.20, -0.22, ray);
          if (p.device_ < 4) v += (1.0 - v) * light * p.gloss * 0.34;
          float4 c = over(float4(mix(v, float3(0.008), cover(k.hole)), 1.0) * cover(k.screen), k.body), back = 0.0;
          if (!fx.margin) {
            if (p.behind == 0) back = float4(saturateColor(plain(fx.pass(0, (fx.uv - 0.5) * 0.8 + 0.5)), 1.1) * 0.58, 1.0);
            if (p.behind == 1) back = float4(mix(float3(0.955, 0.958, 0.97), float3(0.80, 0.81, 0.85), smoothstep(0.1, 0.95, length(room_))), 1.0);
            if (p.behind == 2) back = float4(mix(float3(0.185, 0.19, 0.22), float3(0.035, 0.036, 0.045), smoothstep(0.0, 0.8, length(room_))), 1.0);
          }
          // The shadow: dark and tight close to the device, faint and wide around it.
          float d = look(fx, p, p.device_ == 3 ? q : q - turn(float2(0.0, 22.0) * u, -p.tilt)).whole + 6.0 * u;
          float shade = p.shadow * (0.55 * fall(d, 16.0 * u) + 0.45 * fall(d - 10.0 * u, 62.0 * u)) * (p.behind == 1 ? 0.62 : 0.9);
          return over(c, over(float4(0.0, 0.0, 0.02, 1.0) * shade, back));
        }
        """)

    static let shapeFrame = EffectDef(
        "shapeFrame", "Shape Cutout", .frame,
        about: "Cuts the picture out as a circle, heart, star, flower, arch or cloud with a border and a shadow, for facecams, cute edits and scrapbooks.",
        tags: ["mask", "shape mask", "circle", "heart", "star", "flower", "cloud", "arch", "blob", "hexagon", "facecam", "webcam", "picture in picture", "pip", "sticker", "crop", "cute", "inset", "round", "video shape"],
        params: [
            .choice("shape", "Shape", "circle", [("circle", "Circle"), ("heart", "Heart"), ("star", "Star"), ("flower", "Flower"), ("arch", "Arch"), ("cloud", "Cloud"), ("hexagon", "Hexagon"), ("blob", "Moving Blob")], "What the picture is cut into"),
            .percent("size", "Size", 86, 5...300, "Its height in the frame", slider: 20...150),
            .spot("focus", "Show", 50, 50, "The part of the picture that is in the shape"),
            .percent("zoom", "Zoom", 100, 100...600, "Goes closer to that part", slider: 100...300),
            .angle("turn", "Turn", 0, "Turns the shape, not the picture", -180...180).when("shape", "heart", "star", "flower", "arch", "cloud", "hexagon", "blob"),
            .px("border", "Border", 14, 0...300, "The line around it", slider: 0...60),
            .color("color", "Border Color", "#FFFFFF", "The color of the line around it"),
            .percent("shadow", "Shadow", 45, 0...100, "Lifts it off what is behind"),
            .color("back", "Background", "#F4C9D6", "Clear shows the clip below"),
        ],
        presets: [
            EffectPreset("Facecam", ["back": "#00000000", "border": 10, "size": 92, "shadow": 55]),
            EffectPreset("Love", ["shape": "heart", "back": "#FF5C8A", "border": 18, "size": 94, "turn": -6]),
            EffectPreset("Flower Power", ["shape": "flower", "back": "#FFD23F", "border": 20, "color": "#FF7A2E"]),
            EffectPreset("Archway", ["shape": "arch", "back": "#C9D3BE", "border": 0, "size": 88, "shadow": 25]),
            EffectPreset("Daydream", ["shape": "cloud", "back": "#9CD3F2", "border": 16, "size": 96]),
            EffectPreset("Superstar", ["shape": "star", "back": "#3B2A86", "color": "#FFD84A", "border": 16, "size": 96, "turn": 8]),
            EffectPreset("Liquid", ["shape": "blob", "back": "#1C1B22", "border": 0, "size": 92, "shadow": 0]),
        ],
        animated: true, still: { $0.text("shape") != "blob" },
        margin: { _ in 90 },
        showcase: ["focus": .point(Vec2(60, 50))],
        shader: kit + """
        // The distance to a shape that is about 1 high (y down), below 0 inside.
        static float shape_(int kind, float2 q, float t) {
          if (kind == 1) return (sdHeart(q * 1.25 - float2(0.0, 0.052)) - 0.035) / 1.25;
          if (kind == 2) return sdStar(q - float2(0.0, 0.03), 0.47, 5, 0.62) - 0.05;
          if (kind == 3) {
            // One of eight petals, from its middle. Behind the corner where it meets the next one, that corner is the nearest edge: so a border keeps its width there.
            const float step_ = TAU / 8.0; const float2 corner = float2(-0.0051, 0.1449); float f = abs(fmod(atan2(q.y, q.x) + TAU + step_ * 0.5, step_) - step_ * 0.5);
            float2 v = float2(cos(f), sin(f)) * length(q) - float2(0.355, 0.0); return corner.x * v.y > corner.y * v.x ? -length(v - corner) : length(v) - 0.145;
          }
          if (kind == 4) return q.y < -0.14 ? length(q + float2(0.0, 0.14)) - 0.36 : sdBox(q + float2(0.0, 0.5), float2(0.36, 1.0), 0.025);
          if (kind == 5) {
            // Round pieces on a flat bottom: middle, radius, and which part of the rim shows (a direction, and the cosine of the angle to both sides).
            // Inside, the nearest edge is on such a part, on the bottom, or at a corner where two pieces meet.
            const float4 piece[6] = { float4(-0.45, 0.24, 0.17, 0.344), float4(-0.36, 0.10, 0.20, 0.742), float4(-0.12, -0.10, 0.27, 0.288), float4(0.20, -0.02, 0.25, 0.584), float4(0.42, 0.14, 0.18, 0.729), float4(0.45, 0.24, 0.17, 0.510) };
            const float2 way[6] = { float2(-0.939, 0.344), float2(-0.775, -0.632), float2(-0.296, -0.955), float2(0.525, -0.851), float2(0.795, -0.607), float2(0.860, 0.510) };
            const float2 corner[5] = { float2(-0.5597, 0.1102), float2(-0.3900, -0.0977), float2(0.1040, -0.2508), float2(0.4494, -0.0376), float2(0.5991, 0.1583) };
            float d = sdBox(q - float2(0.0, 0.24), float2(0.45, 0.17), 0.0), deep = abs(q.x) < 0.45 ? 0.41 - q.y : 1.0;
            for (int i = 0; i < 6; i++) { float2 v = q - piece[i].xy; float l = length(v); d = min(d, l - piece[i].z); if (dot(v, way[i]) > piece[i].w * l) deep = min(deep, abs(piece[i].z - l)); }
            for (int i = 0; i < 5; i++) deep = min(deep, length(q - corner[i]));
            return d < 0.0 ? -deep : d;
          }
          if (kind == 6) return sdStar(q, 0.46, 6, 1.0) - 0.04;
          if (kind == 7) {
            // Waves that run around the edge at different speeds. The slope turns the way outwards into a distance.
            float a = atan2(q.y, q.x), l = max(length(q), 1e-3), r = 0.43 + 0.038 * sin(2.0 * a + t * 0.7) + 0.030 * sin(3.0 * a - t * 0.9 + 1.7) + 0.014 * sin(5.0 * a + t * 1.3 + 4.0);
            float s = 0.076 * cos(2.0 * a + t * 0.7) + 0.090 * cos(3.0 * a - t * 0.9 + 1.7) + 0.070 * cos(5.0 * a + t * 1.3 + 4.0); return (l - r) / sqrt(1.0 + s * s / (r * r));
          }
          return length(q) - 0.5;
        }
        float4 effect(FX fx, P p) {
          if (loose(fx)) return fx.src(); // letters stay as they are
          float H = min(fx.size.y, fx.size.x / (p.shape == 5 ? 1.26 : 1.0)) * p.size, u = fx.px; float2 at = fx.pos - fx.size * 0.5, q = turn(at, -p.turn);
          float d = shape_(p.shape, q / H, fx.time) * H, wide = min(p.border, 0.3 * H); float2 low = turn(at - float2(4.0, 12.0) * u, -p.turn);
          float2 win = float2(p.shape == 5 ? 0.63 : (p.shape == 4 ? 0.37 : 0.52), 0.52) * H; if (abs(sin(p.turn)) > 0.01) win = max(win.x, win.y);
          float4 c = over(seen(fx, at, win, p.focus, p.zoom), float4(0.0)); c = wide > 0.0 ? mix(tint(p.color, 1.0) + c * (1.0 - p.color.a), c, cover(d + wide)) : c;
          float s = shape_(p.shape, low / H, fx.time) * H; float4 back = fx.margin ? float4(0.0) : tint(p.back, 1.0);
          back = over(float4(0.0, 0.0, 0.0, p.shadow * (0.45 * fall(s, 9.0 * u) + 0.40 * fall(s - 6.0 * u, 34.0 * u))), back);
          return over(c * cover(d), back);
        }
        """)
}
