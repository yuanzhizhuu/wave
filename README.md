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

- Two-line `↑` / `↓` speed readout in the menu bar, fixed width (`62pt`), monospaced digits, template-rendered for light and dark mode.
- Reads physical network interfaces only — stays accurate with VPN, proxy, TUN, and split-tunnel setups (Clash, Surge, Sing-box, WireGuard, Tailscale, etc.) without double-counting.
- Pure Swift / AppKit with no third-party dependencies, no popovers, no history database, and no disk writes.
- Skips redraws when unchanged; pauses and resets to zero while the display sleeps.
- Native menu controls: refresh interval (`0.5s` / `1s` / `2s` / `3s`), unit (`KB/s` / `Kbps`), arrow style (`↑↓` / `▲▼`), interface scope, Launch at Login, and GitHub Releases update check.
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
- **Scheduling**: Serial `.utility` QoS `DispatchQueue`, `DispatchSourceTimer` with coalescing leeway, `NWPathMonitor` for interface changes, and `NSWorkspace` sleep/wake notifications.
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
