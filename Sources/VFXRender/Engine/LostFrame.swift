import Foundation
@preconcurrency import Metal
import VFXCore

/// Another program brought the graphics processor to a halt. It starts anew then, and what it was doing for everybody else is thrown away.
/// Nothing is wrong with such a frame: drawn again it comes out right.
struct LostFrame: Error {
    /// What an error of the graphics processor means.
    static func reason(_ e: Error, _ what: String = "this frame") -> Error {
        e.isElsewhere ? LostFrame() : CommandError("The graphics processor gave up on \(what): \(e.localizedDescription)")
    }

    /// Does `work` again if a frame was lost in it. The other program may need a few seconds to come to an end.
    static func again<R>(_ work: () throws -> R) throws -> R {
        for pause in [0.1, 0.2, 0.4, 0.8, 0] {
            do { return try work() } catch is LostFrame { Thread.sleep(forTimeInterval: pause) }
        }
        throw CommandError("Another program keeps stopping the graphics processor. Close the ones that use it a lot, then try again.")
    }
}

extension Error {
    /// Another program did it. (The code is the same as for faults of our own.)
    var isElsewhere: Bool { localizedDescription.contains("InnocentVictim") }
}
