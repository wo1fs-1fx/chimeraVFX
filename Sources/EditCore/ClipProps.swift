import Foundation

/// The built-in properties of clips, by kind. Every one is stored in `Clip.props` under its id when it
/// differs from the default, and (unless noted) can be animated.
public enum ClipProps {
    // MARK: Where it sits

    public static let position: ParamSpec = {
        var s = ParamSpec(id: "position", name: "Position", kind: .point, def: .point(.zero), range: -100_000...100_000, slider: -1000...1000, unit: .px,
                          help: "Pixels from the middle of the frame: x right, y down. [0, 0] is centered", group: "Transform")
        s.isPosition = true
        return s
    }()
    public static let scale: ParamSpec = {
        var s = ParamSpec(id: "scale", name: "Scale", kind: .point, def: .point(Vec2(100, 100)), range: -10_000...10_000, slider: 0...300, unit: .percent,
                          help: "100 is the size it was placed at. One number for both, or [width, height]; negative flips", group: "Transform")
        s.isLinked = true
        return s
    }()
    public static let rotation = ParamSpec(id: "rotation", name: "Rotation", kind: .angle, def: 0, range: -36000...36000, slider: -180...180, unit: .degrees, help: "Degrees, clockwise. 720 is two turns", group: "Transform")
    public static let anchor = ParamSpec(id: "anchor", name: "Anchor", kind: .point, def: .point(.zero), range: -100_000...100_000, slider: -1000...1000, unit: .px,
                                         help: "The point it scales and turns around, in pixels from its own middle", group: "Transform")
    public static let opacity = ParamSpec(id: "opacity", name: "Opacity", kind: .number, def: 100, range: 0...100, unit: .percent, help: "0 is invisible, 100 is solid", group: "Transform")
    public static let rotationX = ParamSpec(id: "rotationX", name: "Tilt (3D)", kind: .angle, def: 0, range: -36000...36000, slider: -90...90, unit: .degrees, help: "Turns it in depth around its horizontal axis", group: "3D")
    public static let rotationY = ParamSpec(id: "rotationY", name: "Swing (3D)", kind: .angle, def: 0, range: -36000...36000, slider: -90...90, unit: .degrees, help: "Turns it in depth around its vertical axis", group: "3D")
    public static let depth = ParamSpec(id: "depth", name: "Depth (3D)", kind: .number, def: 0, range: -100_000...20_000, slider: -3000...1500, unit: .px, help: "Pushes it away (negative) or brings it closer (positive)", group: "3D")
    public static let skew = ParamSpec(id: "skew", name: "Skew", kind: .angle, def: 0, range: -85...85, unit: .degrees, help: "Slants it sideways", group: "3D")

    public static let transform = [position, scale, rotation, opacity, anchor, rotationX, rotationY, depth, skew]

    // MARK: Cropping (pictures and videos)

    public static let crop: [ParamSpec] = [
        ParamSpec(id: "cropLeft", name: "Left", kind: .number, def: 0, range: 0...100, unit: .percent, help: "Cuts this much off the left side", group: "Crop"),
        ParamSpec(id: "cropRight", name: "Right", kind: .number, def: 0, range: 0...100, unit: .percent, help: "Cuts this much off the right side", group: "Crop"),
        ParamSpec(id: "cropTop", name: "Top", kind: .number, def: 0, range: 0...100, unit: .percent, help: "Cuts this much off the top", group: "Crop"),
        ParamSpec(id: "cropBottom", name: "Bottom", kind: .number, def: 0, range: 0...100, unit: .percent, help: "Cuts this much off the bottom", group: "Crop"),
        ParamSpec(id: "cropRound", name: "Round Corners", kind: .number, def: 0, range: 0...100, unit: .percent, help: "Rounds the corners: 100 makes a pill or a circle", group: "Crop"),
        ParamSpec(id: "cropFeather", name: "Soft Edge", kind: .number, def: 0, range: 0...500, slider: 0...100, unit: .px, help: "Fades the cropped edges", group: "Crop"),
    ]

    // MARK: Time

    /// Only used once it has keyframes: which moment of the source is showing.
    public static let timeRemap = ParamSpec(id: "timeRemap", name: "Time Remap", kind: .number, def: 0, range: 0...360_000, unit: .seconds,
                                            help: "Which second of the source shows. Keyframe it for speed ramps and freezes: its speed graph is the playback speed", group: "Time")

