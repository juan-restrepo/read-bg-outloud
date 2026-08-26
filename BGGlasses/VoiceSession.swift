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
            nightscout.fetchDeviceStatus { [weak self] result in
                self?.speakIOB(result)
            }
        case .cob:
            nightscout.fetchDeviceStatus { [weak self] result in
                self?.speakCOB(result)
            }
        case .sensorAge:
            nightscout.fetchSensorStartDate { [weak self] result in
                guard let self = self else { return }
                self.speakResult(result, formatter: { ResponseFormatter.format(sensorAge: $0, now: self.now()) })
            }
        case .podAge:
            nightscout.fetchPodStartDate { [weak self] result in
                guard let self = self else { return }
                self.speakResult(result, formatter: { ResponseFormatter.format(podAge: $0, now: self.now()) })
            }
        case .shortSummary:
            SummaryFetcher.fetchShort(nightscout: nightscout) { [weak self] fetch in
                guard let self = self else { return }
                self.speaker.speak(ResponseFormatter.formatShortSummary(self.resolveSummaryData(fetch), now: self.now()))
            }
        case .fullSummary:
            SummaryFetcher.fetchFull(nightscout: nightscout) { [weak self] fetch in
                guard let self = self else { return }
                self.speaker.speak(ResponseFormatter.formatFullSummary(self.resolveSummaryData(fetch), now: self.now()))
            }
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

    private func speakIOB(_ result: Result<DeviceStatus, NightscoutError>) {
        switch result {
        case .success(let status):
            let currentDate = now()
            guard let iob = status.iob, let iobDate = status.iobDate, currentDate.timeIntervalSince(iobDate) <= Self.glucoseStalenessThreshold else {
                speaker.speak(ResponseFormatter.formatNoData())
                return
            }
            speaker.speak(ResponseFormatter.format(iob: TreatmentReading(amount: iob, date: iobDate), now: currentDate))
        case .failure(let error):
            speaker.speak(ResponseFormatter.format(error: error))
        }
    }

    private func speakCOB(_ result: Result<DeviceStatus, NightscoutError>) {
        switch result {
        case .success(let status):
            let currentDate = now()
            guard let cob = status.cob, let cobDate = status.cobDate, currentDate.timeIntervalSince(cobDate) <= Self.glucoseStalenessThreshold else {
                speaker.speak(ResponseFormatter.formatNoData())
                return
            }
            speaker.speak(ResponseFormatter.format(cob: TreatmentReading(amount: cob, date: cobDate), now: currentDate))
        case .failure(let error):
            speaker.speak(ResponseFormatter.format(error: error))
        }
    }

    /// Turns raw per-endpoint fetch results into the already-resolved shape `ResponseFormatter`
    /// consumes — applying the same staleness policy VoiceSession already owns for glucose/IOB/
    /// COB, so `ResponseFormatter` itself never has to reason about time-based freshness.
    private func resolveSummaryData(_ fetch: RawSummaryFetch) -> SummaryData {
        let currentDate = now()
        var data = SummaryData()

        if case .success(let reading)? = fetch.glucose, currentDate.timeIntervalSince(reading.date) <= Self.glucoseStalenessThreshold {
            data.glucose = reading.mgdl
        }

        if case .success(let status)? = fetch.deviceStatus {
            if let iob = status.iob, let iobDate = status.iobDate, currentDate.timeIntervalSince(iobDate) <= Self.glucoseStalenessThreshold {
                data.iob = iob
            }
            if let cob = status.cob, let cobDate = status.cobDate, currentDate.timeIntervalSince(cobDate) <= Self.glucoseStalenessThreshold {
                data.cob = Int(cob.rounded())
            }
            // predictedValues has no timestamp of its own, but it's written in the same
            // Loop-cycle devicestatus document as iob/cob, so iobDate (falling back to
            // cobDate) stands in as a freshness proxy for the whole document.
            if let documentDate = status.iobDate ?? status.cobDate,
               currentDate.timeIntervalSince(documentDate) <= Self.glucoseStalenessThreshold,
               let predicted = status.predictedValues, !predicted.isEmpty {
                data.eventualBG = Int(predicted.last!.rounded())
                // The range covers the lead-in trajectory, not the final "eventual" value
                // itself — otherwise a low/high eventual reading would skew the spoken range
                // to include a single endpoint value rather than describing the path to it.
                let leadIn = predicted.dropLast()
                if let minValue = leadIn.min(), let maxValue = leadIn.max() {
                    data.predictedRange = (min: Int(minValue.rounded()), max: Int(maxValue.rounded()))
                }
            }
        }

        if case .success(let date)? = fetch.sensorStartDate {
            data.sensorAge = date
        }
        if case .success(let date)? = fetch.podStartDate {
            data.podAge = date
        }

        return data
    }
}
