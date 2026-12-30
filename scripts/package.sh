#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
out=${1:-build}
mkdir -p "$out"
out=$(cd "$out" && pwd)
stage=$(mktemp -d "${TMPDIR:-/tmp}/Eric-WiFiDisplay.XXXXXXXX")
attached=false
cleanup() {
    if $attached; then
        hdiutil detach "$stage/volume" || return
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

mkdir "$stage/Source" "$stage/build"
git archive HEAD | tar -x -C "$stage/Source"
archive=wpa_supplicant-2.12.tar.gz
if [[ -f "$out/$archive" ]]; then
    cp "$out/$archive" "$stage/build/"
fi
sparkle=Sparkle-2.11.1.tar.xz
if [[ -f "$out/$sparkle" ]]; then
    cp "$out/$sparkle" "$stage/build/"
fi
make -C "$stage/Source" app OUT="$stage/build"
bundle="$stage/build/Release/Eric Wi-Fi Display.app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$bundle/Contents/Info.plist")
name="Eric-WiFiDisplay-$version"
folder="$stage/$name"
mkdir "$folder"
mkdir "$folder/.background"
xcrun swift "$stage/Source/scripts/DiskBackground.swift" "$folder/.background/install.tiff"
xcrun swift "$stage/Source/scripts/VolumeIcon.swift" "$stage/Volume.iconset"
iconutil -c icns "$stage/Volume.iconset" -o "$stage/Volume.icns"
ditto --norsrc --noextattr --noacl "$bundle" "$folder/Eric Wi-Fi Display.app"
codesign --verify --deep --strict "$folder/Eric Wi-Fi Display.app"
ln -s /Applications "$folder/Applications"
hdiutil create -quiet -fs HFS+ -format UDRW -volname "Eric Wi-Fi Display $version" -srcfolder "$folder" "$stage/install.dmg"
attached=true
hdiutil attach -quiet -nobrowse -mountpoint "$stage/volume" "$stage/install.dmg"
cp "$stage/Volume.icns" "$stage/volume/.VolumeIcon.icns"
osascript - "$stage/volume" <<'APPLESCRIPT'
on run argv
    set targetFolder to (POSIX file (item 1 of argv)) as alias
    tell application "Finder"
        open targetFolder
        delay 0.5
        set w to container window of targetFolder
        set current view of w to icon view
        set toolbar visible of w to false
        set statusbar visible of w to false
        set bounds of w to {180, 140, 760, 478}
        set opts to icon view options of w
        set arrangement of opts to not arranged
        set icon size of opts to 112
        set text size of opts to 13
        set background picture of opts to file ".background:install.tiff" of targetFolder
        -- Keep support files outside the artwork when Finder shows hidden files.
        if exists item ".background" of targetFolder then set position of item ".background" of targetFolder to {750, 90}
        if exists item ".fseventsd" of targetFolder then set position of item ".fseventsd" of targetFolder to {960, 90}
        if exists item ".VolumeIcon.icns" of targetFolder then set position of item ".VolumeIcon.icns" of targetFolder to {1170, 90}
        set position of item "Eric Wi-Fi Display.app" of targetFolder to {143, 110}
        set position of item "Applications" of targetFolder to {437, 110}
        update targetFolder without registering applications
        close w
        delay 2
    end tell
end run
APPLESCRIPT
test -s "$stage/volume/.DS_Store"
# Finder can remove the icon while saving the writable volume's layout.
cp "$stage/Volume.icns" "$stage/volume/.VolumeIcon.icns"
xcrun SetFile -a C "$stage/volume"
[[ $(xcrun GetFileInfo -a "$stage/volume") == *C* ]]
hdiutil detach -quiet "$stage/volume"
attached=false
hdiutil convert -quiet "$stage/install.dmg" -format UDZO -o "$stage/$name.dmg"
tools="$stage/build/Sparkle/bin"
account=com.ersiter.WiFiDisplay
key=$(plutil -extract SUPublicEDKey raw -o - "$bundle/Contents/Info.plist")
if [[ "$("$tools/generate_keys" --account "$account" -p)" != "$key" ]]; then
    echo "Release signing key unavailable. Use make app for a development build." >&2
    exit 1
fi
build=$(plutil -extract CFBundleVersion raw -o - "$bundle/Contents/Info.plist")
signature=$("$tools/sign_update" --account "$account" "$stage/$name.dmg")
cat > "$stage/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
    <title>Eric Wi-Fi Display</title>
    <sparkle:bundleIdentifier>$account</sparkle:bundleIdentifier>
    <item>
        <title>$version</title>
        <sparkle:version>$build</sparkle:version>
        <sparkle:shortVersionString>$version</sparkle:shortVersionString>
        <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
        <enclosure url="https://github.com/Ersiter/Eric-WiFiDisplay/releases/download/$version/$name.dmg" type="application/octet-stream" $signature />
    </item>
</channel>
</rss>
EOF
"$tools/sign_update" --account "$account" "$stage/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$stage/appcast.xml"
mv "$stage/$name.dmg" "$stage/appcast.xml" "$out/"
printf '%s\n' "$out/$name.dmg" "$out/appcast.xml"
