import Foundation

enum QueryType: Equatable {
    case glucose
    case carbs
    case insulin
    case iob
    case cob
    case sensorAge
    case podAge
    case shortSummary
    case fullSummary
}

protocol QueryDispatching: AnyObject {
    var onQueryRecognized: ((QueryType) -> Void)? { get set }
    func processTranscript(_ transcript: String, now: Date)
}

private enum DispatcherState {
    case idle
    case armed(since: Date)
}

final class QueryDispatcher: QueryDispatching {
    private static let keywords: [(phrase: String, type: QueryType)] = [
        ("insulin on board", .iob),
        ("carbs on board", .cob),
        ("blood sugar", .glucose),
        ("carbs", .carbs),
        ("insulin", .insulin),
        ("sensor age", .sensorAge),
        ("pod age", .podAge),
        ("short summary", .shortSummary),
        ("full summary", .fullSummary)
    ]

    var onQueryRecognized: ((QueryType) -> Void)?

    private let wakePhrase: String
    private let armedWindow: TimeInterval
    private var state: DispatcherState = .idle

    /// The lowercased transcript as it stood the last time a query was dispatched.
    ///
    /// `SFSpeechRecognizer` reports partial results as a *cumulative* transcript for the
    /// life of a recognition task, so the words that triggered a dispatch remain in every
    /// subsequent partial result. Without remembering what has already been acted on, a
    /// single "hey julian blood sugar" would re-dispatch on every later partial result.
    /// Anything already consumed is stripped from the front of later transcripts.
    private var consumedPrefix = ""

    init(wakePhrase: String, armedWindow: TimeInterval = 5) {
        self.wakePhrase = wakePhrase.lowercased()
        self.armedWindow = armedWindow
    }

    func processTranscript(_ transcript: String, now: Date) {
        let full = transcript.lowercased()
        var lowered = full

        if !consumedPrefix.isEmpty {
            if lowered.hasPrefix(consumedPrefix) {
                lowered = String(lowered.dropFirst(consumedPrefix.count))
            } else {
                // The transcript no longer extends what we already handled — either the
                // recognition task restarted (fresh, empty transcript) or the recognizer
                // revised earlier words. Either way, start considering the whole string again.
                consumedPrefix = ""
            }
        }

        switch state {
        case .idle:
            if lowered.contains(wakePhrase) {
                state = .armed(since: now)
                checkForKeyword(in: lowered, full: full, now: now)
            }
        case .armed(let since):
            if now.timeIntervalSince(since) > armedWindow {
                state = .idle
                if lowered.contains(wakePhrase) {
                    state = .armed(since: now)
                    checkForKeyword(in: lowered, full: full, now: now)
                }
                return
            }
            checkForKeyword(in: lowered, full: full, now: now)
        }
    }

    private func checkForKeyword(in lowered: String, full: String, now: Date) {
        for (phrase, type) in Self.keywords where lowered.contains(phrase) {
            state = .idle
            consumedPrefix = full
            onQueryRecognized?(type)
            return
        }
    }
}
