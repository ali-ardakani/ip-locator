// IP Locator: a small always-on-top window showing the public IP and its location.
import Cocoa
import Network

struct Geo {
    var ip: String
    var countryCode: String
    var country: String
    var city: String
    var isp: String
}

// MARK: - Network helpers

/// A fresh ephemeral session per check, so a VPN/proxy switch is never hidden by a reused connection.
func fetchJSON(_ urlString: String, timeout: TimeInterval = 6) async -> [String: Any]? {
    guard let data = await fetchData(urlString, timeout: timeout) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

func fetchData(_ urlString: String, timeout: TimeInterval = 6) async -> Data? {
    guard let url = URL(string: urlString) else { return nil }
    let cfg = URLSessionConfiguration.ephemeral
    cfg.timeoutIntervalForRequest = timeout
    cfg.timeoutIntervalForResource = timeout
    cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    let session = URLSession(configuration: cfg)
    defer { session.invalidateAndCancel() }
    guard let (data, resp) = try? await session.data(from: url),
          let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
    return data
}

/// While blocked: the IP, and the location when the service gives it, from the services the block leaves
/// open (the others can hang until they time out). ip-api.com first: it answers both in one request and
/// allows the most (45 a minute); the others limit free use and stop answering when asked too often.
func fetchOwnIPOpen() async -> (ip: String, geo: Geo?)? {
    if let j = await fetchJSON("http://ip-api.com/json/?fields=status,query,countryCode,country,city,isp", timeout: 4),
       (j["status"] as? String) == "success", let ip = j["query"] as? String, let code = j["countryCode"] as? String {
        return (ip, Geo(ip: ip, countryCode: code, country: j["country"] as? String ?? countryName(code),
                        city: j["city"] as? String ?? "", isp: j["isp"] as? String ?? ""))
    }
    if let d = await fetchData("https://ifconfig.me/ip", timeout: 4),
       let ip = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), isIPLiteral(ip) {
        return (ip, nil)
    }
    if let j = await fetchJSON("https://api.ipapi.is/", timeout: 4), let ip = j["ip"] as? String {
        let name = j["country"] as? String ?? ""
        return (ip, countryCode(name).map { Geo(ip: ip, countryCode: $0, country: name, city: j["city"] as? String ?? "", isp: "") })
    }
    return nil
}

func fetchPublicIP() async -> String? {
    for u in ["https://api.ipify.org", "https://icanhazip.com", "https://ifconfig.me/ip"] {
        if let d = await fetchData(u, timeout: 5),
           let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !s.isEmpty, s.count < 46 {
            return s
        }
    }
    return nil
}

func countryName(_ code: String) -> String {
    Locale(identifier: "en_US").localizedString(forRegionCode: code) ?? code
}

func fetchGeo(ip: String, onlyOpen: Bool = false) async -> Geo? {
    if !onlyOpen, let j = await fetchJSON("https://ipwho.is/\(ip)"), (j["success"] as? Bool) == true {
        let conn = j["connection"] as? [String: Any]
        let code = j["country_code"] as? String ?? ""
        return Geo(ip: ip, countryCode: code,
                   country: j["country"] as? String ?? countryName(code),
                   city: j["city"] as? String ?? "",
                   isp: (conn?["isp"] as? String) ?? (conn?["org"] as? String) ?? "")
    }
    if let j = await fetchJSON("https://ipinfo.io/\(ip)/json"), let code = j["country"] as? String {
        var org = j["org"] as? String ?? ""
        if org.hasPrefix("AS"), let sp = org.firstIndex(of: " ") { org = String(org[org.index(after: sp)...]) }
        return Geo(ip: ip, countryCode: code, country: countryName(code),
                   city: j["city"] as? String ?? "", isp: org)
    }
    // These two have addresses of their own, so they also answer while the internet is blocked.
    if let j = await fetchJSON("https://api.ipapi.is/?q=\(ip)"), let name = j["country"] as? String,
       let code = countryCode(name) {
        var asn = j["asn"] as? String ?? ""
        if asn.hasPrefix("AS"), let sp = asn.firstIndex(of: " ") { asn = String(asn[asn.index(after: sp)...]) }
        return Geo(ip: ip, countryCode: code, country: name, city: j["city"] as? String ?? "", isp: asn)
    }
    if let j = await fetchJSON("http://ip-api.com/json/\(ip)?fields=status,countryCode,country,city,isp"),
       (j["status"] as? String) == "success", let code = j["countryCode"] as? String {
        return Geo(ip: ip, countryCode: code, country: j["country"] as? String ?? countryName(code),
                   city: j["city"] as? String ?? "", isp: j["isp"] as? String ?? "")
    }
    return nil
}

