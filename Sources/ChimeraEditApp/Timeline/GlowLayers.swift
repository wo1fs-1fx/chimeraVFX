import AppKit
import EditCore

/// The light around clips an agent has just changed. It fades by itself, over the lanes, without drawing them again.
@MainActor
struct GlowLayers {
    private var layers: [ID: CALayer] = [:]
    private var since: [ID: Date] = [:]
    static let time = 2.5

    mutating func follow(_ glowing: [ID: Date], _ view: LanesView) {
        for (id, l) in layers where glowing[id] == nil { l.removeFromSuperlayer(); layers[id] = nil; since[id] = nil }
        for (id, at) in glowing where since[id] != at {
            layers[id]?.removeFromSuperlayer()
            let l = CALayer()
            l.cornerRadius = 6
            l.borderWidth = 1.5
            l.borderColor = Theme.accentBright.cgColor
            l.backgroundColor = Theme.accent.withAlphaComponent(0.16).cgColor
            l.shadowColor = Theme.accent.cgColor
            l.shadowOpacity = 1
            l.shadowRadius = 8
            l.shadowOffset = .zero
            l.opacity = 0
            l.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "hidden": NSNull(), "shadowPath": NSNull()]
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 1
            f.toValue = 0
            f.duration = GlowLayers.time
            f.timingFunction = CAMediaTimingFunction(name: .easeIn)
            l.add(f, forKey: "fade")
            view.layer?.addSublayer(l)
            layers[id] = l
            since[id] = at
        }
        place(view)
    }

    func place(_ view: LanesView) {
        for (id, l) in layers {
            let r = view.scene.blocks[id].map { view.rect($0) } ?? .zero
            l.isHidden = !r.intersects(view.bounds)
            guard !l.isHidden else { continue }
            l.frame = r
            // Only the edge shines, so that what is in the clip can still be read.
            let edge = NSBezierPath(roundedRect: l.bounds.insetBy(dx: -4, dy: -4), xRadius: 9, yRadius: 9)
            let inside = l.bounds.insetBy(dx: min(2, r.width / 2), dy: 2)
            edge.append(NSBezierPath(roundedRect: inside, xRadius: 4, yRadius: 4).reversed)
            l.shadowPath = edge.cgPath
        }
    }
}
