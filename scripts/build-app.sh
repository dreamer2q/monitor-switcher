#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
OUT_DIR="${1:-${ROOT_DIR}/build}"
CONFIG="${2:-release}"
APP_BUNDLE="${OUT_DIR}/MonitorSwitcher.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "Building MonitorSwitcher (${CONFIG}) via SwiftPM..."
swift build --package-path "$ROOT_DIR" -c "$CONFIG"
BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c "$CONFIG" --show-bin-path)"
BUILT_BIN="${BIN_DIR}/MonitorSwitcher"

if [[ ! -x "$BUILT_BIN" ]]; then
  echo "error: expected built binary at $BUILT_BIN" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
cp "$BUILT_BIN" "${MACOS_DIR}/MonitorSwitcher"
chmod +x "${MACOS_DIR}/MonitorSwitcher"

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
fi

echo "Built ${APP_BUNDLE}"
