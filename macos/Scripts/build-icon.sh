#!/bin/zsh
set -euo pipefail

PROJECT_DIR=${0:A:h:h}
OUTPUT_DIR="${1:-${PROJECT_DIR}/Packaging}"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/capin-icon.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/AppIcon.icon/Assets" "$WORK/output" "$OUTPUT_DIR"
cp "$PROJECT_DIR/Packaging/icon.json" "$WORK/AppIcon.icon/icon.json"
cp "$PROJECT_DIR/Packaging/AppIcon.png" "$WORK/AppIcon.icon/Assets/Capin.png"

# Icon Composer uses a 1024-point canvas. Let macOS mask the full-bleed layer once.
xcrun actool "$WORK/AppIcon.icon" --compile "$WORK/output" --platform macosx \
    --target-device mac --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "$WORK/info.plist" --output-format human-readable-text
cp "$WORK/output/AppIcon.icns" "$OUTPUT_DIR/AppIcon.icns"
if (( $# )); then
    cp "$WORK/output/Assets.car" "$OUTPUT_DIR/Assets.car"
fi
