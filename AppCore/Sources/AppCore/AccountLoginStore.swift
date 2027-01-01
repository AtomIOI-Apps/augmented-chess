// Where the phone keeps its session token: the keychain, on this phone only.

import Foundation
#if canImport(Security)
import Security
#endif

@MainActor
protocol AccountLoginStore: AnyObject {
    var login: AccountLogin? { get set }
}

@MainActor
final class MemoryLoginStore: AccountLoginStore {
    var login: AccountLogin?
    init() {}
}

#if canImport(Security)
@MainActor
final class KeychainLoginStore: AccountLoginStore {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "augmented-chess.account", kSecAttrAccount: "login",
    ]

    var login: AccountLogin? {
        get {
            var query = Self.query
            query[kSecReturnData] = true
            var found: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return try? JSONDecoder().decode(AccountLogin.self, from: data)
        }
        set {
            SecItemDelete(Self.query as CFDictionary)
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else { return }
            var item = Self.query
            item[kSecValueData] = data
            item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
#endif
