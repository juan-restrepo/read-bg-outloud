import Foundation

enum QueryType: Equatable {
    case glucose
    case carbs
    case insulin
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
        ("blood sugar", .glucose),
        ("carbs", .carbs),
        ("insulin", .insulin)
    ]

    var onQueryRecognized: ((QueryType) -> Void)?

    private let wakePhrase: String
    private let armedWindow: TimeInterval
    private var state: DispatcherState = .idle

    init(wakePhrase: String, armedWindow: TimeInterval = 5) {
        self.wakePhrase = wakePhrase.lowercased()
        self.armedWindow = armedWindow
    }

    func processTranscript(_ transcript: String, now: Date) {
        let lowered = transcript.lowercased()

        switch state {
        case .idle:
            if lowered.contains(wakePhrase) {
                state = .armed(since: now)
                checkForKeyword(in: lowered, now: now)
            }
        case .armed(let since):
            if now.timeIntervalSince(since) > armedWindow {
                state = .idle
                if lowered.contains(wakePhrase) {
                    state = .armed(since: now)
                    checkForKeyword(in: lowered, now: now)
                }
                return
            }
            checkForKeyword(in: lowered, now: now)
        }
    }

    private func checkForKeyword(in lowered: String, now: Date) {
        for (phrase, type) in Self.keywords where lowered.contains(phrase) {
            state = .idle
            onQueryRecognized?(type)
            return
        }
    }
}
