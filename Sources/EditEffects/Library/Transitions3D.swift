import EditCore

/// Transitions that move the pictures in space.
enum Transitions3D {
    static let all: [EffectDef] = [cube, flip, doors, pageCurl, fold, swing, glassShatter, boxes, mosaicFlip]

    private static let perspective = ParamSpec.percent("perspective", "Perspective", 60, 0...100, "How close the viewer stands: more makes near parts larger")
    private static func shade(_ def: Double = 60, _ help: String = "Light and shadow as things turn") -> ParamSpec { .percent("shade", "Shading", def, 0...100, help) }

    /// Flat pictures in space.
    private static let space = TransitionKit.shader + """
    // A card: its middle, and the ways from there to its right and lower edge. The viewer looks along +z from (0, 0, -eye). A card at z 0
    // that is as wide and high as the frame and faces the viewer fills it exactly.
    struct Card { float3 at, right, down; };
    static float eyeAt(float perspective) { float k = 1.0 - perspective; return 0.95 + 5.0 * k * k; }
    // Where the line of sight through q (centered coordinates) meets a card: xy from -1 to 1 on it, z how far behind the frame,
    // w 1 when its front is seen, -1 its back, 0 when it is behind the viewer or seen edge-on.
    static float4 meet(Card c, float2 q, float eye) {
      float3 ray = float3(q, eye), o = c.at + float3(0.0, 0.0, eye), n = cross(c.right, c.down); float k = dot(n, ray);
      if (abs(k) < 1e-6) return float4(9.0, 9.0, 1e6, 0.0);
      float s = dot(n, o) / k; float3 h = ray * s - o;
      return float4(dot(h, c.right) / dot(c.right, c.right), dot(h, c.down) / dot(c.down, c.down), (s - 1.0) * eye, s > 0.03 ? sign(k) : 0.0);
    }
    static bool on(float4 h) { return max(abs(h.x), abs(h.y)) <= 1.0001 && h.w != 0.0; }
    // A solid box: where a line of sight from the viewer enters it, in the box's own directions (-1 to 1 on its surface), w how far away (large
    // when missed). turned: from the room to the box. face: which side it is, as a direction of the box.
    static float4 strike(float3 ray, float eye, float3 at, float3 half_, float3x3 turned, thread float3& face) {
      float3 o = turned * (float3(0.0, 0.0, -eye) - at), d = turned * ray; d = select(d, float3(1e-6), abs(d) < 1e-6);
      float3 a = (-half_ - o) / d, b = (half_ - o) / d, near = min(a, b), far = max(a, b); float s = max3(near.x, near.y, near.z);
      if (s > min3(far.x, far.y, far.z) + 1e-5 || s < 0.03) return float4(0.0, 0.0, 0.0, 1e5);
      face = step(s, near) * -sign(d); return float4((o + d * s) / half_, s);
    }
    // Turned around the upright axis (flat) or the level one.
    static float3x3 spun(float a, bool flat_) {
      float s = sin(a), c = cos(a); return flat_ ? float3x3(float3(c, 0.0, -s), float3(0.0, 1.0, 0.0), float3(s, 0.0, c)) : float3x3(float3(1.0, 0.0, 0.0), float3(0.0, c, -s), float3(0.0, s, c));
    }
    // Sample i of n: a moment within the exposure (x) and a place within the pixel (yz), so that edges come out smooth. Nothing strays at the ends.
    static float3 sampleAt(FX fx, int i, int n, float open) {
      float r = speck(fx); return float3(open * ((float(i) + r) / float(n) - 0.5), (fract(float2(0.7549, 0.5698) * float(i) + r) - 0.5) / fx.size.y * smoothstep(0.0, 0.02, hump(fx.progress)));
    }
    // The room behind: the backdrop color, a little darker towards the corners.
    static float4 room(FX fx, float4 color, float2 full) { float2 q = fx.centered(); float4 c = behind(color, full); c.rgb *= 1.25 - 0.55 * dot(q, q); return c; }

    """

    private static func way(_ def: String, _ help: String) -> ParamSpec { .choice("way", "Direction", def, [("left", "Left"), ("right", "Right"), ("up", "Up"), ("down", "Down")], help) }

    static let cube = EffectDef(
        "cube", "Cube", .transition, kind: .transition,
        about: "Both pictures sit on a turning cube, seen from outside or from inside, a 3D classic for shows, sport and product videos.",
        tags: ["3d", "box", "rotate", "turn", "room", "dice"],
        params: [
            way("left", "Which way the cube turns"),
            .toggle("inside", "From Inside", false, "The viewer stands in the cube, like in a room"),
            .percent("distance", "Step Back", 35, 0...200, "How far the cube moves away while it turns"),
            perspective, shade(), TransitionKit.motionBlur(), TransitionKit.backdrop(),
        ],
        presets: [EffectPreset("Room", ["inside": true, "distance": 0]), EffectPreset("Tumble Up", ["way": "up", "distance": 60]), EffectPreset("Far Away", ["distance": 160, "perspective": 40]), EffectPreset("Close", ["distance": 0, "perspective": 80])],
        length: 0.9, curve: "smooth", shader: space + """
        // The side of the cube that has turned by an angle away from the viewer.
        static Card side(FX fx, P p, float a, float back) {
          bool flat_ = p.way < 2; float h = flat_ ? fx.aspect * 0.5 : 0.5, in_ = p.inside ? -1.0 : 1.0, s = sin(a) * h, c = cos(a) * h; Card k;
          k.at = float3(flat_ ? s : 0.0, flat_ ? 0.0 : s, (h - c) * in_ + back);
          k.right = flat_ ? float3(c, 0.0, s * in_) : float3(fx.aspect * 0.5, 0.0, 0.0); k.down = flat_ ? float3(0.0, 0.5, 0.0) : float3(0.0, c, s * in_);
          return k;
        }
        float4 effect(FX fx, P p) {
          float2 full = filled(fx); float eye = eyeAt(p.perspective), open = shutter(fx, p.blur), dir = p.way % 2 == 0 ? 1.0 : -1.0; float4 sum = 0.0, back = room(fx, p.backdrop, full);
          const int N = 16;
          for (int i = 0; i < N; i++) {
            float3 o = sampleAt(fx, i, N, open); float t = fx.progress + o.x, away = p.distance * hump(t) * 1.6, a = -dir * PI * 0.5 * t, b = dir * PI * 0.5 * (1.0 - t); float2 q = fx.centered() + o.yz;
            float4 h = meet(side(fx, p, a, away), q, eye), g = meet(side(fx, p, b, away), q, eye), c = back;
            bool one = on(h) && h.w > 0.0, two = on(g) && g.w > 0.0;
            if (one && (!two || h.z < g.z)) { c = fx.from(h.xy * 0.5 + 0.5); c.rgb *= mix(1.0, max(cos(a), 0.0), p.shade * 0.85); c = over(c, back); }
            else if (two) { c = fx.to(g.xy * 0.5 + 0.5); c.rgb *= mix(1.0, max(cos(b), 0.0), p.shade * 0.85); c = over(c, back); }
            sum += c;
          }
          return sum / float(N);
        }
        """)