    // MARK: Sound

    public static let audio: [ParamSpec] = [
        ParamSpec(id: "volume", name: "Volume", kind: .number, def: 100, range: 0...400, slider: 0...200, unit: .percent, help: "100 is as recorded, 0 is silent, 200 is twice as loud. Decibels work, too: \"-6 dB\"", group: "Audio"),
        ParamSpec(id: "pan", name: "Pan", kind: .number, def: 0, range: -100...100, unit: .percent, help: "-100 is all left, 100 is all right", group: "Audio"),
        ParamSpec(id: "fadeIn", name: "Fade In", kind: .number, def: 0, range: 0...600, slider: 0...5, unit: .seconds, help: "Seconds the sound takes to come up", group: "Audio", animatable: false),
        ParamSpec(id: "fadeOut", name: "Fade Out", kind: .number, def: 0, range: 0...600, slider: 0...5, unit: .seconds, help: "Seconds the sound takes to go away at the end", group: "Audio", animatable: false),
    ]

    // MARK: Text

    public static let text: [ParamSpec] = [
        ParamSpec(id: "text", name: "Text", kind: .text, def: "Title", help: "What it says. \\n starts a new line", group: "Text"),
        ParamSpec(id: "font", name: "Font", kind: .font, def: "Archivo", help: "A font family on this computer", group: "Text"),
        ParamSpec(id: "weight", name: "Weight", kind: .number, def: 700, range: 100...900, help: "100 thin, 400 regular, 700 bold, 900 black", group: "Text"),
        ParamSpec(id: "width", name: "Width", kind: .number, def: 100, range: 50...150, unit: .percent, help: "Letter width, for fonts that have it (Archivo: 62–125)", group: "Text"),
        ParamSpec(id: "italic", name: "Italic", kind: .toggle, def: false, help: "Slanted letters", group: "Text"),
        ParamSpec(id: "size", name: "Size", kind: .number, def: 96, range: 1...4000, slider: 8...400, unit: .px, help: "Letter size. 96 is a title, 48 a subtitle, 200 fills the frame", group: "Text"),
        ParamSpec(id: "color", name: "Color", kind: .color, def: "#FFFFFF", help: "The letters' color", group: "Text"),
        ParamSpec(id: "align", name: "Align", kind: .choice, def: "center", options: [.init("left", "Left"), .init("center", "Center"), .init("right", "Right"), .init("justify", "Justify")], group: "Text"),
        ParamSpec(id: "tracking", name: "Tracking", kind: .number, def: 0, range: -100...1000, slider: -20...100, help: "Space between letters, in thousandths of the size times ten", group: "Text"),
        ParamSpec(id: "leading", name: "Line Height", kind: .number, def: 110, range: 20...400, slider: 70...200, unit: .percent, help: "Distance between lines", group: "Text"),
        ParamSpec(id: "wrap", name: "Wrap Width", kind: .number, def: 0, range: 0...20_000, slider: 0...1920, unit: .px, help: "Breaks lines at this width; 0 never wraps", group: "Text"),
        ParamSpec(id: "case", name: "Case", kind: .choice, def: "asTyped", options: [.init("asTyped", "As Typed"), .init("upper", "UPPERCASE"), .init("lower", "lowercase")], group: "Text"),
        ParamSpec(id: "fill2", name: "Second Color", kind: .color, def: "#FFFFFF00", help: "Not clear: the letters fade from Color to this one", group: "Text"),
        ParamSpec(id: "fillAngle", name: "Gradient Angle", kind: .angle, def: 90, range: -360...360, unit: .degrees, help: "90 runs top to bottom, 0 left to right", group: "Text"),
        ParamSpec(id: "strokeWidth", name: "Outline", kind: .number, def: 0, range: 0...200, slider: 0...30, unit: .px, help: "Outline thickness", group: "Text"),
        ParamSpec(id: "strokeColor", name: "Outline Color", kind: .color, def: "#000000", group: "Text"),
        ParamSpec(id: "strokeOnly", name: "Hollow", kind: .toggle, def: false, help: "Draws only the outline, in the letters' color", group: "Text"),
        ParamSpec(id: "shadow", name: "Shadow", kind: .number, def: 0, range: 0...100, unit: .percent, help: "A soft shadow that keeps the letters readable on any picture. The effect Drop Shadow has more to set", group: "Text"),
        ParamSpec(id: "boxColor", name: "Box Color", kind: .color, def: "#00000000", help: "A box behind the text; clear for none", group: "Box"),
        ParamSpec(id: "boxPadding", name: "Box Padding", kind: .number, def: 24, range: 0...1000, slider: 0...120, unit: .px, group: "Box"),
        ParamSpec(id: "boxRound", name: "Box Corners", kind: .number, def: 12, range: 0...1000, slider: 0...120, unit: .px, group: "Box"),
        ParamSpec(id: "boxPerLine", name: "Box per Line", kind: .toggle, def: false, help: "Each line gets its own box, like captions", group: "Box"),
        // The animator: a window that sweeps over the letters. Inside it the offsets below apply.
        ParamSpec(id: "animBy", name: "Animate By", kind: .choice, def: "letter", options: [.init("letter", "Letter"), .init("word", "Word"), .init("line", "Line"), .init("all", "All Together")],
                  help: "What moves as one piece", group: "Text Animator"),
        ParamSpec(id: "reveal", name: "Reveal", kind: .number, def: 100, range: 0...100, unit: .percent, help: "How much of the text has arrived. Keyframe 0 → 100 to bring it in piece by piece", group: "Text Animator"),
        ParamSpec(id: "conceal", name: "Conceal", kind: .number, def: 0, range: 0...100, unit: .percent, help: "How much of the text has left. Keyframe 0 → 100 to send it off", group: "Text Animator"),
        ParamSpec(id: "revealSoft", name: "Overlap", kind: .number, def: 40, range: 0...100, unit: .percent, help: "0: one piece after another. 100: nearly all at once", group: "Text Animator"),
        ParamSpec(id: "revealOrder", name: "Order", kind: .choice, def: "forward", options: [.init("forward", "Start to End"), .init("backward", "End to Start"), .init("center", "From the Middle"), .init("edges", "From the Edges"), .init("random", "Random")], group: "Text Animator"),
        ParamSpec(id: "revealEase", name: "Piece Ease", kind: .choice, def: "easeOut", options: Easing.all.map { .init($0.id, $0.name) }, help: "How each piece arrives", group: "Text Animator"),
        ParamSpec(id: "animOffset", name: "From Offset", kind: .point, def: .point(Vec2(0, 40)), range: -10_000...10_000, slider: -300...300, unit: .px, help: "Where each piece comes from", group: "Text Animator"),
        ParamSpec(id: "animScale", name: "From Scale", kind: .number, def: 100, range: 0...2000, slider: 0...300, unit: .percent, group: "Text Animator"),
        ParamSpec(id: "animRotation", name: "From Rotation", kind: .angle, def: 0, range: -3600...3600, slider: -180...180, unit: .degrees, group: "Text Animator"),
        ParamSpec(id: "animOpacity", name: "From Opacity", kind: .number, def: 0, range: 0...100, unit: .percent, group: "Text Animator"),
        ParamSpec(id: "animBlur", name: "From Blur", kind: .number, def: 0, range: 0...200, slider: 0...60, unit: .px, group: "Text Animator"),
        ParamSpec(id: "animTracking", name: "From Tracking", kind: .number, def: 0, range: -100...1000, slider: -20...200, help: "Extra letter spacing that closes up as the text arrives", group: "Text Animator"),
        ParamSpec(id: "cursor", name: "Typing Cursor", kind: .text, def: "", help: "A character that follows the reveal, like | or ▌. It blinks when nothing is typed", group: "Text Animator"),
    ]

