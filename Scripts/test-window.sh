#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d /private/tmp/msi-window.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir -p .build/modules
flags=(-parse-as-library -module-cache-path "$PWD/.build/modules" -target "$(uname -m)-apple-macosx13.0")
xcrun swiftc "${flags[@]}" -emit-library -emit-module -module-name StorageCore -emit-module-path "$work/StorageCore.swiftmodule" Sources/StorageCore/*.swift -o "$work/libStorageCore.dylib"
xcrun swiftc "${flags[@]}" -D STORAGE_WINDOW_TEST -I "$work" -L "$work" -lStorageCore Sources/StorageApp/*.swift Scripts/WindowSmoke.swift -o "$work/window"
mkdir -p .build/screenshots
"$work/window" "$work" "$PWD/.build/screenshots"
