<p align="center"><img src="icon.png" width="128" alt="IP Locator icon"></p>

# IP Locator

A tiny macOS app that floats above your windows and shows your public IP address and where it appears to be from. Handy when you switch VPNs or proxies and want to see at a glance where your traffic exits.

![Full window](docs/full.png)

Compact mode, showing only the status dot and the flag:

![Compact window](docs/compact.png)

## Features

- Country flag, country and city, IP address and ISP.
- Connection type: `VPN` (a tunnel interface is up), `Proxy` (a system proxy is on) or `Direct`.
- Status dot: green when traffic leaves from another country than your own, orange when it leaves from your home country, red when there is no internet.
- Updates every 5 seconds and right away when the network changes. Location is looked up only when the IP changes.
- Stays on top of other windows. Drag it anywhere; it remembers its position.
- Three sizes: full, compact (dot and flag), or minimized to the menu bar (dot and flag next to the clock).
- Starts at login if you want it to.
- Optional kill switch: block all internet traffic whenever your IP is in Iran (see below).
- No dependencies, no API keys: one Swift file and one shell script built with the Swift compiler that comes with Xcode Command Line Tools.

## Install

Needs macOS 13 or later. Runs on Apple Silicon and Intel Macs.

### Download

1. Download `IP-Locator-<version>.dmg` from the [latest release](https://github.com/shayan-ashoori-4/ip-locator/releases/latest) and open it. (A `.zip` is there too.)
2. Drag `IP Locator.app` onto the Applications shortcut.
3. The app is not notarized by Apple, so macOS blocks it the first time. Do one of these:
   - Open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.
   - Or run: `xattr -dr com.apple.quarantine "/Applications/IP Locator.app"`

### Build from source

You need the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/shayan-ashoori-4/ip-locator.git
cd ip-locator
./build.sh            # builds and opens ~/Applications/IP Locator.app
./build.sh --login    # same, and starts it at login
./build.sh --dist     # only makes dist/IP-Locator-<version>.dmg and .zip
```

## Use

| Action | How |
| --- | --- |
| Compact / expand | Buttons on the window, or double-click it |
| Minimize to the menu bar | The `–` button |
| Bring the window back | Click the menu bar icon |
| Refresh, copy IP | Right-click the window or the menu bar icon |
| Block internet in Iran on / off | The shield button, or right-click → Block Internet in Iran |
| Quit | The `✕` button, or right-click → Quit |

### Home country

The dot turns orange when your traffic exits in your home country, meaning it is not going through a VPN or proxy abroad. The home country defaults to your Mac's region. To set it yourself, use a two-letter country code:

```bash
defaults write local.iplocator homeCountry DE
```

### Block internet in Iran

Click the shield button (or right-click → **Block Internet in Iran**). While it is on, the moment the app sees that your public IP is in Iran, for example because your VPN dropped, it stops all outgoing traffic from the Mac, so no app reaches the internet from an Iranian IP. When your VPN is back and the IP is in another country, traffic flows again by itself.

- The shield is grey when off, green when on and watching, red while it is blocking.
- The first time you turn it on, macOS asks for your password once. The app installs a small helper, `/Library/PrivilegedHelperTools/iplocator-firewall`, and a sudoers rule, `/etc/sudoers.d/iplocator`, so it can switch the macOS firewall (`pf`) on and off without asking again.
- What stays open while blocked: traffic through VPN tunnels, your local network (router, printers, AirDrop), DNS and DHCP, a few IP lookup services (so the app can see when your IP leaves Iran), and your VPN servers.
- VPN servers are learned by themselves: the app notes the servers your VPN client is connected to (V2Ray/Xray, sing-box, Clash/mihomo, Hysteria, OpenVPN, WireGuard and similar), so the VPN can reconnect while the internet is blocked. You can add more under right-click → **VPN Servers to Keep Open…** (IP addresses or host names).
- The country of every IP is remembered for a day, so going back to a network seen before is decided at once.
- On an Iranian network the IP lookup services are filtered and do not answer. The app then recognizes the network by Iran's DNS filter (filtered sites resolve to `10.10.34.x`) and keeps the internet blocked.
- The check runs every 5 seconds and right after any network change, so there can be a few seconds between the VPN dropping and the block starting.
- Quitting the app lifts the block. Restarting the Mac lifts it too.
- What it decided and why is written to `~/Library/Logs/IP Locator - guard.log`.

If you ever need the internet back by hand:

```bash
sudo pfctl -a com.apple/iplocator -F all
```

To remove the helper completely:

```bash
sudo /Library/PrivilegedHelperTools/iplocator-firewall uninstall
```

### Stop starting at login

```bash
launchctl bootout gui/$(id -u)/local.iplocator
rm ~/Library/LaunchAgents/local.iplocator.plist
```

## How it works

- Public IP: [ipify](https://www.ipify.org), with [icanhazip](https://icanhazip.com) and [ifconfig.me](https://ifconfig.me) as fallbacks.
- Location: [ipwho.is](https://ipwho.is), with [ipinfo.io](https://ipinfo.io), [ipapi.is](https://ipapi.is) and [ip-api.com](https://ip-api.com) as fallbacks. Only your public IP is sent, and only when it changes. While the internet is blocked, only ip-api.com, ifconfig.me and ipapi.is are asked, since they are the ones left open.
- Requests use the system proxy settings, so the app shows the IP your browser sees. Command-line tools that ignore the system proxy may see a different one.

## Files

- `main.swift`: the whole app.
- `icon.swift`: draws the app icon (`icon.png`).
- `firewall.sh`: the firewall helper for blocking the internet in Iran.
- `build.sh`: builds the universal app bundle, its icon, the optional login item and the release files.

## License

MIT