    static let flip = EffectDef(
        "flip", "Flip", .transition, kind: .transition,
        about: "The picture turns over like a card and shows the next one on its back.",
        tags: ["3d", "card", "turn over", "rotate", "reveal"],
        params: [
            way("left", "Which way the card turns"),
            .percent("distance", "Step Back", 45, 0...200, "How far the card moves away while it turns"),
            .integer("turns", "Extra Turns", 0, 0...4, "Full turns on top of the half one"),
            .px("thick", "Thickness", 16, 0...400, "The card's edge, seen as it passes", slider: 0...120),
            .percent("shine", "Shine", 50, 0...200, "A band of light sweeps over the card"),
            perspective, shade(), TransitionKit.motionBlur(), TransitionKit.backdrop(),
        ],
        presets: [EffectPreset("Up", ["way": "up"]), EffectPreset("Coin", ["turns": 1, "distance": 90, "shine": 120, "thick": 40]), EffectPreset("Close-up", ["distance": 5, "perspective": 80]), EffectPreset("Flat", ["perspective": 0, "shine": 0, "shade": 30, "thick": 0])],
        poster: 0.34, length: 0.8, curve: "smooth", shader: space + """
        float4 effect(FX fx, P p) {
          float2 full = filled(fx); bool flat_ = p.way < 2; float eye = eyeAt(p.perspective), half_ = 1.0 + 2.0 * float(p.turns), open = shutter(fx, p.blur), dir = p.way % 2 == 0 ? 1.0 : -1.0;
          float thick = max(p.thick / fx.size.y, 1e-4) * 0.5; float4 sum = 0.0, back = room(fx, p.backdrop, full);
          const int N = 16;
          for (int i = 0; i < N; i++) {
            float3 o = sampleAt(fx, i, N, open), face; float t = fx.progress + o.x, a = dir * PI * half_ * t, s = sin(a), c = cos(a), away = p.distance * hump(t) * 1.6; float2 q = fx.centered() + o.yz;
            float4 h = strike(float3(q, eye), eye, float3(0.0, 0.0, thick + away), float3(fx.aspect * 0.5, 0.5, thick), spun(a, flat_), face);
            if (h.w > 1e4) { sum += back; continue; }
            // The back is printed the other way around, so it reads right once it faces the viewer. The edge takes the colors next to it.
            bool front = h.z < 0.0; float2 at = front ? h.xy : h.xy * (flat_ ? float2(-1.0, 1.0) : float2(1.0, -1.0)); float4 v = front ? fx.from(at * 0.5 + 0.5, 1) : fx.to(at * 0.5 + 0.5, 1);
            if (abs(face.z) > 0.5) {
              v.rgb *= mix(1.0, abs(c), p.shade * 0.8);
              float band = (at.x * 0.6 + at.y * 0.35) - 3.2 * (fract(a / PI + 0.5) - 0.5) * dir;
              v.rgb += v.a * p.shine * 0.55 * exp(-band * band * 7.0) * s * s * smoothstep(0.0, 0.2, hump(t));
            } else v.rgb = mix(v.rgb, float3(v.a), 0.25) * mix(1.0, 0.25 + 0.75 * abs(s), p.shade);
            sum += over(v, back);
          }
          return sum / float(N);
        }
        """)

