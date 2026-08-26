# Device Status Metrics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add six new voice-queryable metrics (insulin-on-board, carbs-on-board, sensor age, pod age, plus short/full composite summaries) to the existing BGGlasses app.

**Architecture:** Extends the existing four components (`NightscoutClient`, `QueryDispatcher`, `ResponseFormatter`, `VoiceSession`) rather than adding new subsystems, plus one genuinely new piece — `SummaryFetcher`, a small type that coordinates concurrent multi-endpoint fetches for the two summary commands.

**Tech Stack:** Swift 5.9, Foundation (`URLSession`, `DispatchGroup`), XCTest.

**Spec:** `docs/superpowers/specs/2026-08-26-device-status-metrics-design.md`

## Global Constraints

- iOS deployment target: `17.0`. Bundle ID: `com.8349MF4Y3L.BGGlasses`. Xcode scheme: `BGGlasses`. Swift version: `5.9`. (Unchanged from the original app.)
- Local development and unit tests: Xcode 15.4 + iOS 17 Simulator, run directly via `xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'`.
- This project's `project.yml` uses whole-directory `sources: path:` entries — **any task that adds a new file must re-run `xcodegen generate` and pin `objectVersion` back to `51`** before committing (xcodegen 2.46.0 defaults to `77`, which this sandbox's local Xcode 15.4 cannot open). Verify new files are registered: `grep -c "YourNewFile.swift" BGGlasses.xcodeproj/project.pbxproj` should be > 0. Tasks that only modify existing files do not need this.
- IOB rounds to 2 decimals; COB, eventual BG, and predicted min/max round to whole numbers (matching the existing glucose display convention of whole `Int` values).
- The existing 20-minute glucose staleness threshold (`VoiceSession.glucoseStalenessThreshold`) is reused for IOB and COB (via their own `devicestatus` timestamps) — both are "is Loop actively running" signals the same way a glucose reading is. SAGE and CAGE have no staleness check — they're historical lookups, not live readings.
- SAGE and CAGE queries against `/api/v1/treatments.json` must always include an explicit `find[created_at][$gte]`/`[$lte]` date range (60 days back from now). Nightscout's `/treatments` API silently defaults to only the last 2 days when no date range is given — confirmed against Nightscout's own documentation and reproduced live against a real instance, where a genuine, correctly-spelled `"Sensor Start"` treatment was invisible to `find[eventType]=Sensor Start&count=1` alone purely because it was 4+ days old.
- `QueryDispatcher` matches keywords via substring `.contains()`. "insulin on board" contains "insulin"; "carbs on board" contains "carbs". The keyword table's scan order must check the longer, more specific phrases first, or saying "insulin on board" would incorrectly match the existing "insulin" entry.
- Devicestatus timestamps (`loop.iob.timestamp`, `loop.cob.timestamp`) do **not** include fractional seconds (`"2026-08-26T18:55:00Z"`), unlike treatments' `created_at`, which always does (`"2026-08-21T09:30:00.000Z"`) — confirmed against a real devicestatus sample. Both formats must parse correctly.
- No IAGE (insulin/reservoir age) and no standalone "eventual BG" query — both explicitly out of scope per the spec.

---

### Task 1: NightscoutClient — device status (IOB, COB, predicted values)

**Files:**
- Modify: `BGGlasses/NightscoutClient.swift`
- Test: `BGGlassesTests/NightscoutClientTests.swift`

**Interfaces:**
- Produces: `struct DeviceStatus { let iob: Double?; let iobDate: Date?; let cob: Double?; let cobDate: Date?; let predictedValues: [Double]? }`, `NightscoutFetching.fetchDeviceStatus(completion: @escaping (Result<DeviceStatus, NightscoutError>) -> Void)`, and a renamed/generalized date parser `NightscoutClient.parseISO8601(_:) -> Date?` (private, but its existence changes how the *existing* `fetchRecentCarbs`/`fetchTreatment` methods parse dates — see Step 3).
- Later tasks (Task 5's `SummaryFetcher`, Task 6/7) consume `fetchDeviceStatus` and `DeviceStatus`.

- [ ] **Step 1: Write the failing tests**

```swift
// Append to BGGlassesTests/NightscoutClientTests.swift, inside the class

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
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `value of type 'NightscoutClient' has no member 'fetchDeviceStatus'`.

- [ ] **Step 3: Implement.** Add these types near the top of `BGGlasses/NightscoutClient.swift` (alongside the existing `GlucoseEntryDTO`/`TreatmentDTO`):

```swift
struct DeviceStatus {
    let iob: Double?
    let iobDate: Date?
    let cob: Double?
    let cobDate: Date?
    let predictedValues: [Double]?
}

private struct DeviceStatusDTO: Decodable {
    let loop: LoopDTO?
}

private struct LoopDTO: Decodable {
    let iob: IOBDTO?
    let cob: COBDTO?
    let predicted: PredictedDTO?
}

private struct IOBDTO: Decodable {
    let iob: Double
    let timestamp: String
}

private struct COBDTO: Decodable {
    let cob: Double
    let timestamp: String
}

private struct PredictedDTO: Decodable {
    let values: [Double]
}
```

Add `fetchDeviceStatus` to the `NightscoutFetching` protocol:

```swift
func fetchDeviceStatus(completion: @escaping (Result<DeviceStatus, NightscoutError>) -> Void)
```

Add the method to `NightscoutClient`:

```swift
/// One request serves IOB, COB, and Loop's predicted-BG forecast (eventual/predicted
/// range) — they all live in the same devicestatus document and represent the same
/// moment in Loop's cycle, so this is one fetch rather than three.
func fetchDeviceStatus(completion: @escaping (Result<DeviceStatus, NightscoutError>) -> Void) {
    let query = "count=1&token=\(encodedToken)"
    performRequest(path: "/api/v1/devicestatus.json", query: query) { (result: Result<[DeviceStatusDTO], NightscoutError>) in
        switch result {
        case .success(let statuses):
            guard let loop = statuses.first?.loop else {
                completion(.failure(.noData))
                return
            }
            let status = DeviceStatus(
                iob: loop.iob?.iob,
                iobDate: loop.iob.flatMap { Self.parseISO8601($0.timestamp) },
                cob: loop.cob?.cob,
                cobDate: loop.cob.flatMap { Self.parseISO8601($0.timestamp) },
                predictedValues: loop.predicted?.values
            )
            completion(.success(status))
        case .failure(let error):
            completion(.failure(error))
        }
    }
}
```

Replace the existing single `isoFormatter` with two formatters plus a parsing helper that tries both (devicestatus timestamps lack fractional seconds; treatments' `created_at` always has them):

```swift
private static let isoFormatterWithFractionalSeconds: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

private static let isoFormatterWithoutFractionalSeconds: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter
}()

