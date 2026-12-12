import Foundation

func runOpenConnectTests() {
    let out = """
    COOKIE='ab'\\''c'
    HOST='203.0.113.10'
    CONNECT_URL='https://vpn.acme.com:28015/'
    FINGERPRINT='pin-sha256:xyz='
    RESOLVE='vpn.acme.com:203.0.113.10'
    """
    let r = parseAuthenticateOutput(out)
    checkEqual(r?.cookie, "ab'c", "cookie with an escaped quote")
    checkEqual(r?.fingerprint, "pin-sha256:xyz=", "fingerprint")
    checkEqual(r?.connectURL, "https://vpn.acme.com:28015/", "connect URL")
    checkEqual(r?.resolve, "vpn.acme.com:203.0.113.10", "resolve")
    let noResolve = out.split(separator: "\n").filter { !$0.hasPrefix("RESOLVE") }.joined(separator: "\n")
    check(parseAuthenticateOutput(noResolve)?.resolve == nil, "resolve is optional")
    check(parseAuthenticateOutput("HOST='x'\nFINGERPRINT='y'\nCONNECT_URL='z'") == nil, "no cookie, no result")

    checkEqual(serverHost("vpn.acme.com:28015"), "vpn.acme.com", "host without port")
    checkEqual(serverHost("https://vpn.x.com/group"), "vpn.x.com", "host from a URL with a path")
    checkEqual(serverHost("  vpn.x.com  "), "vpn.x.com", "spaces trimmed")
    check(serverHost("") == nil, "empty server")
    check(serverHost("not a host!") == nil, "invalid server")

    // Sign-in runs the root-owned copy (quarantine cleared at install; the copy inside a downloaded app is
    // quarantined and macOS kills it); only vpn-sso, a shell script that runs the app itself, is in the bundle.
    checkEqual(DKPaths.signInOpenconnect, "/Library/PrivilegedHelperTools/iplocator-vpn/bin/openconnect", "sign-in uses the root-owned copy")
    let sso = URL(fileURLWithPath: "/Users/a b/Applications/IP Locator.app/Contents/Resources/openconnect/vpn-sso")
    let args = authenticateArguments(ssoBrowser: sso, server: "vpn.acme.com:28015", user: "u@x", tokenFile: nil)
    checkEqual(args.first, "--authenticate", "authenticate first")
    check(args.contains("--external-browser=\(sso.path)"), "path with spaces stays one argument")
    check(args.contains("--cafile=/Library/PrivilegedHelperTools/iplocator-vpn/cert.pem"), "CA file from the root-owned copy")
    check(args.contains("--user=u@x") && args.contains("--passwd-on-stdin"), "username and password for plain AnyConnect login")
    check(!args.contains { $0.hasPrefix("--token-mode") }, "no 2FA options without a token file")
    checkEqual(args.last, "vpn.acme.com:28015", "server last")
    let with2FA = authenticateArguments(ssoBrowser: sso, server: "s", user: "u", tokenFile: "/tmp/t")
    check(with2FA.contains("--token-mode=totp") && with2FA.contains("--token-secret=@/tmp/t"), "2FA secret read from a file, not the command line")
}
