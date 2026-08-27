import Foundation

struct DebugLogEntry: Equatable {
    let date: Date
    let heardText: String
    let outcome: QueryType?
}

protocol DebugLogging: AnyObject {
    var entries: [DebugLogEntry] { get }
    func record(_ entry: DebugLogEntry)
}

/// In-memory only, capped ring buffer of recent wake-phrase attempts, most recent first.
/// Not persisted across app launches — this is a short-lived diagnostic aid for a caregiver
/// to check right after trying a phrase, not a durable audit log.
final class DebugLogStore: DebugLogging {
    static let maxEntries = 50

    private(set) var entries: [DebugLogEntry] = []

    func record(_ entry: DebugLogEntry) {
        entries.insert(entry, at: 0)
        if entries.count > Self.maxEntries {
            entries.removeLast(entries.count - Self.maxEntries)
        }
    }
}
