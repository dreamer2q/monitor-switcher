#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
CLI="${ROOT_DIR}/bin/monitor-switcher"

PASS=0
FAIL=0

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

MOCK_BIN="${TMPDIR_TEST}/bin"
CALL_LOG="${TMPDIR_TEST}/calls.log"
STATE_INPUT="${TMPDIR_TEST}/state_input"
DP_FAIL_COUNT="${TMPDIR_TEST}/dp_fail_count"
mkdir -p "$MOCK_BIN"

# -----------------------------------------------------------------------------
# Assertion helpers
# -----------------------------------------------------------------------------
assert_eq() {
  local expected="$1" actual="$2" msg="$3"
  if [[ "$expected" == "$actual" ]]; then
    PASS=$((PASS + 1))
  else
    print -r -- "FAIL: $msg" >&2
    print -r -- "  expected: [$expected]" >&2
    print -r -- "  actual:   [$actual]" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    PASS=$((PASS + 1))
  else
    print -r -- "FAIL: $msg" >&2
    print -r -- "  expected substring: [$needle]" >&2
    print -r -- "  actual output:      [$haystack]" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_not_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    PASS=$((PASS + 1))
  else
    print -r -- "FAIL: $msg" >&2
    print -r -- "  unexpected substring: [$needle]" >&2
    print -r -- "  actual output:        [$haystack]" >&2
    FAIL=$((FAIL + 1))
  fi
}

reset_mocks() {
  : > "$CALL_LOG"
  echo "18" > "$STATE_INPUT"
  echo "0" > "$DP_FAIL_COUNT"
}

# -----------------------------------------------------------------------------
# Create mock binaries
# -----------------------------------------------------------------------------
cat > "${MOCK_BIN}/m1ddc" <<EOF
#!/bin/zsh
echo "m1ddc \$*" >> "${CALL_LOG}"
if [[ "\$1" == "display" && "\$2" == "list" ]]; then
  echo "[1] Demo Primary 4K (11111111-1111-1111-1111-111111111111)"
  echo "[2] Demo Secondary (22222222-2222-2222-2222-222222222222)"
  exit 0
fi
if [[ "\$1" == "display" && "\$3" == "get" && "\$4" == "input" ]]; then
  cat "${STATE_INPUT}"
  exit 0
fi
if [[ "\$1" == "display" && "\$3" == "set" && "\$4" == "input" ]]; then
  echo "\$5" > "${STATE_INPUT}"
  exit 0
fi
exit 1
EOF
chmod +x "${MOCK_BIN}/m1ddc"

cat > "${MOCK_BIN}/displayplacer" <<EOF
#!/bin/zsh
echo "displayplacer \$*" >> "${CALL_LOG}"
if [[ "\$1" == "list" ]]; then
  echo "Persistent screen id: 11111111-1111-1111-1111-111111111111"
  echo "Persistent screen id: 22222222-2222-2222-2222-222222222222"
  echo 'displayplacer "id:11111111-1111-1111-1111-111111111111 res:1920x1080 hz:144" "id:22222222-2222-2222-2222-222222222222 res:1920x1080 hz:60"'
  exit 0
fi
rem=\$(cat "${DP_FAIL_COUNT}")
if (( rem > 0 )); then
  echo \$((rem - 1)) > "${DP_FAIL_COUNT}"
  echo "transient displayplacer error" >&2
  exit 1
fi
exit 0
EOF
chmod +x "${MOCK_BIN}/displayplacer"

cat > "${MOCK_BIN}/SwitchAudioSource" <<EOF
#!/bin/zsh
echo "SwitchAudioSource \$*" >> "${CALL_LOG}"
if [[ "\$1" == "-a" && "\$2" == "-t" && "\$3" == "output" ]]; then
  echo "Mac mini Speakers"
  echo "Demo Primary 4K"
  exit 0
fi
if [[ "\$1" == "-t" && "\$2" == "output" && "\$3" == "-s" ]]; then
  exit 0
fi
exit 1
EOF
chmod +x "${MOCK_BIN}/SwitchAudioSource"

