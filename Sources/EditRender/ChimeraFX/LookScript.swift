import CryptoKit
import EditCore
import Foundation
import JavaScriptCore

/// The ChimeraFX engine, a JavaScript program, in a virtual machine of its own. For one thread at a time.
final class LookScript {
    private let context: JSContext
    private let api: JSValue
    /// It was stopped in the middle of something.
    private var isBroken = false

    static var folder: URL { Places.resources.appendingPathComponent("chimerafx", isDirectory: true) }
    /// The engine and how it reads LUT files here. The Studio's page gets the same, so both always agree.
    static let engine = ["chimerafx-engine.js", "video.js"]
    private static let sources = Result {
        try (engine + ["edit.js"]).map { name -> (URL, String) in
            let u = LookScript.folder.appendingPathComponent(name)
            guard let s = try? String(contentsOf: u, encoding: .utf8) else { throw CommandError("ChimeraFX is missing from this copy of the app: can't read \(u.path).") }
            return (u, s)
        }
    }

    /// Stands for this version of the engine.
    static let mark: Data? = try? sources.get().reduce(into: SHA256()) { $0.update(data: Data($1.1.utf8)) }.finalize().withUnsafeBytes { Data($0) }

    init() throws {
        guard let c = JSContext(virtualMachine: JSVirtualMachine()) else { throw CommandError("ChimeraFX needs JavaScript, which did not start.") }
        for (url, text) in try LookScript.sources.get() { c.evaluateScript(text, withSourceURL: url) }
        guard c.exception == nil, let a = c.objectForKeyedSubscript("ChimeraEDIT"), a.isObject else {
            throw CommandError("ChimeraFX did not start: \(c.exception?.toString() ?? "its engine is incomplete").")
        }
        context = c
        api = a
        // A large table is read in a few seconds. What takes longer isn't a look.
        Expressions.end(c, after: 30)
    }

    /// Calls a function of edit.js. Its errors are sentences for people.
    @discardableResult
    func call(_ name: String, _ args: Any...) throws -> JSValue {
        context.exception = nil
        let r = api.invokeMethod(name, withArguments: args)
        if let e = context.exception {
            context.exception = nil
            guard e.isObject else { isBroken = true; throw LookScript.tooLong }
            throw CommandError(e.forProperty("message")?.toString() ?? "ChimeraFX failed in “\(name)”.")
        }
        guard let r else { throw CommandError("ChimeraFX gave no answer to “\(name)”.") }
        return r
    }

    /// The numbers of a Float32Array, without copying them.
    private func floats(_ v: JSValue, _ body: (UnsafeBufferPointer<Float>) -> Void) throws {
        let c = context.jsGlobalContextRef
        guard let o = JSValueToObject(c, v.jsValueRef, nil), let p = JSObjectGetTypedArrayBytesPtr(c, o, nil) else { throw CommandError("ChimeraFX gave no table.") }
        body(UnsafeBufferPointer(start: p.assumingMemoryBound(to: Float.self), count: JSObjectGetTypedArrayLength(c, o, nil)))
    }

    // MARK: A few of them, shared

    private static let tooLong = CommandError("ChimeraFX takes too long with this look.")
    private static let lock = NSLock()
    nonisolated(unsafe) private static var idle: [LookScript] = []

    /// Lends out an engine that isn't busy; there are as many as were ever needed at once.
    static func run<R>(_ work: (LookScript) throws -> R) throws -> R {
        lock.lock()
        let kept = idle.popLast()
        lock.unlock()
        let s = try kept ?? LookScript()
        defer { if !s.isBroken { lock.lock(); idle.append(s); lock.unlock() } }
        return try autoreleasepool { try work(s) }
    }

    static func text(_ name: String, _ args: String...) throws -> String {
        try run { s in
            let v = args.count == 1 ? try s.call(name, args[0]) : (args.isEmpty ? try s.call(name) : try s.call(name, args[0], args[1]))
            return v.toString() ?? ""
        }
    }

    /// Bakes the color of a look: `tables` tables of `size` points a side, one after the other, red fastest.
    /// The engine's color code is JavaScript, about two microseconds a point: several machines share the slices.
    /// A dozen tools take a few seconds of the processor. Hundreds would take many minutes, with each slice done in a moment: a full table and
    /// all others together may take `most` seconds. (Of the processor: how busy the Mac is makes no difference to what a look may be.)
    static func bake(_ look: String, tables: Int, size: Int, most: Double = 120) throws -> [SIMD4<Float16>] {
        let slice = size * size
        var out = [SIMD4<Float16>](repeating: SIMD4(0, 0, 0, 1), count: tables * size * slice)
        let total = tables * size
        let next = Counter(most * pow(Double(size) / Double(LookPlan.full), 3))
        out.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let to = buffer
            DispatchQueue.concurrentPerform(iterations: min(total, max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))) { _ in
                do {
                    try run { s in
                        try s.call("open", look)
                        while let n = next.take(below: total) {
                            let table = n / size, z = n % size, from = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                            try s.floats(try s.call("bake", table, size, z, z + 1)) { v in
                                for i in 0..<min(slice, v.count / 3) { to[n * slice + i] = SIMD4(Float16(v[3 * i]), Float16(v[3 * i + 1]), Float16(v[3 * i + 2]), 1) }
                            }
                            next.took(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - from) / 1e9)
                        }
                    }
                } catch { next.fail(error) }
            }
        }
        if let e = next.error { throw e }
        return out
    }

    /// Hands out numbers to several threads, until they have used up their time.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0, left: Double
        private(set) var error: Error?
        init(_ seconds: Double) { left = seconds }
        func took(_ seconds: Double) { lock.lock(); left -= seconds; if left < 0, error == nil { error = tooLong }; lock.unlock() }
        func take(below end: Int) -> Int? { lock.lock(); defer { lock.unlock() }; guard n < end, error == nil else { return nil }; n += 1; return n - 1 }
        func fail(_ e: Error) { lock.lock(); error = e; lock.unlock() }
    }
}
