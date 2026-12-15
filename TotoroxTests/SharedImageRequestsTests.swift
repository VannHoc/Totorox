import Foundation
import XCTest
@testable import Totorox

final class SharedImageRequestsTests: XCTestCase, @unchecked Sendable {
    private actor Fetch {
        private(set) var starts = 0
        private(set) var cancellations = 0
        private var ready = false

        func finish() { ready = true }

        func run() async -> Int? {
            starts += 1
            for _ in 0..<2_000 {
                if Task.isCancelled {
                    cancellations += 1
                    return nil
                }
                if ready { return 42 }
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
            return nil
        }
    }

    private func waitForCallers(_ count: Int, on requests: SharedImageRequests<Int>, url: URL) async {
        for _ in 0..<1_000 {
            if await requests.callerCount(for: url) == count { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Timed out waiting for shared image callers")
    }

    func testCancellingOneCellKeepsSharedFetchForOtherCell() async {
        let requests = SharedImageRequests<Int>()
        let url = URL(fileURLWithPath: "/image")
        let fetch = Fetch()
        let first = Task { await requests.load(url) { await fetch.run() } }
        await waitForCallers(1, on: requests, url: url)
        let second = Task { await requests.load(url) { await fetch.run() } }
        await waitForCallers(2, on: requests, url: url)
        first.cancel()
        await waitForCallers(1, on: requests, url: url)
        await fetch.finish()
        let firstValue = await first.value
        let secondValue = await second.value
        let starts = await fetch.starts
        let cancellations = await fetch.cancellations
        XCTAssertNil(firstValue)
        XCTAssertEqual(secondValue, 42)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(cancellations, 0)
        await waitForCallers(0, on: requests, url: url)
    }

    func testLastCellCancelsFetchAndAllowsImmediateRetry() async {
        let requests = SharedImageRequests<Int>()
        let url = URL(fileURLWithPath: "/image")
        let fetch = Fetch()
        let first = Task { await requests.load(url) { await fetch.run() } }
        await waitForCallers(1, on: requests, url: url)
        first.cancel()
        await waitForCallers(0, on: requests, url: url)
        let retry = await requests.load(url) { 17 }
        let firstValue = await first.value
        let cancellations = await fetch.cancellations
        XCTAssertEqual(retry, 17)
        XCTAssertNil(firstValue)
        XCTAssertEqual(cancellations, 1)
    }

    func testDifferentURLsDoNotShareResultsAndFailuresCanRetry() async {
        let requests = SharedImageRequests<Int>()
        let url = URL(fileURLWithPath: "/first")
        let other = URL(fileURLWithPath: "/second")
        let fetch = Fetch()
        let first = Task { await requests.load(url) { await fetch.run() } }
        await waitForCallers(1, on: requests, url: url)
        let failure = await requests.load(other) { nil }
        let retry = await requests.load(other) { 11 }
        await fetch.finish()
        let firstValue = await first.value
        XCTAssertNil(failure)
        XCTAssertEqual(retry, 11)
        XCTAssertEqual(firstValue, 42)
    }
}
