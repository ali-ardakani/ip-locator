import Foundation

func runMigrationTests() {
    // Throwaway preference domains: the real ones are never touched.
    let old = "ipguard-test-old-\(UUID().uuidString)", new = "ipguard-test-new-\(UUID().uuidString)"
    defer { for d in [old, new] { UserDefaults.standard.removePersistentDomain(forName: d) } }
    let o = UserDefaults(suiteName: old)!, n = UserDefaults(suiteName: new)!
    o.set(true, forKey: "blockInIran")
    o.set("vpn.example.com:443", forKey: "vpnServer")
    o.set(["en0=192.168.1.4": "IR"], forKey: "directCountries")
    o.synchronize()

    checkEqual(migrateSettings(from: old, to: n), 3, "copies every setting of the old name")
    checkEqual(n.bool(forKey: "blockInIran"), true, "a flag")
    checkEqual(n.string(forKey: "vpnServer"), "vpn.example.com:443", "a string")
    checkEqual(n.dictionary(forKey: "directCountries") as? [String: String], ["en0=192.168.1.4": "IR"], "a dictionary")
    check(n.object(forKey: "NSGlobalDomainKeyThatIsNotOurs") == nil, "nothing from the global domain")

    // Only once: later changes under the new name are never overwritten.
    n.set(false, forKey: "blockInIran")
    checkEqual(migrateSettings(from: old, to: n), 0, "only once")
    checkEqual(n.bool(forKey: "blockInIran"), false, "the new setting stays")

    let empty = UserDefaults(suiteName: "ipguard-test-empty-\(UUID().uuidString)")!
    checkEqual(migrateSettings(from: "ipguard-test-missing-\(UUID().uuidString)", to: empty), 0, "no old settings")
}
