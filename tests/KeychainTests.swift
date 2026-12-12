import Foundation

func runKeychainTests() {
    // A throwaway item: the real iplocator-vpn-* items are never touched by tests.
    let service = "ip-locator-test-\(UUID().uuidString)"
    check(DKKeychain.get(service) == nil, "missing item reads as nil")
    check(DKKeychain.set(service, "a"), "set a new item")
    checkEqual(DKKeychain.get(service), "a", "read it back")
    check(DKKeychain.set(service, "b"), "overwrite it")
    checkEqual(DKKeychain.get(service), "b", "read the new value")
    DKKeychain.delete(service)
    check(DKKeychain.get(service) == nil, "deleted")
    checkEqual(DKKeychain.username, "iplocator-vpn-username", "service names stay compatible")
}
