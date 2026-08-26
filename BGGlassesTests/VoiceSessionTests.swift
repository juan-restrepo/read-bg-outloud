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
    var sensorStartResult: Result<Date, NightscoutError> = .failure(.noData)
    var podStartResult: Result<Date, NightscoutError> = .failure(.noData)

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
        completion(sensorStartResult)
    }
    func fetchPodStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
        completion(podStartResult)
    }
}

final class FakeSpeaker: Speaking {
    var spoken: [String] = []
    /// Fired synchronously after every `speak(_:)` call. `.shortSummary`/`.fullSummary` route
    /// through `SummaryFetcher`, whose `DispatchGroup.notify(queue: .main)` always completes
    /// asynchronously (even when every underlying fetch itself completes synchronously, as the
    /// fakes here do) — so those tests need this hook plus an `XCTestExpectation` rather than
    /// asserting immediately after `emit(_:)` returns.
    var onSpeak: (() -> Void)?
    func speak(_ text: String) {
        spoken.append(text)
        onSpeak?()
    }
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

    // MARK: - IOB / COB / sensor age / pod age / summaries

    func testIOBQuerySpeaksFormattedReading() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.deviceStatusResult = .success(DeviceStatus(iob: 0.75, iobDate: now.addingTimeInterval(-3 * 60), cob: nil, cobDate: nil, predictedValues: nil))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        try! session.start()
        recognizer.emit("hey julian insulin on board")

