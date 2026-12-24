import EditCore

/// The picture drawn with one single line.
extension PaintEffects {
    static let oneLine = EffectDef(
        "oneLine", "One-Line Drawing", .paint,
        about: "Draws the whole picture with a single line that never leaves the paper: a spiral or rows that get thicker, or wiggle, where it is dark. Keyframe Drawn to watch it appear.",
        tags: ["line drawing", "single line", "continuous line", "spiral", "plotter", "squiggle", "scribble", "doodle", "portrait", "pen", "minimal", "reveal", "vinyl"],
        params: [
            .choice("path", "Path", "spiral", [("spiral", "Spiral"), ("rows", "Back and Forth")], "The way the line takes"),
            .choice("dark", "Shadows", "thick", [("thick", "Thicker Line"), ("wiggle", "Wiggling Line")], "What the line does where the picture is dark"),
            .px("size", "Spacing", 13, 4...120, "From one turn or row to the next", slider: 6...40),
            .px("pen", "Pen", 1.6, 0.4...12, "How thick the line is in bright places", slider: 0.6...5),
            .percent("drawn", "Drawn", 100, 0...100, "How much of the line is there. Keyframe it from 0 to 100 and the picture draws itself"),
            .choice("colors", "Line Color", "ink", [("ink", "One Ink"), ("own", "From the Picture")], "One color for the whole line, or the colors of the picture"),
            .color("ink", "Ink", "#14151B", "The color of the line. A light line on dark paper draws the lights instead of the shadows").when("colors", "ink"),
            .color("paper", "Paper", "#F7F3EA", "Make it clear to keep only the line"),
            .spot("center", "Center", 50, 50, "Where the spiral begins").when("path", "spiral"),
        ],
        presets: [
            EffectPreset("Squiggles", ["path": "rows", "dark": "wiggle", "size": 16, "pen": 1.8, "ink": "#1B2A6B"]),
            EffectPreset("Trembling Spiral", ["dark": "wiggle", "size": 18, "pen": 2, "ink": "#B3202E", "paper": "#FBF1DF"]),
            EffectPreset("White on Black", ["size": 15, "ink": "#F5F2EA", "paper": "#0D0E12"]),
            EffectPreset("Colored Thread", ["colors": "own", "size": 16, "pen": 3, "paper": "#101118"]),
            EffectPreset("Fine Rows", ["path": "rows", "size": 9, "pen": 1.1]),
        ],
        passes: [.blur(scale: 0.5, input: -1) { max($0["size"] * 0.34, 2) }, .blur(scale: 0.125, input: -1) { _ in 150 }, .run("effect")],
        showcase: ["size": 26, "pen": 3],
        shader: PaintKit.flow + PaintKit.paper + PaintKit.lines + """
        // How dark the drawing should be at a place, or how light if the paper is dark. As in every good drawing, neighbors differ more than in the picture.
        static float toned(FX fx, P p, float2 at, bool light) {
          float4 a = fx.pass(0, at / fx.size), b = fx.pass(1, at / fx.size); float d = luma(plain(a)), w = luma(plain(b)); if (!light) { d = 1.0 - d; w = 1.0 - w; }
          return clamp(1.55 * d - 0.9 * w + 0.12, 0.0, 1.0);
        }
        float4 effect(FX fx, P p) {
          bool light = p.colors == 1 ? luma(p.paper.rgb) < 0.5 && p.paper.a > 0.3 : negative(p.ink, p.paper); float s = max(p.size, 2.5), pen = min(p.pen, 0.7 * p.size); float2 pos = fx.pos + hand(fx.pos / fx.px, 2.0) * 0.09 * s;
          // Where this pixel is next to the line: how far to the side, how far along the whole line that is, how much of it is left to draw, and the place on the line.
          float off, along, left, calm_ = 1.0; float2 at;
          if (p.path == 0) {
            float2 o = pos - p.center * fx.size; float r = max(length(o), 1e-3), a = atan2(o.y, o.x) / TAU + 0.5, turns = max(floor(r / s - a + 0.5), 0.0) + a;
            off = r - turns * s; calm_ = smoothstep(0.6, 2.2, turns); along = PI * turns * turns * s; at = p.center * fx.size + o / r * turns * s;
            float most = length(max(p.center, 1.0 - p.center) * fx.size) + s, now = most * pow(p.drawn, 0.6); left = (now / s - turns) * TAU * max(turns * s, 1.0);
          } else {
            float n = floor(pos.y / s), wide = fx.size.x, x = pos.x, h = 0.5 * s; bool back = fmod(abs(n), 2.0) > 0.5; off = pos.y - (n + 0.5) * s; at = float2(x, (n + 0.5) * s);
            // At the ends it turns around in half circles.
            float e = x > wide - s ? x - (wide - s) : x < s ? x - s : 0.0;
            if (e != 0.0) { bool lower = e > 0.0 ? !back : back; float2 c = float2(e, pos.y - (n + (lower ? 1.0 : 0.0)) * s); off = (length(c) - h) * (lower ? -1.0 : 1.0); if (abs(e) > h + 1.0 && length(c) > s) off = s; }
            along = n * wide + (back ? wide - x : x); left = p.drawn * (ceil(fx.size.y / s) + 1.0) * wide - along;
          }
          float t = toned(fx, p, at, light), d, thick = pen, blend = 1.0, part = 0.0;
          if (p.dark == 0) { thick = max(pen, 0.96 * s * pow(t, 1.15)); d = abs(off); }
          else {
            // The nearest piece of the wave.
            float high = (0.48 * s - 0.5 * pen) * smoothstep(0.02, 0.85, t) * calm_, long_ = max(0.55 * s, 2.4 * pen), ph = TAU * fract(along / long_); thick = pen * (1.0 + 1.1 * t); d = 1e3; float2 q = float2(0.0, off), last = 0.0;
            for (int i = 0; i <= 8; i++) { float x = (float(i) - 4.0) * 0.11 * long_; float2 v = float2(x, high * sin(ph + TAU * x / long_)); if (i > 0) d = min(d, sdSegment(q, last, v)); last = v; }
            // Waves finer than the pixels of a small preview turn into the tone they make together.
            float band = 2.0 * high + thick; part = min(1.0, thick * length(float2(long_, 4.0 * high)) / long_ / band) * edge(abs(off) - 0.5 * band); blend = smoothstep(3.0, 7.0, long_);
          }
          float k = edge(d - 0.5 * max(thick, 1.0)) * min(thick, 1.0); k = mix(part, k, blend) * edge(-left);
          float3 ink = p.ink.rgb; if (p.colors == 1) { float3 lab = rgb2oklab(plain(fx.pass(0, at / fx.size))); lab.yz *= 1.25; lab.x = light ? max(lab.x, 0.58) : min(lab.x, 0.72); ink = saturate(oklab2rgb(lab)); }
          return inked(ink, k, p.paper, p.paper.rgb * (1.0 - 0.03 * (1.0 - tooth(fx.pos / fx.px, fx.px))), fx.src().a);
        }
        """)
}
