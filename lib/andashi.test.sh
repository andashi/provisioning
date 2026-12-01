#!/usr/bin/env bash
# Cases for the decisions in lib/andashi.sh: which steps a change needs, and
# what `apply` does with a zone whose launcher both sides may have touched.
# The expensive mistakes are the quiet ones - a change mapped to no step is a
# change that never reaches the phone, and a conflict read as a push is an
# edit on the phone overwritten without a word.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/andashi.sh"
pass=0; fail=0
t() {   # $1=name $2=got $3=expected
  if [ "$2" = "$3" ]; then printf '  ok    %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s: expected "%s", got "%s"\n' "$1" "$3" "$2"; fail=$((fail+1)); fi
}
j() { tr '\n' ' ' | sed 's/ $//'; }

echo "steps for sections"
t "a launcher change is one step"          "$(steps_for_sections launcher | j)" "45-launcher-config"
t "a theme change: palette, then launcher" "$(steps_for_sections theme | j)"    "40-theming 45-launcher-config"
t "chain order, whatever the input order"  "$(steps_for_sections launcher settings | j)" "30-settings 45-launcher-config"
t "an updater change is one step"        "$(steps_for_sections updater | j)" "50-updater-config"
t "after the launcher, before the manual" "$(steps_for_sections manual updater launcher | j)" "45-launcher-config 50-updater-config 90-manual"
t "each step once"                         "$(steps_for_sections theme launcher | j)" "40-theming 45-launcher-config"
t "apps start zones, so finalize follows"  "$(steps_for_sections apps | j)" "10-apps 20-permissions 45-launcher-config 46-keyboard-settings 90-manual 99-finalize"
t "permissions start zones too"            "$(steps_for_sections permissions | j)" "20-permissions 99-finalize"
t "settings start nothing: no finalize"    "$(steps_for_sections settings | j)" "30-settings"
steps_for_sections themes >/dev/null 2>&1; t "an unknown section refuses" "$?" "1"

t "keyboard settings run independently" "$(steps_for_sections keyboard | j)" "46-keyboard-settings"
t "a keyboard catalog change reaches its own step" "$(changed_sections 'keyboard.json old' 'keyboard.json new' | j)" "keyboard"

t "offline model changes schedule staging and the manual" "$(steps_for_sections models | j)" "47-offline-models 90-manual"
t "a model pin change reaches provisioning" "$(changed_sections 'models.json old' 'models.json new' | j)" "models"

echo "changed sections"
old=$'profiles.json p1\napps.json a1\nsettings.json s1\ntheming.json t1\nfeatures.json f1\nupdater.json u1\nwallpapers w1'
t "nothing changed"                   "$(changed_sections "$old" "$old" | j)" ""
t "theming.json: theme and launcher"  "$(changed_sections "$old" "${old/t1/t2}" | j)" "theme launcher"
t "new bytes under an old image name" "$(changed_sections "$old" "${old/w1/w2}" | j)" "launcher"
t "apps.json"                         "$(changed_sections "$old" "${old/a1/a2}" | j)" "apps permissions launcher manual"
t "profiles.json is everything"       "$(changed_sections "$old" "${old/p1/p2}" | j)" "profiles apps permissions settings vpn theme launcher keyboard models updater manual"
t "never applied is everything"       "$(changed_sections "" "$old" | j)" "profiles apps permissions settings vpn theme launcher keyboard models updater manual"
t "the zone's updater config"           "$(changed_sections "$old" "${old/u1/u2}" | j)" "updater"
t "a record from before the updater: owes it" "$(changed_sections "${old/$'\nupdater.json u1'/}" "$old" | j)" "updater"
t "an input the record lacks counts"  "$(changed_sections "${old/$'\nwallpapers w1'/}" "$old" | j)" "launcher"

echo "keyboard settings snapshots"
keyboard_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
keyboard_tmp="$(mktemp -d)"
# shellcheck disable=SC2034
(
  REPO_ROOT="$keyboard_root" STATE_DIR="$keyboard_tmp/state" APKS_DIR="$keyboard_root/apks"
  CONFIG_DIR="$keyboard_tmp/config"
  cp -r "$keyboard_root/config" "$CONFIG_DIR"
  k_hash() { zone_snapshot "$1" | awk '$1 == "keyboard.json" {print $2}'; }
  before_home="$(k_hash home)"
  before_lab="$(k_hash lab)"
  printf '%s\n' '{"per_profile":{"lab":{"split":{"folded":true}}}}' > "$CONFIG_DIR/keyboard.json"
  after_home="$(k_hash home)"
  after_lab="$(k_hash lab)"
  printf '%s|%s\n' "$([ "$before_home" = "$after_home" ] && echo same)" \
    "$(changed_sections "keyboard.json $before_lab" "keyboard.json $after_lab" | j)"
) > "$keyboard_tmp/result" 2>&1
t "a Lab override moves only Lab's snapshot" "$(cat "$keyboard_tmp/result")" "same|keyboard"
rm -rf "$keyboard_tmp"

