import EditCore

enum TransitionEffects {
    static let all: [EffectDef] = classic + Transitions3D.all + TransitionsScreen.all + TransitionsLight.all + TransitionsPaper.all + TransitionsWarp.all + TransitionsY2K.all + TransitionsGraphic.all

    private static let classic: [EffectDef] = [crossfade, dipToColor, additiveDissolve, lumaDissolve, blurDissolve, wipe, clockWipe, iris, barnDoors, blinds, checkerWipe, slide, push, split,
                                               zoomThrough, crossZoom, whipPan, spin, stretchPan]

    private static let kit = TransitionKit.shader

    // MARK: Dissolves

    static let crossfade = EffectDef(
        "crossfade", "Cross Dissolve", .transition, kind: .transition,
        about: "One picture fades into the next, the quiet classic that suits everything.",
        tags: ["dissolve", "mix", "fade in", "fade out", "crossfade"],
        params: [],
        length: 1, shader: """
        float4 effect(FX fx, P p) { return mix(fx.from(fx.uv), fx.to(fx.uv), fx.progress); }
        """)

    static let dipToColor = EffectDef(
        "dipToColor", "Dip to Color", .transition, kind: .transition,
        about: "Fades to a color and out of it again: black for a pause or a new chapter, white for a memory.",
        tags: ["black", "white", "blink", "chapter", "fade in", "fade out", "fade to black", "fade to white", "in from black", "out to black"],
        params: [
            .color("color", "Color", "#000000", "The color in the middle"),
            .percent("hold", "Hold", 12, 0...90, "How long the color stays"),
            .percent("linger", "Lingering Light", 40, 0...100, "Parts unlike the color stay longest, so lights glow on while the rest goes dark, as on film"),
        ],
        presets: [EffectPreset("White", ["color": "#FFFFFF"]), EffectPreset("Long Black", ["hold": 45, "linger": 70]), EffectPreset("Violet", ["color": "#2A1458", "linger": 60])],
        stage: .moments, poster: 0.32, length: 1, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx); float2 full = filled(fx);
          // Where a film begins or ends, only half of it is left: the picture comes out of the color, or ends in it.
          if (!fx.hasFrom() && !fx.behind() && full.y > 0.0) t = 0.5 + 0.5 * t;
          if (!fx.hasTo() && !fx.behind() && full.x > 0.0) t *= 0.5;
          float k = min(t, 1.0 - t) / (0.5 - 0.5 * p.hold);
          float4 a = fx.from(fx.uv), b = fx.to(fx.uv); float turn_ = smoothstep(0.46, 0.54, t); float4 c = mix(a, b, turn_);
          float unlike = abs(luma(plain(c)) - luma(p.color.rgb));
          return mix(c, premul(p.color) * covered(fx, a.a, b.a, turn_), clamp(k * (1.0 + p.linger) - p.linger * unlike, 0.0, 1.0));
        }
        """)

    static let additiveDissolve = EffectDef(
        "additiveDissolve", "Light Dissolve", .transition, kind: .transition,
        about: "The pictures dissolve as light does: bright parts swell, lead the way and glow while the two overlap.",
        tags: ["additive", "film dissolve", "glow", "dream", "fade"],
        params: [
            .percent("glow", "Glow", 70, 0...300, "How much light spills while the pictures overlap"),
            .percent("lead", "Lights First", 60, 0...100, "How far bright parts run ahead of dark ones"),
            .px("radius", "Spread", 90, 5...400, "How far the glow reaches", slider: 5...250).when("glow", over: 0),
            .color("tint", "Tint", "#FFE9D2", "Colors the glow").when("glow", over: 0),
        ],
        presets: [EffectPreset("Subtle", ["glow": 0, "lead": 35]), EffectPreset("Dream", ["glow": 160, "radius": 180, "tint": "#FFD9F0"]), EffectPreset("Cold Light", ["glow": 120, "tint": "#BFE4FF"])],
        passes: [.run("lights", scale: 0.25), .blur(scale: 0.25) { $0["radius"] }, .run("effect")],
        length: 1, shader: kit + """
        // Both pictures as light, each part with its own timing: the brightest leaves last and arrives first.
        static float4 overlap(FX fx, P p) {
          float t = within(fx) * (1.0 + p.lead); float4 a = fx.from(fx.uv), b = fx.to(fx.uv);
          float3 u = toLight(a).rgb * (1.0 - easeInOut(t - p.lead * luma(plain(a)))), v = toLight(b).rgb * easeInOut(t - p.lead * (1.0 - luma(plain(b))));
          return float4(u + v - u * v, mix(a.a, b.a, easeInOut(within(fx))));
        }
        float4 lights(FX fx, P p) { float4 c = overlap(fx, p); return float4(c.rgb * smoothstep(0.08, 0.6, luma(c.rgb)), 0.0); }
        float4 effect(FX fx, P p) {
          float4 c = overlap(fx, p);
          float3 g = min(fx.prev().rgb * p.tint.rgb * p.tint.rgb * p.glow * 2.0 * hump(fx.progress), 1.0);
          c.rgb += g * (1.0 - min(c.rgb, 1.0));
          return fromLight(float4(c.rgb, max(c.a, max3(g.r, g.g, g.b) * 0.6)));
        }
        """)

    static let lumaDissolve = EffectDef(
        "lumaDissolve", "Luma Dissolve", .transition, kind: .transition,
        about: "The picture changes along its own brightness: shadows first or lights first, in organic shapes that follow what is in it.",
        tags: ["brightness", "threshold", "gradient", "organic", "key"],
        params: [
            .percent("softness", "Softness", 22, 0...100, "Soft fades, or shapes with an edge"),
            .choice("first", "First", "bright", [("bright", "Bright Parts"), ("dark", "Dark Parts")], "What changes first"),
            .choice("by", "Follow", "both", [("from", "Outgoing Picture"), ("to", "Incoming Picture"), ("both", "Both")], "Whose brightness decides"),
            .px("detail", "Smoothing", 14, 0...300, "Small for fine detail, large for big calm shapes", slider: 0...120),
        ],
        presets: [EffectPreset("Dark First", ["first": "dark", "softness": 35]), EffectPreset("Cut-out", ["softness": 2, "detail": 26]), EffectPreset("Mist", ["softness": 60, "detail": 90])],
        passes: [.run("tones", scale: 0.5), .blur(scale: 0.5) { $0["detail"] }, .run("spread", scale: 0.02), .run("effect")],
        length: 1, shader: kit + """
        float4 tones(FX fx, P p) { return float4(luma(plain(fx.from(fx.uv))), luma(plain(fx.to(fx.uv))), 0.0, 1.0); }
        // The average brightness of both pictures and how far they stray from it.
        float4 spread(FX fx, P p) {
          float2 m = 0.0, v = 0.0;
          for (int y = 0; y < 9; y++) for (int x = 0; x < 16; x++) { float2 c = fx.prev((float2(x, y) + 0.5) / float2(16, 9)).rg; m += c; v += c * c; }
          m /= 144.0; return float4(m, sqrt(max(v / 144.0 - m * m, 1e-4)));
        }
        float4 effect(FX fx, P p) {
          float4 s = fx.pass(2, 0.5);
          // Brightness as a rank from 0 to 1, so dark and bright pictures alike change at an even pace.
          float2 rank = 1.0 / (1.0 + exp(-1.7 * (fx.pass(1, fx.uv).rg - s.rg) / s.ba));
          float v = p.by == 0 ? rank.x : (p.by == 1 ? rank.y : (rank.x + rank.y) * 0.5), soft = max(p.softness, 0.004);
          if (p.first == 0) v = 1.0 - v;
          return mix(fx.from(fx.uv), fx.to(fx.uv), easeInOut((within(fx) * (1.0 + soft) - v) / soft));
        }
        """)

    static let blurDissolve = EffectDef(
        "blurDissolve", "Blur Dissolve", .transition, kind: .transition,
        about: "The lens loses focus, the pictures melt together, and the next one comes into focus, for soft, dreamy and expensive-looking cuts.",
        tags: ["defocus", "focus pull", "bokeh", "lens", "soft"],
        params: [
            .px("radius", "Blur", 70, 0...400, "How far out of focus it gets", slider: 0...200),
            .percent("overlap", "Overlap", 55, 5...100, "How long both pictures show at once"),
            .percent("lights", "Lights", 50, 0...100, "Bright spots grow into glowing discs").when("radius", over: 0),
        ],
        presets: [EffectPreset("Hint", ["radius": 24, "lights": 20]), EffectPreset("City Lights", ["radius": 110, "lights": 100]), EffectPreset("Quick Refocus", ["radius": 90, "overlap": 15])],
        passes: [.run("blend", scale: 0.5), .run("fill", scale: 0.5), .run("lens", scale: 0.5), .run("fill", scale: 0.5), .run("effect")],
        length: 0.8, shader: kit + """
        static float4 both(FX fx, P p) { float w = p.overlap * 0.5; return mix(fx.from(fx.uv), fx.to(fx.uv), smoothstep(0.5 - w, 0.5 + w, within(fx))); }
        static float reach(FX fx, P p) { return p.radius * hump(fx.progress); }
        float4 blend(FX fx, P p) { return toLight(both(fx, p)); }
        // A disc of samples, like light through a round aperture. Bright spots weigh more, so they stay bright discs.
        static float4 disc(FX fx, float r, int n, float lights) {
          float4 sum = 0.0; float all = 0.0;
          for (int i = 0; i < n; i++) {
            float a = float(i) * 2.399963, d = sqrt((float(i) + 0.5) / float(n)) * r;
            float4 c = fx.prev(fx.uv + float2(cos(a), sin(a)) * d / fx.size); float w = 1.0 + lights * 18.0 * pow(luma(c.rgb), 1.5);
            sum += c * w; all += w;
          }
          return sum / all;
        }
        // A wide disc needs few samples when a small one goes over the picture before and after it.
        float4 lens(FX fx, P p) { return disc(fx, reach(fx, p), 56, p.lights); }
        float4 fill(FX fx, P p) { return disc(fx, reach(fx, p) * 0.17, 14, p.lights); }
        float4 effect(FX fx, P p) { return mix(both(fx, p), fromLight(fx.prev()), smoothstep(0.5, 3.0, reach(fx, p))); }
        """)

    // MARK: Wipes

    private static let softness = ParamSpec.px("softness", "Softness", 24, 0...2000, "Width of the soft edge", slider: 0...500)
    private static func line(_ width: Double = 0) -> ParamSpec { .px("line", "Line", width, 0...200, "A line along the edge; 0 for none", slider: 0...60) }
    private static let lineColor = ParamSpec.color("color", "Line Color", "#FFFFFF").when("line", over: 0)

    static let wipe = EffectDef(
        "wipe", "Wipe", .transition, kind: .transition,
        about: "A straight edge crosses the frame and leaves the next picture behind it, clean and clear for before-and-after shots and changes of place.",
        tags: ["linear", "edge", "before after", "sweep"],
        params: [.angle("angle", "Direction", 0, "Which way the edge moves: 0 right, 90 down, 180 left"), softness, line(), lineColor],
        presets: [EffectPreset("Hard Diagonal", ["angle": 25, "softness": 0]), EffectPreset("White Line", ["softness": 0, "line": 10]), EffectPreset("Gradient", ["softness": 420]),
                  EffectPreset("Down", ["angle": 90, "softness": 60])],
        length: 0.7, shader: kit + """
        float4 effect(FX fx, P p) {
          float2 d = float2(cos(p.angle), sin(p.angle)); float whole = dot(abs(d), fx.size);
          float soft = max(p.softness, shutter(fx, 1.0) * whole * 0.5), room = 0.5 * whole + soft + 0.5 * p.line + 1.0;
          return joined(fx.from(fx.uv), fx.to(fx.uv), mix(-room, room, within(fx)) - dot(fx.pos - fx.size * 0.5, d), soft, p.line, p.color);
        }
        """)

    static let clockWipe = EffectDef(
        "clockWipe", "Clock Wipe", .transition, kind: .transition,
        about: "A hand sweeps around like on a clock and uncovers the next picture, which tells viewers that time has passed.",
        tags: ["radial", "time", "sweep", "pie", "countdown"],
        params: [
            .angle("angle", "Start", 0, "Where the hand starts: 0 is twelve o'clock"),
            .integer("hands", "Hands", 1, 1...12, "More hands share the way around"),
            .toggle("reverse", "Counterclockwise", false, "The hand runs backwards"),
            .percent("softness", "Softness", 4, 0...100, "Width of the soft edge behind the hand"),
            line(), lineColor,
            TransitionKit.center("Where the hand turns"),
        ],
        presets: [EffectPreset("Two Hands", ["hands": 2]), EffectPreset("Radar", ["softness": 55]), EffectPreset("White Hand", ["softness": 0, "line": 10]), EffectPreset("Fan", ["hands": 8, "softness": 0])],
        length: 0.8, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), sector = TAU / float(p.hands); float2 q = (fx.uv - p.center) * fx.size; float r = max(length(q), 0.5);
          float a = (clockAngle(q) - p.angle) * (p.reverse ? -1.0 : 1.0); a -= floor(a / sector) * sector;
          float soft = max(p.softness * sector * 0.5, 0.6 / r), hand = mix(-soft, sector + soft, t);
          // Where a sector starts, the end of the one before is next to it: mix the two over one pixel.
          float b = a < sector * 0.5 ? sector : 0.0, seam = clamp(0.5 + min(a, sector - a) * r, 0.5, 1.0);
          float k = mix(smoothstep(-soft, soft, hand - b), smoothstep(-soft, soft, hand - a), seam);
          float4 c = mix(fx.from(fx.uv), fx.to(fx.uv), k);
          float off = abs(a - hand), d = off < PI * 0.5 ? r * sin(off) : r;
          float ink = clamp(p.line * 0.5 - d + 0.5, 0.0, 1.0) * min(p.line, 1.0) * p.color.a * smoothstep(0.0, 0.04, t) * smoothstep(1.0, 0.96, t), body = max(fx.from(fx.uv).a, fx.to(fx.uv).a);
          return mix(c, float4(p.color.rgb * body, body), ink);
        }
        """)

    /// How large a shape has to be to reach a point: the outline of size s is where this is s. Also used by the star and heart wipes.
    static let shapes = """
    // Shapes around (0, 0) that grow from their middle: 0 circle, 1 square, 2 diamond, 3 star, 4 heart, 5 polygon.
    static float reach(float2 q, int shape, int n, float notch) {
      if (shape == 0) return length(q);
      if (shape == 1) return max(abs(q.x), abs(q.y));
      if (shape == 2) return abs(q.x) + abs(q.y);
      float r = max(length(q), 1e-6);
      if (shape == 4) {
        // A square on its corner with two round lobes, seen from a point (0, 0.6) above its tip. The way out of it in this direction:
        float2 u = float2(abs(q.x), -q.y) / r; float side = 0.6 / max(u.x - u.y, 1e-6), b = dot(float2(-0.25, -0.15), u);
        return r / (u.x > u.y && side * u.x <= 0.5 ? side : sqrt(b * b + 0.04) - b);
      }
      float sector = TAU / float(n), a = abs(fract(clockAngle(q) / sector + 0.5) - 0.5) * sector;
      if (shape == 5) return r * cos(sector * 0.5 - a) / cos(sector * 0.5);
      // The edge runs from a tip (at 1) to the notch beside it.
      float2 tip = float2(0.0, 1.0), e = float2(sin(sector * 0.5), cos(sector * 0.5)) * notch - tip, u = float2(sin(a), cos(a));
      return r * (u.x * e.y - u.y * e.x) / (tip.x * e.y - tip.y * e.x);
    }
    // How fast that changes at most, for soft edges and lines measured in pixels.
    static float steepest(int shape, int n, float notch) {
      if (shape < 2) return 1.0;
      if (shape == 2) return 1.4143;
      if (shape == 4) return 3.54;
      float a = PI / float(n); return shape == 5 ? 1.0 / cos(a) : length(float2(sin(a) * notch, cos(a) * notch - 1.0)) / (sin(a) * notch);
    }
    // The size at which a shape around c covers the whole frame: its corners decide, and what lies behind the shape's notches.
    static float covering(FX fx, float2 c, int shape, int n, float notch) {
      float2 a = -c * float2(fx.aspect, 1.0), b = (1.0 - c) * float2(fx.aspect, 1.0); float far = 0.0;
      for (int i = 0; i < 4; i++) far = max(far, reach(float2(i & 1 ? b.x : a.x, i >> 1 ? b.y : a.y), shape, n, notch));
      int notches = shape == 3 ? n : (shape == 4 ? 1 : 0);
      for (int i = 0; i < notches; i++) {
        float w = shape == 4 ? 0.0 : (float(i) + 0.5) * TAU / float(n); float2 u = float2(sin(w), -cos(w)); u += select(float2(0.0), float2(1e-5), abs(u) < 1e-5);
        float2 lo = min(a / u, b / u), hi = max(a / u, b / u); float in_ = max(max(lo.x, lo.y), 0.0), out_ = min(hi.x, hi.y);
        if (out_ > in_) far = max(far, reach(u * out_, shape, n, notch));
      }
      return far;
    }

    """

    static let iris = EffectDef(
        "iris", "Iris", .transition, kind: .transition,
        about: "A circle, star, heart or other shape opens onto the next picture or closes around the last one, to end a story or point at a detail.",
        tags: ["circle", "star", "heart", "diamond", "shape", "spotlight", "cartoon", "mask", "shape mask"],
        params: [
            .choice("shape", "Shape", "circle", [("circle", "Circle"), ("square", "Square"), ("diamond", "Diamond"), ("star", "Star"), ("heart", "Heart"), ("polygon", "Polygon")], "What the opening looks like"),
            .integer("sides", "Corners", 6, 3...12, "Of the star or polygon").when("shape", "star", "polygon"),
            .choice("move", "Move", "open", [("open", "Opens on the New"), ("close", "Closes on the Old")], "The shape grows with the new picture in it, or shrinks around the old one"),
            ParamSpec.px("softness", "Softness", 6, 0...2000, "Width of the soft edge", slider: 0...500),
            .angle("turn", "Turn", 0, "How far the shape turns on its way", -720...720).when("shape", "square", "diamond", "star", "heart", "polygon"),
            line(), lineColor,
            TransitionKit.center("The middle of the shape"),
        ],
        presets: [EffectPreset("Cartoon Ending", ["move": "close", "softness": 0]), EffectPreset("Spotlight", ["softness": 260]), EffectPreset("Turning Diamond", ["shape": "diamond", "turn": 90, "line": 12, "softness": 0]),
                  EffectPreset("Star", ["shape": "star", "sides": 5, "turn": 72, "softness": 0]), EffectPreset("Hexagon", ["shape": "polygon", "turn": 60, "line": 8, "softness": 0])],
        length: 0.7, shader: kit + shapes + """
        float4 effect(FX fx, P p) {
          float t = within(fx), h = fx.size.y; bool open = p.move == 0; float2 q = turn(fx.centered(p.center), p.turn * (open ? t - 1.0 : t));
          float far = covering(fx, p.center, p.shape, p.sides, 0.45);
          float soft = max(p.softness, shutter(fx, 1.0) * far * h * 0.5 / steepest(p.shape, p.sides, 0.45)), room = (soft + p.line * 0.5 + 1.0) / h * steepest(p.shape, p.sides, 0.45);
          float size = mix(-room, far + room, open ? t : 1.0 - t), e = 0.7 / h, v = reach(q, p.shape, p.sides, 0.45);
          // The outline's distance in pixels, from how fast the value changes here.
          float2 g = float2(reach(q + float2(e, 0.0), p.shape, p.sides, 0.45) - reach(q - float2(e, 0.0), p.shape, p.sides, 0.45), reach(q + float2(0.0, e), p.shape, p.sides, 0.45) - reach(q - float2(0.0, e), p.shape, p.sides, 0.45)) / (2.0 * e);
          float d = (size - v) / max(length(g), 0.3) * h;
          return joined(fx.from(fx.uv), fx.to(fx.uv), open ? d : -d, soft, p.line, p.color);
        }
        """)

    static let barnDoors = EffectDef(
        "barnDoors", "Barn Doors", .transition, kind: .transition,
        about: "Two edges run apart from the middle, or meet there, and uncover the next picture.",
        tags: ["open", "close", "elevator", "curtain", "wipe"],
        params: [
            .angle("angle", "Direction", 0, "0 opens sideways, 90 up and down"),
            .choice("move", "Move", "open", [("open", "Open from the Middle"), ("close", "Close from the Sides")], "From the middle to the sides, or from the sides to the middle"),
            softness, line(), lineColor,
        ],
        presets: [EffectPreset("Eyelids", ["angle": 90, "move": "close", "softness": 90]), EffectPreset("Slanted", ["angle": 30, "softness": 0]), EffectPreset("White Lines", ["softness": 0, "line": 10])],
        length: 0.7, shader: kit + """
        float4 effect(FX fx, P p) {
          float2 d = float2(cos(p.angle), sin(p.angle)); float t = within(fx), half_ = dot(abs(d), fx.size) * 0.5;
          float soft = max(p.softness, shutter(fx, 1.0) * half_ * 0.5), room = soft + 0.5 * p.line + 1.0;
          float x = abs(dot(fx.pos - fx.size * 0.5, d)), at = mix(-room, half_ + room, p.move == 0 ? t : 1.0 - t);
          return joined(fx.from(fx.uv), fx.to(fx.uv), p.move == 0 ? at - x : x - at, soft, p.line, p.color);
        }
        """)

    static let blinds = EffectDef(
        "blinds", "Blinds", .transition, kind: .transition,
        about: "The frame splits into slats that turn over, or are wiped, to show the next picture.",
        tags: ["venetian", "slats", "strips", "louver", "shutter"],
        params: [
            .px("size", "Slat Width", 135, 8...2000, "From one slat to the next", slider: 20...500),
            .angle("angle", "Direction", 90, "Across the slats: 90 makes horizontal slats, 0 upright ones"),
            .choice("style", "Style", "turn", [("turn", "Turn Over"), ("wipe", "Wipe")], "The slats turn in space, or the new picture simply grows on each"),
            .percent("stagger", "One by One", 150, 0...400, "0 turns all slats together, more makes a wave"),
            .percent("shade", "Shading", 50, 0...100, "Light and shadow on turning slats").when("style", "turn"),
            ParamSpec.px("softness", "Softness", 6, 0...500, "Width of the soft edges", slider: 0...200).when("style", "wipe"),
            .color("backdrop", "Backdrop", "#0D0C12A6", "Lies over the next picture between the slats; make it solid to hide what comes").when("style", "turn"),
        ],
        presets: [EffectPreset("Upright Slats", ["angle": 0, "size": 160]), EffectPreset("All at Once", ["stagger": 0, "size": 180]), EffectPreset("Diagonal Strips", ["style": "wipe", "angle": 35, "stagger": 120, "size": 110]),
                  EffectPreset("Soft Strips", ["style": "wipe", "softness": 90, "size": 220, "stagger": 40])],
        length: 0.8, shader: kit + """
        // How far slat i is on its way.
        static float turned(FX fx, P p, float i, float n, float t) { return clamp(t * (1.0 + p.stagger) - p.stagger * clamp(i, 0.0, n - 1.0) / max(n - 1.0, 1.0), 0.0, 1.0); }
        static float wiped(FX fx, P p, float x, float i, float n, float wide) {
          float m = p.softness + 0.5; return smoothstep(-m, m, mix(-m, wide + m, turned(fx, p, i, n, within(fx))) - clamp(x - i, 0.0, 1.0) * wide);
        }
        float4 effect(FX fx, P p) {
          float2 d = float2(cos(p.angle), sin(p.angle)), q = fx.pos - fx.size * 0.5;
          float whole = dot(abs(d), fx.size), n = max(1.0, round(whole / p.size)), wide = whole / n, x = dot(q, d) / wide + n * 0.5, i = floor(x), f = x - i;
          if (p.style == 1) {
            // Next to a slat's edge its neighbor shows through half a pixel, which keeps slanted edges smooth.
            float k = mix(wiped(fx, p, x, f < 0.5 ? i - 1.0 : i + 1.0, n, wide), wiped(fx, p, x, i, n, wide), clamp(0.5 + min(f, 1.0 - f) * wide, 0.5, 1.0));
            return mix(fx.from(fx.uv), fx.to(fx.uv), k);
          }
          float2 full = filled(fx), across = float2(-d.y, d.x); float open = shutter(fx, 1.0) * (1.0 + p.stagger), along = dot(q, across); float4 sum = 0.0, back = over(behind(p.backdrop, full), fx.to(fx.uv) * min(full.x, full.y));
          const int N = 8;
          for (int k = 0; k < N; k++) {
            float t = within(fx) + open * ((float(k) + speck(fx)) / float(N) - 0.5), a = turned(fx, p, i, n, t) * PI, c = max(abs(cos(a)), 1e-3);
            float y = (f - 0.5) / c, near = 1.0 + y * sin(a) * wide / fx.size.y * 0.7;
            float edge_ = mix(1.0, clamp((0.5 - abs(y)) * wide * c + 0.5, 0.0, 1.0), smoothstep(0.0, 0.02, sin(a)));
            float2 at = (d * (i + 0.5 + y - n * 0.5) * wide + across * along * near) / fx.size + 0.5;
            float4 s = a < PI * 0.5 ? fx.from(at, full.x > 0.5 ? 2 : 0) : fx.to(at, full.y > 0.5 ? 2 : 0);
            // Turning away it falls into shadow; the other side comes around with a glint of light.
            s.rgb *= a < PI * 0.5 ? mix(1.0, c, p.shade) : 1.0 + p.shade * 0.9 * sin(a) * (1.0 - 1.6 * sin(a) * sin(a) * sin(a));
            sum += over(s * edge_, back);
          }
          return sum / float(N);
        }
        """)

    static let checkerWipe = EffectDef(
        "checkerWipe", "Checker Wipe", .transition, kind: .transition,
        about: "Every other square changes and then the rest, like a checkerboard that fills up, for a graphic and playful cut.",
        tags: ["checkerboard", "squares", "grid", "tiles", "game"],
        params: [
            .px("size", "Square Size", 180, 12...2000, "Length of a square's side", slider: 30...540),
            TransitionKit.direction(0, "Which way the squares fill: 0 right, 90 down"),
            .percent("turns", "Take Turns", 100, 0...100, "0 fills all squares together, 100 one half after the other"),
            .percent("sweep", "Sweep", 60, 0...300, "How far the change runs across the picture instead of starting everywhere"),
            ParamSpec.px("softness", "Softness", 0, 0...500, "Width of the soft edges", slider: 0...200),
        ],
        presets: [EffectPreset("Everywhere", ["sweep": 0]), EffectPreset("Small Squares Down", ["size": 90, "angle": 90, "sweep": 150]), EffectPreset("Soft", ["softness": 90, "size": 270])],
        length: 0.8, shader: kit + """
        float4 effect(FX fx, P p) {
          float2 d = float2(cos(p.angle), sin(p.angle)), q = fx.pos - fx.size * 0.5, g = q / p.size + 0.5, id = floor(g);
          float odd = fmod(abs(id.x + id.y), 2.0), at = clamp(dot(id * p.size, d) / dot(abs(d), fx.size) + 0.5, 0.0, 1.0);
          float t = clamp(within(fx) * (1.0 + p.turns + p.sweep) - p.turns * odd - p.sweep * at, 0.0, 1.0);
          float wide = p.size * (abs(d.x) + abs(d.y)), x = dot(g - id - 0.5, d) * p.size + wide * 0.5, m = max(p.softness, 0.5);
          return mix(fx.from(fx.uv), fx.to(fx.uv), smoothstep(-m, m, mix(-m, wide + m, t) - x));
        }
        """)

    // MARK: Moves

    static let slide = EffectDef(
        "slide", "Slide", .transition, kind: .transition,
        about: "The new picture slides over the old one with a soft shadow, or the old one slides away, calm and modern for lists and chapters.",
        tags: ["cover", "uncover", "over", "card", "swipe up", "up", "slide in", "slide over"],
        params: [
            TransitionKit.direction(180),
            .choice("move", "Move", "cover", [("cover", "New Slides In"), ("uncover", "Old Slides Away")], "The new picture comes in on top, or the old one leaves from the top"),
            .percent("follow", "Follow", 25, 0...100, "How far the picture underneath moves along"),
            .percent("dim", "Dim", 45, 0...100, "How dark the picture underneath gets"),
            .percent("shadow", "Shadow", 60, 0...100, "Shadow at the edge of the upper picture"),
            TransitionKit.motionBlur(),
        ],
        presets: [EffectPreset("Slide Away", ["move": "uncover"]), EffectPreset("Rise", ["angle": -90, "follow": 10]), EffectPreset("Flat", ["follow": 0, "dim": 0, "shadow": 0]), EffectPreset("From the Corner", ["angle": 210, "shadow": 80])],
        length: 0.7, curve: "smooth", shader: kit + """
        // Whether a point of the upper picture lies behind its front edges (x, y: distance past them in pixels when not).
        static float2 beyond(FX fx, float2 q, float2 way) { return float2(way.x < 0.0 ? -q.x : (way.x > 0.0 ? q.x - 1.0 : -1.0), way.y < 0.0 ? -q.y : (way.y > 0.0 ? q.y - 1.0 : -1.0)) * fx.size; }
        float4 effect(FX fx, P p) {
          float2 full = filled(fx), way = travel(fx, p.angle) / fx.size; bool cover = p.move == 0; float open = shutter(fx, p.blur); float4 sum = 0.0;
          // A title is not covered by what comes, so it goes all the way and stays bright.
          float under = cover ? full.x : full.y, follow = mix(1.0, p.follow, under), dim = p.dim * under;
          const int N = 16;
          for (int i = 0; i < N; i++) {
            float t = fx.progress + open * ((float(i) + speck(fx)) / float(N) - 0.5), u = clamp(t, 0.0, 1.0);
            float2 a = fx.uv - way * (cover ? follow * t : t), b = fx.uv - way * (cover ? t - 1.0 : follow * (t - 1.0));
            float2 off = cover ? beyond(fx, b, way) : beyond(fx, a, -way);
            if (max(off.x, off.y) <= 0.0) { sum += cover ? toFar(fx, b, full) : fromFar(fx, a, full); continue; }
            float4 low = cover ? fromFar(fx, a, full) : toFar(fx, b, full);
            low.rgb *= 1.0 - dim * (cover ? u : 1.0 - u);
            // The shadow needs a solid edge to fall from.
            float edge_ = (cover ? fx.to(clamp(b, 0.003, 0.997)).a : fx.from(clamp(a, 0.003, 0.997)).a) * smoothstep(0.0, 0.1, u) * smoothstep(1.0, 0.9, u);
            low.rgb *= 1.0 - p.shadow * edge_ * 0.85 * exp(-length(max(off, 0.0)) / (55.0 * fx.px));
            sum += low;
          }
          return sum / float(N);
        }
        """)

    static let push = EffectDef(
        "push", "Push", .transition, kind: .transition,
        about: "The new picture pushes the old one out of the frame, good for lists, steps and side-by-side stories.",
        tags: ["move", "shove", "next", "carousel", "scroll", "swipe up", "swipe left"],
        params: [
            TransitionKit.direction(180),
            TransitionKit.motionBlur(),
            .px("gap", "Gap", 0, 0...1000, "Space between the pictures", slider: 0...200),
            .color("color", "Backdrop", "#0D0C12", "Fills the gap, and the room around pictures that step back"),
            .percent("depth", "Step Back", 0, 0...60, "How much both pictures shrink while they move"),
        ],
        presets: [EffectPreset("Up", ["angle": -90]), EffectPreset("Film Gap", ["gap": 60]), EffectPreset("Step Back", ["depth": 18, "gap": 40]), EffectPreset("Diagonal", ["angle": 215])],
        length: 0.7, curve: "smooth", shader: kit + """
        float4 effect(FX fx, P p) {
          float2 full = filled(fx), d = float2(cos(p.angle), sin(p.angle)); if (abs(d.x) < 1e-5) d.x = 0.0; if (abs(d.y) < 1e-5) d.y = 0.0;
          float2 way = d * (dot(abs(d), fx.size) + p.gap), lead = float2(d.x > 0.0 ? fx.size.x : 0.0, d.y > 0.0 ? fx.size.y : 0.0);
          float open = shutter(fx, p.blur), back = 1.0 - p.depth * easeInOut(min(min(within(fx), 1.0 - within(fx)) * 3.0, 1.0)); float4 sum = 0.0, gap = behind(p.color, full);
          float2 pos = (fx.pos - fx.size * 0.5) / back + fx.size * 0.5;
          const int N = 20;
          for (int i = 0; i < N; i++) {
            float t = fx.progress + open * ((float(i) + speck(fx)) / float(N) - 0.5);
            float2 a = pos - way * t, b = a + way; float x = dot(b - lead, d);
            bool axis = d.x == 0.0 || d.y == 0.0; float side = axis ? abs(dot(pos - fx.size * 0.5, float2(-d.y, d.x))) - 0.5 * dot(abs(d.yx), fx.size) : -1.0;
            if (side > 0.0 && back < 1.0) sum += gap;
            else if (x > p.gap) sum += fromFar(fx, a / fx.size, full);
            else if (x > 0.0) sum += gap;
            else sum += toFar(fx, b / fx.size, full);
          }
          return sum / float(N);
        }
        """)

    static let split = EffectDef(
        "split", "Split", .transition, kind: .transition,
        about: "The picture is cut in two and its halves part to reveal the next one behind them.",
        tags: ["halves", "cut", "part", "open", "slice"],
        params: [
            .angle("angle", "Direction", 0, "Where the halves go: 0 left and right, 90 up and down"),
            .choice("move", "Move", "apart", [("apart", "Apart"), ("along", "Along the Cut")], "Halves part, or slide past each other"),
            .percent("zoom", "Zoom", 18, 0...100, "The new picture settles from this much larger"),
            .percent("shadow", "Shadow", 60, 0...100, "Shadow of the halves on the new picture"),
            TransitionKit.motionBlur(),
        ],
        presets: [EffectPreset("Up and Down", ["angle": 90]), EffectPreset("Slash", ["angle": 28, "move": "along", "zoom": 30]), EffectPreset("Slanted", ["angle": -24, "shadow": 80])],
        length: 0.7, curve: "smooth", shader: kit + """
        float4 effect(FX fx, P p) {
          float2 d = float2(cos(p.angle), sin(p.angle)), along = travel(fx, p.angle + PI * 0.5), q = fx.pos - fx.size * 0.5, full = filled(fx); bool apart = p.move == 0;
          float half_ = dot(abs(d), fx.size) * 0.5, x = dot(q, d), side = x < 0.0 ? -1.0 : 1.0, open = shutter(fx, p.blur); float4 sum = 0.0;
          const int N = 14;
          for (int i = 0; i < N; i++) {
            float t = clamp(within(fx) + open * ((float(i) + speck(fx)) / float(N) - 0.5), 0.0, 1.0), gap = t * (half_ + 1.0);
            float2 a = (q - (apart ? d * gap : along * t) * side) / fx.size + 0.5;
            // How far this point is from the halves, in pixels.
            float off = apart ? gap - abs(x) : max(abs(a.x - 0.5) - 0.5, abs(a.y - 0.5) - 0.5) * fx.size.y;
            if (off <= 0.0) { sum += fx.from(a, 2); continue; }
            float4 low = toFar(fx, (fx.uv - 0.5) / (1.0 + p.zoom * (1.0 - t)) + 0.5, full);
            low.rgb *= 1.0 - p.shadow * full.x * 0.8 * exp(-off / (60.0 * fx.px)) * smoothstep(1.0, 0.8, t);
            sum += low;
          }
          return sum / float(N);
        }
        """)

    // MARK: Fast moves. Each is drawn twice: once with samples far apart, then again to fill the gaps between them, which makes long smears perfectly smooth.

    static let zoomThrough = EffectDef(
        "zoomThrough", "Zoom Through", .transition, kind: .transition,
        about: "Races into the picture and comes out of the next one in a single motion-blurred move, the modern cut of travel and music videos.",
        tags: ["zoom in", "zoom out", "smooth zoom", "seamless", "punch", "travel"],
        params: [
            .number("zoom", "Zoom", 7, 1.2...60, .times, "How far it travels in all", slider: 1.5...20),
            .choice("way", "Way", "in", [("in", "In"), ("out", "Out")], "Fly into the picture, or back out of it"),
            TransitionKit.motionBlur(180),
            .angle("twist", "Twist", 0, "Turns while it travels", -720...720),
            TransitionKit.center("The point it races towards"),
        ],
        presets: [EffectPreset("Out", ["way": "out"]), EffectPreset("Corkscrew", ["twist": 90, "zoom": 8]), EffectPreset("Gentle", ["zoom": 2.5, "blur": 100]), EffectPreset("Hyper", ["zoom": 22, "blur": 260])],
        passes: [.run("move"), .run("effect")],
        shader: kit + """
        // The move from 0 to 1: the old picture grows away, the new one starts small and lands at its size. Mirrored copies surround both.
        static float2 seen(FX fx, P p, float v) { return fx.uncentered(turn(fx.centered(p.center), -p.twist * v) * exp2(-log2(p.zoom) * v * (p.way == 0 ? 1.0 : -1.0)), p.center); }
        static float smear(FX fx, P p) { return min(shutter(fx, p.blur) * accentSpeed(fx.progress, 1.7), 0.7); }
        float4 move(FX fx, P p) {
          float2 full = filled(fx); float x = accent(fx.progress, 1.7), s = smear(fx, p); float4 sum = 0.0;
          const int N = 22;
          for (int i = 0; i < N; i++) {
            float v = x + s * ((float(i) + 0.5) / float(N) - 0.5), k = smoothstep(0.44, 0.56, v);
            if (k < 1.0) sum += toLight(fromFar(fx, seen(fx, p, v), full)) * (1.0 - k);
            if (k > 0.0) sum += toLight(toFar(fx, seen(fx, p, v - 1.0), full)) * k;
          }
          return sum / float(N);
        }
        float4 effect(FX fx, P p) {
          float4 sum = 0.0; float s = smear(fx, p) / 22.0;
          for (int i = 0; i < 10; i++) sum += fx.prev(seen(fx, p, s * ((float(i) + 0.5) / 10.0 - 0.5)), 2);
          return fromLight(sum / 10.0);
        }
        """)

    static let crossZoom = EffectDef(
        "crossZoom", "Cross Zoom", .transition, kind: .transition,
        about: "The picture bursts into streaks towards you, melts into the next one, and that one gathers again, for a hit of energy between shots.",
        tags: ["zoom blur", "radial", "burst", "explosion", "energy"],
        params: [
            .percent("strength", "Strength", 60, 5...200, "Length of the streaks"),
            .percent("zoom", "Zoom", 40, 0...300, "How much closer the pictures come in the middle"),
            .percent("light", "Light", 35, 0...200, "Brightens the burst"),
            TransitionKit.center("Where the streaks come from"),
        ],
        presets: [EffectPreset("Soft", ["strength": 28, "zoom": 15, "light": 10]), EffectPreset("Blast", ["strength": 130, "zoom": 120, "light": 90]), EffectPreset("From Below", ["center": .point(Vec2(50, 100))])],
        passes: [.run("burst"), .run("effect")],
        shader: kit + """
        static float2 seen(FX fx, P p, float grow) { return (fx.uv - p.center) * exp2(-grow) + p.center; }
        static float smear(FX fx, P p) { return p.strength * 1.6 * pow(hump(fx.progress), 1.3); }
        float4 burst(FX fx, P p) {
          float2 full = filled(fx); float h = hump(fx.progress), z = log2(1.0 + p.zoom) * h, s = smear(fx, p), k = smoothstep(0.3, 0.7, within(fx)); float4 sum = 0.0; float all = 0.0;
          const int N = 24;
          for (int i = 0; i < N; i++) {
            // Streaks reach outwards and thin out.
            float x = (float(i) + 0.5) / float(N), w = 1.0 - 0.75 * x; float2 q = seen(fx, p, z + s * x);
            if (k < 1.0) sum += toLight(fromFar(fx, q, full)) * w * (1.0 - k);
            if (k > 0.0) sum += toLight(toFar(fx, q, full)) * w * k;
            all += w;
          }
          sum /= all; sum.rgb *= 1.0 + p.light * h * (1.0 + 2.0 * exp(-4.0 * length(fx.centered(p.center))));
          return sum;
        }
        float4 effect(FX fx, P p) {
          float4 sum = 0.0; float s = smear(fx, p) / 24.0;
          for (int i = 0; i < 10; i++) sum += fx.prev(seen(fx, p, s * ((float(i) + 0.5) / 10.0 - 0.5)));
          return fromLight(sum / 10.0);
        }
        """)

    static let whipPan = EffectDef(
        "whipPan", "Whip Pan", .transition, kind: .transition,
        about: "The camera whips away so fast that everything smears and lands on the next picture, which hides the cut and keeps the pace up.",
        tags: ["swish", "pan", "fast", "smear", "camera", "action"],
        params: [
            .number("distance", "Distance", 2.5, 0.5...10, .times, "How many frame widths it covers", slider: 0.5...6),
            TransitionKit.direction(180),
            TransitionKit.motionBlur(220),
            .percent("lights", "Light Streaks", 40, 0...100, "Bright spots draw glowing lines"),
        ],
        presets: [EffectPreset("Up", ["angle": -90]), EffectPreset("Quick Nudge", ["distance": 1, "blur": 120]), EffectPreset("Neon Streaks", ["distance": 4, "blur": 260, "lights": 100]), EffectPreset("Tilted", ["angle": 200, "distance": 3])],
        passes: [.run("move"), .run("effect")],
        shader: kit + """
        static float2 way(FX fx, P p) { float2 d = float2(cos(p.angle), sin(p.angle)); return d * dot(abs(d), fx.size) * p.distance / fx.size; }
        static float smear(FX fx, P p) { return min(shutter(fx, p.blur) * accentSpeed(fx.progress, 2.0), 0.6); }
        float4 move(FX fx, P p) {
          float2 full = filled(fx), w = way(fx, p); float x = accent(fx.progress, 2.0), s = smear(fx, p), h = hump(fx.progress), all = 0.0; float4 sum = 0.0;
          const int N = 26;
          for (int i = 0; i < N; i++) {
            float o = (float(i) + 0.5) / float(N) - 0.5, v = x + s * 1.4 * o, k = smoothstep(0.38, 0.62, v); float4 c = 0.0;
            if (k < 1.0) c += toLight(fromFar(fx, fx.uv - w * v, full)) * (1.0 - k);
            if (k > 0.0) c += toLight(toFar(fx, fx.uv - w * (v - 1.0), full)) * k;
            // The smear fades in and out at its ends. Bright spots weigh more, so they draw lines.
            float w = (1.0 - 4.0 * o * o) * (1.0 + p.lights * 14.0 * h * pow(luma(c.rgb), 2.0)); sum += c * w; all += w;
          }
          return sum / all;
        }
        float4 effect(FX fx, P p) {
          float4 sum = 0.0; float2 w = way(fx, p) * smear(fx, p) * 1.4 / 26.0, at = clamp(fx.uv, abs(w) * 0.5, 1.0 - abs(w) * 0.5);
          for (int i = 0; i < 12; i++) sum += fx.prev(at - w * ((float(i) + 0.5) / 12.0 - 0.5));
          return fromLight(sum / 12.0);
        }
        """)

    static let spin = EffectDef(
        "spin", "Spin", .transition, kind: .transition,
        about: "The picture whirls around with a rotating blur and the next one spins to a stop, for dance, sport and jokes.",
        tags: ["rotate", "rotation", "whirl", "roll", "turn"],
        params: [
            .angle("turn", "Turn", 180, "How far it goes around; negative turns the other way", -1440...1440),
            TransitionKit.motionBlur(140),
            .percent("zoom", "Zoom", 35, 0...200, "Comes closer in the middle of the turn"),
            TransitionKit.center("What it turns around"),
        ],
        presets: [EffectPreset("Quarter Roll", ["turn": -90, "zoom": 20]), EffectPreset("Twister", ["turn": 540, "blur": 220, "zoom": 80]), EffectPreset("From a Corner", ["turn": 90, "center": .point(Vec2(0, 100)), "zoom": 0])],
        passes: [.run("move"), .run("effect")],
        length: 0.6, shader: kit + """
        static float2 seen(FX fx, P p, float v) { return fx.uncentered(turn(fx.centered(p.center), -p.turn * v) / (1.0 + p.zoom * hump(fx.progress)), p.center); }
        static float smear(FX fx, P p) { return min(shutter(fx, p.blur) * accentSpeed(fx.progress, 1.8), 0.7); }
        float4 move(FX fx, P p) {
          float2 full = filled(fx); float x = accent(fx.progress, 1.8), s = smear(fx, p); float4 sum = 0.0;
          const int N = 26;
          for (int i = 0; i < N; i++) {
            float v = x + s * ((float(i) + 0.5) / float(N) - 0.5), k = smoothstep(0.42, 0.58, v);
            if (k < 1.0) sum += toLight(fromFar(fx, seen(fx, p, v), full)) * (1.0 - k);
            if (k > 0.0) sum += toLight(toFar(fx, seen(fx, p, v - 1.0), full)) * k;
          }
          return sum / float(N);
        }
        float4 effect(FX fx, P p) {
          float4 sum = 0.0; float s = smear(fx, p) * p.turn / 26.0;
          for (int i = 0; i < 12; i++) sum += fx.prev(fx.uncentered(turn(fx.centered(p.center), s * ((float(i) + 0.5) / 12.0 - 0.5)), p.center), 2);
          return fromLight(sum / 12.0);
        }
        """)

    static let stretchPan = EffectDef(
        "stretchPan", "Stretch", .transition, kind: .transition,
        about: "The pictures slide past while their touching edges stretch like rubber, melt into each other and snap back into shape.",
        tags: ["elastic", "smear", "rubber", "warp", "slide", "taffy"],
        params: [
            .percent("stretch", "Stretch", 100, 0...300, "How far the edges are pulled"),
            TransitionKit.direction(180),
            .percent("melt", "Melt", 60, 0...100, "How softly the pictures run into each other; 0 keeps a hard edge"),
            .percent("pinch", "Pinch", 20, -100...100, "Pulls the stretched part together, or swells it"),
            TransitionKit.motionBlur(80),
        ],
        presets: [EffectPreset("Taffy", ["stretch": 220, "pinch": 60]), EffectPreset("Drip Down", ["angle": 90, "stretch": 160]), EffectPreset("Light", ["stretch": 45, "pinch": 0])],
        length: 0.7, curve: "smooth", shader: kit + """
        float4 effect(FX fx, P p) {
          float2 d = float2(cos(p.angle), sin(p.angle)), across = float2(-d.y, d.x), q = fx.pos - fx.size * 0.5, full = filled(fx);
          float whole = dot(abs(d), fx.size), a = dot(q, d) / whole, b = dot(q, across), h = hump(fx.progress), open = shutter(fx, p.blur), pull = 1.0 + 2.2 * p.stretch * h, melt = 1e-4 + 0.3 * p.melt * h; float4 sum = 0.0;
          const int N = 12;
          for (int i = 0; i < N; i++) {
            // z: distance from the seam, the old picture in front of it. Near the seam it changes slowly, so little picture covers a lot of frame.
            float v = accent(fx.progress, 1.35) + open * ((float(i) + speck(fx)) / float(N) - 0.5), z = a + 0.5 - v, s = abs(z), w = (z < 0.0 ? -1.0 : 1.0) * (s < 1.0 ? pow(s, pull) : s);
            float2 at = across * b * (1.0 + 0.55 * p.pinch * h * exp(-9.0 * s * s)); float k = smoothstep(-melt, melt, z);
            if (k > 0.0) sum += fromFar(fx, (d * (w - 0.5) * whole + at) / fx.size + 0.5, full) * k;
            if (k < 1.0) sum += toFar(fx, (d * (w + 0.5) * whole + at) / fx.size + 0.5, full) * (1.0 - k);
          }
          return sum / float(N);
        }
        """)
}
