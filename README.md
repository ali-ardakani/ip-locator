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
- No dependencies, no API keys: one Swift file built with the Swift compiler that comes with Xcode Command Line Tools.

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
| Quit | The `✕` button, or right-click → Quit |

### Home country

The dot turns orange when your traffic exits in your home country, meaning it is not going through a VPN or proxy abroad. The home country defaults to your Mac's region. To set it yourself, use a two-letter country code:

```bash
defaults write local.iplocator homeCountry DE
```

### Stop starting at login

```bash
launchctl bootout gui/$(id -u)/local.iplocator
rm ~/Library/LaunchAgents/local.iplocator.plist
```

## How it works

- Public IP: [ipify](https://www.ipify.org), with [icanhazip](https://icanhazip.com) and [ifconfig.me](https://ifconfig.me) as fallbacks.
- Location: [ipwho.is](https://ipwho.is), with [ipinfo.io](https://ipinfo.io) as a fallback. Only your public IP is sent, and only when it changes.
- Requests use the system proxy settings, so the app shows the IP your browser sees. Command-line tools that ignore the system proxy may see a different one.

## Files

- `main.swift`: the whole app.
- `icon.swift`: draws the app icon (`icon.png`).
- `build.sh`: builds the universal app bundle, its icon, the optional login item and the release files.

## License

MIT
