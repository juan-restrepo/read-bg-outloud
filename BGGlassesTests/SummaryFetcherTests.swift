import XCTest
@testable import BGGlasses

private final class SlowFakeNightscoutFetching: NightscoutFetching {
    var glucoseResult: Result<GlucoseReading, NightscoutError> = .failure(.noData)
    var deviceStatusResult: Result<DeviceStatus, NightscoutError> = .failure(.noData)
    var sensorStartResult: Result<Date, NightscoutError> = .failure(.noData)
    var podStartResult: Result<Date, NightscoutError> = .failure(.noData)

    /// Each completion is dispatched to its own background queue with a small, different
    /// delay, so a real test run genuinely exercises concurrent completions racing to write
    /// into the same shared result — not just four synchronous, same-thread callbacks that
    /// would never surface a data race even if the implementation had one.
    func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { completion(self.glucoseResult) }
    }
    func fetchRecentCarbs(completion: @escaping (Result<[TreatmentReading], NightscoutError>) -> Void) {
        completion(.failure(.noData))
    }
    func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        completion(.failure(.noData))
    }
    func fetchDeviceStatus(completion: @escaping (Result<DeviceStatus, NightscoutError>) -> Void) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { completion(self.deviceStatusResult) }
    }
    func fetchSensorStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { completion(self.sensorStartResult) }
    }
    func fetchPodStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.005) { completion(self.podStartResult) }
    }
}

final class SummaryFetcherTests: XCTestCase {
    func testFetchShortCollectsGlucoseAndDeviceStatus() {
        let nightscout = SlowFakeNightscoutFetching()
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: Date()))
        nightscout.deviceStatusResult = .success(DeviceStatus(iob: 0.5, iobDate: Date(), cob: 10, cobDate: Date(), predictedValues: [150, 160]))

        let expectation = expectation(description: "short fetch completes")
        SummaryFetcher.fetchShort(nightscout: nightscout) { fetch in
            guard case .success(let glucose)? = fetch.glucose else {
                XCTFail("Expected glucose success"); return
            }
            XCTAssertEqual(glucose.mgdl, 118)
            guard case .success(let status)? = fetch.deviceStatus else {
                XCTFail("Expected device status success"); return
            }
            XCTAssertEqual(status.iob, 0.5)
            XCTAssertNil(fetch.sensorStartDate, "Short summary should not fetch sensor start date")
            XCTAssertNil(fetch.podStartDate, "Short summary should not fetch pod start date")
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchFullCollectsAllFourResults() {
        let nightscout = SlowFakeNightscoutFetching()
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: Date()))
        nightscout.deviceStatusResult = .success(DeviceStatus(iob: 0.5, iobDate: Date(), cob: 10, cobDate: Date(), predictedValues: [150, 160]))
        nightscout.sensorStartResult = .success(Date(timeIntervalSince1970: 1000))
        nightscout.podStartResult = .success(Date(timeIntervalSince1970: 2000))

        let expectation = expectation(description: "full fetch completes")
        SummaryFetcher.fetchFull(nightscout: nightscout) { fetch in
            XCTAssertNotNil(fetch.glucose)
            XCTAssertNotNil(fetch.deviceStatus)
            guard case .success(let sensorDate)? = fetch.sensorStartDate else {
                XCTFail("Expected sensor start date success"); return
            }
            XCTAssertEqual(sensorDate, Date(timeIntervalSince1970: 1000))
            guard case .success(let podDate)? = fetch.podStartDate else {
                XCTFail("Expected pod start date success"); return
            }
            XCTAssertEqual(podDate, Date(timeIntervalSince1970: 2000))
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchFullCapturesIndividualFailuresWithoutFailingOthers() {
        let nightscout = SlowFakeNightscoutFetching()
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: Date()))
        nightscout.deviceStatusResult = .failure(.network("timed out"))
        nightscout.sensorStartResult = .success(Date(timeIntervalSince1970: 1000))
        nightscout.podStartResult = .failure(.noData)

        let expectation = expectation(description: "full fetch completes with mixed results")
        SummaryFetcher.fetchFull(nightscout: nightscout) { fetch in
            guard case .success? = fetch.glucose else { XCTFail("Expected glucose success"); return }
            guard case .failure(.network)? = fetch.deviceStatus else { XCTFail("Expected device status network failure"); return }
            guard case .success? = fetch.sensorStartDate else { XCTFail("Expected sensor start success"); return }
            guard case .failure(.noData)? = fetch.podStartDate else { XCTFail("Expected pod start noData failure"); return }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }
}
