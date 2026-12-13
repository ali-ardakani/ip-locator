import Foundation

enum DKState { case off, connecting, connected, disconnecting, failed }

/// How many reconnects in a row before giving up.
let maxReconnectAttempts = 10

/// Seconds before reconnect try `attempt` (1-based): 5, 15, 30, then a minute.
func reconnectDelay(attempt: Int) -> TimeInterval {
    switch attempt {
    case ...1: return 5
    case 2: return 15
    case 3: return 30
    default: return 60
    }
}

enum ReconnectDecision: Equatable {
    case nothing
    case retry(attempt: Int, after: TimeInterval)
    case giveUp(String)
}

/// True when the server refused the username, password or 2FA code. Trying again would only
/// risk locking the account.
func signInWasRejected(_ message: String) -> Bool {
    let m = message.lowercased()
    return ["rejected the username or password", "rejected the verification code",
            "login failed", "authentication failed"].contains { m.contains($0) }
}

/// What to do when the VPN goes from `from` to `to`. It reconnects only a VPN the user wants up
/// (`wantUp`: they connected it and have not disconnected it since) that went off on its own, or whose
/// connecting failed. Other failures (Touch ID) leave the VPN as it was.
func reconnectDecision(enabled: Bool, wantUp: Bool, from: DKState, to: DKState,
                       attempts: Int, error: String) -> ReconnectDecision {
    let dropped = to == .off && from != .disconnecting
    let connectFailed = to == .failed && from == .connecting
    guard enabled, wantUp, dropped || connectFailed else { return .nothing }
    if to == .failed, signInWasRejected(error) {
        return .giveUp("Stopped reconnecting: \(error)")
    }
    if attempts >= maxReconnectAttempts {
        return .giveUp("Stopped reconnecting after \(attempts) tries. \(error)")
    }
    return .retry(attempt: attempts + 1, after: reconnectDelay(attempt: attempts + 1))
}

/// Reconnects append to the log: the part from the last "signing in to" line explains the latest failure.
func lastSignInAttempt(_ log: String) -> String {
    guard let r = log.range(of: "] signing in to ", options: .backwards) else { return log }
    let start = log[..<r.lowerBound].lastIndex(of: "\n").map { log.index(after: $0) } ?? log.startIndex
    return String(log[start...])
}
