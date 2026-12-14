// Signs in to Microsoft ADFS for the VPN server: username and password, the 6-digit code, then the
// SAML response back to the server, whose login token goes to openconnect. 
import Foundation

struct HTMLForm {
    var action: String
    var fields: [String: String]
}

private func decodeEntities(_ s: String) -> String {
    guard s.contains("&") else { return s }
    var out = "", rest = Substring(s)
    while let amp = rest.firstIndex(of: "&") {
        out += rest[..<amp]
        let after = rest[amp...]
        if let semi = after.firstIndex(of: ";"), after.distance(from: amp, to: semi) <= 10 {
            let name = String(after[after.index(after: amp)..<semi])
            let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "#39": "'"]
            var ch: String? = named[name]
            if ch == nil, name.hasPrefix("#x") || name.hasPrefix("#X") { ch = UInt32(name.dropFirst(2), radix: 16).flatMap(UnicodeScalar.init).map(String.init) }
            if ch == nil, name.hasPrefix("#") { ch = UInt32(name.dropFirst()).flatMap(UnicodeScalar.init).map(String.init) }
            if let ch {
                out += ch
                rest = after[after.index(after: semi)...]
                continue
            }
        }
        out += "&"
        rest = after.dropFirst()
    }
    return out + rest
}

private func attributes(_ tag: String) -> [String: String] {
    let re = try! NSRegularExpression(pattern: #"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*(?:=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?"#)
    var out: [String: String] = [:]
    let ns = tag as NSString
    for m in re.matches(in: tag, range: NSRange(location: 0, length: ns.length)) {
        let name = ns.substring(with: m.range(at: 1)).lowercased()
        let value = (2...4).compactMap { m.range(at: $0).location != NSNotFound ? ns.substring(with: m.range(at: $0)) : nil }.first ?? ""
        if out[name] == nil { out[name] = decodeEntities(value) }
    }
    return out
}

/// Forms by id, else name, else "form<n>": their action and named inputs (checkboxes and submit buttons left out).
func parseForms(_ html: String) -> [String: HTMLForm] {
    let tagRE = try! NSRegularExpression(pattern: #"<(/?)(form|input)\b([^>]*)>"#, options: [.caseInsensitive])
    let ns = html as NSString
    var forms: [String: HTMLForm] = [:]
    var current: String?
    for m in tagRE.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
        let closing = !ns.substring(with: m.range(at: 1)).isEmpty
        let tag = ns.substring(with: m.range(at: 2)).lowercased()
        let attrs = attributes(ns.substring(with: m.range(at: 3)))
        if tag == "form" {
            if closing { current = nil; continue }
            let key = attrs["id"] ?? attrs["name"] ?? "form\(forms.count)"
            forms[key] = HTMLForm(action: attrs["action"] ?? "", fields: [:])
            current = key
        } else if let key = current, let name = attrs["name"], !closing,
                  !["checkbox", "submit"].contains(attrs["type"]?.lowercased() ?? "") {
            forms[key]?.fields[name] = attrs["value"] ?? ""
        }
    }
    return forms
}

/// Cookies a page sets from JavaScript (`document.cookie = "name=value"`), which a browser would keep.
func scriptCookies(_ html: String) -> [(String, String)] {
    let re = try! NSRegularExpression(pattern: #"document\.cookie\s*=\s*"([^=";]+)=(?:"\s*\+\s*")?([^";]*)"#)
    let ns = html as NSString
    return re.matches(in: html, range: NSRange(location: 0, length: ns.length)).map {
        (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2)))
    }
}

