import XCTest
@testable import Totorox

final class AppLogTests: XCTestCase {
    override func setUp() {
        super.setUp()
        AppLog.shared.clear()
    }

    override func tearDown() {
        AppLog.shared.clear()
        super.tearDown()
    }

    func testNoisyProbeMessagesAreSuppressedUnlessError() {
        XCTAssertFalse(AppLog.shouldRecord("kexploit: probing offsets"))
        XCTAssertFalse(AppLog.shouldRecord("hotd0g: BEFORE exists=1 readable=0"))
        XCTAssertFalse(AppLog.shouldRecord("hotd0g: CONTROL getVoiceShortcuts -> count=0 error=none"))
        XCTAssertFalse(AppLog.shouldRecord("worse_query: probed group container"))
        XCTAssertFalse(AppLog.shouldRecord("health: iOS 26.0: App Group=ok"))
        XCTAssertFalse(AppLog.shouldRecord("browser: inventory progress 12/40"))
        XCTAssertFalse(AppLog.shouldRecord("mcm[0]: com.example -> /var/mobile"))
        XCTAssertFalse(AppLog.shouldRecord("browser: stale csstore container skipped bundleID=com.example.widget paths=1"))

        // Errors and warnings must still pass through even on suppressed prefixes.
        XCTAssertTrue(AppLog.shouldRecord("kexploit: failed with errno=1"))
        XCTAssertTrue(AppLog.shouldRecord("hotd0g: connect ok=false err=timeout"))
        XCTAssertTrue(AppLog.shouldRecord("hotd0g: connect ok=true control=reused"))
        XCTAssertTrue(AppLog.shouldRecord("worse_query: access denied for group"))
        XCTAssertTrue(AppLog.shouldRecord("health: Sandbox access — warning"))
        XCTAssertTrue(AppLog.shouldRecord("launchservices: layout=26.5 paths=1300 mapped=1250"))
        XCTAssertTrue(AppLog.shouldRecord("browser: name probe com.garena.game.kgvn display=Lien Quan path=-"))
    }

    func testHighSignalEventsAreRecordedAndDeduplicated() {
        XCTAssertTrue(AppLog.shouldRecord("app: Totorox launching — iOS 18.3"))
        XCTAssertTrue(AppLog.shouldRecord("overwrite: selected app LienQuan"))

        AppLog.shared.append("[Totorox] overwrite: selected app LienQuan")
        AppLog.shared.append("[Totorox] overwrite: selected app LienQuan")
        AppLog.shared.append("[Totorox] overwrite: completed 12 files")
        AppLog.shared.flushToPublished()

        XCTAssertEqual(AppLog.shared.entries.count, 2)
        XCTAssertTrue(AppLog.shared.entries[0].hasSuffix("] overwrite: selected app LienQuan"))
        XCTAssertTrue(AppLog.shared.entries[1].hasSuffix("] overwrite: completed 12 files"))
    }

    func testEntriesAreCappedAtMaximumEntries() {
        for index in 0..<(AppLog.maximumEntries + 35) {
            AppLog.shared.append("overwrite: event \(index)")
        }
        AppLog.shared.flushToPublished()

        XCTAssertEqual(AppLog.shared.entries.count, AppLog.maximumEntries)
        XCTAssertTrue(AppLog.shared.entries.last?.hasSuffix("event \(AppLog.maximumEntries + 34)") == true)
    }

    func testClearInvalidatesPendingFlushAndAppendCapsBuffer() {
        for index in 0..<(AppLog.maximumEntries + 50) {
            AppLog.shared.append("overwrite: burst \(index)")
        }
        AppLog.shared.clear()
        AppLog.shared.flushToPublished()
        XCTAssertTrue(AppLog.shared.entries.isEmpty)

        AppLog.shared.append("overwrite: post-clear")
        AppLog.shared.flushToPublished()
        XCTAssertEqual(AppLog.shared.entries.count, 1)
        XCTAssertTrue(AppLog.shared.entries[0].hasSuffix("overwrite: post-clear"))
    }
}
