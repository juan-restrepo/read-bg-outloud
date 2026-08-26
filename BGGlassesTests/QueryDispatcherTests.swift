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

    /// Regression test for C1. `SFSpeechRecognizer` reports partial results as one
    /// cumulative, ever-growing transcript, so the words that triggered a dispatch stay in
    /// every later partial result (including the app's own spoken reply, picked back up by
    /// the mic). Matching with `.contains()` on that string must not re-fire the same query
    /// over and over.
    func testGrowingTranscriptDispatchesOnlyOnce() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian", now: t0)
        dispatcher.processTranscript("hey julian blood sugar", now: t0.addingTimeInterval(1))
        dispatcher.processTranscript("hey julian blood sugar thanks", now: t0.addingTimeInterval(2))
        dispatcher.processTranscript("hey julian blood sugar thanks what time is it", now: t0.addingTimeInterval(3))

        XCTAssertEqual(recognized, [.glucose])
    }

    /// The flip side of the test above: once the recognition task is restarted the
    /// transcript really is fresh, and a brand new utterance must still dispatch.
    func testFreshTranscriptAfterDispatchStillDispatches() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian blood sugar", now: t0)
        dispatcher.processTranscript("hey julian blood sugar thanks", now: t0.addingTimeInterval(1))
        // Recognition task restarted — transcript starts over from empty.
        dispatcher.processTranscript("hey julian insulin", now: t0.addingTimeInterval(30))

        XCTAssertEqual(recognized, [.glucose, .insulin])
    }

    func testMatchingIsCaseInsensitive() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("HEY JULIAN BLOOD SUGAR", now: t0)

        XCTAssertEqual(recognized, [.glucose])
    }

    func testInsulinOnBoardDoesNotMatchThePlainInsulinKeyword() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        dispatcher.processTranscript("hey julian insulin on board", now: Date(timeIntervalSince1970: 0))

        XCTAssertEqual(recognized, [.iob])
    }

    func testCarbsOnBoardDoesNotMatchThePlainCarbsKeyword() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        dispatcher.processTranscript("hey julian carbs on board", now: Date(timeIntervalSince1970: 0))

        XCTAssertEqual(recognized, [.cob])
    }

    func testSensorAgeAndPodAgeKeywordsDispatchCorrectTypes() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian sensor age", now: t0)
        dispatcher.processTranscript("hey julian", now: t0.addingTimeInterval(10))
        dispatcher.processTranscript("hey julian pod age", now: t0.addingTimeInterval(11))

        XCTAssertEqual(recognized, [.sensorAge, .podAge])
    }

    func testShortAndFullSummaryKeywordsDispatchCorrectTypes() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian short summary", now: t0)
        dispatcher.processTranscript("hey julian", now: t0.addingTimeInterval(10))
        dispatcher.processTranscript("hey julian full summary", now: t0.addingTimeInterval(11))

        XCTAssertEqual(recognized, [.shortSummary, .fullSummary])
    }
}
