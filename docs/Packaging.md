# Packaging Eric Wi-Fi Display

Run `make package` from a Git checkout with Xcode 26 and Finder available. The target builds the committed tree in a temporary directory. Set `OUT` to choose the output directory. The default is `build`. To build offline, put `wpa_supplicant-2.12.tar.gz` and `Sparkle-2.11.1.tar.xz` in that directory first.

The Finder window shows the app and an Applications shortcut. The build generates a two-resolution background with the drag guide. The app and Control Center extension share their version and build number. Increase the build number for every app update.

Release packaging uses the Sparkle signing key in the login keychain under account `com.ersiter.WiFiDisplay`. Back it up securely before changing machines. Keep the private key out of Git and release assets. Use `make app` for local builds without the key.

The radio helper builds against [ItlWFD.h](../include/HAL/ItlWFD.h). Keep this interface in sync with the Wi-Fi Display build of [Eric-AirportItlwm](https://github.com/Ersiter/Eric-AirportItlwm) when changing the wire format.

## Release downloads

Publish both `Eric-WiFiDisplay-0.1.0.dmg` and `appcast.xml` unchanged on the same GitHub release tagged `0.1.0`. Use the exact marketing version without a prefix. The [download page](download/index.html) resolves the latest release. The app requests its signed feed through `releases/latest/download/appcast.xml` and verifies the disk image before extraction.
