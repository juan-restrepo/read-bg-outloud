# Glasses Voice Companion Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the iOS app described in the spec — wake-phrase-triggered, hands-free voice queries for Julian's blood sugar/carbs/insulin from Nightscout, answered aloud through whatever Bluetooth accessory (glasses/AirPods) is connected.

**Architecture:** Single iOS app, no backend server. A `QueryDispatcher` state machine turns live speech transcripts into one of three fixed query types; `VoiceSession` orchestrates dispatcher → `NightscoutClient` → `ResponseFormatter` → text-to-speech, with all hardware-facing pieces (mic/Speech/AVSpeechSynthesizer/Keychain) isolated behind small protocols so the orchestration logic is unit-testable without real hardware.

**Tech Stack:** Swift 5.9, UIKit, `Speech`, `AVFoundation`, `Security` (Keychain), XCTest, xcodegen, fastlane, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-08-21-glasses-voice-companion-design.md`

## Prerequisites (before Task 1 begins)

- **Xcode 15.4** installed and selected locally (`xcode-select -p` should point at it), for local Simulator builds and `xcodebuild test` runs. Install via developer.apple.com/download/all or `brew install xcodes && xcodes install 15.4`. No macOS upgrade needed — Xcode 15.4 runs on macOS Sonoma 14.0+.
- Confirm the local toolchain works: `xcodebuild -version` should print `Xcode 15.4` (not error about Command Line Tools). If it errors, `sudo xcode-select --switch /Applications/Xcode.app` (or wherever Xcode 15.4 was installed) first.

## Global Constraints

- iOS deployment target: `17.0`.
- Bundle ID: `com.8349MF4Y3L.BGGlasses` (app target), `com.8349MF4Y3L.BGGlassesTests` (test target) — matches the existing `fastlane/Appfile`.
- Xcode scheme name: `BGGlasses` — must match exactly; the existing `fastlane/Fastfile` `beta` lane already references `scheme: "BGGlasses"`.
- Swift version: `5.9`.
- Local development and unit tests: Xcode 15.4 + iOS 17 Simulator, run directly via `xcodebuild`. This works for everything except mic/Bluetooth/background-audio behavior, which cannot be exercised in Simulator regardless of Xcode version.
- CI build/test: GitHub Actions, `runs-on: macos-26`, Xcode selected via `sudo xcode-select --switch /Applications/Xcode_26.2.app/Contents/Developer` (mirrors `LoopFollow`'s working CI setup). Required because Apple mandates Xcode 26+/iOS 26 SDK for all App Store Connect (including TestFlight) submissions as of 2026-04-28.
- Nightscout request timeout is fixed at **15 seconds** (not the platform default) — the Nightscout instance runs on Azure and is occasionally slow; don't tighten this later.
- Speech recognition is **on-device only** (`requiresOnDeviceRecognition = true`) — never send audio to a cloud STT service.
- No backend server. The app calls Nightscout's REST API directly.
- Nightscout URL, API token, and the wake phrase are user-entered and stored in Keychain — never hardcoded.
- Query set is fixed to three types (glucose, carbs, insulin) via a small lookup table — no general NLU/LLM handling.
- TestFlight distribution (Task 10) authenticates via an **App Store Connect API key**, not Apple ID + app-specific password, following the pattern documented at loopkit.github.io/loopdocs/browser and used by `LoopFollow`/`LoopWorkspace`. Signing certificates are stored via `fastlane match` in the existing private `github.com/juan-restrepo/Match-Secrets` repo. Required GitHub secrets: `TEAMID`, `GH_PAT`, `FASTLANE_ISSUER_ID`, `FASTLANE_KEY_ID`, `FASTLANE_KEY`, `MATCH_PASSWORD` — the old `APPLE_ID`/`APPLE_TEAM_ID`/`APPLE_ITC_TEAM_ID`/`APP_SPECIFIC_PASSWORD` set is retired.

---

### Task 1: Bootstrap the real Xcode project

The current `BGGlasses.xcodeproj` is an empty 0-byte placeholder file, and `AppDelegate.swift`/`SceneDelegate.swift` are empty — there is no buildable project yet. This task creates one via `xcodegen`, so the pbxproj is generated deterministically instead of hand-edited.

**Files:**
- Create: `project.yml`
- Create: `BGGlasses/Info.plist`
- Modify: `BGGlasses/AppDelegate.swift`
- Modify: `BGGlasses/SceneDelegate.swift`
- Create: `BGGlassesTests/SanityTests.swift`
- Modify (replace, was 0 bytes): `BGGlasses.xcodeproj` (generated, not hand-edited)

**Interfaces:**
- Produces: a working `BGGlasses.xcodeproj` with targets `BGGlasses` (app) and `BGGlassesTests` (unit tests), scheme `BGGlasses` building both.

- [ ] **Step 1: Remove the empty placeholder file**

```bash
rm /Users/jir/repos/read-bg-outloud/BGGlasses.xcodeproj
```

- [ ] **Step 2: Install xcodegen if not already present**

```bash
which xcodegen || brew install xcodegen
```

- [ ] **Step 3: Write `project.yml`**

```yaml
name: BGGlasses
options:
  bundleIdPrefix: com.8349MF4Y3L
  deploymentTarget:
    iOS: "17.0"
  createIntermediateGroups: true
settings:
  base:
    SWIFT_VERSION: "5.9"
targets:
  BGGlasses:
    type: application
    platform: iOS
    sources:
      - path: BGGlasses
    info:
      path: BGGlasses/Info.plist
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.8349MF4Y3L.BGGlasses
        TARGETED_DEVICE_FAMILY: "1"
  BGGlassesTests:
    type: bundle.unit-test
    platform: iOS
    sources:
      - path: BGGlassesTests
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.8349MF4Y3L.BGGlassesTests
    dependencies:
      - target: BGGlasses
schemes:
  BGGlasses:
    build:
      targets:
        BGGlasses: all
        BGGlassesTests: [test]
    test:
      targets:
        - BGGlassesTests
    run:
      config: Debug
```

- [ ] **Step 4: Write `BGGlasses/Info.plist`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>$(EXECUTABLE_NAME)</string>
    <key>CFBundleIdentifier</key>
    <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$(PRODUCT_NAME)</string>
    <key>CFBundlePackageType</key>
    <string>$(PRODUCT_BUNDLE_PACKAGE_TYPE)</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSRequiresIPhoneOS</key>
    <true/>
    <key>UILaunchScreen</key>
    <dict/>
    <key>UIRequiredDeviceCapabilities</key>
    <array>
        <string>armv7</string>
    </array>
    <key>UISupportedInterfaceOrientations</key>
    <array>
        <string>UIInterfaceOrientationPortrait</string>
    </array>
    <key>UIBackgroundModes</key>
    <array>
        <string>audio</string>
    </array>
    <key>NSMicrophoneUsageDescription</key>
    <string>Used to listen for your wake phrase so you can hear Julian's blood sugar, carbs, or insulin hands-free.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Used on-device to recognize your wake phrase and query. Audio is never sent off your phone.</string>
</dict>
</plist>
```

- [ ] **Step 5: Fill in `BGGlasses/AppDelegate.swift`**

```swift
import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}
```

- [ ] **Step 6: Fill in `BGGlasses/SceneDelegate.swift`**

```swift
import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = ViewController()
        window.makeKeyAndVisible()
        self.window = window
    }
}
```

- [ ] **Step 7: Add a trivial sanity test so the test target isn't empty**

