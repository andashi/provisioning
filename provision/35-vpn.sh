#!/usr/bin/env bash
# Sets the always-on VPN per profile from config/profiles.json.
#
# Why bother at all: "one VPN slot per profile" is the core of the zone
# model, but the switch for it used to be entirely manual work - six times
# Settings -> Network -> VPN -> gear icon -> two toggles. For Anon that's
# not a matter of convenience: without "block connections without VPN",
# traffic runs around Tor, silently and unnoticed. In a config file it's
# visible, versionable, and reproducible on every run.
#
# The VPN consent ("App X wants to set up a VPN connection") used to be the
# one manual tap left here. It doesn't have to be: that dialog records exactly
# one thing, the ACTIVATE_VPN AppOp for the package (Vpn.setPackageAuthorization),
# and appops is settable from adb - 20-permissions.sh already uses it for other
# ops. So the consent is declared here too, see set_vpn_consent below.
# That also settles the old open question whether always_on_vpn_app takes
# effect without consent: it does not. VpnManagerService reads the setting when
# the user starts and refuses to bring up a tunnel for an unauthorized package,
# so without the AppOp the setting is decoration.
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
jq -e -L "$REPO_ROOT/lib" '
  include "vpn-lockdown";
  all(.profiles[]; invalid_lockdown_exception | not)
' "$CONFIG_DIR/profiles.json" >/dev/null || die "Invalid VPN lockdown exception in profiles.json"
require_device

log "Setting always-on VPN per profile"

read_secure() {   # $1=uid $2=key
  local value
  value="$(ash_ro settings --user "$1" get secure "$2" | tr -d '\r')" || return 1
  if [ "$value" = "null" ]; then value=""; fi
  printf '%s' "$value"
}

set_one() {   # $1=uid $2=key $3=target-value $4=label
  local cur
  cur="$(read_secure "$1" "$2")" || { warn "$4: could not read $2"; return 1; }
  if [ "$cur" = "$3" ]; then
    skip "$4: $2 = ${3:-<empty>}"
    return 0
  fi
  if [ -z "$3" ]; then
    ash settings --user "$1" delete secure "$2" >/dev/null || return 1
  else
    ash settings --user "$1" put secure "$2" "$3" >/dev/null || return 1
  fi
  if [ "$DRY_RUN" != 1 ]; then
    cur="$(read_secure "$1" "$2")" || { warn "$4: could not read back $2"; return 1; }
    if [ "$cur" != "$3" ]; then
      warn "$4: $2 reads ${cur:-<empty>}, wanted ${3:-<empty>}"
      return 1
    fi
    ok "$4: $2 = ${3:-<empty>}"
  fi
}

# The op defaults to 'ignore' (check with: appops get <pkg> ACTIVATE_VPN),
# i.e. denied until something allows it. ACTIVATE_VPN covers VpnService apps -
# Tailscale, RethinkDNS and Orbot are all of that kind. Platform VPNs (IKEv2
# profiles configured in Settings) would need ACTIVATE_PLATFORM_VPN instead;
# no zone uses those.
# Reversible at any time:  adb shell appops set --user N <pkg> ACTIVATE_VPN default
vpn_consent_mode() {   # $1=uid $2=pkg -> current mode, or empty
  local out l mode=""
  out="$(ash_ro appops get --user "$1" "$2" ACTIVATE_VPN 2>/dev/null | tr -d '\r')" || return 1
  # No grep/head pipeline (SIGPIPE + pipefail, see common.sh): an explicit
  # per-op line wins, otherwise the printed default applies.
  while IFS= read -r l; do
    case "$l" in
      # Matches both the bare "ACTIVATE_VPN: allow; time=..." line and the
      # uid-level variant, which prefixes it with "Uid mode: ".
      *"ACTIVATE_VPN: "*) mode="${l##*ACTIVATE_VPN: }"; mode="${mode%%;*}"; mode="${mode%% *}"; break;;
      "Default mode: "*) [ -z "$mode" ] && mode="${l#Default mode: }";;
    esac
  done <<<"$out"
  printf '%s' "$mode"
}

