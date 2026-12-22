import AppKit
import SwiftUI
import VFXCore

/// The row of tools over the timeline.
struct ToolStrip: View {
    let model: AppModel

    var body: some View {
        let t = model.timeline
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(TimelineState.Tool.allCases, id: \.self) { tool in
                    IconButton(tool.symbol, tool.help, on: t.tool == tool) { t.tool = tool }
                }
            }
            .padding(.leading, 8)
            .frame(width: TimelineState.header - 1, alignment: .leading)
            Line(vertical: true).frame(height: 16)
            HStack(spacing: 2) {
                IconButton("arrow.right.and.line.vertical.and.arrow.left", "Snapping (N): hold ⌘ while dragging to turn it off for a moment", on: t.snapping) { t.snapping.toggle() }
                MagnetButton(on: model.comp.magnetic) { model.editComp("Magnetic Lane") { $0.magnetic.toggle(); Timeline.pack(&$0) } }
                IconButton("cursorarrow.motionlines", "Skimming (⌃S): the viewer shows what is under the pointer", on: t.skimming) { t.skimming.toggle() }
            }
            .padding(.horizontal, 6)
            Line(vertical: true).frame(height: 16)
            adds.padding(.horizontal, 6)
            Spacer(minLength: 8)
            IconButton("point.bottomleft.forward.to.point.topright.scurvepath", "Curve editor (G)", on: model.panels.showCurves) { model.panels.showCurves.toggle() }
            Segments(words: Binding(get: { t.rows }, set: { t.rows = $0 }), [(.small, "S", "Small lanes: just names"), (.medium, "M", "Medium lanes"), (.large, "L", "Large lanes: big pictures, and the sound under them")], height: 22).padding(.horizontal, 6)
            ZoomControl(model: model).padding(.trailing, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window.ui)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.void.ui).frame(height: 1) }
    }

    private var adds: some View {
        HStack(spacing: 2) {
            IconButton("textformat", "Add text (⌃T)") { model.use(.element("text")) }
            ShapeButton(model: model)
            IconButton("square.fill", "Add a solid (⌘Y)", glyph: 11) { model.use(.element("solid")) }
            IconButton("slider.horizontal.below.rectangle", "Add an adjustment clip (⌥⌘Y): its effects change everything under it") { model.use(.element("adjustment")) }
            IconButton("bookmark.fill", "Add a marker at the playhead (M)", glyph: 11) { model.addMarker() }
        }
    }
}

/// A menu of shapes behind a button like the others.
private struct ShapeButton: View {
    let model: AppModel
    @State private var over = false
    var body: some View {
        Menu {
            ForEach(ClipProps.shapes.filter { $0.id != "path" }, id: \.id) { s in
                Button { model.use(.element(s.id)) } label: { Label(s.name, systemImage: ClipPainter.figures[s.id] ?? "square.fill") }
            }
        } label: {
            Image(systemName: "square.on.circle").font(.system(size: 12, weight: .medium))
                .foregroundStyle((over ? Theme.text : Theme.text2).ui)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill((over ? Theme.hover.faded(0.7) : .clear).ui))
                .contentShape(Rectangle())
        }
        .plainMenu().onHover { over = $0 }.help("Add a shape").accessibilityLabel("Add a shape")
    }
}

private struct MagnetButton: View {
    let on: Bool
    let action: () -> Void
    @State private var over = false
    private let words = "Magnetic main lane (⌥N): its clips close up by themselves, and what lies over them moves along"
    var body: some View {
        Button(action: action) {
            Magnet().fill((on ? Theme.accent : (over ? Theme.text : Theme.text2)).ui).frame(width: 11, height: 12)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill((on ? Theme.wash : (over ? Theme.hover.faded(0.7) : .clear)).ui))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help(words).accessibilityLabel("Magnetic main lane").accessibilityValue(on ? "On" : "Off")
    }
}