```swift
// BGGlassesTests/SanityTests.swift
import XCTest

final class SanityTests: XCTestCase {
    func testTrue() {
        XCTAssertTrue(true)
    }
}
```

- [ ] **Step 8: Generate the Xcode project**

```bash
xcodegen generate
```

Expected: `BGGlasses.xcodeproj` is created as a real directory containing `project.pbxproj`.

- [ ] **Step 9: Build and run tests locally to confirm the scaffold works**

```bash
xcodebuild test \
  -scheme BGGlasses \
  -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`, with `SanityTests.testTrue` passing.

- [ ] **Step 10: Commit**

```bash
git add project.yml BGGlasses.xcodeproj BGGlasses/Info.plist BGGlasses/AppDelegate.swift BGGlasses/SceneDelegate.swift BGGlassesTests/SanityTests.swift
git commit -m "Bootstrap real Xcode project via xcodegen"
```

---

### Task 2: CI build & test workflow

Sets up a GitHub Actions workflow mirroring `LoopFollow`'s pattern, so tests can be verified on every push even though this can't be done on the CI's exact SDK locally (Xcode 26 vs local Xcode 15.4).

**Files:**
- Modify: `fastlane/Fastfile`
- Create: `.github/workflows/test.yml`

**Interfaces:**
- Produces: `bundle exec fastlane test` runnable both locally (if Xcode 26 is ever installed) and in CI; a `test.yml` workflow triggered on every push/PR.

- [ ] **Step 1: Add a `test` lane to `fastlane/Fastfile`**

```ruby
default_platform(:ios)

platform :ios do
  desc "Build and upload to TestFlight"
  lane :beta do
    build_app(
      scheme: "BGGlasses",
      export_method: "app-store"
    )
    upload_to_testflight
  end

  desc "Run unit tests on the iOS Simulator"
  lane :test do
    run_tests(
      scheme: "BGGlasses",
      devices: ["iPhone 16"]
    )
  end
end
```

- [ ] **Step 2: Write `.github/workflows/test.yml`**

```yaml
name: Build & Test
run-name: Build & Test (${{ github.ref_name }})

on:
  push:
    branches: [ "**" ]
  pull_request:
  workflow_dispatch:

jobs:
  test:
    runs-on: macos-26
    steps:
      - name: Select Xcode version
        run: sudo xcode-select --switch /Applications/Xcode_26.2.app/Contents/Developer

      - uses: actions/checkout@v5

      - name: Set up Ruby
        uses: ruby/setup-ruby@v1
        with:
          ruby-version: 3.1
          bundler-cache: true

      - name: Run tests
        run: bundle exec fastlane test
```

- [ ] **Step 3: Commit and push**

```bash
git add fastlane/Fastfile .github/workflows/test.yml
git commit -m "Add CI workflow to build and test on GitHub's macOS runners"
git push origin main
```

- [ ] **Step 4: Watch the CI run and confirm it's green**

```bash
gh run watch $(gh run list --workflow=test.yml --limit=1 --json databaseId --jq '.[0].databaseId') --exit-status
```

Expected: exits 0, with `run_tests` reporting `SanityTests.testTrue` passed on the `macos-26` runner.

---

### Task 3: Nightscout models and client

**Files:**
- Create: `BGGlasses/NightscoutClient.swift`
- Test: `BGGlassesTests/NightscoutClientTests.swift`
- Test: `BGGlassesTests/MockURLProtocol.swift`

**Interfaces:**
- Produces:
  - `struct GlucoseReading { let mgdl: Int; let date: Date }`
  - `struct TreatmentReading { let amount: Double; let date: Date }`
  - `enum NightscoutError: Error, Equatable { case network(String); case noData; case invalidResponse }`
  - `protocol NightscoutFetching { func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void); func fetchLatestCarbs(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void); func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) }`
  - `final class NightscoutClient: NightscoutFetching { init(baseURL: URL, apiToken: String, session: URLSession = .shared, timeout: TimeInterval = 15) }`
- Later tasks (`VoiceSession`) consume `NightscoutFetching` and the two model types.

- [ ] **Step 1: Write `BGGlassesTests/MockURLProtocol.swift`** (test helper, needed before the client tests)

```swift
import Foundation

final class MockURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) -> (HTTPURLResponse, Data?, Error?))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = MockURLProtocol.requestHandler else {
            fatalError("MockURLProtocol.requestHandler not set")
        }
        let (response, data, error) = handler(request)
        if let error = error {
            client?.urlProtocol(self, didFailWithError: error)
        } else {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let data = data {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }
}
```

- [ ] **Step 2: Write the failing test for glucose success**

```swift
// BGGlassesTests/NightscoutClientTests.swift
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
}
```