        XCTAssertEqual(speaker.spoken, ["Julian has 0.75 units of insulin on board, checked 3 minutes ago."])
    }

    func testIOBQueryStaleDeviceStatusSpeaksNoDataFallback() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.deviceStatusResult = .success(DeviceStatus(iob: 0.75, iobDate: now.addingTimeInterval(-30 * 60), cob: nil, cobDate: nil, predictedValues: nil))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        try! session.start()
        recognizer.emit("hey julian insulin on board")

        XCTAssertEqual(speaker.spoken, ["No recent reading available."])
    }

    func testCOBQuerySpeaksFormattedReading() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.deviceStatusResult = .success(DeviceStatus(iob: nil, iobDate: nil, cob: 12, cobDate: now.addingTimeInterval(-5 * 60), predictedValues: nil))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        try! session.start()
        recognizer.emit("hey julian carbs on board")

        XCTAssertEqual(speaker.spoken, ["Julian has 12 grams of carbs on board, checked 5 minutes ago."])
    }

    func testSensorAgeQuerySpeaksFormattedReading() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.sensorStartResult = .success(now.addingTimeInterval(-(3 * 24 * 3600 + 2 * 3600)))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        try! session.start()
        recognizer.emit("hey julian sensor age")

        XCTAssertEqual(speaker.spoken, ["Julian's sensor has been on for 3 days and 2 hours."])
    }

    func testPodAgeQuerySpeaksFormattedReading() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.podStartResult = .success(now.addingTimeInterval(-(17 * 3600 + 15 * 60)))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        try! session.start()
        recognizer.emit("hey julian pod age")

        XCTAssertEqual(speaker.spoken, ["Julian's pod has been on for 17 hours and 15 minutes."])
    }

    func testShortSummarySpeaksCombinedSentence() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-6 * 60)))
        nightscout.deviceStatusResult = .success(DeviceStatus(
            iob: 0.75, iobDate: now.addingTimeInterval(-3 * 60),
            cob: 12, cobDate: now.addingTimeInterval(-5 * 60),
            predictedValues: [174, 190.02, 209.99, 145]
        ))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        // SummaryFetcher resolves via DispatchGroup.notify(queue: .main), which is always
        // asynchronous even though every fake fetch above completes synchronously.
        let spoke = expectation(description: "short summary spoken")
        speaker.onSpeak = { spoke.fulfill() }

        try! session.start()
        recognizer.emit("hey julian short summary")
        wait(for: [spoke], timeout: 1.0)

        XCTAssertEqual(
            speaker.spoken,
            ["Julian's blood sugar is 118, carbs on board 12 grams, insulin on board 0.75 units, and an eventual blood sugar of 145."]
        )
    }

    func testFullSummarySpeaksCombinedSentenceWithSageAndCage() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-6 * 60)))
        nightscout.deviceStatusResult = .success(DeviceStatus(
            iob: 0.75, iobDate: now.addingTimeInterval(-3 * 60),
            cob: 12, cobDate: now.addingTimeInterval(-5 * 60),
            predictedValues: [174, 282, 190, 145]
        ))
        nightscout.sensorStartResult = .success(now.addingTimeInterval(-(3 * 24 * 3600 + 2 * 3600)))
        nightscout.podStartResult = .success(now.addingTimeInterval(-(17 * 3600 + 15 * 60)))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        // SummaryFetcher resolves via DispatchGroup.notify(queue: .main), which is always
        // asynchronous even though every fake fetch above completes synchronously.
        let spoke = expectation(description: "full summary spoken")
        speaker.onSpeak = { spoke.fulfill() }

        try! session.start()
        recognizer.emit("hey julian full summary")
        wait(for: [spoke], timeout: 1.0)

        XCTAssertEqual(
            speaker.spoken,
            ["Julian's blood sugar is 118, carbs on board 12 grams, insulin on board 0.75 units, his pod's been on for 17 hours and 15 minutes, his sensor's been on for 3 days and 2 hours, predicted to range between 174 and 282, and an eventual blood sugar of 145."]
        )
    }

    func testFullSummaryWithFailedDeviceStatusCallsOutMissingPieces() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-6 * 60)))
        nightscout.deviceStatusResult = .failure(.network("timed out"))
        nightscout.sensorStartResult = .failure(.noData)
        nightscout.podStartResult = .success(now.addingTimeInterval(-(17 * 3600 + 15 * 60)))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        // SummaryFetcher resolves via DispatchGroup.notify(queue: .main), which is always
        // asynchronous even though every fake fetch above completes synchronously.
        let spoke = expectation(description: "full summary spoken")
        speaker.onSpeak = { spoke.fulfill() }

        try! session.start()
        recognizer.emit("hey julian full summary")
        wait(for: [spoke], timeout: 1.0)

        XCTAssertEqual(
            speaker.spoken,
            ["Julian's blood sugar is 118, couldn't get his carbs on board, couldn't get his insulin on board, his pod's been on for 17 hours and 15 minutes, couldn't check when his sensor was changed, couldn't get his predicted range, and couldn't get his eventual blood sugar."]
        )
    }

    func testFullSummaryWithStaleDeviceStatusOmitsForecast() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        let now = Date(timeIntervalSince1970: 100_000)
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-6 * 60)))
        // iobDate/cobDate are both 30+ minutes stale, but predictedValues is populated —
        // the forecast should still be gated out because it's a proxy for document freshness.
        nightscout.deviceStatusResult = .success(DeviceStatus(
            iob: 0.75, iobDate: now.addingTimeInterval(-30 * 60),
            cob: 12, cobDate: now.addingTimeInterval(-35 * 60),
            predictedValues: [174, 282, 190, 145]
        ))
        nightscout.sensorStartResult = .success(now.addingTimeInterval(-(3 * 24 * 3600 + 2 * 3600)))
        nightscout.podStartResult = .success(now.addingTimeInterval(-(17 * 3600 + 15 * 60)))
        let speaker = FakeSpeaker()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

        // SummaryFetcher resolves via DispatchGroup.notify(queue: .main), which is always
        // asynchronous even though every fake fetch above completes synchronously.
        let spoke = expectation(description: "full summary spoken")
        speaker.onSpeak = { spoke.fulfill() }

        try! session.start()
        recognizer.emit("hey julian full summary")
        wait(for: [spoke], timeout: 1.0)

        XCTAssertEqual(
            speaker.spoken,
            ["Julian's blood sugar is 118, couldn't get his carbs on board, couldn't get his insulin on board, his pod's been on for 17 hours and 15 minutes, his sensor's been on for 3 days and 2 hours, couldn't get his predicted range, and couldn't get his eventual blood sugar."]
        )
    }
}
