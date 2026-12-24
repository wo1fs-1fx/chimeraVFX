import EditCore

/// Transitions made of ink, paint, paper, print and pixels.
enum TransitionsPaper {
    static let all: [EffectDef] = [inkBleed, paintSwipe, burnThrough, tornReveal, halftoneCut, ditherCut, pixelMelt]

    private static let kit = TransitionKit.shader + """
    // The smaller of the two, rounded where they meet: one of Inigo Quilez' smooth minimums (MIT license): see THIRD-PARTY.txt.
    static float softMin(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }
    // Two noises, -1 to 1, for bending outlines.
    static float2 bend(float2 q) { return float2(vnoise(q), vnoise(q + float2(37.3, 11.9))) * 2.0 - 1.0; }

    """

    static let inkBleed = EffectDef(
        "inkBleed", "Ink Bleed", .transition, kind: .transition,
        about: "Drops of ink spread through paper with feathery edges and dark rims, and the next picture is inside them.",
        tags: ["ink", "watercolor", "spread", "paper", "drops", "organic", "stain", "matte", "splash", "splatter", "liquid"],
        params: [
            .integer("drops", "Drops", 5, 1...14, "How many spots the ink starts from"),
            .percent("rough", "Feathering", 100, 0...250, "How far the ink runs along the fibers of the paper"),
            .px("rim", "Rim", 46, 0...400, "Width of the dark edge", slider: 0...160),
            .color("ink", "Ink", "#141026", "Color of the rim").when("rim", over: 0),
            .percent("soft", "Softness", 25, 0...200, "How wet the edge is"),
            .seed(),
        ],
        presets: [EffectPreset("One Drop", ["drops": 1, "rim": 70]), EffectPreset("Watercolor", ["ink": "#2E6BA8", "soft": 90, "rim": 110, "drops": 7]), EffectPreset("Coffee", ["ink": "#5A2D0C", "rough": 45, "rim": 30, "drops": 3]), EffectPreset("Spatter", ["drops": 14, "rough": 160, "rim": 26])],
        length: 1.2, shader: kit + """
        // Drop i: where it falls (xy), when (z), and how fast it spreads (w).
        static float4 drop(FX fx, P p, int i) {
          float2 c = fract(0.5 + float(i) * float2(0.7548777, 0.5698403) + (i == 0 ? 0.12 : 1.0) * (hash21(float(p.seed) * 3.7 + float(i)) - 0.5) * 0.5); float2 h = hash21(float(i) * 5.1 + float(p.seed) * 1.9);
          return float4((c - 0.5) * float2(fx.aspect, 1.0), i == 0 ? 0.0 : 0.16 * h.x, (i == 0 ? 0.85 : 0.7) + 0.4 * h.y);
        }
        // When the ink gets to a place.
        static float arrival(FX fx, P p, float2 q, float melt) { float a = 1e3; for (int i = 0; i < p.drops; i++) { float4 d = drop(fx, p, i); a = softMin(a, length(q - d.xy) / d.w + d.z, melt); } return a; }
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          float2 q = fx.centered(), n = q + float(p.seed) * 1.7; float rim = p.rim / fx.size.y, soft = 0.0015 + 0.05 * p.soft, last = 0.0;
          // The place it reaches last, from a coarse look at the frame: the ink has to be there when the time is up.
          for (int i = 0; i < 15; i++) last = max(last, arrival(fx, p, (float2(float(i % 5) * 0.25, float(i / 5) * 0.5) - 0.5) * float2(fx.aspect, 1.0), 0.06));
          // Outlines bend in three sizes; the smallest runs along fibers.
          float2 push = bend(n * 3.1) * 0.085 + bend(n * 9.0 + 4.0) * 0.032; push += bend(n * 26.0 + push * 40.0) * 0.012;
          float room = 0.12 + 0.17 * p.rough + soft + rim * 2.0, veins = 1.0 - abs(fbm(n * 17.0 + push * 22.0, 3) * 2.0 - 1.0), d = t * last + pow(t, 5.0) * room - arrival(fx, p, q + push * p.rough, 0.06) + (veins - 0.75) * 0.10 * p.rough * (0.35 + 0.65 * vnoise(n * 5.0));
          float in_ = smoothstep(-soft, soft, d); float4 c = mix(fx.from(fx.uv), fx.to(fx.uv), in_);
          // Pigment gathers at the edge and leaves a second, fainter line behind it. The paper just outside is damp.
          float grain = 0.75 + 0.5 * vnoise(n * 60.0), dark = 0.0; if (rim > 0.0) dark = exp(-max(d, 0.0) / (rim * 0.55)) * 0.92 + 0.35 * exp(-pow((d - rim * 1.7 * (0.8 + 0.5 * vnoise(n * 4.0))) / (rim * 0.35), 2.0));
          float near = smoothstep(0.0, 0.05, t) * smoothstep(1.0, 0.93, t), k = clamp(dark * grain * in_, 0.0, 1.0) * p.ink.a * near;
          c.rgb = mix(c.rgb, (c.rgb * 0.25 + p.ink.rgb * c.a) * mix(float3(1.0), p.ink.rgb, 0.3), k); c.rgb *= 1.0 - 0.22 * exp(-max(-d, 0.0) / (rim * 0.6 + 0.004)) * (1.0 - in_) * near * step(1e-5, rim);
          return c;
        }
        """)

