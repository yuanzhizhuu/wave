<div align="center">

<img src="assets/icon.png" width="88" height="88" alt="Wave" />

# Wave

macOS メニューバー向けのミニマルな通信速度モニター。

[ダウンロード](https://github.com/yuanzhizhuu/wave/releases/latest) · [English](README.md) · [简体中文](README_ZH.md) · **日本語**

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.png" />
  <img alt="Wave プレビュー" src="assets/hero-light.png" width="800" />
</picture>

</div>

---

## 機能

- メニューバーに `↑` / `↓` の 2 行で速度を表示。固定幅（`62pt`）と等幅数字により表示がぶれず、テンプレート描画でライト／ダークモードに自動対応。
- 物理ネットワークインターフェースのみを計測。VPN・プロキシ・TUN・スプリットトンネル環境（Clash、Surge、Sing-box、WireGuard、Tailscale など）でも二重計上しません。
- Pure Swift / AppKit 実装。外部依存なし、ポップオーバーなし、履歴保存なし、実行時のディスク書き込みなし。
- 表示内容に変化がないときは再描画をスキップ。ディスプレイのスリープ中は計測を一時停止し、表示を 0 にリセット。
- ネイティブメニューから設定可能：更新間隔（`0.5s` / `1s` / `2s` / `3s`）、単位（`KB/s` / `Kbps`）、矢印スタイル（`↑↓` / `▲▼`）、対象インターフェース、ログイン時に開く。
- システム言語に自動追従（英語 / 簡体字中国語 / 日本語）。

## 動作環境

- macOS 13.0 以降
- Apple Silicon（`arm64`）

## インストール

[Releases](https://github.com/yuanzhizhuu/wave/releases/latest) から `Wave.dmg` をダウンロードし、`Wave.app` を「アプリケーション」フォルダへドラッグしてください。

> **アドホック署名について**：初回起動時に macOS にブロックされた場合は、**システム設定 → プライバシーとセキュリティ** から許可するか、ターミナルで次を実行してください：
> ```bash
> xattr -cr /Applications/Wave.app
> ```

### ソースからビルド

macOS Command Line Tools（`swiftc`、`codesign`、`hdiutil`）のみ必要です。

```bash
./scripts/build.sh      # dist/Wave.app を生成
./scripts/build_dmg.sh  # dist/Wave.dmg を生成
```

<details>
<summary>技術詳細</summary>

- **カウンタ取得**：`sysctl`（`NET_RT_IFLIST2` / `if_data64`）で 64 ビットカーネルカウンタを再利用バッファ経由で読み取り、`utun*`・`lo*`・`bridge*`・`awdl*` などの仮想インターフェースと 512 B/s 未満の微弱なノイズを除外。
- **スケジューリング**：直列 `.utility` QoS の `DispatchQueue`、コアレッシング付き `DispatchSourceTimer`、インターフェース変化検知用の `NWPathMonitor`、`NSWorkspace` のスリープ／復帰通知を使用。
- **ログイン時起動**：`SMAppService.mainApp` を使用。

```text
wave/
├── Sources/
│   ├── main.swift
│   ├── AppDelegate.swift
│   ├── NetworkMonitor.swift
│   ├── SpeedFormatter.swift
│   ├── SettingsStore.swift
│   └── StatusBarRenderer.swift
├── Resources/
│   ├── Info.plist
│   ├── en.lproj/Localizable.strings
│   ├── zh-Hans.lproj/Localizable.strings
│   └── ja.lproj/Localizable.strings
├── scripts/
│   ├── build.sh
│   ├── build_dmg.sh
│   ├── generate_icon.swift
│   ├── generate_hero.swift
│   └── generate_social_preview.swift
└── LICENSE
```

</details>

## ライセンス

[MIT](LICENSE)
