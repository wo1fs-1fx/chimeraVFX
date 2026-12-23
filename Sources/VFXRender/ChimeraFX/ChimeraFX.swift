import CoreGraphics
import Foundation
import Metal
import os
import VFXCore

/// ChimeraFX in this app: the effect that puts a look on a clip, and what people and agents need to work with looks.
public enum ChimeraFX {
    /// The id of the effect that puts a look on a clip. Its settings: `look` (the look's JSON, or the name of one in the LookStore) and `strength`.
    public static let effect = "chimeraFX"

    /// Makes the effect available to the renderer. Call once at startup.
    public static func install() {
        RenderEngine.register(effect) { try draw($0) }
    }

    /// Where ChimeraFX keeps what people make with it: a folder for each program it works in. Ours is `chimeraVFX`.
    static var home: URL {
        if ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"] != nil { return Places.home.appendingPathComponent("ChimeraFX", isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ChimeraFX", isDirectory: true)
    }

    // MARK: Looks as text

    /// What ChimeraFX makes of a look.
    public struct Checked: Sendable {
        /// The look as ChimeraFX writes it: every setting there, in range, tools in order.
        public let json: String
        public let name: String
        public let category: String
        /// What it does, in one line: "Exposure (+0.30 stops), Film Grain (25%, 1.5 px)".
        public let about: String
        /// Tools and settings that don't exist and were left out.
        public let warnings: [String]
    }

    /// Checks a look (format chimerafx.look, version 1 or 2), or throws what is wrong with it. With a name, the look gets that name.
    public static func check(_ json: String, name: String = "") throws -> Checked {
        let r = try JSON.parse(LookScript.text("check", json, name))
        return Checked(json: r["json"]?.text ?? json, name: r["name"]?.text ?? "Look", category: r["category"]?.text ?? "", about: r["about"]?.text ?? "", warnings: (r["warnings"]?.array ?? []).compactMap(\.text))
    }

    /// Checks a look and returns it as ChimeraFX writes it, or throws what is wrong with it.
    public static func validate(_ json: String) throws -> String { try check(json).json }

    /// A look in one line: what its tools do. For something that is not a look, what is wrong with it.
    public static func describe(_ json: String) -> String {
        do { return try check(json).about } catch { return "\(error)" }
    }
    public static func describe(_ look: Look) -> String { describe(look.json) }

    /// A LUT in a .cube file as a look. It gets the video's own values, as in every editor.
    public static func importCube(_ url: URL) throws -> String {
        let text = try Places.text(url)
        do { return try LookScript.text("cube", text, url.deletingPathExtension().lastPathComponent) } catch { throw CommandError("\(url.lastPathComponent) is not a LUT ChimeraFX can use: \(error)") }
    }

    /// Every tool a look can have, with its settings, their ranges and what they do: for agents that write looks themselves.
    public static func tools() throws -> JSON { try JSON.parse(LookScript.text("tools")) }

    // MARK: Drawing

    /// The look in an effect's setting, which can also be the name of one.
    private static func text(_ wanted: String) throws -> String {
        wanted.drop(while: \.isWhitespace).hasPrefix("{") ? wanted : try LookStore.shared.get(wanted).json
    }

    /// Posted when a look is ready that a still frame was drawn without: `RenderEngine.Output.unfinished`.
    public static let ready = Notification.Name("ChimeraFX.ready")

    static let background = DispatchQueue(label: "ChimeraFX", qos: .utility)
    private static let calls = OSAllocatedUnfairLock(initialState: 0)

    /// Gets the looks and the shaders of a project ready in the background, what is known of shaky footage, and the list of looks to choose from, so that neither playback
    /// nor a menu has to wait for them. For when a project was opened or changed; what is ready already costs nothing. What shows near `t` comes first.
    public static func prepare(_ project: Project, at t: Double = 0) {
        Steadying.shared.prepare(project)
        let call = calls.withLock { n in n += 1; return n }
        background.async {
            // (In the middle of a drag the next call is there already.)
            guard call == calls.withLock({ $0 }) else { return }
            GPU.shared.prepare(project)
            let looks = looks(of: project, project.main) { max(0, $0.start - t, (t - $0.end) * 4) }
            // The first time after an installation, the shaders have to be compiled.
            if !looks.isEmpty { _ = LookShaders.pipeline("look_step") }
            for l in looks.prefix(LookPlan.most * 3 / 4) {
                // When the project has changed again, there is another call for that.
                guard call == calls.withLock({ $0 }) else { return }
                _ = try? LookPlan.of(text(l))
            }
            // Large LUTs in the look folders take a moment to read.
            _ = LookStore.shared.all
        }
    }

    /// Every look of a project once, those of a composition's nearest clips first.
    private static func looks(of project: Project, _ comp: ID, _ far: (Clip) -> Double) -> [String] {
        var clips: [(effects: [Effect], far: Double)] = [], looks: [String] = []
        for c in project.comps { for k in c.clips where !k.effects.isEmpty { clips.append((k.effects, c.id == comp ? far(k) : 1e9)) } }
        for e in clips.sorted(by: { $0.far < $1.far }).flatMap(\.effects) where e.type == effect && e.enabled {
            if let l = e.params["look"]?.value.text, !looks.contains(l), !l.allSatisfy(\.isWhitespace) { looks.append(l) }
        }
        return looks
    }

    /// For an export: gets the looks and shaders of what comes ready while the frames before are drawn. Call what it returns when the export is over.
    static func workAhead(_ project: Project, _ comp: ID, from t: Double) -> () -> Void {
        let goes = OSAllocatedUnfairLock(initialState: true), looks = looks(of: project, comp) { $0.end > t ? max(0, $0.start - t) : 1e9 }
        GPU.shared.prepare(project)
        DispatchQueue.global(qos: .userInitiated).async {
            for l in looks.prefix(LookPlan.most * 3 / 4) where goes.withLock({ $0 }) { _ = try? LookPlan.of(text(l)) }
        }
        return { goes.withLock { $0 = false } }
    }

    /// A clip's picture with its look on it.
    private static func draw(_ call: CustomCall) throws -> Picture {
        let ctx = call.ctx
        let amount = (call.values["strength"] / 100).clamped(0, 1) * (call.values["mix"] / 100).clamped(0, 1)
        let wanted = call.values.text("look")
        guard amount > 0, !wanted.allSatisfy(\.isWhitespace) else { return call.input }
        do {
            let look = try text(wanted), plan = ctx.draft || ctx.hurry ? try LookPlan.quick(look, soon: !ctx.draft) : try LookPlan.of(look)
            if !ctx.draft, plan.size < LookPlan.full { ctx.unfinished = true; ctx.guesses += 1 }
            let painter = LookPainter(ctx, call.input, frame: call.comp.rate.frame(at: max(0, call.t + call.effect.ahead)))
            let out = painter.paint(plan, amount: amount, mask: ctx.coverage(of: call))
            if !painter.missing.isEmpty { ctx.problems[call.effect.id] = "ChimeraFX Look: this version can't draw \(painter.missing.sorted().joined(separator: ", ")) yet, so “\(plan.name)” is shown without it." }
            return out
        } catch {
            ctx.problems[call.effect.id] = "ChimeraFX Look: \(error)"
            return call.input
        }
    }

    /// A small picture with a look on it, for lists to choose from. Without a picture, the sample scene.
    public static func thumbnail(_ look: Look, picture: CGImage? = nil, width: Int = 320) throws -> CGImage { try thumbnail(look.json, picture: picture, width: width) }

    public static func thumbnail(_ json: String, picture: CGImage? = nil, width: Int = 320) throws -> CGImage {
        try Thumbnails.shared.draw(json, picture, max(16, width))
    }
}