/// A horseshoe with its two tips. (There is no such symbol in the system.)
private struct Magnet: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, leg = w * 0.31, tip = r.height * 0.2, m = CGPoint(x: r.midX, y: r.maxY - w / 2), top = r.minY + tip + 1.2
        p.addRect(CGRect(x: r.minX, y: r.minY, width: leg, height: tip))
        p.addRect(CGRect(x: r.maxX - leg, y: r.minY, width: leg, height: tip))
        p.move(to: CGPoint(x: r.minX, y: top))
        p.addLine(to: CGPoint(x: r.minX, y: m.y))
        p.addArc(center: m, radius: w / 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX, y: top))
        p.addLine(to: CGPoint(x: r.maxX - leg, y: top))
        p.addLine(to: CGPoint(x: r.maxX - leg, y: m.y))
        p.addArc(center: m, radius: w / 2 - leg, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + leg, y: top))
        p.closeSubpath()
        return p
    }
}

/// Closer, wider, everything. The slider goes in even steps of "twice as close".
private struct ZoomControl: View {
    let model: AppModel
    var body: some View {
        let t = model.timeline, z = model.zooms, lo = log2(z.lowerBound), hi = log2(z.upperBound)
        HStack(spacing: 0) {
            IconButton("minus", "Wider (⌘−)", size: 20, glyph: 9.5) { model.zoom(by: 1 / 1.5) }
            SlideBar(((log2(t.perSecond) - lo) / max(0.01, hi - lo)).clamped(0, 1), in: 0...1) { v, _ in model.zoom(by: exp2(lo + v * (hi - lo)) / t.perSecond) }.frame(width: 104).environment(\.controlName, "Timeline Zoom")
            IconButton("plus", "Closer (⌘+)", size: 20, glyph: 9.5) { model.zoom(by: 1.5) }
            IconButton("arrow.up.left.and.arrow.down.right", "Everything (⇧Z)", glyph: 11.5) { t.fit(0, max(1, model.comp.duration)) }.padding(.leading, 2)
        }
    }
}

/// The playhead's time, over the lanes' names. Click it to type another one: "5", "1:20", "0:04:12", "+10".
struct TimeCorner: View {
    let model: AppModel
    @State private var typing = false
    @State private var text = ""
    @State private var over = false
    @FocusState private var focused: Bool

    var body: some View {
        let c = model.comp, now = TimeText.timecode(model.player.calm, c.rate)
        ZStack(alignment: .leading) {
            Theme.window.ui
            if typing {
                TextField("", text: $text).textFieldStyle(.plain).font(Theme.digits(12.5, .medium).ui).foregroundStyle(Theme.text.ui).tint(Theme.accent.ui)
                    .focused($focused)
                    .onSubmit { go() }
                    .onExitCommand { typing = false }
                    .onChange(of: focused) { if !focused { typing = false } }
                    .padding(.horizontal, 6).frame(width: 104, height: 21).well(true, radius: 5).padding(.leading, 6)
            } else {
                Text(now).font(Theme.digits(12.5, .medium).ui).foregroundStyle((over ? Theme.accentBright : Theme.text).ui)
                    .padding(.horizontal, 6).frame(height: 21)
                    .background(RoundedRectangle(cornerRadius: 5).fill((over ? Theme.hover.faded(0.6) : .clear).ui))
                    .contentShape(Rectangle())
                    .onTapGesture { type(now) }
                    .onHover { over = $0 }
                    .help("The playhead's time. Click to type another one")
                    .padding(.leading, 6)
                    .accessibilityElement().accessibilityLabel("Time at the Playhead").accessibilityValue(now).accessibilityAddTraits(.isButton).accessibilityAction { type(now) }
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.void.ui).frame(height: 1) }
    }

    private func type(_ now: String) {
        text = now
        typing = true
        DispatchQueue.main.async { focused = true; DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSText)?.selectAll(nil) } }
    }

    private func go() {
        let c = model.comp, s = text.trimmingCharacters(in: .whitespaces)
        // "+10" and "-10" go on from here, in frames.
        if let f = s.first, f == "+" || f == "-", let n = Int(s.dropFirst()) { model.player.step(f == "+" ? n : -n) } else if let t = TimeText.read(.string(s), rate: c.rate, length: c.duration) { model.player.seek(c.clips.isEmpty ? t : min(t, c.duration)) }
        typing = false
    }
}
