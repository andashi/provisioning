#!/usr/bin/env bash
# Exercise the real 35-vpn entry point against distinct persisted and live states.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export FAKE="$tmp/device" CONFIG_DIR="$tmp/config" ADB="$tmp/adb" ADB_SERIAL=fake-vpn
allow=always_on_vpn_lockdown_whitelist
mkdir -p "$CONFIG_DIR"
printf '%s\n' '{"features":{}}' > "$CONFIG_DIR/features.json"
cat > "$ADB" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" != -s ] || shift 2
if [ "$1" = devices ]; then printf 'List of devices attached\nfake\tdevice\n'; exit; fi
[ "$1" = shell ]; shift
case "$*" in
  'pm list users')
    printf 'Users:\n\tUserInfo{0:Owner:0} running\n\tUserInfo{15:Anon:0}'
    [ ! -f "$FAKE/running" ] || printf ' running'
    printf '\n';;
  'pm list packages --user 15 org.torproject.android') echo package:org.torproject.android;;
  'pm list packages -U --user 15 org.torproject.android') echo 'package:org.torproject.android uid:1510234';;
  'pm list packages -U --user 15 org.torproject.torbrowser') echo 'package:org.torproject.torbrowser uid:1510235';;
  'appops get --user 15 org.torproject.android ACTIVATE_VPN') echo 'ACTIVATE_VPN: allow';;
  'settings --user 15 get secure '*) cat "$FAKE/$6" 2>/dev/null || echo null;;
  'settings --user 15 put secure '*)
    printf 'put %s\n' "$6" >> "$FAKE/actions"
    [ "${NOOP_ALLOW:-0}" = 0 ] || exit 0
    printf '%s\n' "$7" > "$FAKE/$6";;
  'settings --user 15 delete secure '*) rm -f "$FAKE/$6";;
  'dumpsys connectivity')
    if [ "${MISSING_RULES:-0}" = 1 ]; then echo 'Unrecognized dump'; exit 0; fi
    printf '  Lockdown filtering rules:\n'
    [ ! -f "$FAKE/running" ] || cat "$FAKE/live"
    printf '\n  Update logs:\n';;
  'am get-current-user') echo "${FAKE_FOREGROUND:-0}";;
  'am stop-user -w 15') echo stop >> "$FAKE/actions"; rm "$FAKE/running";;
  'am start-user -w 15')
    echo start >> "$FAKE/actions"
    touch "$FAKE/running"
    if [ -f "$FAKE/always_on_vpn_lockdown_whitelist" ]; then
      printf '    UIDs: 1500000-1510233\n    UIDs: 1510236-1520233\n    UIDs: 1520236-1599999\n' > "$FAKE/live"
    else
      printf '    UIDs: 1500000-1510233\n    UIDs: 1510235-1520233\n    UIDs: 1520235-1599999\n' > "$FAKE/live"
    fi;;
  *) printf 'unexpected adb call: %s\n' "$*" >&2; exit 97;;
esac
FAKE
chmod +x "$ADB"
step="$root/provision/35-vpn.sh"
fresh() {
  rm -rf "$FAKE"
  mkdir -p "$FAKE"
  printf '%s\n' org.torproject.android > "$FAKE/always_on_vpn_app"
  printf '%s\n' 1 > "$FAKE/always_on_vpn_lockdown"
  printf '    UIDs: 1500000-1510233\n    UIDs: 1510235-1520233\n    UIDs: 1520235-1599999\n' > "$FAKE/live"
  : > "$FAKE/actions"
  printf '%s\n' '{"profiles":[{"key":"anon","label":"Anon","create":false,"user_id":15,"vpn":"orbot","vpn_pkg":"org.torproject.android","vpn_lockdown":true,"vpn_lockdown_allow":"org.torproject.torbrowser"}]}' > "$CONFIG_DIR/profiles.json"
}
run() { "$step" > "$tmp/output" 2>&1 || { cat "$tmp/output"; return 1; }; }
reject() { if "$step" > "$tmp/output" 2>&1; then cat "$tmp/output"; return 1; fi; }

fresh
run
if ! grep -Fxq org.torproject.torbrowser "$FAKE/$allow"; then
  echo 'FAIL: a stopped Anon did not receive the persisted exception'
  exit 1
fi
[ ! -e "$FAKE/running" ]
[ "$(grep -Ec '^(stop|start)$' "$FAKE/actions" || true)" = 0 ]
echo 'ok: stopped Anon receives the exception without starting'

fresh; touch "$FAKE/running"
run
grep -Fxq org.torproject.torbrowser "$FAKE/$allow"
printf 'put %s\nstop\nstart\n' "$allow" > "$tmp/expected-actions"
cmp "$tmp/expected-actions" "$FAKE/actions"
grep -Fxq '    UIDs: 1510236-1520233' "$FAKE/live"
: > "$FAKE/actions"
run
[ ! -s "$FAKE/actions" ]
echo 'ok: stale live rules reload once without toggling lockdown'

fresh; touch "$FAKE/running"
FAKE_FOREGROUND=15 reject
grep -Fxq org.torproject.torbrowser "$FAKE/$allow"
[ "$(grep -Ec '^(stop|start)$' "$FAKE/actions" || true)" = 0 ]
grep -q 'end its session' "$tmp/output"
echo 'ok: a foreground user is left running and the step reports stale rules'

fresh; touch "$FAKE/running"
NO_START=1 reject
[ "$(grep -Ec '^(stop|start)$' "$FAKE/actions" || true)" = 0 ]
echo 'ok: no-start mode leaves an existing session running'

fresh; touch "$FAKE/running"
MISSING_RULES=1 reject
[ "$(grep -Ec '^(stop|start)$' "$FAKE/actions" || true)" = 0 ]
grep -q 'could not read live VPN lockdown rules' "$tmp/output"
echo 'ok: an unreadable live state cannot imply success or justify a restart'

fresh
NOOP_ALLOW=1 reject
grep -q 'always_on_vpn_lockdown_whitelist.*reads' "$tmp/output"
echo 'ok: a successful write without a matching read-back fails'

fresh; touch "$FAKE/running"
printf '%s\n' org.torproject.torbrowser > "$FAKE/$allow"
printf '    UIDs: 1500000-1510233\n    UIDs: 1510236-1520233\n    UIDs: 1520236-1599999\n' > "$FAKE/live"
jq 'del(.profiles[0].vpn_lockdown_allow)' "$CONFIG_DIR/profiles.json" > "$tmp/no-exception"
mv "$tmp/no-exception" "$CONFIG_DIR/profiles.json"
run
[ ! -e "$FAKE/$allow" ]
grep -Fxq '    UIDs: 1510235-1520233' "$FAKE/live"
echo 'ok: removing the exception blocks Tor Browser again'

fresh; touch "$FAKE/running"
DRY_RUN=1 run
[ ! -e "$FAKE/$allow" ]
[ ! -s "$FAKE/actions" ]
echo 'ok: dry run leaves live and persisted state alone'


fresh
jq '.profiles[0].vpn_lockdown_allow = "app.vanadium.browser"' "$CONFIG_DIR/profiles.json" > "$tmp/invalid"
mv "$tmp/invalid" "$CONFIG_DIR/profiles.json"
reject
[ ! -s "$FAKE/actions" ]
echo 'ok: the VPN step rejects an invalid declaration before writing'
