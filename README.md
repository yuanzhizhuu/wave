<div align="center">

<img src="assets/icon.png" width="88" height="88" alt="Wave" />

# Wave

A minimal macOS menu bar network speed monitor.

[Download](https://github.com/yuanzhizhuu/wave/releases/latest) · **English** · [简体中文](README_ZH.md)

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.png" />
  <img alt="Wave preview" src="assets/hero-light.png" width="800" />
</picture>

</div>

---

## What it does

- Two-line `↑` / `↓` menu bar readout in Standard (`62pt`, `KB/s` / `Kbps`) or Compact (`42pt`, `K`) style, plus a minimal Wave dual-wave icon mode (`22pt`), monospaced digits, quiet offline indicator (`—`), monochrome template rendering by default, and optional Colored Icons matching the dropdown blue/amber palette.
- Reads physical network interfaces only — stays accurate with VPN, proxy, TUN, and split-tunnel setups (Clash, Surge, Sing-box, WireGuard, Tailscale, etc.) without double-counting.
- Pure Swift / AppKit with no third-party dependencies, no popovers, no history database, and no disk writes.
- Skips redraws when unchanged; pauses and resets to zero while the display sleeps.
- Native menu with a borderless live Wave header (color-coded real-time `↑` / `↓` rates, 60-sample in-memory dual-wave sparkline drawn only while open with interactive point-by-point hover scrubbing, and click-to-copy physical LAN IP), plus all preferences tucked cleanly under a single Settings submenu (Display, Arrows — hidden in Wave mode while keeping your last choice — Unit, Refresh, Interface, Colored Icons, and Open at Login) alongside GitHub Releases update check.
- Follows system language (English and Simplified Chinese).

## Requirements

- macOS 13.0 or later
- Apple Silicon (`arm64`)

## Install

Download `Wave.dmg` from [Releases](https://github.com/yuanzhizhuu/wave/releases/latest) and drag `Wave.app` to `Applications`.

> **Ad-hoc signed**: If macOS blocks the first launch, allow it in **System Settings → Privacy & Security**, or run:
> ```bash
> xattr -cr /Applications/Wave.app
> ```

### Build from source

Requires macOS Command Line Tools (`swiftc`, `codesign`, `hdiutil`).

```bash
./scripts/build.sh      # dist/Wave.app
./scripts/build_dmg.sh  # dist/Wave.dmg
```

<details>
<summary>Technical details</summary>

- **Counters**: 64-bit kernel counters via `sysctl` (`NET_RT_IFLIST2` / `if_data64`) with a reusable buffer; excludes virtual interfaces (`utun*`, `lo*`, `bridge*`, `awdl*`) and filters sub-1 KB/s background chatter.
- **Scheduling**: Serial `.utility` QoS `DispatchQueue`, `DispatchSourceTimer` with coalescing leeway, event-driven `NWPathMonitor` + `SCDynamicStore` interface/IP notifications, and `NSWorkspace` sleep/wake notifications.
- **Launch at Login**: `SMAppService.mainApp`.

```text
wave/
├── Sources/
│   ├── main.swift
│   ├── AppDelegate.swift
│   ├── NetworkMonitor.swift
│   ├── SpeedFormatter.swift
│   ├── SettingsStore.swift
│   ├── StatusBarRenderer.swift
│   ├── MenuHeaderView.swift
│   ├── UpdateChecker.swift
│   └── UpdateWindowController.swift
├── Resources/
│   ├── Info.plist
│   ├── en.lproj/Localizable.strings
│   └── zh-Hans.lproj/Localizable.strings
├── scripts/
│   ├── build.sh
│   ├── build_dmg.sh
│   ├── generate_icon.swift
│   ├── generate_hero.swift
│   └── generate_social_preview.swift
└── LICENSE
```

</details>

## License

[MIT](LICENSE)
