#!/usr/bin/env bash
# The real step must authenticate bytes before they reach the final device path.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export CONFIG_DIR="$tmp/config" MODELS_CACHE="$tmp/cache" ADB="$tmp/bin/adb"
export ADB_SERIAL=offline-models-test-$$ FAKE="$tmp" PATH="$tmp/bin:$PATH"
mkdir -p "$CONFIG_DIR" "$tmp/bin" "$tmp/remote"
printf 'GGUF fixture\n' > "$tmp/upstream"
digest="$(sha256sum < "$tmp/upstream" | cut -d' ' -f1)"
jq -n --arg hash "$digest" '{models:[{zone:"home",apps:["pocketpal","chatterui"],
  filename:"fixture.gguf",url:"https://huggingface.co/example/model.gguf",sha256:$hash}]}' > "$CONFIG_DIR/models.json"
printf '%s\n' '{"profiles":[{"key":"home","label":"Home","create":false,"user_id":0},{"key":"lab","label":"Lab","create":false,"user_id":11}]}' > "$CONFIG_DIR/profiles.json"
printf '%s\n' '{"apps":[{"id":"pocketpal","pkg":"com.pocketpalai","profiles":["home"],"net":false},{"id":"chatterui","pkg":"com.Vali98.ChatterUI","profiles":["home"],"net":false}]}' > "$CONFIG_DIR/apps.json"
cat > "$tmp/bin/curl" <<'FAKE'
#!/bin/bash
set -euo pipefail
echo fetch >> "$FAKE/actions"
while [ "$1" != --output ]; do shift; done
cp "$FAKE/upstream" "$2"
FAKE
cat > "$tmp/bin/sleep" <<'FAKE'
#!/bin/bash
exit 0
FAKE
cat > "$ADB" <<'FAKE'
#!/bin/bash
set -euo pipefail
[ "$1" != -s ] || shift 2
if [ "$1" = devices ]; then printf 'List of devices attached\nfake\tdevice\n'; exit; fi
if [ "$1" = push ]; then
  echo push >> "$FAKE/actions"
  cp "$2" "$FAKE/remote/${3##*/}"
  if [ "${BAD_PUSH:-0}" = 1 ]; then printf 'damaged\n' > "$FAKE/remote/${3##*/}"; fi
  exit
fi
[ "$1" = shell ]; shift
case "$1" in
  pm)
    [ "$*" = 'pm list packages --user 0' ]
    printf 'package:com.pocketpalai\n';;
  dumpsys)
    [ "$*" = 'dumpsys package com.pocketpalai' ]
    printf '    User 0: installed=true\n      runtime permissions:\n'
    printf '        android.permission.INTERNET: granted=%s, flags=[ USER_SET ]\n' "$(cat "$FAKE/permission")"
    printf '    User 10: installed=true\n      runtime permissions:\n        android.permission.INTERNET: granted=true, flags=[]\n';;
  am)
    if [ "$*" = 'am get-started-user-state 0' ]; then
      echo "${FAKE_USER_STATE:-RUNNING_UNLOCKED}"
      exit
    fi
    [ "$*" = 'am broadcast --user 0 -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///storage/emulated/0/Download/models/fixture.gguf' ]
    [ -s "$FAKE/remote/fixture.gguf" ]
    echo scan >> "$FAKE/actions"
    if [ "${SCAN_NOOP:-0}" = 0 ]; then
      printf '%s\n' 'Row: 0 _display_name=fixture.gguf, relative_path=Download/models/, mime_type=application/octet-stream' > "$FAKE/index"
    fi
    echo 'Broadcast completed: result=0';;
  content)
    expected_where="\"_data='/storage/emulated/0/Download/models/fixture.gguf'\""
    # A generic Files row can exist before the Downloads picker sees the file.
    if [ "$*" = "content query --user 0 --uri content://media/external/file --projection _display_name:relative_path:mime_type --where $expected_where" ]; then
      printf '%s\n' 'Row: 0 _display_name=fixture.gguf, relative_path=Download/models/, mime_type=application/octet-stream'
      exit
    fi
    [ "$*" = "content query --user 0 --uri content://media/external/downloads --projection _display_name:relative_path:mime_type --where $expected_where" ]
    if [ -e "$FAKE/index" ]; then cat "$FAKE/index"; else echo 'No result found.'; fi;;
  mkdir) [ "$*" = 'mkdir -p /storage/emulated/0/Download/models' ];;
  sha256sum) sha256sum "$FAKE/remote/${2##*/}";;
  mktemp) path="${2%XXXXXX}Ab12Cd"; echo "$path"; touch "$FAKE/remote/${path##*/}";;
  mv) echo publish >> "$FAKE/actions"; mv "$FAKE/remote/${3##*/}" "$FAKE/remote/${4##*/}";;
  rm) rm -f "$FAKE/remote/${3##*/}";;
  *) printf 'unexpected adb shell call: %s\n' "$*" >&2; exit 97;;
