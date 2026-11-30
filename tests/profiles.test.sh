#!/usr/bin/env bash
# Run the real profile step with the same owner and restriction fields as Android.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0
owner=net.typeblog.shelter/.receivers.ShelterDeviceAdminReceiver
mkdir "$tmp/bin"
cat > "$tmp/bin/adb" <<'FAKE'
#!/usr/bin/env bash
set -eu
d="$FAKE_DEVICE"
if [ "$1" = -s ]; then shift 2; fi
if [ "$1" = devices ]; then printf 'List of devices attached\nfake\tdevice\n'; exit; fi
[ "$1" = shell ] || exit 97
shift
printf '%s\n' "$*" >> "$d/calls"
case "$*" in
  'pm list packages') echo package:app.grapheneos.apps;;
  'dumpsys package permission android.permission.INTERNET') echo 'prot=dangerous';;
  'getprop ro.build.version.security_patch') echo 2026-09-05;;
  'getprop ro.modversion') :;;
  'pm list users')
    printf 'Users:\n\tUserInfo{0:Owner:c13} running\n'
    if [ -f "$d/work" ]; then
      printf '\tUserInfo{10:Work:1030}'
      if [ -f "$d/running" ]; then printf ' running'; fi
      printf '\n'
    fi;;
  'pm create-user --profileOf 0 --user-type android.os.usertype.profile.MANAGED Work')
    touch "$d/work"
    echo 'Success: created user id 10';;
  'pm list packages --user '*net.typeblog.shelter) echo package:net.typeblog.shelter;;
  'dpm set-profile-owner --user 10 net.typeblog.shelter/.receivers.ShelterDeviceAdminReceiver')
    printf '%s\n' net.typeblog.shelter/.receivers.ShelterDeviceAdminReceiver > "$d/owner"
    touch "$d/restricted";;
  'dpm list-owners')
    if [ -f "$d/owner" ]; then
      printf 'User 10: admin=%s,ManagedProfileOwner(parentUserId=0)\n' "$(cat "$d/owner")"
    fi;;
  'am start-user -w 10') touch "$d/running";;
  'am start --user 10 -n net.typeblog.shelter/.ui.DummyActivity -a net.typeblog.shelter.action.FINALIZE_PROVISION')
    [ -f "$d/running" ] && [ -f "$d/owner" ] || exit 97
    echo 'Starting: Intent'
    touch "$d/launched"
    if [ ! -f "$d/noop" ]; then mv "$d/restricted" "$d/finalized"; fi;;
  'dumpsys user'|'dumpsys -t 2 user')
    if [ -f "$d/unreadable" ]; then exit 1; fi
    printf '  UserInfo{10:Work:1030} serialNo=10\n    Restrictions:\n      no_wallpaper\n'
    if [ -f "$d/incomplete" ]; then exit 0; fi
    printf '    Effective restrictions:\n'
    if [ -f "$d/launched" ] && [ -f "$d/null-after-launch" ]; then
      printf '      null\n'
    elif [ -f "$d/launched" ] && [ -f "$d/timeout-after-launch" ]; then
      printf "%s\n\n*** SERVICE 'user' DUMP TIMEOUT (2000ms) EXPIRED ***\n" '      no_wallpaper'
      exit 0
    elif [ -f "$d/none" ]; then
      printf '      none\n'
    else
      printf '      no_wallpaper\n'
      if [ -f "$d/restricted" ]; then echo '      no_install_unknown_sources'; fi
    fi
    printf '    UserProperties:\n  UserInfo{11:Other:1030} serialNo=11\n    Effective restrictions:\n      no_install_unknown_sources\n'
    printf '  Default restrictions by user type:\n    no_install_unknown_sources\n';;
  *) printf 'Unexpected fake adb command: %s\n' "$*" >&2; exit 97;;
esac
FAKE
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin/"{adb,sleep}

fresh() {
  device="$tmp/$1"
  mkdir "$device"
}
existing() {
  touch "$device/work" "$device/running" "$device/restricted"
  printf '%s\n' "$owner" > "$device/owner"
}
run() {
  rc=0
  FAKE_DEVICE="$device" PATH="$tmp/bin:$PATH" ADB="$tmp/bin/adb" ADB_SERIAL=fake-profiles \
    ZONES=work DRY_RUN="${1:-0}" "$root/provision/00-profiles.sh" > "$device/output" 2>&1 || rc=$?
}
check() {
  local label="$1"; shift
  if "$@"; then printf 'ok: %s\n' "$label"
  else printf 'FAIL: %s\n' "$label"; cat "$device/output"; failed=1; fi
}
no_launch() { ! grep -Fq 'FINALIZE_PROVISION' "$device/calls"; }

fresh new
run
check 'fresh work profile succeeds' test "$rc" -eq 0
check 'fresh work profile is finalized after owner assignment and start' test -f "$device/finalized"
run
check 'rerun does not finalize the already converged profile again' test "$(grep -c FINALIZE_PROVISION "$device/calls")" -eq 1

fresh existing
existing
run
check 'existing restricted Shelter profile is repaired' test -f "$device/finalized"

fresh noop
existing
touch "$device/noop"
run
check 'an acknowledged launch with unchanged policy fails the step' test "$rc" -eq 1
check 'the test reached the acknowledged launch' grep -q FINALIZE_PROVISION "$device/calls"

fresh unreadable
existing
touch "$device/unreadable"
run
check 'a failed device read cannot pass as a cleared restriction' test "$rc" -eq 1
check 'no activity runs against unreadable policy' no_launch

fresh incomplete
existing
touch "$device/incomplete"
run
check 'an incomplete dump cannot pass as a cleared restriction' test "$rc" -eq 1
check 'no activity runs against an incomplete dump' no_launch

for failure in null-after-launch timeout-after-launch; do
  fresh "$failure"
  existing
  touch "$device/noop" "$device/$failure"
  run
  check "$failure cannot verify a launch" test "$rc" -eq 1
  check "$failure reached the launch" grep -q FINALIZE_PROVISION "$device/calls"
done

fresh none
existing
touch "$device/none"
run
check 'an explicit empty policy is readable and converged' test "$rc" -eq 0
check 'an explicit empty policy skips the activity' no_launch

fresh mismatch
existing
printf '%s\n' 'example.other/.Admin' > "$device/owner"
run
check 'an unexpected owner fails the step' test "$rc" -eq 1
check 'no activity runs under an unexpected owner' no_launch

fresh dry
existing
run 1
check 'dry run shows the intended finalization' grep -q 'dry-run.*FINALIZE_PROVISION' "$device/output"
check 'dry run sends no activity launch' no_launch
check 'dry run leaves the policy alone' test -f "$device/restricted"
exit "$failed"
