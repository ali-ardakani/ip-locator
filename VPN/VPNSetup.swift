// Small pieces of Settings → VPN that do not need a window.
import Foundation

/// Which account to preselect when an authenticator export holds several: one whose issuer or name contains
/// the username's email domain (e.g. "acme" for me@acme.com) or a part of the server's name, else the first.
func defaultAccountIndex(_ accounts: [OTPAccount], serverHost: String?, username: String) -> Int {
    let generic: Set<String> = ["vpn", "www", "com", "net", "org", "ir", "io", "co", "mail"]
    func words(_ host: String) -> [String] {
        host.lowercased().split(separator: ".").map(String.init).filter { $0.count >= 3 && !generic.contains($0) }
    }
    let domain = username.split(separator: "@").dropFirst().first.map(String.init) ?? ""
    func matches(_ a: OTPAccount, _ word: String) -> Bool {
        (a.issuer + " " + a.name).lowercased().contains(word)
    }
    for word in words(domain) + words(serverHost ?? "") {
        if let i = accounts.firstIndex(where: { matches($0, word) }) { return i }
    }
    return 0
}

/// What IP Guard keeps reachable for the VPN while it blocks the internet: the server from Settings and the
/// sign-in page (ADFS) the last sign-in went through. Space-separated host names.
func vpnHostsToKeepOpen(server: String, signInHost: String?) -> String {
    [serverHost(server), signInHost].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
}

func accountLabel(_ a: OTPAccount) -> String {
    switch (a.issuer.isEmpty, a.name.isEmpty) {
    case (false, false): return "\(a.issuer) — \(a.name)"
    case (false, true): return a.issuer
    case (true, false): return a.name
    case (true, true): return "(no name)"
    }
}

/// "123456" → "123 456", easier to compare with the phone.
func formatCode(_ code: String) -> String {
    let half = code.count / 2
    return String(code.prefix(half)) + " " + String(code.suffix(code.count - half))
}

/// What to show on the button after a failed sign-in: the sign-in's own message ("vpn-sso: …") when there
/// is one, else openconnect's last line (the app's own "[time] …" lines skipped), else `fallback`.
func signInFailureMessage(log: String, fallback: String) -> String {
    let lines = log.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map { $0.trimmingCharacters(in: .whitespaces) }
    if let sso = lines.last(where: { $0.hasPrefix("vpn-sso: ") }) { return String(sso.dropFirst("vpn-sso: ".count)) }
    return lines.last(where: { !$0.isEmpty && !$0.hasPrefix("[") }) ?? fallback
}

/// Adds `host` to the space-separated sign-in hosts IP Guard keeps open: no duplicates (a host seen again
/// moves to the end), never the VPN server itself (always open anyway), at most the last four.
func addSignInHost(_ list: String?, _ host: String?, server: String) -> String? {
    var hosts = (list ?? "").split(separator: " ").map(String.init)
    guard let host, !host.isEmpty, host != serverHost(server) else { return list }
    hosts.removeAll { $0 == host }
    hosts.append(host)
    return hosts.suffix(4).joined(separator: " ")
}
