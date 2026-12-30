<p align="center"><img src="Assets/logo.png" width="160" alt="Eric Wi-Fi Display"></p>

<h1 align="center">Eric Wi-Fi Display</h1>
<p align="center"><b>Share a window, mirror your screen or extend your desktop over Miracast</b><br>
macOS 14+ · x86_64 · a companion to Eric-AirportItlwm</p>

<p align="center">
<a href="https://github.com/Ersiter/Eric-WiFiDisplay/releases/latest"><img src="https://img.shields.io/github/v/release/Ersiter/Eric-WiFiDisplay?label=release" alt="Latest release"></a>
<img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14+">
<img src="https://img.shields.io/badge/arch-x86__64-lightgrey" alt="x86_64">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--2.0-green" alt="GPL-2.0 License"></a>
</p>

<p align="center"><a href="https://ersiter.github.io/Eric-WiFiDisplay/download/">Download DMG</a> · <a href="docs/Wi-Fi-Display.md">Setup guide</a> · <a href="README.zh-CN.md">简体中文</a></p>

---

Connect an Intel Mac to a Miracast TV or projector. Check the receiver for **Miracast** or **Wireless Display**. AirPlay or Chromecast support alone is insufficient.

## Status

| Feature | System | Status |
|---|---|---|
| Window sharing, screen mirroring and desktop extension | macOS 14+ | 🚧 In development |
| System audio sharing | macOS 14+ | 🚧 In development |
| Control Center shortcut | macOS 26+ | 🚧 In development |
| Recent receivers by connection mode | macOS 14+ | ✅ Available |

## Install

1. [Download the latest DMG](https://ersiter.github.io/Eric-WiFiDisplay/download/) or choose a version from [Releases](https://github.com/Ersiter/Eric-WiFiDisplay/releases).
2. Open the disk image, drag **Eric Wi-Fi Display.app** into **Applications** and launch it there. Use **ⓘ → Check for Updates…** for future releases.
3. Enable Miracast on the receiver and [choose a connection mode](docs/Wi-Fi-Display.md#choose-a-connection).

The app runs on Intel Macs with macOS 14 or later. On macOS 26 or later, add **Wireless Display** in **Control Center → Edit Controls** to open the app from the menu bar.

| What the receiver offers | Connection | Requirements |
|---|---|---|
| WPS push-button pairing | Push Button | A compatible Intel adapter and a matching [Eric-AirportItlwm](https://github.com/Ersiter/Eric-AirportItlwm) driver with Wi-Fi Display support |
| A Wi-Fi Direct network and password | Existing Group | An existing connection or an idle Wi-Fi adapter to join the group |
| Miracast over Infrastructure | Same Network | A trusted LAN shared with the receiver. Audio and video are unencrypted. |

The app follows your preferred language. English, Simplified Chinese, Traditional Chinese, German, French and Russian are available.

## Build

Use Xcode 26 and the macOS 26 SDK. Run these commands from the repository root.

```sh
make app
open "build/Release/Eric Wi-Fi Display.app"
make test
```

The first build downloads and verifies [wpa_supplicant 2.12](https://w1.fi/releases/) and [Sparkle 2.11.1](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.1). The tests use synthetic video and audio for Wi-Fi Direct and MS-MICE loopback.

`make package` builds the DMG and signed update feed from the current Git commit. See [packaging](docs/Packaging.md) for offline builds and release instructions.

## Report a problem

When [reporting a problem](https://github.com/Ersiter/Eric-WiFiDisplay/issues), include the macOS version, adapter, receiver model, connection mode and the message shown by the app. Omit passwords.

## Credits

The media pipeline adapts work by aleramosdev in [ForbiddenItlwm #177](https://github.com/retropineaple/ForbiddenItlwm/pull/177). See [project credits](docs/Wi-Fi-Display.md#credits).

## License

Eric Wi-Fi Display is licensed under [GPL-2.0](LICENSE). The app includes the wpa_supplicant license.
