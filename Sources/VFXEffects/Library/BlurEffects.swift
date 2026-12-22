import VFXCore

enum BlurEffects {
    static let all: [EffectDef] = [gaussian]

    static let gaussian = EffectDef(
        "gaussianBlur", "Gaussian Blur", .blur,
        about: "Softens the whole picture evenly. Keyframe the radius to pull focus.",
        tags: ["soft", "defocus", "smooth"],
        params: [
            .px("radius", "Radius", 24, 0...600, "How far each point spreads", slider: 0...150),
            .choice("direction", "Direction", "both", [("both", "Both"), ("horizontal", "Horizontal"), ("vertical", "Vertical")]),
        ],
        presets: [EffectPreset("Light", ["radius": 8]), EffectPreset("Heavy", ["radius": 90])],
        passes: [.blur { $0.text("direction") == "both" ? $0["radius"] : 0 }, .run("line")],
        margin: { $0["radius"] * 1.5 },
        shader: """
        // The even blur is done by the engine; one direction alone is done here.
        float4 line(FX fx, P p) {
          if (p.direction == 0) return fx.prev();
          float2 d = (p.direction == 1 ? float2(1, 0) : float2(0, 1)) / fx.size;
          float s = max(p.radius * 0.5, 0.01), step_ = max(1.0, s * 3.0 / 24.0), n = 0.0;
          float4 c = 0.0;
          for (int i = -24; i <= 24; i++) { float x = float(i) * step_, w = exp(-0.5 * x * x / (s * s)); c += fx.src(fx.uv + d * x) * w; n += w; }
          return c / n;
        }
        """)
}
