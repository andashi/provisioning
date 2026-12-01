#!/usr/bin/env bash
# Generates MANUAL.md: everything that is NOT scriptable by design.
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

source "$REPO_ROOT/lib/offline-models.sh"
models="$(offline_models)" || die "$CONFIG_DIR/models.json failed validation"

OUT="$REPO_ROOT/MANUAL.md"
MANUAL_QUEUE="$STATE_DIR/manual-installs.tsv"
mkdir -p "$(dirname "$OUT")"

{
  echo "# MANUAL.md - manual steps after the provisioning run"
  echo
  echo "Generated: $(date '+%Y-%m-%d %H:%M:%S %Z')"
  echo
  echo "> Everything here is **by design** not scriptable: Storage/Contact Scopes are UI-only,"
  echo "> sandboxed Play is installed via the GrapheneOS Apps app, and credentials"
  echo "> never go through the adb shell, on principle."
  echo
  echo "## 1. Set profile PINs"
  echo
  echo "**Do this AFTER the first full provisioning run, not before.** The order decides"
  echo "whether the run is unattended. A locked profile has sealed credential-encrypted"
  echo "storage: no wallpaper can be set (\`40-theming.sh\`) and the launcher's ingest"
  echo "provider is not reachable (\`45-launcher-config.sh\`). Both steps report a locked"
  echo "profile as failed and never unlock anything themselves, because credentials do"
  echo "not go through the adb shell. Set the PINs first and every later theming or"
  echo "launcher run needs you to unlock each profile by hand at the device."
  echo
  echo "\`locksettings set-password --user N\` is flaky for secondary profiles and would write"
  echo "the password into the shell history. So by hand, per profile:"
  echo
  echo "**Where you do it:** the first time you switch into a freshly created profile, GrapheneOS"
  echo "opens its setup wizard there - Welcome, then Location services, then **Set a PIN**. That"
  echo "third screen is the place; you are already standing in the right profile and do not have"
  echo "to go looking through Settings."
  echo
  echo "**Watch out:** that screen has a \`Skip\` button next to \`Next\`. Skipping leaves the zone"
  echo "with no lock at all, and nothing later points it out. That matters more than convenience:"
  echo "the zone model assumes a stopped profile is frozen and encrypted at rest, and that holds"
  echo "only while the profile has a credential of its own. Verified on the device 2026-09-17 -"
  echo "the wizard asks, it does not insist."
  echo
  echo "The wizard blocks nothing in provisioning: every step either talks to Android directly or"
  echo "drives the launcher's settings activity, and none of them needs the home screen. You can"
  echo "let the full run finish first and walk the wizards afterwards."
  echo
  while read -r key; do
    [ "$(jq -r --arg k "$key" '.profiles[]|select(.key==$k)|.create' "$CONFIG_DIR/profiles.json")" = "true" ] || continue
    lbl="$(jq -r --arg k "$key" '.profiles[]|select(.key==$k)|.label' "$CONFIG_DIR/profiles.json")"
    unl="$(jq -r --arg k "$key" '.profiles[]|select(.key==$k)|.unlock' "$CONFIG_DIR/profiles.json")"
    echo "- [ ] **$lbl** - $unl"
  done < <(jq -r '.profiles[].key' "$CONFIG_DIR/profiles.json")
  echo "- [ ] **Home (Owner)** - enable 2-factor fingerprint+PIN"
  echo
  echo "## 2. Sandboxed Play Services"
  echo
  echo "Open the GrapheneOS App Store in the target zone and install **Google Play services**."
  echo "The App Store installs Google Play services and Google Play Store together."
  echo "A fresh setup does not need a separate Google Services Framework installation."
  echo "Keep Google Services Framework on older installs that already have it."
  echo "See the [GrapheneOS installation guide](https://grapheneos.org/usage#sandboxed-google-play-installation)."
  echo
  echo "- [ ] **Cloud**: sandboxed Play + throwaway account #1"
  echo "- [ ] **Gadgets**: sandboxed Play + throwaway account #2 *(test first whether it's even needed)*"
  echo "- [ ] Make sure: **Home stays Play-free** (hard rule)"
  echo
  echo "## 3. Apps that need to be installed manually"
  echo

  if [ -s "$MANUAL_QUEUE" ]; then
    echo "| Profile | App | Package | Source |"
    echo "|---|---|---|---|"
    sort -u "$MANUAL_QUEUE" | while IFS=$'\t' read -r prof lbl pkg src; do
      echo "| $prof | $lbl | \`$pkg\` | $src |"
    done
  else
    echo "_No open installs (or 10-apps.sh hasn't been run yet)._"
  fi

  echo
  echo "Order note: apps can be installed via adb **before** Play exists in the"
  echo "profile - they only activate fully after Play + login."
  echo
  echo "Don't search for these by hand. \`provision/95-play-queue.sh\` walks them:"
  echo "it switches to the zone, opens each Play page directly by package name, and"
  echo "waits for you to tap Install. Already installed apps drop out, so the list"
  echo "gets shorter every run."
  echo
  echo '```bash'
  echo "provision/95-play-queue.sh            # every zone that still has Play apps"
  echo "provision/95-play-queue.sh cloud      # or one zone at a time"
  echo '```'
  echo
  echo "## 4. Curate scopes (UI-only)"
  echo
  echo "On the **first launch** of each app, not before:"
  echo
  echo "| Profile | App | Scope spec |"
  echo "|---|---|---|"
  jq -r '.apps[] | select(.scopes) | . as $a | $a.profiles[] | "| \(.) | \($a.label) | \($a.scopes) |"' "$CONFIG_DIR/apps.json"
  echo
  echo "## 5. VPN slots (one per profile - conflicts are hard)"
  echo
  echo "| Profile | VPN | Special note |"
  echo "|---|---|---|"
  echo "| Home | Tailscale (private tailnet) | - |"
  echo "| Cloud | RethinkDNS (monitor/block) | - |"
  echo "| Gadgets | RethinkDNS (aggressive) | - |"
  echo "| Ops | Tailscale (business tailnet) | - |"
  echo "| Anon | Orbot | Always-on VPN and **block connections without VPN**. Tor Browser is the sole app exception to lockdown. |"
  echo
  echo "Always-on, lockdown, **and the VPN consent** are set by \`provision/35-vpn.sh\`"
  echo "(the consent dialog only records the \`ACTIVATE_VPN\` AppOp, and appops is"
  echo "adb-settable). What is left by hand:"
  echo
  echo "Orbot excludes Tor Browser from its tunnel. Tor Browser makes its own Tor"
  echo "connections, which Android otherwise blocks under Orbot's VPN lockdown."
  echo "Provisioning reads back the exception declared in \`profiles.json\`. If Anon"
  echo "is active and a reload is needed, end its session and reopen it. Leave"
  echo "Always-on VPN and Block connections without VPN enabled."
  echo
  echo "- [ ] Check globally: **Private DNS = off** (collides with the per-profile VPNs)"
  echo
  echo "## 6. Import local models in Home"
  echo
  if [ "$models" = '[]' ]; then
    echo "_No offline models declared._"
  else
    echo "The host verifies and stages the files in **Downloads/models**. Keep Network"
    echo "off for both apps during model setup and use. A fresh ADB app installation"
    echo "can briefly have GrapheneOS's default Network permission before provisioning"
    echo "revokes it, verifies the denial, and leaves the app unopened."
    echo
    echo "In the file picker, open the navigation menu and choose the device's internal"
    echo "storage (the phone's name), then **Download → models**."
    echo
    if jq -e 'any(.[]; .apps | index("pocketpal"))' <<<"$models" >/dev/null; then
      echo "- [ ] **PocketPal AI:** Open **Models → + → Add Local Model**. In the file picker,"
      echo "      select each listed file once. PocketPal copies it to private storage."
      jq -r '.[] | select(.apps | index("pocketpal")) | "      - `\(.filename)`"' <<<"$models"
    fi
    if jq -e 'any(.[]; .apps | index("chatterui"))' <<<"$models" >/dev/null; then
      echo "- [ ] **ChatterUI:** In Local mode, open **Models → Add → Use External Model**."
      echo "      In the picker, select each listed file once."
      echo "      ChatterUI keeps a reference to the file there."
      jq -r '.[] | select(.apps | index("chatterui")) | "      - `\(.filename)`"' <<<"$models"
    fi
  fi
  echo
  echo "## 7. Allow running in background"
  echo
  echo "Fresh secondary users allow background operation by default. Check this"
  echo "even after a successful provisioning run. Finalizing a stopped user only"
  echo "ends its current session."
  echo
  echo "From Home (Owner), open Settings → System → Multiple users. Select each"
  echo "secondary user and check **Allow running in background**:"
  echo
  echo "- [ ] **Cloud: ON** so it can stay reachable while another zone is in use"
  echo "- [ ] **Gadgets, Ops, Lab and Anon: OFF** so leaving a zone ends its session"
  echo
  echo "The setting applies to full secondary users. Work shares its owner's session."
  echo "The switch controls the inverted UserManager restriction \`no_run_in_background\`."
  echo "ADB shell does not have MANAGE_USERS, so this check is manual."
  echo
  echo "The device can run three users at once, including Home (Owner). Starting"
  echo "more secondary users can evict Cloud even with its switch on."
  echo
  # Notification forwarding has been automated since 30-settings.sh (secure
  # setting send_censored_notifications_to_current_user per profile from
  # profiles.json) - the former manual section is therefore gone.
  echo "## 8. Logins & MFA"
  echo
  echo "- [ ] FIDO2/YubiKey everywhere possible"
  echo "- [ ] YubiKey TOTP for the important accounts"
  echo "- [ ] Unlock Bitwarden in Home / Cloud / Ops + enable autofill"
  echo "- [ ] Set up MS Authenticator (Cloud) as the MAM broker"
  echo "- [ ] **Remember:** YubiKey cannot unlock profiles (Android limitation, verified)"
  echo
  echo "## 9. Migration iPhone -> Fold"
  echo
  echo "- [ ] Transfer eSIM"
  echo "- [ ] **Deregister iMessage for the number** (otherwise SMS disappear)"
  echo "- [ ] Signal: set up the Fold as primary, iPhone as linked device (45-day window)"
  echo "- [ ] iPhone into the drawer: Find My terminal for AirTags + iOS test device"
  echo "- [ ] Private mail to own domain @ mailbox.org, DAVx5 (Home) against CalDAV/CardDAV"
  echo
  echo "## 10. Theming (UI-only)"
  echo
  echo "If a profile here reports \"Lock screen active\", its PIN was set before this ran"
  echo "(see section 1). Unlock the profile at the device, then run the step again."
  echo
  echo "Accent color, dark mode, launcher role, and keyboard are set by \`provision/40-theming.sh\`."
  echo "The launcher itself (Andashi Home, \`org.andashi.home\`) is configured by file:"
  echo "\`provision/45-launcher-config.sh\` pushes \`config/launcher/<profile>.json\` into each"
  echo "profile, the launcher converges to it and reports its effective state back. Icons,"
  echo "transparency, search bar, dock and widgets are all in that file - nothing to tap."
  echo "The rest is UI-only, per profile:"
  echo
  echo "- [ ] **Wallpaper**: comes declaratively from config/theming.json (\`wallpaper:\` per"
  echo "      profile, applied by Andashi Home for home+lock screen via 45-launcher-config.sh). Only manual"
  echo "      part left: put the image into themes/<name>/. The profile color is preserved"
  echo "      (\`color_source=preset\` pins it against Monet)"
  echo "- [ ] **HeliBoard**: optionally load the glide-typing library (Settings -> Gesture typing;"
  echo "      needs the release variant, fetch.sh already excludes nouserlib)"
  echo "- [ ] Dark mode only takes effect for background profiles after the next"
  echo "      profile switch - cycle through once and check visually: every zone"
  echo "      has its own color"
  echo
  echo "**Troubleshooting: a profile's home screen looks wrong** (missing favorites,"
  echo "wrong icons, wrong layout): run \`provision/45-launcher-config.sh\` again. It writes"
  echo "the file, waits until the launcher confirms the file's sha256 and compares the"
  echo "launcher's effective config with the file - a profile that does not match fails"
  echo "the step loudly, with the launcher's own diagnostics. If the launcher's state is"
  echo "wedged beyond that, \`adb shell pm clear --user N org.andashi.home\` resets only the"
  echo "launcher's data (accounts, messages, photos and app data survive); then run the"
  echo "step again. Deleting the whole profile is the wrong tool once it holds anything real."
  echo
  echo "## 11. Active features (deliberate exceptions)"
  echo
  anyf=0
  if [ -f "$FEATURES_FILE" ]; then
    while read -r fkey; do
      feature_enabled "$fkey" || continue
      anyf=1
      echo "### $(feature_field "$fkey" label)"
      echo
      fcost="$(feature_field "$fkey" cost)"
      [ -n "$fcost" ] && { echo "> Cost: $fcost"; echo; }
      jq -r --arg k "$fkey" '.features[$k].manual[]? | "- [ ] " + .' "$FEATURES_FILE"
      echo
    done < <(feature_keys)
  fi
  [ "$anyf" = "0" ] && { echo "_None - all feature switches are off (config/features.json)._"; echo; }

  echo "## 12. Final check"
  echo
  echo "- [ ] \`provision/99-finalize.sh\` has run (Ops/Anon/Gadgets stopped)"
  echo "- [ ] Home contains **no** Play Services"
  echo "- [ ] Cross-profile sharing disabled"
  echo "- [ ] Immich: backup ON only in Home, OFF everywhere else"
} > "$OUT"

ok "MANUAL.md written ($(wc -l < "$OUT") lines)"
