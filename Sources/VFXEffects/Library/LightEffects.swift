import VFXCore

enum LightEffects {
    static let all: [EffectDef] = [glow]

    static let glow = EffectDef(
        "glow", "Glow", .light,
        about: "Bright parts spill light around them. Good on titles, neon, skies and highlights.",
        tags: ["bloom", "neon", "shine", "halo"],
        params: [
            .percent("amount", "Amount", 80, 0...400),
            .px("radius", "Radius", 40, 1...400, "How far the light reaches", slider: 1...160),
            .percent("threshold", "Threshold", 55, 0...100, "Only parts brighter than this glow"),
            .color("tint", "Tint", "#FFFFFF", "Colors the light"),
        ],
        presets: [EffectPreset("Dreamy", ["amount": 120, "radius": 90, "threshold": 30]), EffectPreset("Neon Violet", ["amount": 200, "radius": 60, "threshold": 40, "tint": "#B48EF7"])],
        passes: [.run("bright", scale: 0.5), .blur(scale: 0.5, linear: false, input: 0) { $0["radius"] * 0.35 }, .blur(scale: 0.25, input: 0) { $0["radius"] }, .run("add")],
        margin: { $0["radius"] * 2 },
        shader: """
        float4 bright(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c); float k = max3(v.r, v.g, v.b);
          return c * smoothstep(p.threshold - 0.1, p.threshold + 0.15, k);
        }
        float4 add(FX fx, P p) {
          float4 c = fx.src();
          float3 light = (fx.pass(1, fx.uv).rgb * 0.6 + fx.pass(2, fx.uv).rgb) * p.tint.rgb * p.amount;
          float3 rgb = c.rgb + light * (1.0 - c.rgb * 0.7);
          return float4(rgb, clamp(c.a + max3(light.r, light.g, light.b), 0.0, 1.0));
        }
        """)
}
