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
    /// "insulin on board"/"carbs on board" used to be triggers here, but they're a strict
    /// superset of the shorter "insulin"/"carbs" keywords, and `SFSpeechRecognizer` delivers
    /// partial results incrementally — so "...insulin" reliably arrives as its own partial
    /// before "on board" is transcribed, and the dispatcher fires on it immediately, before
    /// the fuller phrase ever gets a chance. Spelling the acronym out avoids the collision
    /// entirely instead of racing it. The "be"/"bee" variants cover the recognizer rendering
    /// the letter "B" as its homophone; "iob"/"cob" cover it gluing the letters into one word.
    private static let keywords: [(phrase: String, type: QueryType)] = [
        ("i o b", .iob),
        ("i o be", .iob),
        ("i o bee", .iob),
        ("iob", .iob),
        ("c o b", .cob),
        ("c o be", .cob),
        ("c o bee", .cob),
        ("cob", .cob),
        ("blood sugar", .glucose),
        ("carbs", .carbs),
        ("insulin", .insulin),
        ("sensor age", .sensorAge),
        ("pod age", .podAge),
        ("short summary", .shortSummary),
        ("full summary", .fullSummary)
    ]

    var onQueryRecognized: ((QueryType) -> Void)?

    /// Fires once per keyword check while armed (i.e. after the wake phrase has been heard),
    /// with the transcript considered and the query type it matched (`nil` if none matched
    /// yet). Debug-only: lets a caregiver see exactly what the recognizer heard when a query
    /// doesn't fire as expected, without needing a Mac attached. Left `nil` costs nothing.
    var onDebugEvent: ((_ heard: String, _ outcome: QueryType?) -> Void)?

    private let wakePhrase: String
    private let armedWindow: TimeInterval
    private var state: DispatcherState = .idle

    /// The normalized transcript as it stood the last time a query was dispatched.
    ///
    /// `SFSpeechRecognizer` reports partial results as a *cumulative* transcript for the
    /// life of a recognition task, so the words that triggered a dispatch remain in every
    /// subsequent partial result. Without remembering what has already been acted on, a
    /// single "hey julian blood sugar" would re-dispatch on every later partial result.
    /// Anything already consumed is stripped from the front of later transcripts.
    private var consumedPrefix = ""

    init(wakePhrase: String, armedWindow: TimeInterval = 5) {
        self.wakePhrase = Self.normalize(wakePhrase)
        self.armedWindow = armedWindow
    }

    /// Lowercases and replaces anything that isn't a letter, digit, or whitespace with a
    /// space, then collapses runs of whitespace — so "Hey, Julian," and "hey julian" match
    /// identically. Apple's on-device dictation reliably inserts a comma after a name used in
    /// direct address ("Hey, Julian, what's...") in natural sentences, even though it doesn't
    /// for short imperative commands ("hey julian blood sugar") — without this, a caregiver
    /// phrasing a question naturally would never even arm the dispatcher, regardless of
    /// whether the rest of their sentence contained a valid keyword.
    private static func normalize(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text.lowercased() {
            result.append(character.isLetter || character.isNumber || character.isWhitespace ? character : " ")
        }
        return result.split(separator: " ").joined(separator: " ")
    }

    func processTranscript(_ transcript: String, now: Date) {
        let full = Self.normalize(transcript)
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
            onDebugEvent?(lowered, type)
            onQueryRecognized?(type)
            return
        }
        onDebugEvent?(lowered, nil)
    }
}
