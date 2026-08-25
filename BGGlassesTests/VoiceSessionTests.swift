import XCTest
@testable import BGGlasses

final class FakeSpeechRecognizer: SpeechRecognizing {
    var onTranscript: ((String) -> Void)?
    var startCalled = false
    var stopCalled = false
    func start() throws { startCalled = true }
    func stop() { stopCalled = true }
    func emit(_ transcript: String) { onTranscript?(transcript) }
}

final class FakeNightscoutFetching: NightscoutFetching {
    var glucoseResult: Result<GlucoseReading, NightscoutError> = .failure(.noData)
    var carbsResult: Result<TreatmentReading, NightscoutError> = .failure(.noData)
    var insulinResult: Result<TreatmentReading, NightscoutError> = .failure(.noData)

    func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void) {
        completion(glucoseResult)
    }
    func fetchLatestCarbs(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        completion(carbsResult)
    }
    func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        completion(insulinResult)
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
}
