#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

eval "$(sed -n '/^gen_profile()/,/^}/p' gen-launcher.sh)"
CONFIG_DIR="$(mktemp -d)"
trap 'rm -rf "$CONFIG_DIR"' EXIT
export GEN_LAUNCHER_KEY=andashi-home
cp apps.json "$CONFIG_DIR/"

jq '.all_profiles.gestures = {swipeDown: "quick-settings", swipeUp: "search"}
    | .per_profile.cloud.gestures.swipeDown = "none"' theming.json > "$CONFIG_DIR/theming.json"
gen_profile home | jq -e '.gestures == {swipeDown: "quick-settings", swipeUp: "search"}' >/dev/null
gen_profile cloud | jq -e '.gestures == {swipeDown: "none", swipeUp: "search"}' >/dev/null

jq 'del(.all_profiles.gestures) | del(.per_profile[].gestures)' theming.json > "$CONFIG_DIR/theming.json"
gen_profile home | jq -e 'has("gestures") | not' >/dev/null
