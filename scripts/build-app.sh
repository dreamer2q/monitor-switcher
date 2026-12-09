#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
OUT_DIR="${1:-${ROOT_DIR}/build}"
APP_BUNDLE="${OUT_DIR}/MonitorSwitcher.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "${ROOT_DIR}/app/Info.plist" "${CONTENTS_DIR}/Info.plist"

echo "Compiling MonitorSwitcher.swift..."
swiftc \
  -O \
  -framework AppKit \
  "${ROOT_DIR}/app/MonitorSwitcher.swift" \
  -o "${MACOS_DIR}/MonitorSwitcher"

chmod +x "${MACOS_DIR}/MonitorSwitcher"

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
fi

echo "Built ${APP_BUNDLE}"
