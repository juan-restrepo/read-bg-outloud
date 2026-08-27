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
        static let debugModeEnabled = "debugModeEnabled"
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

    /// When on, `ViewController` wires `QueryDispatcher.onDebugEvent` into a `DebugLogStore`
    /// so a caregiver can check what the recognizer actually heard. Off by default so normal
    /// use doesn't pay for it.
    var debugModeEnabled: Bool {
        get { store.string(forKey: Key.debugModeEnabled) == "1" }
        set { store.setString(newValue ? "1" : "0", forKey: Key.debugModeEnabled) }
    }
}
