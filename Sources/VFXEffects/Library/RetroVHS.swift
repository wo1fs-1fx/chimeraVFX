import VFXCore

extension RetroEffects {
    /// Video tape, rebuilt from what happens to the signal: brightness and color are recorded apart with little detail, the lines don't start
    /// at quite the same time, and the head loses the track or finds a hole in the tape.
    static let vhs = EffectDef(
        "vhs", "VHS Tape", .retro,
        about: "Turns the picture into a home video tape: soft smeared color, tape noise, wavering lines, tracking bands and dropouts.",
        tags: ["tape", "video", "80s", "90s", "analog", "retro", "tracking", "vcr", "camcorder", "noise", "play"],
        params: [
            .percent("wear", "Wear", 50, 0...100, "How worn the tape is. Scales all the damage below"),
            .percent("bleed", "Color Bleed", 55, 0...100, "How far colors smear along the lines"),
            .percent("softness", "Softness", 45, 0...100, "Loss of detail, with the ringing edges of a tape recorder"),
            .percent("noise", "Noise", 40, 0...100, "Grain and color streaks along the lines"),
            .percent("jitter", "Jitter", 40, 0...100, "How much the lines and edges waver"),
            .percent("tracking", "Tracking Error", 25, 0...100, "A band of noise that travels through the picture"),
            .percent("dropouts", "Dropouts", 40, 0...100, "Short white streaks where the tape has holes"),
            .percent("saturation", "Saturation", 115, 0...250),
            .choice("display", "On-Screen Display", "off", [("off", "Off"), ("play", "Play"), ("record", "Record"), ("pause", "Pause")], "Letters like a video recorder draws them, with a running counter"),
        ],
        presets: [
            EffectPreset("Home Recording", ["wear": 35, "bleed": 45, "softness": 40, "tracking": 10, "dropouts": 20, "saturation": 120, "display": "record"]),
            EffectPreset("Rented Too Often", ["wear": 75, "bleed": 60, "softness": 55, "noise": 50, "jitter": 55, "tracking": 50, "dropouts": 70, "saturation": 105, "display": "play"]),
            EffectPreset("Third Copy", ["wear": 55, "bleed": 95, "softness": 85, "noise": 60, "jitter": 50, "tracking": 15, "dropouts": 30, "saturation": 165]),
            EffectPreset("Tracking Trouble", ["wear": 80, "bleed": 60, "softness": 50, "noise": 50, "jitter": 75, "tracking": 100, "dropouts": 60, "display": "play"]),
            EffectPreset("Clean Playback", ["wear": 15, "bleed": 35, "softness": 30, "noise": 35, "tracking": 0, "dropouts": 15, "saturation": 110]),
        ],
        passes: [.run("chroma", scale: 0.25), .run("luma"), .run("tape"), .run("screen")],
        assets: [.lines { p, clock in RetroEffects.recorder(p.text("display"), clock) }],
        memory: .frames { _, fps, _ in [-0.5 / fps] },
        animated: true,
        shader: RetroKit.video + RetroKit.letters + """
        // Color has a tenth of the detail of the brightness. The recorder smears it to the right and a comb filter mixes neighboring lines.
        float4 chroma(FX fx, P p) {
          float s = mix(2.0, 34.0, p.bleed) * fx.px, l = LINE * fx.px, n = 0.0; float4 c = 0.0;
          for (int i = 0; i < 26; i++) {
            float d = mix(-1.5, 2.9, (float(i) + 0.5) / 26.0), w = exp(-0.5 * d * d / (d < 0.0 ? 0.36 : 1.3));
            float4 t = fx.src((fx.pos - float2(d * s, i % 2 == 0 ? l : -l)) / fx.size);
            c += float4(rgb2yiq(t.rgb), t.a) * w; n += w;
          }
          return c / n;
        }
        // Brightness: a soft low-pass, sharpened again by the recorder, which leaves a rim before and a ringing after every edge.
        // Every other line shows the picture half a frame earlier.
        float4 luma(FX fx, P p) {
          float l = LINE * fx.px, line = floor(fx.pos.y / l), y = (line + 0.5) * l / fx.size.y;
          bool earlier = l > 1.0 && fmod(line, 2.0) > 0.5;
          float s = mix(0.7, 6.5, p.softness) * fx.px, peak = mix(0.5, 0.35, p.softness), n = 0.0, v = 0.0, a = 0.0, an = 0.0;
          for (int i = 0; i < 22; i++) {
            float d = -2.6 + float(i) * 0.5, g = exp(-0.5 * d * d), w = g * (1.0 + peak) - peak * exp(-0.095 * d * d) * 0.435;
            if (d > 0.0) w += 0.30 * exp(-d / 2.4) * cos(1.7 * d + 0.24);
            float2 at = float2((fx.pos.x - d * s) / fx.size.x, y);
            float4 t = earlier ? fx.echo(0, at) : fx.src(at);
            v += dot(t.rgb, float3(0.299, 0.587, 0.114)) * w; n += w; a += t.a * g; an += g;
          }
          return float4(v / n, a / an, 0.0, 1.0);
        }
        float4 tape(FX fx, P p) {
          float k = p.wear * 2.0, on = smoothstep(0.0, 0.3, k), line = floor(fx.pos.y / (LINE * fx.px)), n = field(fx), t = fx.time;
          float x = fx.pos.x / fx.px, y = fx.pos.y / fx.px, high = fx.size.y / fx.px, whole = fx.margin ? 0.0 : 1.0;

          // Where the head leaves its track: a band that drifts upward, full of holes at its edges. A second one joins it when things get bad.
          float travel = high + 500.0, center = travel * fract(0.80 - t * 0.05) - 250.0, other = travel * fract(0.32 - t * 0.05) - 250.0, tr = p.tracking * min(1.0, 0.4 + 0.6 * k) * on;
          float miss = smoothstep(1.0, 0.0, abs(y - center) / (30.0 + 150.0 * tr)) * smoothstep(0.0, 0.2, tr);
          miss = max(miss, 0.7 * smoothstep(1.0, 0.0, abs(y - other) / (110.0 * tr)) * smoothstep(0.45, 0.9, tr));
          float lost = saturate(miss * (0.35 + 1.2 * tr) * (0.3 + 0.9 * hash12(float2(line, n)) + 0.5 * vnoise(float2(line / 7.0, n))) * (0.25 + 1.2 * vnoise(float2(x / 260.0 + n * 3.7, line / 9.0))));
          // The heads take turns, and change just before the end of the picture.
          float end = (high - y) / LINE, turn_ = 6.0 + 2.5 * hash11(n), head = smoothstep(turn_, turn_ - 1.5, end) * whole * on;
          lost = max(lost, 0.7 * smoothstep(1.6, 0.2, abs(end - turn_)) * whole * on);

          // Where the lines start.
          float amount = p.jitter * k;
          float shift = (vnoise(float2(line * 0.010, t * 1.3)) - 0.5) * 10.0 + (vnoise(float2(line * 0.09, n)) - 0.5) * 4.0 + (hash12(float2(line, n)) - 0.5) * 3.6;
          shift = shift * amount + exp(-line / 16.0) * (vnoise(float2(t * 2.3, 7.0)) - 0.35) * 70.0 * amount * whole;
          shift += head * (20.0 + 24.0 * (turn_ - end) * (0.4 + hash11(n + 3.0)) + 24.0 * hash12(float2(line, n + 5.0)));
          shift += miss * tr * (miss * ((along(line * 0.21, 3.0, n) - 0.4) * 70.0 + (hash12(float2(line, n + 9.0)) - 0.5) * 30.0) + 60.0 * sin((y - center) * 0.021 + 1.0));

          float2 at = fx.uv - float2(shift * fx.px / fx.size.x, 0.0), late = float2(mix(1.0, 9.0, p.bleed), 2.0) * fx.unit();
          float4 l = fx.pass(1, at), q = fx.pass(0, at - late);
          float Y = l.x, a = l.y; float2 iq = q.yz;

          // Tape noise: long and thin, stronger in the dark. Color noise is slower and comes in smears.
          float grit = (along(x / 3.4, line, n) - 0.5) * 0.55 + (along(x / 9.0, line, n + 31.0) - 0.5) * 0.5 + (along(x / 70.0, line, n + 57.0) - 0.5) * 0.25;
          Y += grit * p.noise * k * (1.0 + 2.0 * miss) * mix(0.34, 0.20, saturate(Y)) * a;
          float2 r = hash21(n) * 90.0, smear = float2(vnoise(float2(x / 110.0, line / 3.2) + r), vnoise(float2(x / 110.0, line / 3.2) - r)) - 0.5;
          smear += 0.6 * float2(along(x / 45.0, floor(line * 0.5), n + 12.0) - 0.5, along(x / 45.0, floor(line * 0.5), n + 14.0) - 0.5);
          iq += smear * p.noise * k * (0.10 + 0.55 * length(iq)) * a;

          // No signal: white dashes over what is left of the picture, and no color.
          Y = max(Y * (1.0 - 0.45 * lost), dashes(x, line, n, lost) * 1.1 * a) - dashes(x + 40.0, line, n + 40.0, lost) * 0.4 * a;
          iq *= 1.0 - saturate(miss * 1.2 * tr + lost);

          // Dropouts: holes in the tape, one or two lines high, for a single field. They start hard and ring out.
          float2 cell = float2(floor(x / 640.0), floor(line / 4.0)); float4 h = float4(hash33(float3(cell, n + 77.0)), hash13(float3(cell, n + 88.0)));
          float row = line - cell.y * 4.0, first = floor(h.y * 2.0);
          if (h.x < 0.030 * p.dropouts * k && (row == first || (h.w > 0.65 && row == first + 2.0))) {
            float d = x - (cell.x + 0.45 * fract(h.y * 7.0)) * 640.0, len = 8.0 + 190.0 * h.z * h.z * h.z;
            float hole = step(0.0, d) * step(d, len) * exp(-0.8 * d / len), tail = step(len, d) * exp(-(d - len) / 16.0) * cos((d - len) * 0.40);
            Y = mix(Y, 1.0 + 0.5 * grit, hole * a) + tail * 0.35 * a; iq *= 1.0 - hole;
          }
          return float4(Y, iq, max(a, q.w));
        }
        float4 screen(FX fx, P p) {
          float2 l = float2(0.0, 0.5 * LINE * fx.px / fx.size.y);
          float4 c = (fx.prev(fx.uv - l) + fx.prev() * 1.4 + fx.prev(fx.uv + l)) / 3.4;
          c.x += (fx.prev(fx.uv - float2(30.0, 0.0) * fx.unit()).x - c.x) * 0.05;
          float a = saturate(c.w); float3 v = max(yiq2rgb(float3(c.x, c.yz * p.saturation)), 0.0);
          // Tape never gets quite black or quite white; its shadows lean to violet and its lights to cream.
          v = a * float3(0.034, 0.028, 0.050) + v * float3(0.955, 0.945, 0.915);
          float4 o = float4(v, a);
          if (p.display > 0) {
            float2 m = letters(fx, 0, float2(0.06, 0.07), 4.0);
            o = over(float4(float3(0.93, 0.95, 1.0) * m.x, m.x), over(float4(0.0, 0.0, 0.0, m.y * 0.55), o));
          }
          return o;
        }
        """)

    /// What a video recorder writes on the screen.
    static func recorder(_ mode: String, _ clock: Double) -> [EffectAsset.Line] {
        let word: String
        switch mode {
        case "play": word = "PLAY ▶"
        case "record": word = RetroKit.blinks(clock) ? "REC ●" : "REC"
        case "pause": word = "PAUSE ❚❚"
        default: return []
        }
        return [RetroKit.letters(word, 6, 7), RetroKit.letters("SP", 94, 7, anchor: Vec2(1, 0)), RetroKit.letters(RetroKit.counter(clock + 754), 6, 93, anchor: Vec2(0, 1))]
    }
}
