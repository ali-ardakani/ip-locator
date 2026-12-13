import Foundation

func runVPNSetupTests() {
    func acc(_ issuer: String, _ name: String) -> OTPAccount {
        OTPAccount(name: name, issuer: issuer, secret: Data([1, 2, 3]), algorithm: .sha1, digits: 6)
    }
    let ga = [acc("Google", "me@gmail.com"), acc("Acme", "me@acme.com"), acc("GitHub", "me")]
    checkEqual(defaultAccountIndex(ga, serverHost: "vpn.corp-services.ir", username: "me@acme.com"), 1,
               "account matching the username's email domain")
    checkEqual(defaultAccountIndex([acc("Google", "a"), acc("Acme VPN", "b")], serverHost: "vpn.acme.com", username: "me"), 1,
               "account matching the server's name")
    checkEqual(defaultAccountIndex([acc("Google", "a"), acc("GitHub", "b")], serverHost: "vpn.example.com", username: "x@example.com"), 0,
               "first account when nothing matches")
    checkEqual(defaultAccountIndex(ga, serverHost: nil, username: ""), 0, "no hints at all")

    // IP Guard keeps the VPN reachable while it blocks: the server from Settings and the sign-in page seen last time.
    checkEqual(vpnHostsToKeepOpen(server: "vpn.corp.ir:28015", signInHost: "sso.corp.com"), "vpn.corp.ir sso.corp.com", "server and sign-in host")
    checkEqual(vpnHostsToKeepOpen(server: "", signInHost: "sso.corp.com"), "sso.corp.com", "no server set")
    checkEqual(vpnHostsToKeepOpen(server: "", signInHost: nil), "", "nothing set up")
    // Sign-in hosts IP Guard keeps open: a short list, never the VPN server itself (always open anyway).
    let server = "vpn.corp.example:28015"
    checkEqual(addSignInHost(nil, "sso.corp.com", server: server), "sso.corp.com", "first sign-in host")
    checkEqual(addSignInHost("sso.corp.com", "vpn.corp.example", server: server), "sso.corp.com",
               "an unreachable VPN server does not replace the sign-in host")
    checkEqual(addSignInHost("sso.corp.com", "sso.corp.com", server: server), "sso.corp.com", "no duplicates")
    checkEqual(addSignInHost("a.com b.com", "a.com", server: server), "b.com a.com", "seen again: moves to the end")
    checkEqual(addSignInHost("a.com b.com c.com d.com", "e.com", server: server), "b.com c.com d.com e.com", "keeps the last four")
    checkEqual(addSignInHost("sso.corp.com", nil, server: server), "sso.corp.com", "nothing new")
    checkEqual(vpnHostsToKeepOpen(server: server, signInHost: "a.com b.com"), "vpn.corp.example a.com b.com", "all of them open")
    checkEqual(accountLabel(acc("Acme", "me@acme.com")), "Acme — me@acme.com", "label")
    checkEqual(accountLabel(acc("", "")), "(no name)", "label without names")
    checkEqual(formatCode("123456"), "123 456", "6-digit code shown in two halves")
    checkEqual(formatCode("12345678"), "1234 5678", "8-digit code")
}

func runSignInFailureTests() {
    let log = """
    [2026-12-12T10:00:00Z] signing in to vpn.acme.com:443 as me
    POST https://vpn.acme.com/
    Please complete the authentication process in the browser window.
    vpn-sso: ADFS rejected the username or password. If your password changed, enter it again in Settings → VPN.
    Socket accept cancelled
    """
    checkEqual(signInFailureMessage(log: log, fallback: "x"),
               "ADFS rejected the username or password. If your password changed, enter it again in Settings → VPN.",
               "the sign-in's own message wins over openconnect's last line")
    checkEqual(signInFailureMessage(log: "[t] signing in\nFailed to connect to host\n", fallback: "x"),
               "Failed to connect to host", "otherwise openconnect's last line")
    checkEqual(signInFailureMessage(log: "", fallback: "sign-in failed"), "sign-in failed", "empty log")
}

func runVPNSupportTests() {
    // The bundled openconnect is built for Apple Silicon and macOS 15; the rest of the app runs on Intel and macOS 13.
    check(vpnSupported(osMajor: 26, appleSilicon: true), "Apple Silicon, macOS 26")
    check(vpnSupported(osMajor: 15, appleSilicon: true), "Apple Silicon, macOS 15")
    check(!vpnSupported(osMajor: 14, appleSilicon: true), "macOS 14 is too old for the bundled openconnect")
    check(!vpnSupported(osMajor: 26, appleSilicon: false), "Intel Macs have no bundled openconnect")
    check(vpnSupported(), "this Mac")
}

func runSpeedTests() {
    checkEqual(speed(0), "0 KB/s", "no traffic reads 0, not \"Zero\"")
    checkEqual(speed(1_500_000), "1.5 MB/s", "megabytes")
}
