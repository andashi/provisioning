#!/usr/bin/env bash
# Catalog values and preference read-back for Andashi Keyboard.

keyboard_settings_for_zone() {   # $1=zone (empty validates the whole catalog)
  local file="$CONFIG_DIR/keyboard.json"
  if [ ! -e "$file" ]; then
    printf '{}\n'
    return 0
  fi
  jq -csSe --arg zone "$1" --slurpfile profiles "$CONFIG_DIR/profiles.json" '
    def booleans($keys):
      type == "object" and
      all(to_entries[]; (.key as $key | $keys | index($key) != null) and (.value | type == "boolean"));
    def valid_settings:
      type == "object" and
      (del(.split) | booleans(["swipe", "numberRow", "sound", "vibration"])) and
      (if has("split") then .split | booleans(["unfolded", "folded", "unfoldedLandscape", "foldedLandscape"]) else true end);
    if length != 1 or (.[0] | type) != "object" then error("expected one object") else .[0] end
    | ($profiles[0].profiles | map(select(.type != "managed") | .key)) as $zones
    | (if has("all_profiles") then .all_profiles else {} end) as $shared
    | (if has("per_profile") then .per_profile else {} end) as $overrides
    | if any(keys[]; . != "all_profiles" and . != "per_profile") then error("unknown catalog key")
      elif ($shared | valid_settings | not) then error("invalid all_profiles keyboard settings")
      elif ($overrides | type) != "object" then error("per_profile must be an object")
      elif any($overrides | to_entries[]; (.key as $key | $zones | index($key) == null)
          or (.value | valid_settings | not)) then error("invalid keyboard zone or settings in per_profile")
      elif $zone != "" and ($zones | index($zone) == null) then {}
      else ($shared * ($overrides[$zone] // {})) | if .split == {} then del(.split) else . end
      end
  ' "$file"
}

keyboard_settings_match() {   # $1=read-back document $2=effective catalog fields
  jq -e --argjson want "$2" '
    .schemaVersion == 2 and (.keyboard | type) == "object"
      and (.keyboard as $actual
        | all($want | paths(type == "boolean"); . as $key
            | ($actual | getpath($key)) == ($want | getpath($key))))
  ' <<<"$1" >/dev/null
}
