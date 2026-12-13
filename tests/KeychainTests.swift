import Foundation

/// Runs a program, returns its exit status and output.
func runTool(_ path: String, _ args: [String], input: String? = nil) -> (status: Int32, out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe(), inp = Pipe()
    p.standardOutput = out
    p.standardInput = inp
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return (-1, "") }
    inp.fileHandleForWriting.write(Data((input ?? "").utf8))
    try? inp.fileHandleForWriting.close()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

func runKeychainTests() {
    // A throwaway item through the test reader (tests/run.sh): the real iplocator-vpn-* items are never touched.
    let service = "ip-locator-test-\(UUID().uuidString)"
    check(DKKeychain.get(service) == nil, "missing item reads as nil")
    check(!DKKeychain.has(service), "missing item is not there")
    check(DKKeychain.set(service, "a"), "set a new item")
    check(DKKeychain.has(service), "the item is there (checked without reading the secret)")
    checkEqual(DKKeychain.get(service), "a", "read it back")
    check(DKKeychain.set(service, "pä ss\nword 🔑"), "overwrite it")
    checkEqual(DKKeychain.get(service), "pä ss\nword 🔑", "read the new value exactly")
    DKKeychain.delete(service)
    check(DKKeychain.get(service) == nil, "deleted")
    check(!DKKeychain.has(service), "deleted, not there")
    checkEqual(DKKeychain.username, "iplocator-vpn-username", "service names stay compatible")

    // The test reader works on test items only.
    checkEqual(runTool(DKKeychain.reader, ["get", "iplocator-vpn-password"]).status, 77, "the test reader refuses the real items")
    checkEqual(runTool(DKKeychain.reader, ["read", service]).status, 64, "unknown command")
    checkEqual(runTool(DKKeychain.reader, []).status, 64, "no command")

    // The shipped reader answers only IP Locator itself: run from the tests it refuses, and says nothing.
    let shipped = runTool(shippedKeychainReader, ["get", "iplocator-vpn-password"])
    checkEqual(shipped.status, 77, "the shipped reader refuses other programs")
    checkEqual(shipped.out, "", "and prints nothing")
    checkEqual(runTool(shippedKeychainReader, ["set", "iplocator-vpn-password"], input: "x").status, 77, "nor writes for them")
}