    // MARK: Shapes

    public static let shapes: [ParamSpec.Option] = [
        .init("rectangle", "Rectangle"), .init("ellipse", "Ellipse"), .init("polygon", "Polygon"), .init("star", "Star"), .init("line", "Line"),
        .init("arrow", "Arrow"), .init("heart", "Heart"), .init("ring", "Ring"), .init("arc", "Arc"), .init("burst", "Burst"), .init("bubble", "Speech Bubble"), .init("path", "Drawn Path"),
    ]

    public static let shape: [ParamSpec] = [
        ParamSpec(id: "shape", name: "Shape", kind: .choice, def: "rectangle", options: shapes, group: "Shape", animatable: false),
        ParamSpec(id: "shapeSize", name: "Size", kind: .point, def: .point(Vec2(400, 400)), range: 0...20_000, slider: 0...1920, unit: .px, help: "Width and height", group: "Shape"),
        ParamSpec(id: "fill", name: "Fill", kind: .color, def: "#B48EF7", help: "Clear for none", group: "Shape"),
        ParamSpec(id: "fill2", name: "Second Color", kind: .color, def: "#FFFFFF00", help: "Not clear: the fill fades from Fill to this one", group: "Shape"),
        ParamSpec(id: "fillAngle", name: "Gradient Angle", kind: .angle, def: 90, range: -360...360, unit: .degrees, help: "90 runs top to bottom, 0 left to right", group: "Shape"),
        ParamSpec(id: "stroke", name: "Outline Color", kind: .color, def: "#FFFFFF", group: "Shape"),
        ParamSpec(id: "strokeWidth", name: "Outline", kind: .number, def: 0, range: 0...2000, slider: 0...60, unit: .px, help: "Outline thickness; lines and arrows use it too", group: "Shape"),
        ParamSpec(id: "round", name: "Round Corners", kind: .number, def: 0, range: 0...5000, slider: 0...200, unit: .px, group: "Shape"),
        ParamSpec(id: "points", name: "Points", kind: .number, def: 5, range: 3...64, help: "Corners of a polygon, star or burst", group: "Shape", integer: true),
        ParamSpec(id: "inner", name: "Inner Size", kind: .number, def: 45, range: 0...100, unit: .percent, help: "How deep a star's notches go; a ring's hole", group: "Shape"),
        ParamSpec(id: "path", name: "Path", kind: .outline, def: .outline(Outline([])), help: "The drawn outline, in percent of the size", group: "Shape"),
        ParamSpec(id: "trimStart", name: "Trim Start", kind: .number, def: 0, range: 0...100, unit: .percent, help: "Where the outline starts", group: "Trim Outline"),
        ParamSpec(id: "trimEnd", name: "Trim End", kind: .number, def: 100, range: 0...100, unit: .percent, help: "Where the outline ends. Keyframe 0 → 100 to draw it on", group: "Trim Outline"),
        ParamSpec(id: "trimOffset", name: "Trim Offset", kind: .angle, def: 0, range: -36000...36000, slider: 0...360, unit: .degrees, help: "Moves the drawn part around the outline", group: "Trim Outline"),
        ParamSpec(id: "dash", name: "Dash", kind: .number, def: 0, range: 0...2000, slider: 0...100, unit: .px, help: "Dash length; 0 for a solid line", group: "Trim Outline"),
        ParamSpec(id: "gap", name: "Gap", kind: .number, def: 12, range: 0...2000, slider: 0...100, unit: .px, group: "Trim Outline"),
        ParamSpec(id: "roundCaps", name: "Round Ends", kind: .toggle, def: true, group: "Trim Outline"),
    ]

