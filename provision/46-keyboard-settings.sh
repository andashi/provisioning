#!/usr/bin/env bash
# Apply the catalog's Andashi Keyboard preferences without starting users.
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$REPO_ROOT/lib/keyboard-settings.sh"
source "$REPO_ROOT/lib/launcher-state.sh"
source "$REPO_ROOT/lib/config-ingest.sh"

keyboard_settings_for_zone "" >/dev/null || die "$CONFIG_DIR/keyboard.json: invalid keyboard catalog"
[ "${1:-}" != "--check" ] || exit 0
require_device
# The package is read by query_state and ingest_write.
PKG=org.andashi.keyboard
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

sync_keyboard_settings() {   # $1=uid $2=effective catalog fields
  local uid="$1" want="$2" cfg="$tmp/keyboard.json" actual report hash attempt code=""
  if actual="$(query_state keyboard "$uid")" && keyboard_settings_match "$actual" "$want"; then
    return 0
  fi
  if [ "$DRY_RUN" = "1" ]; then
    log "[dry-run] would send keyboard.json to $PKG (user $uid)"
    return 0
  fi
  jq -cn --argjson keyboard "$want" '{schemaVersion: 2, $keyboard}' > "$cfg" || return 1
  hash="$(sha256sum < "$cfg")" || return 1
  hash="${hash%% *}"
  if ! ingest_write "content://$PKG.config-ingest/keyboard.json" "$cfg" "$uid"; then
    warn "$WRITE_OUT"
    return 1
  fi
  for ((attempt=0; attempt<15; attempt++)); do
    if report="$(query_state keyboard-diagnostics "$uid")" &&
       jq -e --arg hash "$hash" '.configSha256 == $hash' <<<"$report" >/dev/null; then
      if jq -e '.success == true' <<<"$report" >/dev/null &&
         actual="$(query_state keyboard "$uid")" && keyboard_settings_match "$actual" "$want"; then
        ok "Andashi Keyboard settings verified (user $uid)"
        return 0
      fi
      # A same-hash rejection may predate this write. Keep polling until the
      # requested values and a successful receipt agree, or report the error.
      code="$(jq -r 'if .success == false then .code // "rejected" else "" end' <<<"$report")" || code=""
    fi
    sleep 1
  done
  [ -z "$code" ] || warn "$PKG rejected keyboard.json: $code"
  return 1
}

configure_keyboard_zone() {
  local key="$1" label want uid packages
  label="$(profile_label "$key")"
  if [ "$(profile_field "$key" type)" = "managed" ]; then
    pending_clear "$key" keyboard
    return 0
  fi
  want="$(keyboard_settings_for_zone "$key")" || return 1
  if [ "$want" = '{}' ]; then
    pending_clear "$key" keyboard
    return 0
  fi
  uid="$(resolve_uid "$key")"
  [ -n "$uid" ] || { warn "$label: profile does not exist"; return 1; }
  packages="$(ash_ro pm list packages --user "$uid" "$PKG" | tr -d '\r')" \
    || { warn "$label: could not check whether Andashi Keyboard is installed"; return 1; }
  if ! grep -Fxq "package:$PKG" <<<"$packages"; then
    pending_clear "$key" keyboard
    return 0
  fi
  if ! user_running_uid "$uid"; then
    pending_add "$key" keyboard
    skip "$label: keyboard settings pending until this zone runs"
    return 0
  fi
  if [ "$DRY_RUN" != 1 ] && ! user_unlocked "$uid"; then
    pending_add "$key" keyboard
    skip "$label: keyboard settings pending until this zone is unlocked"
    return 0
  fi
  if sync_keyboard_settings "$uid" "$want"; then
    pending_clear "$key" keyboard
  else
    pending_add "$key" keyboard
    warn "$label: could not verify keyboard settings"
    return 1
  fi
}

failed=0
while read -r key; do
  configure_keyboard_zone "$key" || failed=1
done < <(profile_keys)
[ "$failed" = 0 ] || die "keyboard settings did not converge"