/// Nightscout's timestamp formats aren't consistent across endpoints: treatments'
/// `created_at` includes fractional seconds ("...T09:30:00.000Z"), but devicestatus's
/// `loop.iob.timestamp`/`loop.cob.timestamp` don't ("...T18:55:00Z") — confirmed against
/// a real devicestatus sample. Try the stricter format first, then the more lenient one,
/// rather than picking one and silently failing to parse the other endpoint's dates.
private static func parseISO8601(_ string: String) -> Date? {
    isoFormatterWithFractionalSeconds.date(from: string) ?? isoFormatterWithoutFractionalSeconds.date(from: string)
}
```

**Update the two existing call sites** that used the old `isoFormatter` name — in `fetchRecentCarbs`, change `Self.isoFormatter.date(from: dto.created_at)` to `Self.parseISO8601(dto.created_at)`; in `fetchTreatment`, change `Self.isoFormatter.date(from: first.created_at)` to `Self.parseISO8601(first.created_at)`.

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`, including the two pre-existing carbs/insulin date-parsing tests still passing (confirms the `isoFormatter` rename didn't break them).

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/NightscoutClient.swift BGGlassesTests/NightscoutClientTests.swift
git commit -m "Add fetchDeviceStatus for IOB/COB/predicted-BG, fix dual ISO8601 timestamp formats"
```

---

### Task 2: NightscoutClient — sensor and pod start dates (SAGE/CAGE)

**Files:**
- Modify: `BGGlasses/NightscoutClient.swift`
- Test: `BGGlassesTests/NightscoutClientTests.swift`

**Interfaces:**
- Consumes: `Self.parseISO8601(_:)`, `Self.isoFormatterWithFractionalSeconds` (Task 1).
- Produces: `NightscoutFetching.fetchSensorStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void)`, `fetchPodStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void)`. A new `now: () -> Date` injection point on `NightscoutClient.init` (default `Date.init`), needed so these queries' 60-day lookback window is computed from an injectable clock rather than the real wall clock, for deterministic tests.
- Later tasks (`SummaryFetcher` in Task 5) consume both new fetch methods.

- [ ] **Step 1: Write the failing tests**

```swift
// Append to BGGlassesTests/NightscoutClientTests.swift, inside the class

func testFetchSensorStartDateSuccess() {
    let json = """
    [{"eventType":"Sensor Start","created_at":"2026-08-22T17:32:46.000Z"}]
    """.data(using: .utf8)!
    MockURLProtocol.requestHandler = { request in
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (response, json, nil)
    }
    let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
    let expectation = expectation(description: "fetch sensor start date")
    client.fetchSensorStartDate { result in
        switch result {
        case .success(let date):
            var components = DateComponents()
            components.year = 2026; components.month = 8; components.day = 22
            components.hour = 17; components.minute = 32; components.second = 46
            components.timeZone = TimeZone(identifier: "UTC")
            let expected = Calendar(identifier: .gregorian).date(from: components)!
            XCTAssertEqual(date, expected)
        case .failure(let error):
            XCTFail("Expected success, got \(error)")
        }
        expectation.fulfill()
    }
    wait(for: [expectation], timeout: 1)
}

