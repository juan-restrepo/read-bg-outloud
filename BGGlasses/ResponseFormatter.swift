import Foundation

struct SummaryData {
    var glucose: Int? = nil
    var cob: Int? = nil
    var iob: Double? = nil
    var eventualBG: Int? = nil
    var sensorAge: Date? = nil
    var podAge: Date? = nil
    var predictedRange: (min: Int, max: Int)? = nil
}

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

    static func format(iob: TreatmentReading, now: Date = Date()) -> String {
        "Julian has \(formatIOBAmount(iob.amount)) units of insulin on board, checked \(timeDescription(from: iob.date, now: now))."
    }

    static func format(cob: TreatmentReading, now: Date = Date()) -> String {
        "Julian has \(formatWholeNumber(cob.amount)) grams of carbs on board, checked \(timeDescription(from: cob.date, now: now))."
    }

    static func format(sensorAge date: Date, now: Date = Date()) -> String {
        "Julian's sensor has been on for \(daysAndHoursDescription(from: date, now: now))."
    }

    static func format(podAge date: Date, now: Date = Date()) -> String {
        "Julian's pod has been on for \(hoursAndMinutesDescription(from: date, now: now))."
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

    static func formatShortSummary(_ data: SummaryData, now: Date = Date()) -> String {
        let clauses = [
            glucoseClause(data.glucose),
            cobClause(data.cob),
            iobClause(data.iob),
            eventualClause(data.eventualBG)
        ]
        return "Julian's \(joinedList(clauses))."
    }

    static func formatFullSummary(_ data: SummaryData, now: Date = Date()) -> String {
        let clauses = [
            glucoseClause(data.glucose),
            cobClause(data.cob),
            iobClause(data.iob),
            podAgeClause(data.podAge, now: now),
            sensorAgeClause(data.sensorAge, now: now),
            predictedRangeClause(data.predictedRange),
            eventualClause(data.eventualBG)
        ]
        return "Julian's \(joinedList(clauses))."
    }

    /// "X minutes ago" under an hour; "H hours and M minutes ago, at h:mm a" at or beyond it,
    /// with correct singular/plural grammar and the minutes clause omitted when it's zero.
    private static func timeDescription(from date: Date, now: Date) -> String {
        let totalMinutes = max(0, Int(now.timeIntervalSince(date) / 60))
        guard totalMinutes >= 60 else {
            return "\(totalMinutes) minute\(totalMinutes == 1 ? "" : "s") ago"
        }
        return hoursAndMinutesDescription(from: date, now: now) + " ago, at \(clockTime(date))"
    }

    /// "M minutes" under an hour; "H hours" / "H hours and M minutes" (minutes clause omitted
    /// when zero) at or beyond it. Shared by "checked ago" phrasing and pod-age phrasing (which
    /// has no "ago"/clock-time suffix).
    private static func hoursAndMinutesDescription(from date: Date, now: Date) -> String {
        let totalMinutes = max(0, Int(now.timeIntervalSince(date) / 60))
        guard totalMinutes >= 60 else {
            return "\(totalMinutes) minute\(totalMinutes == 1 ? "" : "s")"
        }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        var phrase = "\(hours) hour\(hours == 1 ? "" : "s")"
        if minutes > 0 {
            phrase += " and \(minutes) minute\(minutes == 1 ? "" : "s")"
        }
        return phrase
    }

    /// "H hours" under a day; "D days" / "D days and H hours" (hours clause omitted when zero)
    /// at or beyond it. Used for sensor-age phrasing, which speaks in day/hour granularity
    /// rather than hour/minute since sensors run for ~10 days.
    private static func daysAndHoursDescription(from date: Date, now: Date) -> String {
        let totalHours = max(0, Int(now.timeIntervalSince(date) / 3600))
        guard totalHours >= 24 else {
            return "\(totalHours) hour\(totalHours == 1 ? "" : "s")"
        }
        let days = totalHours / 24
        let hours = totalHours % 24
        var phrase = "\(days) day\(days == 1 ? "" : "s")"
        if hours > 0 {
            phrase += " and \(hours) hour\(hours == 1 ? "" : "s")"
        }
        return phrase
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

    private static func formatIOBAmount(_ amount: Double) -> String {
        String(format: "%.2f", amount)
    }

    private static func formatWholeNumber(_ amount: Double) -> String {
        String(Int(amount.rounded()))
    }

    private static func glucoseClause(_ glucose: Int?) -> String {
        guard let glucose = glucose else { return "blood sugar couldn't be checked" }
        return "blood sugar is \(glucose)"
    }

    private static func cobClause(_ cob: Int?) -> String {
        guard let cob = cob else { return "couldn't get his carbs on board" }
        return "carbs on board \(cob) grams"
    }

    private static func iobClause(_ iob: Double?) -> String {
        guard let iob = iob else { return "couldn't get his insulin on board" }
        return "insulin on board \(formatIOBAmount(iob)) units"
    }

    private static func eventualClause(_ eventualBG: Int?) -> String {
        guard let eventualBG = eventualBG else { return "couldn't get his eventual blood sugar" }
        return "an eventual blood sugar of \(eventualBG)"
    }

    private static func podAgeClause(_ podAge: Date?, now: Date) -> String {
        guard let podAge = podAge else { return "couldn't check when his pod was changed" }
        return "his pod's been on for \(hoursAndMinutesDescription(from: podAge, now: now))"
    }

    private static func sensorAgeClause(_ sensorAge: Date?, now: Date) -> String {
        guard let sensorAge = sensorAge else { return "couldn't check when his sensor was changed" }
        return "his sensor's been on for \(daysAndHoursDescription(from: sensorAge, now: now))"
    }

    private static func predictedRangeClause(_ range: (min: Int, max: Int)?) -> String {
        guard let range = range else { return "couldn't get his predicted range" }
        return "predicted to range between \(range.min) and \(range.max)"
    }
}
