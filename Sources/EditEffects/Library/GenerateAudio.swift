import EditCore

/// What music looks like: bars, waves and rings that follow the sound of the composition.
extension GenerateEffects {
    /// Reads the `.sound` asset, which has to be the first one.
    static let hearing = """
    // The 64 measured bands (row 0, low to high) and the waveform (row 1), smooth in between. Without any sound: silence.
    static float heard(FX fx, int row, int i) {
      texture2d<float> t = fx.auxT[0]; if (t.get_width() < 64) return 0.5 * float(row); return t.read(uint2(clamp(i, 0, 63), row)).r;
    }
    static float heard(FX fx, int row, float x) {
      x = clamp(x, 0.0, 1.0) * 63.0; int i = int(x);
      float f = x - float(i), a = heard(fx, row, i - 1), b = heard(fx, row, i), c = heard(fx, row, i + 1), d = heard(fx, row, i + 2);
      return clamp(b + 0.5 * f * (c - a + f * (2.0 * a - 5.0 * b + 4.0 * c - d + f * (3.0 * (b - c) + d - a))), 0.0, 1.0);
    }
    // High notes are quieter in nearly all music, so they get a little help.
    static float band(FX fx, float x) { return min(heard(fx, 0, x) * (1.0 + 0.5 * x), 1.0); }
    static float wave(FX fx, float x) { return heard(fx, 1, x) * 2.0 - 1.0; }
    """

    static let glow = """
    // The drawing of step i with its light around it: a tight glow (the next step) and a wide one (the one after).
    static float4 glowing(FX fx, int i, float k) {
      float4 o = fx.pass(i, fx.uv); float3 light = toLinear(fx.pass(i + 1, fx.uv).rgb) * 0.9 + toLinear(fx.pass(i + 2, fx.uv).rgb) * 1.5;
      light = toGamma(1.0 - exp(-light * k * 1.6));
      return over(float4(min(o.rgb + light * o.a * 0.35, 1.0), o.a), lightOver(light));
    }
    """

    /// The steps for `glowing`; `first` is what has to be worked out before drawing.
    static func glowPasses(_ first: [Pass] = []) -> [Pass] {
        let near = Pass.blur(scale: 0.5, linear: true) { _ in 16 }, far = Pass.blur(scale: 0.25, linear: true, input: first.count) { _ in 90 }
        return first + [.run("draw"), near, far, .run("show")]
    }