write_dual_config() {
  local cfg_path="$1"
  cat > "$cfg_path" <<EOF
# Dual-monitor test config
PRIMARY_DISPLAY_NAME="Demo Primary 4K"
PRIMARY_DISPLAY_UUID=""
SECONDARY_DISPLAY_NAME="Demo Secondary"
SECONDARY_DISPLAY_UUID=""

EXTERNAL_INPUT="17"
MAC_INPUT="18"

EXTERNAL_MIRROR="true"
EXTERNAL_MIRROR_MODE="res:1920x1080 hz:60 scaling:on origin:(0,0)"
MAC_PRIMARY_MODE="res:1920x1080 hz:144 enabled:true scaling:on origin:(0,0)"
MAC_SECONDARY_MODE="res:1920x1080 hz:60 enabled:true scaling:on origin:(1920,0)"

EXTERNAL_AUDIO="Mac mini Speakers"
MAC_AUDIO="Demo Primary 4K"

RECONNECT_DELAY="0"
DISPLAY_WAIT_ATTEMPTS="3"
AUDIO_WAIT_ATTEMPTS="3"
LAYOUT_RETRIES="3"

M1DDC_BIN="${MOCK_BIN}/m1ddc"
DISPLAYPLACER_BIN="${MOCK_BIN}/displayplacer"
SWITCHAUDIO_BIN="${MOCK_BIN}/SwitchAudioSource"
EOF
}

# -----------------------------------------------------------------------------
# Test 1: version & help
# -----------------------------------------------------------------------------
out="$("$CLI" --version)"
assert_contains "$out" "monitor-switcher " "version output contains name"
out="$("$CLI" --help)"
assert_contains "$out" "Commands:" "help output shows Commands section"

# -----------------------------------------------------------------------------
# Test 2: init (create, refuse overwrite, force overwrite)
# -----------------------------------------------------------------------------
INIT_CFG="${TMPDIR_TEST}/init/config"
out="$("$CLI" --config "$INIT_CFG" init)"
assert_contains "$out" "Created config" "init creates starter config"
assert_eq "yes" "$([[ -f "$INIT_CFG" ]] && echo yes || echo no)" "init config file exists"

if "$CLI" --config "$INIT_CFG" init >/dev/null 2>&1; then
  FAIL=$((FAIL + 1))
  print -r -- "FAIL: init should refuse overwriting without --force" >&2
else
  PASS=$((PASS + 1))
fi

out="$("$CLI" --config "$INIT_CFG" init --force)"
assert_contains "$out" "Created config" "init --force overwrites existing config"

# -----------------------------------------------------------------------------
# Test 3: Safe config parsing (no shell execution!)
# -----------------------------------------------------------------------------
reset_mocks
SAFE_CFG="${TMPDIR_TEST}/safe.config"
MARKER_FILE="${TMPDIR_TEST}/pwned"
cat > "$SAFE_CFG" <<EOF
PRIMARY_DISPLAY_NAME='Demo Primary 4K' # inline comment after single quotes ignored
EXTERNAL_INPUT=17 # unquoted value with inline comment
MAC_INPUT="18"
EXTERNAL_LABEL="\$(touch ${MARKER_FILE})"
M1DDC_BIN="${MOCK_BIN}/m1ddc"
EOF
out="$("$CLI" --config "$SAFE_CFG" status)"
assert_eq "Mac (input=18)" "$out" "safe config parser parses single/unquoted/double values"
assert_eq "no" "$([[ -f "$MARKER_FILE" ]] && echo yes || echo no)" "config parser does not execute embedded command substitution"

# -----------------------------------------------------------------------------
# Test 4: status (plain & JSON, Mac / External / Unknown)
# -----------------------------------------------------------------------------
DUAL_CFG="${TMPDIR_TEST}/dual.config"
write_dual_config "$DUAL_CFG"

reset_mocks
echo "18" > "$STATE_INPUT"
assert_eq "Mac (input=18)" "$("$CLI" -c "$DUAL_CFG" status)" "status reports Mac"
json_out="$("$CLI" -c "$DUAL_CFG" status --json)"
assert_contains "$json_out" '"mode":"mac"' "status --json mode is mac"
assert_contains "$json_out" '"input":"18"' "status --json input is 18"
assert_contains "$json_out" '"uuid":"11111111-1111-1111-1111-111111111111"' "status --json uuid resolved"

