#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
TMPDIR_BUILD="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_BUILD"' EXIT

PASS=0
FAIL=0

check() {
  local desc="$1"
  shift
  if "$@"; then
    PASS=$((PASS + 1))
  else
    print -r -- "FAIL: $desc" >&2
    FAIL=$((FAIL + 1))
  fi
}

# 1. Build app into temp dir
check "build-app.sh succeeds" "${ROOT_DIR}/scripts/build-app.sh" "$TMPDIR_BUILD"

APP="${TMPDIR_BUILD}/MonitorSwitcher.app"
BIN="${APP}/Contents/MacOS/MonitorSwitcher"
PLIST="${APP}/Contents/Info.plist"

# 2. Validate bundle layout and binary
check "app binary exists and is executable" test -x "$BIN"
check "app binary is Mach-O executable" sh -c "file '$BIN' | grep -q 'Mach-O'"
check "Info.plist passes plutil -lint" plutil -lint "$PLIST"
check "LSUIElement is true" sh -c "/usr/libexec/PlistBuddy -c 'Print :LSUIElement' '$PLIST' | grep -qx 'true'"
check "CFBundleIdentifier is com.monitorswitcher.app" sh -c "/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' '$PLIST' | grep -qx 'com.monitorswitcher.app'"

if command -v codesign >/dev/null 2>&1; then
  check "ad-hoc codesign verifies cleanly" codesign --verify --deep --strict "$APP"
fi

# 3. Verify no hardcoded personal home paths leaked into repo files
check "no hardcoded /Users/ paths in repo" sh -c "! grep -rn '/Users/' '${ROOT_DIR}/bin' '${ROOT_DIR}/app' '${ROOT_DIR}/scripts' '${ROOT_DIR}/config.example' '${ROOT_DIR}/Makefile' '${ROOT_DIR}/README.md' '${ROOT_DIR}/README.zh-CN.md' 2>/dev/null"

print -r -- "test_app_build.sh: ${PASS} passed, ${FAIL} failed"
(( FAIL == 0 ))
