#!/bin/bash
set -euo pipefail
cd "$1"
archive=Sparkle-2.11.1.tar.xz
if [[ ! -f "$archive" ]]; then
    curl -fL --retry 3 --continue-at - "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/$archive" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  $archive" | shasum -a 256 -c -
mkdir -p Sparkle
tar xf "$archive" -C Sparkle Sparkle.framework bin LICENSE
