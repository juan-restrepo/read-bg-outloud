import Foundation

enum ResponseFormatter {
    static func format(glucose: GlucoseReading, now: Date = Date()) -> String {
        "Julian's blood sugar is \(glucose.mgdl), checked \(timeDescription(from: glucose.date, now: now))."
    }

    static func format(carbs entries: [TreatmentReading], now: Date = Date()) -> String {
        guard let mostRecent = entries.first else {
            return formatNoData()
        }

        if entries.count == 1 {
            return "Julian's last carbs entry was \(formatAmount(mostRecent.amount)) grams, \(timeDescription(from: mostRecent.date, now: now))."
        }

        // `entries` arrives most-recent-first; tell the story oldest-first.
        let chronological = entries.reversed()
        let parts = chronological.map { "\(formatAmount($0.amount)) grams at \(clockTime($0.date))" }
        let total = formatAmount(entries.reduce(0) { $0 + $1.amount })
        return "Julian's had \(entries.count) carb entries: \(joinedList(parts)), \(total) grams total, most recently \(timeDescription(from: mostRecent.date, now: now))."
    }

    static func format(insulin: TreatmentReading, now: Date = Date()) -> String {
        "Julian's last insulin dose was \(formatAmount(insulin.amount)) units, \(timeDescription(from: insulin.date, now: now))."
    }

    static func formatNoData() -> String {
        "No recent reading available."
    }

    static func format(error: NightscoutError) -> String {
        switch error {
        case .network, .invalidResponse:
            return "Sorry, I couldn't reach the server."
        case .noData:
            return formatNoData()
        }
    }

    /// "X minutes ago" under an hour; "H hours and M minutes ago, at h:mm a" at or beyond it,
    /// with correct singular/plural grammar and the minutes clause omitted when it's zero.
    private static func timeDescription(from date: Date, now: Date) -> String {
        let totalMinutes = max(0, Int(now.timeIntervalSince(date) / 60))
        guard totalMinutes >= 60 else {
            return "\(totalMinutes) minute\(totalMinutes == 1 ? "" : "s") ago"
        }

        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        var phrase = "\(hours) hour\(hours == 1 ? "" : "s")"
        if minutes > 0 {
            phrase += " and \(minutes) minute\(minutes == 1 ? "" : "s")"
        }
        return phrase + " ago, at \(clockTime(date))"
    }

    private static func clockTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }

    /// "a" / "a and b" / "a, b, and c" (Oxford comma for three or more).
    private static func joinedList(_ items: [String]) -> String {
        switch items.count {
        case 0:
            return ""
        case 1:
            return items[0]
        case 2:
            return "\(items[0]) and \(items[1])"
        default:
            return "\(items.dropLast().joined(separator: ", ")), and \(items.last!)"
        }
    }

    private static func formatAmount(_ amount: Double) -> String {
        amount.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(amount))
            : String(amount)
    }
}
