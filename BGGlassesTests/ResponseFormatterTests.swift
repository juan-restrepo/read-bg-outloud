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

    func testFormatIOBRoundsToTwoDecimals() {
        let reading = TreatmentReading(amount: 0.7456213451836629, date: Date(timeIntervalSince1970: 1000))
        let now = Date(timeIntervalSince1970: 1000 + 3 * 60)
        let sentence = ResponseFormatter.format(iob: reading, now: now)
        XCTAssertEqual(sentence, "Julian has 0.75 units of insulin on board, checked 3 minutes ago.")
    }

    func testFormatCOBRoundsToWholeGrams() {
        let reading = TreatmentReading(amount: 12.4, date: Date(timeIntervalSince1970: 1000))
        let now = Date(timeIntervalSince1970: 1000 + 5 * 60)
        let sentence = ResponseFormatter.format(cob: reading, now: now)
        XCTAssertEqual(sentence, "Julian has 12 grams of carbs on board, checked 5 minutes ago.")
    }

    func testFormatSensorAgeUnderADayOmitsDays() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(5 * 3600)
        XCTAssertEqual(ResponseFormatter.format(sensorAge: date, now: now), "Julian's sensor has been on for 5 hours.")
    }

    func testFormatSensorAgeDaysAndHours() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(3 * 24 * 3600 + 2 * 3600)
        XCTAssertEqual(ResponseFormatter.format(sensorAge: date, now: now), "Julian's sensor has been on for 3 days and 2 hours.")
    }

    func testFormatSensorAgeExactDaysOmitsZeroHours() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(2 * 24 * 3600)
        XCTAssertEqual(ResponseFormatter.format(sensorAge: date, now: now), "Julian's sensor has been on for 2 days.")
    }

    func testFormatSensorAgeSingularDayAndHour() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(24 * 3600 + 3600)
        XCTAssertEqual(ResponseFormatter.format(sensorAge: date, now: now), "Julian's sensor has been on for 1 day and 1 hour.")
    }

    func testFormatPodAgeUnderAnHourOmitsHours() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(45 * 60)
        XCTAssertEqual(ResponseFormatter.format(podAge: date, now: now), "Julian's pod has been on for 45 minutes.")
    }

    func testFormatPodAgeHoursAndMinutes() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(17 * 3600 + 15 * 60)
        XCTAssertEqual(ResponseFormatter.format(podAge: date, now: now), "Julian's pod has been on for 17 hours and 15 minutes.")
    }

    func testFormatPodAgeSingularHourAndMinute() {
        let date = Date(timeIntervalSince1970: 1000)
        let now = date.addingTimeInterval(3600 + 60)
        XCTAssertEqual(ResponseFormatter.format(podAge: date, now: now), "Julian's pod has been on for 1 hour and 1 minute.")
    }

    func testFormatShortSummaryAllPiecesPresent() {
        let data = SummaryData(glucose: 118, cob: 12, iob: 0.75, eventualBG: 145, sensorAge: nil, podAge: nil, predictedRange: nil)
        XCTAssertEqual(
            ResponseFormatter.formatShortSummary(data, now: Date()),
            "Julian's blood sugar is 118, carbs on board 12 grams, insulin on board 0.75 units, and an eventual blood sugar of 145."
        )
    }

    func testFormatShortSummaryMissingPieceIsCalledOutExplicitly() {
        let data = SummaryData(glucose: 118, cob: nil, iob: 0.75, eventualBG: 145, sensorAge: nil, podAge: nil, predictedRange: nil)
        XCTAssertEqual(
            ResponseFormatter.formatShortSummary(data, now: Date()),
            "Julian's blood sugar is 118, couldn't get his carbs on board, insulin on board 0.75 units, and an eventual blood sugar of 145."
        )
    }

    func testFormatFullSummaryAllPiecesPresent() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let podStart = now.addingTimeInterval(-(17 * 3600 + 15 * 60))
        let sensorStart = now.addingTimeInterval(-(3 * 24 * 3600 + 2 * 3600))
        let data = SummaryData(glucose: 118, cob: 12, iob: 0.75, eventualBG: 145, sensorAge: sensorStart, podAge: podStart, predictedRange: (min: 174, max: 282))
        XCTAssertEqual(
            ResponseFormatter.formatFullSummary(data, now: now),
            "Julian's blood sugar is 118, carbs on board 12 grams, insulin on board 0.75 units, his pod's been on for 17 hours and 15 minutes, his sensor's been on for 3 days and 2 hours, predicted to range between 174 and 282, and an eventual blood sugar of 145."
        )
    }

    func testFormatFullSummaryMultipleMissingPiecesAreEachCalledOut() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let podStart = now.addingTimeInterval(-(17 * 3600 + 15 * 60))
        let data = SummaryData(glucose: 118, cob: nil, iob: nil, eventualBG: 145, sensorAge: nil, podAge: podStart, predictedRange: (min: 174, max: 282))
        XCTAssertEqual(
            ResponseFormatter.formatFullSummary(data, now: now),
            "Julian's blood sugar is 118, couldn't get his carbs on board, couldn't get his insulin on board, his pod's been on for 17 hours and 15 minutes, couldn't check when his sensor was changed, predicted to range between 174 and 282, and an eventual blood sugar of 145."
        )
    }

    func testFormatShortSummaryMissingGlucoseReadsGrammatically() {
        let data = SummaryData(glucose: nil, cob: 12, iob: 0.75, eventualBG: 145, sensorAge: nil, podAge: nil, predictedRange: nil)
        XCTAssertEqual(
            ResponseFormatter.formatShortSummary(data, now: Date()),
            "Julian's blood sugar couldn't be checked, carbs on board 12 grams, insulin on board 0.75 units, and an eventual blood sugar of 145."
        )
    }
}
