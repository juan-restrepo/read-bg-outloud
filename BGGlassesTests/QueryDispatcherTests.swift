import XCTest
@testable import BGGlasses

final class QueryDispatcherTests: XCTestCase {
    func testWakePhraseThenKeywordDispatchesGlucose() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian", now: t0)
        dispatcher.processTranscript("hey julian what is the blood sugar", now: t0.addingTimeInterval(1))

        XCTAssertEqual(recognized, [.glucose])
    }

    func testKeywordWithoutWakePhraseDoesNothing() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        dispatcher.processTranscript("what is the blood sugar", now: Date(timeIntervalSince1970: 0))

        XCTAssertTrue(recognized.isEmpty)
    }

    func testArmedWindowExpiresWithoutKeyword() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian", armedWindow: 5)
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian", now: t0)
        // A new utterance arrives after the 5s window has expired, without re-stating the wake phrase.
        dispatcher.processTranscript("blood sugar", now: t0.addingTimeInterval(6))

        XCTAssertTrue(recognized.isEmpty)
    }

    func testCarbsAndInsulinKeywordsDispatchCorrectTypes() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian carbs", now: t0)
        dispatcher.processTranscript("hey julian", now: t0.addingTimeInterval(10))
        dispatcher.processTranscript("hey julian insulin", now: t0.addingTimeInterval(11))

        XCTAssertEqual(recognized, [.carbs, .insulin])
    }

    func testMatchingIsCaseInsensitive() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("HEY JULIAN BLOOD SUGAR", now: t0)

        XCTAssertEqual(recognized, [.glucose])
    }
}
