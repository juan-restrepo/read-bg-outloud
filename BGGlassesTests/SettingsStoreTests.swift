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

    func testDebugModeDefaultsToFalse() {
        let settings = SettingsStore(store: InMemoryKeyValueStore())
        XCTAssertFalse(settings.debugModeEnabled)
    }

    func testDebugModeIsSettable() {
        let settings = SettingsStore(store: InMemoryKeyValueStore())
        settings.debugModeEnabled = true
        XCTAssertTrue(settings.debugModeEnabled)
        settings.debugModeEnabled = false
        XCTAssertFalse(settings.debugModeEnabled)
    }

    func testKeychainStoreRoundTripsARealValue() {
        let store = KeychainStore(service: "com.8349MF4Y3L.BGGlasses.tests")
        store.setString("round-trip-value", forKey: "test-key")
        XCTAssertEqual(store.string(forKey: "test-key"), "round-trip-value")
        store.setString(nil, forKey: "test-key")
        XCTAssertNil(store.string(forKey: "test-key"))
    }
}
