#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
serial="keyboard-settings-test-$$"
pending="$root/.provision-state/pending/$serial"
trap 'rm -rf "$tmp"; rm -f "$pending"' EXIT
export CONFIG_DIR="$tmp/config" ADB="$tmp/adb" ADB_SERIAL="$serial" FAKE="$tmp"
mkdir -p "$CONFIG_DIR"
cat > "$CONFIG_DIR/profiles.json" <<'JSON'
{"profiles":[{"key":"home","label":"Home","create":false,"user_id":0},
 {"key":"work","label":"Work","type":"managed","create":false,"user_id":10},
 {"key":"lab","label":"Lab","create":false,"user_id":11},
 {"key":"anon","label":"Anon","create":false,"user_id":15}]}
JSON
cat > "$CONFIG_DIR/keyboard.json" <<'JSON'
{"all_profiles":{"split":{"unfolded":true,"folded":false,"unfoldedLandscape":false,"foldedLandscape":false}},
 "per_profile":{"lab":{"split":{"folded":true},"vibration":false}}}
JSON
cat > "$ADB" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = devices ]; then printf 'List of devices attached\nfake\tdevice\n'; exit; fi
[ "$1" != -s ] || shift 2
[ "$1" = shell ]; shift
# Simulate adb shell joining arguments into a device command.
# shellcheck disable=SC2048
set -- $*
case "$*" in
  'pm list users')
    printf 'Users:\n\tUserInfo{0:Owner:0} running\n\tUserInfo{10:Work:1030} running\n\tUserInfo{11:Lab:0} running\n'
    if [ -f "$FAKE/anon-running" ]; then printf '\tUserInfo{15:Anon:0} running\n'; fi;;
  'pm list packages --user '*)
    [ "$6" = org.andashi.keyboard ]
    [ "${FAIL_PACKAGES:-0}" = 0 ]
    [ "$5" != 0 ] || [ "${NO_OWNER_KEYBOARD:-0}" = 0 ] || exit 0
    printf 'package:org.andashi.keyboard\n';;
  'am get-started-user-state '*)
    if [ "${LOCK_OWNER_USER:-0}" = 1 ] && [ "$3" = 0 ]; then
      printf 'RUNNING_LOCKED\n'
    else printf 'RUNNING_UNLOCKED\n'; fi;;
  'content query --uri content://org.andashi.keyboard.state/'*)
    if [[ "$4" == */keyboard-diagnostics ]]; then file="$FAKE/report-$6"; else file="$FAKE/state-$6"; fi
    [ ! -f "$file" ] || printf 'Row: 0 json=%s\n' "$(cat "$file")";;
  'content write --user '*)
    [ "$6" = content://org.andashi.keyboard.config-ingest/keyboard.json ]
    cat > "$FAKE/write-$4"
    printf '%s\n' "$4" >> "$FAKE/writes"
    sha="$(sha256sum < "$FAKE/write-$4" | cut -d' ' -f1)"
    printf '{"success":true,"configSha256":"%s"}\n' "$sha" > "$FAKE/report-$4"
    if [ "${FALSE_RECEIPT:-0}" = 0 ]; then
      jq -c '.keyboard.swipe = true' "$FAKE/write-$4" > "$FAKE/state-$4"
    fi;;
  *) printf 'unexpected adb call: %s\n' "$*" >&2; exit 97;;
esac
FAKE
chmod +x "$ADB"
# Keep polling tests quick while exercising the real provisioning entry point.
printf '#!/bin/sh\nexit 0\n' > "$tmp/sleep"
chmod +x "$tmp/sleep"
export PATH="$tmp:$PATH"

step="$root/provision/46-keyboard-settings.sh"
if [ ! -x "$step" ]; then
  printf 'FAIL: provision/run.sh has no keyboard settings step to dispatch\n' >&2
  exit 1
fi
run() { "$step" > "$tmp/output" 2>&1 || { cat "$tmp/output"; return 1; }; }
run
jq -e '.schemaVersion == 2 and .keyboard.split == {unfolded:true,folded:false,unfoldedLandscape:false,foldedLandscape:false}' "$tmp/write-0" >/dev/null
jq -e '.keyboard.split == {unfolded:true,folded:true,unfoldedLandscape:false,foldedLandscape:false} and .keyboard.vibration == false' "$tmp/write-11" >/dev/null
[ -e "$tmp/write-10" ] || { echo 'FAIL: Work keyboard settings were not written'; exit 1; }
cmp "$tmp/write-0" "$tmp/write-10"
[ ! -e "$tmp/write-15" ]
grep -Fxq 'anon keyboard' "$pending"
run
[ "$(wc -l < "$tmp/writes")" -eq 3 ]
touch "$tmp/anon-running"
run
[ -e "$tmp/write-15" ]
if grep -Fxq 'anon keyboard' "$pending"; then
  echo 'FAIL: the resumed zone kept its keyboard pending entry' >&2
  exit 1
fi

jq '.keyboard.split.folded = true' "$tmp/state-0" > "$tmp/wrong"
mv "$tmp/wrong" "$tmp/state-0"
if FALSE_RECEIPT=1 ZONES=home "$step" > "$tmp/output" 2>&1; then
  echo 'FAIL: a matching receipt masked a wrong split posture' >&2
  exit 1
fi
grep -q 'could not verify keyboard settings' "$tmp/output"
LOCK_OWNER_USER=1 ZONES=home run
grep -Fxq 'home keyboard' "$pending"
[ "$(wc -l < "$tmp/writes")" -eq 5 ]
NO_OWNER_KEYBOARD=1 ZONES=home run
if FAIL_PACKAGES=1 ZONES=home "$step" > "$tmp/output" 2>&1; then
  echo 'FAIL: a package read failure was treated as absent' >&2
  exit 1
fi

LOCK_OWNER_USER=1 ZONES=home run
grep -Fxq 'home keyboard' "$pending"
rm "$CONFIG_DIR/keyboard.json"
ZONES=home run
if grep -Fxq 'home keyboard' "$pending"; then
  echo 'FAIL: removing the declaration kept its keyboard pending entry' >&2
  exit 1
fi
[ "$(wc -l < "$tmp/writes")" -eq 5 ]

printf '%s\n' '{"all_profiles":{"split":{"unfolded":"true"}}}' > "$CONFIG_DIR/keyboard.json"
if "$step" --check >/dev/null 2>&1; then
  echo 'FAIL: an invalid setting was accepted' >&2
  exit 1
fi
printf '%s\n' '{"per_profile":{"work":{"sound":false}}}' > "$CONFIG_DIR/keyboard.json"
"$step" --check
ZONES=work run
jq -e '.keyboard.sound == false and (.keyboard | has("split") | not)' "$tmp/state-10" >/dev/null
echo 'All keyboard settings cases passed'
