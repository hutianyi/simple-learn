import XCTest
import Foundation
@testable import StudyShell

final class AudioOwnershipTests: XCTestCase {
    func testOldOwnerAndOldRevisionCannotTakeOverAfterSwitch() {
        var ownership = AudioOwnership()
        ownership.select("ji")
        let old = ownership.revision
        XCTAssertTrue(ownership.permits("ji", revision: old))
        ownership.select("ting")
        XCTAssertFalse(ownership.permits("ji", revision: old))
        ownership.select("ji")
        XCTAssertFalse(ownership.permits("ji", revision: old))
        XCTAssertTrue(ownership.permits("ji", revision: ownership.revision))
        ownership.select(nil)
        XCTAssertFalse(ownership.permits("ji", revision: ownership.revision))
    }

    func testLateSpeechReleaseCannotInterruptCelebrationInSameModule() {
        var ownership = AudioOwnership()
        let speech = UUID()
        let celebration = UUID()
        ownership.select("ji")
        XCTAssertTrue(ownership.claimPlayback(owner: "ji", client: speech))
        XCTAssertTrue(ownership.claimPlayback(owner: "ji", client: celebration))
        XCTAssertFalse(ownership.releasePlayback(owner: "ji", client: speech))
        XCTAssertTrue(ownership.releasePlayback(owner: "ji", client: celebration))
    }

    func testPlaybackReleaseBeforeCelebrationAndLegacyClients() {
        var ownership = AudioOwnership()
        let speech = UUID()
        let celebration = UUID()
        ownership.select("ji")
        XCTAssertTrue(ownership.claimPlayback(owner: "ji", client: speech))
        XCTAssertTrue(ownership.releasePlayback(owner: "ji", client: speech))
        XCTAssertTrue(ownership.claimPlayback(owner: "ji", client: celebration))
        XCTAssertFalse(ownership.releasePlayback(owner: "ji", client: speech))
        ownership.select("ting")
        XCTAssertFalse(ownership.releasePlayback(owner: "ji", client: celebration))
        XCTAssertTrue(ownership.claimPlayback(owner: "ting", client: nil))
        XCTAssertTrue(ownership.releasePlayback(owner: "ting", client: nil))
    }
}
