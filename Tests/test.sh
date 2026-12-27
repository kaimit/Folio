#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
BUILD="${BUILD_DIR:-$PWD/.build}"
mkdir -p "$BUILD"
BUILD="$(cd "$BUILD" && pwd)"
export CLANG_MODULE_CACHE_PATH="$BUILD/cache"
mkdir -p "$BUILD/test" "$BUILD/Folio.iconset"
swiftc Tools/Assets.swift -o "$BUILD/assets"
"$BUILD/assets" "$BUILD/test" "$BUILD/Folio.iconset"
swiftc Sources/Document.swift Sources/PageGeometry.swift Tests/Engine.swift -o "$BUILD/engine"
"$BUILD/engine" "$BUILD/test/Coast.pdf" "$BUILD/test"
swiftc -O Sources/Document.swift Sources/PageGeometry.swift Sources/StreamPacking.swift Sources/Compression.swift Tests/EditingFixtures.swift Tests/Transform.swift -o "$BUILD/transform"
"$BUILD/transform" "$BUILD/test/Coast.pdf" "$BUILD/test"
swiftc Sources/Document.swift Sources/PageGeometry.swift Sources/Assistant.swift Tests/Model.swift -o "$BUILD/model"
"$BUILD/model"
if [[ "${LOOPBACK:-0}" = 1 ]]; then python3 Tests/loopback.py "$BUILD/model"; fi
