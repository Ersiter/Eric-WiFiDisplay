# Wi-Fi Display (Miracast) setup guide

Share a window, mirror a screen or extend your Mac desktop to a **Miracast** TV or projector. Look for **Wireless Display** or **Screen Share** on the receiver. AirPlay or Chromecast support alone is not enough.

## Install

1. [Download Eric Wi-Fi Display (DMG)](https://ersiter.github.io/Eric-WiFiDisplay/download/) and open the disk image.
2. Drag **Eric Wi-Fi Display.app** into **Applications** and open it there. Keep the helper inside the app. The app is ad hoc signed and has no Apple notarization. Only open a build you trust. For updates, click **ⓘ → Check for Updates…**.
3. For push-button pairing, [install an AirportItlwm build with Wi-Fi Display support](https://github.com/Ersiter/Eric-AirportItlwm#install) that matches your macOS point release and restart. Pairing is enabled by default on supported configurations.

On macOS 14 and 15, open the app directly. On macOS 26 or later, open the app once, then go to **Control Center → Edit Controls** and add **Wireless Display**. This shortcut opens the app. Choose your TV in the app, outside the AirPlay list.

## Choose a connection

Put the TV in Miracast receiver mode and check what it shows.

![Pick a connection mode based on the TV’s pairing screen](wifi-display/connection.svg)

| Receiver | Select | What to do |
|---|---|---|
| Waiting for a connection and supports WPS push-button pairing | **Push Button** | Click **Find Devices**. Approve the administrator prompt to start the helper. Select the TV and confirm on the TV when sharing begins. |
| Displays a Wi-Fi Direct group name and password | **Existing Group** | Allow location access to find nearby devices. Select the TV, click **Join Group** and enter its password. If already connected, enter the TV’s IPv4 address directly. |
| Supports Miracast over Infrastructure (MS-MICE) | **Same Network** | Connect both devices to the same trusted LAN and enter the receiver’s IPv4 address. This mode needs no special driver. Audio and video travel unencrypted. |

Push-button pairing requires a TV that can act as group owner and supports WPA2-PSK, CCMP and DHCP. Credentials last for the session. Joining a group by password uses the primary Wi-Fi adapter only when idle. The app does not automatically rejoin the previous network.

## Mirror or extend

The example shows **Existing Group** with **Extend Desktop** selected.

<img src="wifi-display/app.png" alt="Eric Wi-Fi Display with Existing Group, Extend Desktop and Share System Audio selected" width="526">

Turn on **Share System Audio** to include sound.

- Select **Mirror**, click **Choose Content…** and select a window or screen in the system picker.
- Select **Extend Desktop** and click **Connect Display**. The app creates a separate desktop and shares only that display.

Confirm the connection on the TV. When the picture appears, the app shows the receiver, resolution and frame rate. Click **Stop Sharing** to end the session and remove any display the app created.

## Push-button pairing requirements

The driver targets Intel Macs running macOS 14, macOS 15.2 and later 15.x releases, 26.x and development builds of 27.x. Sonoma excludes GL, BZ and SC adapters requiring WCL initialization.

| Driver | Requirements |
|---|---|
| IWX (BE) | MLD, P2P and available link, station and channel resources |
| IWX (AX) | 22000 or AX210 family, P2P, TVQM and dynamic quotas |
| IWM (AC) | P2P, DQA and free management and data queues |
| IWN (selected N adapters) | WCL builds from macOS 15.2, iPAN in EEPROM and PAN/P2P firmware support. The PAN queue must already be enabled with `-itlawdl` or `-itlawdliface`. The primary connection and TV must share channel 1, 6 or 11. |

## Troubleshooting

- **No pairing interface.** Check the loaded driver, the table above and whether `-noitlwfd` is set. That argument disables source advertising and push-button pairing. LAN mode remains available.
- **Empty list or busy adapter.** Check the TV’s receiver mode. An active hotspot or AirDrop transfer may block a new session. Wait for it to finish. On Sonoma, existing-group discovery may only have cached results.
- **No extended desktop.** Allow screen recording in **System Settings → Privacy & Security** and reopen the app. Extended mode depends on the system’s private virtual display interface. If unavailable, select **Mirror**.
- **Connection drops.** A primary Wi-Fi transition, sleep or lease expiry can end a direct connection. The helper uses a temporary interface and a route to the receiver only. Click **Stop Searching** to stop discovery or **Stop Sharing** to end the session.

The receiver negotiates H.264 up to 1080p60 with stereo AAC or LPCM at 48 kHz. Direct connections use TCP 7236. LAN mode also uses TCP 7250. Media uses negotiated UDP ports. PIN, HDCP and DTLS are unsupported.

When reporting a problem, include your macOS version, adapter, receiver model, connection mode, time, app message and driver diagnostics. Omit passwords. See the [source and build instructions](../README.md#build).

## Credits

The audio and video encoders and MPEG transport stream muxer adapt `MediaCaptureEncoder.swift` and `MPEGTSMuxer.swift` by aleramosdev in [ForbiddenItlwm #177](https://github.com/retropineaple/ForbiddenItlwm/pull/177) at [3935173](https://github.com/retropineaple/ForbiddenItlwm/commit/3935173). Changes cover capture, encoding and multiplexing. See the [GPL v2 license](../LICENSE). Network setup draws on `UtunBridge.swift` and uses a DHCP lease and a host route for the receiver.

- Apple [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit), [CoreWLAN](https://developer.apple.com/documentation/corewlan) and [WidgetKit controls](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system)
- [Chromium virtual displays](https://chromium.googlesource.com/chromium/src/+/HEAD/ui/display/mac/test/virtual_display_util_mac.mm) and [Microsoft MS-MICE](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-mice/940d808c-97f8-418e-a8a9-c471dc0d21bb)
- [hostap P2P](https://w1.fi/wpa_supplicant/devel/p2p.html), [AOSP display modes](https://android.googlesource.com/platform/frameworks/av/+/android-8.1.0_r1/media/libstagefright/wifi-display/VideoFormats.cpp) and [RFC 2250](https://www.rfc-editor.org/rfc/rfc2250.html)
