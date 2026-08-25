import Foundation

protocol SpeechRecognizing: AnyObject {
    var onTranscript: ((String) -> Void)? { get set }
    func start() throws
    func stop()
}

protocol Speaking {
    func speak(_ text: String)
}

final class VoiceSession {
    private let recognizer: SpeechRecognizing
    private let dispatcher: QueryDispatching
    private let nightscout: NightscoutFetching
    private let speaker: Speaking

    init(recognizer: SpeechRecognizing, dispatcher: QueryDispatching, nightscout: NightscoutFetching, speaker: Speaking) {
        self.recognizer = recognizer
        self.dispatcher = dispatcher
        self.nightscout = nightscout
        self.speaker = speaker

        self.dispatcher.onQueryRecognized = { [weak self] queryType in
            self?.handle(queryType)
        }
        self.recognizer.onTranscript = { [weak self] transcript in
            self?.dispatcher.processTranscript(transcript, now: Date())
        }
    }

    func start() throws {
        try recognizer.start()
    }

    func stop() {
        recognizer.stop()
    }

    private func handle(_ queryType: QueryType) {
        switch queryType {
        case .glucose:
            nightscout.fetchLatestGlucose { [weak self] result in
                self?.speakResult(result, formatter: { ResponseFormatter.format(glucose: $0) })
            }
        case .carbs:
            nightscout.fetchLatestCarbs { [weak self] result in
                self?.speakResult(result, formatter: { ResponseFormatter.format(carbs: $0) })
            }
        case .insulin:
            nightscout.fetchLatestInsulin { [weak self] result in
                self?.speakResult(result, formatter: { ResponseFormatter.format(insulin: $0) })
            }
        }
    }

    private func speakResult<T>(_ result: Result<T, NightscoutError>, formatter: (T) -> String) {
        switch result {
        case .success(let value):
            speaker.speak(formatter(value))
        case .failure(let error):
            speaker.speak(ResponseFormatter.format(error: error))
        }
    }
}
