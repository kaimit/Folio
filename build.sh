#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT="${1:-$PWD/dist}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
BUILD="${BUILD_DIR:-$PWD/.build}"
mkdir -p "$BUILD"
BUILD="$(cd "$BUILD" && pwd)"
export CLANG_MODULE_CACHE_PATH="$BUILD/cache"
mkdir -p "$BUILD/Folio.iconset" "$CLANG_MODULE_CACHE_PATH"
APP="$OUT/Folio.app/Contents"
mkdir -p "$APP/MacOS" "$APP/Resources"
cp Info.plist "$APP/Info.plist"
if [[ ! -e "$APP/Resources/Folio.icns" || Tools/Assets.swift -nt "$APP/Resources/Coast.pdf" ]]; then
    swiftc Tools/Assets.swift -o "$BUILD/assets"
    "$BUILD/assets" "$APP/Resources" "$BUILD/Folio.iconset"
fi
flags=(-O -whole-module-optimization)
sources=(Sources/*.swift)
if [[ "${DEBUG:-0}" = 1 || "${BENCH:-0}" = 1 ]]; then
    sources+=(Tests/Timing.swift Tests/Regression.swift Tests/EditingChecks.swift Tests/EditingFixtures.swift)
    flags+=(-D DEBUG)
    if [[ "${DEBUG:-0}" = 1 ]]; then flags=(-Onone -D DEBUG); fi
fi
swiftc -target "$(uname -m)-apple-macos14.0" "${flags[@]}" "${sources[@]}" -o "$BUILD/Folio"
cp "$BUILD/Folio" "$APP/MacOS/Folio"
codesign --force --sign - "$OUT/Folio.app"
codesign --verify --deep --strict "$OUT/Folio.app"
echo "$OUT/Folio.app"
