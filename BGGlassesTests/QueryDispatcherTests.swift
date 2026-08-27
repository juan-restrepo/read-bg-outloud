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

    /// "insulin on board"/"carbs on board" are deliberately NOT triggers anymore (see
    /// `QueryDispatcher.keywords`'s doc comment) — saying the full phrase now dispatches the
    /// plain `.insulin`/`.carbs` query, exactly like saying "insulin"/"carbs" alone, since the
    /// spelled-out "I O B"/"C O B" phrasing is the supported way to ask for those now.
    func testSayingInsulinOnBoardPhraseDispatchesPlainInsulin() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        dispatcher.processTranscript("hey julian insulin on board", now: Date(timeIntervalSince1970: 0))

        XCTAssertEqual(recognized, [.insulin])
    }

    func testSayingCarbsOnBoardPhraseDispatchesPlainCarbs() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        dispatcher.processTranscript("hey julian carbs on board", now: Date(timeIntervalSince1970: 0))

        XCTAssertEqual(recognized, [.carbs])
    }

    func testSpelledIOBVariantsAllDispatchIOB() {
        let phrases = ["hey julian i o b", "hey julian i o be", "hey julian i o bee", "hey julian iob"]
        for phrase in phrases {
            let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
            var recognized: [QueryType] = []
            dispatcher.onQueryRecognized = { recognized.append($0) }

            dispatcher.processTranscript(phrase, now: Date(timeIntervalSince1970: 0))

            XCTAssertEqual(recognized, [.iob], "Expected .iob for phrase: \(phrase)")
        }
    }

    func testSpelledCOBVariantsAllDispatchCOB() {
        let phrases = ["hey julian c o b", "hey julian c o be", "hey julian c o bee", "hey julian cob"]
        for phrase in phrases {
            let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
            var recognized: [QueryType] = []
            dispatcher.onQueryRecognized = { recognized.append($0) }

            dispatcher.processTranscript(phrase, now: Date(timeIntervalSince1970: 0))

            XCTAssertEqual(recognized, [.cob], "Expected .cob for phrase: \(phrase)")
        }
    }

    /// Regression test: a natural conversational sentence gets a comma inserted after a
    /// direct-address name by Apple's on-device dictation ("Hey, Julian, ..."), which must
    /// not prevent the wake phrase — or a keyword further into the sentence — from matching.
    func testPunctuationAroundWakePhraseAndKeywordStillDispatches() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        dispatcher.processTranscript("Hey, Julian, what is your blood sugar right now?", now: Date(timeIntervalSince1970: 0))

        XCTAssertEqual(recognized, [.glucose])
    }

    /// A spelled-out acronym rendered with periods between letters ("I. O. B.") must normalize
    /// the same way as the space-separated form.
    func testSpelledIOBWithPeriodsStillDispatchesIOB() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        dispatcher.processTranscript("hey julian i. o. b.", now: Date(timeIntervalSince1970: 0))

        XCTAssertEqual(recognized, [.iob])
    }

    func testDebugEventFiresOnMatchAndOnNoMatchWhileArmed() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var events: [(heard: String, outcome: QueryType?)] = []
        dispatcher.onDebugEvent = { events.append(($0, $1)) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian", now: t0)
        dispatcher.processTranscript("hey julian carb", now: t0.addingTimeInterval(1))
        dispatcher.processTranscript("hey julian carbs", now: t0.addingTimeInterval(2))

        XCTAssertEqual(events.count, 3)
        XCTAssertNil(events[0].outcome)
        XCTAssertEqual(events[0].heard, "hey julian")
        XCTAssertNil(events[1].outcome)
        XCTAssertEqual(events[1].heard, "hey julian carb")
        XCTAssertEqual(events[2].outcome, .carbs)
        XCTAssertEqual(events[2].heard, "hey julian carbs")
    }

    func testDebugEventDoesNotFireBeforeWakePhraseIsHeard() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var eventCount = 0
        dispatcher.onDebugEvent = { _, _ in eventCount += 1 }

        dispatcher.processTranscript("what is the blood sugar", now: Date(timeIntervalSince1970: 0))

        XCTAssertEqual(eventCount, 0)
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