    static let audioBars = EffectDef(
        "audioBars", "Audio Bars", .generate, kind: .generator,
        about: "Bars that jump to the music, one for each range of notes from low to high, for music videos, podcasts and lyric videos.",
        tags: ["spectrum", "equalizer", "visualizer", "music", "podcast", "sound", "beat", "meter", "reactive", "overlay"],
        params: [
            .percent("height", "Height", 45, 2...150, "How tall the loudest bars get, in parts of the shorter side"),
            .integer("count", "Bars", 56, 4...160, "How many, from the low notes to the high ones"),
            .choice("style", "Style", "round", [("round", "Rounded"), ("flat", "Square"), ("segments", "Segments"), ("dots", "Dots")], "Round or square ends, or cut into small blocks or dots"),
            .choice("layout", "Direction", "both", [("up", "Up"), ("both", "Up and Down"), ("reflect", "With Reflection"), ("down", "Down")], "Which way the bars grow from their line"),
            .toggle("middle", "Bass in the Middle", false, "The low notes start in the middle and run out to both sides"),
            .spot("position", "Position", 50, 50, "The middle of the line they stand on"),
            .percent("width", "Width", 80, 5...100, "How much of the frame's width they take"),
            .percent("fill", "Bar Width", 58, 5...100, "The rest is gap"),
            .choice("paint", "Colors Run", "across", [("across", "Across"), ("up", "Upward")], "From the low notes to the high ones, or up along each bar"),
            .percent("glow", "Glow", 60, 0...250, "Light around the bars; 0 is flat"),
            .color("color1", "Color 1", "#FF4D8D", "At the low notes, or at the foot of the bars").in("Colors"),
            .color("color2", "Color 2", "#A05CFF", "In between").in("Colors"),
            .color("color3", "Color 3", "#35D0FF", "At the high notes, or at the tips").in("Colors"),
        ],
        presets: [
            EffectPreset("Podcast White", ["color1": "#FFFFFF", "color2": "#FFFFFF", "color3": "#FFFFFF", "glow": 0, "count": 40, "width": 46,
                "height": 30, "middle": true]),
            EffectPreset("Retro Meter", ["style": "segments", "layout": "up", "paint": "up", "color1": "#2BFF6A", "color2": "#FFE03A",
                "color3": "#FF3B30", "position": .point(Vec2(50, 90)), "count": 28, "fill": 82, "height": 62, "glow": 45]),
            EffectPreset("City Lights", ["style": "flat", "layout": "reflect", "position": .point(Vec2(50, 74)), "width": 100, "count": 90,
                "fill": 70, "height": 50, "color1": "#FF9A3C", "color2": "#FF3D77", "color3": "#7A3DFF", "glow": 90]),
            EffectPreset("Dot Matrix", ["style": "dots", "count": 48, "layout": "both", "middle": true, "color1": "#E8FBFF", "color2": "#6FE3FF",
                "color3": "#3C6BFF", "fill": 72, "height": 60]),
            EffectPreset("Needles", ["count": 150, "fill": 22, "width": 100, "height": 70, "middle": true, "color1": "#FFF3D6", "color2": "#FFC36B",
                "color3": "#FF6A3D", "glow": 110]),
        ],
        passes: glowPasses(),
        assets: [.sound],
        animated: true,
        shader: kit + glow + hearing + """
        float4 draw(FX fx, P p) {
          float2 q = fx.centered(p.position) * fx.size.y;
          float n = float(p.count), wide = p.width * fx.size.x / n, half_ = max(0.5 * wide * p.fill, 0.5), at = q.x / wide + n * 0.5, i = floor(at);
          if (i < 0.0 || i >= n) return float4(0.0);
          float u = (i + 0.5) / n, tall = p.height * min(fx.size.x, fx.size.y), level = band(fx, p.middle ? abs(u * 2.0 - 1.0) : u), long_ = level * tall,
              y = p.layout == 0 ? -q.y : (p.layout == 3 ? q.y : abs(q.y)), seen = 1.0;
          if (p.layout == 1) { long_ *= 0.5; tall *= 0.5; }
          if (p.layout == 2) { long_ *= 0.72; tall *= 0.72; if (q.y > 0.0) { y = q.y / 0.6; seen = 0.42 * max(1.0 - y / tall, 0.0); } }
          float2 b = float2((at - i - 0.5) * wide, y); float d, high = y / tall;
          if (p.style >= 2) {
            // Built from blocks that are either on or off. Of a meter you can see the dark ones too.
            float block = p.style == 3 ? wide : max(wide * 0.36, 5.0 * fx.px), k = floor(y / block), on = max(round(long_ / block), 1.0);
            if (y < 0.0 || (k + 1.0) * block > tall + block) return float4(0.0);
            float2 c = float2(b.x, y - (k + 0.5) * block);
            d = p.style == 3 ? length(c) - half_ : sdBox(c, float2(half_, block * 0.5 * 0.70), min(half_, block) * 0.12); high = (k + 0.5) * block / tall;
            seen *= k < on ? 1.0 : (p.style == 2 ? 0.10 : 0.0);
          } else if (p.style == 0) {
            // In silence a row of dots remains.
            long_ = max(long_, p.layout == 1 ? half_ : half_ * 2.0);
            d = p.layout == 1 ? sdBox(b, float2(half_, long_), half_) : sdBox(b - float2(0.0, long_ * 0.5), float2(half_, long_ * 0.5), half_);
          } else { long_ = max(long_, 1.5 * fx.px); d = max(abs(b.x) - half_, max(y - long_, -y)); }
          return stops(p.color1, p.color2, p.color3, p.color3, 3, p.paint == 0 ? u : high, 1.0, 0.0) * edge(d) * seen;
        }
        float4 show(FX fx, P p) { return glowing(fx, 0, p.glow); }
        """)