    /// What stands between two words on top of the font's own space, in percent of the size. Letters that are set closer leave the words
    /// apart. And the font that comes with the app has very little room there, the less the heavier it is: "TOOK ME" would read as one word.
    public static func wordSpace(ours: Bool, weight: Double, width: Double, tracking: Double) -> Double {
        let heavy = ((weight - 400) / 500).clamped(0, 1), narrow = ((125 - width) / 25).clamped(0, 1)
        return max(0, tracking) + (ours ? (1.5 + 7.2 * pow(heavy, 1.7)) * (0.25 + 0.75 * narrow) : 0)
    }

    /// What a new shape is made with, so it looks right at once. `unit` is the frame's scale (`Comp.unit`).
    public static func newShape(_ id: String, unit u: Double) -> [String: Prop] {
        func px(_ n: Double) -> Prop { Prop(.number((n * u).rounded())) }
        func size(_ w: Double, _ h: Double) -> Prop { Prop(.point(Vec2((w * u).rounded(), (h * u).rounded()))) }
        var p = ["shape": Prop(.text(id)), "shapeSize": size(400, 400)]
        switch id {
        // Those are nothing but their outline.
        case "line", "arrow": p["shapeSize"] = size(600, 0); p["strokeWidth"] = px(14)
        case "arc": p["strokeWidth"] = px(24)
        case "bubble": p["shapeSize"] = size(560, 380); p["round"] = px(48)
        case "burst": p["points"] = 12; p["inner"] = 68
        default: break
        }
        return p
    }

    public static let solid: [ParamSpec] = [
        ParamSpec(id: "color", name: "Color", kind: .color, def: "#17191C", group: "Solid"),
    ]

