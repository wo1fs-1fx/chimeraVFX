import VFXCore

enum TimeEffects {
    static let all: [EffectDef] = [trails]

    static let trails = EffectDef(
        "trails", "Trails", .time,
        about: "Moving things leave a fading trail behind them.",
        tags: ["echo", "ghost", "motion", "afterimage"],
        params: [
            .percent("length", "Length", 80, 0...98, "How slowly the trail fades"),
            .choice("blend", "Blend", "lighten", [("lighten", "Lighten"), ("normal", "Normal"), ("darken", "Darken")]),
        ],
        memory: .feedback(warmup: { Int(5.5 / max(0.02, 1 - $0["length"] / 100)) }),
        shader: """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), t = fx.last(fx.uv) * p.length;
          if (p.blend == 0) return max(c, t);
          if (p.blend == 1) return mix(c, fx.last(fx.uv), p.length * 0.9);
          float4 b = fx.last(fx.uv); return float4(min(c.rgb, mix(float3(c.a), b.rgb, p.length)), c.a);
        }
        """)
}