echo "the updater's snapshot follows the catalog, not the last regenerate"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ut="$(mktemp -d)"
# Read by zone_snapshot and updater_generated_dir in this subshell.
# shellcheck disable=SC2034
( REPO_ROOT="$root" STATE_DIR="$ut/state" APKS_DIR="$root/apks" CONFIG_DIR="$ut/config"
  cp -r "$root/config" "$CONFIG_DIR"
  before="$(zone_snapshot home | awk '$1 == "updater.json" {print $2}')"
  # A hand edit: take a lock-covered app out of Home, without regenerating.
  jq '(.apps[] | select(.pkg == "at.bitfire.davdroid") | .profiles) -= ["home"]' "$CONFIG_DIR/apps.json" > "$ut/a" && mv "$ut/a" "$CONFIG_DIR/apps.json"
  after="$(zone_snapshot home | awk '$1 == "updater.json" {print $2}')"
  stale="$(cmp -s "$CONFIG_DIR/updater/home.json" "$root/config/updater/home.json" && echo untouched)"
  printf '%s|%s|%s|%s\n' "$([ -n "$before" ] && [ "$before" != "$after" ] && echo changed || echo same)" "$stale" \
    "$(changed_sections "updater.json $before" "updater.json $after" | tr '\n' ' ')" \
    "$(find "$STATE_DIR/updater-gen" -mindepth 1 -maxdepth 1 | wc -l)"
) > "$ut/res" 2>&1
IFS='|' read -r moved stale secs kept < "$ut/res"
t "a hand-edited apps.json moves the updater hash" "$moved" "changed"
t "... though config/updater was not regenerated"  "$stale" "untouched"
t "... and schedules the updater section"          "$secs" "updater "
t "only the generation of the current catalog is kept" "$kept" "1"

rm -rf "$ut"
ut="$(mktemp -d)"
# shellcheck disable=SC2034
( REPO_ROOT="$root" STATE_DIR="$ut/state" CONFIG_DIR="$root/config" APKS_DIR="$ut/apks"
  mkdir -p "$ut/apks"; cp -r "$root/apks/certs" "$ut/apks/certs"
  a="$(updater_generated_dir)"
  # A pin file explicitly: ls sorts by locale, and under C the first entry
  # is PROVENANCE.tsv, whose name is no input (found when CI disagreed).
  for c in "$ut/apks/certs"/*.cert; do break; done; c="${c##*/}"
  mv "$ut/apks/certs/$c" "$ut/apks/certs/renamed.$c"
  b="$(updater_generated_dir)"
  [ "$a" != "$b" ] && echo differs || echo same ) > "$ut/res" 2>&1
t "a pin renamed, its bytes unchanged: a new generation, not the cached one" "$(cat "$ut/res")" "differs"
rm -rf "$ut"

echo "reconcile"
t "nothing changed"                   "$(reconcile_plan a a a)" none
t "host changed"                      "$(reconcile_plan b a a)" push
t "device changed"                    "$(reconcile_plan a a c)" adopt
t "both changed"                      "$(reconcile_plan b a c)" conflict
t "both changed to the same thing"    "$(reconcile_plan b a b)" none
t "no record: nothing to protect"     "$(reconcile_plan b "" c)" first
t "device silent is not agreement"    "$(reconcile_plan a a "")" unknown

echo "apps drift"
d() { apps_drift "$1" "$2" "$3" "$4" "$5" | tr '\n' ';'; }
t "in sync"                                "$(d "a b" "a b" "a b x" "a b" "a b")" "missing=;remove=;foreign=;"
t "an installable app not installed"       "$(d "a b" "a b" "a" "a" "a")" "missing=b;remove=;foreign=;"
t "a Play app not installed is not missing" "$(d "a p" "a" "a" "a" "a")" "missing=;remove=;foreign=;"
t "taken out of the catalog: remove"       "$(d "a" "a" "a t" "a t" "a t")" "missing=;remove=t;foreign=;"
t "... unless it is already gone"          "$(d "a" "a" "a" "a" "a t")" "missing=;remove=;foreign=;"
t "installed by hand: foreign, not remove" "$(d "a" "a" "a h" "a h" "a")" "missing=;remove=;foreign=h;"
t "sandboxed Play itself is not foreign"   "$(apps_drift "a" "a" "a com.google.android.gms com.android.vending" "a com.google.android.gms com.android.vending" "a" " com.google.android.gms com.android.vending " | tr '\n' ';')" "missing=;remove=;foreign=;"
t "a work profile's owner is not foreign"  "$(apps_drift "a" "a" "a net.typeblog.shelter" "a net.typeblog.shelter" "a" " net.typeblog.shelter " | tr '\n' ';')" "missing=;remove=;foreign=;"
t "... but without that list it would be"  "$(d "a" "a" "a net.typeblog.shelter" "a net.typeblog.shelter" "a")" "missing=;remove=;foreign=net.typeblog.shelter;"
t "no record: nothing is ever removed"     "$(d "a" "a" "a t" "a t" "")" "missing=;remove=;foreign=t;"

printf '\n  %d ok, %d failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
