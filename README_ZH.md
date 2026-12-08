<div align="center">

<img src="assets/icon.png" width="96" height="96" alt="Wave 应用图标" />

# Wave

**极简、原生的 macOS 菜单栏实时网速监控工具。**  
极致轻巧 · 零第三方依赖 · 开代理 / VPN / 分流准确不翻倍。

[English](README.md) · **简体中文**

[![下载 Wave](https://img.shields.io/badge/立即下载-Wave.dmg-0A84FF?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/yuanzhizhuu/wave/releases/latest)

[![最新版本](https://img.shields.io/github/v/release/yuanzhizhuu/wave?style=flat-square&color=0A84FF&label=%E7%89%88%E6%9C%AC)](https://github.com/yuanzhizhuu/wave/releases/latest)
[![下载量](https://img.shields.io/github/downloads/yuanzhizhuu/wave/total?style=flat-square&color=34C759&label=%E4%B8%8B%E8%BD%BD%E9%87%8F)](https://github.com/yuanzhizhuu/wave/releases)
[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-1D1D1F?style=flat-square&logo=apple&logoColor=white)](#系统要求)
[![Apple Silicon](https://img.shields.io/badge/芯片-Apple%20Silicon-0A84FF?style=flat-square)](#系统要求)
[![Pure AppKit](https://img.shields.io/badge/Swift-纯原生%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white)](#技术细节)
[![MIT 协议](https://img.shields.io/badge/协议-MIT-8E8E93?style=flat-square)](LICENSE)

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.png" />
  <img alt="Wave macOS 菜单栏预览" src="assets/hero-light.png" width="800" />
</picture>

</div>

---

## 核心对比

| | Wave | 常见网速监控软件 |
| :--- | :--- | :--- |
| **开代理 / VPN / TUN 准确度** | **真实 1×**（仅统计物理网卡） | 经常 **虚高 2×**（虚拟网卡叠加） |
| **体量与依赖** | **极致轻量**（纯 Swift / AppKit，零第三方依赖） | 臃肿（10–60+ MB，含大量框架依赖） |
| **内存占用** | **约 12–15 MB**（零磁盘写入） | 50–150+ MB |
| **菜单栏防抖动** | **绝不跳动**（固定 `62pt` + 等宽数字） | 数字变化时图标左右晃动 |
| **空闲与息屏功耗** | **无变化零重绘**，息屏自动暂停归零 | 持续轮询与高频重绘 |
| **开源与费用** | **完全免费开源（MIT）** | 收费或功能受限 |

---

## 特色

- **极简耐看、绝不抖动**：紧凑双行 `↑` / `↓` 排版，固定宽度搭配等宽数字，采用 Retina 模板模式渲染，自动适配浅色与深色菜单栏。
- **开代理 / VPN / 分流不翻倍**：完美兼容 Clash、Surge、Sing-box、WireGuard、Tailscale 与各类分流规则。只统计真实物理网卡流量，自动排除虚拟网卡（`utun*`）、本机回环（`lo*`）、网桥及隔空投送（`awdl*`）。
- **极致轻量省电**：没有臃肿监控面板、不写后台数据库，优先调度至 Apple Silicon 能效核；无流量变化时不刷新界面，电脑息屏自动暂停并归零。
- **纯原生菜单设置**：点开菜单栏即可完成全部设置，无多余窗口：
  - 刷新间隔：`0.5 秒` / `1 秒` / `2 秒` / `3 秒`
  - 网速单位：`KB/s`（字节）或 `Kbps`（比特）
  - 箭头样式：`↑↓`（经典）或 `▲▼`（三角）
  - 监控范围：自动（所有物理网卡）或指定某张网卡（已连接网卡自动置顶）
  - 原生开机自动启动
- **自动跟随系统语言**：内置简体中文与英文，随 macOS 系统语言自动切换。

---

## 系统要求

- macOS 13.0（Ventura）及以上 — 兼容 Sonoma、Sequoia、Tahoe
- Apple Silicon 芯片（`arm64`）

---

## 安装使用

### 直接下载 DMG（推荐）
1. 前往 [Releases](https://github.com/yuanzhizhuu/wave/releases/latest) 页面下载 `Wave.dmg`。
2. 打开 `Wave.dmg`，将 `Wave.app` 拖入「应用程序（Applications）」文件夹。
3. 从应用程序中打开 **Wave** 即可。

> **首次打开提示**  
> 由于 Wave 使用本地免费自签名（未购买苹果开发者公证证书），从网络下载后首次打开可能会被系统拦截提示“无法验证开发者”或“已损坏”。  
> 请前往 **系统设置 → 隐私与安全性** 点击 **仍要打开**，或在终端执行：
> ```bash
> xattr -cr /Applications/Wave.app
> ```

### 从源码编译
仅需 macOS Command Line Tools（`swiftc`、`codesign`、`hdiutil`），无需安装 Xcode 或第三方依赖。

```bash
# 编译 dist/Wave.app
./scripts/build.sh

# 打包 dist/Wave.dmg（若无 Wave.app 会自动先编译）
./scripts/build_dmg.sh
```

---

## 技术细节

<details>
<summary>展开查看底层实现与项目结构</summary>

- **零第三方依赖**：纯 Swift + `AppKit` 实现，不引入 `SwiftUI`、`Combine` 或外部库。
- **64 位内核计数器**：通过 `sysctl` 读取 `NET_RT_IFLIST2` / `if_data64` 并复用缓冲区，避免 32 位计数器 4 GB 溢出；通过 `SystemConfiguration` 筛选真实物理网卡，排除 `utun*`、`lo*`、`bridge*`、`awdl*` 等虚拟接口。
- **低功耗调度**：后台采样运行在串行 `.utility` QoS 队列（优先调度至 Apple Silicon 能效核），配合 `DispatchSourceTimer` 定时器合并、`NWPathMonitor` 事件驱动更新网卡状态，以及 `NSWorkspace` 息屏/唤醒监听。
- **原生开机自启**：基于 `SMAppService.mainApp`，需要用户手动批准时自动跳转系统设置的登录项页面。
- **Retina 模板渲染**：固定 `62×22pt` 模板图像，预缓存字体属性与 SF Symbols；格式化后的显示文案无变化时直接跳过主线程重绘。

```text
wave/
├── Sources/
│   ├── main.swift               # 程序入口与单实例保护
│   ├── AppDelegate.swift        # 菜单栏图标、原生菜单与息屏/唤醒生命周期
│   ├── NetworkMonitor.swift     # 物理网卡发现与 64 位 sysctl 流量采样
│   ├── SpeedFormatter.swift     # 零桥接整数网速格式化
│   ├── SettingsStore.swift      # UserDefaults 配置与 SMAppService 开机自启封装
│   └── StatusBarRenderer.swift  # 固定宽度 Retina 模板图像渲染器
├── Resources/
│   ├── Info.plist
│   ├── en.lproj/Localizable.strings
│   └── zh-Hans.lproj/Localizable.strings
├── scripts/
│   ├── build.sh                 # 编译、生成 AppIcon.icns、组装并签名 .app
│   ├── build_dmg.sh             # 打包可分发的 .dmg 镜像
│   ├── generate_icon.swift      # 代码生成 macOS AppIcon.icns 图标
│   ├── generate_hero.swift      # 生成浅色/深色双主题 Retina 宣传效果图
│   └── generate_social_preview.swift # 生成 1280×640 GitHub 分享封面图
├── assets/
│   ├── icon.png
│   ├── hero-light.png
│   ├── hero-dark.png
│   └── social-preview.png
└── LICENSE
```

</details>

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
