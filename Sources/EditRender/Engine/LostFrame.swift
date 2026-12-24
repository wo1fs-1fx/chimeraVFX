import Foundation
@preconcurrency import Metal
import EditCore
import os

/// The graphics processor gave up on what it was drawing. Mostly another program brought it to a halt: it starts anew then, and what it was doing
/// for everybody else is thrown away. Nothing is wrong with such a frame, and drawn again it comes out right. Whose fault it was can't be told
/// for sure, so a frame that may be to blame is tried again, too.
struct LostFrame: Error {
    let why: Error, what: String
    /// Another program did it, as far as can be told.
    let isElsewhere: Bool
    /// There was no memory left for it. Mostly other programs have it, and give it back in a few seconds.
    let isShort: Bool
    /// Memory was read or written that isn't there. Nothing comes to a halt by that, so it is tried again more often, with pictures that are
    /// decoded anew: a texture that looks at memory which is gone would fail every time.
    let isFault: Bool

    /// - Parameter ran: how many seconds it had been at work on it.
    init(_ why: Error, _ what: String = "this frame", ran: Double = 0) {
        self.why = why; self.what = what
        // macOS puts most of them down to another program, also when it was this one. Then it had been drawing for long.
        isElsewhere = why.localizedDescription.contains("InnocentVictim") && ran < 0.05
        isShort = (why as? MTLCommandBufferError)?.code == .outOfMemory
        isFault = (why as? MTLCommandBufferError)?.code == .pageFault
    }

    /// What went wrong with something that was sent, once the graphics processor is done with it.
    init?(_ sent: [MTLCommandBuffer], _ what: String = "this frame") {
        guard let b = sent.first(where: { $0.error != nil }), let e = b.error else { return nil }
        self.init(e, what, ran: b.gpuEndTime - b.gpuStartTime)
    }

    /// It has been tried often enough.
    struct GaveUp: LocalizedError, CustomStringConvertible {
        let last: LostFrame
        var errorDescription: String? { description }
        var description: String {
            last.isElsewhere ? "Another program keeps stopping the graphics processor. Close the ones that use it a lot, then try again."
                : last.isShort ? "The graphics processor has no memory left for \(last.what). Close programs that use it a lot, then try again."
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
            guard tries < (l.isElsewhere || l.isShort ? 6 : l.isFault ? 5 : 3) else { throw GaveUp(last: l) }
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
