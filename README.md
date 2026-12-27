<div align="center">

<img src="assets/icon.png" width="72" height="72" alt="Wave" />

# Wave

Network speed in your Mac’s menu bar.

[Download](https://github.com/yuanzhizhuu/wave/releases/latest) · [简体中文](README_ZH.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.png" />
  <img src="assets/hero-light.png" width="760" alt="Wave in the macOS menu bar with upload and download speeds, a graph of recent activity, and a local IP address" />
</picture>

</div>

Wave shows live upload and download speeds in the menu bar, with Standard, Compact, and Wave icon styles, plus a choice of bytes or bits.

Click the menu bar item to view recent activity, hover across the graph to inspect earlier readings, or click the bottom row to copy your local IPv4 address.

It reads physical network interfaces only, so VPN and proxy traffic isn’t counted twice. Speed history stays in memory, and sampling pauses automatically while the display sleeps.

## Install

Requires macOS 13 or later and a Mac with Apple silicon.

Download [Wave.dmg](https://github.com/yuanzhizhuu/wave/releases/latest) and drag Wave to Applications.

Wave is ad-hoc signed. If macOS blocks the first launch, you can allow it in System Settings → Privacy & Security.

## Build

```sh
./scripts/build.sh
```

<details>
<summary>Development</summary>

Wave uses Swift and AppKit, with no third-party dependencies. Command Line Tools with the macOS 27 SDK or later is recommended for source builds (`swiftc`, `codesign`, `diskutil` / `hdiutil`).

```sh
./scripts/test.sh       # Run plist/localization, regression, and artwork checks
./scripts/build_dmg.sh  # Rebuild the app and create the DMG
./scripts/generate_hero.sh --with-icon  # Regenerate and check the app icon and README previews
```

Wave checks GitHub Releases for updates shortly after launch and periodically thereafter. Preferences and update state are stored in `UserDefaults`.

</details>

## License

[MIT](LICENSE)