set_vpn_consent() {   # $1=uid $2=pkg $3=label
  local mode
  mode="$(vpn_consent_mode "$1" "$2")" || mode=""
  if [ "$mode" = "allow" ]; then
    skip "$3: VPN consent already granted"
    return 0
  fi
  ash appops set --user "$1" "$2" ACTIVATE_VPN allow >/dev/null 2>&1 \
    && ok "$3: VPN consent granted (ACTIVATE_VPN: ${mode:-unset} -> allow)" \
    || warn "$3: VPN consent could not be granted - confirm the dialog once by hand"
}

# Report a known stopped user separately from an unreadable user list.
zone_running() {   # $1=Android user ID; return 0 running, 1 stopped, 2 unknown
  local users
  users="$(ash_ro pm list users | tr -d '\r')" || return 2
  awk -v user="$1" '
    $1 ~ ("^UserInfo[{]" user ":") {found = 1; running = ($NF == "running")}
    END {exit (found ? !running : 2)}
  ' <<<"$users"
}

lockdown_package_uid() {   # $1=user $2=package -> exact package uid
  local packages
  packages="$(ash_ro pm list packages -U --user "$1" "$2" | tr -d '\r')" || return 1
  awk -v pkg="package:$2" '$1 == pkg && $2 ~ /^uid:[0-9]+$/ {print substr($2, 5); found++}
    END {if (found != 1) exit 1}' <<<"$packages"
}

expected_lockdown_ranges() {   # $1=user, remaining arguments are exempt UIDs
  local user="$1"; shift
  local uid low=$((user * 100000)) high=$((user * 100000 + 99999))
  local exempt=()
  # VPN lockdown also exempts the SDK sandbox UID of each exempt app.
  for uid in "$@"; do
    exempt+=("$uid")
    if (( uid % 100000 >= 10000 && uid % 100000 <= 19999 )); then
      exempt+=("$((uid + 10000))")
    fi
  done
  if [ "$user" = 0 ]; then exempt+=(0); fi
  while read -r uid; do
    [ -n "$uid" ] || continue
    if (( uid > low )); then printf '%s-%s\n' "$low" "$((uid - 1))"; fi
    low=$((uid + 1))
  done < <(printf '%s\n' "${exempt[@]}" | sort -nu)
  if (( low <= high )); then printf '%s-%s\n' "$low" "$high"; fi
}

live_lockdown_matches() {   # $1=user $2=expected ranges; return 2 when unreadable
  local dump actual
  dump="$(ash_ro dumpsys connectivity | tr -d '\r')" || return 2
  actual="$(awk -v user="$1" '
    /^[[:space:]]*Lockdown filtering rules:[[:space:]]*$/ {found++; active=1; next}
    active && /^[[:space:]]*$/ {active=0; complete=1; next}
    active {
      if ($1 != "UIDs:" || $2 !~ /^[0-9]+-[0-9]+$/ || NF != 2) malformed=1
      split($2, range, "-")
      if (range[1] <= (user + 1) * 100000 - 1 && range[2] >= user * 100000)
        print $2
    }
    END {if (found != 1 || !complete || malformed) exit 2}
  ' <<<"$dump" | sort -n)" || return 2
  [ "$actual" = "$2" ]
}

