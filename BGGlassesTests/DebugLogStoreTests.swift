import XCTest
@testable import BGGlasses

final class DebugLogStoreTests: XCTestCase {
    func testRecordedEntriesAreMostRecentFirst() {
        let store = DebugLogStore()
        let first = DebugLogEntry(date: Date(timeIntervalSince1970: 0), heardText: "hey julian", outcome: nil)
        let second = DebugLogEntry(date: Date(timeIntervalSince1970: 1), heardText: "hey julian carbs", outcome: .carbs)

        store.record(first)
        store.record(second)

        XCTAssertEqual(store.entries, [second, first])
    }

    func testEntriesAreCappedAtMaxEntriesDroppingTheOldest() {
        let store = DebugLogStore()
        for index in 0..<(DebugLogStore.maxEntries + 5) {
            store.record(DebugLogEntry(date: Date(timeIntervalSince1970: TimeInterval(index)), heardText: "entry \(index)", outcome: nil))
        }

        XCTAssertEqual(store.entries.count, DebugLogStore.maxEntries)
        // Most recent (highest index) first; oldest 5 entries (0-4) dropped.
        XCTAssertEqual(store.entries.first?.heardText, "entry \(DebugLogStore.maxEntries + 4)")
        XCTAssertEqual(store.entries.last?.heardText, "entry 5")
    }
}
