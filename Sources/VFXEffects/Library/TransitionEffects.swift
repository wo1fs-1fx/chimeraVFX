import VFXCore

enum TransitionEffects {
    static let all: [EffectDef] = [crossfade]

    static let crossfade = EffectDef(
        "crossfade", "Cross Dissolve", .transition, kind: .transition,
        about: "One picture fades into the next. The quiet classic.",
        tags: ["fade", "dissolve", "mix"],
        params: [],
        shader: """
        float4 effect(FX fx, P p) { return mix(fx.from(fx.uv), fx.to(fx.uv), fx.progress); }
        """)
}