/// Draws small pictures on an engine of its own, so lists of looks don't hold up the viewer.
private final class Thumbnails: @unchecked Sendable {
    static let shared = Thumbnails()
    private let engine = RenderEngine()
    private let lock = NSLock()
    /// The picture asked for last, already small: a list shows many looks on the same one.
    private var last: (picture: CGImage, width: Int, texture: MTLTexture)?

    func draw(_ json: String, _ picture: CGImage?, _ width: Int) throws -> CGImage {
        // Small tables are made in a moment, and at this size nobody sees a difference.
        let plan = try LookPlan.of(json, size: LookPlan.small)
        lock.lock(); defer { lock.unlock() }
        let full = picture.map { (w: $0.width, h: $0.height) } ?? (w: 1920, h: 1080)
        let height = max(1, Int((Double(width) * Double(full.h) / Double(full.w)).rounded()))
        let target = RenderEngine.target(engine.gpu.device, width, height)
        try engine.draw(Project(id: "looks", name: "Looks")) { ctx in
            var pic: Picture
            if let picture {
                var f = SourceFrame(planes: .rgba(try small(picture, width, height)), width: width, height: height, identity: 1)
                f.hasAlpha = true
                pic = try ctx.sourcePicture(f, width: width, height: height, scale: 1, crop: nil, mask: nil)
            } else {
                pic = try SampleScene.picture(ctx, width: width, height: height, at: 1)
            }
            pic.scale = Double(width) / Double(full.w)
            let out = LookPainter(ctx, pic, frame: 0).paint(plan, amount: 1, mask: nil)
            ctx.output(out.tex, into: target, background: .clear, frame: 0)
        }
        guard let i = RenderEngine.image(target) else { throw CommandError("The thumbnail could not be read back.") }
        return i
    }

