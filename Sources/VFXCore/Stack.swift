import Foundation

/// The threads of a queue have half a megabyte for everything that calls everything else. What can go deep, compositions within
/// compositions and clips that follow clips, goes on with more.
public enum Stack {
    /// What is left on this thread, in bytes.
    private static var left: Int {
        var here = 0
        let me = pthread_self(), top = UInt(bitPattern: pthread_get_stackaddr_np(me)), now = withUnsafePointer(to: &here) { UInt(bitPattern: $0) }
        return pthread_get_stacksize_np(me) - Int(top - now)
    }

    /// Does it here, or on a thread with more room while this one waits.
    public static func roomy<R, E: Error>(_ work: @escaping () throws(E) -> R) throws(E) -> R {
        if left > 300 << 10 { return try work() }
        nonisolated(unsafe) var result: Result<R, E>?
        nonisolated(unsafe) let work = work
        let done = DispatchSemaphore(value: 0), t = Thread {
            do throws(E) { result = .success(try work()) } catch { result = .failure(error) }
            done.signal()
        }
        t.stackSize = 16 << 20
        t.qualityOfService = Thread.current.qualityOfService
        t.start()
        done.wait()
        return try result!.get()
    }
}
