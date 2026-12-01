#!/usr/bin/env bash
# Cases for what 40-theming.sh records: a zone whose theme took is cleared
# from the host's pending list; a zone where any part failed - a setting, the
# HOME role, the keyboard - keeps it pending and fails the step. Run whole
# against a fake adb that answers settings, roles and IMEs from files.
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
dev=fake-theming
cleanup() { rm -rf "$tmp" "$root/.provision-state/pending/$dev"; }
trap cleanup EXIT; cleanup; mkdir -p "$tmp/bin"
pass=0; fail=0
t() { if eval "$2"; then printf '  ok    %s\n' "$1"; pass=$((pass+1))
      else printf '  FAIL  %s\n' "$1"; sed 's/^/        | /' "$tmp/out"; fail=$((fail+1)); fi; }

# The fake device: FAKE/settings ("uid ns key=value"), FAKE/roles ("uid role pkg").
# FAKE_DENY names what refuses to change: a settings key, "home", "ime".
cat > "$tmp/bin/adb" <<'FAKE'
#!/usr/bin/env bash
D="$FAKE"; [ "$1" = -s ] && shift 2
[ "$1" = devices ] && { printf 'List of devices attached\nfake\tdevice\n'; exit 0; }
[ "$1" = shell ] || exit 97; shift; set -- $*
deny() { case " ${FAKE_DENY:-} " in *" $1 "*) return 0;; esac; return 1; }
# FAKE_NOOP: accepts the change with exit 0 and keeps nothing.
noop() { case " ${FAKE_NOOP:-} " in *" $1 "*) return 0;; esac; return 1; }
case "$1 $2" in
  "am get-current-user") echo 0;;
  "pm list") case "$3" in
      users) printf 'Users:\n\tUserInfo{0:Owner:c13} running\n\tUserInfo{10:Work:1030} running\n';;
      packages)
        if [ "$4" = -e ] && [ "$5 $6 $7" = "--user 0 app.vanadium.browser" ]; then
          [ ! -f "$D/vanadium-disabled" ] && echo package:app.vanadium.browser
          exit 0
        fi
        if [ "$4" = -d ] && [ "$5 $6 $7" = "--user 0 app.vanadium.browser" ]; then
          [ ! -f "$D/vanadium-disabled" ] || echo package:app.vanadium.browser
          exit 0
        fi
        if [ "$*" = "pm list packages --user 0 app.vanadium.browser" ]; then
          echo package:app.vanadium.browser
          exit 0
        fi
        printf 'package:org.andashi.home\npackage:helium314.keyboard\n';;
    esac;;
  "pm disable-user")
    [ "$3 $4 $5" = "--user 0 app.vanadium.browser" ] || exit 97
    echo disable >> "$D/browser-actions"
    noop browser || touch "$D/vanadium-disabled";;
  "pm enable")
    [ "$3 $4 $5" = "--user 0 app.vanadium.browser" ] || exit 97
    echo enable >> "$D/browser-actions"
    noop browser || rm -f "$D/vanadium-disabled";;
  "cmd package")
    [ "$*" = "cmd package resolve-activity --brief --user 0 -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d https://example.org" ] || exit 97
    deny resolve && exit 1
    noop resolve && exit 0
    if [ ! -f "$D/vanadium-disabled" ]; then echo app.vanadium.browser/.IntentDispatcher
    elif [ -f "$D/other-browser" ]; then echo org.example.other/.BrowserActivity
    else echo 'No activity found'; fi;;
  "settings --user")
    u="$3"; op="$4"; ns="$5"; k="$6"
    if [ "$op" = get ]; then awk -v p="$u $ns $k=" 'index($0,p)==1{print substr($0,length(p)+1)}' "$D/settings" 2>/dev/null
    else deny "$k" && exit 1; noop "$k" && exit 0; grep -v "^$u $ns $k=" "$D/settings" > "$D/s.new" 2>/dev/null; echo "$u $ns $k=$7" >> "$D/s.new"; mv "$D/s.new" "$D/settings"; fi;;
  "cmd role")
    [ "$5" != 10 ] || { touch "$D/work-role-call"; exit 97; }
    if [ "$3" = get-role-holders ]; then awk -v u="$5" -v r="$6" '$1==u && $2==r {print $3}' "$D/roles" 2>/dev/null
    elif [ "$6 $7" = "android.app.role.BROWSER app.vanadium.browser" ] && [ -f "$D/vanadium-disabled" ]; then exit 1
    else deny home || echo "$5 $6 $7" >> "$D/roles"; fi;;
  "ime list") echo "helium314.keyboard/.LatinIME";;
  "ime enable") :;;
  "ime set") deny ime && exit 1; noop ime && exit 0; echo "$4 secure default_input_method=$5" >> "$D/settings";;
  "cmd uimode"|"am force-stop"|"am start-user") :;;
  *) echo "fake adb: unexpected: $*" >&2; exit 97;;
