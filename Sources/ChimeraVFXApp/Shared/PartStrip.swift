import AppKit
import SwiftUI
import VFXCore

/// Something from start to end, with the part of it that is meant: both ends can be pulled like on a phone, and pointing at it looks at a moment.
struct PartStrip<Ground: View>: View {
    /// Seconds.
    let length: Double
    /// The shortest part, and where a moment really is.
    let frame: Double
    let snap: (Double) -> Double
    /// nil for all of it.
    let part: ClosedRange<Double>?
    /// Where the line is.
    let time: Double?
    var height: CGFloat = 40
    /// A moment is looked at. nil when the pointer has gone.
    let look: (Double?) -> Void
    let choose: (ClosedRange<Double>?) -> Void
    @ViewBuilder let ground: Ground
    @State private var grabbed: Bool?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, x = { (t: Double) -> CGFloat in CGFloat(t / max(frame, length)) * w }, a = x(part?.lowerBound ?? 0), b = x(part?.upperBound ?? length)
            ZStack(alignment: .topLeading) {
                ground.frame(width: w, height: height).clipShape(RoundedRectangle(cornerRadius: 5))
                Theme.void.faded(0.62).ui.frame(width: max(0, a), height: height).clipShape(RoundedRectangle(cornerRadius: 5))
                Theme.void.faded(0.62).ui.frame(width: max(0, w - b), height: height).clipShape(RoundedRectangle(cornerRadius: 5)).offset(x: b)
                RoundedRectangle(cornerRadius: 5).strokeBorder((part == nil ? Theme.edgeHover : Theme.accent).ui, lineWidth: part == nil ? 1 : 1.5).frame(width: max(4, b - a), height: height).offset(x: a)
                ForEach([a, b - 9], id: \.self) { h in
                    ZStack { RoundedRectangle(cornerRadius: 3).fill((part == nil ? Theme.raised : Theme.accent).ui); Capsule().fill((part == nil ? Theme.text2 : Theme.accentInk).ui).frame(width: 2, height: 12) }
                        .frame(width: 9, height: height).offset(x: h)
                }
                if let time { Rectangle().fill(Theme.text.ui).frame(width: 1.5, height: height + 8).offset(x: min(w - 1.5, max(0, x(min(time, length)) - 0.75)), y: -4) }
            }
            .contentShape(Rectangle())
            .onContinuousHover { p in
                guard grabbed == nil else { return }
                if case .active(let q) = p { look(moment(q.x, w)); (end(q.x, a, b) != nil ? NSCursor.resizeLeftRight : .arrow).set() } else { look(nil); NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { e in
                let t = moment(e.location.x, w)
                if grabbed == nil, abs(e.translation.width) > 1 { grabbed = end(e.startLocation.x, a, b) }
                if let start = grabbed { pull(start, to: t) }
                look(t)
            }.onEnded { _ in grabbed = nil })
            .accessibilityChildren {
                HStack {
                    spoken("Start of the part", part?.lowerBound ?? 0) { pull(true, to: $0) }
                    spoken("End of the part", part?.upperBound ?? length) { pull(false, to: $0) }
                }
            }
        }
        .frame(height: height)
    }

    /// The end that is held at `x`: true for the start.
    private func end(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat) -> Bool? {
        let da = abs(x - a - 4), db = abs(x - b + 4)
        return min(da, db) < 9 ? da <= db : nil
    }

    private func pull(_ start: Bool, to t: Double) {
        let r = part ?? 0...length, new = start ? max(0, min(t, r.upperBound - frame))...r.upperBound : r.lowerBound...min(length, max(t, r.lowerBound + frame))
        // Pulled out all the way, it is everything again.
        choose(new.lowerBound <= 0 && new.upperBound > length - frame / 2 ? nil : new)
    }

    /// An end of the part for VoiceOver: a tenth of a second at a time.
    private func spoken(_ name: String, _ t: Double, _ move: @escaping (Double) -> Void) -> some View {
        Color.clear.accessibilityElement().accessibilityLabel(name).accessibilityValue(TimeText.clock(t))
            .accessibilityAdjustableAction { d in let to = snap(t + (d == .increment ? 0.1 : -0.1)); move(to); look(to) }
    }

    private func moment(_ x: CGFloat, _ w: CGFloat) -> Double { snap(min(max(0, Double(x / max(1, w)) * length), length)) }
}
