import AppKit
import EditCore

/// The clips that show now as parts of the picture, front to back: for VoiceOver, and for programs that find their way through a
/// window the same way. Pressing one selects it, and each has its menu.
extension ViewerView {
    override func accessibilityChildren() -> [Any]? {
        let s = freshScene, front = s.shown.sorted { $0.lane == $1.lane ? $0.start > $1.start : $0.lane > $1.lane }
        // (Nobody else keeps them, and a clip stays the same part as long as it shows.)
        parts = front.compactMap { k in
            guard let b = Rig(k, s.e, time: s.time)?.visible(s.e, s.time) else { return nil }
            let a = map.view(b.low), z = map.view(b.high), r = CGRect(x: a.x, y: a.y, width: z.x - a.x, height: z.y - a.y).intersection(bounds)
            guard !r.isEmpty else { return nil }
            let part = parts.first { $0.clip == k.id } ?? StagePart(k.id, in: self)
            part.rect = r
            part.setAccessibilityLabel(k.name)
            part.setAccessibilitySelected(model.selection.contains(k.id))
            part.setAccessibilityFrame(NSAccessibility.screenRect(fromView: self, rect: r))
            return part
        }
        return (super.accessibilityChildren() ?? []) + parts
    }

    override func accessibilityHitTest(_ p: NSPoint) -> Any? {
        let found = super.accessibilityHitTest(p)
        // (While a text is typed, that lies on top.)
        guard found == nil || found as? NSView === self else { return found }
        _ = accessibilityChildren()
        return parts.first { $0.accessibilityFrame().contains(p) } ?? found
    }
}

final class StagePart: NSAccessibilityElement {
    let clip: ID
    /// Where it shows in the view.
    var rect = CGRect.zero
    private weak var view: ViewerView?

    @MainActor init(_ id: ID, in v: ViewerView) {
        clip = id; view = v
        super.init()
        setAccessibilityParent(v)
        setAccessibilityRole(.layoutItem)
        setAccessibilityEnabled(true)
    }

    override func accessibilityPerformPress() -> Bool {
        MainActor.assumeIsolated { view?.model.select(clip) }
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        MainActor.assumeIsolated {
            guard let v = view else { return }
            if !v.model.selection.contains(clip) { v.model.select(clip) }
            v.clipMenu([]).popUp(positioning: nil, at: NSPoint(x: rect.midX, y: rect.midY), in: v)
        }
        return true
    }
}
