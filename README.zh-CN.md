<p align="center"><img src="Assets/logo.png" width="160" alt="Eric Wi-Fi Display"></p>

<h1 align="center">Eric Wi-Fi Display</h1>
<p align="center"><b>通过 Miracast 共享窗口、镜像屏幕或扩展桌面</b><br>
macOS 14+ · x86_64 · Eric-AirportItlwm 配套应用</p>

<p align="center">
<a href="https://github.com/Ersiter/Eric-WiFiDisplay/releases/latest"><img src="https://img.shields.io/github/v/release/Ersiter/Eric-WiFiDisplay?label=release" alt="Latest release"></a>
<img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14+">
<img src="https://img.shields.io/badge/arch-x86__64-lightgrey" alt="x86_64">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--2.0-green" alt="GPL-2.0 License"></a>
</p>

<p align="center"><a href="https://ersiter.github.io/Eric-WiFiDisplay/download/">下载最新版</a> · <a href="docs/Wi-Fi-Display.md">投屏指南（英文）</a> · <a href="README.md">English</a></p>

---

将 Intel Mac 连接到支持 Miracast 的电视或投影仪。接收端需要支持 Miracast，仅支持 AirPlay 或 Chromecast 的设备无法使用。

## 功能状态

| 功能 | 系统 | 状态 |
|---|---|---|
| 窗口共享、屏幕镜像与扩展桌面 | macOS 14+ | 🚧 开发中 |
| 系统音频共享 | macOS 14+ | 🚧 开发中 |
| 控制中心启动入口 | macOS 26+ | 🚧 开发中 |
| 按连接方式记忆最近使用的接收端 | macOS 14+ | ✅ 已实现 |

## 安装

1. [下载最新版 DMG](https://ersiter.github.io/Eric-WiFiDisplay/download/)，或从 [Releases](https://github.com/Ersiter/Eric-WiFiDisplay/releases) 选择版本。
2. 打开磁盘映像，将 **Eric Wi-Fi Display.app** 拖入“应用程序”，从那里打开。以后可点右上角的 **ⓘ → 检查更新…**。
3. 在电视或投影仪上打开 Miracast，按接收端的提示[选择连接方式](docs/Wi-Fi-Display.md#choose-a-connection)。

应用支持运行 macOS 14 及以上版本的 Intel Mac。在 macOS 26 及以上版本中，可从“控制中心 → 编辑控制”添加“无线显示”，以后从菜单栏打开应用。

| 接收端提供的功能 | 连接方式 | 使用条件 |
|---|---|---|
| WPS 按键配对 | 按键配对 | 兼容的 Intel 网卡，以及支持无线显示、匹配当前系统的 [Eric-AirportItlwm](https://github.com/Ersiter/Eric-AirportItlwm) 驱动 |
| Wi-Fi Direct 网络和密码 | 已有直连组 | 已加入该组，或使用空闲网卡加入 |
| Miracast over Infrastructure | 同一局域网 | 两端接入同一可信局域网。音视频传输未加密。 |

界面跟随系统语言，支持简体中文、繁体中文、英语、德语、法语和俄语。

## 构建

使用 Xcode 26 和 macOS 26 SDK，在仓库根目录中运行以下命令。

```sh
make app
open "build/Release/Eric Wi-Fi Display.app"
make test
```

首次构建会下载并校验 [wpa_supplicant 2.12](https://w1.fi/releases/) 和 [Sparkle 2.11.1](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.1)。回环测试使用合成音视频，覆盖 Wi-Fi Direct 和 MS-MICE。

运行 `make package` 可从当前提交生成 DMG 和签名更新清单。离线构建和发布方法见[打包说明](docs/Packaging.md)。

## 反馈问题

[反馈问题](https://github.com/Ersiter/Eric-WiFiDisplay/issues)时请提供 macOS 版本、网卡和接收端型号、连接方式及应用提示。请勿附上密码。

## 致谢

音视频处理参考并移植了 aleramosdev 在 [ForbiddenItlwm #177](https://github.com/retropineaple/ForbiddenItlwm/pull/177) 中的工作。详见[项目来源](docs/Wi-Fi-Display.md#credits)。

## 许可

本项目采用 [GPL-2.0](LICENSE)。wpa_supplicant 的许可随应用分发。
