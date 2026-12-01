#!/usr/bin/env bash
# Authenticate GGUF files on the host and publish them to Owner shared storage.
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$REPO_ROOT/lib/offline-models.sh"

models="$(offline_models)" || die "$CONFIG_DIR/models.json failed validation"
[ "${1:-}" != --check ] || exit 0
[ "$models" != '[]' ] || exit 0
require_device
zone_selected home || exit 0
[ "$(resolve_uid home)" = 0 ] || die "Offline models require Home to be Owner (user 0)"
[ "$DRY_RUN" = 1 ] || user_unlocked 0 || die "Unlock Home to provision offline models"

if [ "$DRY_RUN" != 1 ]; then
  installed="$(ash_ro pm list packages --user 0 | tr -d '\r')" || die "Could not read Home package inventory"
  packages="$(jq -r --argjson models "$models" '
    ($models | map(.apps[]) | unique) as $ids
    | .apps[] | select(.id as $id | $ids | index($id)) | .pkg
  ' "$CONFIG_DIR/apps.json")"
  while read -r pkg; do
    if grep -Fxq "package:$pkg" <<<"$installed"; then
      model_app_network_denied "$pkg" 0 || die "$pkg: INTERNET is not verified as denied in Home"
    fi
  done <<<"$packages"
fi

cache="${MODELS_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/andashi/models}"
destination=/storage/emulated/0/Download/models
host_temp=""
device_temp=""
cleanup() {
  if [ -n "$host_temp" ]; then rm -f -- "$host_temp"; fi
  if [ -n "$device_temp" ]; then ash rm -f "$device_temp" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT

device_digest() {
  local output
  output="$(ash_ro sha256sum "$1" 2>/dev/null | tr -d '\r')" || return 1
  printf '%s' "${output%% *}"
}

model_indexed() {
  local output
  # A Files row alone does not make the file visible in the Downloads picker.
  # The catalog validator restricts filenames to characters safe in this SQL literal.
  # Keep the outer quotes for the device shell, which receives the joined command.
  output="$(ash_ro content query --user 0 --uri content://media/external/downloads \
    --projection _display_name:relative_path:mime_type \
    --where "\"_data='$target'\"" | tr -d '\r')" || return 1
  sed -E 's/^Row: [0-9]+ //' <<<"$output" |
    grep -Fx "_display_name=$filename, relative_path=Download/models/, mime_type=application/octet-stream" >/dev/null
}

scan_model() {
  local attempt
  ash am broadcast --user 0 -a android.intent.action.MEDIA_SCANNER_SCAN_FILE \
    -d "file://$target" >/dev/null || die "$filename: could not request MediaStore scan"
  for attempt in {1..10}; do
    model_indexed && return 0
    [ "$attempt" = 10 ] || sleep 1
  done
  die "$filename: MediaStore did not index $target in Home"
}

publish_model() {
  local cached
  mkdir -p "$cache"
  cached="$cache/$expected.gguf"
  if [ ! -f "$cached" ] || [ "$(sha256sum < "$cached" | cut -d' ' -f1)" != "$expected" ]; then
    host_temp="$(mktemp "$cache/.download.XXXXXX")"
    log "Downloading $filename on the host"
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
      --connect-timeout 30 --max-time 1800 --output "$host_temp" "$url"
    [ "$(sha256sum < "$host_temp" | cut -d' ' -f1)" = "$expected" ] \
      || die "$filename: download hash does not match the catalog"
    mv -fT -- "$host_temp" "$cached"
    host_temp=""
  fi

  ash mkdir -p "$destination"
  device_temp="$(ash mktemp "$destination/.$filename.XXXXXX" | tr -d '\r')"
  case "$device_temp" in
    "$destination/.$filename."[a-zA-Z0-9][a-zA-Z0-9][a-zA-Z0-9][a-zA-Z0-9][a-zA-Z0-9][a-zA-Z0-9]) ;;
    *) device_temp=""; die "$filename: unexpected temporary path from device";;
  esac
  adb_ push "$cached" "$device_temp"
  [ "$(device_digest "$device_temp")" = "$expected" ] || die "$filename: device staging hash does not match"
  ash mv -fT "$device_temp" "$target"
  device_temp=""
  [ "$(device_digest "$target")" = "$expected" ] || die "$filename: published device hash does not match"
}

while IFS=$'\t' read -r filename url expected; do
  target="$destination/$filename"
  if [ "$(device_digest "$target")" != "$expected" ]; then
    if [ "$DRY_RUN" = 1 ]; then
      log "[dry-run] would verify, stage and index $filename in Home Downloads/models"
      continue
    fi
    publish_model
  elif model_indexed; then
    skip "Home: $filename already verified and indexed"
    continue
  elif [ "$DRY_RUN" = 1 ]; then
    log "[dry-run] would index $filename in Home Downloads/models"
    continue
  fi
  scan_model
  ok "Home: $filename verified and indexed in Downloads/models"
done < <(jq -r '.[] | [.filename, .url, .sha256] | @tsv' <<<"$models")
