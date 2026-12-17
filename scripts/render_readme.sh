#!/bin/bash
# Render the real SwiftUI player with sample data; no TV or pairing required.
set -euo pipefail
cd "$(dirname "$0")/.."

DESTINATION="docs/images/menuremote.png"
case "${1:-}" in
    "") OUTPUT="$DESTINATION" ;;
    --check) OUTPUT="build/readme-preview/menuremote.png" ;;
    *) echo "Usage: bash scripts/render_readme.sh [--check]" >&2; exit 2 ;;
esac

VIEW_SOURCES=(
    Sources/MenuRemote/ContentView.swift
    Sources/MenuRemote/DPadView.swift
    Sources/MenuRemote/PlayerView.swift
    Sources/MenuRemote/StatusItemIcon.swift
)
FINGERPRINT="$(shasum -a 256 "${VIEW_SOURCES[@]}" Sources/MenuRemote/RemoteModel.swift \
    Support/AppIcon.icns scripts/render_readme.sh scripts/render_readme.swift | shasum -a 256)"
FINGERPRINT="${FINGERPRINT%% *}"

PREVIEW_DIR="$(mktemp -d)"
trap 'rm -rf "$PREVIEW_DIR"' EXIT
swift package --disable-keychain --disable-netrc resolve
SPARKLE_FRAMEWORKS="$(pwd)/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"
swiftc -parse-as-library \
    -F "$SPARKLE_FRAMEWORKS" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$SPARKLE_FRAMEWORKS" \
    Sources/MenuRemote/AppUpdater.swift \
    Sources/MenuRemote/SettingsWindow.swift \
    Sources/MenuRemote/Bridge.swift \
    Sources/MenuRemote/RemoteModel.swift \
    Sources/MenuRemote/PairingViews.swift \
    "${VIEW_SOURCES[@]}" \
    scripts/render_readme.swift \
    -o "$PREVIEW_DIR/render-readme"

if [[ "${1:-}" == --check ]]; then
    "$PREVIEW_DIR/render-readme" "$OUTPUT" "$FINGERPRINT" "$DESTINATION"
else
    "$PREVIEW_DIR/render-readme" "$OUTPUT" "$FINGERPRINT"
fi
