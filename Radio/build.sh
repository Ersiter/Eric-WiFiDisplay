#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="$1"
cache="$2"
mkdir -p "$cache" "$(dirname "$dest")"
tarball="$cache/wpa_supplicant-2.12.tar.gz"
tmp=$(mktemp -d /tmp/eric-wfd.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
if [[ ! -f "$tarball" ]]; then
    curl -fsSL --retry 3 https://w1.fi/releases/wpa_supplicant-2.12.tar.gz -o "$tmp/download"
    cp "$tmp/download" "$tarball"
fi
cp "$tarball" "$tmp/src.tar.gz"
(cd "$tmp" && echo "08e23937e16d0155e55cab2b51f51fbe10d80a1aa91c4e15442645059b737ef6  src.tar.gz" | shasum -a 256 -c -)
tar xzf "$tmp/src.tar.gz" -C "$tmp"
src="$tmp/wpa_supplicant-2.12"
for f in drivers.mak drivers.c driver.h; do
    sed -i '' -e 's/DRIVER_NONE/DRIVER_ERIC/g' -e 's/driver_none/driver_eric/g' "$src/src/drivers/$f"
done
cp driver_eric.c "$src/src/drivers/"
cp ../include/HAL/ItlWFD.h bridge.h "$src/src/"
cp agent.c network.h "$src/wpa_supplicant/"
cp supplicant.config "$src/wpa_supplicant/.config"
(cd "$src/wpa_supplicant" && env -u OUT -u MAKEFLAGS -u MFLAGS -u MAKEOVERRIDES make -j6 wpa_supplicant)
cp "$src/wpa_supplicant/wpa_supplicant" "$dest"
cat "$src/COPYING" "$src/wpa_supplicant/README" > "$cache/wpa-COPYING"