    static let audioWave = EffectDef(
        "audioWave", "Audio Wave", .generate, kind: .generator,
        about: "A glowing line, or a ribbon of fine lines, that swings with the sound like on an oscilloscope, for music videos, voices and podcasts.",
        tags: ["waveform", "oscilloscope", "visualizer", "music", "voice", "podcast", "sound", "line", "reactive", "overlay"],
        params: [
            .percent("height", "Height", 60, 0...200, "How far it swings"),
            .integer("lines", "Lines", 7, 1...16, "Each further one swings less"),
            .percent("spread", "Spread", 60, 0...150, "How far the lines fan out").when("lines", over: 1),
            .px("thickness", "Thickness", 4, 0.5...80, "Of the first line", slider: 1...30),
            .percent("smooth", "Smoothness", 45, 0...100, "Higher values make long, calm waves"),
            .percent("ends", "Calm Ends", 80, 0...100, "How much it settles toward both sides"),
            .percent("fill", "Fill", 0, 0...100, "Colors the area between the line and the middle"),
            .spot("position", "Position", 50, 50, "The middle of the line"),
            .percent("width", "Width", 100, 5...100, "How much of the frame's width it takes"),
            .percent("glow", "Glow", 90, 0...250, "Light around the lines; 0 is flat"),
            .color("color1", "Color 1", "#3DE8FF", "On the left").in("Colors"),
            .color("color2", "Color 2", "#C44DFF", "On the right").in("Colors"),
        ],
        presets: [
            EffectPreset("Green Scope", ["lines": 1, "color1": "#5CFF8A", "color2": "#5CFF8A", "smooth": 10, "ends": 0, "thickness": 5, "glow": 130]),
            EffectPreset("Silk Ribbon", ["lines": 16, "spread": 110, "thickness": 2, "smooth": 80, "color1": "#FFC46B", "color2": "#FF4D7E", "height": 72]),
            EffectPreset("Voice Memo", ["lines": 1, "color1": "#FFFFFF", "color2": "#FFFFFF", "glow": 0, "thickness": 7, "width": 60, "height": 40, "ends": 100]),
            EffectPreset("Sound Hills", ["lines": 3, "fill": 75, "spread": 90, "smooth": 65, "color1": "#7DF0C8", "color2": "#4D7CFF",
                "thickness": 3, "position": .point(Vec2(50, 62)), "glow": 50]),
        ],
        passes: glowPasses([.run("swing", scale: 0.5)]),
        assets: [.sound],
        animated: true,
        shader: kit + glow + hearing + """
        // How far each of up to 16 lines swings along x: four to a pixel, in four rows. Smoothing takes many samples, so it is done here once.
        float4 swing(FX fx, P p) {
          float x = fx.uv.x, w = p.smooth * p.smooth * 0.0175, v = 0.0, n = 0.0;
          for (int i = -8; i <= 8; i++) { float k = exp(-0.04 * float(i * i)); v += wave(fx, x + float(i) * w) * k; n += k; } v *= (1.0 + 1.6 * p.smooth) / n;
          float settle = mix(1.0, pow(max(sin(PI * x), 0.0), 1.6), p.ends); float4 o;
          for (int c = 0; c < 4; c++) {
            float k = float(int(fx.uv.y * 4.0) * 4 + c) / float(max(p.lines - 1, 1));
            o[c] = (v * (1.0 - 1.5 * k * min(p.spread, 1.0)) + 0.20 * p.spread * k * sin(x * 5.5 + fx.time * 0.8 + k * 2.4)) * settle;
          }
          return o;
        }
        float4 draw(FX fx, P p) {
          float wide = p.width * fx.size.x, x = (fx.pos.x - p.position.x * fx.size.x) / wide + 0.5, y = fx.pos.y - p.position.y * fx.size.y,
              tall = 0.5 * p.height * min(fx.size.x, fx.size.y), half_ = p.thickness * 0.5, reach = half_ + 1.5;
          float4 o = float4(0.0), color = mix(p.color1, p.color2, clamp(x, 0.0, 1.0)); color.rgb = mixColor(p.color1.rgb, p.color2.rgb, clamp(x, 0.0, 1.0));
          for (int r = (p.lines - 1) / 4; r >= 0; r--) {
            // The distance to the nearest piece of each line, close by on both sides, so steep parts are as thick as flat ones.
            float4 near = float4(1e9), b = 0.0; float bx = 0.0;
            for (int j = -4; j <= 4; j++) {
              float4 a = b; float ax = bx, to = clamp(x + float(j) * 0.25 * reach / wide, 0.0, 1.0);
              b = -tall * fx.pass(0, float2(to, (float(r) + 0.5) * 0.25)); bx = (to - x) * wide; if (j == -4) continue;
              float dx = bx - ax;
              float4 dy = b - a, f = clamp(((y - a) * dy - ax * dx) / max(dx * dx + dy * dy, 1e-6), 0.0, 1.0), ex = ax + f * dx, ey = a + f * dy - y;
              near = min(near, ex * ex + ey * ey);
            }
            float4 mid = -tall * fx.pass(0, float2(clamp(x, 0.0, 1.0), (float(r) + 0.5) * 0.25)); near = sqrt(near);
            for (int c = 3; c >= 0; c--) {
              int i = r * 4 + c; if (i >= p.lines) continue;
              float k = float(i) / float(max(p.lines - 1, 1)), h = half_ * mix(1.0, 0.5, k),
                  a = clamp(max(h, 0.5) + 0.5 - near[c], 0.0, 1.0) * min(h * 2.0, 1.0) * mix(1.0, 0.35, k);
              if (p.fill > 0.0 && x > 0.0 && x < 1.0) {
                float side = sign(mid[c]);
                o = over(color * edge(-min(y * side, (mid[c] - y) * side)) * p.fill * clamp(abs(y) / max(tall * 0.5, 1.0), 0.0, 1.0)
                    / pow(float(p.lines), 0.35) * float4(float3(color.a), 1.0), o);
              }
              o = over(premul(color) * a, o);
            }
          }
          return o;
        }
        float4 show(FX fx, P p) { return glowing(fx, 1, p.glow); }
        """)

