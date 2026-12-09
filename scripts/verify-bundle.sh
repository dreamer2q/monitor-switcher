#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
TMPDIR_VERIFY="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_VERIFY"' EXIT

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

# 1. Build app bundle into temp dir
check "build-app.sh succeeds" "${ROOT_DIR}/scripts/build-app.sh" "$TMPDIR_VERIFY" release

APP="${TMPDIR_VERIFY}/MonitorSwitcher.app"
BIN="${APP}/Contents/MacOS/MonitorSwitcher"
PLIST="${APP}/Contents/Info.plist"

# 2. Bundle structure & signature checks
check "app binary exists and is executable" test -x "$BIN"
check "app binary is Mach-O executable" sh -c "file '$BIN' | grep -q 'Mach-O'"
check "Info.plist passes plutil -lint" plutil -lint "$PLIST"
check "LSUIElement is true" sh -c "/usr/libexec/PlistBuddy -c 'Print :LSUIElement' '$PLIST' | grep -qx 'true'"
check "CFBundleIdentifier is com.monitorswitcher.app" sh -c "/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' '$PLIST' | grep -qx 'com.monitorswitcher.app'"

if command -v codesign >/dev/null 2>&1; then
  check "ad-hoc codesign verifies cleanly" codesign --verify --deep --strict "$APP"
fi

# 3. End-to-end smoke test of the real compiled binary in CLI mode (using mocks)
MOCK_BIN="${TMPDIR_VERIFY}/mock-bin"
mkdir -p "$MOCK_BIN"
cat > "${MOCK_BIN}/m1ddc" <<'EOF'
#!/bin/zsh
if [[ "$1" == "display" && "$2" == "list" ]]; then
  echo "[1] Smoke Primary (11111111-1111-1111-1111-111111111111)"
  exit 0
fi
if [[ "$1" == "display" && "$3" == "get" && "$4" == "input" ]]; then
  echo "18"
  exit 0
fi
exit 0
EOF
chmod +x "${MOCK_BIN}/m1ddc"

SMOKE_CFG="${TMPDIR_VERIFY}/smoke.config"
cat > "$SMOKE_CFG" <<EOF
PRIMARY_DISPLAY_NAME="Smoke Primary"
EXTERNAL_INPUT="17"
MAC_INPUT="18"
M1DDC_BIN="${MOCK_BIN}/m1ddc"
EOF

check "compiled binary --version succeeds" sh -c "'$BIN' --version | grep -q 'monitor-switcher '"
check "compiled binary --help succeeds" sh -c "'$BIN' --help | grep -q 'Launch the macOS menu bar app'"
check "compiled binary status --json works end-to-end" sh -c "'$BIN' -c '$SMOKE_CFG' status --json | grep -q '\"mode\":\"mac\"'"
check "compiled binary --dry-run external works end-to-end" sh -c "'$BIN' -c '$SMOKE_CFG' --dry-run external | grep -q 'set input 17'"

# 4. Hygiene check: no hardcoded /Users/ paths or leftover bin/ scripts
check "no bin/ shell script directory exists" test ! -e "${ROOT_DIR}/bin"
check "no hardcoded /Users/ paths in repo" sh -c "! grep -rn --exclude='verify-bundle.sh' '/Users/' '${ROOT_DIR}/Sources' '${ROOT_DIR}/Resources' '${ROOT_DIR}/scripts' '${ROOT_DIR}/config.example' '${ROOT_DIR}/Makefile' '${ROOT_DIR}/Package.swift' '${ROOT_DIR}/README.md' '${ROOT_DIR}/README.zh-CN.md' 2>/dev/null"

print -r -- "verify-bundle.sh: ${PASS} passed, ${FAIL} failed"
(( FAIL == 0 ))