- [ ] **Step 3: Run to verify it fails (doesn't compile — no `NightscoutClient` yet)**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `cannot find 'NightscoutClient' in scope`.

- [ ] **Step 4: Implement `BGGlasses/NightscoutClient.swift`**

```swift
import Foundation

struct GlucoseReading {
    let mgdl: Int
    let date: Date
}

struct TreatmentReading {
    let amount: Double
    let date: Date
}

enum NightscoutError: Error, Equatable {
    case network(String)
    case noData
    case invalidResponse
}

protocol NightscoutFetching {
    func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void)
    func fetchLatestCarbs(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void)
    func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void)
}

private struct GlucoseEntryDTO: Decodable {
    let sgv: Int
    let date: Double
}

private struct TreatmentDTO: Decodable {
    let carbs: Double?
    let insulin: Double?
    let created_at: String
}

final class NightscoutClient: NightscoutFetching {
    private let baseURL: URL
    private let apiToken: String
    private let session: URLSession
    private let timeout: TimeInterval

    init(baseURL: URL, apiToken: String, session: URLSession = .shared, timeout: TimeInterval = 15) {
        self.baseURL = baseURL
        self.apiToken = apiToken
        self.session = session
        self.timeout = timeout
    }

    func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void) {
        performRequest(path: "/api/v1/entries.json", query: "count=1&token=\(encodedToken)") { (result: Result<[GlucoseEntryDTO], NightscoutError>) in
            switch result {
            case .success(let entries):
                guard let first = entries.first else {
                    completion(.failure(.noData))
                    return
                }
                completion(.success(GlucoseReading(mgdl: first.sgv, date: Date(timeIntervalSince1970: first.date / 1000))))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func fetchLatestCarbs(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        fetchTreatment(findField: "carbs", valueKeyPath: \.carbs, completion: completion)
    }

    func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        fetchTreatment(findField: "insulin", valueKeyPath: \.insulin, completion: completion)
    }

    private func fetchTreatment(
        findField: String,
        valueKeyPath: KeyPath<TreatmentDTO, Double?>,
        completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void
    ) {
        let query = "find[\(findField)][$exists]=true&count=1&token=\(encodedToken)"
        performRequest(path: "/api/v1/treatments.json", query: query) { (result: Result<[TreatmentDTO], NightscoutError>) in
            switch result {
            case .success(let treatments):
                guard let first = treatments.first, let amount = first[keyPath: valueKeyPath] else {
                    completion(.failure(.noData))
                    return
                }
                guard let date = Self.isoFormatter.date(from: first.created_at) else {
                    completion(.failure(.invalidResponse))
                    return
                }
                completion(.success(TreatmentReading(amount: amount, date: date)))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    private var encodedToken: String {
        apiToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiToken
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func performRequest<T: Decodable>(
        path: String,
        query: String,
        completion: @escaping (Result<T, NightscoutError>) -> Void
    ) {
        guard let url = URL(string: baseURL.absoluteString + path + "?" + query) else {
            completion(.failure(.invalidResponse))
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        session.dataTask(with: request) { data, _, error in
            if let error = error {
                completion(.failure(.network(error.localizedDescription)))
                return
            }
            guard let data = data, let decoded = try? JSONDecoder().decode(T.self, from: data) else {
                completion(.failure(.invalidResponse))
                return
            }
            completion(.success(decoded))
        }.resume()
    }
}
```

- [ ] **Step 5: Run to verify the glucose test passes**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 6: Add remaining test cases to `NightscoutClientTests.swift`** (append inside the class)

```swift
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
```

- [ ] **Step 7: Run full test suite, verify all pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`, 6 new tests passing.

- [ ] **Step 8: Commit**

```bash
git add BGGlasses/NightscoutClient.swift BGGlassesTests/NightscoutClientTests.swift BGGlassesTests/MockURLProtocol.swift
git commit -m "Add NightscoutClient with glucose, carbs, and insulin fetching"
```

---

### Task 4: Response formatter

**Files:**
- Create: `BGGlasses/ResponseFormatter.swift`
- Test: `BGGlassesTests/ResponseFormatterTests.swift`

**Interfaces:**
- Consumes: `GlucoseReading`, `TreatmentReading`, `NightscoutError` (Task 3).
- Produces: `enum ResponseFormatter { static func format(glucose: GlucoseReading, now: Date) -> String; static func format(carbs: TreatmentReading, now: Date) -> String; static func format(insulin: TreatmentReading, now: Date) -> String; static func format(error: NightscoutError) -> String; static func formatNoData() -> String }`. `VoiceSession` (Task 7) consumes all of these.

- [ ] **Step 1: Write the failing tests**

```swift
// BGGlassesTests/ResponseFormatterTests.swift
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
```

- [ ] **Step 2: Run to verify it fails (no `ResponseFormatter` yet)**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `cannot find 'ResponseFormatter' in scope`.

- [ ] **Step 3: Implement `BGGlasses/ResponseFormatter.swift`**

```swift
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
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/ResponseFormatter.swift BGGlassesTests/ResponseFormatterTests.swift
git commit -m "Add ResponseFormatter for spoken replies"
```

---

### Task 5: Query dispatcher (wake-phrase state machine)

**Files:**
- Create: `BGGlasses/QueryDispatcher.swift`
- Test: `BGGlassesTests/QueryDispatcherTests.swift`

**Interfaces:**
- Produces:
  - `enum QueryType: Equatable { case glucose, carbs, insulin }`
  - `protocol QueryDispatching: AnyObject { var onQueryRecognized: ((QueryType) -> Void)? { get set }; func processTranscript(_ transcript: String, now: Date) }`
  - `final class QueryDispatcher: QueryDispatching { init(wakePhrase: String, armedWindow: TimeInterval = 5) }`
- Consumed by `VoiceSession` (Task 7), which feeds it live transcripts and reacts to `onQueryRecognized`.

- [ ] **Step 1: Write the failing tests**

```swift
// BGGlassesTests/QueryDispatcherTests.swift
import XCTest
@testable import BGGlasses

final class QueryDispatcherTests: XCTestCase {
    func testWakePhraseThenKeywordDispatchesGlucose() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian", now: t0)
        dispatcher.processTranscript("hey julian what is the blood sugar", now: t0.addingTimeInterval(1))

        XCTAssertEqual(recognized, [.glucose])
    }

    func testKeywordWithoutWakePhraseDoesNothing() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        dispatcher.processTranscript("what is the blood sugar", now: Date(timeIntervalSince1970: 0))

        XCTAssertTrue(recognized.isEmpty)
    }

    func testArmedWindowExpiresWithoutKeyword() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian", armedWindow: 5)
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian", now: t0)
        // A new utterance arrives after the 5s window has expired, without re-stating the wake phrase.
        dispatcher.processTranscript("blood sugar", now: t0.addingTimeInterval(6))

        XCTAssertTrue(recognized.isEmpty)
    }

    func testCarbsAndInsulinKeywordsDispatchCorrectTypes() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("hey julian carbs", now: t0)
        dispatcher.processTranscript("hey julian", now: t0.addingTimeInterval(10))
        dispatcher.processTranscript("hey julian insulin", now: t0.addingTimeInterval(11))

        XCTAssertEqual(recognized, [.carbs, .insulin])
    }

    func testMatchingIsCaseInsensitive() {
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        var recognized: [QueryType] = []
        dispatcher.onQueryRecognized = { recognized.append($0) }

        let t0 = Date(timeIntervalSince1970: 0)
        dispatcher.processTranscript("HEY JULIAN BLOOD SUGAR", now: t0)

        XCTAssertEqual(recognized, [.glucose])
    }
}
```

- [ ] **Step 2: Run to verify it fails (no `QueryDispatcher` yet)**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `cannot find 'QueryDispatcher' in scope`.

- [ ] **Step 3: Implement `BGGlasses/QueryDispatcher.swift`**

```swift
import Foundation

enum QueryType: Equatable {
    case glucose
    case carbs
    case insulin
}

protocol QueryDispatching: AnyObject {
    var onQueryRecognized: ((QueryType) -> Void)? { get set }
    func processTranscript(_ transcript: String, now: Date)
}

private enum DispatcherState {
    case idle
    case armed(since: Date)
}

final class QueryDispatcher: QueryDispatching {
    private static let keywords: [(phrase: String, type: QueryType)] = [
        ("blood sugar", .glucose),
        ("carbs", .carbs),
        ("insulin", .insulin)
    ]

    var onQueryRecognized: ((QueryType) -> Void)?

    private let wakePhrase: String
    private let armedWindow: TimeInterval
    private var state: DispatcherState = .idle

    init(wakePhrase: String, armedWindow: TimeInterval = 5) {
        self.wakePhrase = wakePhrase.lowercased()
        self.armedWindow = armedWindow
    }

    func processTranscript(_ transcript: String, now: Date) {
        let lowered = transcript.lowercased()

        switch state {
        case .idle:
            if lowered.contains(wakePhrase) {
                state = .armed(since: now)
                checkForKeyword(in: lowered, now: now)
            }
        case .armed(let since):
            if now.timeIntervalSince(since) > armedWindow {
                state = .idle
                if lowered.contains(wakePhrase) {
                    state = .armed(since: now)
                    checkForKeyword(in: lowered, now: now)
                }
                return
            }
            checkForKeyword(in: lowered, now: now)
        }
    }

    private func checkForKeyword(in lowered: String, now: Date) {
        for (phrase, type) in Self.keywords where lowered.contains(phrase) {
            state = .idle
            onQueryRecognized?(type)
            return
        }
    }
}
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/QueryDispatcher.swift BGGlassesTests/QueryDispatcherTests.swift
git commit -m "Add QueryDispatcher wake-phrase state machine"
```

---

### Task 6: Settings store (Keychain-backed)

**Files:**
- Create: `BGGlasses/SettingsStore.swift`
- Test: `BGGlassesTests/SettingsStoreTests.swift`

**Interfaces:**
- Produces:
  - `protocol KeyValueStoring { func string(forKey key: String) -> String?; func setString(_ value: String?, forKey key: String) }`
  - `final class KeychainStore: KeyValueStoring { init(service: String = "com.8349MF4Y3L.BGGlasses") }`
  - `final class SettingsStore { init(store: KeyValueStoring = KeychainStore()); var nightscoutURL: URL?; var apiToken: String?; var wakePhrase: String }`
- Consumed by `SettingsViewController` and app assembly (Task 8/9).

- [ ] **Step 1: Write the failing tests**

```swift
// BGGlassesTests/SettingsStoreTests.swift
import XCTest
@testable import BGGlasses

