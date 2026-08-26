import Foundation

protocol SpeechRecognizing: AnyObject {
    var onTranscript: ((String) -> Void)? { get set }
    /// Called when recognition has stopped and could not be restarted, so the caller
    /// can surface the failure instead of silently claiming to still be listening.
    var onListeningFailed: ((Error) -> Void)? { get set }
    func start() throws
    func stop()
}

protocol Speaking {
    func speak(_ text: String)
}

final class VoiceSession {
    /// Glucose readings older than this are treated as no data at all. CGMs report every
    /// ~5 minutes, so 20 minutes tolerates a few missed readings before we consider the
    /// feed stalled rather than reading out a stale number as if it were current.
    static let glucoseStalenessThreshold: TimeInterval = 20 * 60

    private let recognizer: SpeechRecognizing
    private let dispatcher: QueryDispatching
    private let nightscout: NightscoutFetching
    private let speaker: Speaking
    private let now: () -> Date

    var onListeningFailed: ((Error) -> Void)?

    init(
        recognizer: SpeechRecognizing,
        dispatcher: QueryDispatching,
        nightscout: NightscoutFetching,
        speaker: Speaking,
        now: @escaping () -> Date = Date.init
    ) {
        self.recognizer = recognizer
        self.dispatcher = dispatcher
        self.nightscout = nightscout
        self.speaker = speaker
        self.now = now

        self.dispatcher.onQueryRecognized = { [weak self] queryType in
            self?.handle(queryType)
        }
        self.recognizer.onTranscript = { [weak self] transcript in
            guard let self = self else { return }
            self.dispatcher.processTranscript(transcript, now: self.now())
        }
        self.recognizer.onListeningFailed = { [weak self] error in
            self?.onListeningFailed?(error)
        }
    }

    func start() throws {
        try recognizer.start()
    }

    func stop() {
        recognizer.stop()
    }

    private func handle(_ queryType: QueryType) {
        // Restart recognition immediately, before (and independently of) the network fetch.
        // A single SFSpeechRecognitionTask accumulates one ever-growing transcript, so the
        // words that triggered this query would otherwise stay in it forever — and the
        // spoken reply itself gets picked up by the mic and appended too. Tearing the task
        // down and rebuilding it gives the next utterance a genuinely empty transcript.
        restartRecognizer()

        switch queryType {
        case .glucose:
            nightscout.fetchLatestGlucose { [weak self] result in
                self?.speakGlucose(result)
            }
        case .carbs:
            nightscout.fetchRecentCarbs { [weak self] result in
                guard let self = self else { return }
                self.speakResult(result) { readings in
                    ResponseFormatter.format(carbs: TreatmentClustering.recentCluster(from: readings), now: self.now())
                }
            }
        case .insulin:
            nightscout.fetchLatestInsulin { [weak self] result in
                guard let self = self else { return }
                self.speakResult(result, formatter: { ResponseFormatter.format(insulin: $0, now: self.now()) })
            }
        case .iob:
            speaker.speak("IOB query not yet implemented")
        case .cob:
            speaker.speak("COB query not yet implemented")
        case .sensorAge:
            speaker.speak("Sensor age query not yet implemented")
        case .podAge:
            speaker.speak("Pod age query not yet implemented")
        case .shortSummary:
            speaker.speak("Short summary query not yet implemented")
        case .fullSummary:
            speaker.speak("Full summary query not yet implemented")
        }
    }

    private func restartRecognizer() {
        recognizer.stop()
        do {
            try recognizer.start()
        } catch {
            onListeningFailed?(error)
        }
    }

    private func speakGlucose(_ result: Result<GlucoseReading, NightscoutError>) {
        switch result {
        case .success(let reading):
            let currentDate = now()
            if currentDate.timeIntervalSince(reading.date) > Self.glucoseStalenessThreshold {
                speaker.speak(ResponseFormatter.formatNoData())
            } else {
                speaker.speak(ResponseFormatter.format(glucose: reading, now: currentDate))
            }
        case .failure(let error):
            speaker.speak(ResponseFormatter.format(error: error))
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
