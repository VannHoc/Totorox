import XCTest
@testable import Totorox

final class FileProgressThrottleTests: XCTestCase {
    func testFirstAndLastAreImmediateEvenForShortOperations() {
        let throttle = FileProgressThrottle()
        XCTAssertTrue(throttle.shouldPublish(completed: 0, total: 3, now: 0))
        XCTAssertFalse(throttle.shouldPublish(completed: 1, total: 3, now: 1))
        XCTAssertTrue(throttle.shouldPublish(completed: 3, total: 3, now: 2))
        XCTAssertFalse(throttle.shouldPublish(completed: 3, total: 3, now: 3))
    }

    func testIntervalUsesLastPublishedValueAndRejectsOutOfOrderCallbacks() {
        let throttle = FileProgressThrottle()
        XCTAssertTrue(throttle.shouldPublish(completed: 1, total: 5, now: 0))
        XCTAssertFalse(throttle.shouldPublish(completed: 2, total: 5, now: 99_999_999))
        XCTAssertTrue(throttle.shouldPublish(completed: 3, total: 5, now: 100_000_000))
        XCTAssertFalse(throttle.shouldPublish(completed: 2, total: 5, now: 300_000_000))
        XCTAssertTrue(throttle.shouldPublish(completed: 4, total: 5, now: 300_000_001))
    }

    func testUnknownTotalStillThrottles() {
        let throttle = FileProgressThrottle()
        XCTAssertTrue(throttle.shouldPublish(completed: 1, total: 0, now: 0))
        XCTAssertFalse(throttle.shouldPublish(completed: 2, total: 0, now: 1))
        XCTAssertTrue(throttle.shouldPublish(completed: 3, total: 0, now: 100_000_000))
    }

    func testTenThousandFilesInOneSecond() {
        let throttle = FileProgressThrottle()
        let published = (1...10_000).filter { completed in
            throttle.shouldPublish(completed: completed, total: 10_000, now: UInt64(completed) * 100_000)
        }
        XCTAssertEqual(published.count, 11)
        XCTAssertEqual(published.first, 1)
        XCTAssertEqual(published.last, 10_000)
    }
}