final class InMemoryKeyValueStore: KeyValueStoring {
    private var storage: [String: String] = [:]
    func string(forKey key: String) -> String? { storage[key] }
    func setString(_ value: String?, forKey key: String) { storage[key] = value }
}

final class SettingsStoreTests: XCTestCase {
    func testRoundTripsNightscoutURLAndToken() {
        let settings = SettingsStore(store: InMemoryKeyValueStore())
        settings.nightscoutURL = URL(string: "https://example-nightscout.example.com")
        settings.apiToken = "abc123"

        XCTAssertEqual(settings.nightscoutURL, URL(string: "https://example-nightscout.example.com"))
        XCTAssertEqual(settings.apiToken, "abc123")
    }

    func testWakePhraseDefaultsWhenUnset() {
        let settings = SettingsStore(store: InMemoryKeyValueStore())
        XCTAssertEqual(settings.wakePhrase, "Hey Julian")
    }

    func testWakePhraseIsSettable() {
        let settings = SettingsStore(store: InMemoryKeyValueStore())
        settings.wakePhrase = "Hey Assistant"
        XCTAssertEqual(settings.wakePhrase, "Hey Assistant")
    }

    func testKeychainStoreRoundTripsARealValue() {
        let store = KeychainStore(service: "com.8349MF4Y3L.BGGlasses.tests")
        store.setString("round-trip-value", forKey: "test-key")
        XCTAssertEqual(store.string(forKey: "test-key"), "round-trip-value")
        store.setString(nil, forKey: "test-key")
        XCTAssertNil(store.string(forKey: "test-key"))
    }
}
```

- [ ] **Step 2: Run to verify it fails (no `SettingsStore`/`KeychainStore` yet)**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `cannot find 'SettingsStore' in scope`.

- [ ] **Step 3: Implement `BGGlasses/SettingsStore.swift`**

```swift
import Foundation
import Security

protocol KeyValueStoring {
    func string(forKey key: String) -> String?
    func setString(_ value: String?, forKey key: String)
}

final class KeychainStore: KeyValueStoring {
    private let service: String

    init(service: String = "com.8349MF4Y3L.BGGlasses") {
        self.service = service
    }

    func string(forKey key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func setString(_ value: String?, forKey key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)

        guard let value = value, let data = value.data(using: .utf8) else { return }
        var attributes = query
        attributes[kSecValueData as String] = data
        SecItemAdd(attributes as CFDictionary, nil)
    }
}

final class SettingsStore {
    private enum Key {
        static let nightscoutURL = "nightscoutURL"
        static let apiToken = "apiToken"
        static let wakePhrase = "wakePhrase"
    }

    private let store: KeyValueStoring

    init(store: KeyValueStoring = KeychainStore()) {
        self.store = store
    }

    var nightscoutURL: URL? {
        get { store.string(forKey: Key.nightscoutURL).flatMap(URL.init(string:)) }
        set { store.setString(newValue?.absoluteString, forKey: Key.nightscoutURL) }
    }

    var apiToken: String? {
        get { store.string(forKey: Key.apiToken) }
        set { store.setString(newValue, forKey: Key.apiToken) }
    }

    var wakePhrase: String {
        get { store.string(forKey: Key.wakePhrase) ?? "Hey Julian" }
        set { store.setString(newValue, forKey: Key.wakePhrase) }
    }
}
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/SettingsStore.swift BGGlassesTests/SettingsStoreTests.swift
git commit -m "Add Keychain-backed SettingsStore"
```

---

### Task 7: Voice session orchestration

Wires dispatcher → Nightscout → formatter → speech, using injected fakes for the hardware-facing pieces so the orchestration logic itself is fully unit-tested.

**Files:**
- Create: `BGGlasses/VoiceSession.swift`
- Test: `BGGlassesTests/VoiceSessionTests.swift`

**Interfaces:**
- Consumes: `QueryDispatching`/`QueryType` (Task 5), `NightscoutFetching`/`GlucoseReading`/`TreatmentReading`/`NightscoutError` (Task 3), `ResponseFormatter` (Task 4).
- Produces:
  - `protocol SpeechRecognizing: AnyObject { var onTranscript: ((String) -> Void)? { get set }; func start() throws; func stop() }`
  - `protocol Speaking { func speak(_ text: String) }`
  - `final class VoiceSession { init(recognizer: SpeechRecognizing, dispatcher: QueryDispatching, nightscout: NightscoutFetching, speaker: Speaking); func start() throws; func stop() }`
- Consumed by Task 8 (`SpeechRecognitionEngine`, `TextToSpeechOutput` — the real implementations of `SpeechRecognizing`/`Speaking`) and Task 9 (app assembly).

- [ ] **Step 1: Write the failing tests**

```swift
// BGGlassesTests/VoiceSessionTests.swift
import XCTest
@testable import BGGlasses

final class FakeSpeechRecognizer: SpeechRecognizing {
    var onTranscript: ((String) -> Void)?
    var startCalled = false
    var stopCalled = false
    func start() throws { startCalled = true }
    func stop() { stopCalled = true }
    func emit(_ transcript: String) { onTranscript?(transcript) }
}

final class FakeNightscoutFetching: NightscoutFetching {
    var glucoseResult: Result<GlucoseReading, NightscoutError> = .failure(.noData)
    var carbsResult: Result<TreatmentReading, NightscoutError> = .failure(.noData)
    var insulinResult: Result<TreatmentReading, NightscoutError> = .failure(.noData)

    func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void) {
        completion(glucoseResult)
    }
    func fetchLatestCarbs(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        completion(carbsResult)
    }
    func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        completion(insulinResult)
    }
}

final class FakeSpeaker: Speaking {
    var spoken: [String] = []
    func speak(_ text: String) { spoken.append(text) }
}

final class VoiceSessionTests: XCTestCase {
    func testGlucoseQuerySpeaksFormattedReading() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        nightscout.glucoseResult = .success(GlucoseReading(mgdl: 118, date: Date()))
        let speaker = FakeSpeaker()
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        let session = VoiceSession(recognizer: recognizer, dispatcher: dispatcher, nightscout: nightscout, speaker: speaker)

        try! session.start()
        recognizer.emit("hey julian blood sugar")

