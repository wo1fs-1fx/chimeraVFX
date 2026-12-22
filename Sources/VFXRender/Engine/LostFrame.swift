import Foundation
@preconcurrency import Metal
import os
import VFXCore

/// The graphics processor gave up on what it was drawing. Mostly another program brought it to a halt: it starts anew then, and what it was doing
/// for everybody else is thrown away. Nothing is wrong with such a frame, and drawn again it comes out right. The processor doesn't always
/// know who it was, so a frame that gets the blame is tried again, too.
struct LostFrame: Error {
    let why: Error, what: String
    init(_ why: Error, _ what: String = "this frame") { self.why = why; self.what = what }

    /// Another program did it, as far as is known. (The code is the same as for faults of our own.)
    var isElsewhere: Bool { why.localizedDescription.contains("InnocentVictim") }

    /// It has been tried often enough.
    struct GaveUp: LocalizedError, CustomStringConvertible {
        let last: LostFrame
        var errorDescription: String? { description }
        var description: String {
            last.isElsewhere ? "Another program keeps stopping the graphics processor. Close the ones that use it a lot, then try again."
                : "The graphics processor gave up on \(last.what): \(last.why.localizedDescription)"
        }
    }

    /// How long and how often something is tried again.
    struct Patience {
        private var pause: Double, tries = 0
        init(_ pause: Double = 0.1) { self.pause = pause }

        /// Waits before the next try, longer every time. Throws when there have been enough: a frame that is to blame brings everything on the
        /// screen to a halt each time.
        mutating func wait(_ l: LostFrame) throws {
            tries += 1
            guard tries < (l.isElsewhere ? 6 : 3) else { throw GaveUp(last: l) }
            Thread.sleep(forTimeInterval: pause)
            pause *= 2
        }
    }

    /// Does `work` again when a frame was lost in it.
    static func again<R>(_ pause: Double = 0.1, _ work: () throws -> R) throws -> R {
        var patience = Patience(pause)
        while true { do { return try work() } catch let l as LostFrame { try patience.wait(l) } }
    }
}

/// A queue for work in single pieces. After a halt macOS takes nothing more from the queue it blames ("Ignored"), however long one waits: then
/// there is a new one.
public final class GPUQueue: Sendable {
    private let state = OSAllocatedUnfairLock(uncheckedState: GPU.shared.device.makeCommandQueue())
    var now: MTLCommandQueue? { state.withLockUnchecked { $0 } }

    public init() {}

    public func commands() -> MTLCommandBuffer? {
        let c = now?.makeCommandBuffer()
        c?.addCompletedHandler { [weak self] in if $0.error != nil { self?.leave($0.commandQueue) } }
        return c
    }

    func leave(_ old: MTLCommandQueue) { state.withLockUnchecked { if $0 === old { $0 = old.device.makeCommandQueue() } } }
}
