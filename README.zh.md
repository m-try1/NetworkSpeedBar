# NetworkSpeedBar

<p align="center">
  <a href="https://github.com/eiis/NetworkSpeedBar/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="License: MIT"></a>
  <a href="https://swift.org"><img src="https://img.shields.io/badge/Swift-5.9+-orange.svg" alt="Swift 5.9+"></a>
  <a href="https://www.apple.com/macos/ventura/"><img src="https://img.shields.io/badge/macOS-13.0+-blue.svg" alt="macOS 13.0+"></a>
  <a href="https://github.com/eiis/NetworkSpeedBar/releases/latest"><img src="https://img.shields.io/github/v/release/eiis/NetworkSpeedBar" alt="最新版本"></a>
  <a href="https://github.com/eiis/NetworkSpeedBar/releases/latest"><img src="https://img.shields.io/github/downloads/eiis/NetworkSpeedBar/total" alt="下载次数"></a>
</p>

<p align="center">📶 轻量级 macOS 菜单栏网速监控，无 Dock 图标，无窗口</p>

<p align="center">
  <a href="./README.md">English</a> ·
  <a href="https://github.com/eiis/NetworkSpeedBar/releases/latest">下载</a> ·
  <a href="https://github.com/eiis/NetworkSpeedBar/issues">反馈</a>
</p>

---

## ✨ 功能特性

- **实时速率** — 上传和下载速率，默认每 2 秒刷新（可选 0.5–5 秒）
- **常驻菜单栏** — 无 Dock 图标，无窗口，始终可见
- **智能单位** — 自动选择最合适的显示单位：`B/s` → `KB/s` → `MB/s` → `GB/s`
- **物理网卡统计** — 合计 Wi-Fi、有线、USB 共享网络等物理网卡（`en*`）；不计 VPN 和代理的隧道接口，避免同一份流量算两遍
- **本次流量** — 记录本次运行的累计上传/下载量，支持手动重置
- **1 小时折线图** — 菜单里画过去 1 小时的总上传/下载速度（每 10 秒一个点，约 3 KB 内存，菜单关着时不绘制）
- **按进程网速** — 打开菜单时列出正在用网的进程，下载在前、上传在后，取最近 3 次采样的平均；菜单关闭即停止统计
- **轻量** — 纯 AppKit，零第三方依赖；菜单关着时 CPU 约 0.5%（2026-12 实测）

---

## 📦 安装

### 直接下载

