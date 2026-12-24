#if DEBUG
import EditCore

/// Projects for trying the inspector: every kind of clip, every kind of setting, and awkward cases.
extension Demo {
    private static let everything = EffectDef(
        "everything", "One of Everything", .stylize, about: "Has a setting of every kind. Only for trying the inspector.", tags: ["test"],
        params: [
            .percent("amount", "Amount", 40, 0...100, "How much of it there is"),
            .px("radius", "Radius", 24, 0...600, "How far it reaches", slider: 0...150),
            .number("exposure", "Exposure", 0, -4...4, .none, "Stops brighter or darker"),
            .integer("steps", "Steps", 6, 2...32, "How many bands"),
            .angle("angle", "Angle", 30, "Which way it runs"),
            .spot("center", "Center", 50, 50, "Where it starts"),
            .color("tint", "Tint", "#B48EF7", "The color of the light").in("Light"),
            .color("shade", "Shade", "#00000080").in("Light"),
            .toggle("glow", "Glow", true, "Lets bright parts spread").in("Light"),
            .percent("glowAmount", "Glow Amount", 50).in("Light").when("glow", "true"),
            .choice("mode", "Mode", "soft", [("soft", "Soft"), ("hard", "Hard"), ("off", "Off")]).in("Shape"),
            .choice("pattern", "Pattern", "dots", [("dots", "Dots"), ("lines", "Lines"), ("squares", "Squares"), ("diamonds", "Diamonds"), ("crosses", "Crosses"), ("waves", "Long Slow Waves")]).in("Shape"),
            .edges().in("Shape"),
            .text("label", "Label", "REC", "What it says").in("Text"),
            ParamSpec(id: "font", name: "Font", kind: .font, def: "Archivo", group: "Text"),
            .curve("tones", "Tones", "Brighter or darker, by brightness"),
            ParamSpec(id: "area", name: "Area", kind: .outline, def: .outline(Outline([]))),
            ParamSpec(id: "table", name: "Color Table", kind: .lut, def: "", help: "A .cube file"),
            ParamSpec(id: "picture", name: "Picture", kind: .media, def: ""),
            ParamSpec(id: "long", name: "A Setting With a Very Long Name", kind: .number, def: 50, range: 0...100, unit: .percent),
            .seed(),
        ],
        presets: [EffectPreset("Soft Light", ["amount": 25, "radius": 80]), EffectPreset("Hard Edges", ["amount": 100, "radius": 4, "mode": "hard"])],
        shader: "float4 effect(FX fx, P p) { return fx.src(fx.uv); }")

    static func inspector(_ name: String) -> Project {
        EffectRegistry.shared.register([everything])
        var p = project("edit"), c = p.mainComp
        func change(_ id: ID, _ f: (inout Clip) -> Void) { if let i = c.index(id) { f(&c.clips[i]) } }
        change("a1") { $0.effects = [Effect(id: "x1", type: "everything")] }
        // Twelve effects on one clip, one of a type nobody knows.
        change("a5") { k in
            k.name = "A clip whose name is much longer than any inspector could ever be wide.mov"
            k.effects = (0..<12).map { Effect(id: "n\($0)", type: ["glow", "gaussianBlur", "everything", "gone"][$0 == 11 ? 3 : $0 % 3]) }
        }
        change("a2") { k in
            k.masks = [Mask(id: "k1", name: "Face", shape: .ellipse), Mask(id: "k2", name: "Sky", shape: .rectangle, mode: .subtract, inverted: true, props: ["feather": 40])]
            k.effects = [Effect(id: "y1", type: "gaussianBlur", mask: "k1")]
        }
        change("s1") { $0.locked = true }
        // One frame long, thousands of keyframes, and a composition in a clip.
        var short = Clip(id: "z1", kind: .solid, name: "One Frame", lane: 4, start: 2, duration: 1.0 / 30)
        short.props["color"] = "#B48EF7"
        var busy = Clip(id: "z2", kind: .text, name: "Busy", lane: 5, start: 0, duration: 10)
        busy.props["text"] = "Three\nlines of\ntext"
        busy.props["rotation"] = Prop(0, keys: (0..<3000).map { Keyframe(Double($0) / 300, .number(Double($0 * 37 % 90))) })
        busy.props["opacity"] = Prop(80, expression: "wiggle(2, 20)")
        busy.props["size"] = Prop(120, expression: "value + nonsense")
        var inner = Comp(id: "inner", name: "Inside", width: c.width, height: c.height, fps: c.fps)
        inner.magnetic = false
        inner.clips = [Clip(id: "q1", kind: .solid, name: "Back", duration: 3), Clip(id: "q2", kind: .text, name: "Front", lane: 1, duration: 3)]
        p.comps.append(inner)
        var nested = Clip(id: "z3", kind: .comp, name: "Nested", lane: 6, start: 1, duration: 3)
        nested.comp = "inner"
        c.clips += [short, busy, nested, Clip(id: "z4", kind: .null, name: "Rig", lane: 7, start: 0, duration: 6)]
        change("z3") { $0.parent = "z4"; $0.matte = Matte(clip: "z2", kind: .luma) }
        p.mainComp = c
        return p
    }
}
#endif
