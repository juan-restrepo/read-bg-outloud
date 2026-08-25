import XCTest
@testable import BGGlasses

final class ResponseFormatterTests: XCTestCase {
    func testFormatGlucose() {
        let reading = GlucoseReading(mgdl: 118, date: Date(timeIntervalSince1970: 1000))
        let now = Date(timeIntervalSince1970: 1000 + 6 * 60)
        let sentence = ResponseFormatter.format(glucose: reading, now: now)
        XCTAssertEqual(sentence, "Julian's blood sugar is 118, checked 6 minutes ago.")
    }

    func testFormatCarbs() {
        let reading = TreatmentReading(amount: 45, date: Date(timeIntervalSince1970: 1000))
        let now = Date(timeIntervalSince1970: 1000 + 10 * 60)
        let sentence = ResponseFormatter.format(carbs: reading, now: now)
        XCTAssertEqual(sentence, "Julian's last carbs entry was 45 grams, 10 minutes ago.")
    }

    func testFormatInsulin() {
        let reading = TreatmentReading(amount: 3.2, date: Date(timeIntervalSince1970: 1000))
        let now = Date(timeIntervalSince1970: 1000 + 2 * 60)
        let sentence = ResponseFormatter.format(insulin: reading, now: now)
        XCTAssertEqual(sentence, "Julian's last insulin dose was 3.2 units, 2 minutes ago.")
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
