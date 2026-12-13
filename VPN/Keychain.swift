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

    /// Reads and writes go through IPLocatorKeychain (keychain/), a small program that stays the same
    /// across app updates, so macOS's "Always Allow" for it lasts. Tests point this at a test build.
    static var reader = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("IPLocatorKeychain").path

    private static func runReader(_ args: [String], input: String? = nil) -> (status: Int32, out: Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: reader)
        p.arguments = args
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardInput = inp
        guard (try? p.run()) != nil else { return (-1, Data()) }
        inp.fileHandleForWriting.write(Data((input ?? "").utf8))
        try? inp.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, data)
    }

    static func get(_ service: String) -> String? {
        let r = runReader(["get", service])
        return r.status == 0 ? String(data: r.out, encoding: .utf8) : nil
    }

    /// Whether the item exists. Reads only its attributes, never the secret, so macOS does not ask
    /// for the Keychain password.
    static func has(_ service: String) -> Bool {
        var q = query(service)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }

    @discardableResult
    static func set(_ service: String, _ value: String) -> Bool {
        runReader(["set", service], input: value).status == 0
    }

    static func delete(_ service: String) {
        _ = runReader(["delete", service])
    }
}
