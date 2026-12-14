import Foundation

/// A fake server: every request the sign-in makes is answered by `StubServer.handler`.
final class StubServer: URLProtocol {
    struct Reply { var status = 200; var headers: [String: String] = [:]; var body = ""; var fail: URLError.Code? = nil }
    nonisolated(unsafe) static var handler: (URLRequest, String) -> Reply = { _, _ in Reply(status: 404) }
    nonisolated(unsafe) static var seen: [(URLRequest, String)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let s = request.httpBodyStream {
            s.open(); defer { s.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; body.append(buf, count: n) }
        }
        let text = String(decoding: body, as: UTF8.self)
        StubServer.seen.append((request, text))
        let r = StubServer.handler(request, text)
        if let code = r.fail {  // unreachable, as when IP Guard blocks the host
            client?.urlProtocol(self, didFailWithError: URLError(code, userInfo: [NSURLErrorFailingURLErrorKey: request.url!]))
            return
        }
        let resp = HTTPURLResponse(url: request.url!, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: r.headers)!
        if (300..<400).contains(r.status), let loc = r.headers["Location"], let to = URL(string: loc, relativeTo: request.url) {
            var next = URLRequest(url: to.absoluteURL)
            next.httpMethod = "GET"
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: resp)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(r.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func formValues(_ body: String) -> [String: String] {
    var out: [String: String] = [:]
    for pair in body.split(separator: "&") {
        let kv = pair.split(separator: "=", maxSplits: 1).map {
            String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
        }
        out[kv[0]] = kv.count > 1 ? kv[1] : ""
    }
    return out
}

private func cookieHeader(_ r: URLRequest) -> String { r.value(forHTTPHeaderField: "Cookie") ?? "" }

private func stubConfig() -> URLSessionConfiguration {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [StubServer.self]
    return c
}

private let loginPage = """
<html><form method="post" id="loginForm" action="/adfs/ls/?client-request-id=1&amp;wa=2">
<input id="userNameInput" name="UserName" type="email" value="">
<input name="Password" type="password"><input name="AuthMethod" type="hidden" value="">
<input type="checkbox" name="Kmsi" value="true"><input type="submit" name="go" value="Sign in"></form></html>
"""
private let presetPage = #"<form id="presetForm" action="/adfs/preset"><input type="hidden" name="useragent"><input name="userlanguage"></form>"#
private let codePage = #"<form id="IdentificationForm" action="/adfs/mfa"><input name="totp" type="text"><input type="hidden" name="ctx" value="a&#x2F;b"></form>"#
/// Digikala's ADFS opening a biometric sign-in first, its method choice, and the biometric enrollment offer
/// after the code.
private let biometricPage = """
<title>Multi Factor Authentication</title><form id="options" method="post" action="/adfs/options"><input name="AuthMethod" type="hidden"></form>
<form id="refreshbiometricForm" method="post" action="/adfs/bio"><input type="hidden" name="Context" value="ctx1">
<input type="hidden" name="selectedlink" value=""></form><p>To login with your biometric device, click "Sign In"</p>
"""
private let choosePage = """
<form id="ChooseMethodForm" method="post" action="/adfs/choose"><input type="hidden" name="Context" value="ctx2">
<input type="radio" name="selectedradio" value="1"><input type="hidden" name="selected" value="">
<input type="submit" name="Continue" value="Send Code"></form>
"""
private let enrollPage = """
<form id="enrollbiometricsForm" method="post" action="/adfs/enroll"><input type="hidden" name="Context" value="ctx3">
<input type="hidden" name="AuthMethod" value="Biometric"><input type="hidden" name="jserror" value="">
<input type="hidden" name="publicKey" value="pk"><input type="submit" name="register" value="Register"></form>
"""
private let samlPage = """
<script>document.cookie="webvpnlogin=" + "1";</script>
<form name="hiddenform" action="https://vpn.example/saml"><input type="hidden" name="SAMLResponse" value="PHNhbWw+"></form>
"""

func runADFSTests() {
    // Parsing.
    let forms = parseForms(loginPage + codePage)
    checkEqual(forms["loginForm"]?.action, "/adfs/ls/?client-request-id=1&wa=2", "entities decoded in action")
    checkEqual(forms["loginForm"]?.fields.keys.sorted(), ["AuthMethod", "Password", "UserName"], "checkbox and submit skipped")
    checkEqual(forms["IdentificationForm"]?.fields["ctx"], "a/b", "numeric entity decoded")
    checkEqual(parseForms(samlPage)["hiddenform"]?.fields["SAMLResponse"], "PHNhbWw+", "form found by name")
    let sc = scriptCookies(#"document.cookie="a=" + "b"; x; document.cookie = "MSISAuth=xyz; path=/""#)
    checkEqual(sc.map { $0.0 }, ["a", "MSISAuth"], "script cookie names")
    checkEqual(sc.map { $0.1 }, ["b", "xyz"], "script cookie values")

    let secret = Data("12345678901234567890".utf8)
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let creds = DKCredentials(username: "me@acme.com", password: "p@ss word", totpSecret: secret)
    let code = totp(secret: secret, time: now)

    /// The whole ADFS flow; `rejectPassword` / `rejectCode` / `handoffStatus` make it fail on purpose.
    func flow(rejectPassword: Bool = false, rejectCode: Bool = false, handoffStatus: Int = 200,
              biometricFirst: Bool = false, offerEnrollment: Bool = false) -> StubServer.Reply.Type {
        StubServer.seen = []
        StubServer.handler = { req, body in
            let url = req.url!.absoluteString, f = formValues(body)
            switch (req.httpMethod ?? "GET", req.url!.path) {
            case ("GET", "/sso"): return .init(body: loginPage)
            case ("POST", "/adfs/ls"):  // URL.path drops the trailing slash
                if rejectPassword { return .init(body: loginPage) }
                guard url.contains("client-request-id=1&wa=2"), f["UserName"] == creds.username,
                      f["Password"] == creds.password, f["AuthMethod"] == "FormsAuthentication" else { return .init(status: 400) }
                return .init(status: 302, headers: ["Location": "/adfs/preset-page", "Set-Cookie": "MSISAuth=abc; Path=/"])
            case ("GET", "/adfs/preset-page"):
                return cookieHeader(req).contains("MSISAuth=abc") ? .init(body: presetPage) : .init(status: 401)
            case ("POST", "/adfs/preset"):
                guard f["userlanguage"] == "en-US", f["useragent"]?.hasPrefix("Mozilla/5.0") == true else { return .init(status: 400) }
                return .init(body: biometricFirst ? biometricPage : codePage)
            case ("POST", "/adfs/options"):
                return .init(status: 400)  // never used
            case ("POST", "/adfs/bio"):
                guard f["selectedlink"] == "3", f["Context"] == "ctx1" else { return .init(status: 400) }
                return .init(body: choosePage)
            case ("POST", "/adfs/choose"):
                guard f["selectedradio"] == "0", f["selected"] == "0", f["Continue"] == "Send Code", f["Context"] == "ctx2"
                else { return .init(status: 400) }
                return .init(body: codePage)
            case ("POST", "/adfs/enroll"):
                guard f == ["Context": "ctx3", "AuthMethod": "Biometric", "jserror": "", "selected": "1", "cancel": "Cancel"]
                else { return .init(status: 400) }
                return .init(body: samlPage)
            case ("POST", "/adfs/mfa"):
                if rejectCode || f["totp"] != code { return .init(body: codePage) }
                return .init(body: offerEnrollment ? enrollPage : samlPage)
            case ("POST", "/saml"):
                guard cookieHeader(req).contains("webvpnlogin=1"), f["SAMLResponse"] == "PHNhbWw+" else { return .init(status: 400) }
                return .init(headers: ["Set-Cookie": "acSamlv2Token=TOK%2Fen; Path=/"], body: "<html>done</html>")
            case ("GET", let p) where p.hasPrefix("/api/sso/"):
                return .init(status: handoffStatus)
            default: return .init(status: 404)
            }
        }
        return StubServer.Reply.self
    }

    var lastSignInHost: String?
    var lastUnreachableHost: String?
    func runSignIn() -> Error? {
        var sleeps = 0
        let signIn = ADFSSignIn(credentials: creds, session: stubConfig(), clock: { now }, sleep: { _ in sleeps += 1 })
        let done = DispatchSemaphore(value: 0)
        var err: Error?
        Task { do { try await signIn.run(ssoURL: URL(string: "https://vpn.example/sso")!) } catch { err = error }; done.signal() }
        done.wait()
        lastSleeps = sleeps
        lastSignInHost = signIn.signInHost
        lastUnreachableHost = signIn.unreachableHost
        return err
    }
    var lastSleeps = 0

    // The VPN server sends the sign-in to an ADFS host that cannot be reached (IP Guard blocks it):
    // the sign-in says which host, so IP Guard can open it for the next try.
    StubServer.handler = { r, _ in
        r.url?.host == "vpn.example" ? .init(status: 302, headers: ["Location": "https://sso.corp.test/adfs/ls/?SAMLRequest=x"])
                                     : .init(fail: .cannotConnectToHost)
    }
    check(runSignIn() != nil, "an unreachable sign-in page fails")
    checkEqual(lastUnreachableHost, "sso.corp.test", "and names the host it could not reach")
    checkEqual(lastSignInHost, nil, "no login page was seen")

    _ = flow()
    let ok = runSignIn()
    check(ok == nil, "the whole flow signs in (\(ok.map { "\($0)" } ?? "ok"))")
    checkEqual(StubServer.seen.compactMap { $0.0.httpMethod == "POST" ? $0.0.url?.path : nil },
               ["/adfs/ls", "/adfs/preset", "/adfs/mfa", "/saml"],
               "code page first: no biometric, method choice or enrollment steps")
    checkEqual(lastSignInHost, "vpn.example", "remembers the sign-in page's host (kept open by IP Guard)")
    checkEqual(lastUnreachableHost, nil, "nothing was unreachable")
    let handoff = StubServer.seen.last?.0.url
    checkEqual(handoff?.host, "localhost", "token handed to openconnect on localhost")
    checkEqual(handoff?.port, 29786, "on openconnect's port")
    checkEqual(handoff?.path, "/api/sso/TOK/en", "with the token")
    checkEqual(URLComponents(url: handoff!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
               "https://vpn.example/+CSCOE+/saml_ac_login.html?done=1", "and the return URL")

    _ = flow(rejectPassword: true)
    checkEqual((runSignIn() as? ADFSError)?.description,
               "ADFS rejected the username or password. If your password changed, enter it again in Settings → VPN.",
               "wrong password says where to fix it")

    _ = flow(rejectCode: true)
    checkEqual((runSignIn() as? ADFSError)?.description,
               "ADFS rejected the verification code; check the 2FA secret in Settings → VPN and the Mac clock",
               "rejected code fails after one retry")
    checkEqual(lastSleeps, 1, "waits once for the next 30-second code")

    // Biometric first: "Sign in another way", the authenticator app, the code; the biometric form is never
    // signed in with, and the enrollment offer afterwards is cancelled.
    _ = flow(biometricFirst: true, offerEnrollment: true)
    let bio = runSignIn()
    check(bio == nil, "biometric first: switches to the code and signs in (\(bio.map { "\($0)" } ?? "ok"))")
    checkEqual(StubServer.seen.compactMap { $0.0.httpMethod == "POST" ? $0.0.url?.path : nil },
               ["/adfs/ls", "/adfs/preset", "/adfs/bio", "/adfs/choose", "/adfs/mfa", "/adfs/enroll", "/saml"],
               "skip biometric, choose the app, send the code, cancel enrollment")

    _ = flow(handoffStatus: 500)
    checkEqual((runSignIn() as? ADFSError)?.description, "openconnect refused the login token (HTTP 500)", "handoff refused")
}
