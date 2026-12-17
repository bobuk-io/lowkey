import Darwin
import Foundation

/// Heavy work of the tests, away from the main thread.
///
/// The tests of the app share one process with these tests: their pages load on the main thread and wait a
/// bounded time. A test of many seconds on the main actor stops every page, and under the load of a release
/// build (the tests run beside it) that was tens of seconds.
enum OwnThread {
    /// The stack of the main thread of macOS: a value that the main thread releases without recursion is also
    /// released here without recursion.
    static let mainStackSize = 8 << 20

    /// Runs `body` on a new thread with the stack of the main thread, and waits without holding the main actor.
    static func run<T: Sendable>(stackSize: Int = mainStackSize, _ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            let thread = Thread { continuation.resume(returning: body()) }
            thread.stackSize = stackSize
            thread.start()
        }
    }

    /// The CPU time of the calling thread. Other threads and processes do not change it, so a bound on it holds
    /// under a parallel test run and beside a release build.
    static func cpuTime() -> Duration {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return .seconds(time.tv_sec) + .nanoseconds(time.tv_nsec)
    }
}
