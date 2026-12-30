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

    func testTheOldConnectionStillThereIsWaitedOut() {
        var r = Reconnect()
        _ = r.ended(lost: true, wasConnected: true, refusal: nil)
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: "521"), .retry(seconds: 8, attempt: 1, waitingForOld: true))
        // Even when the first connection was never up, a refusal for the clone is waited out
        var fresh = Reconnect()
        XCTAssertEqual(fresh.ended(lost: false, wasConnected: false, refusal: "521"), .retry(seconds: 8, attempt: 1, waitingForOld: true))
    }

    func testTheOldConnectionWaitEndsAfterTwelveTries() {
        var r = Reconnect()
        for _ in 1...12 { _ = r.ended(lost: true, wasConnected: true, refusal: "521") }
        XCTAssertEqual(r.ended(lost: false, wasConnected: true, refusal: "521"), .giveUp)
    }

    func testConnectingStartsTheCountOver() {
        var r = Reconnect()
        _ = r.ended(lost: true, wasConnected: true, refusal: nil)
        _ = r.ended(lost: true, wasConnected: true, refusal: nil)
        r.connected()
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: nil), .retry(seconds: 2, attempt: 1, waitingForOld: false))
    }

    /// The server's own arithmetic, as measured: 46 to 54 seconds' worth of connections are free, each costs 12.5 of them,
    /// and one second is forgiven a second. Whatever happens, our tries never use it up.
    func testOurPaceNeverLocksUsOut() {
        for start in 0...3 {
            var r = Reconnect(), used = 12.5
            for i in 0..<14 {
                // [start] tries that lead nowhere, then the server says that it still has the old connection
                let d = r.ended(lost: true, wasConnected: true, refusal: i < start ? nil : "521")
                guard case .retry(let seconds, _, _) = d else { break }
                used = max(0, used - Double(seconds)) + 12.5
                XCTAssertLessThan(used, 46, "start \(start), try \(i)")
            }
        }
    }

    func testAPauseTheServerWantsIsKept() {
        var r = Reconnect()
        _ = r.ended(lost: true, wasConnected: true, refusal: nil)
        for _ in 1...8 { XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: "3329", flooded: true), .retry(seconds: 30, attempt: 1, waitingForOld: false)) }
        XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: "3329", flooded: true), .giveUp)
        // Someone who only wants to connect is told
        var fresh = Reconnect()
        XCTAssertEqual(fresh.ended(lost: false, wasConnected: false, refusal: "3329", flooded: true), .giveUp)
    }

    func testARealBanOrAWrongPasswordIsTheEnd() {
        for id in ["3329", "781", "519"] {
            var r = Reconnect()
            _ = r.ended(lost: true, wasConnected: true, refusal: nil)
            XCTAssertEqual(r.ended(lost: true, wasConnected: true, refusal: id), .giveUp, id)
        }
    }
}
