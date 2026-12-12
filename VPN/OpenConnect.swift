// Talking to openconnect: the bundled copy signs in as the user; the root helper connects.
import Foundation

struct DKAuthResult: Equatable {
    var cookie: String
    var fingerprint: String
    var connectURL: String
    var resolve: String?
}

/// What `openconnect --authenticate` prints: shell assignments like `COOKIE='...'` (a quote inside is `'\''`).
func parseAuthenticateOutput(_ s: String) -> DKAuthResult? {
    var values: [String: String] = [:]
    for line in s.split(whereSeparator: \.isNewline) {
        guard let eq = line.firstIndex(of: "=") else { continue }
        let name = String(line[..<eq])
        var raw = String(line[line.index(after: eq)...])
        // Shell single-quoting: 'ab'\''c' is ab'c.
        raw = raw.replacingOccurrences(of: "'\\''", with: "\u{0}")
        if raw.hasPrefix("'"), raw.hasSuffix("'"), raw.count >= 2 { raw = String(raw.dropFirst().dropLast()) }
        values[name] = raw.replacingOccurrences(of: "\u{0}", with: "'")
    }
    guard let cookie = values["COOKIE"], let fp = values["FINGERPRINT"], let url = values["CONNECT_URL"] else { return nil }
    return DKAuthResult(cookie: cookie, fingerprint: fp, connectURL: url, resolve: values["RESOLVE"])
}

/// The server's host name, from "host", "host:port" or a URL; nil when empty or not a host name.
func serverHost(_ server: String) -> String? {
    let t = server.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return nil }
    let host = URLComponents(string: t.contains("://") ? t : "https://" + t)?.host
    guard let h = host, !h.isEmpty, h.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil else { return nil }
    return h
}

enum DKPaths {
    /// The openconnect folder inside this app (built by bundle-openconnect.sh).
    static var bundled: URL { Bundle.main.resourceURL!.appendingPathComponent("openconnect") }
    /// Its root-owned copy, the only one ever run as root.
    static let installed = "/Library/PrivilegedHelperTools/iplocator-vpn"
    /// Signing in runs this root-owned copy too (as the user): the copy inside an app downloaded from a chat or
    /// a browser is quarantined, and macOS kills it; install cleared the quarantine on this one.
    static let signInOpenconnect = installed + "/bin/openconnect"
    static let helper = "/Library/PrivilegedHelperTools/iplocator-vpn-root"
    static let sudoers = "/etc/sudoers.d/iplocator-vpn"
}

/// `openconnect --authenticate` run as the user. A server that sends the user to ADFS gets vpn-sso (this app
/// in --vpn-sso mode) as the browser; a server that asks for username and password itself gets them from
/// --user and stdin, and the 2FA code from the secret in `tokenFile` (a file, so it is not visible in `ps`).
func authenticateArguments(ssoBrowser: URL, server: String, user: String, tokenFile: String?) -> [String] {
    ["--authenticate", "--protocol=anyconnect", "--non-inter",
     "--cafile=\(DKPaths.installed)/cert.pem", "--external-browser=\(ssoBrowser.path)",
     "--user=\(user)", "--passwd-on-stdin"]
        + (tokenFile.map { ["--token-mode=totp", "--token-secret=@\($0)"] } ?? [])
        + [server]
}

/// The bundled openconnect is built for Apple Silicon and macOS 15 (Homebrew's arm64_sequoia bottles);
/// the rest of the app also runs on Intel Macs and macOS 13.
func vpnSupported(osMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                  appleSilicon: Bool = {
                      #if arch(arm64)
                      return true
                      #else
                      return false
                      #endif
                  }()) -> Bool {
    appleSilicon && osMajor >= 15
}