/// "United Kingdom" → "GB". Any name with "Iran" in it is IR, whatever the service calls it.
func countryCode(_ name: String) -> String? {
    if name.lowercased().contains("iran") { return "IR" }
    let en = Locale(identifier: "en_US")
    return Locale.Region.isoRegions.first { en.localizedString(forRegionCode: $0.identifier) == name }?.identifier
}

/// Iran's filter answers DNS queries for blocked sites with its own addresses (10.10.34.x). DNS stays
/// open while the internet is blocked, so this tells an Iranian network apart even when nothing else answers.
func iranianDNSFilter() -> Bool {
    ["facebook.com", "twitter.com", "youtube.com"].contains { host in
        resolveAddresses(host).contains { $0.hasPrefix("10.10.34.") }
    }
}

/// The country of every IP seen in the last day. Going back to a network seen before (the office
/// Wi-Fi) decides at once, without asking a lookup service that may be blocked or rate limited.
func cachedGeo(_ ip: String) -> Geo? {
    guard let e = (UserDefaults.standard.dictionary(forKey: "geoCache") as? [String: [String: Any]])?[ip],
          let t = e["time"] as? Double, Date().timeIntervalSince1970 - t < 86400,
          let code = e["code"] as? String else { return nil }
    return Geo(ip: ip, countryCode: code, country: e["country"] as? String ?? countryName(code),
               city: e["city"] as? String ?? "", isp: e["isp"] as? String ?? "")
}

func cacheGeo(_ g: Geo) {
    let d = UserDefaults.standard
    var c = d.dictionary(forKey: "geoCache") as? [String: [String: Any]] ?? [:]
    let now = Date().timeIntervalSince1970
    c = c.filter { now - (($0.value["time"] as? Double) ?? 0) < 86400 }
    c[g.ip] = ["code": g.countryCode, "country": g.country, "city": g.city, "isp": g.isp, "time": now]
    d.set(c, forKey: "geoCache")
}

func flag(_ code: String) -> String {
    guard code.count == 2 else { return "🌐" }
    return code.uppercased().unicodeScalars
        .compactMap { UnicodeScalar(127397 + $0.value) }
        .map { String($0) }.joined()
}

/// A tunnel interface (utun/ppp/ipsec/tun) with an IPv4 address usually means a VPN is up.
func vpnInterfaceUp() -> Bool {
    var ifap: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifap) == 0, let first = ifap else { return false }
    defer { freeifaddrs(ifap) }
    var p: UnsafeMutablePointer<ifaddrs>? = first
    while let cur = p {
        let name = String(cString: cur.pointee.ifa_name)
        let flags = Int32(cur.pointee.ifa_flags)
        if let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
           flags & IFF_UP != 0,
           ["utun", "ppp", "ipsec", "tun", "tap"].contains(where: { name.hasPrefix($0) }) {
            return true
        }
        p = cur.pointee.ifa_next
    }
    return false
}

func systemProxyOn() -> Bool {
    guard let s = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return false }
    return ["HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable"]
        .contains { (s[$0] as? Int) == 1 }
}

// MARK: - Firewall: block the internet while the IP is in Iran

