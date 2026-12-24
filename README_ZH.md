<div align="center">

<img src="assets/icon.png" width="72" height="72" alt="Wave" />

# Wave

在 Mac 菜单栏显示网速。

[下载](https://github.com/yuanzhizhuu/wave/releases/latest) · [English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.png" />
  <img src="assets/hero-light.png" width="380" alt="Wave 在 Mac 菜单栏显示上下行网速，展开菜单可见近期波形和本机 IP 地址" />
</picture>

</div>

实时显示上传和下载速度。点开菜单，可以查看最近的网速变化，或复制本机的局域网 IPv4 地址。

Wave 直接读取物理网卡流量，避免重复统计 VPN 隧道中的流量。网速历史只保存在内存中。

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
./scripts/test.sh       # 运行回归测试
./scripts/build_dmg.sh  # 重新编译并生成 DMG
```

启动后会静默检查 GitHub Releases 更新，之后按周期复查。偏好与更新状态保存在系统 `UserDefaults` 中。

</details>

## 许可

[MIT](LICENSE)
