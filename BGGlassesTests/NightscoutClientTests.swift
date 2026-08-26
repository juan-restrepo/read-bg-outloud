import XCTest
@testable import BGGlasses

final class NightscoutClientTests: XCTestCase {
    func testFetchLatestGlucoseSuccess() {
        let json = """
        [{"sgv": 118, "date": 1755781800000}]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(
            baseURL: URL(string: "https://example-nightscout.example.com")!,
            apiToken: "abc123",
            session: MockURLProtocol.makeSession()
        )
        let expectation = expectation(description: "fetch glucose")
        client.fetchLatestGlucose { result in
            switch result {
            case .success(let reading):
                XCTAssertEqual(reading.mgdl, 118)
                XCTAssertEqual(reading.date.timeIntervalSince1970, 1755781800.0)
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchLatestGlucoseNoData() {
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, "[]".data(using: .utf8)!, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "no data")
        client.fetchLatestGlucose { result in
            guard case .failure(.noData) = result else {
                XCTFail("Expected .noData, got \(result)")
                return
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchLatestGlucoseNetworkErrorMapsToNetworkCase() {
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 0, httpVersion: nil, headerFields: nil)!
            return (response, nil, URLError(.timedOut))
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "network error")
        client.fetchLatestGlucose { result in
            guard case .failure(.network) = result else {
                XCTFail("Expected .network error, got \(result)")
                return
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testRequestTimeoutIsFifteenSeconds() {
        var capturedTimeout: TimeInterval?
        MockURLProtocol.requestHandler = { request in
            capturedTimeout = request.timeoutInterval
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, "[]".data(using: .utf8)!, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "timeout captured")
        client.fetchLatestGlucose { _ in expectation.fulfill() }
        wait(for: [expectation], timeout: 1)
        XCTAssertEqual(capturedTimeout, 15)
    }

    // MARK: - Fix 6 (I6): base URL normalization

    func testTrailingSlashInBaseURLDoesNotProduceDoubleSlash() {
        var capturedURL: URL?
        MockURLProtocol.requestHandler = { request in
            capturedURL = request.url
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, "[]".data(using: .utf8)!, nil)
        }
        let client = NightscoutClient(
            baseURL: URL(string: "https://example-nightscout.example.com/")!,
            apiToken: "abc123",
            session: MockURLProtocol.makeSession()
        )
        let expectation = expectation(description: "request captured")
        client.fetchLatestGlucose { _ in expectation.fulfill() }
        wait(for: [expectation], timeout: 1)

        let urlString = capturedURL?.absoluteString ?? ""
        XCTAssertFalse(urlString.contains("com//api/"), "Unexpected double slash in \(urlString)")
        XCTAssertTrue(urlString.hasPrefix("https://example-nightscout.example.com/api/v1/entries.json?"), urlString)
    }

    func testTrailingSlashesOnTreatmentsAreAlsoNormalized() {
        var capturedURL: URL?
        MockURLProtocol.requestHandler = { request in
            capturedURL = request.url
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, "[]".data(using: .utf8)!, nil)
        }
        let client = NightscoutClient(
            baseURL: URL(string: "https://example-nightscout.example.com///")!,
            apiToken: "abc123",
            session: MockURLProtocol.makeSession()
        )
        let expectation = expectation(description: "request captured")
        client.fetchRecentCarbs { _ in expectation.fulfill() }
        wait(for: [expectation], timeout: 1)

        let urlString = capturedURL?.absoluteString ?? ""
        XCTAssertTrue(urlString.hasPrefix("https://example-nightscout.example.com/api/v1/treatments.json?"), urlString)
    }

    func testFetchRecentCarbsSuccess() {
        let json = """
        [{"carbs": 45, "insulin": 3.2, "created_at": "2026-08-21T09:30:00.000Z"}]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "fetch carbs")
        client.fetchRecentCarbs { result in
            switch result {
            case .success(let readings):
                XCTAssertEqual(readings.count, 1)
                XCTAssertEqual(readings[0].amount, 45)
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchRecentCarbsRequestsCountOfTen() {
        var capturedURL: URL?
        MockURLProtocol.requestHandler = { request in
            capturedURL = request.url
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, "[]".data(using: .utf8)!, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "request captured")
        client.fetchRecentCarbs { _ in expectation.fulfill() }
        wait(for: [expectation], timeout: 1)

        XCTAssertTrue((capturedURL?.absoluteString ?? "").contains("count=10"))
    }

    func testFetchRecentCarbsReturnsMultipleEntriesMostRecentFirst() {
        let json = """
        [
            {"carbs": 15, "created_at": "2026-08-21T09:35:00.000Z"},
            {"carbs": 45, "created_at": "2026-08-21T09:30:00.000Z"}
        ]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "fetch multiple carbs")
        client.fetchRecentCarbs { result in
            switch result {
            case .success(let readings):
                XCTAssertEqual(readings.map(\.amount), [15, 45])
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchRecentCarbsSkipsEntriesMissingCarbsOrAnUnparseableDate() {
        let json = """
        [
            {"carbs": 15, "created_at": "2026-08-21T09:35:00.000Z"},
            {"insulin": 3.2, "created_at": "2026-08-21T09:32:00.000Z"},
            {"carbs": 45, "created_at": "not-a-date"},
            {"carbs": 20, "created_at": "2026-08-21T09:30:00.000Z"}
        ]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "fetch carbs skipping malformed entries")
        client.fetchRecentCarbs { result in
            switch result {
            case .success(let readings):
                XCTAssertEqual(readings.map(\.amount), [15, 20])
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchRecentCarbsNoData() {
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, "[]".data(using: .utf8)!, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "no carbs data")
        client.fetchRecentCarbs { result in
            guard case .failure(.noData) = result else {
                XCTFail("Expected .noData, got \(result)")
                return
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchLatestInsulinSuccess() {
        let json = """
        [{"carbs": 45, "insulin": 3.2, "created_at": "2026-08-21T09:30:00.000Z"}]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "fetch insulin")
        client.fetchLatestInsulin { result in
            switch result {
            case .success(let reading):
                XCTAssertEqual(reading.amount, 3.2)
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchDeviceStatusSuccess() {
        let json = """
        [{"loop":{"iob":{"iob":0.75,"timestamp":"2026-08-26T18:55:00Z"},"cob":{"cob":12,"timestamp":"2026-08-26T18:50:00Z"},"predicted":{"values":[174,190,209]}}}]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "fetch device status")
        client.fetchDeviceStatus { result in
            switch result {
            case .success(let status):
                XCTAssertEqual(status.iob, 0.75)
                XCTAssertEqual(status.cob, 12)
                XCTAssertEqual(status.predictedValues, [174, 190, 209])
                XCTAssertNotNil(status.iobDate)
                XCTAssertNotNil(status.cobDate)
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchDeviceStatusParsesTimestampsWithoutFractionalSeconds() {
        // Real devicestatus timestamps look like "2026-08-26T18:55:00Z" — no ".000" —
        // unlike treatments' created_at, which always includes fractional seconds.
        let json = """
        [{"loop":{"iob":{"iob":0.75,"timestamp":"2026-08-26T18:55:00Z"}}}]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "parses timestamp without fractional seconds")
        client.fetchDeviceStatus { result in
            switch result {
            case .success(let status):
                var components = DateComponents()
                components.year = 2026; components.month = 8; components.day = 26
                components.hour = 18; components.minute = 55; components.second = 0
                components.timeZone = TimeZone(identifier: "UTC")
                let expected = Calendar(identifier: .gregorian).date(from: components)!
                XCTAssertEqual(status.iobDate, expected)
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchDeviceStatusMissingLoopFieldIsNoData() {
        let json = "[{}]".data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "missing loop field")
        client.fetchDeviceStatus { result in
            guard case .failure(.noData) = result else {
                XCTFail("Expected .noData, got \(result)")
                return
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }

    func testFetchDeviceStatusPartiallyPopulatedLoopFieldStillSucceeds() {
        // iob present, cob and predicted missing — should still succeed with nils for the rest.
        let json = """
        [{"loop":{"iob":{"iob":0.5,"timestamp":"2026-08-26T18:55:00Z"}}}]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "partial loop field")
        client.fetchDeviceStatus { result in
            switch result {
            case .success(let status):
                XCTAssertEqual(status.iob, 0.5)
                XCTAssertNil(status.cob)
                XCTAssertNil(status.predictedValues)
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
    }
}