/// Root-owned copy of firewall.sh, runnable through sudo without a password (see firewall.sh).
let helperPath = "/Library/PrivilegedHelperTools/iplocator-firewall"
let sudoersPath = "/etc/sudoers.d/iplocator"

@discardableResult
func runHelper(_ args: [String]) -> (ok: Bool, out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
    p.arguments = ["-n", helperPath] + args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (false, "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus == 0,
            String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}

/// The installed helper is the one this build ships, and sudo is allowed to run it.
func helperUpToDate() -> Bool {
    guard let bundled = Bundle.main.url(forResource: "iplocator-firewall", withExtension: nil),
          let a = try? Data(contentsOf: bundled),
          let b = FileManager.default.contents(atPath: helperPath) else { return false }
    return a == b && FileManager.default.fileExists(atPath: sudoersPath)
}

/// Asks for the admin password once and installs the helper and its sudoers rule.
/// Returns nil on success, "" if the user cancelled, or an error message.
func installHelper() -> String? {
    guard let bundled = Bundle.main.path(forResource: "iplocator-firewall", ofType: nil) else {
        return "The firewall helper is missing from the app. Rebuild it with build.sh."
    }
    func lit(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    let src = """
    do shell script "/bin/bash " & quoted form of \(lit(bundled)) & " install " & quoted form of \(lit(NSUserName())) \
    with prompt "IP Locator needs your password once, so it can block the internet while your IP is in Iran." \
    with administrator privileges
    """
    var err: NSDictionary?
    NSAppleScript(source: src)?.executeAndReturnError(&err)
    if let err {
        if (err[NSAppleScript.errorNumber] as? Int) == -128 { return "" }
        return err[NSAppleScript.errorMessage] as? String ?? "Could not install the firewall helper."
    }
    return helperUpToDate() ? nil : "Could not install the firewall helper."
}

func isIPLiteral(_ s: String) -> Bool {
    var a4 = in_addr(), a6 = in6_addr()
    return inet_pton(AF_INET, s, &a4) == 1 || inet_pton(AF_INET6, s, &a6) == 1
}

/// What the kill switch decides and why, for when something goes wrong: ~/Library/Logs/IP Locator - guard.log
let guardLog = NSHomeDirectory() + "/Library/Logs/IP Locator - guard.log"
func glog(_ line: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    guard let data = "[\(stamp)] \(line)\n".data(using: .utf8) else { return }
    let fm = FileManager.default
    if let size = (try? fm.attributesOfItem(atPath: guardLog))?[.size] as? Int, size > 2_000_000 {
        try? fm.removeItem(atPath: guardLog)  // keep it small
    }
    if !fm.fileExists(atPath: guardLog) { fm.createFile(atPath: guardLog, contents: nil) }
    if let h = FileHandle(forWritingAtPath: guardLog) { h.seekToEndOfFile(); h.write(data); h.closeFile() }
}

/// Like resolveAddresses, but a host name that does not resolve right now (a new Wi-Fi without DNS yet)
/// falls back to the addresses it had last time, so it is never silently left out of the block.
func resolveWithCache(_ text: String) -> [String] {
    let d = UserDefaults.standard
    var cache = d.dictionary(forKey: "resolvedHosts") as? [String: [String]] ?? [:]
    var out: [String] = []
    for item in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init) {
        var addrs = resolveAddresses(item)
        let isName = !(item.contains("/") || isIPLiteral(item))
        if isName {
            if addrs.isEmpty {
                addrs = cache[item] ?? []
                glog("resolve \(item): failed, using cached \(addrs)")
            } else {
                cache[item] = addrs
            }
        }
        for a in addrs where !out.contains(a) { out.append(a) }
    }
    d.set(cache, forKey: "resolvedHosts")
    return out
}

/// IPs, CIDRs and host names (resolved now) to keep reachable while blocked.
func resolveAddresses(_ text: String) -> [String] {
    var out: [String] = []
    for item in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init) {
        if item.contains("/") || isIPLiteral(item) { out.append(item); continue }
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(item, nil, &hints, &res) == 0, let first = res else { continue }
        defer { freeaddrinfo(res) }
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let cur = p {
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(cur.pointee.ai_addr, cur.pointee.ai_addrlen, &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                let s = String(cString: host)
                if !s.contains("%"), !out.contains(s) { out.append(s) }
            }
            p = cur.pointee.ai_next
        }
    }
    return out
}

