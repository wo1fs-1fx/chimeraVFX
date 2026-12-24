import EditCore

/// An effect that shows nothing: numbers with a name, for expressions to read. One slider then moves many things.
enum ExpressionControls {
    static let controls = EffectDef(
        "controls", "Controls", .frame,
        about: "Holds a slider, an angle, a checkbox, a color and a point for expressions to read, as effect(\"Controls\")(\"Slider\"): one place to change or animate many settings. It shows nothing itself.",
        tags: ["expression controls", "expression", "slider control", "angle control", "checkbox control", "color control", "point control", "slider", "null", "rig", "link settings"],
        params: [
            .number("slider", "Slider", 0, -1_000_000...1_000_000, .none, "effect(\"Controls\")(\"Slider\") in an expression", slider: 0...100),
            .angle("angle", "Angle", 0, "effect(\"Controls\")(\"Angle\"), in degrees"),
            .toggle("checkbox", "Checkbox", false, "effect(\"Controls\")(\"Checkbox\"), 1 when it is on"),
            .color("color", "Color", "#B48EF7", "effect(\"Controls\")(\"Color\"), for the color of something else"),
            ParamSpec(id: "point", name: "Point", kind: .point, def: .point(.zero), range: -100_000...100_000, slider: -1000...1000, unit: .px, help: "effect(\"Controls\")(\"Point\"), a place counted from the middle, like Position"),
        ],
        passes: [])
}