esac
FAKE
chmod +x "$ADB" "$tmp/bin/curl" "$tmp/bin/sleep"
step="$root/provision/47-offline-models.sh"
test -x "$step" || { echo 'FAIL: the chain has no offline model provisioning step'; exit 1; }
run() { "$step" > "$tmp/output" 2>&1 || { cat "$tmp/output"; return 1; }; }
reject() { if "$step" > "$tmp/output" 2>&1; then cat "$tmp/output"; return 1; fi; }
printf 'false\n' > "$tmp/permission"
: > "$tmp/actions"
ZONES=lab run
DRY_RUN=1 run
[ ! -s "$tmp/actions" ]
FAKE_USER_STATE=RUNNING_LOCKED reject
[ ! -s "$tmp/actions" ]
echo 'ok: no download or push for another zone, dry run, or locked Home'

run
cmp "$tmp/upstream" "$tmp/remote/fixture.gguf"
printf 'fetch\npush\npublish\nscan\n' > "$tmp/expected"
diff -u "$tmp/expected" "$tmp/actions"
: > "$tmp/actions"
run
[ ! -s "$tmp/actions" ]
echo 'ok: first run verifies both copies and indexes the published file; second run is a no-op'

rm "$tmp/index"
DRY_RUN=1 run
[ ! -s "$tmp/actions" ]
run
[ "$(cat "$tmp/actions")" = scan ]
cmp "$tmp/upstream" "$tmp/remote/fixture.gguf"
echo 'ok: repair a missing index row without downloading or pushing again'

printf '%s\n' 'Row: 0 _display_name=fixture.gguf, relative_path=Download/other/, mime_type=application/octet-stream' > "$tmp/index"
: > "$tmp/actions"
SCAN_NOOP=1 reject
[ "$(cat "$tmp/actions")" = scan ]
grep -Fq 'MediaStore did not index' "$tmp/output"
cmp "$tmp/upstream" "$tmp/remote/fixture.gguf"
echo 'ok: successful broadcast without the matching index row fails and preserves the verified file'

printf 'previous device content\n' > "$tmp/remote/fixture.gguf"
: > "$tmp/actions"
BAD_PUSH=1 reject
[ "$(cat "$tmp/remote/fixture.gguf")" = 'previous device content' ]
[ "$(cat "$tmp/actions")" = push ]
[ ! -e "$tmp/remote/.fixture.gguf.Ab12Cd" ]
grep -Fq 'device staging hash' "$tmp/output"
echo 'ok: corrupt device staging never replaces the existing file'

printf 'corrupt cached model\n' > "$MODELS_CACHE/$digest.gguf"
printf 'wrong bytes from upstream\n' > "$tmp/upstream"
: > "$tmp/actions"
reject
[ "$(cat "$tmp/actions")" = fetch ]
grep -Fq 'download hash' "$tmp/output"
echo 'ok: bad cache and source bytes never reach the device'

: > "$tmp/actions"
printf 'true\n' > "$tmp/permission"
reject
[ ! -s "$tmp/actions" ]
grep -Fq 'INTERNET is not verified as denied' "$tmp/output"
printf 'unknown\n' > "$tmp/permission"
reject
[ ! -s "$tmp/actions" ]
grep -Fq 'INTERNET is not verified as denied' "$tmp/output"
echo 'ok: granted or unreadable Network permission stops staging'

cp "$CONFIG_DIR/models.json" "$tmp/good.json"
for mutation in '.models[0].filename="../escape.gguf"' '.models[0].zone="lab"' '.models[0].url="http://example.org/model"' '.models[0].sha256=""' '.models += [.models[0]]'; do
  jq "$mutation" "$tmp/good.json" > "$CONFIG_DIR/models.json"
  : > "$tmp/actions"
  reject
  [ ! -s "$tmp/actions" ]
done
cp "$tmp/good.json" "$CONFIG_DIR/models.json"
jq '.apps[0].net=true' "$CONFIG_DIR/apps.json" > "$tmp/apps.json"
mv "$tmp/apps.json" "$CONFIG_DIR/apps.json"
reject
[ ! -s "$tmp/actions" ]
echo 'ok: invalid catalog rows and network-enabled target apps are rejected'
