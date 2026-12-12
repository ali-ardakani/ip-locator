import Foundation

func runHelperTests() {
    let fm = FileManager.default
    let t = fm.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)")
    let bundled = t.appendingPathComponent("bundle"), installed = t.appendingPathComponent("installed")
    try! fm.createDirectory(at: bundled, withIntermediateDirectories: true)
    try! fm.createDirectory(at: installed, withIntermediateDirectories: true)
    let helper = t.appendingPathComponent("iplocator-vpn-root").path, sudoers = t.appendingPathComponent("sudoers").path
    func write(_ path: String, _ s: String) { try! s.write(toFile: path, atomically: true, encoding: .utf8) }
    write(bundled.appendingPathComponent("iplocator-vpn-root").path, "helper v2")
    write(bundled.appendingPathComponent("VERSION").path, "openconnect 9.21 abc")
    func upToDate(_ host: String?) -> Bool {
        dkHelperUpToDate(bundled: bundled, installedDir: installed.path, helper: helper, sudoers: sudoers, host: host)
    }
    check(!upToDate("vpn.example.com"), "nothing installed")
    write(helper, "helper v2"); write(sudoers, "rule")
    write(installed.appendingPathComponent("VERSION").path, "openconnect 9.21 abc")
    write(installed.appendingPathComponent("allowed-host").path, "vpn.example.com\n")
    check(upToDate("vpn.example.com"), "same helper, same files, same server")
    check(!upToDate("other.example.com"), "server changed in Settings")
    check(!upToDate(nil), "no server set")
    write(installed.appendingPathComponent("VERSION").path, "openconnect 9.20 old")
    check(!upToDate("vpn.example.com"), "app updated with another openconnect")
    write(installed.appendingPathComponent("VERSION").path, "openconnect 9.21 abc")
    write(helper, "helper v1")
    check(!upToDate("vpn.example.com"), "old helper (an older install)")
    write(helper, "helper v2"); try? fm.removeItem(atPath: sudoers)
    check(!upToDate("vpn.example.com"), "sudoers rule missing")
    try? fm.removeItem(at: t)
}