    static let doors = EffectDef(
        "doors", "Doors", .transition, kind: .transition,
        about: "The picture splits into two doors that swing open, and the viewer walks through to the next one behind them.",
        tags: ["3d", "gate", "open", "enter", "shutters", "walk through"],
        params: [
            .choice("way", "Doors", "sides", [("sides", "Side by Side"), ("hatch", "Upper and Lower")], "Two wings beside each other, or one above and one below"),
            .choice("swing", "Swing", "away", [("away", "Away"), ("towards", "Towards You")], "The side the wings open to"),
            .percent("depth", "Depth", 60, 0...150, "How far behind the doors the new picture waits"),
            perspective, shade(70, "Shadow on the doors, and light that grows on the new picture"), TransitionKit.motionBlur(), TransitionKit.backdrop(),
        ],
        presets: [EffectPreset("Towards You", ["swing": "towards"]), EffectPreset("Hatch", ["way": "hatch"]), EffectPreset("Deep Hall", ["depth": 130, "perspective": 75])],
        length: 1, shader: space + """
        float4 effect(FX fx, P p) {
          float2 full = filled(fx); bool sides = p.way == 0, away = p.swing == 0; float eye = eyeAt(p.perspective), open = shutter(fx, p.blur), h = sides ? fx.aspect * 0.5 : 0.5;
          // Opening away from the viewer, the doors only leave the frame if the viewer walks past them.
          float walk = away ? min(h * (0.95 + 0.4 * p.depth), eye * 0.93) : 0.0, behind_ = away ? walk : h * p.depth;
          float4 sum = 0.0, back = room(fx, p.backdrop, full);
          const int N = 16;
          for (int i = 0; i < N; i++) {
            float3 o = sampleAt(fx, i, N, open); float t = clamp(fx.progress + o.x, 0.0, 1.2), go = away ? t * t * (1.6 - 0.6 * t) : t, a = t * PI * (away ? 0.6 : 0.52), s = sin(a) * (away ? 1.0 : -1.0) * h * 0.5, c = cos(a) * h * 0.5; float2 q = fx.centered() + o.yz;
            float4 v = back; float near = 1e5;
            for (int k = -1; k <= 1; k += 2) {
              // A door hangs on the outer edge; its card runs from there to the middle.
              float e = float(k); Card d;
              d.at = float3(sides ? e * (h - c) : 0.0, sides ? 0.0 : e * (h - c), s - walk * go);
              d.right = sides ? float3(c, 0.0, -e * s) : float3(fx.aspect * 0.5, 0.0, 0.0); d.down = sides ? float3(0.0, 0.5, 0.0) : float3(0.0, c, -e * s);
              float4 m = meet(d, q, eye);
              if (!on(m) || m.z > near) continue;
              float2 at = m.xy * 0.5 + 0.5; if (sides) at.x = (at.x + (e > 0.0 ? 1.0 : 0.0)) * 0.5; else at.y = (at.y + (e > 0.0 ? 1.0 : 0.0)) * 0.5;
              float4 w = fx.from(at); w.rgb *= mix(1.0, max(cos(a), 0.12), p.shade); near = m.z; v = w;
            }
            if (near > 1e4) {
              Card d; d.at = float3(0.0, 0.0, behind_ * (1.0 - go)); d.right = float3(fx.aspect * 0.5, 0.0, 0.0); d.down = float3(0.0, 0.5, 0.0);
              // It is smaller than the opening at first, so it goes on beyond its edges and fades into the room.
              float4 m = meet(d, q, eye), w = toFar(fx, m.xy * 0.5 + 0.5, full); float2 past = max(abs(m.xy) - 1.0, 0.0) * float2(fx.aspect, 1.0);
              w.rgb *= mix(1.0, smoothstep(-0.35, 0.9, t), p.shade); v = mix(back, over(w, back), exp(-length(past) * 3.5));
            } else if (v.a < 1.0) v = over(v, back);
            sum += v;
          }
          return sum / float(N);
        }
        """)

    static let pageCurl = EffectDef(
        "pageCurl", "Page Curl", .transition, kind: .transition,
        about: "The picture peels off like a page with a rolled edge, a paper back and soft shadows, for albums, stories and invitations.",
        tags: ["page turn", "peel", "paper", "book", "album", "roll"],
        params: [
            .angle("angle", "Direction", 200, "Which way the page is pulled: 180 to the left, 215 from the lower right corner"),
            .px("radius", "Roll Size", 150, 10...800, "Small for a tight fold, large for thick soft paper", slider: 20...400),
            .color("paper", "Back Side", "#F4F1EC", "The back of the page as it turns over"),
            .percent("through", "See-through", 16, 0...100, "How much of the picture shows on the back"),
            .percent("shadow", "Shadow", 65, 0...100, "How dark it is under the page"),
            TransitionKit.motionBlur(60),
        ],
        presets: [EffectPreset("Straight", ["angle": 180]), EffectPreset("Tight Corner", ["angle": 225, "radius": 60]), EffectPreset("Tracing Paper", ["through": 70, "radius": 200]), EffectPreset("Black Card", ["paper": "#1B1A20", "through": 0, "angle": 160])],
        length: 1, shader: kitCurl + """
        float4 effect(FX fx, P p) {
          float full = filled(fx).x, open = shutter(fx, p.blur); float4 sum = 0.0;
          const int N = 16;
          for (int i = 0; i < N; i++) sum += curled(fx, p, clamp(within(fx) + open * ((float(i) + speck(fx)) / float(N) - 0.5), 0.0, 1.0), full);
          return sum / float(N);
        }
        """)

    private static let kitCurl = TransitionKit.shader + """
    // The page lies flat up to a line, goes up around a roll there and lies face down above itself behind it.
    static float4 curled(FX fx, P p, float t, float full) {
      float2 d = float2(cos(p.angle), sin(p.angle)), q = fx.pos - fx.size * 0.5, box = fx.size * 0.5; float half_ = dot(abs(d), box), r = p.radius;
      // x runs against the pull. line: where the page leaves the ground.
      float x = -dot(q, d), line = mix(half_ + 1.0, -half_ - r * 2.6 - 2.0, t), up = x - line, end = r - up;
      float bend = asin(clamp(up / r, 0.0, 1.0)), s = up < 0.0 ? PI * r - up : r * (PI - bend);
      float2 lower = q - d * (r * bend - max(up, 0.0)), upper = q - d * (s - up);
      float on_ = clamp(end + 0.5, 0.0, 1.0), fade = p.shadow * smoothstep(0.0, 0.06, t) * smoothstep(1.0, 0.94, t) * full;
      // What lies below: the new picture in the shadow of the roll, and the part of the page that is still flat or going up.
      float4 c = fx.to(fx.uv); c.rgb *= 1.0 - fade * 0.75 * exp(-max(-end, 0.0) / (r * 0.7));
      float flat_ = clamp(0.5 - sdBox(lower, box, 0.0), 0.0, 1.0) * (up < 0.0 ? 1.0 : on_);
      float4 page = fx.from(lower / fx.size + 0.5, 1); page.rgb *= mix(1.0, 0.35 + 0.65 * cos(bend), min(p.shadow + 0.3, 1.0));
      c = mix(c, page, t <= 0.0 ? 1.0 : flat_);
      // The sheet above throws a shadow around its outline.
      float edge_ = sdBox(upper, box, 0.0);
      if (up < r) c.rgb *= 1.0 - fade * 0.7 * exp(-max(edge_, 0.0) / (r * 0.55)) * step(0.0, edge_);
      float4 ink = fx.from(upper / fx.size + 0.5, 1); float turn_ = up < 0.0 ? PI : PI - bend, lit = -cos(turn_);
      float3 paper = mix(p.paper.rgb, plain(ink) * (0.35 + 0.65 * p.paper.rgb), p.through);
      // Light falls from the front: the roll darkens where it turns away and has a sheen just before it lies flat.
      paper *= 0.45 + 0.55 * lit - 0.10 * exp(min(up, 0.0) / (r * 1.6)) * step(up, 0.0); paper += 0.16 * exp(-pow((lit - 0.86) * 9.0, 2.0)) * step(0.0, up);
      return mix(c, float4(paper, 1.0) * ink.a, clamp(0.5 - edge_, 0.0, 1.0) * on_ * (t <= 0.0 ? 0.0 : 1.0));
    }

    """

