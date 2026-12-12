// The VPN credentials live in the login Keychain, as generic passwords for this macOS user.
import Foundation
import Security

enum DKKeychain {
    /// IPL_VPN_KEYCHAIN_PREFIX lets a check run against empty items without touching the real ones.
    private static let prefix = ProcessInfo.processInfo.environment["IPL_VPN_KEYCHAIN_PREFIX"] ?? ""
    static let username = prefix + "iplocator-vpn-username"
    static let password = prefix + "iplocator-vpn-password"
    static let totp = prefix + "iplocator-vpn-totp"

    private static func query(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: NSUserName()]
    }

    static func get(_ service: String) -> String? {
        var q = query(service)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func set(_ service: String, _ value: String) -> Bool {
        let data = Data(value.utf8)
        let status = SecItemUpdate(query(service) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var q = query(service)
        q[kSecValueData as String] = data
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ service: String) {
        SecItemDelete(query(service) as CFDictionary)
    }
}
