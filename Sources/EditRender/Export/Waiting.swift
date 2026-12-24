import Foundation

/// A lock threads can wait at. Waiting ends when something is there, when anyone reports a failure, or when `tick` throws.
final class Gate: @unchecked Sendable {
    private let state = NSCondition()
    private var failure: Error?

    /// Changes what others may be waiting for.
    @discardableResult
    func change<R>(_ work: () -> R) -> R {
        state.lock(); defer { state.unlock() }
        defer { state.broadcast() }
        return work()
    }

    func look<R>(_ work: () -> R) -> R { state.lock(); defer { state.unlock() }; return work() }

    /// Everyone who waits gets the first error reported.
    func fail(_ e: Error) { change { failure = failure ?? e } }
    var hasFailed: Bool { look { failure != nil } }
    func check() throws { if let e = look({ failure }) { throw e } }

    /// Returns what `get` finds (or takes). `tick` is called ten times a second while there is nothing, however much else changes.
    func wait<R>(_ tick: () throws -> Void, for get: () -> R?) throws -> R {
        state.lock(); defer { state.unlock() }
        var next = Date().addingTimeInterval(0.1)
        while true {
            if let failure { throw failure }
            if let r = get() { state.broadcast(); return r }
            guard !state.wait(until: next) else { continue }
            next = Date().addingTimeInterval(0.1)
            state.unlock()
            defer { state.lock() }
            try tick()
        }
    }

    /// The same without giving up on failures.
    func settle(_ done: () -> Bool) { state.lock(); while !done() { state.wait() }; state.unlock() }
}

/// A few things several threads use again and again. Whoever needs one waits until one is back.
final class Turntable<T>: @unchecked Sendable {
    private let gate = Gate()
    private var free: [T]
    private let count: Int

    init(_ items: [T]) { free = items; count = items.count }

    func take(_ tick: () throws -> Void) throws -> T { try gate.wait(tick) { free.popLast() } }

    /// Brings one back, with what went wrong if something did.
    func give(_ x: T, _ error: Error? = nil) {
        if let error { gate.fail(error) }
        gate.change { free.append(x) }
    }

    /// Waits until all of them are back.
    func finish(_ tick: () throws -> Void) throws { try gate.wait(tick) { free.count == count ? () : nil } }
    func settle() { gate.settle { free.count == count } }
}
