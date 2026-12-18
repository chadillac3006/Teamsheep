import XCTest
@testable import TSProto

/// Raising an identity's security level: on several threads, with progress, and stopped halfway.
final class SecurityLevelTests: XCTestCase {
    func testRaisesOnSeveralThreads() throws {
        let id = try Identity.generate(securityLevel: 0)
        let lock = NSLock()
        var seen = [Int]()
        let raised = id.improvedTo(14, threads: 4, progress: { level in
            lock.lock(); seen.append(level); lock.unlock()
        })
        XCTAssertGreaterThanOrEqual(raised.securityLevel, 14)
        // The same identity (the same keys): only the offset changed
        XCTAssertEqual(raised.publicKeyString, id.publicKeyString)
        XCTAssertEqual(Identity.securityLevel(publicKeyString: raised.publicKeyString, offset: raised.keyOffset), raised.securityLevel)
        // Each level heard is higher than the one before, ending at the result
        lock.lock(); defer { lock.unlock() }
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertEqual(seen.last, raised.securityLevel)
    }

    func testStoppingKeepsTheBestSoFar() throws {
        let id = try Identity.generate(securityLevel: 8)
        let end = DispatchTime.now().uptimeNanoseconds + 300_000_000
        let started = DispatchTime.now().uptimeNanoseconds
        let raised = id.improvedTo(60, cancelled: { DispatchTime.now().uptimeNanoseconds > end }, threads: 2)
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9, 5, "stopped in time")
        XCTAssertGreaterThanOrEqual(raised.securityLevel, id.securityLevel)
        XCTAssertEqual(raised.publicKeyString, id.publicKeyString)
        // What it found is still a valid offset for these keys
        XCTAssertEqual(Identity.securityLevel(publicKeyString: raised.publicKeyString, offset: raised.keyOffset), raised.securityLevel)
    }

    func testAlreadyHighEnough() throws {
        let id = try Identity.generate(securityLevel: 10)
        XCTAssertEqual(id.improvedTo(5, threads: 2).keyOffset, id.keyOffset)
    }

    func testEstimates() throws {
        let rate = try Identity.triesPerSecond(millis: 200, threads: 2)
        XCTAssertGreaterThan(rate, 1000, "rate \(rate)")
        XCTAssertEqual(2.0 * Identity.secondsFor(20, triesPerSecond: rate), Identity.secondsFor(21, triesPerSecond: rate), accuracy: 1e-9)
    }
}