从 [Releases](https://github.com/eiis/NetworkSpeedBar/releases/latest) 页面下载最新的 `NetworkSpeedBar.zip`，解压后将 `NetworkSpeedBar.app` 移动到 `/Applications` 文件夹即可。

### Homebrew

```bash
brew install --cask eiis/tap/networkspeedbar
```

### 从源码编译

```bash
git clone https://github.com/eiis/NetworkSpeedBar.git
cd NetworkSpeedBar
bash build.sh
open build/NetworkSpeedBar.app
```

`build.sh` 只需要 Command Line Tools（`xcode-select --install`），不用装 Xcode：用 swiftc 编译，生成 ad-hoc 签名的 `build/NetworkSpeedBar.app`。

单元测试：`swift test`（用 Swift Testing，需要 Swift 6；Command Line Tools 即可）。

也可以用 Xcode：`open NetworkSpeedBar.xcodeproj`，选择 `NetworkSpeedBar` target → **Signing & Capabilities** → 选择你的 Apple ID 团队 → 按 `⌘R` 运行。

> **系统要求：** macOS 13.0 Ventura 及以上。源码编译需要 Swift 5.9+（Command Line Tools 或 Xcode 15+）。

---

## 🖥 使用说明

### 菜单栏显示

状态栏以等宽字体分两行显示：

```
↑ 1.24 MB/s
↓ 3.87 MB/s
```

### 菜单

点击速率显示区域展开菜单：

| 菜单项 | 说明 |
|--------|------|
| 本次上传 / 本次下载 | 本次运行的累计流量 |
| 过去 1 小时 | 总上传/下载速度折线图，每 10 秒一个点 |
| 进程网速 | 最快的 8 个正在用网的进程，每秒刷新，下载在前，取最近 3 次采样平均（仅菜单打开时统计） |
| 刷新间隔 | 当前采样频率 |
| 显示单位 | 当前单位偏好 |
| 重置统计 | 清零本次累计流量 |
| 偏好设置... | 打开偏好设置窗口 |
| 开机自启动 | 登录时自动启动（`SMAppService`），偏好设置里也能开关；显示短横表示还需在「系统设置 → 登录项」批准 |
| 退出 | 退出应用 |

菜单项没有 ⌘ 快捷键。

### 偏好设置

| 设置项 | 可选值 | 默认值 |
|--------|--------|--------|
| 刷新间隔 | 0.5 秒 / 1 秒 / 2 秒 / 5 秒 | 2 秒 |
| 显示单位 | 自动 / 固定 KB/s / 固定 MB/s | 自动 |
| 菜单栏颜色 | 单色 / 彩色箭头（↑ 橙、↓ 蓝，与折线图一致） | 单色 |
| 开机自启动 | 开 / 关 | 关 |

设置通过 `UserDefaults` 自动持久化，重启后保留（开机自启动除外，以系统状态为准）。

---

## ⚙️ 工作原理

每次刷新，`NetworkMonitor` 用 `getifaddrs` 列出活跃的物理网卡（`en*`），从接口 MIB（`sysctl` 的 `IFMIB_IFDATA`）读取它们的 64 位累计字节数，按接口与上次快照做差值、求和并除以时间间隔，得到当前速率（新出现的接口只记基线，计数器变小记 0）。本次累计流量单独维护，用于菜单显示。

菜单打开时，`ProcessTrafficSampler` 启动一个系统自带的 `nettop -P -L 0 -s 1 -x -J bytes_in,bytes_out -t external`（每秒输出一次，经伪终端读取，避免卡在管道缓冲里），由 `NettopParser` 算出每个进程相邻两次采样之差，得到各进程速度。nettop 的开销在持续采样上（2026-12 实测 `-s 1` 时约 142% CPU），所以它只在菜单打开时运行，菜单关闭立即结束；应用退出时（包括被强制结束或崩溃）也会结束 nettop。用了代理（如 Surge）时，大部分流量会记在代理进程名下。

---

## 📁 项目结构

```
NetworkSpeedBar/
├── AppDelegate.swift
├── NetworkSpeedBarApp.swift
├── Core/
│   ├── NetworkMonitor.swift            # getifaddrs 采样，速率差值计算
│   ├── ProcessTrafficSampler.swift    # 菜单打开时运行 nettop 采样各进程
│   ├── NettopParser.swift             # 解析 nettop CSV，计算各进程速度
│   ├── SpeedHistory.swift             # 过去 1 小时总速度的环形缓冲区
│   └── SpeedFormatter.swift           # 字节/速率格式化
├── Model/
│   ├── SpeedSnapshot.swift            # 采样快照结构体
│   └── AppSettings.swift              # 设置项 + UserDefaults 持久化
├── MenuBar/
│   ├── SpeedChartView.swift           # 菜单里的 1 小时折线图
│   └── StatusBarController.swift      # NSStatusItem、菜单、Combine 绑定
├── Settings/
│   └── PreferencesWindowController.swift  # AppKit 偏好设置窗口
└── Resources/
    └── Info.plist                     # LSUIElement = YES（隐藏 Dock 图标）
Tests/                                  # 单元测试（swift test）
Package.swift                           # 只供 swift test 使用
```

---

## 🗺 后续计划

- [x] 网速折线图（菜单里的过去 1 小时总速度）
- [x] 按进程显示网速（用系统自带的 nettop，不需要 Network Extension）
- [ ] 月度流量超限提醒
- [x] 开机自启动

---

## 📄 许可证

[MIT](./LICENSE) © 2026 eiis