        XCTAssertEqual(speaker.spoken.count, 1)
        XCTAssertTrue(speaker.spoken[0].contains("118"))
    }

    func testNoDataSpeaksFallback() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        nightscout.carbsResult = .failure(.noData)
        let speaker = FakeSpeaker()
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        let session = VoiceSession(recognizer: recognizer, dispatcher: dispatcher, nightscout: nightscout, speaker: speaker)

        try! session.start()
        recognizer.emit("hey julian carbs")

        XCTAssertEqual(speaker.spoken, ["No recent reading available."])
    }

    func testNetworkErrorSpeaksFallback() {
        let recognizer = FakeSpeechRecognizer()
        let nightscout = FakeNightscoutFetching()
        nightscout.insulinResult = .failure(.network("timed out"))
        let speaker = FakeSpeaker()
        let dispatcher = QueryDispatcher(wakePhrase: "Hey Julian")
        let session = VoiceSession(recognizer: recognizer, dispatcher: dispatcher, nightscout: nightscout, speaker: speaker)

        try! session.start()
        recognizer.emit("hey julian insulin")

        XCTAssertEqual(speaker.spoken, ["Sorry, I couldn't reach the server."])
    }

    func testStartStartsRecognizerAndStopStopsIt() {
        let recognizer = FakeSpeechRecognizer()
        let session = VoiceSession(recognizer: recognizer, dispatcher: QueryDispatcher(wakePhrase: "Hey Julian"), nightscout: FakeNightscoutFetching(), speaker: FakeSpeaker())

        try! session.start()
        XCTAssertTrue(recognizer.startCalled)

        session.stop()
        XCTAssertTrue(recognizer.stopCalled)
    }
}
```

- [ ] **Step 2: Run to verify it fails (no `VoiceSession` yet)**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: build failure, `cannot find 'VoiceSession' in scope`.

- [ ] **Step 3: Implement `BGGlasses/VoiceSession.swift`**

```swift
import Foundation

protocol SpeechRecognizing: AnyObject {
    var onTranscript: ((String) -> Void)? { get set }
    func start() throws
    func stop()
}

protocol Speaking {
    func speak(_ text: String)
}

final class VoiceSession {
    private let recognizer: SpeechRecognizing
    private let dispatcher: QueryDispatching
    private let nightscout: NightscoutFetching
    private let speaker: Speaking

    init(recognizer: SpeechRecognizing, dispatcher: QueryDispatching, nightscout: NightscoutFetching, speaker: Speaking) {
        self.recognizer = recognizer
        self.dispatcher = dispatcher
        self.nightscout = nightscout
        self.speaker = speaker

        self.dispatcher.onQueryRecognized = { [weak self] queryType in
            self?.handle(queryType)
        }
        self.recognizer.onTranscript = { [weak self] transcript in
            self?.dispatcher.processTranscript(transcript, now: Date())
        }
    }

    func start() throws {
        try recognizer.start()
    }

    func stop() {
        recognizer.stop()
    }

    private func handle(_ queryType: QueryType) {
        switch queryType {
        case .glucose:
            nightscout.fetchLatestGlucose { [weak self] result in
                self?.speakResult(result, formatter: { ResponseFormatter.format(glucose: $0) })
            }
        case .carbs:
            nightscout.fetchLatestCarbs { [weak self] result in
                self?.speakResult(result, formatter: { ResponseFormatter.format(carbs: $0) })
            }
        case .insulin:
            nightscout.fetchLatestInsulin { [weak self] result in
                self?.speakResult(result, formatter: { ResponseFormatter.format(insulin: $0) })
            }
        }
    }

    private func speakResult<T>(_ result: Result<T, NightscoutError>, formatter: (T) -> String) {
        switch result {
        case .success(let value):
            speaker.speak(formatter(value))
        case .failure(let error):
            speaker.speak(ResponseFormatter.format(error: error))
        }
    }
}
```

- [ ] **Step 4: Run to verify all tests pass**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add BGGlasses/VoiceSession.swift BGGlassesTests/VoiceSessionTests.swift
git commit -m "Add VoiceSession orchestration wired via injected protocols"
```

---

### Task 8: AVFoundation/Speech wrappers

The real implementations of `SpeechRecognizing` and `Speaking`. This is hardware-facing glue: it compiles and can be exercised in the Simulator for wiring/compile-time correctness, but the actual mic-capture/Bluetooth-routing/background-persistence behavior can only be verified hands-on (Task 10).

**Files:**
- Create: `BGGlasses/SpeechRecognitionEngine.swift`
- Create: `BGGlasses/TextToSpeechOutput.swift`

**Interfaces:**
- Consumes: `SpeechRecognizing`, `Speaking` (Task 7).
- Produces: `final class SpeechRecognitionEngine: SpeechRecognizing { init(locale: Locale = Locale(identifier: "en-US")) }`, `final class TextToSpeechOutput: Speaking { }`. Consumed by app assembly (Task 9).

- [ ] **Step 1: Implement `BGGlasses/TextToSpeechOutput.swift`** (simplest first, no failure modes to test)

```swift
import AVFoundation

final class TextToSpeechOutput: Speaking {
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        synthesizer.speak(utterance)
    }
}
```

- [ ] **Step 2: Implement `BGGlasses/SpeechRecognitionEngine.swift`**

```swift
import AVFoundation
import Speech

enum SpeechRecognitionError: Error {
    case recognizerUnavailable
    case authorizationDenied
}

final class SpeechRecognitionEngine: SpeechRecognizing {
    var onTranscript: ((String) -> Void)?

    private let recognizer: SFSpeechRecognizer?
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    init(locale: Locale = Locale(identifier: "en-US")) {
        recognizer = SFSpeechRecognizer(locale: locale)
    }

    func start() throws {
        guard let recognizer = recognizer, recognizer.isAvailable else {
            throw SpeechRecognitionError.recognizerUnavailable
        }

        let audioSession = AVAudioSession.sharedInstance()
        // .allowBluetooth (not the newer .allowBluetoothHFP) is used deliberately: it's
        // available since early iOS and compiles cleanly on both the local Xcode 15.4/iOS 17
        // SDK and the CI Xcode 26/iOS 26 SDK (where it's deprecated but not removed).
        // allowBluetoothHFP was introduced alongside that iOS 26 deprecation and isn't
        // present in the iOS 17 SDK, so using it here would break local builds.
        try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetooth, .duckOthers])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: audioSession
        )

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let self = self, let result = result else { return }
            self.onTranscript?(result.bestTranscription.formattedString)
        }
    }

    func stop() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard
            let info = notification.userInfo,
            let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }

        if type == .ended {
            try? start()
        }
    }
}
```

- [ ] **Step 3: Build for Simulator to confirm it compiles and links** (no functional test — Simulator has no real mic/Bluetooth routing)

```bash
xcodebuild build -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 4: Commit**

```bash
git add BGGlasses/SpeechRecognitionEngine.swift BGGlasses/TextToSpeechOutput.swift
git commit -m "Add AVFoundation/Speech wrappers for SpeechRecognizing and Speaking"
```

---

### Task 9: UI assembly

Replaces the current stub `ViewController` (hardcoded URL, phone-only TTS) with the real screen, adds a settings screen, and wires everything together in the app delegate/scene delegate.

**Files:**
- Modify: `BGGlasses/ViewController.swift`
- Create: `BGGlasses/SettingsViewController.swift`
- Modify: `BGGlasses/SceneDelegate.swift`

**Interfaces:**
- Consumes: `VoiceSession`, `SpeechRecognitionEngine`, `TextToSpeechOutput` (Task 8), `NightscoutClient` (Task 3), `SettingsStore` (Task 6), `QueryDispatcher` (Task 5).

- [ ] **Step 1: Replace `BGGlasses/ViewController.swift`**

```swift
import UIKit

final class ViewController: UIViewController {
    private let settings = SettingsStore()
    private var voiceSession: VoiceSession?

    private let statusLabel = UILabel()
    private let toggleButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "BG Glasses"

