import XCTest
@testable import BGGlasses

final class FakeSpeechRecognizer: SpeechRecognizing {
    var onTranscript: ((String) -> Void)?
    var onListeningFailed: ((Error) -> Void)?
    var startCalled = false
    var stopCalled = false
    var startCount = 0
    var stopCount = 0
    /// When set, the Nth call to start() (1-indexed) throws this error instead of succeeding.
    var failStartOnCall: (count: Int, error: Error)?
    func start() throws {
        startCalled = true
        startCount += 1
        if let failure = failStartOnCall, failure.count == startCount {
            throw failure.error
        }
    }
    func stop() {
        stopCalled = true
        stopCount += 1
    }
    func emit(_ transcript: String) { onTranscript?(transcript) }
    func failListening(_ error: Error) { onListeningFailed?(error) }
}

final class FakeNightscoutFetching: NightscoutFetching {
    var glucoseResult: Result<GlucoseReading, NightscoutError> = .failure(.noData)
    var carbsResult: Result<[TreatmentReading], NightscoutError> = .failure(.noData)
    var insulinResult: Result<TreatmentReading, NightscoutError> = .failure(.noData)
    var deviceStatusResult: Result<DeviceStatus, NightscoutError> = .failure(.noData)
    var sensorStartDateResult: Result<Date, NightscoutError> = .failure(.noData)
    var podStartDateResult: Result<Date, NightscoutError> = .failure(.noData)

    func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void) {
        completion(glucoseResult)
    }
    func fetchRecentCarbs(completion: @escaping (Result<[TreatmentReading], NightscoutError>) -> Void) {
        completion(carbsResult)
    }
    func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        completion(insulinResult)
    }
    func fetchDeviceStatus(completion: @escaping (Result<DeviceStatus, NightscoutError>) -> Void) {
        completion(deviceStatusResult)
    }
    func fetchSensorStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
        completion(sensorStartDateResult)
    }
    func fetchPodStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
        completion(podStartDateResult)
    }
}

final class FakeSpeaker: Speaking {
    var spoken: [String] = []
    func speak(_ text: String) { spoken.append(text) }
}