/// What a page is, for the log when ADFS shows something unexpected: where it is (no query, which can hold
/// tokens), its title, its forms (only their ids) and its visible text, shortened. Never field values.
func pageSummary(_ html: String, url: URL, forms: [String: HTMLForm]) -> String {
    func strip(_ s: String, _ pattern: String) -> String {
        s.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
    }
    func clean(_ s: String) -> String {
        decodeEntities(strip(s, #"<[^>]*>"#)).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
    let title = html.range(of: #"(?is)<title[^>]*>.*?</title>"#, options: .regularExpression).map { clean(String(html[$0])) } ?? ""
    var body = html
    for tag in ["script", "style", "noscript", "head"] { body = strip(body, "(?s)<\(tag)\\b.*?</\(tag)>") }
    var text = clean(body)
    if text.count > 800 { text = String(text.prefix(800)) + "…" }
    let path = (url.host ?? "?") + url.path
    return "\(path), title \"\(title)\", forms [\(forms.keys.sorted().joined(separator: ", "))], text \"\(text)\""
}

struct DKCredentials {
    var username: String
    var password: String
    var totpSecret: Data
}

enum ADFSError: Error, CustomStringConvertible {
    case noLoginForm(String), badPassword, noCodePage(String), badCode, noSAML, noToken, tokenRefused(Int)

    var description: String {
        switch self {
        case .noLoginForm(let host): return "no ADFS login form at \(host)"
        case .badPassword: return "ADFS rejected the username or password. If your password changed, enter it again in Settings → VPN."
        case .noCodePage(let page): return "the verification code page did not appear; ADFS showed instead: \(page)"
        case .badCode: return "ADFS rejected the verification code; check the 2FA secret in Settings → VPN and the Mac clock"
        case .noSAML: return "ADFS did not return a SAML response"
        case .noToken: return "the VPN server did not issue a login token"
        case .tokenRefused(let status): return "openconnect refused the login token (HTTP \(status))"
        }
    }
}

final class ADFSSignIn: NSObject, URLSessionTaskDelegate {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    static let autoSubmitForms = ["presetForm", "refreshForm", "bypassForm"]
    static let openconnectListener = "http://localhost:29786"

    private let credentials: DKCredentials
    private let clock: () -> Date
    private let sleep: (TimeInterval) async -> Void
    private var session: URLSession!
    private var cookies: [HTTPCookie] = []  // kept by hand, so cookies set on redirects are kept too
    private(set) var url = URL(string: "about:blank")!
    /// The host of the ADFS login page, once seen (IP Guard keeps it reachable for the next sign-in).
    private(set) var signInHost: String?
    /// The host a request could not reach (blocked by IP Guard, say), so it can be opened for the next try.
    private(set) var unreachableHost: String?
    private var html = ""
    private var forms: [String: HTMLForm] = [:]
    /// The MFA pages passed on the way to the code page, for the log when it does not appear.
    private var methodsNote = ""

    init(credentials: DKCredentials, session config: URLSessionConfiguration = .ephemeral,
         clock: @escaping () -> Date = Date.init,
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        self.credentials = credentials
        self.clock = clock
        self.sleep = sleep
        super.init()
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    // MARK: Browser

    private func store(_ response: URLResponse?) {
        guard let r = response as? HTTPURLResponse, let u = r.url,
              let headers = r.allHeaderFields as? [String: String] else { return }
        for c in HTTPCookie.cookies(withResponseHeaderFields: headers, for: u) {
            cookies.removeAll { $0.name == c.name && $0.domain == c.domain && $0.path == c.path }
            cookies.append(c)
        }
    }

    private func withCookies(_ r: URLRequest) -> URLRequest {
        var r = r
        guard let u = r.url else { return r }
        let matching = cookies.filter { c in
            let host = u.host ?? ""
            let domain = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain
            return (host == domain || host.hasSuffix("." + domain)) && u.path.hasPrefix(c.path)
        }
        if let h = HTTPCookie.requestHeaderFields(with: matching)["Cookie"] { r.setValue(h, forHTTPHeaderField: "Cookie") }
        r.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue("en-US", forHTTPHeaderField: "Accept-Language")
        return r
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        store(response)
        return withCookies(request)
    }

    private func load(_ target: URL, form: [String: String]? = nil) async throws {
        var r = URLRequest(url: target)
        if let form {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(formEncode(form).utf8)
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: withCookies(r), delegate: self)
        } catch {
            // A redirect's target fails with its own URL; otherwise it is the page asked for.
            unreachableHost = (error as? URLError)?.failingURL?.host ?? target.host
            throw error
        }
        store(response)
        url = response.url ?? target
        html = String(decoding: data, as: UTF8.self)
        forms = parseForms(html)
    }

    private func submit(_ id: String, _ overrides: [String: String] = [:]) async throws {
        guard let f = forms[id] else { return }
        let target = URL(string: f.action.isEmpty ? url.absoluteString : f.action, relativeTo: url)?.absoluteURL ?? url
        try await load(target, form: f.fields.merging(overrides) { _, new in new })
    }

    private func followAutoForms() async throws {
        for _ in 0..<5 {
            guard let id = Self.autoSubmitForms.first(where: { forms[$0] != nil }) else { return }
            try await submit(id, id == "presetForm" ? ["useragent": Self.userAgent, "userlanguage": "en-US"] : [:])
        }
    }

    /// Digikala's ADFS (dsso.digikala.com) may open a biometric sign-in first. Never use it: "Sign in another way"
    /// (refreshbiometricForm, selectedlink 3), then the authenticator app (ChooseMethodForm, option 0), which
    /// opens the code page.
    private func switchToCodeMethod() async throws {
        if forms["refreshbiometricForm"] != nil {
            methodsNote += "; skipped the biometric sign-in"
            try await submit("refreshbiometricForm", ["selectedlink": "3"])
            try await followAutoForms()
        }
        if forms["ChooseMethodForm"] != nil {
            methodsNote += "; chose the authenticator app"
            try await submit("ChooseMethodForm", ["selectedradio": "0", "selected": "0", "Continue": "Send Code"])
            try await followAutoForms()
        }
    }

    /// After the code ADFS may offer to register a biometric device (enrollbiometricsForm): press Cancel,
    /// sending only what Cancel sends, so nothing is registered.
    private func skipBiometricEnrollment() async throws {
        for _ in 0..<2 {
            guard let f = forms["enrollbiometricsForm"] else { return }
            var fields = f.fields.filter { ["Context", "AuthMethod", "jserror"].contains($0.key) }
            fields["selected"] = "1"
            fields["cancel"] = "Cancel"
            let target = URL(string: f.action.isEmpty ? url.absoluteString : f.action, relativeTo: url)?.absoluteURL ?? url
            try await load(target, form: fields)
            try await followAutoForms()
        }
    }

    private var samlForm: String? { forms.first { $0.value.fields["SAMLResponse"] != nil }?.key }

    // MARK: The sign-in

    func run(ssoURL: URL) async throws {
        try await load(ssoURL)
        guard forms["loginForm"] != nil else { throw ADFSError.noLoginForm(url.host ?? "?") }
        signInHost = url.host
        try await submit("loginForm", ["UserName": credentials.username, "Password": credentials.password,
                                       "AuthMethod": "FormsAuthentication"])
        if forms["loginForm"] != nil { throw ADFSError.badPassword }
        try await followAutoForms()
        if forms["IdentificationForm"] == nil { try await switchToCodeMethod() }
        guard forms["IdentificationForm"] != nil else {
            throw ADFSError.noCodePage(pageSummary(html, url: url, forms: forms) + methodsNote)
        }
        for attempt in 0..<2 {
            try await submit("IdentificationForm", ["totp": totp(secret: credentials.totpSecret, time: clock()),
                                                    "continueButton": "Sign In"])
            if forms["IdentificationForm"] == nil { break }
            if attempt == 1 { throw ADFSError.badCode }
            // The code may have just been used or be from the window that ended: wait for the next one.
            let t = Int(clock().timeIntervalSince1970)
            await sleep(TimeInterval(30 - t % 30 + 1))
        }
        try await followAutoForms()
        try await skipBiometricEnrollment()
        guard samlForm != nil else { throw ADFSError.noSAML }
        while let id = samlForm {
            for (name, value) in scriptCookies(html) {
                if let c = HTTPCookie(properties: [.name: name, .value: value, .domain: url.host ?? "", .path: "/"]) {
                    cookies.removeAll { $0.name == name && $0.domain == c.domain }
                    cookies.append(c)
                }
            }
            try await submit(id)
        }
        guard let token = cookies.first(where: { $0.name == "acSamlv2Token" })?.value.removingPercentEncoding,
              !token.isEmpty else { throw ADFSError.noToken }
        let back = URL(string: "/+CSCOE+/saml_ac_login.html?done=1", relativeTo: url)!.absoluteString
        var c = URLComponents(string: Self.openconnectListener)!
        c.percentEncodedPath = "/api/sso/" + (token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? token)
        c.queryItems = [URLQueryItem(name: "return", value: back)]
        let (_, resp) = try await session.data(for: URLRequest(url: c.url!))
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard [200, 302].contains(status) else { throw ADFSError.tokenRefused(status) }
    }
}

/// application/x-www-form-urlencoded, as a browser sends it (spaces as "+").
func formEncode(_ fields: [String: String]) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._*")
    func enc(_ s: String) -> String {
        (s.addingPercentEncoding(withAllowedCharacters: allowed.union(.init(charactersIn: " "))) ?? s)
            .replacingOccurrences(of: " ", with: "+")
    }
    return fields.sorted { $0.key < $1.key }.map { "\(enc($0.key))=\(enc($0.value))" }.joined(separator: "&")
}