echo "17" > "$STATE_INPUT"
assert_eq "External (input=17)" "$("$CLI" -c "$DUAL_CFG" status)" "status reports External"
json_out="$("$CLI" -c "$DUAL_CFG" status --json)"
assert_contains "$json_out" '"mode":"external"' "status --json mode is external"

echo "27" > "$STATE_INPUT"
assert_eq "Unknown (input=27)" "$("$CLI" -c "$DUAL_CFG" status)" "status reports Unknown for unmapped code"

# -----------------------------------------------------------------------------
# Test 5: Dual-monitor switch to External (and ps5 alias)
# -----------------------------------------------------------------------------
reset_mocks
out="$("$CLI" -c "$DUAL_CFG" external)"
assert_contains "$out" "-> External (input=17)" "external prints expected summary"
assert_contains "$out" "audio -> Mac mini Speakers" "external reports audio switch"
assert_eq "17" "$(cat "$STATE_INPUT")" "external updated DDC input to 17"

calls="$(cat "$CALL_LOG")"
assert_contains "$calls" "SwitchAudioSource -t output -s Mac mini Speakers" "external switches audio"
assert_contains "$calls" "displayplacer id:22222222-2222-2222-2222-222222222222+11111111-1111-1111-1111-111111111111 res:1920x1080 hz:60 scaling:on origin:(0,0)" "external mirrors primary onto secondary"
assert_contains "$calls" "m1ddc display 11111111-1111-1111-1111-111111111111 set input 17" "external sends DDC input 17"

# Verify ordering: mirror happens BEFORE m1ddc set input
line_dp="$(grep -n "displayplacer id:2222" "$CALL_LOG" | head -n1 | cut -d: -f1)"
line_ddc="$(grep -n "m1ddc display 1111.*set input 17" "$CALL_LOG" | head -n1 | cut -d: -f1)"
if (( line_dp < line_ddc )); then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  print -r -- "FAIL: displayplacer mirror ($line_dp) should run before m1ddc set input ($line_ddc)" >&2
fi

# Alias `ps5`
reset_mocks
out="$("$CLI" -c "$DUAL_CFG" ps5)"
assert_contains "$out" "-> External (input=17)" "ps5 alias maps to external"

# -----------------------------------------------------------------------------
# Test 6: Dual-monitor switch to Mac (with displayplacer retry!)
# -----------------------------------------------------------------------------
reset_mocks
echo "17" > "$STATE_INPUT"
echo "1" > "$DP_FAIL_COUNT"
out="$("$CLI" -c "$DUAL_CFG" mac)"
assert_contains "$out" "-> Mac (input=18)" "mac prints expected summary after retry"
assert_contains "$out" "audio -> Demo Primary 4K" "mac reports audio restore"
assert_eq "18" "$(cat "$STATE_INPUT")" "mac updated DDC input to 18"

calls="$(cat "$CALL_LOG")"
assert_contains "$calls" "m1ddc display 11111111-1111-1111-1111-111111111111 set input 18" "mac sends DDC input 18"
assert_contains "$calls" "displayplacer id:11111111-1111-1111-1111-111111111111 res:1920x1080 hz:144 enabled:true scaling:on origin:(0,0) id:22222222-2222-2222-2222-222222222222 res:1920x1080 hz:60 enabled:true scaling:on origin:(1920,0)" "mac restores dual layout"
assert_contains "$calls" "SwitchAudioSource -t output -s Demo Primary 4K" "mac restores audio"

# -----------------------------------------------------------------------------
# Test 7: Toggle cycles Mac -> External -> Mac
# -----------------------------------------------------------------------------
reset_mocks
echo "18" > "$STATE_INPUT"
out="$("$CLI" -c "$DUAL_CFG" toggle)"
assert_contains "$out" "-> External" "toggle from Mac switches to External"
assert_eq "17" "$(cat "$STATE_INPUT")" "state is now 17"

