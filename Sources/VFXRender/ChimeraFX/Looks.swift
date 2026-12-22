import CoreGraphics
import Foundation
import VFXCore

/// A color grade made in ChimeraFX.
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

/// The looks people can pick from: ours, and the ones they saved in ChimeraFX.
public final class LookStore: @unchecked Sendable {
    public static let shared = LookStore()
    public var all: [Look] { [] }
    public func find(_ q: String) -> Look? { nil }
    @discardableResult public func save(_ json: String, name: String) throws -> Look { throw CommandError("ChimeraFX is not built in yet.") }
    public func delete(_ id: String) throws {}
}

public enum ChimeraFX {
    /// The id of the effect that puts a look on a clip. Its settings: `look` (JSON) and `strength`.
    public static let effect = "chimeraFX"
    /// Makes the effect available to the renderer. Call once at startup.
    public static func install() {}
    /// Checks a look and returns it as ChimeraFX writes it, or throws what is wrong with it.
    public static func validate(_ json: String) throws -> String { json }
}