    static let fold = EffectDef(
        "fold", "Accordion Fold", .transition, kind: .transition,
        about: "The old picture folds up like an accordion while the new one unfolds next to it.",
        tags: ["3d", "accordion", "zigzag", "paper", "map", "screen"],
        params: [
            .integer("folds", "Folds", 6, 2...24, "Panels per picture; an even number keeps the edges in front"),
            way("left", "Which way the pictures move"),
            .percent("depth", "Depth", 60, 0...100, "How deep the folds go"),
            shade(70), TransitionKit.motionBlur(), TransitionKit.backdrop(),
        ],
        presets: [EffectPreset("Map", ["folds": 4, "depth": 80]), EffectPreset("Fine Pleats", ["folds": 16, "depth": 80]), EffectPreset("Up", ["way": "up", "folds": 6])],
        length: 0.9, curve: "smooth", shader: space + """
        float4 effect(FX fx, P p) {
          float2 full = filled(fx); bool flat_ = p.way < 2, mirror_ = p.way % 2 == 1; float eye = 1.7, open = shutter(fx, p.blur), n = float(p.folds), wide = flat_ ? fx.aspect : 1.0, high = flat_ ? 1.0 : fx.aspect, w = wide / n;
          float4 sum = 0.0, back = room(fx, p.backdrop, full);
          const int N = 14;
          for (int i = 0; i < N; i++) {
            float3 o = sampleAt(fx, i, N, open); float t = clamp(fx.progress + o.x, 0.0, 1.0); float2 q = fx.centered() + o.yz; if (!flat_) q = q.yx; if (mirror_) q.x = -q.x;
            // The old picture keeps 1 - t of its width, the new one has t of it. Where they touch the paper is in front.
            float seam = wide * (0.5 - t), best = 1e5; float4 c = back; bool hit = false;
            for (int side = 0; side < 2; side++) {
              float keep = side == 0 ? 1.0 - t : t, x0 = side == 0 ? seam - wide * keep : seam, step_ = w * keep, deep = w * sqrt(max(1.0 - keep * keep, 0.0)) * p.depth;
              if (step_ < 1e-4) continue;
              // Folds come in pairs that go back and come forward; perspective can pull a neighbor over, so look at those as well.
              float pair = floor((q.x - x0) / (2.0 * step_));
              for (int k = -1; k <= 1; k++) for (int j = 0; j < 2; j++) {
                float id = (pair + float(k)) * 2.0 + float(j);
                if (id < 0.0 || id > n - 0.5) continue;
                float tilt = j == 0 ? 1.0 : -1.0; Card d; d.at = float3(x0 + (id + 0.5) * step_, 0.0, deep * 0.5); d.right = float3(step_ * 0.5, 0.0, deep * 0.5 * tilt); d.down = float3(0.0, high * 0.5, 0.0);
                float4 h = meet(d, q, eye);
                if (max(abs(h.x), abs(h.y)) > 1.001 || h.z > best || h.w <= 0.0) continue;
                best = h.z; hit = true;
                float along = (id + h.x * 0.5 + 0.5) / n; float2 at = float2(mirror_ ? 1.0 - along : along, h.y * 0.5 + 0.5); if (!flat_) at = at.yx;
                c = side == 0 ? fx.from(at) : fx.to(at);
                // One side of each fold faces the light, the other turns away; the valleys are darkest.
                float lean = deep / max(w, 1e-4), valley = clamp(h.z / max(deep, 1e-4), 0.0, 1.0);
                c.rgb *= 1.0 - p.shade * lean * ((tilt > 0.0 ? 0.55 : 0.10) + 0.35 * valley);
              }
            }
            sum += hit ? over(c, back) : c;
          }
          return sum / float(N);
        }
        """)