        statusLabel.text = "Stopped"
        statusLabel.textAlignment = .center
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        toggleButton.setTitle("Start Listening", for: .normal)
        toggleButton.addTarget(self, action: #selector(toggleListening), for: .touchUpInside)
        toggleButton.translatesAutoresizingMaskIntoConstraints = false

        let settingsButton = UIBarButtonItem(title: "Settings", style: .plain, target: self, action: #selector(openSettings))
        navigationItem.rightBarButtonItem = settingsButton

        let stack = UIStackView(arrangedSubviews: [statusLabel, toggleButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    @objc private func toggleListening() {
        if voiceSession == nil {
            startListening()
        } else {
            voiceSession?.stop()
            voiceSession = nil
            statusLabel.text = "Stopped"
            toggleButton.setTitle("Start Listening", for: .normal)
        }
    }

    private func startListening() {
        guard let nightscoutURL = settings.nightscoutURL, let apiToken = settings.apiToken else {
            statusLabel.text = "Set up Nightscout in Settings first"
            return
        }

        let nightscout = NightscoutClient(baseURL: nightscoutURL, apiToken: apiToken)
        let dispatcher = QueryDispatcher(wakePhrase: settings.wakePhrase)
        let recognizer = SpeechRecognitionEngine()
        let speaker = TextToSpeechOutput()
        let session = VoiceSession(recognizer: recognizer, dispatcher: dispatcher, nightscout: nightscout, speaker: speaker)

        do {
            try session.start()
            voiceSession = session
            statusLabel.text = "Listening for \"\(settings.wakePhrase)\""
            toggleButton.setTitle("Stop Listening", for: .normal)
        } catch {
            statusLabel.text = "Couldn't start: \(error.localizedDescription)"
        }
    }

    @objc private func openSettings() {
        navigationController?.pushViewController(SettingsViewController(), animated: true)
    }
}
```

- [ ] **Step 2: Create `BGGlasses/SettingsViewController.swift`**

```swift
import UIKit

final class SettingsViewController: UIViewController {
    private let settings = SettingsStore()

    private let urlField = UITextField()
    private let tokenField = UITextField()
    private let wakePhraseField = UITextField()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "Settings"

        urlField.placeholder = "Nightscout URL"
        urlField.text = settings.nightscoutURL?.absoluteString
        urlField.autocapitalizationType = .none
        urlField.keyboardType = .URL
        urlField.borderStyle = .roundedRect

        tokenField.placeholder = "API Token"
        tokenField.text = settings.apiToken
        tokenField.autocapitalizationType = .none
        tokenField.isSecureTextEntry = true
        tokenField.borderStyle = .roundedRect

        wakePhraseField.placeholder = "Wake phrase"
        wakePhraseField.text = settings.wakePhrase
        wakePhraseField.borderStyle = .roundedRect

        let saveButton = UIButton(type: .system)
        saveButton.setTitle("Save", for: .normal)
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [urlField, tokenField, wakePhraseField, saveButton])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24)
        ])
    }

    @objc private func save() {
        settings.nightscoutURL = urlField.text.flatMap(URL.init(string:))
        settings.apiToken = tokenField.text
        if let wakePhrase = wakePhraseField.text, !wakePhrase.isEmpty {
            settings.wakePhrase = wakePhrase
        }
        navigationController?.popViewController(animated: true)
    }
}
```

- [ ] **Step 3: Wrap the root view controller in a navigation controller in `BGGlasses/SceneDelegate.swift`**

```swift
import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UINavigationController(rootViewController: ViewController())
        window.makeKeyAndVisible()
        self.window = window
    }
}
```

- [ ] **Step 4: Build for Simulator and confirm it compiles**

```bash
xcodebuild build -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 5: Run the full test suite once more to confirm nothing broke**

```bash
xcodebuild test -scheme BGGlasses -destination 'platform=iOS Simulator,name=iPhone 15,OS=latest'
```

Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 6: Manually run in Simulator and walk through the UI**

Run the app in the Simulator (`Cmd+R` in Xcode, or `xcrun simctl` install/launch). Confirm: Settings screen opens, fields save and persist across app relaunch (Keychain-backed), main screen's "Start Listening" button attempts to start (will report a Nightscout-not-configured message if settings are empty, or attempt to start the recognizer if configured — full functional behavior isn't testable in Simulator, this just confirms the UI wiring doesn't crash).

- [ ] **Step 7: Commit**

```bash
git add BGGlasses/ViewController.swift BGGlasses/SettingsViewController.swift BGGlasses/SceneDelegate.swift
git commit -m "Wire up main and settings screens"
```

---

### Task 10: TestFlight distribution and hands-on verification

Gets a real build onto the real iPhone/glasses and runs through the manual verification checklist from the spec — this is the only way to validate the mic/Bluetooth/background-audio behavior, which cannot be tested in Simulator or CI regardless of Xcode version.