func testFetchSensorStartDateEncodesEventTypeSpaceAndIncludesDateRange() {
    var capturedURL: URL?
    MockURLProtocol.requestHandler = { request in
        capturedURL = request.url
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (response, "[]".data(using: .utf8)!, nil)
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let client = NightscoutClient(
        baseURL: URL(string: "https://example-nightscout.example.com")!,
        apiToken: "abc123",
        session: MockURLProtocol.makeSession(),
        now: { now }
    )
    let expectation = expectation(description: "request captured")
    client.fetchSensorStartDate { _ in expectation.fulfill() }
    wait(for: [expectation], timeout: 1)

    let urlString = capturedURL?.absoluteString ?? ""
    XCTAssertTrue(urlString.contains("Sensor%20Start"), "Expected the space in the eventType to be percent-encoded: \(urlString)")
    XCTAssertTrue(urlString.contains("find[created_at][$gte]="), urlString)
    XCTAssertTrue(urlString.contains("find[created_at][$lte]="), urlString)

    // The $gte bound should be 60 days before the injected "now".
    let sixtyDaysAgo = now.addingTimeInterval(-60 * 24 * 60 * 60)
    let expectedGte = ISO8601DateFormatter().apply {
        $0.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }.string(from: sixtyDaysAgo)
    XCTAssertTrue(urlString.contains(expectedGte), "Expected \(expectedGte) in \(urlString)")
}

func testFetchPodStartDateUsesSiteChangeEventType() {
    var capturedURL: URL?
    MockURLProtocol.requestHandler = { request in
        capturedURL = request.url
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (response, "[]".data(using: .utf8)!, nil)
    }
    let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
    let expectation = expectation(description: "request captured")
    client.fetchPodStartDate { _ in expectation.fulfill() }
    wait(for: [expectation], timeout: 1)

    let urlString = capturedURL?.absoluteString ?? ""
    XCTAssertTrue(urlString.contains("Site%20Change"), urlString)
}

func testFetchSensorStartDateNoData() {
    MockURLProtocol.requestHandler = { request in
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (response, "[]".data(using: .utf8)!, nil)
    }
    let client = NightscoutClient(baseURL: URL(string: "https://example-nightscout.example.com")!, apiToken: "abc123", session: MockURLProtocol.makeSession())
    let expectation = expectation(description: "no sensor start data")
    client.fetchSensorStartDate { result in
        guard case .failure(.noData) = result else {
            XCTFail("Expected .noData, got \(result)")
            return
        }
        expectation.fulfill()
    }
    wait(for: [expectation], timeout: 1)
}
```

The `testFetchSensorStartDateEncodesEventTypeSpaceAndIncludesDateRange` test uses a small local `apply` helper for inline configuration — add this once, near the top of `NightscoutClientTests.swift` (outside the test class, at file scope):

```swift
private extension ISO8601DateFormatter {
    func apply(_ configure: (ISO8601DateFormatter) -> Void) -> ISO8601DateFormatter {
        configure(self)
        return self
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `value of type 'NightscoutClient' has no member 'fetchSensorStartDate'`.

- [ ] **Step 3: Implement.** Add a `now` parameter to `NightscoutClient.init` (default `Date.init`, matching the same pattern `VoiceSession` already uses):

```swift
final class NightscoutClient: NightscoutFetching {
    private let baseURLString: String
    private let apiToken: String
    private let session: URLSession
    private let timeout: TimeInterval
    private let now: () -> Date

    init(baseURL: URL, apiToken: String, session: URLSession = .shared, timeout: TimeInterval = 15, now: @escaping () -> Date = Date.init) {
        self.baseURLString = Self.normalized(baseURL)
        self.apiToken = apiToken
        self.session = session
        self.timeout = timeout
        self.now = now
    }
    // ... rest of the class unchanged above this point
```

Add the two new protocol methods to `NightscoutFetching`:

```swift
func fetchSensorStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void)
func fetchPodStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void)
```

Add the implementation (place near `fetchTreatment`):

```swift
func fetchSensorStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
    fetchTreatmentDate(eventType: "Sensor Start", completion: completion)
}

func fetchPodStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
    fetchTreatmentDate(eventType: "Site Change", completion: completion)
}

/// Nightscout's /treatments API defaults to only the last 2 days when no explicit date
/// range is given — confirmed against Nightscout's own documentation and reproduced live:
/// a genuine "Sensor Start" treatment, spelled exactly as expected, was invisible to
/// `find[eventType]=Sensor Start&count=1` alone purely because it was 4+ days old. An
/// explicit 60-day lookback comfortably covers both a sensor's ~10-day life and a pod's
/// ~3-day life even if a change is running late.
private func fetchTreatmentDate(eventType: String, completion: @escaping (Result<Date, NightscoutError>) -> Void) {
    let currentDate = now()
    let sixtyDaysAgo = currentDate.addingTimeInterval(-60 * 24 * 60 * 60)
    let encodedEventType = eventType.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowedCharacters) ?? eventType
    let gte = Self.isoFormatterWithFractionalSeconds.string(from: sixtyDaysAgo)
    let lte = Self.isoFormatterWithFractionalSeconds.string(from: currentDate)
    let query = "find[eventType]=\(encodedEventType)&find[created_at][$gte]=\(gte)&find[created_at][$lte]=\(lte)&count=1&token=\(encodedToken)"
    performRequest(path: "/api/v1/treatments.json", query: query) { (result: Result<[TreatmentDTO], NightscoutError>) in
        switch result {
        case .success(let treatments):
            guard let first = treatments.first, let date = Self.parseISO8601(first.created_at) else {
                completion(.failure(.noData))
                return
            }
            completion(.success(date))
        case .failure(let error):
            completion(.failure(error))
        }
    }
}
```

`TreatmentDTO` doesn't currently have an `eventType` field, but it doesn't need one — `fetchTreatmentDate` only reads `created_at` from the decoded results, and `TreatmentDTO`'s `carbs`/`insulin` fields are already optional, so decoding a `"Sensor Start"`/`"Site Change"` treatment (which has neither) against the existing `TreatmentDTO` shape works fine as-is.

Rename `tokenAllowedCharacters` to `queryValueAllowedCharacters` (it's no longer token-specific — eventType values need the same delimiter-safe encoding) and update the one existing use site (`encodedToken`):

```swift
private static let queryValueAllowedCharacters: CharacterSet = {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&=+;?")
    return allowed
}()

private var encodedToken: String {
    apiToken.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowedCharacters) ?? apiToken
}
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/NightscoutClient.swift BGGlassesTests/NightscoutClientTests.swift
git commit -m "Add fetchSensorStartDate/fetchPodStartDate with explicit 60-day lookback"
```

---

### Task 3: QueryDispatcher — six new keywords, with the substring-collision fix

**Files:**
- Modify: `BGGlasses/QueryDispatcher.swift`
- Test: `BGGlassesTests/QueryDispatcherTests.swift`

**Interfaces:**
- Produces: `QueryType` gains six new cases: `.iob`, `.cob`, `.sensorAge`, `.podAge`, `.shortSummary`, `.fullSummary`.
- Later tasks (`VoiceSession` in Task 7) consume all nine `QueryType` cases.

- [ ] **Step 1: Write the failing tests**

```swift
// Append to BGGlassesTests/QueryDispatcherTests.swift, inside the class

func testInsulinOnBoardDoesNotMatchThePlainInsulinKeyword() {
    let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
    var recognized: [QueryType] = []
    dispatcher.onQueryRecognized = { recognized.append($0) }

    dispatcher.processTranscript("hey julian insulin on board", now: Date(timeIntervalSince1970: 0))

    XCTAssertEqual(recognized, [.iob])
}

func testCarbsOnBoardDoesNotMatchThePlainCarbsKeyword() {
    let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
    var recognized: [QueryType] = []
    dispatcher.onQueryRecognized = { recognized.append($0) }

    dispatcher.processTranscript("hey julian carbs on board", now: Date(timeIntervalSince1970: 0))

    XCTAssertEqual(recognized, [.cob])
}

func testSensorAgeAndPodAgeKeywordsDispatchCorrectTypes() {
    let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
    var recognized: [QueryType] = []
    dispatcher.onQueryRecognized = { recognized.append($0) }

    let t0 = Date(timeIntervalSince1970: 0)
    dispatcher.processTranscript("hey julian sensor age", now: t0)
    dispatcher.processTranscript("hey julian", now: t0.addingTimeInterval(10))
    dispatcher.processTranscript("hey julian pod age", now: t0.addingTimeInterval(11))

    XCTAssertEqual(recognized, [.sensorAge, .podAge])
}

func testShortAndFullSummaryKeywordsDispatchCorrectTypes() {
    let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
    var recognized: [QueryType] = []
    dispatcher.onQueryRecognized = { recognized.append($0) }

    let t0 = Date(timeIntervalSince1970: 0)
    dispatcher.processTranscript("hey julian short summary", now: t0)
    dispatcher.processTranscript("hey julian", now: t0.addingTimeInterval(10))
    dispatcher.processTranscript("hey julian full summary", now: t0.addingTimeInterval(11))

    XCTAssertEqual(recognized, [.shortSummary, .fullSummary])
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `type 'QueryType' has no member 'iob'`.

- [ ] **Step 3: Implement.** Add the six new cases to `QueryType`:

```swift
enum QueryType: Equatable {
    case glucose
    case carbs
    case insulin
    case iob
    case cob
    case sensorAge
    case podAge
    case shortSummary
    case fullSummary
}
```

Replace the `keywords` array — the two "on board" phrases must come before their shorter substrings ("insulin"/"carbs"):

```swift
private static let keywords: [(phrase: String, type: QueryType)] = [
    ("insulin on board", .iob),
    ("carbs on board", .cob),
    ("blood sugar", .glucose),
    ("carbs", .carbs),
    ("insulin", .insulin),
    ("sensor age", .sensorAge),
    ("pod age", .podAge),
    ("short summary", .shortSummary),
    ("full summary", .fullSummary)
]
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`, including all pre-existing `QueryDispatcherTests` (glucose/carbs/insulin dispatch, window expiry, case-insensitivity) still passing unchanged.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/QueryDispatcher.swift BGGlassesTests/QueryDispatcherTests.swift
git commit -m "Add IOB/COB/SAGE/CAGE/summary query types with substring-collision-safe keyword order"
```

---

### Task 4: ResponseFormatter — IOB, COB, SAGE, CAGE phrasing

**Files:**
- Modify: `BGGlasses/ResponseFormatter.swift`
- Test: `BGGlassesTests/ResponseFormatterTests.swift`

**Interfaces:**
- Consumes: `TreatmentReading` (Task 1's `NightscoutClient.swift`, unchanged shape).
- Produces: `ResponseFormatter.format(iob: TreatmentReading, now: Date) -> String`, `format(cob: TreatmentReading, now: Date) -> String`, `format(sensorAge: Date, now: Date) -> String`, `format(podAge: Date, now: Date) -> String`.
- Later tasks (`VoiceSession` in Task 7) consume all four. Task 6 reuses the new private `hoursAndMinutesDescription`/`daysAndHoursDescription` helpers this task introduces.

- [ ] **Step 1: Write the failing tests**

```swift
// Append to BGGlassesTests/ResponseFormatterTests.swift, inside the class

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
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `type 'ResponseFormatter' has no member 'format'` (for the `iob:`/`cob:`/`sensorAge:`/`podAge:` overloads).

- [ ] **Step 3: Implement.** Add the four new public functions:

```swift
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
```

Replace the existing private `timeDescription` to share its hour/minute composition with the new `hoursAndMinutesDescription` helper (behavior-preserving — same computation, just factored out), and add the two new helpers plus two new rounding helpers:

```swift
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

private static func formatIOBAmount(_ amount: Double) -> String {
    String(format: "%.2f", amount)
}

private static func formatWholeNumber(_ amount: Double) -> String {
    String(Int(amount.rounded()))
}
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`, including all pre-existing `ResponseFormatterTests` (glucose/carbs/insulin phrasing, the hour-boundary tests from the original time-formatting work) still passing unchanged — confirms the `timeDescription` refactor didn't change its output.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/ResponseFormatter.swift BGGlassesTests/ResponseFormatterTests.swift
git commit -m "Add IOB/COB/sensor-age/pod-age response formatting"
```

---

### Task 5: SummaryFetcher — concurrent multi-endpoint fetch

**Files:**
- Create: `BGGlasses/SummaryFetcher.swift`
- Test: `BGGlassesTests/SummaryFetcherTests.swift`

**Interfaces:**
- Consumes: `NightscoutFetching` (Tasks 1-2's expanded protocol), `GlucoseReading`, `DeviceStatus`, `NightscoutError` (all from `NightscoutClient.swift`).
- Produces: `struct RawSummaryFetch { var glucose: Result<GlucoseReading, NightscoutError>?; var deviceStatus: Result<DeviceStatus, NightscoutError>?; var sensorStartDate: Result<Date, NightscoutError>?; var podStartDate: Result<Date, NightscoutError>? }`, `enum SummaryFetcher { static func fetchShort(nightscout: NightscoutFetching, completion: @escaping (RawSummaryFetch) -> Void); static func fetchFull(nightscout: NightscoutFetching, completion: @escaping (RawSummaryFetch) -> Void) }`.
- Later tasks (`VoiceSession` in Task 7) consume `fetchShort`/`fetchFull`/`RawSummaryFetch`.

- [ ] **Step 1: Write the failing tests**

```swift
// BGGlassesTests/SummaryFetcherTests.swift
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
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `cannot find 'SummaryFetcher' in scope`.

- [ ] **Step 3: Implement**

```swift
// BGGlasses/SummaryFetcher.swift
import Foundation

struct RawSummaryFetch {
    var glucose: Result<GlucoseReading, NightscoutError>?
    var deviceStatus: Result<DeviceStatus, NightscoutError>?
    var sensorStartDate: Result<Date, NightscoutError>?
    var podStartDate: Result<Date, NightscoutError>?
}

enum SummaryFetcher {
    static func fetchShort(nightscout: NightscoutFetching, completion: @escaping (RawSummaryFetch) -> Void) {
        let sync = DispatchQueue(label: "SummaryFetcher.sync")
        var fetch = RawSummaryFetch()
        let group = DispatchGroup()

        group.enter()
        nightscout.fetchLatestGlucose { result in
            sync.sync { fetch.glucose = result }
            group.leave()
        }

        group.enter()
        nightscout.fetchDeviceStatus { result in
            sync.sync { fetch.deviceStatus = result }
            group.leave()
        }

        group.notify(queue: .main) { completion(fetch) }
    }

    static func fetchFull(nightscout: NightscoutFetching, completion: @escaping (RawSummaryFetch) -> Void) {
        let sync = DispatchQueue(label: "SummaryFetcher.sync")
        var fetch = RawSummaryFetch()
        let group = DispatchGroup()

        group.enter()
        nightscout.fetchLatestGlucose { result in
            sync.sync { fetch.glucose = result }
            group.leave()
        }

        group.enter()
        nightscout.fetchDeviceStatus { result in
            sync.sync { fetch.deviceStatus = result }
            group.leave()
        }

        group.enter()
        nightscout.fetchSensorStartDate { result in
            sync.sync { fetch.sensorStartDate = result }
            group.leave()
        }

        group.enter()
        nightscout.fetchPodStartDate { result in
            sync.sync { fetch.podStartDate = result }
            group.leave()
        }

        group.notify(queue: .main) { completion(fetch) }
    }
}
```

The dedicated serial `sync` queue is required, not optional: each `nightscout.fetch*` completion can fire on a different background queue, and multiple closures mutating different stored properties of the same `RawSummaryFetch` value concurrently is a data race (and can trip Swift's exclusivity enforcement at runtime) — routing every mutation through one serial queue eliminates that regardless of which thread each completion actually arrives on.

Since this is a new file, regenerate the Xcode project:

```bash
xcodegen generate
```

Check `project.pbxproj`'s `objectVersion` — if it's not `51`, fix it:

```bash
sed -i '' 's/objectVersion = 77;/objectVersion = 51;/' BGGlasses.xcodeproj/project.pbxproj
grep -c "SummaryFetcher.swift" BGGlasses.xcodeproj/project.pbxproj
```

Expected: the grep count is > 0.

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/SummaryFetcher.swift BGGlassesTests/SummaryFetcherTests.swift BGGlasses.xcodeproj
git commit -m "Add SummaryFetcher for concurrent short/full summary data collection"
```

---

### Task 6: ResponseFormatter — short and full summary phrasing

**Files:**
- Modify: `BGGlasses/ResponseFormatter.swift`
- Test: `BGGlassesTests/ResponseFormatterTests.swift`

**Interfaces:**
- Consumes: the existing private `joinedList(_:)` helper (already in `ResponseFormatter.swift`, used unchanged).
- Produces: `struct SummaryData { var glucose: Int?; var cob: Int?; var iob: Double?; var eventualBG: Int?; var sensorAge: Date?; var podAge: Date?; var predictedRange: (min: Int, max: Int)? }`, `ResponseFormatter.formatShortSummary(_ data: SummaryData, now: Date) -> String`, `formatFullSummary(_ data: SummaryData, now: Date) -> String`.
- Later tasks (`VoiceSession` in Task 7) construct `SummaryData` instances (resolving `RawSummaryFetch` + staleness into this already-resolved shape) and pass them to both formatting functions.

Each field in `SummaryData` is `nil` to mean "unavailable" — whether because the underlying fetch failed or (for `glucose`/`iob`/`cob`/`eventualBG`/`predictedRange`) because the data was stale. `sensorAge`/`podAge` have no staleness concept, so `nil` there means only "the fetch failed or found nothing."

- [ ] **Step 1: Write the failing tests**

```swift
// Append to BGGlassesTests/ResponseFormatterTests.swift, inside the class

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
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `cannot find type 'SummaryData' in scope`.

- [ ] **Step 3: Implement.** Add near the top of `ResponseFormatter.swift`, above the `enum ResponseFormatter`:

```swift
struct SummaryData {
    var glucose: Int? = nil
    var cob: Int? = nil
    var iob: Double? = nil
    var eventualBG: Int? = nil
    var sensorAge: Date? = nil
    var podAge: Date? = nil
    var predictedRange: (min: Int, max: Int)? = nil
}
```

Every property defaults to `nil` — this is required, not cosmetic: Task 7's `resolveSummaryData` constructs one via `SummaryData()` with no arguments and mutates fields one at a time, which only compiles if the synthesized memberwise initializer has default values for every parameter. The explicit-arguments form used in this task's own tests (`SummaryData(glucose: 118, cob: 12, ...)`) still works identically either way.

Add the two summary-formatting functions to `ResponseFormatter`:

```swift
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

private static func glucoseClause(_ glucose: Int?) -> String {
    guard let glucose = glucose else { return "couldn't check his blood sugar" }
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
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/ResponseFormatter.swift BGGlassesTests/ResponseFormatterTests.swift
git commit -m "Add short and full summary formatting with per-piece failure callouts"
```

---

### Task 7: VoiceSession — wire the six new query types

**Files:**
- Modify: `BGGlasses/VoiceSession.swift`
- Test: `BGGlassesTests/VoiceSessionTests.swift`

**Interfaces:**
- Consumes: `QueryType.iob/.cob/.sensorAge/.podAge/.shortSummary/.fullSummary` (Task 3), `NightscoutFetching.fetchDeviceStatus/.fetchSensorStartDate/.fetchPodStartDate` (Tasks 1-2), `ResponseFormatter.format(iob:)/.format(cob:)/.format(sensorAge:)/.format(podAge:)` (Task 4), `SummaryFetcher.fetchShort/.fetchFull` and `RawSummaryFetch` (Task 5), `ResponseFormatter.formatShortSummary/.formatFullSummary` and `SummaryData` (Task 6).

`FakeNightscoutFetching` (in `VoiceSessionTests.swift`) needs the three new protocol methods added so it keeps conforming to `NightscoutFetching`.

- [ ] **Step 1: Write the failing tests**

```swift
// In BGGlassesTests/VoiceSessionTests.swift, extend FakeNightscoutFetching with the three
// new stub properties/methods (add these inside the existing FakeNightscoutFetching class):

var deviceStatusResult: Result<DeviceStatus, NightscoutError> = .failure(.noData)
var sensorStartResult: Result<Date, NightscoutError> = .failure(.noData)
var podStartResult: Result<Date, NightscoutError> = .failure(.noData)

func fetchDeviceStatus(completion: @escaping (Result<DeviceStatus, NightscoutError>) -> Void) {
    completion(deviceStatusResult)
}
func fetchSensorStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
    completion(sensorStartResult)
}
func fetchPodStartDate(completion: @escaping (Result<Date, NightscoutError>) -> Void) {
    completion(podStartResult)
}
```

```swift
// Append to the VoiceSessionTests class

func testIOBQuerySpeaksFormattedReading() {
    let recognizer = FakeSpeechRecognizer()
    let nightscout = FakeNightscoutFetching()
    let now = Date(timeIntervalSince1970: 100_000)
    nightscout.deviceStatusResult = .success(DeviceStatus(iob: 0.75, iobDate: now.addingTimeInterval(-3 * 60), cob: nil, cobDate: nil, predictedValues: nil))
    let speaker = FakeSpeaker()
    let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

    try! session.start()
    recognizer.emit("hey julian insulin on board")

    XCTAssertEqual(speaker.spoken, ["Julian has 0.75 units of insulin on board, checked 3 minutes ago."])
}

func testIOBQueryStaleDeviceStatusSpeaksNoDataFallback() {
    let recognizer = FakeSpeechRecognizer()
    let nightscout = FakeNightscoutFetching()
    let now = Date(timeIntervalSince1970: 100_000)
    nightscout.deviceStatusResult = .success(DeviceStatus(iob: 0.75, iobDate: now.addingTimeInterval(-30 * 60), cob: nil, cobDate: nil, predictedValues: nil))
    let speaker = FakeSpeaker()
    let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

    try! session.start()
    recognizer.emit("hey julian insulin on board")

    XCTAssertEqual(speaker.spoken, ["No recent reading available."])
}

func testCOBQuerySpeaksFormattedReading() {
    let recognizer = FakeSpeechRecognizer()
    let nightscout = FakeNightscoutFetching()
    let now = Date(timeIntervalSince1970: 100_000)
    nightscout.deviceStatusResult = .success(DeviceStatus(iob: nil, iobDate: nil, cob: 12, cobDate: now.addingTimeInterval(-5 * 60), predictedValues: nil))
    let speaker = FakeSpeaker()
    let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

    try! session.start()
    recognizer.emit("hey julian carbs on board")

    XCTAssertEqual(speaker.spoken, ["Julian has 12 grams of carbs on board, checked 5 minutes ago."])
}

func testSensorAgeQuerySpeaksFormattedReading() {
    let recognizer = FakeSpeechRecognizer()
    let nightscout = FakeNightscoutFetching()
    let now = Date(timeIntervalSince1970: 100_000)
    nightscout.sensorStartResult = .success(now.addingTimeInterval(-(3 * 24 * 3600 + 2 * 3600)))
    let speaker = FakeSpeaker()
    let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

    try! session.start()
    recognizer.emit("hey julian sensor age")

    XCTAssertEqual(speaker.spoken, ["Julian's sensor has been on for 3 days and 2 hours."])
}

func testPodAgeQuerySpeaksFormattedReading() {
    let recognizer = FakeSpeechRecognizer()
    let nightscout = FakeNightscoutFetching()
    let now = Date(timeIntervalSince1970: 100_000)
    nightscout.podStartResult = .success(now.addingTimeInterval(-(17 * 3600 + 15 * 60)))
    let speaker = FakeSpeaker()
    let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

    try! session.start()
    recognizer.emit("hey julian pod age")

    XCTAssertEqual(speaker.spoken, ["Julian's pod has been on for 17 hours and 15 minutes."])
}

func testShortSummarySpeaksCombinedSentence() {
    let recognizer = FakeSpeechRecognizer()
    let nightscout = FakeNightscoutFetching()
    let now = Date(timeIntervalSince1970: 100_000)
    nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-6 * 60)))
    nightscout.deviceStatusResult = .success(DeviceStatus(
        iob: 0.75, iobDate: now.addingTimeInterval(-3 * 60),
        cob: 12, cobDate: now.addingTimeInterval(-5 * 60),
        predictedValues: [174, 190.02, 209.99, 145]
    ))
    let speaker = FakeSpeaker()
    let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

    try! session.start()
    recognizer.emit("hey julian short summary")

    XCTAssertEqual(
        speaker.spoken,
        ["Julian's blood sugar is 118, carbs on board 12 grams, insulin on board 0.75 units, and an eventual blood sugar of 145."]
    )
}

func testFullSummarySpeaksCombinedSentenceWithSageAndCage() {
    let recognizer = FakeSpeechRecognizer()
    let nightscout = FakeNightscoutFetching()
    let now = Date(timeIntervalSince1970: 100_000)
    nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-6 * 60)))
    nightscout.deviceStatusResult = .success(DeviceStatus(
        iob: 0.75, iobDate: now.addingTimeInterval(-3 * 60),
        cob: 12, cobDate: now.addingTimeInterval(-5 * 60),
        predictedValues: [174, 282, 190, 145]
    ))
    nightscout.sensorStartResult = .success(now.addingTimeInterval(-(3 * 24 * 3600 + 2 * 3600)))
    nightscout.podStartResult = .success(now.addingTimeInterval(-(17 * 3600 + 15 * 60)))
    let speaker = FakeSpeaker()
    let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

    try! session.start()
    recognizer.emit("hey julian full summary")

    XCTAssertEqual(
        speaker.spoken,
        ["Julian's blood sugar is 118, carbs on board 12 grams, insulin on board 0.75 units, his pod's been on for 17 hours and 15 minutes, his sensor's been on for 3 days and 2 hours, predicted to range between 174 and 282, and an eventual blood sugar of 145."]
    )
}

