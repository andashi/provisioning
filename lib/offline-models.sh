#!/usr/bin/env bash
# Validate and return the optional Home model catalog without touching a device.
offline_models() {
  local file="$CONFIG_DIR/models.json"
  if [ ! -e "$file" ]; then
    printf '[]\n'
    return 0
  fi
  jq -csSe --slurpfile apps "$CONFIG_DIR/apps.json" '
    def offline_app($id):
      ({"pocketpal":"com.pocketpalai","chatterui":"com.Vali98.ChatterUI"}[$id]) as $pkg
      | $pkg != null and
      any($apps[0].apps[]; .id == $id and .pkg == $pkg and .net == false and .net_setup != true and
        (.profiles | index("home") != null) and
        ((.perms.grant // []) | index("android.permission.INTERNET") == null));
    def model:
      type == "object" and .zone == "home" and
      (.filename | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]*[.]gguf\\z")) and
      (.url | type == "string" and test("^https://[a-zA-Z0-9.-]+/[^[:space:]\\\\]+\\z")) and
      (.sha256 | type == "string" and test("^[0-9a-f]{64}\\z")) and
      (.apps | type == "array" and length > 0 and length == (unique | length) and
        all(.[]; offline_app(.)));
    if length != 1 or (.[0] | type) != "object" then error("expected one model catalog")
    else .[0] end
    | .models
    | if type == "array" and all(.[]; model) and
        length == (map(.filename) | unique | length) then .
      else error("invalid model, duplicate filename, or target without offline Home placement") end
  ' "$file"
}

# A successful dumpsys and the explicit value in this user's runtime block are
# both required. A missing grant line or an unreadable package is unknown.
model_app_network_denied() {  # $1=package $2=user ID
  local dump
  dump="$(ash_ro dumpsys package "$1" | tr -d '\r')" || return 1
  awk -v user="$2:" '
    $1 == "User" {own_user=($2 == user)}
    own_user && $1 == "android.permission.INTERNET:" {
      count++
      denied=($2 == "granted=false," || $2 == "granted=false")
    }
    END {exit !(count == 1 && denied)}
  ' <<<"$dump"
}
