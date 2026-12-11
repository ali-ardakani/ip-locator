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

func fetchGeo(ip: String) async -> Geo? {
    if let j = await fetchJSON("https://ipwho.is/\(ip)"), (j["success"] as? Bool) == true {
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
    return nil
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
        buildPanel()
        applyMode()
        refresh(force: true)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        monitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refresh(force: true) }
        }
        monitor.start(queue: .global())
        if let dir = ProcessInfo.processInfo.environment["IPL_SNAPSHOT"] { snapshotAndExit(dir) }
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

        texts = NSStackView(views: [title, sub])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1

        buttons = NSStackView(views: [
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

    // MARK: Data

    func refresh(force: Bool = false) {
        if checking || ProcessInfo.processInfo.environment["IPL_SNAPSHOT"] != nil { return }
        checking = true
        Task { @MainActor in
            defer { checking = false }
            let tunnel = vpnInterfaceUp() ? "VPN" : (systemProxyOn() ? "Proxy" : "Direct")
            guard let ip = await fetchPublicIP() else {
                lastIP = nil; geo = nil
                show(.systemRed, flag: "🌐", title: "No internet", sub: tunnel)
                return
            }
            if ip != lastIP || geo == nil || force {
                if ip != lastIP { show(.systemYellow, flag: "🌐", title: "Locating…", sub: "\(ip) · \(tunnel)") }
                lastIP = ip
                geo = await fetchGeo(ip: ip)
            }
            guard let g = geo else {
                show(.systemYellow, flag: "🌐", title: "Location unknown", sub: "\(ip) · \(tunnel)")
                return
            }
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
        panel.setFrame(NSRect(x: old.maxX - w, y: old.maxY - fit.height, width: w, height: fit.height),
                       display: true)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