    static let swing = EffectDef(
        "swing", "Swing", .transition, kind: .transition,
        about: "The new picture swings in on a hinge like a hanging sign and settles, or the old one swings away.",
        tags: ["3d", "hinge", "sign", "pendulum", "hang", "drop"],
        params: [
            .choice("hinge", "Hinge", "top", [("top", "Top"), ("bottom", "Bottom"), ("left", "Left"), ("right", "Right")], "The edge it hangs on"),
            .choice("move", "Move", "in", [("in", "New Swings In"), ("out", "Old Swings Away")], "The new picture arrives, or the old one leaves"),
            .integer("swings", "Swings", 2, 0...6, "How often it swings back and forth before it rests").when("move", "in"),
            perspective, shade(60, "Shadow on the picture behind, and light on the moving one"), TransitionKit.motionBlur(),
        ],
        presets: [EffectPreset("Drop Down", ["swings": 0]), EffectPreset("Side Door", ["hinge": "left", "swings": 1]), EffectPreset("Swing Away", ["move": "out", "hinge": "top"]), EffectPreset("Loose Sign", ["swings": 5])],
        length: 1.1, shader: space + """
        // A picture on its hinge, turned towards the viewer by an angle; clear beside it.
        static float4 hung(FX fx, P p, float a, float2 q, float eye, bool next) {
          bool flat_ = p.hinge > 1; float dir = p.hinge % 2 == 0 ? -1.0 : 1.0, h = flat_ ? fx.aspect * 0.5 : 0.5, s = -sin(a) * h, c = cos(a) * h; Card k;
          k.at = float3(flat_ ? dir * (h - c) : 0.0, flat_ ? 0.0 : dir * (h - c), s); k.right = flat_ ? float3(c, 0.0, -dir * s) : float3(fx.aspect * 0.5, 0.0, 0.0); k.down = flat_ ? float3(0.0, 0.5, 0.0) : float3(0.0, c, -dir * s);
          float4 m = meet(k, q, eye); if (!on(m)) return 0.0;
          float4 v = next ? fx.to(m.xy * 0.5 + 0.5) : fx.from(m.xy * 0.5 + 0.5); v.rgb *= 1.0 - p.shade * (a > 0.0 ? 0.55 : -0.9) * sin(a); return v;
        }
        float4 effect(FX fx, P p) {
          float2 full = filled(fx); bool in_ = p.move == 0; float eye = eyeAt(p.perspective), open = shutter(fx, p.blur); float4 sum = 0.0;
          // Turned further than this the picture is outside the viewer's frame: the line of sight along the hinge lies in it.
          float wide = atan2(eye, p.hinge > 1 ? fx.aspect * 0.5 : 0.5) + 0.02;
          // A title doesn't hide what is behind it, so that has to swing as well.
          bool leaves = !in_ || full.y < 0.5, comes = in_ || full.x < 0.5;
          const int N = 16;
          for (int i = 0; i < N; i++) {
            float3 o = sampleAt(fx, i, N, open); float t = clamp(fx.progress + o.x, 0.0, 1.0); float2 q = fx.centered() + o.yz;
            // On the way in it is a pendulum that starts from rest and loses its strength; wide swings take longer than small ones. On the way out it picks up speed.
            float a = leaves ? wide * t * (0.3 + 0.7 * t) : 0.0, b = comes ? wide * pow(1.0 - pow(t, 1.5), 2.0) * cos(pow(t, 1.6) * PI * (0.5 + float(p.swings))) : 0.0;
            float4 u = leaves ? hung(fx, p, a, q, eye, false) : fx.from(fx.uv), v = comes ? hung(fx, p, b, q, eye, true) : fx.to(fx.uv);
            // The one that hangs in front throws its shadow on a picture behind it.
            float near = 1.0 - abs(in_ ? b : a) / wide, reach_ = p.hinge > 1 ? fx.uv.x : fx.uv.y; if (p.hinge % 2 == 1) reach_ = 1.0 - reach_;
            float dark = 1.0 - p.shade * 0.75 * full.x * full.y * near * (in_ ? near * smoothstep(1.3, 0.2, reach_) : 1.0);
            if (in_) u.rgb *= dark; else v.rgb *= dark;
            sum += in_ ? over(v, u) : over(u, v);
          }
          return sum / float(N);
        }
        """)

