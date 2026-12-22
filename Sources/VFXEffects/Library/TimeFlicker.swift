import Foundation
import VFXCore

extension TimeEffects {
    static let deflicker = EffectDef(
        "deflicker", "Remove Flicker", .time,
        about: "Calms light that flickers: time-lapses that jump in brightness from picture to picture, pulsing lamps, screens and old films. Every frame gets the light its neighbors have on average.",
        tags: ["deflicker", "flicker", "flickering", "time-lapse", "timelapse", "stabilize", "led", "lamp", "screen", "banding", "pumping", "exposure", "brightness", "even", "smooth", "old film", "repair", "fix"],
        params: [
            .percent("amount", "Amount", 100, 0...100, "How much of the flicker is taken away"),
            .number("window", "Smooth Over", 0.35, 0.05...6, .seconds, "The time that gets the same light. Longer for slow pulsing, shorter if real changes of light should stay", slider: 0.1...2),
            .choice("area", "Where", "areas", [("areas", "Each Area"), ("whole", "Whole Picture")], "Each Area finds a single lamp that flickers; Whole Picture is safer when large things move"),
            .toggle("color", "Colors Too", true, "Also evens out light that changes its color"),
        ],
        presets: [
            EffectPreset("Time-Lapse", ["window": 0.8, "area": "whole"]),
            EffectPreset("Lamps and Screens", ["window": 0.2]),
            EffectPreset("Old Film", ["window": 0.6, "area": "whole", "color": false]),
        ],
        passes: [.run("light", scale: 0.0625), .blur(scale: 0.0625) { $0.text("area") == "whole" ? 0 : 260 }, .run("effect")],
        // Four moments before and four after, never closer together than frames are.
        memory: .frames { p, fps, _ in
            let gap = max(1 / fps, (p["window"] / 8 * fps).rounded() / fps)
            return [-4, -3, -2, -1, 1, 2, 3, 4].map { Double($0) * gap }
        },
        stage: .flickering, showcase: ["window": 0.8],
        shader: TimeEffects.moments + """
        // How much light a spot has now, compared with all nine moments, as a power of two. Where something moves by, single moments stand out: the middle ones are counted.
        static float4 lack(FX fx, float2 at, float r) {
          float3 v[9]; float a = 1.0; for (int i = 0; i < 9; i++) { float4 c = 0.0; for (int k = 0; k < 4; k++) c += 0.25 * moment(fx, i, at + (float2(k & 1, k >> 1) - 0.5) * r); v[i] = log2(toLinear(plain(c)) + 0.004); a = min(a, c.a); }
          float3 now = v[0]; for (int i = 0; i < 9; i++) for (int j = 0; j < 8 - i; j++) { float3 lo = min(v[j], v[j + 1]), hi = max(v[j], v[j + 1]); v[j] = lo; v[j + 1] = hi; }
          return float4(clamp((v[2] + v[3] + v[4] + v[5] + v[6]) / 5.0 - now, -2.0, 2.0), 1.0) * a;
        }
        float4 light(FX fx, P p) {
          if (p.area == 0) return lack(fx, fx.uv, 0.008);
          if (any(abs(fx.uv - 0.5) > 0.8 * fwidth(fx.uv))) return 0.0; // one pixel stands for the whole picture
          float4 s = 0.0; for (int k = 0; k < 240; k++) s += lack(fx, (float2(k % 20, k / 20) + 0.5) / float2(20.0, 12.0), 0.02); return s / 240.0;
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), k = p.area == 0 ? fx.prev() : fx.passT[0].sample(smpNearest, fx.map(float2(0.5))); float3 d = k.a > 0.01 ? k.rgb / k.a : float3(0.0); if (!p.color) d = dot(d, float3(0.25, 0.6, 0.15));
          float3 v = toLinear(plain(c)), gain = exp2(d * p.amount), up = 1.0 - pow(max(1.0 - v, 0.0), gain); // brighter rolls off, white stays white
          return premul(toGamma(mix(v * gain, up, step(1.0, gain))), c.a);
        }
        """)
}
