import EditCore
import Foundation

/// How clips leave: the way they came, but quicker, and gone exactly at the end of the clip.
enum MotionOut {
    static let all: [Move] = calm + slides + pops + space + looks + [draw] + letters

    private static let calm: [Move] = [
        Move("fadeOut", "Fade Out", .leave, 0.5, "Disappears softly.", tags: ["disappear", "dissolve", "soft"], kinds: Move.pictures.union([.adjustment]))
            .keys { _ in [.opacity([(0, 1, .fade), (1, 0, .end)])] },
        Move("riseOut", "Rise Out", .leave, 0.6, "Goes up a little while it fades away.", tags: ["fade up", "slide up", "elegant"])
            .keys { s in [.move([(0, 0, 0, .release), (1, 0, -90 * s.u, .end)]), .vanish(from: 0.35)] },
        Move("dropOut", "Drop Out", .leave, 0.65, "Lifts a touch, then sinks away.", tags: ["fall", "down", "sink"])
            .keys { s in [.move([(0, 0, 0, .swing), (0.3, 0, s.fills ? 0 : -9 * s.u, .release), (1, 0, 130 * s.u, .end)]), .vanish(from: 0.5)] },
        Move("fall", "Fall", .leave, 1.0, "Tips over and falls out of the frame.", tags: ["gravity", "drop", "collapse", "playful"])
            .keys { s in
                let far = s.away(0, 1), k = s.spring
                return [.move([(0, 0, 0, .swing), (0.2, 0, -14 * k * s.u, .fall), (1, far.x, far.y, .end)], fixed: true), .turn([(0, 0, .swing), (0.24, -3 * k, .fall), (1, 24, .end)])]
            }.set { $0.blur = true; $0.hide = [(0, .swing), (0.22, .swing), (1, .end)] },
    ]

    private static let slides: [Move] = [
        slide("slideToLeft", "Slide to Left", -1, 0, "to the left"), slide("slideToRight", "Slide to Right", 1, 0, "to the right"),
        slide("slideToTop", "Slide to Top", 0, -1, "upward"), slide("slideToBottom", "Slide to Bottom", 0, 1, "downward"),
        Move("whipOut", "Whip Out", .leave, 0.5, "Draws back, then shoots off to the right with motion blur.", tags: ["fast", "swish", "energetic", "smear"])
            .keys { s in
                let far = s.away(1, 0), k = s.spring
                return [.move([(0, 0, 0, .swing), (0.38, -30 * k * s.u, 0, .depart), (1, far.x, far.y, .end)], fixed: true), .skew([(0, 0, .swing), (0.38, -6 * k, .swing), (0.8, 14, .end)])]
            }.set { $0.blur = true; $0.hide = [(0, .swing), (0.38, .swing), (1, .end)] },
    ]

    private static func slide(_ id: String, _ name: String, _ x: Double, _ y: Double, _ word: String) -> Move {
        Move(id, name, .leave, 0.7, "Picks up speed and leaves the frame \(word).", tags: ["fly out", "push out", "exit"])
            .keys { s in let far = s.away(x, y); return [.move([(0, 0, 0, .depart), (1, far.x, far.y, .end)], fixed: true)] }
            .set { $0.blur = true }
    }

    private static let pops: [Move] = [
        Move("softShrink", "Soft Shrink", .leave, 0.45, "Grows by a hair, then shrinks a little and fades.", tags: ["scale", "gentle", "app"])
            .keys { _ in [.scale([(0, 1, .swing), (0.32, 1.02, .release), (1, 0.85, .end)]), .vanish(from: 0.45)] },
        Move("popOut", "Pop Out", .leave, 0.45, "Swells, then snaps down to nothing.", tags: ["bouncy", "scale", "sticker", "social"])
            .keys { _ in [.scale([(0, 1, .swing), (0.38, 1.1, .depart), (1, 0, .end)]), .vanish(from: 0.85)] }.set { $0.blur = true },
        Move("stretchOut", "Stretch Out", .leave, 0.5, "Squashes onto its lower edge, then shoots away tall and thin.", tags: ["squash", "cartoon", "rubber"])
            .keys { s in let k = s.spring; return s.planted([(0, 1, 1, .swing), (0.42, 1 + 0.12 * k, 1 - 0.14 * k, .depart), (1, 0.5, 1.8, .end)]) + [.vanish(from: 0.72)] }
            .set { $0.blur = true; $0.grows = true },
    ]