func testFullSummaryWithFailedDeviceStatusCallsOutMissingPieces() {
    let recognizer = FakeSpeechRecognizer()
    let nightscout = FakeNightscoutFetching()
    let now = Date(timeIntervalSince1970: 100_000)
    nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: now.addingTimeInterval(-6 * 60)))
    nightscout.deviceStatusResult = .failure(.network("timed out"))
    nightscout.sensorStartResult = .failure(.noData)
    nightscout.podStartResult = .success(now.addingTimeInterval(-(17 * 3600 + 15 * 60)))
    let speaker = FakeSpeaker()
    let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: nightscout, speaker: speaker, now: { now })

    try! session.start()
    recognizer.emit("hey julian full summary")

    XCTAssertEqual(
        speaker.spoken,
        ["Julian's blood sugar is 118, couldn't get his carbs on board, couldn't get his insulin on board, his pod's been on for 17 hours and 15 minutes, couldn't check when his sensor was changed, couldn't get his predicted range, and couldn't get his eventual blood sugar."]
    )
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure — `FakeNightscoutFetching` no longer conforms to `NightscoutFetching` until its three new methods are added (do that first, then the switch statement below), followed by `switch must be exhaustive` on `handle(_:)`'s `switch queryType` once `QueryType` gained its new cases back in Task 3.

