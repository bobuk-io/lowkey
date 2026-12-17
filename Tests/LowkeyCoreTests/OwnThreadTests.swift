import Foundation
import Testing

/// The heavy tests of `ScriptOutputTests` run on their own thread: the main actor stays free for the page tests.
@Suite struct OwnThreadTests {
    @Test func runsOffTheMainThreadWithTheStackOfTheMainThread() async {
        let facts = await OwnThread.run { (Thread.isMainThread, Thread.current.stackSize) }
        #expect(!facts.0)
        #expect(facts.1 >= OwnThread.mainStackSize)
    }

    /// While the body works, the main actor answers: a page on the main thread would load. The body waits for a
    /// signal that only the main actor sends, after the body has started; a blocked main actor never sends it.
    @MainActor @Test func theMainActorAnswersWhileTheBodyWorks() async {
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let fromMain = DispatchSemaphore(value: 0)
        let work = Task { @MainActor in
            await OwnThread.run { () -> Bool in
                startedContinuation.yield()
                return fromMain.wait(timeout: .now() + 30) == .success
            }
        }
        for await _ in started { break }
        fromMain.signal()  // On the main actor, while the body still waits on its thread.
        #expect(await work.value)
    }

    /// The CPU time of a thread does not count the time it waits.
    @Test func cpuTimeDoesNotCountWaiting() async {
        let spent = await OwnThread.run {
            let start = OwnThread.cpuTime()
            Thread.sleep(forTimeInterval: 0.3)
            return OwnThread.cpuTime() - start
        }
        #expect(spent < .milliseconds(100))
    }
}
