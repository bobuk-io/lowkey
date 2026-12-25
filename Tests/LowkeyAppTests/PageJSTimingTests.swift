import Testing
@testable import Lowkey

/// The page of `answersWrongSiteOrigin()` registers 2 frames (frame 0 is not in the registry); a wait for more
/// frames runs to the default deadline of 30 s. In the serialized suite of `PageJSTests`.
extension PageJSTests {
    @Test func answersWrongSiteOriginWithoutWaitingForTheDeadline() async throws {
        let start = ContinuousClock.now
        try await answersWrongSiteOrigin()
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .seconds(20), "answersWrongSiteOrigin() took \(elapsed)")
    }
}
