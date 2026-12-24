import AppKit
import EditCore
import Observation
import SwiftUI

/// "Show Me Around": a few short notes on the real window, for the first time someone opens a project. Every one can be skipped.
@MainActor @Observable
final class Tour {
    struct Stop { let area: String; let title: String; let text: String }
    static let stops = [
        Stop(area: "library", title: "Everything you add is here", text: "Your files, and effects, transitions, titles, movements and color looks. Drag them onto the timeline or the picture, or double-click them."),
        Stop(area: "timeline", title: "Arrange it down here", text: "Drag clips to move them, and their ends to make them shorter. The main lane closes gaps by itself. Space plays, B is the blade that cuts."),
        Stop(area: "viewer", title: "Work on the picture itself", text: "Click something in it to move it, make it larger or turn it. Double-click a text to write."),
        Stop(area: "inspector", title: "Everything can move", text: "The settings of the clip you select. The diamond beside one keeps its value for this moment. Go to another moment, change it, and it moves from one to the other. G shows the curves."),
        Stop(area: "agents", title: "You don’t have to do it alone", text: "Claude Code and other agents can edit this project while you watch. Whatever they do, you can undo."),
    ]

    @ObservationIgnored weak var model: AppModel?
    private(set) var at = 0
    var stop: Stop { Tour.stops[at] }

    func start() { at = 0; Saved.set("toured", true); model?.panels.over = .tour }
    /// What there is to say about the new project waits until this is over.
    @ObservationIgnored var then: (() -> Void)?
    func end() { model?.panels.over = nil; then?(); then = nil }

    /// Somebody has seen it on this Mac. (Tests never do, and are never asked to.)
    var isKnown: Bool { Saved.testing || Saved.bool("toured", false) }
    /// The first project ever opened on this Mac.
    func startOnce() {
        guard !isKnown else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in MainActor.assumeIsolated { if let m = self?.model, m.project != nil, m.panels.over == nil { self?.start() } } }
    }

    func move(_ by: Int) {
        let n = at + by
        guard n < Tour.stops.count else { return end() }
        at = max(0, n)
        // The settings and the handles of a clip only show when one is selected.
        if ["viewer", "inspector"].contains(stop.area), let m = model, m.selection.isEmpty, let k = m.aimed.first { m.select(k.id) }
    }

    func handle(_ e: NSEvent) -> Bool {
        switch Int(e.keyCode) {
        case 53: end()
        case 36, 76, 124, 49: move(1)
        case 123: move(-1)
        default: return e.modifierFlags.isDisjoint(with: .command)
        }
        return true
    }
}

struct TourView: View {
    let tour: Tour
    let size: CGSize

    var body: some View {
        let s = tour.stop, area = Anchor.frame(s.area)?.insetBy(dx: s.area == "agents" ? -5 : 3, dy: s.area == "agents" ? -5 : 3)
        ZStack(alignment: .topLeading) {
            Shade(hole: area ?? CGRect(x: size.width / 2, y: size.height / 2, width: 0, height: 0), radius: s.area == "agents" ? 16 : 10)
                .fill(Color.black.opacity(0.58), style: FillStyle(eoFill: true)).contentShape(Rectangle()).onTapGesture { tour.move(1) }
            if let a = area {
                RoundedRectangle(cornerRadius: s.area == "agents" ? 16 : 10, style: .continuous).strokeBorder(Theme.accent.ui, lineWidth: 1.5).frame(width: a.width, height: a.height).offset(x: a.minX, y: a.minY).allowsHitTesting(false)
            }
            card(s).offset(place(area))
        }
        .animation(.easeInOut(duration: 0.22), value: tour.at)
        .transition(.opacity)
    }

    private static let card = CGSize(width: 320, height: 172)

    /// Beside the area where there is room, over it when it is wide.
    private func place(_ a: CGRect?) -> CGSize {
        let c = TourView.card
        guard let a else { return CGSize(width: (size.width - c.width) / 2, height: (size.height - c.height) / 2) }
        var x = a.midX - c.width / 2, y = a.midY - c.height / 2
        if a.height < 80 { y = a.maxY + 14 } else if a.maxX + c.width + 30 < size.width, a.width < size.width * 0.5 { x = a.maxX + 16 } else if a.minX > size.width / 2 { x = a.minX - c.width - 16 } else if a.minY > c.height + 60 { y = a.minY - c.height - 16 }
        return CGSize(width: min(max(14, x), size.width - c.width - 14), height: min(max(50, y), size.height - c.height - 14))
    }

    private func card(_ s: Tour.Stop) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(s.title).font(Theme.font(14.5, 680).ui).foregroundStyle(Theme.text.ui)
            Text(s.text).font(Theme.font(12.5, 460).ui).foregroundStyle(Theme.text2.ui).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                HStack(spacing: 5) { ForEach(Tour.stops.indices, id: \.self) { i in Circle().fill((i == tour.at ? Theme.accent : Theme.edgeHover).ui).frame(width: 6, height: 6) } }
                Spacer()
                if tour.at < Tour.stops.count - 1 { LinkButton("Skip", quiet: true) { tour.end() } }
                TextButton(tour.at < Tour.stops.count - 1 ? "Next" : "Start Editing", style: .accent) { tour.move(1) }
            }
        }
        .padding(18).frame(width: TourView.card.width, height: TourView.card.height, alignment: .topLeading)
        .panelShape(14)
    }

    private struct Shade: Shape {
        var hole: CGRect
        let radius: CGFloat
        var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
            get { .init(.init(hole.minX, hole.minY), .init(hole.width, hole.height)) }
            set { hole = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second) }
        }
        func path(in r: CGRect) -> Path { Path { p in p.addRect(r); p.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius), style: .continuous) } }
    }
}