esac
FAKE
chmod +x "$tmp/bin/adb"

export ADB="$tmp/bin/adb" ADB_SERIAL="$dev" FAKE="$tmp/dev" CONFIG_DIR="$tmp/config" DRY_RUN=0
fresh() {
  rm -rf "${tmp:?}/dev" "${CONFIG_DIR:?}" "$root/.provision-state/pending/$dev"; mkdir -p "$tmp/dev" "$CONFIG_DIR"
  echo '{"profiles": [{"key": "home", "label": "Home", "create": false, "user_id": 0}]}' > "$CONFIG_DIR/profiles.json"
  echo '{"features": {}}' > "$CONFIG_DIR/features.json"
  cat > "$CONFIG_DIR/theming.json" <<'JSON'
{"launcher": "andashi-home", "launchers": {"andashi-home": {"pkg": "org.andashi.home"}},
 "keyboard_pkg": "helium314.keyboard", "global": {"window_animation_scale": "0.7"},
 "all_profiles": {"night": "2"}, "per_profile": {"home": {}}}
JSON
  # A theme that is owed from an earlier run.
  mkdir -p "$root/.provision-state/pending"; echo "home theme" > "$root/.provision-state/pending/$dev"
}
run() { "$root/provision/40-theming.sh" > "$tmp/out" 2>&1; }
owed() { grep -qx "home theme" "$root/.provision-state/pending/$dev" 2>/dev/null; }

fresh; run
t "everything took: success, and the owed theme is cleared" '[ $? = 0 ] && ! owed'
fresh; FAKE_DENY=ui_night_mode run
t "a setting refused: the step fails, naming the zone"      '[ $? != 0 ] && grep -q "theming did not fully take in: Home" "$tmp/out"'
t "... and the theme stays owed"                            'owed'
fresh; FAKE_DENY=home run
t "the HOME role refused: fails, stays owed"                '[ $? != 0 ] && owed && grep -q "HOME role could not be set" "$tmp/out"'
fresh; FAKE_DENY=ime run
t "the keyboard refused: fails, stays owed"                 '[ $? != 0 ] && owed && grep -q "IME could not be set" "$tmp/out"'
fresh; FAKE_DENY=window_animation_scale run
t "a device-wide setting refused: fails, named as such"     '[ $? != 0 ] && grep -q "device-wide animation scales" "$tmp/out"'
t "... and every zone keeps its theme owed, so the next apply retries it" 'owed'

fresh; FAKE_NOOP=ui_night_mode run
t "a setting that exits 0 and does not take: fails, stays owed" '[ $? != 0 ] && owed && grep -q "ui_night_mode reads" "$tmp/out"'
fresh; FAKE_NOOP=ime run
t "a keyboard that exits 0 and does not take: fails, stays owed" '[ $? != 0 ] && owed && grep -q "does not read back" "$tmp/out"'

browser_none() {
  jq '.profiles[0].browser = "none"' "$CONFIG_DIR/profiles.json" > "$tmp/profiles.json"
  mv "$tmp/profiles.json" "$CONFIG_DIR/profiles.json"
}