    private func small(_ picture: CGImage, _ w: Int, _ h: Int) throws -> MTLTexture {
        if let l = last, l.picture === picture, l.width == w { return l.texture }
        guard let c = Drawing.canvas(w, h) else { throw CommandError("There is not enough memory for a thumbnail.") }
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)
        c.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let t = Drawing.texture(c, engine.gpu.device) else { throw CommandError("There is not enough memory for a thumbnail.") }
        last = (picture, w, t)
        return t
    }
}

private extension FrameContext {
    /// Where an effect limited to a mask shows, laid out like the picture. The engine leaves this, and mix, to effects that draw themselves.
    func coverage(of call: CustomCall) -> Tex? {
        guard let id = call.effect.mask, let m = call.clip.masks.first(where: { $0.id == id }), m.enabled else { return nil }
        let pic = call.input
        let v = evaluator(call.comp).values(m, clip: call.clip, at: call.t)
        guard let c = maskCoverage([(m, v)], width: pic.width, height: pic.height, scale: pic.scale) else { return nil }
        return withMargin(Picture(tex: c, width: pic.width, height: pic.height, scale: pic.scale), pic.margin).tex
    }
}

extension Clip {
    private var endsInBars: Bool { effects.last?.type == "cinemaBars" }
    /// Adds effects after those it has. A clip has one look: another one takes its place. The first goes under cinema bars at the end: they stay
    /// black, whatever it does to the shadows. A look in a mask is for that part alone, and keeps its colors on top of the one for the rest.
    public mutating func add(_ list: [Effect]) {
        for e in list {
            if e.type != ChimeraFX.effect { effects.append(e); continue }
            if let i = effects.firstIndex(where: { $0.type == e.type && $0.mask == e.mask }) { effects[i] = e; continue }
            let inside = e.mask == nil ? effects.firstIndex { $0.type == e.type } : nil
            effects.insert(e, at: inside ?? effects.count - (endsInBars ? 1 : 0))
        }
    }
    /// What a new look starts from: the clip without the one it has, and without the bars over it.
    public var ungraded: Clip {
        var k = self
        k.effects.removeAll { $0.type == ChimeraFX.effect }
        if k.endsInBars { k.effects.removeLast() }
        return k
    }
}