    // MARK: Masks

    public static let mask: [ParamSpec] = [
        ParamSpec(id: "center", name: "Center", kind: .point, def: .point(Vec2(50, 50)), range: -1000...1000, slider: 0...100, unit: .percent, help: "The middle of the mask, in percent of the picture"),
        ParamSpec(id: "size", name: "Size", kind: .point, def: .point(Vec2(50, 50)), range: 0...1000, slider: 0...100, unit: .percent, help: "Width and height, in percent of the picture"),
        ParamSpec(id: "rotation", name: "Rotation", kind: .angle, def: 0, range: -36000...36000, slider: -180...180, unit: .degrees),
        ParamSpec(id: "round", name: "Round Corners", kind: .number, def: 0, range: 0...100, unit: .percent),
        ParamSpec(id: "path", name: "Path", kind: .outline, def: .outline(Outline([])), help: "The drawn outline, in percent of the picture"),
        ParamSpec(id: "feather", name: "Feather", kind: .number, def: 0, range: 0...2000, slider: 0...200, unit: .px, help: "Softens the edge: it fades this far to both sides"),
        ParamSpec(id: "expansion", name: "Expansion", kind: .number, def: 0, range: -2000...2000, slider: -100...100, unit: .px, help: "Grows or shrinks the mask"),
        ParamSpec(id: "opacity", name: "Opacity", kind: .number, def: 100, range: 0...100, unit: .percent),
    ]

    // MARK: By clip

    /// Every effect has this one: how much of it shows.
    public static let mix = ParamSpec(id: "mix", name: "Mix", kind: .number, def: 100, range: 0...100, unit: .percent, help: "0 is the picture without the effect, 100 the full effect")

    /// The properties a kind of clip has, in the order they are shown.
    public static func specs(for kind: ClipKind) -> [ParamSpec] {
        switch kind {
        case .video: return transform + crop + [timeRemap] + audio
        case .comp: return transform + crop + [timeRemap] + audio
        case .image: return transform + crop
        case .audio: return audio + [timeRemap]
        case .text: return text + transform
        case .shape: return shape + transform
        case .solid: return solid + transform + crop
        case .adjustment: return [opacity]
        case .null: return [position, scale, rotation, anchor, rotationX, rotationY, depth]
        }
    }

    private static let index: [ClipKind: [String: ParamSpec]] = Dictionary(uniqueKeysWithValues: ClipKind.allCases.map { k in
        (k, Dictionary(specs(for: k).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
    })

    public static func spec(_ id: String, _ kind: ClipKind) -> ParamSpec? { index[kind]?[id] }

    static let maskIndex: [String: ParamSpec] = Dictionary(uniqueKeysWithValues: mask.map { ($0.id, $0) })

    /// Other names people and agents use for the properties.
    public static let aliases: [String: String] = [
        "pos": "position", "xy": "position", "location": "position", "translate": "position", "size": "scale", "zoom": "scale", "rotate": "rotation", "angle": "rotation",
        "alpha": "opacity", "transparency": "opacity", "fade": "opacity", "anchorpoint": "anchor", "pivot": "anchor", "origin": "anchor", "z": "depth", "tilt": "rotationX", "swing": "rotationY",
        "rotatex": "rotationX", "rotatey": "rotationY", "xrotation": "rotationX", "yrotation": "rotationY", "zrotation": "rotation", "rotationz": "rotation", "gain": "volume", "loudness": "volume", "level": "volume", "balance": "pan",
        "content": "text", "string": "text", "caption": "text", "fontfamily": "font", "typeface": "font", "fontsize": "size", "textsize": "size", "fontweight": "weight", "bold": "weight",
        "textcolor": "color", "fontcolor": "color", "fillcolor": "fill", "letterspacing": "tracking", "lineheight": "leading", "alignment": "align", "textalign": "align",
        "outline": "strokeWidth", "outlinewidth": "strokeWidth", "outlinecolor": "strokeColor", "strokecolour": "strokeColor", "background": "boxColor", "backgroundcolor": "boxColor",
        "cornerradius": "round", "radius": "round", "corners": "round", "borderradius": "round", "sides": "points", "remap": "timeRemap", "timeremapping": "timeRemap", "sourcetime": "timeRemap",
        "width": "width", "wrapwidth": "wrap", "maxwidth": "wrap", "typeon": "reveal", "typewriter": "reveal",
    ]
}
