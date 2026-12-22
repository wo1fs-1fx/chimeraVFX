import Foundation
import QuartzCore

/// How long drawing takes, by name: the test driver writes it into its state files ("draws"). Costs nothing in a release.
@MainActor
enum Meter {
    #if DEBUG
    private static var seen: [String: (count: Int, sum: Double, worst: Double)] = [:]
    static func measure<T>(_ name: String, _ work: () -> T) -> T {
        let from = CACurrentMediaTime(), r = work(), d = (CACurrentMediaTime() - from) * 1000, s = seen[name] ?? (0, 0, 0)
        seen[name] = (s.count + 1, s.sum + d, max(s.worst, d))
        return r
    }
    /// Times drawn, average and worst in milliseconds since the last call.
    static func take() -> [String: (count: Int, average: Double, worst: Double)] { defer { seen = [:] }; return seen.mapValues { ($0.count, $0.sum / Double(max(1, $0.count)), $0.worst) } }
    #else
    @inline(__always) static func measure<T>(_ name: String, _ work: () -> T) -> T { work() }
    #endif
}
