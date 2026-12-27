<div align="center">

<img src="assets/icon.png" width="72" height="72" alt="Wave" />

# Wave

在 Mac 菜单栏显示网速。

[下载](https://github.com/yuanzhizhuu/wave/releases/latest) · [English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.png" />
  <img src="assets/hero-light.png" width="760" alt="Wave 在 Mac 菜单栏显示上下行网速，展开菜单可见近期波形和本机 IP 地址" />
</picture>

</div>

在菜单栏实时显示上传和下载速度，支持标准、紧凑和波浪图标三种样式，也可以切换字节或比特单位。

点开菜单能看到最近一段时间的速度曲线，鼠标滑过可以回看每一刻的读数，点击底部即可复制本机局域网 IPv4 地址。

只统计物理网卡流量，使用 VPN 或代理时不会重复计数；历史记录只留在内存中，息屏时自动暂停。

## 安装

适用于 Apple 芯片的 Mac，系统要求 macOS 13 或更高版本。

下载 [Wave.dmg](https://github.com/yuanzhizhuu/wave/releases/latest)，将 Wave 拖入「应用程序」。

Wave 采用临时签名。首次打开如被系统拦截，可在「系统设置 → 隐私与安全性」中允许打开。

## 编译

```sh
./scripts/build.sh
```

<details>
<summary>开发说明</summary>

使用 Swift 和 AppKit 编写，无第三方依赖。从源码编译建议使用包含 macOS 27 SDK 或更新版本的命令行工具（`swiftc`、`codesign`、`diskutil` / `hdiutil`）。

```sh
./scripts/test.sh       # 运行配置/多语言、回归与图片校验
./scripts/build_dmg.sh  # 重新编译并生成 DMG
./scripts/generate_hero.sh --with-icon  # 重新生成并校验应用图标和 README 预览图
```

启动后会静默检查 GitHub Releases 更新，之后按周期复查。偏好与更新状态保存在系统 `UserDefaults` 中。

</details>

## 许可

[MIT](LICENSE)
