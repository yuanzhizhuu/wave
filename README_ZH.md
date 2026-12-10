<div align="center">

<img src="assets/icon.png" width="88" height="88" alt="Wave" />

# Wave

一个极简的 macOS 菜单栏网速显示工具。

[下载 DMG](https://github.com/yuanzhizhuu/wave/releases/latest) · [English](README.md) · **简体中文**

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.png" />
  <img alt="Wave 预览" src="assets/hero-light.png" width="800" />
</picture>

</div>

---

## 功能

- 菜单栏双行 `↑` / `↓` 网速显示，固定宽度（`62pt`）搭配等宽数字，模板模式自动适配浅色与深色菜单栏。
- 仅统计物理硬件网卡流量，在 VPN、代理、TUN 与分流场景（Clash、Surge、Sing-box、WireGuard、Tailscale 等）下不重复计数。
- 纯 Swift / AppKit 实现，无第三方依赖，无弹窗面板，不记录历史流量，运行期无磁盘写入。
- 网速无变化时不重绘；息屏自动暂停并归零。
- 原生下拉菜单设置：刷新间隔（`0.5s` / `1s` / `2s` / `3s`）、单位（`KB/s` / `Kbps`）、箭头样式（`↑↓` / `▲▼`）、指定网卡、开机自动启动与 GitHub Releases 检查更新。
- 跟随系统语言（简体中文 / 英文）。

## 环境要求

- macOS 13.0 及以上
- Apple Silicon（`arm64`）

## 安装

前往 [Releases](https://github.com/yuanzhizhuu/wave/releases/latest) 下载 `Wave.dmg`，将 `Wave.app` 拖入「应用程序」。

> **自签名说明**：首次打开若被系统拦截，请在 **系统设置 → 隐私与安全性** 中选择允许，或在终端执行：
> ```bash
> xattr -cr /Applications/Wave.app
> ```

### 从源码编译

仅需 macOS Command Line Tools（`swiftc`、`codesign`、`hdiutil`）。

```bash
./scripts/build.sh      # 生成 dist/Wave.app
./scripts/build_dmg.sh  # 生成 dist/Wave.dmg
```

<details>
<summary>实现细节</summary>

- **流量统计**：通过 `sysctl` 读取 64 位内核计数器（`NET_RT_IFLIST2` / `if_data64`）并复用缓冲区，排除 `utun*`、`lo*`、`bridge*`、`awdl*` 等虚拟网卡，并过滤 1 KB/s 以下的后台底噪。
- **调度与功耗**：串行 `.utility` QoS 队列、`DispatchSourceTimer` 定时器合并、`NWPathMonitor` 监听网卡变化、`NSWorkspace` 监听息屏与唤醒。
- **开机自启**：基于 `SMAppService.mainApp`。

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

## 协议

[MIT](LICENSE)
