import CoreGraphics
import Foundation
import VFXCore

/// A color grade made with ChimeraFX.
public struct Look: Sendable, Identifiable, Hashable {
    public enum Origin: String, Sendable, Codable { case builtIn, mine }
    public var id: String
    public var name: String
    public var category: String
    public var origin: Origin
    /// The look itself (format chimerafx.look, version 2).
    public var json: String

    public init(id: String, name: String, category: String, origin: Origin, json: String) { self.id = id; self.name = name; self.category = category; self.origin = origin; self.json = json }
}

public final class LookStore: @unchecked Sendable {
    public static let shared = LookStore()
    public var all: [Look] { [] }
    public func find(_ q: String) -> Look? { nil }
    @discardableResult
    public func save(_ json: String, name: String) throws -> Look { throw CommandError("ChimeraFX is not built in yet.") }
    public func delete(_ id: String) throws {}
}

public enum ChimeraFX {
    /// The id of the effect that puts a look on a clip. Its settings: `look` (JSON) and `strength`.
    public static let effect = "chimeraFX"

    /// Makes the effect available to the renderer. Call once at startup.
    public static func install() {
        RenderEngine.register(effect) { try draw($0) }
    }

    /// Checks a look and returns it as ChimeraFX writes it, or throws what is wrong with it.
    public static func validate(_ json: String) throws -> String {
        let r = try JSON.parse(LookScript.text("check", json))
        return r["json"]?.text ?? json
    }

    /// The effect: a clip's picture with its look on it.
    private static func draw(_ call: CustomCall) throws -> Picture {
        let ctx = call.ctx
        let amount = (call.values["strength"] / 100).clamped(0, 1) * (call.values["mix"] / 100).clamped(0, 1)
        let wanted = call.values.text("look").trimmingCharacters(in: .whitespacesAndNewlines)
        guard amount > 0, !wanted.isEmpty else { return call.input }
        do {
            let look = wanted.hasPrefix("{") ? wanted : LookStore.shared.find(wanted)?.json
            guard let look else { throw CommandError("There is no look called “\(wanted)”.") }
            let plan = try LookPlan.of(look)
            let painter = LookPainter(ctx, call.input, frame: call.comp.rate.frame(at: max(0, call.t)))
            return try painter.paint(plan, amount: amount, mask: ctx.coverage(of: call))
        } catch {
            ctx.problems[call.effect.id] = "ChimeraFX Look: \(error)"
            return call.input
        }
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
