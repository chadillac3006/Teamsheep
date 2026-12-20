import XCTest
@testable import TSProto

final class CommandPacerTests: XCTestCase {
    func testAFewAtOnceThenSpacedOut() {
        let p = CommandPacer(burst: 3, perSecond: 4.0)
        for i in 0..<5 { p.add("clientupdate n=\(i)") }
        let first = p.take(0)
        XCTAssertEqual(first.count, 3)
        XCTAssertEqual(first[0], "clientupdate n=0 return_code=pq-0")
        XCTAssertEqual(p.waitMs(0), 250)
        XCTAssertEqual(p.take(100), [])
        XCTAssertEqual(p.take(250), ["clientupdate n=3 return_code=pq-3"])
        XCTAssertEqual(p.take(500).count, 1)
        XCTAssertNil(p.waitMs(500))
    }

    func testOwnReturnCodesKept() {
        let p = CommandPacer()
        p.add("requeststreaminfo clid=4 return_code=stream-info-1")
        XCTAssertEqual(p.take(0), ["requeststreaminfo clid=4 return_code=stream-info-1"])
        XCTAssertEqual(CommandPacer.returnCode("a b=1 return_code=stream-info-1"), "stream-info-1")
        XCTAssertNil(CommandPacer.returnCode("a b=1 xreturn_code=nope"))
    }

    func testFloodRefusalPausesAndSendsAgain() throws {
        let p = CommandPacer(burst: 10, perSecond: 4.0)
        p.add("ftinitdownload a=1")
        p.add("ftinitdownload a=2")
        p.add("ftinitdownload a=3")
        _ = p.take(0)
        // The first is answered, the second refused, the third is still out
        XCTAssertFalse(p.onError(try Commands.parse("error id=0 msg=ok return_code=pq-0"), 10))
        let refused = try Commands.parse("error id=524 msg=client\\sis\\sflooding extra_msg=please\\swait\\s1500\\sms return_code=pq-1")
        XCTAssertTrue(p.onError(refused, 20))
        p.add("clientupdate b=1")
        // Nothing goes during the wait; then the refused one first
        XCTAssertEqual(p.waitMs(20), 1800)
        XCTAssertEqual(p.take(1000), [])
        XCTAssertEqual(p.take(1820), ["ftinitdownload a=2 return_code=pq-1", "clientupdate b=1 return_code=pq-3"])
        // An answer it never sent, or another error, is someone else's
        XCTAssertFalse(p.onError(try Commands.parse("error id=524 return_code=other"), 2000))
        XCTAssertFalse(p.onError(try Commands.parse("error id=2568 msg=insufficient\\sclient\\spermissions return_code=pq-2"), 2000))
    }

    func testWaitFromTheMessage() {
        XCTAssertEqual(CommandPacer.waitAsked("please wait 1500 ms"), 1500)
        XCTAssertEqual(CommandPacer.waitAsked("please wait 2 seconds"), 2000)
        XCTAssertEqual(CommandPacer.waitAsked(""), 5000)
    }
}