    static let audioRing = EffectDef(
        "audioRing", "Audio Ring", .generate, kind: .generator,
        about: "Bars, dots or a wave around a circle that jump to the music, with a clear middle for a logo, a cover or a face.",
        tags: ["spectrum", "circle", "visualizer", "music", "logo", "radial", "sound", "pulse", "reactive", "overlay"],
        params: [
            .percent("size", "Size", 50, 5...150, "The width of the ring, in parts of the shorter side"),
            .percent("reach", "Reach", 28, 0...100, "How far the loudest notes jump"),
            .choice("look", "Look", "bars", [("bars", "Bars"), ("dots", "Dots"), ("wave", "Wave")], "Straight bars, dots, or one wavy line"),
            .choice("grow", "Direction", "out", [("out", "Outward"), ("in", "Inward"), ("both", "Both Ways")], "Which way they jump from the ring").when("reach", over: 0),
            .integer("count", "Bars", 120, 8...360, "How many there are around the ring").when("look", "bars", "dots"),
            .percent("fill", "Thickness", 52, 5...100, "Of the bars, dots or the line"),
            .percent("pulse", "Pulse", 45, 0...200, "How much the ring grows when it gets loud"),
            .number("spin", "Spin", 1, -30...30, .none, "Turns per minute", slider: -10...10),
            .spot("center", "Center", 50, 50, "The middle of the ring; put it on a logo or a face"),
            .percent("glow", "Glow", 80, 0...250, "Light around the ring; 0 is flat"),
            .color("color1", "Color 1", "#FF4FA3", "The low notes, at the bottom").in("Colors"),
            .color("color2", "Color 2", "#4FD8FF", "The high notes, at the top").in("Colors"),
        ],
        presets: [
            EffectPreset("Clean White", ["color1": "#FFFFFF", "color2": "#FFFFFF", "glow": 0, "count": 72, "fill": 40, "spin": 0]),
            EffectPreset("Electric Wave", ["look": "wave", "color1": "#7DF9FF", "color2": "#5A6BFF", "reach": 26, "glow": 140, "fill": 45]),
            EffectPreset("Sun", ["count": 180, "grow": "both", "color1": "#FFE28A", "color2": "#FF6A2E", "reach": 30, "size": 52, "glow": 130]),
            EffectPreset("Pearls", ["look": "dots", "count": 64, "color1": "#FFFFFF", "color2": "#C9B6FF", "fill": 70, "glow": 60]),
        ],
        passes: glowPasses(),
        assets: [.sound],
        animated: true,
        shader: kit + glow + hearing + """
        // The waveform bent into a circle: both ends meet in their average.
        static float around(FX fx, float u) {
          u = fract(u); return mix(wave(fx, u), 0.5 * (wave(fx, 0.0) + wave(fx, 1.0)), smoothstep(0.14, 0.0, min(u, 1.0 - u)));
        }
        float4 draw(FX fx, P p) {
          float side = min(fx.size.x, fx.size.y), ring = 0.5 * p.size * side * (1.0 + 0.35 * p.pulse * fx.loud), reach = 0.5 * p.reach * side;
          float2 q = turn(fx.centered(p.center) * fx.size.y, -fx.time * p.spin * TAU / 60.0);
          float u = atan2(-q.x, q.y) / TAU + 0.5, r = length(q), k = abs(u * 2.0 - 1.0), d;
          float4 color = premul(mixColor(p.color1.rgb, p.color2.rgb, k), mix(p.color1.a, p.color2.a, k));
          if (p.look == 2) {
            // Three strands: the wave, a calmer one, and one that swings against them.
            float half_ = max(p.fill * 0.006 * side, 0.5); float3 near = 1e9; float2 a, b[3] = { float2(0.0), float2(0.0), float2(0.0) };
            for (int j = -4; j <= 4; j++) {
              float w = u + float(j) * 0.25 * (half_ + 1.5) / (max(r, half_ * 2.0) * TAU), v = around(fx, w);
              float2 dir = float2(-sin((w - 0.5) * TAU), cos((w - 0.5) * TAU));
              for (int s = 0; s < 3; s++) {
                float x = v * (s == 0 ? 1.0 : (s == 1 ? 0.40 : -0.55)); if (p.grow != 2) x = 0.6 * (x + sqrt(x * x + 0.02)) * (p.grow == 1 ? -1.0 : 1.0);
                a = b[s]; b[s] = dir * (ring + x * reach); if (j > -4) near[s] = min(near[s], sdSegment(q, a, b[s]));
              }
            }
            return color * max(edge(near.x - half_), 0.6 * max(edge(near.y - half_ * 0.6), edge(near.z - half_ * 0.6)));
          } else {
            // Low notes at the bottom, the same on both sides.
            float n = float(p.count), i = (floor(u * n) + 0.5) / n, level = band(fx, abs(i * 2.0 - 1.0)) * reach; float2 c = turn(q, -(i - 0.5) * TAU);
            float half_ = max(0.5 * p.fill * TAU * ring / n, 0.5), from = p.grow == 0 ? 0.0 : -level, to = p.grow == 1 ? 0.0 : level;
            if (p.look == 1) d = min(p.grow == 1 ? 1e9 : length(c - float2(0.0, ring + to)), p.grow == 0 ? 1e9 : length(c - float2(0.0, ring + from))) - half_;
            else d = sdBox(c - float2(0.0, ring + 0.5 * (from + to)), float2(half_, 0.5 * (to - from) + half_), half_);
          }
          return color * edge(d);
        }
        float4 show(FX fx, P p) { return glowing(fx, 0, p.glow); }
        """)
}