- [ ] **Step 3: Implement.** Extend `handle(_:)`'s switch with the six new cases:

```swift
private func handle(_ queryType: QueryType) {
    restartRecognizer()

    switch queryType {
    case .glucose:
        nightscout.fetchLatestGlucose { [weak self] result in
            self?.speakGlucose(result)
        }
    case .carbs:
        nightscout.fetchRecentCarbs { [weak self] result in
            guard let self = self else { return }
            self.speakResult(result) { readings in
                ResponseFormatter.format(carbs: TreatmentClustering.recentCluster(from: readings), now: self.now())
            }
        }
    case .insulin:
        nightscout.fetchLatestInsulin { [weak self] result in
            guard let self = self else { return }
            self.speakResult(result, formatter: { ResponseFormatter.format(insulin: $0, now: self.now()) })
        }
    case .iob:
        nightscout.fetchDeviceStatus { [weak self] result in
            self?.speakIOB(result)
        }
    case .cob:
        nightscout.fetchDeviceStatus { [weak self] result in
            self?.speakCOB(result)
        }
    case .sensorAge:
        nightscout.fetchSensorStartDate { [weak self] result in
            guard let self = self else { return }
            self.speakResult(result, formatter: { ResponseFormatter.format(sensorAge: $0, now: self.now()) })
        }
    case .podAge:
        nightscout.fetchPodStartDate { [weak self] result in
            guard let self = self else { return }
            self.speakResult(result, formatter: { ResponseFormatter.format(podAge: $0, now: self.now()) })
        }
    case .shortSummary:
        SummaryFetcher.fetchShort(nightscout: nightscout) { [weak self] fetch in
            guard let self = self else { return }
            self.speaker.speak(ResponseFormatter.formatShortSummary(self.resolveSummaryData(fetch), now: self.now()))
        }
    case .fullSummary:
        SummaryFetcher.fetchFull(nightscout: nightscout) { [weak self] fetch in
            guard let self = self else { return }
            self.speaker.speak(ResponseFormatter.formatFullSummary(self.resolveSummaryData(fetch), now: self.now()))
        }
    }
}
```

