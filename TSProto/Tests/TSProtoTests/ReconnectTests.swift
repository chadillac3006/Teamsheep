import XCTest
@testable import TSProto

final class ReconnectTests: XCTestCase {
    func testALostConnectionIsRetriedWithGrowingWaits() {
        var r = Reconnect()
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: nil), .retry(seconds: 2, attempt: 1, waitingForOld: false))
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: nil), .retry(seconds: 4, attempt: 2, waitingForOld: false))
        for _ in 3...14 { _ = r.ended(lost: true, wasConnected: true, refusal: nil) }
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: nil), .retry(seconds: 30, attempt: 15, waitingForOld: false))
    }

    func testItGivesUpAfterTwentyTries() {
        var r = Reconnect()
        for _ in 1...20 { _ = r.ended(lost: true, wasConnected: true, refusal: nil) }
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: nil), .giveUp)
    }

    func testKicksBansAndOurOwnLeavingAreNotRetried() {
        var r = Reconnect()
        XCTAssertEqual(r.ended(lost: false, wasConnected: true, refusal: nil), .giveUp)
    }

    func testAFirstConnectionThatFailsIsNotRetried() {
        var r = Reconnect()
        XCTAssertEqual(r.ended(lost: true, wasConnected: false, refusal: nil), .giveUp)
    }

    func testAFirstTryTheNetworkCutShortGoesAgainTwice() {
        for end in [TsClient.End.networkGone, .networkError, .noSuchHost, .serverSilent, .lost, .handshake] {
            var r = Reconnect()
            XCTAssertTrue(r.firstTryAgain(end))
            XCTAssertTrue(r.firstTryAgain(end))
            XCTAssertFalse(r.firstTryAgain(end), "\(end): then the person is told")
        }
        for end in [TsClient.End.noAnswer, .cantConnect, .refused, .banned, .kicked, .shutDown] {
            var r = Reconnect()
            XCTAssertFalse(r.firstTryAgain(end), "\(end) is told right away")
        }
        var r = Reconnect()
        XCTAssertFalse(r.firstTryAgain(nil))
    }

    func testTheOldConnectionStillThereWaitsThreeSeconds() {
        var r = Reconnect()
        _ = r.ended(lost: true, wasConnected: true, refusal: nil)
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: "521"), .retry(seconds: 3, attempt: 1, waitingForOld: true))
        // Even when the first connection was never up, a refusal for the clone is waited out
        var fresh = Reconnect()
        XCTAssertEqual(fresh.ended(lost: false, wasConnected: false, refusal: "521"), .retry(seconds: 3, attempt: 1, waitingForOld: true))
    }

    func testTheOldConnectionWaitEndsAfterFortyTries() {
        var r = Reconnect()
        for _ in 1...40 { _ = r.ended(lost: true, wasConnected: true, refusal: "521") }
        XCTAssertEqual(r.ended(lost: false, wasConnected: true, refusal: "521"), .giveUp)
    }

    func testConnectingStartsTheCountOver() {
        var r = Reconnect()
        _ = r.ended(lost: true, wasConnected: true, refusal: nil)
        _ = r.ended(lost: true, wasConnected: true, refusal: nil)
        r.connected()
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: nil), .retry(seconds: 2, attempt: 1, waitingForOld: false))
    }
}