    private static let space: [Move] = [
        Move("zoomPast", "Zoom Past", .leave, 0.7, "Rushes at the camera and past it.", tags: ["depth", "3d", "fly through", "scale up"])
            .keys { s in
                // A clip can only come 3000 pixels closer; in large frames its size does the rest.
                let camera = Pose.camera(s.comp), near = min(camera * 0.8, 2990), rest = (1 - near / camera) / 0.2
                return [.depth([(0, 0, .depart), (1, near, .end)], fixed: true), .vanish(from: 0.86)] + (rest > 1.01 ? [.scale([(0, 1, .depart), (1, rest, .end)])] : [])
            }.set { $0.blur = true },
        Move("zoomAway", "Zoom Away", .leave, 0.8, "Flies off into the distance.", tags: ["depth", "3d", "scale down", "recede"])
            .keys { s in [.depth([(0, 0, .depart), (1, -2.6 * Pose.camera(s.comp), .end)]), .vanish(from: 0.5)] }.set { $0.blur = true },
        Move("spinOut", "Spin Out", .leave, 0.7, "Winds up, then turns away into a small spot.", tags: ["rotate", "whirl", "twist"])
            .keys { s in [.turn([(0, 0, .swing), (0.34, -8 * s.spring, .depart), (1, 200, .end)]), .scale([(0, 1, .swing), (0.34, 1.04, .depart), (1, 0.2, .end)]), .vanish(from: 0.72)] }.set { $0.blur = true; $0.grows = true },
        Move("swingOut", "Swing Out", .leave, 0.75, "Swings shut like a door, in 3D.", tags: ["3d", "door", "hinge", "rotate"])
            .keys { s in [.swing([(0, 0, .swing), (0.32, s.fills ? 0 : 9, .fall), (1, -98, .end)]), .vanish(from: 0.88)] + s.hinged(-1, 0, arriving: false) }.set { $0.blur = true },
        Move("flipOut", "Flip Out", .leave, 0.6, "Flips over in 3D around its middle and is gone.", tags: ["3d", "card", "rotate"])
            .keys { s in [.tilt([(0, 0, .swing), (0.32, 10 * s.spring, .fall), (1, -98, .end)]), .vanish(from: 0.88)] }.set { $0.blur = true; $0.hide = [(0, .swing), (0.32, .swing), (1, .end)] },
        Move("foldUp", "Fold Up", .leave, 0.7, "Folds up to its upper edge, in 3D, like a sheet of paper.", tags: ["3d", "paper", "close", "hinge"])
            .keys { s in [.tilt([(0, 0, .swing), (0.3, 8, .fall), (1, -96, .end)]), .vanish(from: 0.9)] + s.hinged(0, -1, arriving: false) }.set { $0.blur = true },
    ]

    private static let looks: [Move] = [
        Move("blurOut", "Blur Out", .leave, 0.7, "Goes out of focus while it fades away.", tags: ["focus", "dreamy", "soft", "defocus"])
            .keys { _ in [.scale([(0, 1, .fade), (1, 1.07, .end)]), .effect("gaussianBlur", "radius", [(0.1, 0, .fade), (1, 60, .end)]), .vanish(from: 0.55)] },
        Move("glitchOut", "Glitch Out", .leave, 0.5, "Jumps around, flickers and is cut off, like a bad signal.", tags: ["digital", "error", "stutter", "tech"])
            .keys { s in
                let u = s.u
                return [.move([(0, 0, 0, .step), (0.14, 7 * u, -2 * u, .step), (0.3, -30 * u, 0, .step), (0.42, 9 * u, 6 * u, .step), (0.56, -98 * u, -4 * u, .step), (0.7, 22 * u, 0, .step), (0.84, -48 * u, 10 * u, .step), (1, 74 * u, -6 * u, .end)]),
                        .stretch([(0.3, 1, 1, .step), (0.42, 1, 1.12, .step), (0.56, 1.3, 0.85, .step), (0.7, 1, 1, .step), (0.84, 1.8, 0.3, .end)]),
                        .opacity([(0, 1, .step), (0.42, 0.2, .step), (0.49, 1, .step), (0.7, 0, .step), (0.77, 0.8, .step), (1, 0, .end)])]
            },
    ]

