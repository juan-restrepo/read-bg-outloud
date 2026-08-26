import XCTest
@testable import BGGlasses

final class ResponseFormatterTests: XCTestCase {
    private func clockTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }

    func testFormatGlucose() {
        let reading = GlucoseReading(mgdl: 118, date: Date(timeIntervalSince1970: 1000))
        let now = Date(timeIntervalSince1970: 1000 + 6 * 60)
        let sentence = ResponseFormatter.format(glucose: reading, now: now)
        XCTAssertEqual(sentence, "Julian's blood sugar is 118, checked 6 minutes ago.")
    }

    func testFormatGlucoseOverAnHourIncludesHoursAndClockTime() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(5 * 3600 + 41 * 60)
        let sentence = ResponseFormatter.format(glucose: GlucoseReading(mgdl: 118, date: date), now: now)
        XCTAssertEqual(sentence, "Julian's blood sugar is 118, checked 5 hours and 41 minutes ago, at \(clockTime(date)).")
    }

    func testFormatInsulin() {
        let reading = TreatmentReading(amount: 3.2, date: Date(timeIntervalSince1970: 1000))
        let now = Date(timeIntervalSince1970: 1000 + 2 * 60)
        let sentence = ResponseFormatter.format(insulin: reading, now: now)
        XCTAssertEqual(sentence, "Julian's last insulin dose was 3.2 units, 2 minutes ago.")
    }

    func testFormatInsulinSingularHourAndMinute() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(3600 + 60) // exactly 1h1m
        let reading = TreatmentReading(amount: 3.2, date: date)
        let sentence = ResponseFormatter.format(insulin: reading, now: now)
        XCTAssertEqual(sentence, "Julian's last insulin dose was 3.2 units, 1 hour and 1 minute ago, at \(clockTime(date)).")
    }

    func testFormatInsulinExactHourOmitsZeroMinutes() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(2 * 3600) // exactly 2h0m
        let reading = TreatmentReading(amount: 3.2, date: date)
        let sentence = ResponseFormatter.format(insulin: reading, now: now)
        XCTAssertEqual(sentence, "Julian's last insulin dose was 3.2 units, 2 hours ago, at \(clockTime(date)).")
    }

    func testFormatInsulinAtSixtyMinuteBoundarySwitchesToHours() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(60 * 60) // exactly 60 minutes
        let reading = TreatmentReading(amount: 3.2, date: date)
        let sentence = ResponseFormatter.format(insulin: reading, now: now)
        XCTAssertEqual(sentence, "Julian's last insulin dose was 3.2 units, 1 hour ago, at \(clockTime(date)).")
    }

    func testFormatCarbsSingleEntry() {
        let reading = TreatmentReading(amount: 45, date: Date(timeIntervalSince1970: 1000))
        let now = Date(timeIntervalSince1970: 1000 + 10 * 60)
        let sentence = ResponseFormatter.format(carbs: [reading], now: now)
        XCTAssertEqual(sentence, "Julian's last carbs entry was 45 grams, 10 minutes ago.")
    }

    func testFormatCarbsSingleEntryOverAnHour() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(5 * 3600 + 41 * 60)
        let sentence = ResponseFormatter.format(carbs: [TreatmentReading(amount: 45, date: date)], now: now)
        XCTAssertEqual(sentence, "Julian's last carbs entry was 45 grams, 5 hours and 41 minutes ago, at \(clockTime(date)).")
    }

    func testFormatCarbsTwoEntries() {
        let now = Date(timeIntervalSince1970: 10_000)
        let first = TreatmentReading(amount: 15, date: now.addingTimeInterval(-5 * 60))   // most recent
        let second = TreatmentReading(amount: 45, date: now.addingTimeInterval(-10 * 60)) // older
        // most-recent-first, as Nightscout/clustering returns them; spoken oldest-first.
        let sentence = ResponseFormatter.format(carbs: [first, second], now: now)
        XCTAssertEqual(
            sentence,
            "Julian's had 2 carb entries: 45 grams at \(clockTime(second.date)) and 15 grams at \(clockTime(first.date)), 60 grams total, most recently 5 minutes ago."
        )
    }

    func testFormatCarbsThreeEntriesUsesOxfordComma() {
        let now = Date(timeIntervalSince1970: 10_000)
        let first = TreatmentReading(amount: 30, date: now.addingTimeInterval(-5 * 60))   // most recent
        let second = TreatmentReading(amount: 15, date: now.addingTimeInterval(-10 * 60))
        let third = TreatmentReading(amount: 20, date: now.addingTimeInterval(-15 * 60))  // oldest
        let sentence = ResponseFormatter.format(carbs: [first, second, third], now: now)
        XCTAssertEqual(
            sentence,
            "Julian's had 3 carb entries: 20 grams at \(clockTime(third.date)), 15 grams at \(clockTime(second.date)), and 30 grams at \(clockTime(first.date)), 65 grams total, most recently 5 minutes ago."
        )
    }

    func testFormatCarbsEmptyArrayFallsBackToNoData() {
        XCTAssertEqual(ResponseFormatter.format(carbs: [], now: Date()), ResponseFormatter.formatNoData())
    }

    func testFormatNoData() {
        XCTAssertEqual(ResponseFormatter.formatNoData(), "No recent reading available.")
    }

    func testFormatError() {
        XCTAssertEqual(ResponseFormatter.format(error: .network("timed out")), "Sorry, I couldn't reach the server.")
        XCTAssertEqual(ResponseFormatter.format(error: .invalidResponse), "Sorry, I couldn't reach the server.")
        XCTAssertEqual(ResponseFormatter.format(error: .noData), "No recent reading available.")
    }
}
