import Foundation

func runGuardTests() {
    // Whole internet: blocked when the exit IP is in Iran, and on an Iranian network it stays blocked even when
    // a VPN takes the exit elsewhere (only the VPN gets through), so a dropped VPN never leaks.
    checkEqual(guardAction(mode: "all", exitCountry: "IR", directCountry: "IR"), .block, "exit in Iran: blocked")
    checkEqual(guardAction(mode: "all", exitCountry: "ir", directCountry: nil), .block, "exit in Iran, network unknown")
    checkEqual(guardAction(mode: "all", exitCountry: "GB", directCountry: "IR"), .vpnOnly, "VPN up on an Iranian network: VPN only")
    checkEqual(guardAction(mode: "all", exitCountry: "GB", directCountry: "ir"), .vpnOnly, "country codes in any case")
    checkEqual(guardAction(mode: "all", exitCountry: "GB", directCountry: nil), .open, "network not known yet: as before")
    checkEqual(guardAction(mode: "all", exitCountry: "GB", directCountry: "DE"), .open, "abroad: open")
    // Closing apps is unchanged: only the exit counts.
    checkEqual(guardAction(mode: "apps", exitCountry: "IR", directCountry: "IR"), .closeApps, "apps: exit in Iran")
    checkEqual(guardAction(mode: "apps", exitCountry: "GB", directCountry: "IR"), .open, "apps: VPN up")

    // The network itself, without tunnels and proxy settings: the same Wi-Fi with or without the VPN.
    checkEqual(physicalNetworkKey("HTTPEnable=0;HTTPSEnable=0;SOCKSEnable=0;en0=192.168.1.4"), "en0=192.168.1.4", "proxy fields dropped")
    checkEqual(physicalNetworkKey("en0=192.168.1.4;utun4=10.8.0.2"), "en0=192.168.1.4", "VPN tunnel dropped")
    checkEqual(physicalNetworkKey("bridge100=192.168.2.1;en0=1.2.3.4;en5=10.0.0.2;ipsec0=10.1.1.1"), "en0=1.2.3.4;en5=10.0.0.2",
               "only Wi-Fi and Ethernet")
    checkEqual(physicalNetworkKey(""), "", "no network")

    // Addresses the VPN sends around the tunnel (host routes through the Wi-Fi router) stay open while blocked.
    let routes = """
    Routing tables

    Internet:
    Destination        Gateway            Flags               Netif Expire
    default            10.8.0.1     UGScg               utun4
    default            192.168.1.1      UGScIg                en0
    198.51.100.10/32    192.168.1.1      UGSc                  en0
    198.51.100.20/32      192.168.1.1      UGSc                  en0
    198.51.100.30     192.168.1.1      UGHS                  en0
    127                127.0.0.1          UCS                   lo0
    192.168.0/16       192.168.1.1      UGSc                  en0
    192.168.1.4/32   link#13            UCS                   en0      !
    """
    checkEqual(vpnExcludedHosts(routes: routes), ["198.51.100.10", "198.51.100.20", "198.51.100.30"], "host routes via the router")
    checkEqual(vpnExcludedHosts(routes: "default 192.168.1.1 UGScg en0\n"), [], "none without a VPN")
    checkEqual(vpnExcludedHosts(routes: ""), [], "empty table")

    // The direct check reads ip-api.com's raw HTTP reply.
    let ok = "HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: 64\r\n\r\n"
        + "{\"status\":\"success\",\"country\":\"Iran\",\"countryCode\":\"IR\",\"query\":\"203.0.113.45\"}"
    let f = ipAPIFields(httpResponse: Data(ok.utf8))
    checkEqual(f?["countryCode"] as? String, "IR", "country from the reply")
    checkEqual(f?["query"] as? String, "203.0.113.45", "IP from the reply")
    let failed = "HTTP/1.1 200 OK\r\n\r\n{\"status\":\"fail\",\"message\":\"reserved range\"}"
    check(ipAPIFields(httpResponse: Data(failed.utf8)) == nil, "a failed lookup is no answer")
    check(ipAPIFields(httpResponse: Data("HTTP/1.1 429 Too Many Requests\r\n\r\n{}".utf8)) == nil, "rate limited")
    check(ipAPIFields(httpResponse: Data("garbage".utf8)) == nil, "not HTTP")

    // The Mac's own address on the local network, for "Copy Local IP".
    checkEqual(localIPv4(signature: "HTTPEnable=0;en0=192.168.1.4;utun4=10.8.0.2"), "192.168.1.4", "Wi-Fi, not the VPN tunnel")
    checkEqual(localIPv4(signature: "en0=169.254.10.2;en5=10.0.0.7"), "10.0.0.7", "skips a self-assigned address")
    checkEqual(localIPv4(signature: "en5=10.0.0.7;en0=192.168.1.4"), "192.168.1.4", "Wi-Fi (en0) first")
    checkEqual(localIPv4(signature: "utun4=10.8.0.2"), nil, "no local network")
}
