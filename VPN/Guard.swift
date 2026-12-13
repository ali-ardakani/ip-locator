import Foundation

/// What IP Guard does with a check's answer.
enum GuardAction: Equatable {
    case open        // let everything out
    case block       // the exit IP is in Iran: block the internet
    case vpnOnly     // an Iranian network with a VPN up: keep the block, only VPN traffic gets out
    case closeApps   // the exit IP is in Iran: close the chosen apps
}

/// `exitCountry` is where traffic comes out (through the VPN or proxy, if one is on); `directCountry` is
/// where the network itself is, without them (nil when not known). On an Iranian network the block stays
/// on even while a VPN works: then a VPN that drops, or a connection opened before it came up, cannot leak.
func guardAction(mode: String, exitCountry: String, directCountry: String?) -> GuardAction {
    let exitIran = exitCountry.uppercased() == "IR"
    if mode == "apps" { return exitIran ? .closeApps : .open }
    if exitIran { return .block }
    return directCountry?.uppercased() == "IR" ? .vpnOnly : .open
}

/// The network itself from a networkSignature(): its Wi-Fi and Ethernet interfaces (en*), without tunnels or
/// proxy settings, so it is the same with the VPN on or off.
func physicalNetworkKey(_ signature: String) -> String {
    signature.split(separator: ";").filter { part in
        guard let name = part.split(separator: "=").first, name.hasPrefix("en") else { return false }
        return name.dropFirst(2).allSatisfy(\.isNumber)
    }.joined(separator: ";")
}

/// Addresses a VPN sends around its tunnel: host routes (`netstat -rn -f inet`) through the router of the
/// Wi-Fi or Ethernet default route. They have to stay open, or the VPN's own excluded services break.
func vpnExcludedHosts(routes: String) -> [String] {
    let rows = routes.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
    guard let router = rows.first(where: { $0.count >= 4 && $0[0] == "default" && $0[3].hasPrefix("en") })?[1] else { return [] }
    var hosts: [String] = []
    for r in rows where r.count >= 4 && r[0] != "default" && r[1] == router {
        let dest = r[0].hasSuffix("/32") ? String(r[0].dropLast(3)) : r[0]
        guard r[0].hasSuffix("/32") || (!r[0].contains("/") && r[2].contains("H")) else { continue }
        let octets = dest.split(separator: ".")
        guard octets.count == 4, octets.allSatisfy({ UInt8($0) != nil }) else { continue }
        if !hosts.contains(dest) { hosts.append(dest) }
    }
    return hosts
}

/// The JSON of a raw HTTP reply from ip-api.com, when it is a 200 with status "success".
func ipAPIFields(httpResponse data: Data) -> [String: Any]? {
    let text = String(decoding: data, as: UTF8.self)
    guard let statusLine = text.split(separator: "\r\n", maxSplits: 1).first,
          statusLine.hasPrefix("HTTP/"), statusLine.split(separator: " ").dropFirst().first == "200",
          let head = text.range(of: "\r\n\r\n") else { return nil }
    let body = Data(text[head.upperBound...].utf8)
    guard let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
          (j["status"] as? String) == "success" else { return nil }
    return j
}

/// The Mac's own IPv4 address on the local network (Wi-Fi or Ethernet, en0 first), from a networkSignature():
/// never a VPN tunnel's address, nor a self-assigned 169.254.x.x one.
func localIPv4(signature: String) -> String? {
    let entries = physicalNetworkKey(signature).split(separator: ";").compactMap { part -> (String, String)? in
        let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
        return kv.count == 2 && !kv[1].hasPrefix("169.254.") ? (kv[0], kv[1]) : nil
    }
    return (entries.first { $0.0 == "en0" } ?? entries.first)?.1
}
