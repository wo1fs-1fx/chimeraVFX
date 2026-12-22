import CoreGraphics
import VFXRender

/// ChimeraFX Studio in a window of its own, on a clip's picture. (Stand-in: the real one comes with the ChimeraFX part.)
@MainActor
enum StudioWindow {
    static func open(picture: CGImage, look: Look?, name: String, apply: @escaping (Look) -> Void) {}
}
