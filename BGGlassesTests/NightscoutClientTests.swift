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
        client.fetchLatestCarbs { _ in expectation.fulfill() }
        wait(for: [expectation], timeout: 1)

        let urlString = capturedURL?.absoluteString ?? ""
        XCTAssertTrue(urlString.hasPrefix("https://example-nightscout.example.com/api/v1/treatments.json?"), urlString)
    }

    func testFetchLatestCarbsSuccess() {
        let json = """
        [{"carbs": 45, "insulin": 3.2, "created_at": "2026-08-21T09:30:00.000Z"}]
        """.data(using: .utf8)!
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json, nil)
        }
        let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
        let expectation = expectation(description: "fetch carbs")
        client.fetchLatestCarbs { result in
            switch result {
            case .success(let reading):
                XCTAssertEqual(reading.amount, 45)
            case .failure(let error):
                XCTFail("Expected success, got \(error)")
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
}