    static let glassShatter = EffectDef(
        "glassShatter", "Glass Shatter", .transition, kind: .transition,
        about: "The picture cracks like a pane of glass and its pieces fly past the viewer, for impacts, drops in the music and dramatic turns.",
        tags: ["3d", "break", "smash", "shards", "crack", "explode", "impact"],
        params: [
            .percent("force", "Force", 60, 0...200, "How far the pieces are thrown apart"),
            .integer("pieces", "Pieces", 60, 12...90, "More pieces are smaller"),
            .percent("spin", "Tumble", 60, 0...200, "How much the pieces turn as they fly"),
            .percent("fall", "Gravity", 25, 0...200, "Pulls the pieces down"),
            .percent("shine", "Shine", 60, 0...200, "Glints and bright edges of the glass"),
            TransitionKit.motionBlur(),
            TransitionKit.center("Where it is hit"),
            .seed(),
        ],
        presets: [EffectPreset("Falls Apart", ["force": 12, "fall": 160, "spin": 80]), EffectPreset("Big Chunks", ["pieces": 18, "spin": 35]), EffectPreset("Corner Hit", ["center": .point(Vec2(18, 22)), "force": 90])],
        passes: [.run("cracks", scale: 0.5), .run("leaving"), .run("coming"), .blur(scale: 0.25, input: 1) { _ in 22 }, .run("effect")],
        length: 1, shader: space + """
        static float2 struck(FX fx, P p) { return (p.center - 0.5) * float2(fx.aspect, 1.0); }
        // How far the pieces lie around the hit: to the farthest corner.
        static float spread(FX fx, P p) { return length((abs(p.center - 0.5) + 0.5) * float2(fx.aspect, 1.0)) * 1.12; }
        // Piece i of the pane: they lie in rings around the hit, small near it. spoke is the way there, turned by the golden angle from one to the next.
        static float2 piece(P p, int i, float2 spoke, float2 hit, float wide) {
          float2 h = hash22(float2(float(i) * 1.37 + 3.1, float(p.seed) * 7.7 + 1.3)); float x = (float(i) + 0.5) / float(p.pieces), r = x * (1.25 - 0.25 * x) * wide + (h.y - 0.5) * 0.09;
          return hit + normalize(spoke + float2(-spoke.y, spoke.x) * (h.x - 0.5) * 1.2) * float2(1.0, 0.86) * max(r, 0.0);
        }
        static float2 onward(float2 spoke) { return float2(spoke.x * -0.7373688 - spoke.y * 0.6754903, spoke.x * 0.6754903 + spoke.y * -0.7373688); }
        // x: which piece a point belongs to, y: how far it is from that piece's edge.
        float4 cracks(FX fx, P p) {
          float2 q = fx.centered(), hit = struck(fx, p), at = 0.0, by = 0.0, spoke = float2(1.0, 0.0); float wide = spread(fx, p), a = 1e5, b = 1e5; int id = 0;
          for (int i = 0; i < p.pieces; i++, spoke = onward(spoke)) {
            float2 s = piece(p, i, spoke, hit, wide); float d = distance_squared(s, q);
            if (d < a) { b = a; by = at; a = d; at = s; id = i; } else if (d < b) { b = d; by = s; }
          }
          return float4(float(id), (b - a) * 0.5 / max(distance(at, by), 1e-4), 0.0, 1.0);
        }
        // How far inside piece i a point is, smooth between the pixels of that step. The four around it are read from the corner they share:
        // anywhere else the sampler may round to other ones than the weights are for.
        static float inside_(FX fx, float2 uv, int i) {
          float2 size = float2(fx.passT[0].get_width(), fx.passT[0].get_height()), g = uv * size - 0.5, f = fract(g), at = (floor(g) + 1.0) / size;
          float4 id = fx.passT[0].gather(smpClamp, at, int2(0), component::x), d = fx.passT[0].gather(smpClamp, at, int2(0), component::y), s = select(-d, d, abs(id - float(i)) < 0.5);
          return mix(mix(s.w, s.z, f.x), mix(s.x, s.y, f.x), f.y);
        }
        // A picture's pieces in flight, over nothing. t: from 0, whole, to 1, all gone.
        static float4 pieces(FX fx, P p, float t, bool next) {
          float wide = spread(fx, p), line = 1.2 * max(fx.px, 1.0) / fx.size.y, size = 7.5 * wide * wide / float(p.pieces); const float eye = 1.6;
          float2 q = fx.centered(), hit = struck(fx, p), at = 0.0, spoke = float2(1.0, 0.0); float3 ray = float3(q, eye); float near = 1e5, light = 0.0, cut = 0.0, glint = 0.0; bool rear = false;
          for (int i = 0; i < p.pieces; i++, spoke = onward(spoke)) {
            float2 s = piece(p, i, spoke, hit, wide), away = s - hit; float far = length(away); float3 h = hash32(float2(float(i) * 3.7 + 0.9, float(p.seed) * 3.3 + 5.0));
            // It breaks near the hit first; in the end every piece has flown past the viewer.
            float begin = 0.07 + 0.16 * min(far, 1.0) + 0.07 * h.z, u = clamp((t - begin) / (0.98 - begin), 0.0, 1.0);
            float2 side = away * ((0.18 + 0.5 * h.x) / max(far, 0.08) + 0.5) * p.force * 1.6 * u;
            float3 pos = float3(s + side + float2((h.y - 0.5) * 0.12 * u, p.fall * 1.6 * u * u), -1.75 * u * sqrt(u) * (1.0 - 0.25 * h.y * (1.0 - u))), o = pos + float3(0.0, 0.0, eye);
            float pass_ = dot(o, ray); if (dot(o, o) - pass_ * pass_ / dot(ray, ray) > size) continue;
            float tip = 0.05 * smoothstep(0.0, 0.1, t - 0.05 * far), a = (tip + p.spin * 5.0 * u * (0.5 + h.x)) * (h.z < 0.5 ? -1.0 : 1.0), sa = sin(a), ca = cos(a);
            float3 axis = normalize(float3(h.xy * 2.0 - 1.0, (h.z - 0.5) * 0.8) + 1e-3), n = float3(0.0, 0.0, ca) + float3(axis.y, -axis.x, 0.0) * sa + axis * axis.z * (1.0 - ca);
            float k = dot(n, ray), way = dot(n, o) / k; if (abs(k) < 1e-4 || way < 0.04 || way > near) continue;
            // Back to where this spot was in the whole pane: is it still the same piece there?
            float3 v = ray * way - o; v = v * ca - cross(axis, v) * sa + axis * dot(axis, v) * (1.0 - ca);
            float2 uv = (s + v.xy) / float2(fx.aspect, 1.0) + 0.5; if (fx.inside(uv) < 0.5) continue;
            float in_ = inside_(fx, uv, i); if (in_ <= 0.0) continue;
            near = way; at = uv; cut = in_ / way; rear = k < 0.0; n = rear ? -n : n;
            light = clamp(dot(n, normalize(float3(-0.35, -0.55, 1.0))), 0.0, 1.0);
            glint = pow(clamp(dot(n, normalize(float3(-0.30 + q.x * 0.5, -0.42 + q.y * 0.5, 0.86))), 0.0, 1.0), 60.0) * smoothstep(0.0, 0.12, u + tip);
          }
          if (near > 1e4) return 0.0;
          float broken = smoothstep(0.0, 0.03, t - 0.05 * length((at - 0.5) * float2(fx.aspect, 1.0) - hit)) * smoothstep(0.0, 0.02, t);
          float4 c = next ? fx.to(at) : fx.from(at); 
          // The bright edge is 3.6 pixels of a full-size frame wide. In small pictures it keeps one pixel and gets weaker instead.
          float wide_ = 3.6 * fx.px, rim = exp(-cut * fx.size.y / max(wide_, 1.0)) * min(wide_, 1.0) * broken;
          c.rgb *= mix(1.0, (rear ? 0.45 : 0.62) + 0.52 * light, broken);
          c.rgb += c.a * p.shine * (glint * 0.6 * broken + rim * 0.55);
          return c * mix(1.0, clamp(cut / line, 0.0, 1.0), broken * mix(0.6, 1.0, min(fx.px, 1.0)));
        }
        float4 leaving(FX fx, P p) { return pieces(fx, p, within(fx), false); }
        // Where nothing covered it, the next picture (a title, mostly) comes together from pieces of its own.
        float4 coming(FX fx, P p) { return filled(fx).x > 0.5 ? 0.0 : pieces(fx, p, 1.0 - within(fx), true); }
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          // Everything flies outwards from the middle of the view, so one blur along that way does for all pieces.
          bool whole = filled(fx).x > 0.5; float open = shutter(fx, p.blur) * 2.4, away = open * smoothstep(0.1, 0.5, t), near = open * smoothstep(0.9, 0.5, t); float2 q = fx.uv - 0.5; float4 c = 0.0, low = 0.0;
          const int N = 18;
          for (int i = 0; i < N; i++) {
            float k = (float(i) + speck(fx)) / float(N) - 0.35; c += fx.pass(1, 0.5 + q * (1.0 - away * k));
            if (!whole) low += fx.pass(2, 0.5 + q * (1.0 - near * k));
          }
          c /= float(N); low = whole ? fx.to(fx.uv) : low / float(N);
          low.rgb *= 1.0 - 0.6 * fx.prev(fx.uv - float2(10.0, 20.0) * fx.unit()).a * smoothstep(1.0, 0.7, t) * smoothstep(0.0, 0.15, t);
          // A short flash where it is hit.
          float r = length(fx.centered(p.center)), f = exp(-pow((t - 0.05) / 0.045, 2.0)) * p.shine;
          c.rgb += c.a * f * (0.9 * exp(-r * 16.0) + 0.25 * exp(-r * 4.0));
          return over(c, low);
        }
        """)