final class VoiceSessionTests: XCTestCase {
    func testGlucoseQuerySpeaksFormattedReading() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: Date()))
        let speaker = FakeSpeaker()
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        let session = VoiceSession(recognizer: recognizer, dispatcher: dispatcher, nightscout: nightscout, speaker: speaker)

        try! session.start()
        recognizer.emit("hey julian blood sugar")

        XCTAssertEqual(speaker.spoken.count, 1)
        XCTAssertTrue(speaker.spoken[0].contains("118"))
    }

    func testNoDataSpeaksFallback() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        nightscout.carbsResult = .failure(.noData)
        let speaker = FakeSpeaker()
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        let session = VoiceSession(recognizer: recognizer, dispatcher: dispatcher, nightscout: nightscout, speaker: speaker)

        try! session.start()
        recognizer.emit("hey julian carbs")

        XCTAssertEqual(speaker.spoken, ["No recent reading available."])
    }

    func testNetworkErrorSpeaksFallback() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        nightscout.insulinResult = .failure(.network("timed out"))
        let speaker = FakeSpeaker()
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        let session = VoiceSession(recognizer: recognizer, dispatcher: dispatcher, nightscout: nightscout, speaker: speaker)

        try! session.start()
        recognizer.emit("hey julian insulin")

        XCTAssertEqual(speaker.spoken, ["Sorry, I couldn't reach the server."])
    }

    func testStartStartsRecognizerAndStopStopsIt() {
        let recognizer = FakeSpeechRecognizer()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: FakeNightscoutFetching(), speaker: FakeSpeaker())

        try! session.start()
        XCTAssertTrue(recognizer.startCalled)

        session.stop()
        XCTAssertTrue(recognizer.stopCalled)
    }

    // MARK: - Fix 1 (C1): recognition restarts after each dispatch

    func testDispatchRestartsRecognizerSoTranscriptResets() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: Date()))
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: FakeSpeaker())

        try! session.start()
        XCTAssertEqual(recognizer.startCount, 1)
        XCTAssertEqual(recognizer.stopCount, 0)

        recognizer.emit("hey julian blood sugar")

        // The recognition task is torn down and rebuilt so the next utterance starts from
        // an empty transcript instead of the ever-growing one that caused re-dispatch loops.
        XCTAssertEqual(recognizer.stopCount, 1)
        XCTAssertEqual(recognizer.startCount, 2)
    }

    // MARK: - Fix 2 (C2): listening failures surface

    func testListeningFailureIsForwarded() {
        let recognizer = FakeSpeechRecognizer()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: FakeNightscoutFetching(), speaker: FakeSpeaker())

        var received: Error?
        session.onListeningFailed = { received = $0 }
        recognizer.failListening(SpeechRecognitionError.onDeviceRecognitionUnavailable)

        XCTAssertEqual(received as? SpeechRecognitionError, .onDeviceRecognitionUnavailable)
    }

    func testFailedRestartAfterDispatchIsForwardedToOnListeningFailed() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: Date()))
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: FakeSpeaker())

        try! session.start()
        // The restart inside handle(_:) is the 2nd start() call; make it throw.
        recognizer.failStartOnCall = (count: 2, error: SpeechRecognitionError.recognizerUnavailable)

        var received: Error?
        session.onListeningFailed = { received = $0 }
        recognizer.emit("hey julian blood sugar")

        XCTAssertEqual(received as? SpeechRecognitionError, .recognizerUnavailable)
    }

    // MARK: - Fix 7 (I7): stale glucose readings

    func testFreshGlucoseReadingIsSpokenNormally() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-6 * 60)))
        let speaker = FakeSpeaker()
        let session = VoiceSession(
            recognizer: recognizer,
            dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"),
            nightscout: nightscout,
            speaker: speaker,
            now: { now }
        )

        try! session.start()
        recognizer.emit("hey julian blood sugar")

        XCTAssertEqual(speaker.spoken, ["Julian's blood sugar is 118, checked 6 minutes ago."])
    }

    func testStaleGlucoseReadingSpeaksNoDataFallback() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        // 12 hours old — well past the 20 minute threshold.
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-12 * 60 * 60)))
        let speaker = FakeSpeaker()
        let session = VoiceSession(
            recognizer: recognizer,
            dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"),
            nightscout: nightscout,
            speaker: speaker,
            now: { now }
        )

        try! session.start()
        recognizer.emit("hey julian blood sugar")

        XCTAssertEqual(speaker.spoken, ["No recent reading available."])
    }

    func testGlucoseReadingExactlyAtThresholdIsStillSpoken() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.glucoseResult = .success(
            GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-VoiceSession.glucoseStalenessThreshold))
        )
        let speaker = FakeSpeaker()
        let session = VoiceSession(
            recognizer: recognizer,
            dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"),
            nightscout: nightscout,
            speaker: speaker,
            now: { now }
        )

        try! session.start()
        recognizer.emit("hey julian blood sugar")

        XCTAssertEqual(speaker.spoken, ["Julian's blood sugar is 118, checked 20 minutes ago."])
    }

    // MARK: - Carbs clustering integration

    func testSingleCarbsEntrySpeaksSingleEntryPhrasing() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.carbsResult = .success([
            TreatmentReading(amount: 45, date: now.addingTimeInterval(-10 * 60))
        ])
        let speaker = FakeSpeaker()
        let session = VoiceSession(
            recognizer: recognizer,
            dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"),
            nightscout: nightscout,
            speaker: speaker,
            now: { now }
        )

        try! session.start()
        recognizer.emit("hey julian carbs")

        XCTAssertEqual(speaker.spoken, ["Julian's last carbs entry was 45 grams, 10 minutes ago."])
    }

    func testClusteredCarbsEntriesSpeakFullBreakdown() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        // Within the 20-minute clustering window, most-recent-first as Nightscout returns them.
        nightscout.carbsResult = .success([
            TreatmentReading(amount: 15, date: now.addingTimeInterval(-5 * 60)),
            TreatmentReading(amount: 45, date: now.addingTimeInterval(-10 * 60))
        ])
        let speaker = FakeSpeaker()
        let session = VoiceSession(
            recognizer: recognizer,
            dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"),
            nightscout: nightscout,
            speaker: speaker,
            now: { now }
        )

        try! session.start()
        recognizer.emit("hey julian carbs")

        XCTAssertEqual(speaker.spoken.count, 1)
        XCTAssertTrue(speaker.spoken[0].hasPrefix("Julian's had 2 carb entries:"))
        XCTAssertTrue(speaker.spoken[0].contains("60 grams total"))
    }

    func testCarbsEntriesOutsideClusterWindowOnlySpeakTheRecentOne() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.carbsResult = .success([
            TreatmentReading(amount: 15, date: now.addingTimeInterval(-5 * 60)),
            TreatmentReading(amount: 45, date: now.addingTimeInterval(-3 * 60 * 60)) // 3 hours earlier, outside the window
        ])
        let speaker = FakeSpeaker()
        let session = VoiceSession(
            recognizer: recognizer,
            dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"),
            nightscout: nightscout,
            speaker: speaker,
            now: { now }
        )

        try! session.start()
        recognizer.emit("hey julian carbs")

        XCTAssertEqual(speaker.spoken, ["Julian's last carbs entry was 15 grams, 5 minutes ago."])
    }
}
