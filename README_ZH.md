<div align="center">

<img src="assets/icon.png" width="96" height="96" alt="Wave 应用图标" />

# Wave

[English](README.md) | **简体中文**

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?style=flat-square&logo=apple&logoColor=white)](#系统要求)
[![Apple Silicon](https://img.shields.io/badge/芯片-Apple%20Silicon-0A84FF?style=flat-square)](#系统要求)
[![Pure AppKit](https://img.shields.io/badge/Swift-纯原生%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white)](#技术细节)
[![Size ~187 KB](https://img.shields.io/badge/体积-~187%20KB-34C759?style=flat-square)](#特色)

一款极简、原生的 macOS 菜单栏实时网速监控工具——小巧省电、无冗余界面，开代理、VPN 或分流时依然准确不翻倍。

</div>

---

## 特色

- **极简耐看、绝不抖动**：紧凑双行 `↑` / `↓` 排版，等宽数字搭配固定宽度，网速波动时菜单栏图标不会左右乱跳；自动适配 macOS 浅色与深色菜单栏。
- **开代理 / VPN / 分流不翻倍**：很多网速软件在开启代理、VPN 或 TUN 增强模式（Clash、Surge、Sing-box、WireGuard、Tailscale 等）时会重复统计导致网速翻倍。Wave 只统计真实的物理网卡流量，代理流量和分流直连都只算一次。
- **极致轻量省电**：程序本体不到 200 KB，内存占用仅约 12–15 MB，运行期零磁盘写入；无流量变化时不刷新界面，电脑息屏时自动暂停并归零。
- **纯原生菜单设置**：点开菜单栏即可完成全部设置，没有多余弹窗：
  - 刷新间隔：`0.5 秒` / `1 秒` / `2 秒` / `3 秒`
  - 网速单位：`KB/s`（字节）或 `Kbps`（比特）
  - 箭头样式：`↑↓` 或 `▲▼`
  - 监控范围：自动（所有物理网卡）或指定某张网卡（已连接网卡自动置顶）
  - 开机自动启动
- **自动跟随系统语言**：内置简体中文与英文，随 macOS 系统语言自动切换。

---

## 系统要求

- macOS 13.0（Ventura）及以上（兼容 Sonoma、Sequoia、Tahoe）
- Apple Silicon 芯片（`arm64`）

---

## 安装使用

### 直接下载 DMG（推荐）
1. 前往 [Releases](../../releases) 页面下载 `Wave.dmg`。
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
└── scripts/
    ├── build.sh                 # 编译、生成 AppIcon.icns、组装并签名 .app
    ├── build_dmg.sh             # 打包可分发的 .dmg 镜像
    └── generate_icon.swift      # 代码生成 macOS AppIcon.icns 图标
```

</details>