    static let boxes = EffectDef(
        "boxes", "Tumbling Boxes", .transition, kind: .transition,
        about: "The picture is a wall of boxes that tumble over one after another and carry the next picture on their other side.",
        tags: ["3d", "cubes", "blocks", "grid", "wall", "tiles", "dice"],
        params: [
            .px("size", "Box Size", 216, 20...1080, "Length of a box's edge", slider: 60...540),
            way("left", "Which way the boxes tumble"),
            .choice("order", "Order", "sweep", [("sweep", "Across the Picture"), ("middle", "From the Middle"), ("random", "Random")], "Which boxes go first").when("stagger", over: 0),
            .percent("stagger", "One by One", 160, 0...500, "0 moves all boxes together"),
            .percent("lift", "Pop Out", 60, 0...300, "How far the boxes come out of the wall as they turn"),
            .percent("gap", "Shrink", 25, 0...60, "Makes the boxes smaller while they turn, so they come apart"),
            .color("side", "Box Color", "#6E6884", "The sides without a picture"),
            TransitionKit.motionBlur(), TransitionKit.backdrop(),
        ],
        presets: [EffectPreset("From the Middle", ["order": "middle", "way": "up", "side": "#E8E4DC"]), EffectPreset("Small and Random", ["size": 108, "order": "random", "stagger": 300]), EffectPreset("Giant", ["size": 540, "stagger": 60]), EffectPreset("Leap", ["lift": 220, "stagger": 260, "way": "down"])],
        length: 1, shader: space + """
        // When a box goes: 0 the first, 1 the last.
        static float turnOf(FX fx, P p, float2 id, float2 grid) {
          float2 m = (id + 0.5) / grid;
          if (p.order == 1) return length((m - 0.5) * float2(fx.aspect, 1.0)) / length(float2(fx.aspect, 1.0) * 0.5);
          if (p.order == 2) return hash12(id + 13.7);
          if (p.way > 1) m = m.yx;
          return (p.way % 2 == 0 ? 1.0 - m.x : m.x) * 0.8 + m.y * 0.2;
        }
        float4 effect(FX fx, P p) {
          float2 full = filled(fx), frame = float2(fx.aspect, 1.0), grid = max(float2(1.0), round(fx.size / p.size)), cell = frame / grid; bool flat_ = p.way < 2; const float eye = 1.9;
          float dir = p.way % 2 == 0 ? 1.0 : -1.0, t = within(fx) * (1.0 + p.stagger), open = shutter(fx, p.blur) * (1.0 + p.stagger), deep = (flat_ ? cell.x : cell.y) * 0.5, first = 1e5, last = -1e5;
          // The boxes this line of sight can meet, between the nearest and the farthest corner of turning ones.
          float2 q = fx.centered(), a = (q * (1.0 - deep * (2.0 * p.lift + 0.42) / eye) / frame + 0.5) * grid, b = (q * (1.0 + deep * 2.42 / eye) / frame + 0.5) * grid, room_ = flat_ ? float2(0.22, 0.01) : float2(0.01, 0.22);
          int2 lo = int2(max(floor(min(a, b) - room_), 0.0)), hi = int2(min(floor(max(a, b) + room_), grid - 1.0));
          for (int y = lo.y; y <= hi.y; y++) for (int x = lo.x; x <= hi.x; x++) { float begin = p.stagger * turnOf(fx, p, float2(x, y), grid); first = min(first, begin); last = max(last, begin); }
          // Most of the wall rests, before and after the wave.
          if (t - first + open * 0.5 <= 0.0) return fx.from(fx.uv);
          if (t - last - open * 0.5 >= 1.0) return fx.to(fx.uv);
          float3 half_ = float3(cell * 0.5, deep), sun = float3(-0.29, -0.49, -0.82); float4 sum = 0.0, back = room(fx, p.backdrop, full);
          const int N = 16;
          for (int i = 0; i < N; i++) {
            float3 o = sampleAt(fx, i, N, open), ray = float3(q + o.yz, eye), face = 0.0, n = 0.0; float4 hit = float4(0.0, 0.0, 0.0, 1e5); float2 box = 0.0; float moving = 0.0;
            for (int y = lo.y; y <= hi.y; y++) for (int x = lo.x; x <= hi.x; x++) {
              float2 id = float2(x, y); float u = easeInOut(t - p.stagger * turnOf(fx, p, id, grid) + o.x), up = sin(PI * u); float3 side; float3x3 turned = spun(-dir * PI * 0.5 * u, flat_);
              float4 h = strike(ray, eye, float3((id + 0.5) * cell - frame * 0.5, half_.z * (1.0 - 2.0 * p.lift * up)), half_ * (1.0 - p.gap * up), turned, side);
              if (h.w < hit.w) { hit = h; face = side; box = id; n = side * turned; moving = up; }
            }
            if (hit.w > 1e4) { sum += back; continue; }
            // The new picture is on the side that comes to the front.
            float2 at = flat_ ? float2(hit.z * dir, hit.y) : float2(hit.x, hit.z * dir); bool next = (flat_ ? face.x : face.y) * dir > 0.5, old = face.z < -0.5;
            float4 c = old ? fx.from((box + hit.xy * 0.5 + 0.5) / grid) : (next ? fx.to((box + at * 0.5 + 0.5) / grid) : premul(p.side) * min(full.x, full.y));
            float down = max((hit.w - 1.0) * eye / deep, 0.0), lit = max(dot(n, sun), 0.0) / 0.82;
            c.rgb *= mix(1.0, (0.15 + 0.85 * lit) / (1.0 + down * down * 0.5), 0.75);
            // The rim of a moving box catches the light.
            float2 rim = old ? abs(hit.xy) : abs(at); if (old || next) c.rgb += c.a * 0.17 * moving * smoothstep(0.95, 1.0, max(rim.x, rim.y));
            sum += over(c, back);
          }
          return sum / float(N);
        }
        """)

