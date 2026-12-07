<div align="center">

<img src="assets/icon.png" width="96" height="96" alt="Wave App Icon" />

# Wave

**English** | [简体中文](README_ZH.md)

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?style=flat-square&logo=apple&logoColor=white)](#requirements)
[![Apple Silicon](https://img.shields.io/badge/Arch-Apple%20Silicon-0A84FF?style=flat-square)](#requirements)
[![Pure AppKit](https://img.shields.io/badge/Swift-Pure%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white)](#technical-details)
[![Size ~187 KB](https://img.shields.io/badge/Binary-~187%20KB-34C759?style=flat-square)](#features)

A minimal, native macOS menu bar network speed monitor — lightweight, clean, and accurate even when using VPNs, proxies, or split-tunneling.

</div>

---

## Features

- **Clean & Jitter-Free**: Compact two-line `↑` / `↓` display with fixed width and monospaced digits, so your menu bar icons never jump around. Adapts automatically to light and dark menu bars.
- **Accurate Under VPN & Proxy**: Many menu bar speed apps double-count traffic when a proxy, VPN, or TUN mode (Clash, Surge, Sing-box, WireGuard, Tailscale, etc.) is active. Wave measures real physical network interfaces only, so both proxied and split-tunnel direct traffic are counted once.
- **Ultra-Lightweight & Battery-Friendly**: Under 200 KB binary, ~12–15 MB RAM, zero disk writes, no heavy popovers, zero redraws when idle, and automatically pauses and resets to zero when your display sleeps.
- **Native Menu Controls**: Click the menu bar item to adjust everything in one clean native menu:
  - Refresh interval: `0.5s` / `1s` / `2s` / `3s`
  - Speed unit: `KB/s` (Bytes) or `Kbps` (Bits)
  - Arrow style: `↑↓` or `▲▼`
  - Interface scope: Auto (all physical interfaces) or a specific interface (connected interfaces listed first)
  - Launch at Login
- **Automatic Language Support**: Follows your macOS system language (English & Simplified Chinese).

---

## Requirements

- macOS 13.0 (Ventura) or later (supports Sonoma, Sequoia, and Tahoe)
- Apple Silicon (`arm64`)

---

## Installation

### Download DMG (Recommended)
1. Download `Wave.dmg` from [Releases](../../releases).
2. Open `Wave.dmg` and drag `Wave.app` into your `Applications` folder.
3. Launch **Wave** from Applications.

> **First Launch Note**  
> Wave is locally ad-hoc signed (not notarized with a paid Apple Developer certificate), so macOS may block the first launch when downloaded from the internet.  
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
<summary>Architecture, accuracy details & project structure</summary>

- **Zero dependencies**: Pure Swift + `AppKit` (no `SwiftUI`, `Combine`, or third-party packages).
- **64-bit kernel counters**: Reads `NET_RT_IFLIST2` / `if_data64` via `sysctl` with a reusable buffer, avoiding 32-bit 4 GB counter wraparounds and excluding virtual interfaces (`utun*`, `lo*`, `bridge*`, `awdl*`).
- **Low-power scheduling**: Runs sampling on a serial `.utility` QoS `DispatchQueue` (Apple Silicon Efficiency Cores) with timer coalescing (`DispatchSourceTimer` leeway), `NWPathMonitor` for event-driven NIC changes, and `NSWorkspace` sleep/wake hooks.
- **Native Launch at Login**: Uses `SMAppService.mainApp` with automatic fallback to System Settings when approval is required.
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
└── scripts/
    ├── build.sh                 # Compile, generate AppIcon.icns, assemble & sign .app
    ├── build_dmg.sh             # Package distributable .dmg image
    └── generate_icon.swift      # Procedural macOS AppIcon.icns generator
```

</details>
