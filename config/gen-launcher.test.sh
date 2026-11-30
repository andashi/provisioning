#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
cp apps.json profiles.json features.json "$fixture/"

jq '.all_profiles.gestures = {swipeDown: "quick-settings", swipeUp: "search"}
    | .per_profile.cloud.gestures.swipeDown = "none"' theming.json > "$fixture/theming.json"
CONFIG_DIR="$fixture" OUT_DIR="$fixture/with-gestures" ./gen-launcher.sh >/dev/null
jq -e '.gestures == {swipeDown: "quick-settings", swipeUp: "search"}' \
  "$fixture/with-gestures/home.json" >/dev/null
jq -e '.gestures == {swipeDown: "none", swipeUp: "search"}' \
  "$fixture/with-gestures/cloud.json" >/dev/null

jq 'del(.all_profiles.gestures) | del(.per_profile[].gestures)' theming.json > "$fixture/theming.json"
CONFIG_DIR="$fixture" OUT_DIR="$fixture/without-gestures" ./gen-launcher.sh >/dev/null
jq -e 'has("gestures") | not' "$fixture/without-gestures/home.json" >/dev/null