verify_orbot_lockdown() {   # $1=user $2=VPN package $3=exempt package $4=zone label $5=zone type
  local state=0 current expected vpn_uid browser_uid rc=0 attempt
  local exempt=()
  zone_running "$1" || state=$?
  case "$state" in
    1) ok "$4: saved lockdown settings will load on next profile start"; return 0;;
    2) warn "$4: could not determine profile runtime state"; return 1;;
  esac
  vpn_uid="$(lockdown_package_uid "$1" "$2")" || { warn "$4: could not read VPN package UID"; return 1; }
  exempt+=("$vpn_uid")
  if [ -n "$3" ]; then
    browser_uid="$(lockdown_package_uid "$1" "$3")" || { warn "$4: could not read Tor Browser UID"; return 1; }
    exempt+=("$browser_uid")
  fi
  expected="$(expected_lockdown_ranges "$1" "${exempt[@]}")"
  live_lockdown_matches "$1" "$expected" || rc=$?
  case "$rc" in
    0) ok "$4: live VPN lockdown rules verified"; return 0;;
    2) warn "$4: could not read live VPN lockdown rules"; return 1;;
  esac

  # Secure Settings stores the policy. Android 17 loads it when it creates
  # the per-user VPN instance, not when the setting changes. Reload a
  # background secondary user only when the caller allows starting users.
  current="$(ash_ro am get-current-user | tr -d '\r')" || current=""
  if [ "${NO_START:-0}" = 1 ] || [ "$1" = 0 ] || [ "$5" = managed ] \
     || [[ ! "$current" =~ ^[0-9]+$ ]] || [ "$current" = "$1" ]; then
    warn "$4: live lockdown differs from the saved policy; end its session and reopen it before using the profile"
    return 1
  fi
  log "$4: reloading VPN lockdown by restarting the background profile"
  if ! ash am stop-user -w "$1" >/dev/null || ! ash am start-user -w "$1" >/dev/null; then
    warn "$4: could not restart the background profile"
    return 1
  fi
  for ((attempt=0; attempt<5; attempt++)); do
    if live_lockdown_matches "$1" "$expected"; then
      ok "$4: live VPN lockdown rules verified after profile restart"
      return 0
    fi
    sleep 1
  done
  warn "$4: live VPN lockdown rules did not converge"
  return 1
}

failed=0
while read -r key; do
  label="$(profile_label "$key")"
  uid="$(resolve_uid "$key")"
  [ -n "$uid" ] || { warn "$label does not exist - run 00-profiles.sh first"; continue; }

  pkg="$(profile_field "$key" vpn_pkg)"
  lock="$(profile_field "$key" vpn_lockdown)"
  slot="$(profile_field "$key" vpn)"
  allow="$(profile_field "$key" vpn_lockdown_allow)"

  printf '\n'
  if [ -z "$pkg" ]; then
    log "Profile $label (user $uid) - no VPN package declared ($slot), skipped"
    continue
  fi
  log "Profile $label (user $uid) - $slot"

  if ! pkg_installed_for_user "$pkg" "$uid"; then
    warn "$pkg is not installed in $label - the setting would be ineffective, skipped"
    if [ -n "$allow" ]; then failed=1; fi
    continue
  fi
  if [ -n "$allow" ] && ! lockdown_package_uid "$uid" "$allow" >/dev/null; then
    warn "$label: could not find Tor Browser for the VPN lockdown exception"
    failed=1
    continue
  fi

  # Consent first so the saved configuration never points at an unauthorized app.
  set_vpn_consent "$uid" "$pkg" "$label"
  [ "$lock" = "true" ] && want=1 || want=0
  if ! set_one "$uid" always_on_vpn_app "$pkg" "$label" \
     || ! set_one "$uid" always_on_vpn_lockdown "$want" "$label"; then
    failed=1
    continue
  fi
  # An undeclared exception stays empty, including after changing VPN providers.
  if ! set_one "$uid" always_on_vpn_lockdown_whitelist "$allow" "$label"; then
    failed=1
  elif [ "$slot" = orbot ] && [ "$want" = 1 ] && [ "$DRY_RUN" != 1 ]; then
    verify_orbot_lockdown "$uid" "$pkg" "$allow" "$label" "$(profile_field "$key" type)" || failed=1
  fi
done < <(profile_keys)

[ "$failed" = 0 ] || die "VPN settings did not converge"
