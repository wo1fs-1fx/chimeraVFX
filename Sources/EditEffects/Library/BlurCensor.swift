import EditCore

extension BlurEffects {
    static let censor = EffectDef(
        "censor", "Censor", .blur,
        about: "Hides a face, a license plate, a name or a whole person behind blocks, a strong blur or a bar. To stay on something that moves it needs Follow Something in the Video, in the Clip menu.",
        tags: ["hide", "face", "license", "plate", "number", "anonymous", "privacy", "pixelate", "mosaic", "blur face", "bar", "redact", "cover", "witness", "interview", "unknown", "tv", "swear", "nsfw"],
        params: [
            .choice("look", "Look", "blocks", [("blocks", "Blocks"), ("blur", "Blur"), ("bar", "Solid Bar")], "What covers it"),
            .choice("area", "What to Hide", "oval", [("oval", "An Oval"), ("box", "A Box"), ("person", "The Person")], "Oval and box go where you put them; the person is found by itself"),
            .spot("at", "Position", 50, 50, "The middle of the covered part").when("area", "oval", "box"),
            .px("width", "Width", 260, 10...4000, "How wide the covered part is", slider: 20...1000).when("area", "oval", "box"),
            .px("height", "Height", 320, 10...4000, "How tall the covered part is", slider: 20...1000).when("area", "oval", "box"),
            .angle("angle", "Rotation", 0, "For plates and signs that are not level").when("area", "oval", "box"),
            .px("strength", "Strength", 34, 6...400, "Size of the blocks, or how far the blur goes; make sure nothing can be recognized", slider: 10...120).when("look", "blocks", "blur"),
            .percent("soft", "Soft Edge", 0, 0...100, "Fades the border out").when("look", "blocks", "blur"),
            .color("color", "Color", "#000000", "The color of the bar").when("look", "bar"),
        ],
        presets: [
            EffectPreset("Blurred Face", ["look": "blur", "strength": 44, "soft": 45]),
            EffectPreset("License Plate", ["area": "box", "look": "blur", "width": 320, "height": 100, "strength": 40, "soft": 20]),
            EffectPreset("Bar Over the Eyes", ["area": "box", "look": "bar", "width": 260, "height": 64]),
            EffectPreset("Game Show Mosaic", ["area": "box", "width": 520, "height": 420, "strength": 64]),
            EffectPreset("Unknown Person", ["area": "person", "strength": 30]),
        ],
        passes: [.blur(scale: 0.25) { $0.text("look") == "bar" ? 0 : $0["strength"] * ($0.text("look") == "blur" ? 2.4 : 1.1) }, .run("who", scale: 0.125), .blur(scale: 0.125) { $0.text("area") == "person" ? 26 : 0 }, .run("effect")],
        assets: [.when({ $0.text("area") == "person" }, .subject)],
        showcase: ["at": .point(Vec2(63.3, 57)), "width": 270, "height": 290, "strength": 30],
        shader: """
        float4 who(FX fx, P p) { return p.area == 2 && fx.has(0) ? float4(fx.aux(0, clamp(fx.uv, 0.004, 0.996)).r) : float4(0.0); }
        static float2 there(FX fx, P p) { return turn((fx.uv - p.at) * fx.size, -p.angle); }
        // How much of a point is hidden, for a point of the picture. A person gets some room around, so that no outline gives them away.
        static float hidden(FX fx, P p, float2 uv, float2 at) {
          if (p.area == 2) return smoothstep(0.10, 0.16 + 0.5 * p.soft, fx.pass(2, uv).r);
          float2 r = 0.5 * float2(p.width, p.height); float small_ = min(r.x, r.y);
          float d = p.area == 0 ? (length(at / r) - 1.0) * length(at) / max(length(at / r), 1e-3) : sdBox(at, r, 0.0); if (p.area == 0 && length(at) < 1e-3) d = -small_;
          return saturate(0.5 - d / max(1.0, p.soft * small_ * 1.4) - 0.5 * p.soft);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float2 at = there(fx, p), uv = fx.uv;
          if (p.look == 2) return over(premul(p.color) * hidden(fx, p, uv, at), c);
          if (p.look == 1) { float k = hidden(fx, p, uv, at); return k <= 0.0 ? c : mix(c, fx.pass(0, uv), k); }
          // Blocks sit on the thing they hide and turn and travel with it. A block is there or not as a whole.
          float2 to = (floor(at / p.strength) + 0.5) * p.strength; uv = p.at + turn(to, p.angle) / fx.size;
          float k = 0.0; if (p.area < 2) k = hidden(fx, p, uv, to); else for (int i = 0; i < 9; i++) k = max(k, hidden(fx, p, uv + turn((float2(i % 3, i / 3) - 1.0) * 0.5 * p.strength, p.angle) / fx.size, to)); // of a person not even a corner may show
          if (p.soft <= 0.0) k = step(0.5, k);
          return k <= 0.0 ? c : mix(c, fx.pass(0, clamp(uv, 0.0, 1.0)), k);
        }
        """)
}