fresh; browser_none; run
t "browser none disables Vanadium and reads back no HTTPS handler" '[ $? = 0 ] && [ -f "$FAKE/vanadium-disabled" ] && grep -q "HTTPS links have no handler" "$tmp/out"'
run
t "... a second run does not disable it again" '[ $? = 0 ] && [ "$(wc -l < "$FAKE/browser-actions")" = 1 ]'
fresh; browser_none; FAKE_NOOP=browser run
t "a disable that exits zero without taking leaves the zone pending" '[ $? != 0 ] && owed && grep -q "Vanadium is still enabled" "$tmp/out"'
fresh; browser_none; touch "$FAKE/other-browser"; run
t "a different HTTPS handler leaves the zone pending" '[ $? != 0 ] && owed && grep -q "org.example.other/.BrowserActivity" "$tmp/out"'
fresh; browser_none; FAKE_DENY=resolve run
t "a failed resolver read leaves the zone pending" '[ $? != 0 ] && owed && grep -q "could not read HTTPS link resolution" "$tmp/out"'
fresh; browser_none; FAKE_NOOP=resolve run
t "empty resolver output leaves the zone pending" '[ $? != 0 ] && owed && grep -q "HTTPS link resolves to <empty>" "$tmp/out"'
fresh; browser_none; DRY_RUN=1 run
t "dry run leaves Vanadium alone" '[ $? = 0 ] && [ ! -e "$FAKE/vanadium-disabled" ]'

fresh; touch "$FAKE/vanadium-disabled"
jq '.profiles[0].browser = "app.vanadium.browser"' "$CONFIG_DIR/profiles.json" > "$tmp/profiles.json"
mv "$tmp/profiles.json" "$CONFIG_DIR/profiles.json"
run
t "a named Vanadium browser can be restored after browser none" '[ $? = 0 ] && [ ! -e "$FAKE/vanadium-disabled" ] && grep -q "links resolve to it" "$tmp/out"'
run
t "... an already enabled named browser does not get enabled twice" '[ $? = 0 ] && [ "$(grep -c "^enable$" "$FAKE/browser-actions")" = 1 ]'

managed_work() {
  jq '.profiles += [{key:"work",label:"Work",type:"managed",create:false,user_id:10}]' \
    "$CONFIG_DIR/profiles.json" > "$tmp/profiles.json"
  mv "$tmp/profiles.json" "$CONFIG_DIR/profiles.json"
  printf '%s\n' '{"apps":[{"pkg":"helium314.keyboard","profiles":["home","work"],"feature":"keyboard"}]}' > "$CONFIG_DIR/apps.json"
  printf '%s\n' '{"features":{"keyboard":{"enabled":true}}}' > "$CONFIG_DIR/features.json"
  printf '%s\n' 'work theme' >> "$root/.provision-state/pending/$dev"
}
work_owed() { grep -Fxq 'work theme' "$root/.provision-state/pending/$dev" 2>/dev/null; }

fresh; managed_work; ZONES=work run
t "managed Work gets its own default IME and makes no role calls" \
  '[ $? = 0 ] && grep -Fxq "10 secure default_input_method=helium314.keyboard/.LatinIME" "$FAKE/settings" && ! work_owed && [ ! -e "$FAKE/work-role-call" ]'
fresh; managed_work; ZONES=work FAKE_NOOP=ime run
t "managed Work keeps theme pending when the IME does not read back" \
  '[ $? != 0 ] && work_owed && grep -q "does not read back" "$tmp/out"'
fresh; managed_work
printf '%s\n' '{"features":{"keyboard":{"enabled":false}}}' > "$CONFIG_DIR/features.json"
ZONES=work run
t "managed Work keeps the current IME when the catalog feature is off" \
  '[ $? = 0 ] && ! work_owed && ! grep -q default_input_method "$FAKE/settings"'

printf '\n  %d ok, %d failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
