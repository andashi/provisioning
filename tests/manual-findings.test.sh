#!/usr/bin/env bash
# Provision the declared grants against a fake package manager and generate the
# device checklist in a throwaway copy. Neither proof needs a connected phone.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0
check() {
  local label="$1"; shift
  if "$@"; then printf 'ok: %s\n' "$label"
  else printf 'FAIL: %s\n' "$label" >&2; failed=1; fi
}
lacks() { ! grep -Ei -- "$1" "$2"; }

mkdir -p "$tmp/repo/lib" "$tmp/repo/provision" "$tmp/dev/pkg" "$tmp/dev/appops" "$tmp/dev/grants"
cp "$root/lib/"{common,offline-models}.sh "$tmp/repo/lib/"
cp "$root/provision/90-manual.sh" "$tmp/repo/provision/"
CONFIG_DIR="$root/config" "$tmp/repo/provision/90-manual.sh" >/dev/null
manual="$tmp/repo/MANUAL.md"
check 'manual explains that Orbot excludes Tor Browser' grep -Fq 'Orbot excludes Tor Browser' "$manual"
check 'manual covers the single Android lockdown exception' grep -Fq 'Tor Browser is the sole app exception' "$manual"
check 'manual does not direct Tor-over-Tor' lacks 'Keep Tor Browser inside Orbot|Tor-over-Tor is intentional' "$manual"
check 'manual points to the staged models' grep -Fq 'Downloads/models' "$manual"
check 'manual does not ask for a temporary Internet grant' lacks 'pm grant .*android.permission.INTERNET|grant INTERNET, set up' "$manual"
check 'install Play Services and Play Store together' grep -Fq 'Google Play services and Google Play Store' "$manual"
check 'existing GSF is retained, with no separate install for a fresh setup' grep -Fq 'Keep Google Services Framework on older installs that already have it' "$manual"
check 'background toggle uses the owner settings' grep -Fq 'From Home (Owner), open Settings' "$manual"
check 'fresh secondary profiles allow background operation by default' grep -Fq 'Fresh secondary users allow background operation by default' "$manual"
check 'owner shell cannot change the base restriction' grep -Fq 'ADB shell does not have MANAGE_USERS' "$manual"

# The real profiles resolve new users by their labels. The fake package manager
# uses labels U<id>; adapt only the profile IDs in our temporary catalog.
cp -r "$root/config" "$tmp/config"
jq '(.profiles[] | select(.key == "cloud")) |= (.create=false | .user_id=11)
  | (.profiles[] | select(.key == "anon")) |= (.create=false | .user_id=15)' \
  "$root/config/profiles.json" > "$tmp/config/profiles.json"
printf '0\n11\n15\n' > "$tmp/dev/users"
touch "$tmp/dev/log"
install_fixture() {
  local package="$1"; shift
  mkdir "$tmp/dev/pkg/$package"
  printf '%s\n' "$@" > "$tmp/dev/pkg/$package/users"
  printf '1\n' > "$tmp/dev/pkg/$package/vc"
}
provision_permissions() {
  FAKE_DEV="$tmp/dev" ADB="$root/tests/fixtures/fake-pm" ADB_SERIAL=fake-manual-findings \
    ZONES=home,cloud,anon CONFIG_DIR="$tmp/config" "$root/provision/20-permissions.sh" > "$tmp/permission-output" 2>&1
}
install_fixture app.accrescent.client 0 11
install_fixture org.torproject.android 15
provision_permissions
check 'Orbot gets its notification grant in Anon' grep -Fxq 'org.torproject.android android.permission.POST_NOTIFICATIONS' "$tmp/dev/grants/15"
check 'Accrescent can request installs in Home' grep -Fxq 'app.accrescent.client REQUEST_INSTALL_PACKAGES allow' "$tmp/dev/appops/0"
check 'Accrescent install-source grant is scoped to Home' lacks 'appops set --user 11 app.accrescent.client REQUEST_INSTALL_PACKAGES' "$tmp/dev/log"
jq '(.apps[] | select(.id == "accrescent") | .appops.WAKE_LOCK) = "allow"' \
  "$tmp/config/apps.json" > "$tmp/apps.json"
mv "$tmp/apps.json" "$tmp/config/apps.json"
provision_permissions
check 'existing unscoped AppOps still apply in Home' grep -Fxq 'app.accrescent.client WAKE_LOCK allow' "$tmp/dev/appops/0"
check 'existing unscoped AppOps also apply in Cloud' grep -Fxq 'app.accrescent.client WAKE_LOCK allow' "$tmp/dev/appops/11"
check 'an already allowed install-source AppOp is not set twice' test "$(grep -Fc 'appops set --user 0 app.accrescent.client REQUEST_INSTALL_PACKAGES allow' "$tmp/dev/log")" -eq 1
mkdir "$tmp/dev/uid-appops"
printf '%s\n' 'app.accrescent.client REQUEST_INSTALL_PACKAGES ignore' > "$tmp/dev/uid-appops/0"
rm "$tmp/dev/appops/11"
rc=0; provision_permissions || rc=$?
check 'UID denial overrides package allow and fails provisioning' test "$rc" -eq 1
check 'UID denial is reported as a read-back mismatch' grep -Fq 'REQUEST_INSTALL_PACKAGES did not read back as allow' "$tmp/permission-output"
check 'an AppOp failure still lets the next zone converge' grep -Fxq 'app.accrescent.client WAKE_LOCK allow' "$tmp/dev/appops/11"

printf '%s\n' 'app.accrescent.client REQUEST_INSTALL_PACKAGES allow' > "$tmp/dev/uid-appops/0"
printf '%s\n' 'app.accrescent.client REQUEST_INSTALL_PACKAGES ignore' >> "$tmp/dev/appops/0"
rc=0; FAKE_APPOP_SET_FAIL=REQUEST_INSTALL_PACKAGES provision_permissions || rc=$?
check 'UID allow overrides package denial without writing' test "$rc" -eq 0
check 'UID allow is reported as already set' lacks 'REQUEST_INSTALL_PACKAGES failed' "$tmp/permission-output"

rm "$tmp/dev/uid-appops/0"
rc=0; FAKE_APPOP_SET_FAIL=REQUEST_INSTALL_PACKAGES provision_permissions || rc=$?
check 'a rejected package AppOp write fails provisioning' test "$rc" -eq 1
check 'a rejected AppOp write is reported' grep -Fq 'REQUEST_INSTALL_PACKAGES failed' "$tmp/permission-output"
rc=0; DRY_RUN=1 FAKE_APPOP_SET_FAIL=REQUEST_INSTALL_PACKAGES provision_permissions || rc=$?
check 'an AppOp dry run still succeeds' test "$rc" -eq 0
[ "$failed" = 0 ]
