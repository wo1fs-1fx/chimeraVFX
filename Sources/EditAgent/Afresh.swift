import EditCore
import EditRender
import Foundation

/// What a server takes along when it starts anew.
protocol Luggage: Codable { var notes: CommandEngine.Notes? { get set } }

/// A server lives as long as its client, and waits most of the time. Once it has drawn something it keeps up to some hundred megabytes for that, which no
/// call gives back: the system's models for looking at pictures, compiled shaders, and what the allocator holds on to. So when nothing was asked for two
/// minutes it starts anew in its own place. It stays the same process for its client, knows what it knew, and takes a few megabytes.
public enum Afresh {
    private static let word = "CHIMERAEDIT_GO_ON"
    /// With this macOS gives a program less memory in advance. (See `Tool.run`, which has it read.)
    public static let thrift = "MallocSpaceEfficient"
    /// Seconds without a call until then. (CHIMERAEDIT_REST, in milliseconds, is for tests.)
    public static let pause = (Env["REST"].flatMap(Double.init) ?? 120_000) / 1000
    /// The program's file as it was when this one began.
    private static let program = ProjectStore.Stamp(URL(fileURLWithPath: Places.started))

    /// Whether that gives something back, and the same program would begin. (When the app was replaced, this one goes on as it is: the new one may be another
    /// version, or one that macOS still asks about.)
    static var isDue: Bool { footprint > 12 << 20 && program != nil && program == ProjectStore.Stamp(URL(fileURLWithPath: Places.started)) }

    /// Starts the program once more in its own place. Comes back only when that can't be done.
    /// - Parameter out: where answers go, when that isn't standard output just now.
    static func begin(_ bag: some Luggage, out: Int32? = nil) {
        // (Whoever ends it in this very moment is to be heard. What is ignored now would still be when the new one begins.)
        let ends = [SIGINT, SIGTERM, SIGHUP]
        ends.forEach { signal($0, SIG_DFL) }
        defer { ends.forEach { signal($0, SIG_IGN) } }
        var bag = bag, d = try? JSONEncoder().encode(bag)
        // (There is room for a megabyte. What was found out about files can be found out again.)
        if d?.count ?? .max > 800_000 { bag.notes?.found = nil; d = try? JSONEncoder().encode(bag) }
        guard let d else { return }
        setenv(word, String(decoding: d, as: UTF8.self), 1)
        setenv(thrift, "1", 1)
        // Of what is open only the three go along.
        for f in 3..<min(10_240, max(4, getdtablesize())) { _ = fcntl(f, F_SETFD, FD_CLOEXEC) }
        if let out { dup2(out, STDOUT_FILENO) }
        var words = CommandLine.arguments.map { strdup($0) } + [nil]
        execv(Places.started, &words)
        // (Whoever fenced it in may not allow that. Then it goes on like this.)
        if out != nil { dup2(STDERR_FILENO, STDOUT_FILENO) }
        words.forEach { free($0) }
        unsetenv(word); unsetenv(thrift)
    }

    /// What the one before took along, if this one goes on in its place. To be asked once, when a server begins.
    static func bag<T: Luggage>(_ type: T.Type) -> T? {
        _ = program
        guard let s = getenv(word).map({ String(cString: $0) }) else { return nil }
        unsetenv(word)
        return try? JSONDecoder().decode(type, from: Data(s.utf8))
    }

    /// The memory macOS counts for this process, in bytes.
    private static var footprint: Int {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return r == KERN_SUCCESS ? Int(i.phys_footprint) : 0
    }
}
