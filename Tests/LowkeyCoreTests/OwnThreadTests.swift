import Foundation
import Testing

/// The heavy tests of `ScriptOutputTests` run on their own thread: the main actor stays free for the page tests.
@Suite struct OwnThreadTests {
    @Test func runsOffTheMainThreadWithTheStackOfTheMainThread() async {
        let facts = await OwnThread.run { (Thread.isMainThread, Thread.current.stackSize) }
        #expect(!facts.0)
        #expect(facts.1 >= OwnThread.mainStackSize)
    }

    /// While the body works, the main actor answers: a page on the main thread would load.
    @MainActor @Test func theMainActorAnswersWhileTheBodyWorks() async {
        let work = Task { await OwnThread.run { Thread.sleep(forTimeInterval: 1); return ContinuousClock.now } }
        try? await Task.sleep(for: .milliseconds(100))
        let answered = ContinuousClock.now  // On the main actor, while the body still sleeps on its thread.
        let ended = await work.value
        #expect(answered < ended)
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