    private static let draw = Move("drawOff", "Draw Off", .leave, 0.8, "The outline runs out of itself; a filled shape empties first.", tags: ["trim", "line", "erase", "stroke"], kinds: [.shape])
        .keys { s in [.share("trimStart", [(0, 0, .turn), (1, 100, .end)], ofRest: false)] + s.outlined(arriving: false) }

    // A piece leaves by the way it would have come, backward: what settles gently on arrival goes off gently and gets faster.
    private static let letters: [Move] = [
        // Typing run backward: the cursor stays behind the last letter that is left.
        text("typewriterOut", "Delete Text", 0.7, "Deletes itself letter by letter from the end, with a cursor.", tags: ["typing", "backspace", "terminal", "code"]) { _, _ in
            ["revealEase": "hold", "revealSoft": 0, "cursor": "|"]
        }.keys { _ in [.share("reveal", [(0, 1, .even), (1, 0, .end)])] }.set { $0.pace = { (Double(Letter.count($0)) / 30).clamped(0.3, 2) } },
        text("lettersSink", "Letters Sink", 0.8, "Letters go down one after another.", tags: ["characters", "stagger", "wave"]) { s, n in
            ["animOffset": .point(Vec2(0, Letter.size(s) * 0.55)), "revealEase": "easeOut", "revealSoft": Letter.overlap(n.letters, 0.42, s)]
        }.set { $0.pace = { (0.42 + 0.02 * Double(Letter.count($0))).clamped(0.5, 1.6) } },
        text("wordsPopOut", "Words Pop Out", 0.7, "Words shrink away one by one.", tags: ["captions", "social", "stagger"]) { s, n in
            ["animBy": "word", "animScale": 55, "animOffset": .point(Vec2(0, Letter.size(s) * 0.14)), "revealEase": "overshoot", "revealSoft": Letter.overlap(n.words, 0.32, s)]
        }.set { $0.pace = { (0.32 + 0.07 * Double(Letter.words($0))).clamped(0.4, 2) } },
        text("wordsBlur", "Words Blur", 0.9, "Words drift out of focus one after another.", tags: ["blur", "elegant", "fade"]) { s, n in
            ["animBy": "word", "animOffset": .point(Vec2(0, -Letter.size(s) * 0.2)), "animBlur": .number((Letter.size(s) * 0.3).clamped(8, 120)), "revealEase": "easeOut", "revealSoft": Letter.overlap(n.words, 0.55, s)]
        }.set { $0.pace = { (0.55 + 0.06 * Double(Letter.words($0))).clamped(0.6, 2) } },
        text("linesSlideOut", "Lines Slide Out", 0.8, "Whole lines slide out to the right, one after another.", tags: ["rows", "list", "stagger"]) { s, n in
            ["animBy": "line", "animOffset": .point(Vec2(150 * s.u, 0)), "revealEase": "easeOut", "revealSoft": Letter.overlap(n.lines, 0.55, s)]
        }.set { $0.pace = { (0.55 + 0.1 * Double(Letter.lines($0))).clamped(0.6, 2) } },
        text("lettersScatter", "Letters Scatter", 1.0, "Letters drop out of the line in no particular order, turning as they go.", tags: ["fall", "random", "playful", "characters"]) { s, n in
            ["animOffset": .point(Vec2(0, Letter.size(s) * 1.1)), "animRotation": 38, "revealOrder": "random", "revealEase": "easeOut", "revealSoft": Letter.overlap(n.letters, 0.5, s)]
        }.set { $0.pace = { (0.5 + 0.025 * Double(Letter.count($0))).clamped(0.7, 2) } },
        text("trackingOpen", "Tracking Open", 1.1, "Letters drift apart while the text fades. Film titles do this.", tags: ["cinematic", "spacing", "elegant", "kerning"]) { s, _ in
            ["animBy": "all", "animTracking": 24, "animBlur": .number((Letter.size(s) * 0.05).clamped(2, 30)), "revealEase": "easeOut", "revealSoft": 100]
        },
    ]

    private static func text(_ id: String, _ name: String, _ d: Double, _ about: String, tags: [String], _ settings: @escaping @Sendable (Stage, Letter.Counts) -> [String: Value]) -> Move {
        Move(id, name, .leave, d, about, tags: tags + ["text", "letters"], kinds: [.text])
            .keys { _ in [.share("conceal", [(0, 0, .even), (1, 100, .end)], ofRest: false)] }
            .set { $0.letters = { s in settings(s, Letter.Counts(s.clip)) } }
    }
}