This follows the pattern documented at [loopkit.github.io/loopdocs/browser](https://loopkit.github.io/loopdocs/browser/intro-summary/) (the same approach `LoopFollow`/`LoopWorkspace` use): App Store Connect API key auth (not Apple ID + app-specific password — the latter is prone to 2FA/session issues in unattended CI) and `fastlane match` backed by a private `Match-Secrets` repo for certificate storage. It replaces the existing `.github/ios.yml`, which sits directly under `.github/` rather than `.github/workflows/` and has therefore never actually run as a workflow, and whose Apple-ID-based auth this supersedes.

This task assumes the `Match-Secrets` repo (`github.com/juan-restrepo/Match-Secrets`, private) already exists — it does. It does not assume the app has been registered in App Store Connect yet, or that any signing certificate exists yet — those are handled by this task's own steps, mirroring LoopDocs' one-time setup sequence.

**Files:**
- Delete: `.github/ios.yml` (never worked — wrong location, superseded by this task)
- Create: `fastlane/Matchfile`
- Modify: `fastlane/Appfile`
- Modify: `fastlane/Fastfile`
- Create: `.github/workflows/validate_secrets.yml`
- Create: `.github/workflows/add_identifiers.yml`
- Create: `.github/workflows/create_certs.yml`
- Create: `.github/workflows/build.yml`

- [ ] **Step 1: Remove the non-functional workflow file**

```bash
rm /Users/jir/repos/read-bg-outloud/.github/ios.yml
```

- [ ] **Step 2: Write `fastlane/Matchfile`**

```ruby
git_url("https://github.com/juan-restrepo/Match-Secrets.git")
storage_mode("git")
type("appstore")
```

- [ ] **Step 3: Replace `fastlane/Appfile`** (API-key auth needs no Apple ID/app-specific-password fields; every lane passes `team_id`/`app_identifier` explicitly)

```ruby
# Authentication is via an App Store Connect API key (see fastlane/Fastfile),
# not an Apple ID, so this file intentionally has no apple_id/team_id here —
# every lane passes team_id and app_identifier explicitly.
```

- [ ] **Step 4: Replace `fastlane/Fastfile`**

```ruby
default_platform(:ios)

TEAMID = ENV["TEAMID"]
GH_PAT = ENV["GH_PAT"]
GITHUB_REPOSITORY_OWNER = ENV["GITHUB_REPOSITORY_OWNER"]
FASTLANE_KEY_ID = ENV["FASTLANE_KEY_ID"]
FASTLANE_ISSUER_ID = ENV["FASTLANE_ISSUER_ID"]
FASTLANE_KEY = ENV["FASTLANE_KEY"]

def api_key
  app_store_connect_api_key(
    key_id: FASTLANE_KEY_ID,
    issuer_id: FASTLANE_ISSUER_ID,
    key_content: FASTLANE_KEY
  )
end

def app_identifier
  "com.#{TEAMID}.BGGlasses"
end

platform :ios do
  desc "Run unit tests on the iOS Simulator"
  lane :test do
    run_tests(
      scheme: "BGGlasses",
      devices: ["iPhone 16"]
    )
  end

  desc "Register the app identifier in App Store Connect"
  lane :identifiers do
    setup_ci if ENV['CI']
    api_key

    Spaceship::ConnectAPI::BundleId.find(app_identifier) || Spaceship::ConnectAPI::BundleId.create(
      name: "BGGlasses",
      identifier: app_identifier,
      platform: "IOS"
    )
  end

  desc "Provision the Distribution certificate and profile"
  lane :certs do
    setup_ci if ENV['CI']
    ENV["MATCH_READONLY"] = false.to_s
    api_key

    match(
      type: "appstore",
      git_basic_authorization: Base64.strict_encode64("#{GITHUB_REPOSITORY_OWNER}:#{GH_PAT}"),
      app_identifier: [app_identifier]
    )
  end

  desc "Validate that secrets and Match-Secrets access are configured correctly"
  lane :validate_secrets do
    setup_ci if ENV['CI']
    ENV["MATCH_READONLY"] = true.to_s
    api_key

    Spaceship::ConnectAPI::BundleId.find(app_identifier)

    match(
      type: "appstore",
      git_basic_authorization: Base64.strict_encode64("#{GITHUB_REPOSITORY_OWNER}:#{GH_PAT}"),
      app_identifier: []
    )
  end

  desc "Revoke and recreate the Distribution certificate (manual escape hatch if one expires)"
  lane :nuke_certs do
    setup_ci if ENV['CI']
    ENV["MATCH_READONLY"] = false.to_s
    api_key

    match_nuke(
      type: "appstore",
      team_id: TEAMID,
      skip_confirmation: true,
      git_basic_authorization: Base64.strict_encode64("#{GITHUB_REPOSITORY_OWNER}:#{GH_PAT}")
    )
  end

  desc "Build the app and upload to TestFlight"
  lane :beta do
    setup_ci if ENV['CI']
    key = api_key

    previous_build_number = latest_testflight_build_number(
      app_identifier: app_identifier,
      api_key: key
    )
    increment_build_number(
      xcodeproj: "BGGlasses.xcodeproj",
      build_number: previous_build_number + 1
    )

    match(
      type: "appstore",
      readonly: true,
      git_basic_authorization: Base64.strict_encode64("#{GITHUB_REPOSITORY_OWNER}:#{GH_PAT}"),
      app_identifier: [app_identifier]
    )

    mapping = Actions.lane_context[SharedValues::MATCH_PROVISIONING_PROFILE_MAPPING]
    update_code_signing_settings(
      path: "BGGlasses.xcodeproj",
      profile_name: mapping[app_identifier],
      code_sign_identity: "iPhone Distribution",
      targets: ["BGGlasses"]
    )

    build_app(
      scheme: "BGGlasses",
      export_method: "app-store"
    )

    upload_to_testflight(
      api_key: key,
      skip_waiting_for_build_processing: true
    )
  end
end
```

- [ ] **Step 5: Write `.github/workflows/validate_secrets.yml`**

```yaml
name: Validate Secrets
run-name: Validate Secrets (${{ github.ref_name }})
on: [workflow_call, workflow_dispatch]

jobs:
  validate-match-secrets-access:
    name: Match-Secrets access
    runs-on: ubuntu-latest
    env:
      GH_TOKEN: ${{ secrets.GH_PAT }}
    steps:
      - name: Verify the Match-Secrets repo is reachable and private
        run: |
          set -o pipefail
          if [ -z "$GH_TOKEN" ]; then
            echo "::error::The GH_PAT secret is unset or empty."
            exit 1
          fi
          visibility=$(gh repo view ${{ github.repository_owner }}/Match-Secrets --json visibility --jq '.visibility | ascii_downcase') || {
            echo "::error::Could not access '${{ github.repository_owner }}/Match-Secrets' with GH_PAT. Verify the token has 'repo' scope and the repo exists."
            exit 1
          }
          if [ "$visibility" != "private" ]; then
            echo "::error::'${{ github.repository_owner }}/Match-Secrets' is not private."
            exit 1
          fi
          echo "Match-Secrets repo is reachable and private."

  validate-fastlane-secrets:
    name: Fastlane
    needs: validate-match-secrets-access
    runs-on: macos-26
    env:
      GH_PAT: ${{ secrets.GH_PAT }}
      GH_TOKEN: ${{ secrets.GH_PAT }}
      FASTLANE_ISSUER_ID: ${{ secrets.FASTLANE_ISSUER_ID }}
      FASTLANE_KEY_ID: ${{ secrets.FASTLANE_KEY_ID }}
      FASTLANE_KEY: ${{ secrets.FASTLANE_KEY }}
      MATCH_PASSWORD: ${{ secrets.MATCH_PASSWORD }}
      TEAMID: ${{ secrets.TEAMID }}
    steps:
      - name: Select Xcode version
        run: sudo xcode-select --switch /Applications/Xcode_26.2.app/Contents/Developer

      - uses: actions/checkout@v5

      - name: Set up Ruby
        uses: ruby/setup-ruby@v1
        with:
          ruby-version: 3.1
          bundler-cache: true

      - name: Validate secret formats
        run: |
          set -o pipefail
          if [ -z "$TEAMID" ] || [ ${#TEAMID} -ne 10 ] || ! [[ $TEAMID =~ ^[A-Z0-9]+$ ]]; then
            echo "::error::TEAMID is unset or not a 10-character uppercase-alphanumeric Apple Team ID."
            exit 1
          fi
          if [ -z "$MATCH_PASSWORD" ]; then
            echo "::error::MATCH_PASSWORD is unset or empty."
            exit 1
          fi
          if [ -z "$FASTLANE_ISSUER_ID" ] || [ -z "$FASTLANE_KEY_ID" ] || [ -z "$FASTLANE_KEY" ]; then
            echo "::error::One of FASTLANE_ISSUER_ID, FASTLANE_KEY_ID, FASTLANE_KEY is unset or empty."
            exit 1
          fi

      - name: Validate App Store Connect access and Match decryption
        run: bundle exec fastlane validate_secrets
```

- [ ] **Step 6: Write `.github/workflows/add_identifiers.yml`**

```yaml
name: Add Identifiers
run-name: Add Identifiers (${{ github.ref_name }})
on:
  workflow_dispatch:

jobs:
  validate:
    name: Validate
    uses: ./.github/workflows/validate_secrets.yml
    secrets: inherit

  identifiers:
    name: Add Identifiers
    needs: validate
    runs-on: macos-26
    steps:
      - name: Select Xcode version
        run: sudo xcode-select --switch /Applications/Xcode_26.2.app/Contents/Developer
      - uses: actions/checkout@v5
      - name: Set up Ruby
        uses: ruby/setup-ruby@v1
        with:
          ruby-version: 3.1
          bundler-cache: true
      - name: Fastlane identifiers
        run: bundle exec fastlane identifiers
        env:
          TEAMID: ${{ secrets.TEAMID }}
          GH_PAT: ${{ secrets.GH_PAT }}
          MATCH_PASSWORD: ${{ secrets.MATCH_PASSWORD }}
          FASTLANE_KEY_ID: ${{ secrets.FASTLANE_KEY_ID }}
          FASTLANE_ISSUER_ID: ${{ secrets.FASTLANE_ISSUER_ID }}
          FASTLANE_KEY: ${{ secrets.FASTLANE_KEY }}
```

- [ ] **Step 7: Write `.github/workflows/create_certs.yml`**

```yaml
name: Create Certificates
run-name: Create Certificates (${{ github.ref_name }})
on: [workflow_call, workflow_dispatch]

jobs:
  validate:
    name: Validate
    uses: ./.github/workflows/validate_secrets.yml
    secrets: inherit

  create_certs:
    name: Certificates
    needs: validate
    runs-on: macos-26
    steps:
      - name: Select Xcode version
        run: sudo xcode-select --switch /Applications/Xcode_26.2.app/Contents/Developer
      - uses: actions/checkout@v5
      - name: Set up Ruby
        uses: ruby/setup-ruby@v1
        with:
          ruby-version: 3.1
          bundler-cache: true
      - name: Fastlane certs
        run: bundle exec fastlane certs
        env:
          TEAMID: ${{ secrets.TEAMID }}
          GH_PAT: ${{ secrets.GH_PAT }}
          MATCH_PASSWORD: ${{ secrets.MATCH_PASSWORD }}
          FASTLANE_KEY_ID: ${{ secrets.FASTLANE_KEY_ID }}
          FASTLANE_ISSUER_ID: ${{ secrets.FASTLANE_ISSUER_ID }}
          FASTLANE_KEY: ${{ secrets.FASTLANE_KEY }}
```

- [ ] **Step 8: Write `.github/workflows/build.yml`**

```yaml
name: Build & Release
run-name: Build & Release (${{ github.ref_name }})
on:
  push:
    branches: ["main"]
  workflow_dispatch:

jobs:
  check_certs:
    name: Check certificates
    uses: ./.github/workflows/create_certs.yml
    secrets: inherit

  build:
    name: Build and upload to TestFlight
    needs: check_certs
    runs-on: macos-26
    steps:
      - name: Select Xcode version
        run: sudo xcode-select --switch /Applications/Xcode_26.2.app/Contents/Developer
      - uses: actions/checkout@v5
      - name: Set up Ruby
        uses: ruby/setup-ruby@v1
        with:
          ruby-version: 3.1
          bundler-cache: true
      - name: Build and upload to TestFlight
        run: bundle exec fastlane beta
        env:
          TEAMID: ${{ secrets.TEAMID }}
          GH_PAT: ${{ secrets.GH_PAT }}
          MATCH_PASSWORD: ${{ secrets.MATCH_PASSWORD }}
          FASTLANE_KEY_ID: ${{ secrets.FASTLANE_KEY_ID }}
          FASTLANE_ISSUER_ID: ${{ secrets.FASTLANE_ISSUER_ID }}
          FASTLANE_KEY: ${{ secrets.FASTLANE_KEY }}
```

- [ ] **Step 9: Commit**

```bash
git add .github/ios.yml fastlane/Matchfile fastlane/Appfile fastlane/Fastfile .github/workflows/validate_secrets.yml .github/workflows/add_identifiers.yml .github/workflows/create_certs.yml .github/workflows/build.yml
git commit -m "Replace non-functional ios.yml with LoopKit-style API-key-based TestFlight pipeline"
```

- [ ] **Step 10: One-time manual App Store Connect setup**

Following LoopDocs' documented one-time setup: in App Store Connect, create the app listing for bundle ID `com.<TEAMID>.BGGlasses` (personal use — not for public distribution), and create an internal TestFlight testing group with your own Apple ID as a tester. This is a manual step LoopDocs describes as required and not automatable via these workflows.

- [ ] **Step 11: Set the six required GitHub secrets** (replacing the old, unused `MATCH_PASSWORD`/`APPLE_ID`/`APPLE_TEAM_ID`/`APPLE_ITC_TEAM_ID`/`APP_SPECIFIC_PASSWORD` set)

```bash
gh secret set TEAMID              # your 10-character Apple Developer Team ID
gh secret set GH_PAT               # a GitHub PAT with 'repo' scope, for Match-Secrets access
gh secret set FASTLANE_ISSUER_ID   # from App Store Connect > Users and Access > Integrations > Keys
gh secret set FASTLANE_KEY_ID      # from the same page
gh secret set FASTLANE_KEY         # contents of the downloaded API key .p8 file, including BEGIN/END lines
gh secret set MATCH_PASSWORD       # a password you choose, to encrypt/decrypt the Match-Secrets contents
```

- [ ] **Step 12: Run and watch "Validate Secrets"**

```bash
gh workflow run validate_secrets.yml
gh run watch $(gh run list --workflow=validate_secrets.yml --limit=1 --json databaseId --jq '.[0].databaseId') --exit-status
```

Expected: exits 0. If it fails, fix the specific secret the error message names and re-run — don't proceed to the next step until this passes.

- [ ] **Step 13: Run and watch "Add Identifiers"** (one-time — registers the bundle ID in App Store Connect)

```bash
gh workflow run add_identifiers.yml
gh run watch $(gh run list --workflow=add_identifiers.yml --limit=1 --json databaseId --jq '.[0].databaseId') --exit-status
```

Expected: exits 0.

- [ ] **Step 14: Run and watch "Create Certificates"** (one-time — creates the Distribution certificate and provisioning profile, stored encrypted in Match-Secrets)

```bash
gh workflow run create_certs.yml
gh run watch $(gh run list --workflow=create_certs.yml --limit=1 --json databaseId --jq '.[0].databaseId') --exit-status
```

Expected: exits 0.

- [ ] **Step 15: Push to trigger the build and TestFlight upload**

```bash
git push origin main
```

- [ ] **Step 16: Watch the build**

```bash
gh run watch $(gh run list --workflow=build.yml --limit=1 --json databaseId --jq '.[0].databaseId') --exit-status
```

Expected: exits 0, build uploaded to TestFlight.

- [ ] **Step 17: Install via TestFlight on your iPhone**

Open the TestFlight app on your iOS 26 iPhone, install the new build.

- [ ] **Step 18: Grant permissions and configure settings on-device**

Launch the app, go to Settings, enter your real Nightscout URL and API token, set your wake phrase, save. Grant microphone and speech-recognition permissions when prompted.

- [ ] **Step 19: Hands-on verification checklist** (matches the spec's "Testing" and "Open risks" sections — record results, don't just eyeball it)

- [ ] With the app open (foregrounded) and glasses connected via Bluetooth, say your wake phrase + "blood sugar." Confirm the reply is heard through the glasses' speakers, not the phone.
- [ ] Background the app (press the home button, don't force-quit), wait 30 seconds, repeat the same query. Confirm it still works — this is the core hard requirement from the spec.
- [ ] Repeat the background test while driving (as a passenger, for safety), biking, and cooking — the three scenarios the spec calls out — noting whether the wake phrase is reliably picked up in each.
- [ ] Test with AirPods connected instead of the glasses — confirm mic input and reply output both route to the AirPods.
- [ ] Ask a carbs query and an insulin query, confirming both speak correctly.
- [ ] Temporarily use an invalid API token to confirm the "Sorry, I couldn't reach the server" fallback is spoken rather than silence.
- [ ] Leave the app running in the background for an extended period (an hour or more) and confirm the session is still listening afterward — this was flagged as an open risk in the spec (whether iOS keeps the background audio session alive that long).

- [ ] **Step 20: Record findings**

Note any failures or surprises found above — particularly anything under "Open risks" in the spec — so they can be triaged as follow-up work rather than silently accepted.
