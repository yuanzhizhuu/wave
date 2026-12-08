<div align="center">

<img src="assets/icon.png" width="96" height="96" alt="Wave App Icon" />

# Wave

**A minimal, native macOS menu bar network speed monitor.**  
Ultra-lightweight. Zero dependencies. Accurate under VPN, proxy, and split-tunneling.

**English** · [简体中文](README_ZH.md)

[![Download Wave](https://img.shields.io/badge/Download-Wave.dmg-0A84FF?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/yuanzhizhuu/wave/releases/latest)

[![Latest Release](https://img.shields.io/github/v/release/yuanzhizhuu/wave?style=flat-square&color=0A84FF&label=Release)](https://github.com/yuanzhizhuu/wave/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/yuanzhizhuu/wave/total?style=flat-square&color=34C759&label=Downloads)](https://github.com/yuanzhizhuu/wave/releases)
[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-1D1D1F?style=flat-square&logo=apple&logoColor=white)](#requirements)
[![Apple Silicon](https://img.shields.io/badge/Arch-Apple%20Silicon-0A84FF?style=flat-square)](#requirements)
[![Pure AppKit](https://img.shields.io/badge/Swift-Pure%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white)](#technical-details)
[![License MIT](https://img.shields.io/badge/License-MIT-8E8E93?style=flat-square)](LICENSE)

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.png" />
  <img alt="Wave macOS Menu Bar Preview" src="assets/hero-light.png" width="800" />
</picture>

</div>

---

## At a Glance

| | Wave | Typical Speed Monitors |
| :--- | :--- | :--- |
| **VPN / Proxy / TUN Accuracy** | **Accurate (1×)** — physical NICs only | Often **2× inflated** (`utun*` + `en0`) |
| **Footprint** | **Ultra-lightweight** (pure Swift / AppKit, zero deps) | Heavy (10–60+ MB, third-party frameworks) |
| **Memory Usage** | **~12–15 MB** (zero disk writes) | 50–150+ MB |
| **Menu Bar Jitter** | **None** (`62pt` fixed width + tabular digits) | Shifts constantly as digits change |
| **Idle & Sleep Behavior** | **Zero redraws** when idle; pauses on sleep | Continuous polling & redraws |
| **Price & License** | **Free & Open Source (MIT)** | Paid or freemium |

---

## Features

- **Clean & Jitter-Free**: Compact two-line `↑` / `↓` display with fixed width and monospaced digits, rendered as a Retina template image that adapts seamlessly to light and dark menu bars.
- **Accurate Under VPN & Proxy**: Works cleanly with Clash, Surge, Sing-box, WireGuard, Tailscale, and split-tunnel rules. Measures real physical interfaces only, automatically excluding virtual tunnels (`utun*`), loopback (`lo*`), bridges, and AirDrop (`awdl*`).
- **Ultra-Lightweight & Battery-Friendly**: No heavy popovers, no background database, no SwiftUI/Electron overhead. Runs on Apple Silicon Efficiency Cores and automatically pauses and resets to zero when your display sleeps.
- **Native Menu Controls**: Click the menu bar item to adjust everything right in place:
  - Refresh interval: `0.5s` / `1s` / `2s` / `3s`
  - Speed unit: `KB/s` (Bytes) or `Kbps` (Bits)
  - Arrow style: `↑↓` (Classic) or `▲▼` (Triangle)
  - Interface scope: Auto (all physical interfaces) or a specific NIC (connected interfaces prioritized)
  - Native Launch at Login
- **Automatic Localization**: Follows your macOS system language (English & Simplified Chinese).

---

## Requirements

- macOS 13.0 (Ventura) or later — compatible with Sonoma, Sequoia, and Tahoe
- Apple Silicon (`arm64`)

---

## Installation

### Download DMG (Recommended)
1. Download `Wave.dmg` from [Releases](https://github.com/yuanzhizhuu/wave/releases/latest).
2. Open `Wave.dmg` and drag `Wave.app` into your `Applications` folder.
3. Launch **Wave** from Applications.

> **First Launch Note**  
> Wave is locally ad-hoc signed (without a paid Apple Developer notarization certificate), so macOS Gatekeeper may block the first launch when downloaded from the internet.  
> Open **System Settings → Privacy & Security** and click **Open Anyway**, or run:
> ```bash
> xattr -cr /Applications/Wave.app
> ```

### Build from Source
Requires macOS Command Line Tools (`swiftc`, `codesign`, `hdiutil`). No Xcode or external dependencies needed.

```bash
# Build dist/Wave.app
./scripts/build.sh

# Package dist/Wave.dmg (auto-builds Wave.app if missing)
./scripts/build_dmg.sh
```

---

## Technical Details

<details>
<summary>Expand architecture, kernel counters & project structure</summary>

- **Zero dependencies**: Pure Swift + `AppKit` (no `SwiftUI`, `Combine`, or third-party packages).
- **64-bit kernel counters**: Reads `NET_RT_IFLIST2` / `if_data64` via `sysctl` with a reusable buffer, avoiding 32-bit 4 GB counter wraparounds and excluding virtual interfaces (`utun*`, `lo*`, `bridge*`, `awdl*`).
- **Low-power scheduling**: Runs sampling on a serial `.utility` QoS `DispatchQueue` (Apple Silicon Efficiency Cores) with timer coalescing (`DispatchSourceTimer` leeway), `NWPathMonitor` for event-driven NIC changes, and `NSWorkspace` sleep/wake hooks.
- **Native Launch at Login**: Uses `SMAppService.mainApp` with automatic redirect to System Settings when approval is required.
- **Crisp Retina rendering**: Draws a `62×22pt` template `NSImage` with pre-cached attributes and SF Symbols; skips main-thread updates whenever formatted text is unchanged.

```text
wave/
├── Sources/
│   ├── main.swift               # Entry point & single-instance guard
│   ├── AppDelegate.swift        # Status item, native NSMenu & sleep/wake lifecycle
│   ├── NetworkMonitor.swift     # Physical NIC discovery & 64-bit sysctl sampler
│   ├── SpeedFormatter.swift     # Zero-bridge integer speed formatter
│   ├── SettingsStore.swift      # UserDefaults preferences & SMAppService wrapper
│   └── StatusBarRenderer.swift  # Fixed-width Retina template menu bar renderer
├── Resources/
│   ├── Info.plist
│   ├── en.lproj/Localizable.strings
│   └── zh-Hans.lproj/Localizable.strings
├── scripts/
│   ├── build.sh                 # Compile, generate AppIcon.icns, assemble & sign .app
│   ├── build_dmg.sh             # Package distributable .dmg image
│   ├── generate_icon.swift      # Procedural macOS AppIcon.icns generator
│   ├── generate_hero.swift      # Retina light/dark README showcase generator
│   └── generate_social_preview.swift # 1280x640 GitHub Social Preview generator
├── assets/
│   ├── icon.png
│   ├── hero-light.png
│   ├── hero-dark.png
│   └── social-preview.png
└── LICENSE
```

</details>

---

## License

Released under the [MIT License](LICENSE).
