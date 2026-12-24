import EditCore

extension GlitchEffects {
    /// What a decoder does when a key frame is missing: it goes on moving the blocks of the last picture it has by the motion of the new one,
    /// and adds the small corrections meant for another picture. Here the motion is measured between this frame and the one before.
    static let datamosh = EffectDef(
        "datamosh", "Datamosh", .glitch,
        about: "Movement drags blocks of an older picture along, as in a video with missing key frames. Strongest on moving footage; on an adjustment clip over a cut, the old shot melts into the new one.",
        tags: ["melt", "compression", "codec", "bloom", "smear", "key frame", "glitch art", "pixel bleed", "corrupted video", "video glitch", "broken video", "melting", "moshing", "trippy"],
        params: [
            .percent("drag", "Drag", 90, 0...100, "How firmly the old picture sticks; lower lets the real one seep in"),
            .percent("bloom", "Bloom", 40, 0...100, "Movement repeats and grows, so things stretch far beyond where they went"),
            .number("push", "Own Motion", 140, 0...1500, .none, "Pixels per second blocks drift by themselves, so still pictures melt too", slider: 0...600),
            .px("block", "Block Size", 28, 6...160, "Size of the pieces that get dragged along", slider: 8...80),
            .percent("detail", "New Edges", 45, 0...100, "How much of the new picture's edges is painted over the old blocks"),
            .number("refresh", "Key Frame Every", 2, 0.2...4, .seconds, "How long until the picture is whole again"),
            .percent("stray", "Stray Blocks", 20, 0...100, "Blocks that show the new picture or the wrong place"),
        ],
        presets: [
            EffectPreset("Slow Melt", ["push": 90, "bloom": 20, "refresh": 4, "stray": 0, "detail": 20]),
            EffectPreset("Full Bloom", ["bloom": 100, "push": 420, "drag": 100, "refresh": 3, "block": 40]),
            EffectPreset("Broken Stream", ["stray": 80, "refresh": 0.6, "push": 260, "block": 48, "drag": 80]),
            EffectPreset("Only Real Motion", ["push": 0, "bloom": 60, "drag": 97, "detail": 60]),
        ],
        passes: [.run("shrink", scale: 0.25), .run("motion", scale: 0.25), .run("plan", scale: 0.25), .run("mosh")],
        memory: .feedback(warmup: { min(120, Int($0["refresh"] * 60) + 1) }), animated: true,
        margin: { 60 + $0["push"] * 0.3 },
        shader: tools + """
        // Brightness now and one frame ago, small.
        float4 shrink(FX fx, P p) {
          float2 e = fx.texel(); float now = 0.0, old = 0.0;
          for (int i = 0; i < 4; i++) { float2 u = fx.uv + (float2(i & 1, i >> 1) * 2.0 - 1.0) * e; now += luma(fx.src(u).rgb); old += luma(fx.before(u).rgb); }
          return float4(now, old, 0.0, 4.0) * 0.25;
        }
        static float size(FX fx, P p) { return max(p.block, 4.0); }
        // One cell per block, in the corner of the picture: how far its content came (in pixels) and how badly that fits.
        float4 motion(FX fx, P p) {
          float2 room = float2(fx.prevT.get_width(), fx.prevT.get_height()), full = fx.size / fx.padS, id = floor(fx.map(fx.uv) * room);
          float b = size(fx, p); if (id.x * b > full.x || id.y * b > full.y) return 0.0;
          float2 mid = (id + 0.5) * b / full, e = 1.0 / room, best = 0.0; float low = 1e9;
          float now[25]; for (int i = 0; i < 25; i++) now[i] = fx.prevT.sample(smpClamp, mid + (float2(i % 5, i / 5) - 2.0) * b / 4.0 / full).r;
          // From wide steps to fine ones around the best so far; staying put is preferred.
          for (float s = 6.4; s > 0.3; s *= 0.5) {
            float2 from = best;
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
              float2 v = from + float2(x, y) * s; float d = 0.004 * length(v) - (length(v) == 0.0 ? 0.03 : 0.0);
              for (int i = 0; i < 25; i++) d += abs(now[i] - fx.prevT.sample(smpClamp, mid + (float2(i % 5, i / 5) - 2.0) * b / 4.0 / full - v * e).g);
              if (d < low) { low = d; best = v; }
            }
          }
          return float4(best * e * full, max(low, 0.0) / 25.0, 1.0);
        }
        static float cycleOf(FX fx, P p, thread float& since) { float n = clamp(round(p.refresh * fx.fps), 2.0, 120.0); since = fmod(fx.frame, n) / n; return floor(fx.frame / n); }
        static float2 steps(float2 v, float frame, float2 from) { float n = fmod(frame, 240.0); return floor(v * n + from) - floor(v * (n - 1.0) + from); }
        // What each block does in this frame: how far it moves, and whether a new (1) or a wrong (2) block arrives instead.
        float4 plan(FX fx, P p) {
          float2 room = float2(fx.prevT.get_width(), fx.prevT.get_height()), full = fx.size / fx.padS, id = floor(fx.map(fx.uv) * room);
          float b = size(fx, p), grow; if (id.x * b > full.x || id.y * b > full.y) return 0.0;
          float cycle = cycleOf(fx, p, grow); float2 at = (id + 0.5) * b / fx.px, last_ = floor(full / b);
          // Neighbors mostly move together; that keeps single wrong guesses from tearing holes.
          float2 m = 0.0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) m += fx.prevT.read(uint2(clamp(id + float2(x, y), 0.0, last_))).xy * (x == 0 && y == 0 ? 3.0 : 1.0) / 11.0;
          float bad = fx.prevT.read(uint2(id)).z, r = hash13(float3(id, fx.frame));
          float2 more = m * p.bloom * (1.0 + 4.0 * grow * smoothstep(0.35, 0.7, vnoise(float2(fx.time * 2.3, cycle)))); float l = length(more);
          // Drift in patches that differ after every key frame and speed up until the next.
          float patch_ = smoothstep(0.42, 0.68, vnoise(float3(at / 210.0, cycle * 3.7 + 0.4)));
          float2 own = noise2(float3(at / 330.0, fx.time * 0.45 + cycle * 9.0)) * 2.4; own.y -= 0.35;
          // Whole pixels only, so nothing blurs away; the fraction decides how often things move one further.
          float2 v = steps(m + more * min(1.0, 0.3 * b / max(l, 1e-3)), fx.frame, 0.5);
          v += steps(own * patch_ * p.push * fx.px / fx.fps * (0.35 + 1.4 * grow) * (1.0 + p.bloom), fx.frame, hash22(id));
          // Where the motion explains nothing, a real stream sends whole new blocks.
          return float4(v, r > 1.0 - p.stray * (0.02 + 1.2 * bad) ? 1.0 : (fract(r * 91.7) < p.stray * 0.006 ? 2.0 : 0.0), 1.0);
        }
        float4 mosh(FX fx, P p) {
          float4 now = fx.src(); float since, cycle = cycleOf(fx, p, since); if (since <= 0.0) return now;
          float2 id = floor(fx.map(fx.uv) * fx.size / fx.padS / size(fx, p)); float4 b = fx.passT[2].read(uint2(id));
          if (b.z == 1.0) return now;
          float2 from = fx.uv - b.xy / fx.size; if (b.z == 2.0) from += (hash22(id + cycle) - 0.5) * size(fx, p) * 6.0 / fx.size;
          // The old picture, moved, plus what changed in the new one beyond its own motion.
          float4 c = fx.last(from) + (now - fx.before(fx.uv - fx.passT[1].read(uint2(id)).xy / fx.size)) * p.detail;
          c = mix(c, now, (1.0 - p.drag) * 0.5);
          c.a = clamp(c.a, 0.0, 1.0); return float4(clamp(c.rgb, 0.0, c.a), c.a);
        }
        """)
}