out="$("$CLI" -c "$DUAL_CFG" toggle)"
assert_contains "$out" "-> Mac" "toggle from External switches to Mac"
assert_eq "18" "$(cat "$STATE_INPUT")" "state is now 18"

# -----------------------------------------------------------------------------
# Test 8: Single-monitor mode (no secondary display, no audio)
# -----------------------------------------------------------------------------
reset_mocks
SINGLE_CFG="${TMPDIR_TEST}/single.config"
cat > "$SINGLE_CFG" <<EOF
PRIMARY_DISPLAY_NAME="primary 4k"
EXTERNAL_INPUT="15"
MAC_INPUT="18"
EXTERNAL_MIRROR="true"
MAC_PRIMARY_MODE=""
EXTERNAL_AUDIO=""
MAC_AUDIO=""
RECONNECT_DELAY="0"
M1DDC_BIN="${MOCK_BIN}/m1ddc"
DISPLAYPLACER_BIN="${MOCK_BIN}/displayplacer"
SWITCHAUDIO_BIN=""
EOF
out="$("$CLI" -c "$SINGLE_CFG" external)"
assert_contains "$out" "-> External (input=15)" "single-monitor substring match resolves primary display"
calls="$(cat "$CALL_LOG")"
assert_not_contains "$calls" "displayplacer" "single-monitor mode skips displayplacer mirroring"
assert_not_contains "$calls" "SwitchAudioSource" "empty audio skips SwitchAudioSource"

# -----------------------------------------------------------------------------
# Test 9: Dry-run makes zero mutating calls
# -----------------------------------------------------------------------------
reset_mocks
echo "18" > "$STATE_INPUT"
out="$("$CLI" -c "$DUAL_CFG" --dry-run external)"
assert_contains "$out" "[dry-run]" "dry-run prints planned commands"
assert_contains "$out" "set input 17" "dry-run prints planned m1ddc set input command"
assert_eq "18" "$(cat "$STATE_INPUT")" "dry-run does not mutate DDC input"
calls="$(cat "$CALL_LOG")"
assert_not_contains "$calls" "set input" "dry-run does not execute m1ddc set input"
assert_not_contains "$calls" "SwitchAudioSource -t output -s" "dry-run does not change audio"

# -----------------------------------------------------------------------------
# Test 10: Fallback UUID when display name not found
# -----------------------------------------------------------------------------
reset_mocks
FALLBACK_CFG="${TMPDIR_TEST}/fallback.config"
cat > "$FALLBACK_CFG" <<EOF
PRIMARY_DISPLAY_NAME="Unlisted Monitor"
PRIMARY_DISPLAY_UUID="AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
EXTERNAL_INPUT="17"
MAC_INPUT="18"
M1DDC_BIN="${MOCK_BIN}/m1ddc"
EOF
json_out="$("$CLI" -c "$FALLBACK_CFG" status --json)"
assert_contains "$json_out" '"uuid":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"' "fallback UUID used when name is not listed"

# -----------------------------------------------------------------------------
# Test 11: detect & doctor
# -----------------------------------------------------------------------------
reset_mocks
out="$("$CLI" -c "$DUAL_CFG" detect)"
assert_contains "$out" "Demo Primary 4K" "detect lists m1ddc displays"
assert_contains "$out" "input=18" "detect reads DDC input code"
assert_contains "$out" "Mac mini Speakers" "detect lists audio outputs"

out="$("$CLI" -c "$DUAL_CFG" doctor)"
assert_contains "$out" "All required checks passed." "doctor passes with valid config & tools"

# Invalid timing config should fail cleanly
BAD_CFG="${TMPDIR_TEST}/bad.config"
write_dual_config "$BAD_CFG"
echo 'RECONNECT_DELAY="abc"' >> "$BAD_CFG"
if "$CLI" -c "$BAD_CFG" external >/dev/null 2>&1; then
  FAIL=$((FAIL + 1))
  print -r -- "FAIL: invalid RECONNECT_DELAY should fail" >&2
else
  PASS=$((PASS + 1))
fi

# -----------------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------------
print -r -- "test_cli.sh: ${PASS} passed, ${FAIL} failed"
(( FAIL == 0 ))
