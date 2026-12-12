// Whether the root-owned copy of openconnect and the helper match what this app ships, for this server.
import Foundation

/// True when the installed helper is byte-for-byte the bundled one, the installed openconnect is the bundled
/// version, the sudoers rule exists, and the pinned server is the one in Settings. Otherwise the app reinstalls
/// (one admin password prompt) before connecting.
func dkHelperUpToDate(bundled: URL, installedDir: String, helper: String, sudoers: String, host: String?) -> Bool {
    let fm = FileManager.default
    guard let host,
          let wantHelper = fm.contents(atPath: bundled.appendingPathComponent("iplocator-vpn-root").path),
          let haveHelper = fm.contents(atPath: helper), wantHelper == haveHelper,
          let wantVersion = fm.contents(atPath: bundled.appendingPathComponent("VERSION").path),
          let haveVersion = fm.contents(atPath: installedDir + "/VERSION"), wantVersion == haveVersion,
          fm.fileExists(atPath: sudoers),
          let pinned = try? String(contentsOfFile: installedDir + "/allowed-host", encoding: .utf8)
    else { return false }
    return pinned.trimmingCharacters(in: .whitespacesAndNewlines) == host
}