    static let mosaicFlip = EffectDef(
        "mosaicFlip", "Mosaic Flip", .transition, kind: .transition,
        about: "The picture is cut into tiles that turn over one after another, with the next picture on their backs, like a flip board or a card stunt.",
        tags: ["tiles", "3d", "grid", "flip board", "cards", "squares", "wave"],
        params: [
            .px("size", "Tile Size", 180, 16...1080, "Length of a tile's side", slider: 50...540),
            .choice("axis", "Turns", "sideways", [("sideways", "Sideways"), ("over", "Head over Heels"), ("mixed", "Either Way")], "The way the tiles turn over"),
            .choice("order", "Order", "sweep", [("sweep", "Across the Picture"), ("middle", "From the Middle"), ("random", "Random"), ("rows", "Row by Row")], "Which tiles go first").when("stagger", over: 0),
            .angle("angle", "Direction", 25, "Which way the wave of turning tiles goes").when("order", "sweep"),
            .percent("stagger", "One by One", 220, 0...800, "0 turns all tiles together"),
            shade(35), .percent("shine", "Shine", 60, 0...200, "Each tile flashes as it turns"),
            TransitionKit.motionBlur(), TransitionKit.backdrop(),
        ],
        presets: [EffectPreset("Small Sparkle", ["size": 72, "order": "random", "shine": 130, "stagger": 300]), EffectPreset("From the Middle", ["order": "middle", "axis": "over"]), EffectPreset("Row by Row", ["order": "rows", "size": 120, "stagger": 500]), EffectPreset("Six Big Tiles", ["size": 640, "stagger": 40, "axis": "mixed"])],
        length: 1, shader: space + """
        float4 effect(FX fx, P p) {
          float2 full = filled(fx), grid = max(float2(1.0), round(fx.size / p.size)), size = fx.size / grid, id = clamp(floor(fx.uv * grid), 0.0, grid - 1.0), mid = (id + 0.5) / grid, d = float2(cos(p.angle), sin(p.angle));
          float first = p.order == 0 ? dot((mid - 0.5) * fx.size, d) / dot(abs(d), fx.size - size + 1.0) + 0.5 : (p.order == 1 ? length((mid - 0.5) * fx.size) / length(fx.size * 0.5) : (p.order == 2 ? hash12(id + 7.0) : (id.y + mid.x) / grid.y));
          float t = within(fx) * (1.0 + p.stagger) - p.stagger * clamp(first, 0.0, 1.0), open = shutter(fx, p.blur) * (1.0 + p.stagger); if (t + open * 0.5 <= 0.0) return fx.from(fx.uv); if (t - open * 0.5 >= 1.0) return fx.to(fx.uv);
          bool flat_ = p.axis == 0 || (p.axis == 2 && hash12(id + 3.0) < 0.5); float2 box = size / size.y * 0.5, q0 = (fx.uv * grid - id - 0.5) * box * 2.0; const float eye = 2.4; float4 sum = 0.0, back = room(fx, p.backdrop, full);
          const int N = 14;
          for (int i = 0; i < N; i++) {
            float3 o = sampleAt(fx, i, N, open); float u = clamp(t + o.x, 0.0, 1.0), a = PI * accent(u, 1.9), s = sin(a), c = cos(a); float2 q = q0 + o.yz * fx.size.y / size.y;
            // Turning, the near edge would leave the tile's place, so the tile steps back a little.
            Card k; k.at = float3(0.0, 0.0, (flat_ ? box.x : 0.5) * s * 0.6); k.right = flat_ ? float3(c, 0.0, s) * box.x : float3(box.x, 0.0, 0.0); k.down = flat_ ? float3(0.0, 0.5, 0.0) : float3(0.0, c, s) * 0.5;
            float4 h = meet(k, q, eye); if (!on(h)) { sum += back; continue; }
            float2 at = h.w > 0.0 ? h.xy : h.xy * (flat_ ? float2(-1.0, 1.0) : float2(1.0, -1.0)), uv = (id + clamp(at * 0.5 + 0.5, 0.0, 1.0)) / grid; float4 v = h.w > 0.0 ? fx.from(uv) : fx.to(uv);
            v.rgb *= mix(1.0, 0.25 + 0.75 * abs(c), p.shade); v.rgb += v.a * p.shine * 0.75 * exp(-pow((u - 0.68 - 0.08 * at.y) * 9.0, 2.0)) * s; sum += over(v, back);
          }
          return sum / float(N);
        }
        """)
}