// MARK: - Network changes and VPN servers

/// Address-lookup services that have addresses of their own (not shared CDN addresses). They stay
/// reachable while the internet is blocked, so the guard can still see which IP the Mac has.
let lookupHosts = "ifconfig.me ipinfo.io api.ipapi.is ip-api.com"

/// Proxy and tunnel VPN clients. The servers they are connected to stay reachable while the internet
/// is blocked, so the VPN can come back (v2rayN runs xray, or sing-box for its TUN mode).
let vpnCores = ["xray", "v2ray", "sing-box", "mihomo", "clash", "hysteria", "tuic", "naive", "trojan",
                "sslocal", "ss-local", "brook", "tun2socks", "Hiddify", "HiddifyCli", "v2box", "openvpn", "wireguard-go"]

/// Remote addresses the VPN client processes are connected (or connecting) to right now.
func vpnServerAddresses() -> [String] {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    p.arguments = ["-nP", "-i", "-a"] + vpnCores.flatMap { ["-c", $0] } + ["-F", "n"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return [] }
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    var addrs: [String] = []
    for line in out.split(separator: "\n") where line.hasPrefix("n") && line.contains("->") {
        guard let remote = line.components(separatedBy: "->").last else { continue }  // "1.2.3.4:443" or "[::1]:443"
        var host = remote
        if host.hasPrefix("["), let end = host.firstIndex(of: "]") {
            host = String(host[host.index(after: host.startIndex)..<end])
        } else if let colon = host.lastIndex(of: ":") {
            host = String(host[..<colon])
        }
        guard isIPLiteral(host), !host.hasPrefix("127."), host != "::1", !host.lowercased().hasPrefix("fe80") else { continue }
        if !addrs.contains(host) { addrs.append(host) }
    }
    return addrs
}

// MARK: - Window

final class DragView: NSView {
    var onDoubleClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?() } else { window?.performDrag(with: event) }
    }
}

