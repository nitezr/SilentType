import Foundation
import Security

/// The Claude API key lives in your login keychain, never in the settings file.
public enum Keychain {
    static let service = "com.nitezr.silenttype"
    static let account = "anthropic-api-key"

    public static var claudeKey: String? {
        get {
            var item: CFTypeRef?
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                        kSecAttrAccount as String: account, kSecReturnData as String: true]
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
            return key
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                       kSecAttrAccount as String: account]
            SecItemDelete(base as CFDictionary)
            guard let key = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(key.utf8)
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
