import Foundation

func runReconnectTests() {
    // Waits grow, then stay at a minute.
    checkEqual(reconnectDelay(attempt: 1), 5, "first retry after 5 s")
    checkEqual(reconnectDelay(attempt: 2), 15, "second after 15 s")
    checkEqual(reconnectDelay(attempt: 3), 30, "third after 30 s")
    checkEqual(reconnectDelay(attempt: 4), 60, "then every minute")
    checkEqual(reconnectDelay(attempt: 9), 60, "still a minute")
    checkEqual(maxReconnectAttempts, 10, "ten tries")

    func decide(enabled: Bool = true, wantUp: Bool = true, _ from: DKState, _ to: DKState,
                attempts: Int = 0, error: String = "") -> ReconnectDecision {
        reconnectDecision(enabled: enabled, wantUp: wantUp, from: from, to: to, attempts: attempts, error: error)
    }
    // The server drops the VPN (a policy disconnect): reconnect.
    checkEqual(decide(.connected, .off), .retry(attempt: 1, after: 5), "dropped while connected")
    // A retry that failed for some other reason (no network): try again, a little later.
    checkEqual(decide(.connecting, .failed, attempts: 1, error: "Failed to connect to host"),
               .retry(attempt: 2, after: 15), "a failed retry is retried")
    // Disconnected by the user: never.
    checkEqual(decide(.disconnecting, .off), .nothing, "the user disconnected")
    checkEqual(decide(wantUp: false, .connected, .off), .nothing, "the user does not want it up")
    checkEqual(decide(enabled: false, .connected, .off), .nothing, "auto-reconnect turned off")
    // openconnect still running, only the tunnel is down: it reconnects by itself.
    checkEqual(decide(.connected, .connecting), .nothing, "openconnect is reconnecting by itself")
    checkEqual(decide(.off, .connecting), .nothing, "connecting")
    // Touch ID failed on "disconnect": the VPN is still up, nothing dropped.
    checkEqual(decide(.connected, .failed, error: "Authentication canceled"), .nothing, "a failed Touch ID is not a drop")
    checkEqual(decide(.off, .failed, error: "Touch ID unavailable"), .nothing, "a failed Touch ID before connecting")
    // The server refused the password or the code: stop, so the account is not locked out.
    let badPassword = "ADFS rejected the username or password. If your password changed, enter it again in Settings → VPN."
    let badCode = "ADFS rejected the verification code; check the 2FA secret in Settings → VPN and the Mac clock"
    for e in [badPassword, badCode, "Login failed.", "Authentication failed"] {
        guard case .giveUp(let why) = decide(.connecting, .failed, attempts: 1, error: e) else {
            check(false, "gives up on: \(e)"); continue
        }
        check(why.contains(e), "the reason keeps the server's message: \(e)")
    }
    // Ten tries, then stop.
    guard case .giveUp(let why) = decide(.connecting, .failed, attempts: 10, error: "Failed to connect to host") else {
        check(false, "gives up after 10 tries"); return
    }
    check(why.contains("10") && why.contains("Failed to connect to host"), "says how many tries and the last error")
    checkEqual(decide(.connecting, .failed, attempts: 9, error: "x"), .retry(attempt: 10, after: 60), "the tenth try")

    // Retries keep the log; only the last attempt explains a failure.
    let log = """
    [2026-12-13T10:00:00Z] signing in to vpn.acme.com as me
    dk-sso: ADFS did not return a SAML response
    [2026-12-13T10:01:00Z] auto-reconnect: try 2 in 15 s
    [2026-12-13T10:01:15Z] signing in to vpn.acme.com as me
    Failed to connect to host vpn.acme.com
    """
    let last = lastSignInAttempt(log)
    check(!last.contains("SAML"), "the earlier attempt is left out")
    checkEqual(signInFailureMessage(log: last, fallback: "?"), "Failed to connect to host vpn.acme.com", "the last attempt's error")
    checkEqual(lastSignInAttempt("no attempt here\n"), "no attempt here\n", "a log without attempts is kept whole")
}
