import VFXCore

enum LightPortrait {
    static let portraitLight = EffectDef(
        "portraitLight", "Portrait Light", .light,
        about: "Lights the person in the picture anew, as if a soft lamp stood beside the camera: one side gets bright, the other falls into shadow, and the background steps back.",
        tags: ["relight", "light my face", "face", "studio", "softbox", "key light", "portrait", "person", "dramatic", "depth", "headshot", "ring light", "lighting", "brighten", "shadow on face", "person light"],
        params: [
            .percent("amount", "Amount", 100, 0...300, "How bright the lamp is", slider: 0...200),
            .angle("angle", "Light From", -145, "Where the lamp stands: 0 right, 90 below, -90 above"),
            .percent("front", "From the Front", 45, 0...100, "From a lamp at the side to one next to the camera"),
            .percent("shade", "Shadow Side", 45, 0...100, "How dark the side away from the lamp gets"),
            .percent("back", "Darken Background", 35, 0...100, "Takes light away from everything behind the person"),
            .color("color", "Light Color", "#FFE2BF", "The color of the lamp"),
            .color("color2", "Shadow Color", "#5B6FB8", "The light left in the shadow and in the background"),
            .percent("relief", "Relief", 40, 0...100, "How much folds, hair and features catch the light"),
        ],
        presets: [
            EffectPreset("Window Light", ["angle": 180, "front": 35, "shade": 60, "back": 45, "color": "#F2F4FF", "color2": "#6F6A86"]),
            EffectPreset("Ring Light", ["front": 100, "shade": 0, "back": 20, "amount": 130, "color": "#FFF6EC", "relief": 15]),
            EffectPreset("Film Noir", ["angle": -20, "front": 10, "shade": 95, "back": 80, "amount": 150, "color": "#FFFFFF", "color2": "#30343C", "relief": 60]),
            EffectPreset("Pink and Blue", ["angle": 180, "front": 25, "shade": 45, "back": 50, "amount": 170, "color": "#FF4FA0", "color2": "#2F7BFF"]),
            EffectPreset("Campfire", ["angle": 60, "front": 30, "shade": 70, "back": 70, "amount": 150, "color": "#FF9A45", "color2": "#3A3F6B"]),
        ],
        passes: [.run("who", scale: 0.25), .blur(scale: 0.25) { _ in 34 }, .blur(scale: 0.25, input: 0) { _ in 150 }, .run("folds", scale: 0.5), .blur(scale: 0.5) { _ in 10 }, .run("effect")],
        assets: [.subject],
        showcase: ["amount": 190, "angle": 180, "front": 20, "shade": 85, "back": 75],
        shader: LightKit.light + """
        // The person; on a cutout everything that is there. When nobody is found there is nobody to light.
        static float person(FX fx, float2 uv) { return min(fx.src(uv).a, fx.has(0) ? fx.aux(0, clamp(uv, 0.004, 0.996)).r : (fx.margin ? 1.0 : 0.0)); }
        float4 who(FX fx, P p) { return float4(person(fx, fx.uv)); }
        float4 folds(FX fx, P p) { float4 c = fx.src(); return float4(luma(plain(c)) * c.a, 0.0, 0.0, c.a); }
        static float high(FX fx, float2 uv) { return 0.45 * smoothstep(0.35, 1.0, fx.pass(1, uv).x) + 0.9 * smoothstep(0.25, 1.0, fx.pass(2, uv).x); }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float m = smoothstep(0.3, 0.7, person(fx, fx.uv)); if (c.a <= 0.0) return c;
          // A blurred outline is like a hill: its slope tells which way a body looks there. Finer slopes in the picture itself are folds and features.
          float2 e = 14.0 * fx.unit(), f = 3.0 * fx.unit();
          float2 slope = float2(high(fx, fx.uv - float2(e.x, 0.0)) - high(fx, fx.uv + float2(e.x, 0.0)), high(fx, fx.uv - float2(0.0, e.y)) - high(fx, fx.uv + float2(0.0, e.y))) * 3.2;
          float2 fold = float2(fx.pass(4, fx.uv - float2(f.x, 0.0)).x - fx.pass(4, fx.uv + float2(f.x, 0.0)).x, fx.pass(4, fx.uv - float2(0.0, f.y)).x - fx.pass(4, fx.uv + float2(0.0, f.y)).x);
          slope += fold / (0.08 + length(fold)) * length(fold) * 7.0 * p.relief;
          float3 n = normalize(float3(slope, 0.55)), lamp = normalize(float3(float2(cos(p.angle), sin(p.angle)) * (1.0 - 0.85 * p.front), 0.12 + 1.1 * p.front));
          float lit = saturate((dot(n, lamp) + 0.25) / 1.25), k = lit * lit * (3.0 - 2.0 * lit);
          float3 a = toLinear(p.color.rgb), b = toLinear(p.color2.rgb), v = toLinear(plain(c)); a /= max(luma(a), 0.02); b /= max(luma(b), 0.02); // colors only tint: how bright it gets is set by the amounts
          float3 on = 0.25 + 2.3 * k * p.amount * mix(float3(1.0), a, 0.8), off = mix(float3(1.0), mix(float3(1.0), b, 0.75), p.shade) * (1.0 - 0.9 * p.shade);
          float3 body = expose(v, mix(off, max(on, off), smoothstep(0.0, 0.75, k * min(p.amount * 2.0, 1.0))));
          float3 behind = v * mix(float3(1.0), mix(float3(1.0), b, 0.6) * 0.22, p.back);
          return premul(toGamma(mix(behind, body, fx.has(0) || fx.margin ? m : 1.0)), c.a);
        }
        """)
}
