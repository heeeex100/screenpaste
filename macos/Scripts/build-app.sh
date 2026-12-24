#!/bin/zsh
set -euo pipefail

SCRIPT_DIR=${0:A:h}
PROJECT_DIR=${SCRIPT_DIR:h}
APP_NAME="Capin"
EXECUTABLE_NAME="MacScreenTranslator"
OUTPUT_DIR="${1:-${PROJECT_DIR}/dist}"
APP_BUNDLE="${OUTPUT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

# Keep a stable signing identity so rebuilt apps can retain privacy permissions.
# Override this value when building with a different development/distribution identity.
CODESIGN_IDENTITY=${CODESIGN_IDENTITY:-"Apple Development: 1061004002@qq.com (UVH685N9HW)"}
if [[ "${CODESIGN_IDENTITY}" == "-" ]]; then
    echo "Ad-hoc signing cannot preserve a stable app identity. Set CODESIGN_IDENTITY to a certificate." >&2
    exit 1
fi
IDENTITIES=$(security find-identity -v -p codesigning)
if ! print -r -- "${IDENTITIES}" | grep -Fq -- "${CODESIGN_IDENTITY}"; then
    echo "Signing identity unavailable: ${CODESIGN_IDENTITY}" >&2
    echo "Install the certificate and private key, or set CODESIGN_IDENTITY to an available identity." >&2
    exit 1
fi

swift build -c release --package-path "${PROJECT_DIR}" --scratch-path "${PROJECT_DIR}/.build/app"
BIN_DIR=$(swift build -c release --package-path "${PROJECT_DIR}" --scratch-path "${PROJECT_DIR}/.build/app" --show-bin-path)

# Rename the previous bundle without leaving a second searchable copy.
LEGACY_APP_BUNDLE="${OUTPUT_DIR}/${EXECUTABLE_NAME}.app"
if [[ ! -e "${APP_BUNDLE}" && -d "${LEGACY_APP_BUNDLE}" ]]; then
    LEGACY_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "${LEGACY_APP_BUNDLE}/Contents/Info.plist" 2>/dev/null || true)
    if [[ "${LEGACY_BUNDLE_ID}" == "com.yangchenjie.mac-screen-translator" ]]; then
        mv "${LEGACY_APP_BUNDLE}" "${APP_BUNDLE}"
    fi
fi

mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${BIN_DIR}/${EXECUTABLE_NAME}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
cp "${PROJECT_DIR}/Packaging/Info.plist" "${CONTENTS_DIR}/Info.plist"
if xcrun --find ictool >/dev/null 2>&1; then
    "${SCRIPT_DIR}/build-icon.sh" "${RESOURCES_DIR}"
    /usr/libexec/PlistBuddy -c 'Add :CFBundleIconName string AppIcon' "${CONTENTS_DIR}/Info.plist"
else
    cp "${PROJECT_DIR}/Packaging/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
cp "${PROJECT_DIR}/Packaging/AppIcon.png" "${RESOURCES_DIR}/AppIcon.png"
ditto "${PROJECT_DIR}/Packaging/Packages" "${RESOURCES_DIR}/Packages"
chmod 755 "${MACOS_DIR}/${EXECUTABLE_NAME}"

# Finder can mark a moved bundle as initialized. Preserve unrelated metadata.
if xattr -p com.apple.FinderInfo "${APP_BUNDLE}" >/dev/null 2>&1; then
    xattr -d com.apple.FinderInfo "${APP_BUNDLE}"
fi
codesign --force --sign "${CODESIGN_IDENTITY}" "${APP_BUNDLE}"
codesign --verify --strict --verbose=2 "${APP_BUNDLE}"

echo "Built ${APP_BUNDLE}"
