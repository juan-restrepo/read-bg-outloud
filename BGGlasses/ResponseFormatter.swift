import Foundation

enum ResponseFormatter {
    static func format(glucose: GlucoseReading, now: Date = Date()) -> String {
        "Julian's blood sugar is \(glucose.mgdl), checked \(minutesAgo(from: glucose.date, now: now)) minutes ago."
    }

    static func format(carbs: TreatmentReading, now: Date = Date()) -> String {
        "Julian's last carbs entry was \(formatAmount(carbs.amount)) grams, \(minutesAgo(from: carbs.date, now: now)) minutes ago."
    }

    static func format(insulin: TreatmentReading, now: Date = Date()) -> String {
        "Julian's last insulin dose was \(formatAmount(insulin.amount)) units, \(minutesAgo(from: insulin.date, now: now)) minutes ago."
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

    private static func minutesAgo(from date: Date, now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(date) / 60))
    }

    private static func formatAmount(_ amount: Double) -> String {
        amount.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(amount))
            : String(amount)
    }
}