Add the IOB/COB handling (each applies the same staleness threshold as glucose, via its own devicestatus timestamp) and the `RawSummaryFetch` → `SummaryData` resolution:

```swift
private func speakIOB(_ result: Result<DeviceStatus, NightscoutError>) {
    switch result {
    case .success(let status):
        let currentDate = now()
        guard let iob = status.iob, let iobDate = status.iobDate, currentDate.timeIntervalSince(iobDate) <= Self.glucoseStalenessThreshold else {
            speaker.speak(ResponseFormatter.formatNoData())
            return
        }
        speaker.speak(ResponseFormatter.format(iob: TreatmentReading(amount: iob, date: iobDate), now: currentDate))
    case .failure(let error):
        speaker.speak(ResponseFormatter.format(error: error))
    }
}

private func speakCOB(_ result: Result<DeviceStatus, NightscoutError>) {
    switch result {
    case .success(let status):
        let currentDate = now()
        guard let cob = status.cob, let cobDate = status.cobDate, currentDate.timeIntervalSince(cobDate) <= Self.glucoseStalenessThreshold else {
            speaker.speak(ResponseFormatter.formatNoData())
            return
        }
        speaker.speak(ResponseFormatter.format(cob: TreatmentReading(amount: cob, date: cobDate), now: currentDate))
    case .failure(let error):
        speaker.speak(ResponseFormatter.format(error: error))
    }
}

/// Turns raw per-endpoint fetch results into the already-resolved shape `ResponseFormatter`
/// consumes — applying the same staleness policy VoiceSession already owns for glucose/IOB/
/// COB, so `ResponseFormatter` itself never has to reason about time-based freshness.
private func resolveSummaryData(_ fetch: RawSummaryFetch) -> SummaryData {
    let currentDate = now()
    var data = SummaryData()

    if case .success(let reading)? = fetch.glucose, currentDate.timeIntervalSince(reading.date) <= Self.glucoseStalenessThreshold {
        data.glucose = reading.mgdl
    }

    if case .success(let status)? = fetch.deviceStatus {
        if let iob = status.iob, let iobDate = status.iobDate, currentDate.timeIntervalSince(iobDate) <= Self.glucoseStalenessThreshold {
            data.iob = iob
        }
        if let cob = status.cob, let cobDate = status.cobDate, currentDate.timeIntervalSince(cobDate) <= Self.glucoseStalenessThreshold {
            data.cob = Int(cob.rounded())
        }
        if let predicted = status.predictedValues, !predicted.isEmpty {
            data.eventualBG = Int(predicted.last!.rounded())
            data.predictedRange = (min: Int(predicted.min()!.rounded()), max: Int(predicted.max()!.rounded()))
        }
    }

    if case .success(let date)? = fetch.sensorStartDate {
        data.sensorAge = date
    }
    if case .success(let date)? = fetch.podStartDate {
        data.podAge = date
    }

    return data
}
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`, including every pre-existing `VoiceSessionTests` case (glucose staleness, carbs clustering, listening-failure forwarding, recognizer restart) still passing unchanged.

- [ ] **Step 5: Build for the Simulator one more time as a final sanity check, and run the complete suite once more**

```bash
xcodebuild build -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: both succeed with no warnings.

- [ ] **Step 6: Commit**

```bash
git add BGGlasses/VoiceSession.swift BGGlassesTests/VoiceSessionTests.swift
git commit -m "Wire IOB/COB/SAGE/CAGE and short/full summary queries into VoiceSession"
```
