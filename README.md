# NetworkSpeedBar

<p align="center">
  <a href="https://github.com/eiis/NetworkSpeedBar/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="License: MIT"></a>
  <a href="https://swift.org"><img src="https://img.shields.io/badge/Swift-5.9+-orange.svg" alt="Swift 5.9+"></a>
  <a href="https://www.apple.com/macos/ventura/"><img src="https://img.shields.io/badge/macOS-13.0+-blue.svg" alt="macOS 13.0+"></a>
  <a href="https://github.com/eiis/NetworkSpeedBar/releases/latest"><img src="https://img.shields.io/github/v/release/eiis/NetworkSpeedBar" alt="Latest Release"></a>
  <a href="https://github.com/eiis/NetworkSpeedBar/releases/latest"><img src="https://img.shields.io/github/downloads/eiis/NetworkSpeedBar/total" alt="Downloads"></a>
</p>

<p align="center">📶 Lightweight macOS menu bar network speed monitor, no Dock icon, no windows</p>

<p align="center">
  <a href="./README.zh.md">中文</a> ·
  <a href="https://github.com/eiis/NetworkSpeedBar/releases/latest">Download</a> ·
  <a href="https://github.com/eiis/NetworkSpeedBar/issues">Feedback</a>
</p>

---

## ✨ Features

- **Real-time speed** — Upload and download rates, refreshed every 2 s by default (0.5–5 s)
- **Always visible** — Lives in the menu bar, no Dock icon, no windows
- **Smart units** — Auto-selects the most readable unit: `B/s` → `KB/s` → `MB/s` → `GB/s`
- **All physical interfaces** — Adds up Wi-Fi, Ethernet and USB tethering (`en*`); VPN and proxy tunnels are left out, so their traffic is not counted twice
- **Session stats** — Tracks cumulative upload/download since last reset
- **1-hour chart** — The menu draws the last hour of total upload/download speed (one point per 10 s, about 3 KB of memory, nothing drawn while the menu is closed)
- **Per-process speed** — While the menu is open, lists the processes using the network, download first, averaged over the last 3 samples; sampling stops when the menu closes
- **Lightweight** — Plain AppKit, zero dependencies; about 0.5% CPU with the menu closed (measured Dec 2026)

---

## 📦 Installation

### Direct Download

Download the latest `NetworkSpeedBar.zip` from the [Releases](https://github.com/eiis/NetworkSpeedBar/releases/latest) page, unzip it, and move `NetworkSpeedBar.app` to your `/Applications` folder.

### Homebrew

```bash
brew install --cask eiis/tap/networkspeedbar
```

### Build from Source

```bash
git clone https://github.com/eiis/NetworkSpeedBar.git
cd NetworkSpeedBar
bash build.sh
open build/NetworkSpeedBar.app
```

`build.sh` needs only the Command Line Tools (`xcode-select --install`), not Xcode: it compiles with swiftc and produces an ad-hoc signed `build/NetworkSpeedBar.app`.

Run the unit tests with `swift test` (Swift Testing, needs Swift 6; Command Line Tools are enough).

Or use Xcode: `open NetworkSpeedBar.xcodeproj`, select the `NetworkSpeedBar` target → **Signing & Capabilities** → choose your Apple ID team → press `⌘R`.

> **Requirements:** macOS 13.0 Ventura or later. Building from source needs Swift 5.9+ (Command Line Tools or Xcode 15+).

---

## 🖥 Usage

### Menu Bar Display

The status item shows two rows in a monospaced font:

```
↑ 1.24 MB/s
↓ 3.87 MB/s
```

### Menu

Click the speed display to open the dropdown:

| Item | Description |
|------|-------------|
| Session Upload / Download | Cumulative traffic since last reset |
| Last hour | Line chart of total upload/download speed, one point per 10 s |
| Per-process speed | The 8 fastest processes using the network, refreshed every second, download first, averaged over the last 3 samples (only while the menu is open) |
| Refresh Interval | Current sampling frequency |
| Speed Unit | Current unit preference |
| Reset Statistics | Clear session counters |
| Preferences... | Open the preferences window |
| Launch at Login | Start the app when you log in (`SMAppService`); also in Preferences. A dash means it waits for approval in System Settings → Login Items |
| Quit | Quit the app |

Menu items have no ⌘ shortcuts.

### Preferences

| Setting | Options | Default |
|---------|---------|---------|
| Refresh interval | 0.5s / 1s / 2s / 5s | 2s |
| Speed unit | Auto / Fixed KB/s / Fixed MB/s | Auto |
| Menu bar color | Monochrome / Colored arrows (↑ orange, ↓ blue, as in the chart) | Monochrome |
| Launch at login | On / Off | Off |

Settings persist across launches via `UserDefaults` (launch at login is kept by the system instead).

---

## ⚙️ How It Works

Every tick, `NetworkMonitor` lists the active physical interfaces (`en*`) with `getifaddrs` and reads their 64-bit byte counters from the interface MIB (`sysctl`, `IFMIB_IFDATA`). Deltas are taken per interface against the previous snapshot (a new interface only sets a baseline, a smaller counter counts as 0), summed, and divided by the elapsed time to give bytes/second. Session totals are tracked separately for the menu display.

While the menu is open, `ProcessTrafficSampler` runs one system `nettop -P -L 0 -s 1 -x -J bytes_in,bytes_out -t external` (a sample every second, read through a pseudo-terminal so it is not held in a pipe buffer) and `NettopParser` turns the difference between consecutive samples into per-process speeds. nettop's cost is in the ongoing sampling (about 142% CPU at `-s 1`, measured Dec 2026), so it runs only while the menu is open and is stopped as soon as the menu closes. It is also stopped when the app quits, including on kill or crash. With a proxy such as Surge, most traffic is counted under the proxy process.

---

## 📁 Project Structure

```
NetworkSpeedBar/
├── AppDelegate.swift
├── NetworkSpeedBarApp.swift
├── Core/
│   ├── NetworkMonitor.swift            # getifaddrs sampling, speed delta calculation
│   ├── ProcessTrafficSampler.swift    # Runs nettop while the menu is open
│   ├── NettopParser.swift             # Parses nettop CSV into per-process speeds
│   ├── SpeedHistory.swift             # Ring buffer of the last hour of total speed
│   └── SpeedFormatter.swift           # Byte/speed formatting
├── Model/
│   ├── SpeedSnapshot.swift            # Snapshot struct for delta calculation
│   └── AppSettings.swift              # Settings + UserDefaults persistence
├── MenuBar/
│   ├── SpeedChartView.swift           # The 1-hour chart in the menu
│   └── StatusBarController.swift      # NSStatusItem, menu, Combine bindings
├── Settings/
│   └── PreferencesWindowController.swift  # AppKit preferences window
└── Resources/
    └── Info.plist                     # LSUIElement = YES (no Dock icon)
Tests/                                  # Unit tests (swift test)
Package.swift                           # Only for swift test
```

---

## 🗺 Roadmap

- [x] Speed chart (last hour of total speed, in the menu)
- [x] Per-process speed (via the system nettop, no Network Extension needed)
- [ ] Monthly data cap alerts
- [x] Launch at login

---

## 📄 License

[MIT](./LICENSE) © 2026 eiis