    static let paintSwipe = EffectDef(
        "paintSwipe", "Paint Swipe", .transition, kind: .transition,
        about: "Broad brush strokes sweep back and forth and paint the next picture over the old one, with bristle marks and thick wet paint.",
        tags: ["brush", "stroke", "paint", "art", "bristles", "creative", "hand made", "splash", "paint splash"],
        params: [
            .integer("strokes", "Strokes", 5, 1...16, "How many strokes it takes to cover the picture"),
            TransitionKit.direction(-8, "Which way the first stroke goes"),
            .toggle("zigzag", "Back and Forth", true, "Every other stroke comes from the other side"),
            .percent("dry", "Dry Brush", 60, 0...100, "Gaps between the bristles at the front of a stroke"),
            .percent("relief", "Thickness", 70, 0...200, "Light and shadow on the ridges of wet paint"),
            .color("paint", "Paint", "#FFF6E8", "The first coat, which turns into the picture").when("coat", over: 0),
            .percent("coat", "First Coat", 35, 0...100, "How much of that color you see"),
            .seed(),
        ],
        presets: [EffectPreset("One Big Brush", ["strokes": 1, "dry": 80]), EffectPreset("Roller", ["dry": 10, "zigzag": false, "strokes": 4, "angle": 90, "relief": 30]), EffectPreset("Bold Red", ["paint": "#E8223A", "coat": 80, "strokes": 4, "angle": 14]), EffectPreset("Quick Sketch", ["strokes": 12, "dry": 100, "coat": 10])],
        length: 1, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          float2 d = float2(cos(p.angle), sin(p.angle)), n = float2(-d.y, d.x), q = fx.pos - fx.size * 0.5; float len = dot(abs(d), fx.size), wide = dot(abs(n), fx.size), step_ = wide / float(p.strokes), x = dot(q, d) / len + 0.5, y = (dot(q, n) + wide * 0.5) / step_;
          float4 c = fx.from(fx.uv); float2 u = float2(dot(q, d), dot(q, n)) / fx.px; float seed = float(p.seed) * 7.1; int i0 = int(floor(y)); const float tail = 0.42;
          // Strokes overlap: the next one is painted over the one before.
          for (int i = max(i0 - 1, 0); i <= min(i0 + 1, p.strokes - 1); i++) {
            float id = float(i), begin = p.strokes > 1 ? id / float(p.strokes - 1) * 0.5 : 0.0, u1 = clamp((t - begin) / (p.strokes > 1 ? 0.5 : 1.0), 0.0, 1.0); u1 = mix(u1, easeInOut(u1), 0.6); if (u1 <= 0.0) continue;
            bool back = p.zigzag && i % 2 == 1; float along = back ? 1.0 - x : x, arc = (vnoise(float2(x * 1.6 + id * 9.0, seed)) - 0.5) * 0.22, v = y - id - 0.5 + arc;
            // Bristles: some run ahead, some hang back. rows: across the brush, u.x: along it.
            float rows = u.y + arc * step_ / fx.px, coarse = vnoise(float2(rows / 26.0, id * 13.0 + seed)), hair = vnoise(float2(rows / 5.5 + id * 31.0, u.x / 900.0 + seed)), grain = vnoise(float2(rows / 4.0, u.x / 150.0 + id * 5.0 + seed));
            float ahead = u1 * (1.0 + tail) - along - (coarse * 0.6 + hair * 0.4) * 0.16; if (ahead <= 0.0) continue;
            // Gaps close as the paint settles. The outline of a stroke is uneven too.
            float rest = smoothstep(0.0, tail * 0.55, ahead), gaps = p.dry * (1.0 - rest) * 0.85, edge_ = 0.62 + 0.09 * (vnoise(float2(u.x / 90.0, id * 3.0 + seed)) - 0.5) + 0.05 * (hair - 0.5) - abs(v);
            float k = smoothstep(gaps - 0.10, gaps + 0.10, grain * 0.55 + hair * 0.45 + 0.1 * rest) * clamp(edge_ * step_ / (2.5 * fx.px), 0.0, 1.0) * smoothstep(0.0, 0.012, ahead);
            // At the frame's edges nothing may be left out.
            if (rest >= 1.0 && ((i == 0 && v < 0.0) || (i == p.strokes - 1 && v > 0.0))) k = 1.0;
            float fresh = 1.0 - smoothstep(0.0, tail * 0.8, ahead), done = smoothstep(1.0, 0.75, u1); float2 drag = d * (back ? -1.0 : 1.0) * (hair - 0.5) * 60.0 * fx.px * fresh; float4 b = fx.to(fx.uv + drag / fx.size, 1);
            b.rgb = mix(b.rgb, p.paint.rgb * b.a, p.paint.a * min(p.coat * 1.6, 1.0) * (1.0 - smoothstep(0.02, 0.05 + 0.36 * p.coat, ahead + (grain - 0.5) * 0.08)));
            // Ridges catch the light from above; the front carries the thickest paint.
            float up = vnoise(float2((rows - 2.0) / 5.5 + id * 31.0, u.x / 900.0 + seed)), slope = (hair - up) * 1.6 + (grain - vnoise(float2((rows - 2.0) / 4.0, u.x / 150.0 + id * 5.0 + seed))) * 0.8, brow = exp(-ahead * 40.0) * 0.5;
            b.rgb *= 1.0 + p.relief * done * (slope * (0.25 + 0.75 * fresh) - brow * 0.35); b.rgb += b.a * p.relief * done * pow(max(slope, 0.0), 2.0) * 0.8 * (0.2 + 0.8 * fresh);
            // A stroke throws a small shadow on what is below.
            c.rgb *= 1.0 - 0.3 * p.relief * done * (1.0 - k) * exp(-max(abs(v) - 0.60, 0.0) * step_ / (9.0 * fx.px)) * step(0.0, ahead);
            c = mix(c, b, k);
          }
          return c;
        }
        """)

    static let burnThrough = EffectDef(
        "burnThrough", "Burn Through", .transition, kind: .transition,
        about: "The picture burns away like paper: a glowing, charred edge eats through it and the next one lies underneath.",
        tags: ["fire", "paper", "burn", "ember", "flame", "char", "ash", "map", "treasure"],
        params: [
            .percent("glow", "Glow", 100, 0...300, "Heat of the edge"),
            .color("color", "Glow Color", "#FF6A14", "The embers along the edge").when("glow", over: 0),
            .px("scorch", "Charred Edge", 46, 2...400, "Width of the black, scorched rim", slider: 6...150),
            .percent("rough", "Raggedness", 50, 0...100, "0 burns in a clean shape, 100 anywhere at random"),
            .px("size", "Size of Holes", 420, 40...2500, "Small values burn many small holes", slider: 80...1200),
            .choice("start", "Starts", "middle", [("middle", "At a Point"), ("edges", "At the Edges"), ("side", "At One Side")], "Where the fire begins"),
            .spot("center", "Point", 50, 55, "The place the fire begins at").when("start", "middle"),
            .angle("angle", "Side", 90, "Where the fire starts: 90 below, 180 left").when("start", "side"),
            .seed(),
        ],
        presets: [EffectPreset("From the Edges", ["start": "edges"]), EffectPreset("Rising Fire", ["start": "side", "angle": 90, "rough": 40, "glow": 150]), EffectPreset("Moth Holes", ["rough": 100, "size": 220, "scorch": 26]), EffectPreset("Cold Fire", ["color": "#3FA9FF", "glow": 180])],
        length: 1.2, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          // Small holes have a thin scorched rim, or all of the picture would be brown at once.
          float rim = min(p.scorch, p.size * 0.2); float2 pos = fx.pos - fx.size * 0.5, n = pos / p.size + float(p.seed) * 3.3, d = float2(cos(p.angle), sin(p.angle)); float base, long_;
          if (p.start == 0) { float2 c = (p.center - 0.5) * fx.size; long_ = length(abs(c) + fx.size * 0.5); base = length(pos - c) / long_; }
          else if (p.start == 1) { long_ = min(fx.size.x, fx.size.y) * 0.5; float2 in_ = min(fx.pos, fx.size - fx.pos); base = min(in_.x, in_.y) / long_; }
          else { long_ = dot(abs(d), fx.size); base = 0.5 - dot(pos, d) / long_; }
          // When each place burns, 0 to 1: the way from the start, and noise with a crumbly edge.
          float2 push = bend(n * 1.3) * 0.35; float noise = clamp((fbm(n * 1.5 + push, 5) - 0.24) / 0.52, 0.0, 1.0), crumbs = fbm(fx.pos / fx.px / 15.0 + float(p.seed), 3) - 0.5;
          float when_ = mix(base, noise, 0.15 + 0.85 * p.rough), steep = mix(1.0 / long_, 2.6 / p.size, 0.15 + 0.85 * p.rough), room = rim * steep * 1.5; float far = (when_ - mix(-room, 1.0 + room, t)) / steep + crumbs * min(rim, 60.0 * fx.px) * 0.5;
          // far: pixels to the fire. Scorched brown, then black, then glowing, then gone.
          float calm = smoothstep(0.0, 0.06, t) * smoothstep(1.0, 0.94, t); float4 a = fx.from(fx.uv), b = fx.to(fx.uv);
          a.rgb *= mix(float3(1.0), float3(0.62, 0.40, 0.22), smoothstep(rim * 2.4, rim * 0.7, far) * calm) * mix(1.0, 0.03, smoothstep(rim * 1.05, rim * 0.12, far) * calm);
          b.rgb *= 1.0 - 0.55 * exp(min(far, 0.0) / (34.0 * fx.px)) * calm;
          float gone = clamp(0.5 - far, 0.0, 1.0); float4 c = mix(a, b, gone);
          float beat = 0.65 + 0.7 * vnoise(float3(fx.pos / fx.px / 38.0, fx.time * 7.0)), thin = max(rim * 0.10, 1.2 * fx.px), hot = exp(-pow(far / thin, 2.0)) + 0.45 * exp(-abs(far) / (thin * 2.6)), veins = pow(1.0 - abs(crumbs) * 2.0, 12.0) * smoothstep(rim, rim * 0.2, far) * step(0.0, far) * 0.55;
          float3 mid = p.color.rgb, fire = mid * hot * 1.1 + mix(mid, float3(1.0, 0.93, 0.7), 0.7) * pow(hot, 3.0) * 0.8 + mid * veins, haze = mid * 0.22 * exp(-abs(far) / (rim * 1.6)) * (0.3 + 0.7 * gone);
          // Sparks rise from the fire.
          float2 s = fx.pos / fx.px / 74.0 + float2(sin(fx.time * 3.0 + fx.pos.y / fx.px / 90.0) * 0.25, fx.time * 5.5), id = floor(s); float3 h = hash32(id + float(p.seed)); float spark = smoothstep(0.075 * h.z, 0.0, length(fract(s) - 0.25 - 0.5 * h.xy)) * step(0.72, h.z) * smoothstep(190.0 * fx.px, 20.0 * fx.px, abs(far));
          float body = max(a.a, b.a); float3 light = ((fire * body + haze * c.a) * beat * p.glow + mix(mid, float3(1.0), 0.4) * spark * 1.6 * min(p.glow, 1.5) * body) * calm;
          // Around titles the fire hides what lies below, or it would turn white on bright pictures.
          return float4(c.rgb + light, c.a + (1.0 - c.a) * min(max(light.r, max(light.g, light.b)), 1.0));
        }
        """)

    static let tornReveal = EffectDef(
        "tornReveal", "Torn Paper Reveal", .transition, kind: .transition,
        about: "The picture is a sheet of paper that rips in two, and its halves part with white, fibrous edges to show the next picture.",
        tags: ["rip", "tear", "paper", "collage", "scrapbook", "split", "reveal"],
        params: [
            .angle("angle", "Tear", 78, "Which way the tear runs: 90 from top to bottom, 0 from left to right"),
            .percent("rough", "Raggedness", 100, 0...300, "How crooked the tear is"),
            .px("edge", "White Edge", 26, 0...200, "How much of the bare paper shows", slider: 0...80),
            .color("paper", "Paper", "#F7F3EA", "The inside of the paper, where it is torn").when("edge", over: 0),
            .percent("shadow", "Shadow", 70, 0...100, "What the lifted paper throws on the next picture"),
            .percent("lift", "Turning", 60, 0...300, "How much the halves turn as they are pulled away"),
            .seed(),
        ],
        presets: [EffectPreset("Across", ["angle": 5]), EffectPreset("Clean Rip", ["rough": 35, "edge": 10]), EffectPreset("Rough Cardboard", ["rough": 180, "edge": 54, "paper": "#C9A67A"]), EffectPreset("Diagonal", ["angle": 32, "lift": 120])],
        length: 0.9, shader: kit + """
        // A torn sheet, t from 0, whole, to 1, gone. free_: how far the nearest paper is, open: how far apart the halves are here.
        static float4 torn(FX fx, P p, float t, bool next, thread float& free_, thread float& open) {
          float2 d = float2(cos(p.angle), sin(p.angle)), n = float2(-d.y, d.x), q = fx.pos - fx.size * 0.5; float len = dot(abs(d), fx.size) * 0.5, wide = dot(abs(n), fx.size) * 0.5, px = fx.px, seed = float(p.seed) * 5.7; float4 top = 0.0; free_ = 1e5; open = 0.0;
          // First the tear runs through the sheet and opens behind its tip, then the halves are pulled away.
          float tip = mix(-len * 1.2, len * 1.6, smoothstep(0.0, 0.5, t)), pull = pow(clamp((t - 0.22) / 0.78, 0.0, 1.0), 1.9) * (wide + 170.0 * px), lean = 0.05 + 0.16 * p.lift * t;
          for (int k = -1; k <= 1; k += 2) {
            // Back to where this spot was before this half moved.
            float side = float(k), y = dot(q, d), away = lean * max(tip - y, 0.0) + pull; float2 at = turn(q - n * side * away - d * len, side * 0.10 * p.lift * pull / wide) + d * len; y = dot(at, d) / px;
            float line = ((fbm(float2(y / 240.0, seed), 2) - 0.5) * 150.0 + (fbm(float2(y / 34.0, seed + 9.0), 3) - 0.5) * 34.0) * p.rough * px, fine = (vnoise(float2(y / 4.0, seed + 3.0)) - 0.5) * 4.0 * min(p.rough, 1.0) * px;
            float x = side * (dot(at, n) - line) - fine, bare = p.edge * (0.25 + 1.3 * vnoise(float2(y / 60.0, seed + 20.0 * side)) + 0.35 * (vnoise(float2(y / 7.0, seed - 8.0 * side)) - 0.5)) * smoothstep(0.0, 26.0 * px, away);
            free_ = min(free_, max(-x, sdBox(at, fx.size * 0.5, 0.0))); open = max(open, away);
            float in_ = clamp(x + 0.5, 0.0, 1.0); if (in_ <= 0.0) continue;
            float2 uv = at / fx.size + 0.5; float4 s = next ? fx.to(uv) : fx.from(uv);
            // Bare paper has fibers and a soft step up to the printed side; the sheet curls up a little towards the tear.
            float fiber = 0.90 + 0.16 * vnoise(at / px / 5.0) - 0.10 * vnoise(at / px / 17.0), past = max(x - bare, 0.0) / px, white = clamp(bare - x + 0.5, 0.0, 1.0) * step(0.5 * px, bare);
            float4 paper = float4(p.paper.rgb * fiber * mix(0.86, 1.03, clamp(x / max(bare, 1.0), 0.0, 1.0)), 1.0) * s.a; s.rgb *= mix(1.0, 1.0 + 0.10 * exp(-past / 26.0) - 0.16 * exp(-past / 120.0), smoothstep(0.0, 40.0 * px, away));
            top = over(mix(s, paper, white) * in_, top);
          }
          return top;
        }
        float4 effect(FX fx, P p) {
          float t = within(fx), free_, open, px = fx.px; if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          float4 top = torn(fx, p, t, false, free_, open);
          // Nothing hid a title that comes, so its own two halves join.
          if (filled(fx).x < 0.5) { float a, b; return over(top, torn(fx, p, 1.0 - t, true, a, b)); }
          float4 c = fx.to(fx.uv); c.rgb *= 1.0 - p.shadow * (0.75 * exp(-max(free_, 0.0) / (30.0 * px)) + 0.3 * exp(-max(free_, 0.0) / (110.0 * px))) * smoothstep(0.0, 30.0 * px, open) * smoothstep(1.0, 0.85, t);
          return over(top, c);
        }
        """)

    static let halftoneCut = EffectDef(
        "halftoneCut", "Halftone Dots", .transition, kind: .transition,
        about: "Printed dots swell across the picture until they join, first in one color, then with the next picture in them, for a comic, pop or magazine style.",
        tags: ["dots", "comic", "print", "pop art", "raster", "circles", "manga"],
        params: [
            .px("size", "Dot Distance", 54, 6...600, "From one dot to the next", slider: 14...200),
            .choice("shape", "Shape", "circle", [("circle", "Circles"), ("diamond", "Diamonds"), ("square", "Squares"), ("line", "Lines")], "What the dots look like"),
            .angle("angle", "Direction", 20, "Which way the dots spread").when("spread", over: 0),
            .percent("spread", "Gradient", 90, 0...400, "From small to large dots across the frame; 0 lets all grow together"),
            .angle("screen", "Grid Angle", 30, "Turns the grid of dots"),
            .color("ink", "Ink", "#FFCF1F", "The dots that come first").when("lead", over: 0),
            .percent("lead", "Ink First", 35, 0...100, "How far the colored dots run ahead of the picture; 0 leaves them out"),
        ],
        presets: [EffectPreset("Plain", ["lead": 0, "size": 40]), EffectPreset("Pink Diamonds", ["shape": "diamond", "ink": "#FF3D8B", "size": 80]), EffectPreset("Speed Lines", ["shape": "line", "screen": 20, "ink": "#111111", "size": 60]), EffectPreset("Big Blue", ["size": 170, "ink": "#2B6CFF", "spread": 40])],
        length: 0.8, shader: kit + """
        // How far a dot of growth k reaches past a point (positive inside), in cells. At 1 it covers its cell and a little more: spare.
        static float dotAt(int shape, float2 v, float k, float spare) {
          if (k <= 0.0) return -9.0; v /= 1.0 + spare * pow(k, 8.0);
          if (shape == 0) return k * 0.73 - length(v);
          if (shape == 1) return (k * 1.03 - abs(v.x) - abs(v.y)) * 0.7071;
          if (shape == 2) return k * 0.52 - max(abs(v.x), abs(v.y));
          return k * 0.52 - abs(v.y);
        }
        float4 effect(FX fx, P p) {
          float t = within(fx), cell = max(p.size, 2.0), a = -9.0, b = -9.0; float2 d = float2(cos(p.angle), sin(p.angle)), g = turn(fx.pos - fx.size * 0.5, -p.screen) / cell, id = floor(g); float whole = dot(abs(d), fx.size) + cell * 2.0;
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 c = id + float2(x, y) + 0.5; float along = clamp(dot(turn(c * cell, p.screen), d) / whole + 0.5, 0.0, 1.0), u = t * (1.0 + p.spread + p.lead) - p.spread * along;
            a = max(a, dotAt(p.shape, g - c, clamp(u, 0.0, 1.0), 2.0 / cell)); b = max(b, dotAt(p.shape, g - c, clamp(u - p.lead, 0.0, 1.0), 2.0 / cell));
          }
          float4 c = fx.from(fx.uv), next = fx.to(fx.uv);
          if (p.lead > 0.0) c = mix(c, premul(p.ink.rgb, max(c.a, next.a)), clamp(a * cell + 0.5, 0.0, 1.0) * p.ink.a);
          return mix(c, next, clamp(b * cell + 0.5, 0.0, 1.0));
        }
        """)

    static let ditherCut = EffectDef(
        "ditherCut", "Dither Dissolve", .transition, kind: .transition,
        about: "The next picture arrives pixel by pixel in a fine pattern, as old computers and handheld games faded their screens.",
        tags: ["pixels", "8-bit", "pattern", "retro game", "dissolve", "bitmap", "ordered"],
        params: [
            .px("size", "Pixel Size", 9, 1...160, "Length of a pixel's side", slider: 2...50),
            .choice("pattern", "Pattern", "grid", [("grid", "Grid"), ("soft", "Even"), ("random", "Random"), ("lines", "Lines")], "The order in which neighboring pixels change"),
            .percent("spread", "Sweep", 120, 0...500, "0 changes the whole frame at once, more lets the change cross it"),
            TransitionKit.direction(90, "Which way the change crosses the frame"),
            .toggle("chunky", "Pixel Picture", true, "The pictures break into pixels as well while they change"),
            .percent("shades", "Few Colors", 60, 0...100, "Reduces the colors while the pictures change"),
        ],
        presets: [EffectPreset("Fine Fade", ["size": 3, "spread": 0, "shades": 0, "chunky": false, "pattern": "soft"]), EffectPreset("Chunky", ["size": 26, "shades": 90]), EffectPreset("Sand", ["pattern": "random", "size": 4, "spread": 200, "angle": 0, "shades": 0]), EffectPreset("Scan", ["pattern": "lines", "size": 8, "spread": 60])],
        assets: [.blueNoise],
        length: 0.7, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), size = max(p.size, 1.0); float2 cell = floor(fx.pos / size), mid = (cell + 0.5) * size / fx.size, d = float2(cos(p.angle), sin(p.angle));
          float along = dot((mid - 0.5) * fx.size, d) / (dot(abs(d), fx.size) + size * 2.0) + 0.5, k = clamp(t * (1.0 + p.spread) - p.spread * along, 0.0, 1.0);
          float m = p.pattern == 0 ? bayer8(cell) : (p.pattern == 1 ? fx.auxTile(0, (cell + 0.5) / 128.0).r * 0.98 + 0.01 : (p.pattern == 2 ? hash12(cell + 3.0) * 0.98 + 0.01 : fract(cell.y * 0.625) * 0.875 + bayer8(cell.xx) * 0.12 + 0.002));
          bool next = k > m; float busy = smoothstep(0.0, 0.12, k) * smoothstep(1.0, 0.88, k); float4 c = next ? fx.to(fx.uv) : fx.from(fx.uv); if (busy <= 0.0) return c;
          if (p.chunky) c = mix(c, next ? fx.to(mid) : fx.from(mid), min(busy * 3.0, 1.0));
          // Four steps for each color, with the pattern between them.
          float3 few = floor(plain(c) * 3.0 + m) / 3.0; c.rgb = mix(c.rgb, few * c.a, p.shades * busy); return c;
        }
        """)

    static let pixelMelt = EffectDef(
        "pixelMelt", "Pixel Melt", .transition, kind: .transition,
        about: "The picture turns into larger and larger blocks, changes, and sharpens into the next one, for games, reveals and censored jokes.",
        tags: ["pixels", "mosaic", "blocks", "censor", "8-bit", "low resolution"],
        params: [
            .px("size", "Block Size", 130, 4...1080, "The largest blocks, in the middle", slider: 20...400),
            .choice("shape", "Shape", "square", [("square", "Squares"), ("hexagon", "Hexagons")], "What the blocks look like"),
            .toggle("steps", "In Steps", true, "Blocks double in size in jumps instead of growing smoothly"),
            .percent("shuffle", "One by One", 60, 0...100, "Blocks change at random moments instead of fading together"),
            .percent("lines", "Grid Lines", 0, 0...100, "Dark seams between the blocks"),
            .seed(),
        ],
        presets: [EffectPreset("Honeycomb", ["shape": "hexagon", "steps": false, "lines": 40]), EffectPreset("Tiny", ["size": 36]), EffectPreset("Giant Blocks", ["size": 360, "shuffle": 100]), EffectPreset("Smooth", ["steps": false, "shuffle": 0])],
        length: 0.7, shader: kit + """
        // The middle of the six-sided cell a point is in, for cells 1 wide.
        static float2 hexagon(float2 q) { const float2 r = float2(1.0, 1.7320508); float2 a = (floor(q / r) + 0.5) * r, b = (floor(q / r + 0.5)) * r; return distance_squared(q, a) < distance_squared(q, b) ? a : b; }
        float4 effect(FX fx, P p) {
          float t = within(fx), e = 1.0 - abs(2.0 * t - 1.0), big = p.size / fx.px; e = min(e * 1.25, 1.0);
          // Block sizes in reference pixels: 1 at the ends, doubling on the way.
          float size = p.steps ? big * exp2(-floor((1.0 - e) * log2(max(big, 1.0)) + 0.5)) : exp2(e * log2(max(big, 1.0))); size *= fx.px;
          if (size < 1.5 || e <= 0.02) return mix(fx.from(fx.uv), fx.to(fx.uv), step(0.5, t));
          float2 q = (fx.pos - fx.size * 0.5) / size, mid = p.shape == 0 ? floor(q) + 0.5 : hexagon(q); float4 a = 0.0, b = 0.0;
          // An even look at the whole block gives its color.
          for (int i = 0; i < 16; i++) { float2 o = (float2(i % 4, i / 4) - 1.5) * 0.23, uv = clamp((mid + o) * size / fx.size + 0.5, 0.5 / fx.size, 1.0 - 0.5 / fx.size); a += fx.from(uv); b += fx.to(uv); }
          float turn_ = mix(0.5, hash12(mid * 7.0 + float(p.seed) * 3.1), p.shuffle), soft = mix(0.12, 0.02, p.shuffle), k = smoothstep(turn_ - soft, turn_ + soft, (t - 0.5) * 2.4 + 0.5); float4 c = mix(a, b, k) / 16.0;
          float2 v = abs(q - mid); float rim = p.shape == 0 ? 0.5 - max(v.x, v.y) : 0.5 - max(v.x, dot(v, float2(0.5, 0.8660254)));
          c.rgb *= 1.0 - p.lines * 0.7 * clamp(1.0 - rim * size / max(size * 0.045, 1.0), 0.0, 1.0) * smoothstep(4.0, 12.0, size / fx.px); return c;
        }
        """)
}