func iconButton(_ symbol: String, _ tip: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!
        .withSymbolConfiguration(.init(pointSize: 10, weight: .bold))!
    let b = NSButton(image: img, target: target, action: action)
    b.isBordered = false
    b.contentTintColor = NSColor.white.withAlphaComponent(0.55)
    b.toolTip = tip
    b.translatesAutoresizingMaskIntoConstraints = false
    b.widthAnchor.constraint(equalToConstant: 16).isActive = true
    b.heightAnchor.constraint(equalToConstant: 16).isActive = true
    return b
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var panel: NSPanel!
    let dot = NSView()
    let flagLabel = NSTextField(labelWithString: "🌐")
    let title = NSTextField(labelWithString: "Checking…")
    let sub = NSTextField(labelWithString: "")
    var texts: NSStackView!
    var buttons: NSStackView!
    var expandButton: NSButton!
    var statusItem: NSStatusItem?
    let monitor = NWPathMonitor()
    var lastIP: String?
    var geo: Geo?
    var color: NSColor = .systemGray
    var checking = false
    var timer: Timer?

    let defaults = UserDefaults.standard
    var compact: Bool {
        get { defaults.bool(forKey: "compact") }
        set { defaults.set(newValue, forKey: "compact") }
    }
    /// Exit country that means "not tunneled out" (orange dot). Defaults to the Mac's region.
    /// Change: defaults write local.iplocator homeCountry DE
    var homeCountry: String {
        defaults.string(forKey: "homeCountry")?.uppercased() ?? Locale.current.region?.identifier ?? ""
    }
    var inMenuBar: Bool {
        get { defaults.bool(forKey: "inMenuBar") }
        set { defaults.set(newValue, forKey: "inMenuBar") }
    }
    /// The shield button: block all outgoing traffic whenever the public IP is in Iran.
    var blockInIran: Bool {
        get { defaults.bool(forKey: "blockInIran") }
        set { defaults.set(newValue, forKey: "blockInIran") }
    }
    /// Kept reachable while blocked (VPN servers), so the VPN can reconnect.
    var allowedAddresses: String {
        get { defaults.string(forKey: "allowedAddresses") ?? "" }
        set { defaults.set(newValue, forKey: "allowedAddresses") }
    }
    var blocked = false
    var needsReapply = false
    var helperChain: Task<Bool, Never>?
    var lastApplied = Date.distantPast
    var learnTimer: Timer?
    var learnTick = 0
    /// Servers the VPN client was seen talking to: kept reachable while blocked, so the VPN can come back.
    var learnedServers: [String] {
        get { defaults.stringArray(forKey: "learnedServers") ?? [] }
        set { defaults.set(newValue, forKey: "learnedServers") }
    }
    var shieldButton: NSButton!

    func applicationDidFinishLaunching(_ n: Notification) {
        // Only one copy at a time (login agent + opening it by hand).
        // If two start together, the newer one (higher pid) quits.
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
               .contains(where: { $0.processIdentifier != me && $0.processIdentifier < me }) {
            NSApp.terminate(nil)
            return
        }
        // A block left on by an earlier run (crash, rebuild) is kept only if the option is still on.
        if FileManager.default.fileExists(atPath: helperPath), runHelper(["status"]).out == "on" {
            if blockInIran { blocked = true } else { runHelper(["unblock"]) }
        }
        buildPanel()
        applyMode()
        refresh(force: true)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        monitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.needsReapply = true }  // interfaces may have changed
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refresh(force: true) }
        }
        monitor.start(queue: .global())
        // Learn the VPN servers: every 3 s while blocked (a reconnecting VPN may pick another), else every 15 s.
        learnTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self, self.blockInIran else { return }
            self.learnTick += 1
            if self.blocked || self.learnTick % 5 == 0 { self.learnServers() }
        }
        if let dir = ProcessInfo.processInfo.environment["IPL_SNAPSHOT"] { snapshotAndExit(dir) }
    }

    /// Quitting gives the internet back: the block only lasts while the app is watching.
    func applicationWillTerminate(_ n: Notification) {
        if blocked { runHelper(["unblock"]) }
    }

    /// For screenshots: IPL_SNAPSHOT=<dir> writes full.png and compact.png with sample data, then quits.
    func snapshotAndExit(_ dir: String) {
        timer?.invalidate()
        monitor.cancel()
        inMenuBar = false; compact = false; applyMode()
        show(.systemGreen, flag: flag("DE"), title: "Germany · Frankfurt am Main", sub: "203.0.113.42 · Example Hosting GmbH · VPN")
        func snap(_ name: String) {
            let v = panel.contentView!
            v.layoutSubtreeIfNeeded()
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            snap("full")
            self.toggleCompact(); snap("compact")
            self.compact = false
            NSApp.terminate(nil)
        }
    }

    func buildPanel() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 52),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.managed, .ignoresCycle]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true

        // Solid dark background: readable over any wallpaper or window.
        let bg = DragView()
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(white: 0.07, alpha: 0.94).cgColor
        bg.layer?.cornerRadius = 12
        bg.layer?.borderWidth = 1
        bg.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        bg.onDoubleClick = { [weak self] in self?.toggleCompact() }
        panel.contentView = bg

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.layer?.backgroundColor = color.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false

        flagLabel.font = .systemFont(ofSize: 20)
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.textColor = .white
        sub.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        sub.textColor = NSColor.white.withAlphaComponent(0.8)
        for l in [flagLabel, title, sub] { l.lineBreakMode = .byTruncatingTail; l.isSelectable = false }

        // Long text (a long ISP name) is cut with "…" instead of widening the window past its limit:
        // a forced-wider window used to creep to the right on every refresh.
        for v in [title, sub] { v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        texts = NSStackView(views: [title, sub])
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1

        shieldButton = iconButton("shield", "Block the internet while the IP is in Iran", self, #selector(toggleBlock))
        buttons = NSStackView(views: [
            shieldButton,
            iconButton("arrow.down.right.and.arrow.up.left", "Compact (double-click to expand)", self, #selector(toggleCompact)),
            iconButton("minus", "Minimize to menu bar", self, #selector(toMenuBar)),
            iconButton("xmark", "Quit IP Locator", NSApp, #selector(NSApplication.terminate(_:))),
        ])
        buttons.orientation = .horizontal
        buttons.spacing = 2

        expandButton = iconButton("arrow.up.left.and.arrow.down.right", "Expand", self, #selector(toggleCompact))

        let row = NSStackView(views: [dot, flagLabel, texts, buttons, expandButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.setCustomSpacing(14, after: texts)
        row.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(row)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10),
            row.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: bg.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -8),
        ])
        bg.menu = makeMenu()

        panel.setFrameAutosaveName("IPLocatorPanel")
        if !panel.setFrameUsingName("IPLocatorPanel"), let screen = NSScreen.main {
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: v.maxX - 300, y: v.maxY - 70))
        }
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: "IP Locator", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        let items: [(String, Selector)] = inMenuBar
            ? [("Show Window", #selector(fromMenuBar)), ("Refresh", #selector(menuRefresh)), ("Copy IP", #selector(copyIP))]
            : [(compact ? "Expand" : "Compact", #selector(toggleCompact)), ("Minimize to Menu Bar", #selector(toMenuBar)),
               ("Refresh", #selector(menuRefresh)), ("Copy IP", #selector(copyIP))]
        for (t, a) in items { menu.addItem(withTitle: t, action: a, keyEquivalent: "").target = self }
        menu.addItem(.separator())
        let block = menu.addItem(withTitle: "Block Internet in Iran", action: #selector(toggleBlock), keyEquivalent: "")
        block.target = self
        block.state = blockInIran ? .on : .off
        menu.addItem(withTitle: "VPN Servers to Keep Open…", action: #selector(editAllowed), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit IP Locator", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    // MARK: Modes

    func applyMode() {
        if inMenuBar {
            panel.orderOut(nil)
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.button?.target = self
                item.button?.action = #selector(statusClicked)
                item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
                statusItem = item
            }
        } else {
            if let item = statusItem { NSStatusBar.system.removeStatusItem(item); statusItem = nil }
            texts.isHidden = compact
            buttons.isHidden = compact
            expandButton.isHidden = !compact
            panel.contentView?.menu = makeMenu()
            resizePanel()
            panel.orderFrontRegardless()
        }
        render()
    }

    @objc func toggleCompact() { compact.toggle(); applyMode() }
    @objc func toMenuBar() { inMenuBar = true; applyMode() }
    @objc func fromMenuBar() { inMenuBar = false; applyMode() }

    @objc func statusClicked() {
        // Left click brings the window back; right click opens the menu.
        if NSApp.currentEvent?.type == .rightMouseUp, let item = statusItem {
            item.menu = makeMenu()
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            fromMenuBar()
        }
    }

    @objc func menuRefresh() { refresh(force: true) }
    @objc func copyIP() {
        guard let ip = lastIP else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ip, forType: .string)
    }

    // MARK: Block in Iran

    @objc func toggleBlock() {
        if blockInIran {
            blockInIran = false
            Task { @MainActor in
                if blocked { await setBlocked(false) }
                render()
                refresh(force: true)
            }
            return
        }
        if !helperUpToDate() {
            NSApp.activate(ignoringOtherApps: true)
            if let err = installHelper() {
                if !err.isEmpty { alert("Could not turn on blocking", err) }
                return
            }
        }
        blockInIran = true
        render()
        refresh(force: true)
    }

    @objc func editAllowed() {
        let a = NSAlert()
        a.messageText = "VPN servers to keep open"
        a.informativeText = """
        While the internet is blocked, only these addresses stay reachable, so your VPN can reconnect. \
        Use IP addresses or host names, separated by spaces or commas.
        """
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = allowedAddresses
        field.placeholderString = "vpn.example.com 203.0.113.7"
        a.accessoryView = field
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        allowedAddresses = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        needsReapply = true
        refresh(force: true)
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    /// Turns the block on (or applies it again with the current interfaces and addresses) or off.
    @MainActor @discardableResult
    func setBlocked(_ on: Bool) async -> Bool {
        if on && !blockInIran { return false }
        // One at a time, in order: a slow "block" must never land after a later "unblock".
        let previous = helperChain
        let allow = [lookupHosts, allowedAddresses, learnedServers.joined(separator: " ")].joined(separator: " ")
        let job = Task.detached { () -> (Bool, [String], [String]) in
            _ = await previous?.value
            guard on else { return (runHelper(["unblock"]).ok, [], []) }
            let now = vpnServerAddresses()
            let addrs = resolveWithCache(allow) + now
            return (runHelper(["block"] + addrs).ok, now, addrs)
        }
        helperChain = Task { await job.value.0 }
        let (ok, seen, addrs) = await job.value
        glog(on ? "block ok=\(ok) open=\(addrs)" : "unblock ok=\(ok)")
        remember(seen)
        if ok { blocked = on; needsReapply = false; lastApplied = Date() }
        render()
        return ok
    }

    func learnServers() {
        DispatchQueue.global().async {
            let found = vpnServerAddresses()
            DispatchQueue.main.async { self.remember(found) }
        }
    }

    func remember(_ found: [String]) {
        var list = learnedServers
        let new = found.filter { !list.contains($0) }
        guard !new.isEmpty else { return }
        list.append(contentsOf: new)
        if list.count > 40 { list.removeFirst(list.count - 40) }
        learnedServers = list
        if blocked {
            needsReapply = true
            refresh(force: true)
        }
    }

    func showBlocked() {
        show(.systemRed, flag: "⛔", title: "Internet blocked · Iran IP",
             sub: "Turn on your VPN" + (lastIP.map { " · \($0)" } ?? ""))
    }

    // MARK: Data

    func refresh(force: Bool = false) {
        if checking || ProcessInfo.processInfo.environment["IPL_SNAPSHOT"] != nil { return }
        checking = true
        Task { @MainActor in
            defer { checking = false }
            if blocked && !blockInIran { await setBlocked(false) }
            let tunnel = vpnInterfaceUp() ? "VPN" : (systemProxyOn() ? "Proxy" : "Direct")
            var foundIP: String?
            if blocked, let own = await fetchOwnIPOpen() {
                foundIP = own.ip  // the lookups the block leaves open
                if let g = own.geo { cacheGeo(g) }
            } else if !blocked {
                foundIP = await fetchPublicIP()
            }
            if let ip = foundIP {
                if let c = cachedGeo(ip) {
                    lastIP = ip
                    geo = c
                } else if ip != lastIP || geo == nil || force {
                    if ip != lastIP, !blocked { show(.systemYellow, flag: "🌐", title: "Locating…", sub: "\(ip) · \(tunnel)") }
                    lastIP = ip
                    geo = await fetchGeo(ip: ip, onlyOpen: blocked)
                    if let g = geo, g.ip == ip { cacheGeo(g) }
                }
            } else if !blocked {
                lastIP = nil; geo = nil
            }
            var answer = foundIP == nil ? nil : geo
            // The lookup services are filtered in Iran, so on an Iranian network without a VPN nothing answers.
            // Then look for Iran's DNS filter: filtered sites resolve to its own 10.10.34.x addresses.
            if answer == nil, blockInIran, await Task.detached(operation: { iranianDNSFilter() }).value {
                glog("lookups failed, Iran's DNS filter seen: the network is in Iran")
                answer = Geo(ip: foundIP ?? "IP unknown", countryCode: "IR", country: "Iran", city: "", isp: "filtered network")
            }
            guard let g = answer else {
                // While blocked, a failed check is expected: stay blocked until a check shows another country.
                if blocked {
                    glog("check failed while blocked")
                    if needsReapply || Date().timeIntervalSince(lastApplied) > 10 { await setBlocked(true) }
                    showBlocked()
                    return
                }
                if let ip = foundIP {
                    show(.systemYellow, flag: "🌐", title: "Location unknown", sub: "\(ip) · \(tunnel)")
                } else {
                    show(.systemRed, flag: "🌐", title: "No internet", sub: tunnel)
                }
                return
            }
            if blockInIran { glog("check: \(g.ip) \(g.countryCode) blocked=\(blocked)") }
            if blockInIran && g.countryCode.uppercased() == "IR" {
                if !blocked || needsReapply {
                    guard await setBlocked(true) else {
                        show(.systemRed, flag: flag(g.countryCode), title: "Could not block the internet",
                             sub: "\(g.ip) · turn the shield off and on again")
                        return
                    }
                }
                showBlocked()
                return
            }
            if blocked { await setBlocked(false) }
            let place = g.city.isEmpty ? g.country : "\(g.country) · \(g.city)"
            let isp = g.isp.isEmpty ? "" : " · \(g.isp)"
            // Orange when traffic exits in your home country (not tunneled out), green otherwise.
            let c: NSColor = g.countryCode.uppercased() == homeCountry ? .systemOrange : .systemGreen
            show(c, flag: flag(g.countryCode), title: place, sub: "\(g.ip)\(isp) · \(tunnel)")
        }
    }

    func show(_ c: NSColor, flag f: String, title t: String, sub s: String) {
        color = c
        flagLabel.stringValue = f
        title.stringValue = t
        sub.stringValue = s
        render()
    }

    func render() {
        dot.layer?.backgroundColor = color.cgColor
        if let b = shieldButton {
            b.image = NSImage(systemSymbolName: blockInIran ? "shield.fill" : "shield", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
            b.contentTintColor = blocked ? .systemRed
                : blockInIran ? .systemGreen : NSColor.white.withAlphaComponent(0.55)
            b.toolTip = blocked ? "Internet blocked: your IP is in Iran. Click to stop blocking."
                : blockInIran ? "On: the internet is blocked whenever your IP is in Iran. Click to turn off."
                : "Off: click to block the internet whenever your IP is in Iran."
        }
        if !inMenuBar { panel.contentView?.menu = makeMenu() }
        panel.contentView?.toolTip = compact ? "\(title.stringValue)\n\(sub.stringValue)" : nil
        if let button = statusItem?.button {
            let str = NSMutableAttributedString(string: "●", attributes: [
                .foregroundColor: color, .font: NSFont.systemFont(ofSize: 11),
                .baselineOffset: 1,
            ])
            str.append(NSAttributedString(string: " \(flagLabel.stringValue)", attributes: [
                .font: NSFont.systemFont(ofSize: 14),
            ]))
            button.attributedTitle = str
            button.toolTip = "\(title.stringValue)\n\(sub.stringValue)"
        }
        if !inMenuBar { resizePanel() }
    }

    func resizePanel() {
        // Fit the content, keeping the top-right corner where the user put it.
        let fit = panel.contentView!.fittingSize
        let w = compact ? fit.width : min(max(fit.width, 180), 520)
        let old = panel.frame
        var f = NSRect(x: old.maxX - w, y: old.maxY - fit.height, width: w, height: fit.height)
        // Never off screen.
        if let v = (panel.screen ?? NSScreen.main)?.visibleFrame {
            f.origin.x = min(max(f.minX, v.minX), v.maxX - f.width)
            f.origin.y = min(max(f.minY, v.minY), v.maxY - f.height)
        }
        panel.setFrame(f, display: true)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
