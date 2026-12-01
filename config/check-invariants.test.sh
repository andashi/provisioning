#!/usr/bin/env bash
# Cases for check-invariants.sh: the real catalog passes, and each rule fails
# on the smallest edit that breaks it. A rule without a case where it must fail
# is a guess about what it catches.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
fresh() { cp profiles.json apps.json "$tmp/"; }
t() {   # $1=name $2=expected fragment ("" = must pass)
  local out rc
  out="$(CONFIG_DIR="$tmp" ./check-invariants.sh 2>&1)"; rc=$?
  if [ -z "$2" ]; then
    if [ "$rc" = 0 ]; then printf '  ok    %s\n' "$1"; pass=$((pass+1))
    else printf '  FAIL  %s\n        expected a pass, got: %s\n' "$1" "$out"; fail=$((fail+1)); fi
  elif [ "$rc" != 0 ] && printf '%s' "$out" | grep -qF "$2"; then printf '  ok    %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s\n        expected [%s], rc=%s, got: %s\n' "$1" "$2" "$rc" "$out"; fail=$((fail+1)); fi
}
edit() { jq "$2" "$tmp/$1" > "$tmp/$1.new" && mv "$tmp/$1.new" "$tmp/$1"; }

fresh; t "the real catalog passes" ""

# The real catalog carries the updater; each case edits that entry.
upd='(.apps[] | select(.role == "updater"))'
fresh; edit apps.json "del($upd)"
t "a catalog without an updater passes" ""
fresh; edit apps.json ".apps += [$upd | .pkg = \"org.other.updater\" | .id = \"u2\"]"
t "two updaters" "more than one app with role updater"
fresh; edit apps.json "$upd.source = \"manual\""
t "an updater the lock cannot carry" "which the lock does not cover"
fresh; edit apps.json "$upd.profiles -= [\"anon\"]"
t "a zone with lock-covered apps but no updater" "anon holds"

fresh; edit apps.json '(.apps[] | select(.source == "play-sandboxed") | .profiles) |= . + ["anon"]'
t "a Play app placed in Anon" "which has no Play"
fresh; edit apps.json '(.apps[] | select(.source == "play-sandboxed") | .profiles) |= . + ["home"]'
t "a Play app placed in Home" "is in home"
fresh; edit profiles.json '(.profiles[] | select(.key == "lab") | .play) = "none"'
t "a zone declared Play-free that holds Play apps" ""   # lab holds no Play app in the template
fresh; edit apps.json '(.apps[] | select(.source == "play-sandboxed") | .profiles) |= . + ["lab"]'
       edit profiles.json '(.profiles[] | select(.key == "lab") | .play) = "none"'
t "... and one that does" "is in lab"

fresh; edit profiles.json '(.profiles[] | select(.key == "ops") | .runtime) = "always"'
t "a second always-on zone" "more than one zone besides Home runs always: cloud, ops"
fresh; t "Home and its managed profile do not count" ""
fresh; edit profiles.json '(.profiles[] | select(.key == "cloud") | .runtime) = "on-demand"'
t "no always-on zone besides Home is fine" ""

fresh; edit apps.json '(.apps[] | select(.id == "heliboard") | .perms.grant) = ["android.permission.INTERNET"]'
t "net: false with an INTERNET grant" "HeliBoard is net: false and grants INTERNET"

fresh; edit apps.json '.apps += [.apps[0] | .id = "copy"]'
t "a package twice" "packages in the catalog more than once"
fresh; edit apps.json '(.apps[] | select(.needs? == "tailnet") | .profiles) |= . + ["anon"]'
t "a tailnet app in a zone without Tailscale" "is in anon, whose VPN slot is"
fresh; edit profiles.json 'del(.profiles[] | select(.vpn == "orbot") | .browser)'
t "an Orbot zone must name its browser policy" "Anon: Orbot requires browser org.torproject.torbrowser or none"
fresh; edit profiles.json '(.profiles[] | select(.key == "lab")) |= (.vpn = "orbot" | .browser = "app.vanadium.browser")'
t "any Orbot zone rejects a clearnet browser" "Lab: Orbot requires browser org.torproject.torbrowser or none"
fresh; edit profiles.json '(.profiles[] | select(.vpn == "orbot") | .browser) = "none"'
t "an Orbot zone may explicitly have no browser" ""
fresh; edit profiles.json '(.profiles[] | select(.vpn == "orbot") | .browser) = "org.torproject.torbrowser"'
t "an Orbot zone may name Tor Browser when placed there" ""
edit apps.json '(.apps[] | select(.pkg == "org.torproject.torbrowser") | .profiles) -= ["anon"]'
t "Tor Browser taken out of Anon while named" "Anon: browser org.torproject.torbrowser is not placed in this zone"

fresh; edit profiles.json '(.profiles[] | select(.key == "home") | .vpn_lockdown_allow) = "org.torproject.torbrowser"'
t "the exception is forbidden outside Orbot lockdown" "Home: VPN lockdown exception is only for Tor Browser in an Orbot lockdown zone"
fresh; edit profiles.json '(.profiles[] | select(.key == "anon") | .vpn_lockdown_allow) = "org.torproject.torbrowser,app.vanadium.browser"'
t "a second package cannot be added to the exception" "Anon: VPN lockdown exception is only for Tor Browser in an Orbot lockdown zone"
fresh; edit profiles.json '(.profiles[] | select(.key == "anon") | .vpn_lockdown_allow) = ["org.torproject.torbrowser"]'
t "the exception must be a single package string" "Anon: VPN lockdown exception is only for Tor Browser in an Orbot lockdown zone"
fresh; edit profiles.json '(.profiles[] | select(.key == "anon")) |= (.vpn_lockdown = false | .vpn_lockdown_allow = "org.torproject.torbrowser")'
t "the exception requires lockdown" "Anon: VPN lockdown exception is only for Tor Browser in an Orbot lockdown zone"
fresh; edit profiles.json '(.profiles[] | select(.key == "anon")) |= (.vpn_pkg = "com.celzero.bravedns" | .vpn_lockdown_allow = "org.torproject.torbrowser")'
t "naming the Orbot slot is insufficient with a different VPN package" "Anon: VPN lockdown exception is only for Tor Browser in an Orbot lockdown zone"
fresh; edit profiles.json '(.profiles[] | select(.key == "anon") | .vpn_lockdown_allow) = "org.torproject.torbrowser"'
t "Tor Browser can be exempt while Anon has no default browser" ""
edit apps.json '(.apps[] | select(.pkg == "org.torproject.torbrowser") | .profiles) -= ["anon"]'
t "the exception must reference a package provisioned in the zone" "Anon: Tor Browser has a VPN lockdown exception but is not placed in this zone"

printf '\n  %d ok, %d failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
