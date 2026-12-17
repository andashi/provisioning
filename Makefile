.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash

help:  ## This overview
	@grep -hE '^[a-z-]+:.*?## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  \033[36m%-16s\033[0m %s\n",$$1,$$2}'

check: ## Check JSON + bash syntax + catalog consistency locally
	@config/check-json.sh config/*.json
	@out="$$(config/check-json.test.sh 2>&1)" && echo "ok: json check (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@for f in $$(find . -name '*.sh'); do bash -n $$f || exit 1; done; echo "ok: bash -n"
	@out="$$(tests/commit-msg.test.sh 2>&1)" && echo "ok: commit-msg hook (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/manual-findings.test.sh 2>&1)" && echo "ok: manual checklist and app permission declarations (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/profiles.test.sh 2>&1)" && echo "ok: managed profile finalization (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/theming.test.sh 2>&1)" && echo "ok: theming keeps failed zones pending (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/vpn.test.sh 2>&1)" && echo "ok: VPN lockdown (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/pr-gate.test.sh 2>&1)" && echo "ok: pr-gate branch deletion (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/identity.test.sh 2>&1)" && echo "ok: e2e shell identity (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/keyboard-look.test.sh 2>&1)" && echo "ok: keyboard look sync (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@provision/46-keyboard-settings.sh --check
	@out="$$(tests/keyboard-settings.test.sh 2>&1)" && echo "ok: keyboard settings sync (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@provision/47-offline-models.sh --check
	@out="$$(tests/offline-models.test.sh 2>&1)" && echo "ok: offline models (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(lib/readback-compare.test.sh 2>&1)" && echo "ok: read-back comparison (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(lib/report-moved.test.sh 2>&1)" && echo "ok: report-moved condition (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(lib/wallpaper-drifted.test.sh 2>&1)" && echo "ok: wallpaper-drift condition (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(lib/zones.test.sh 2>&1)" && echo "ok: zone selection (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(lib/launcher-plan.test.sh 2>&1)" && echo "ok: launcher push decision (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(lib/andashi.test.sh 2>&1)" && echo "ok: andashi decisions (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(lib/apk-version-lock.test.sh 2>&1)" && echo "ok: versionCode without aapt2 (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/from-lock.test.sh 2>&1)" && echo "ok: downloads from the lock (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/fetch-direct.test.sh 2>&1)" && echo "ok: vendor directory and signature (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/updater.test.sh 2>&1)" && echo "ok: the updater on the device (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/updater-config.test.sh 2>&1)" && echo "ok: updater config push (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/lock.test.sh 2>&1)" && echo "ok: writing the lock (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/refresh-lock.test.sh 2>&1)" && echo "ok: lock refresh routine (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/heartbeat.test.sh 2>&1)" && echo "ok: lock heartbeat (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(apks/check-lock.test.sh 2>&1)" && echo "ok: lock consistency (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@apks/check-lock.sh
	@out="$$(config/check-schema.test.sh 2>&1)" && echo "ok: schema check (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(config/check-contacts.test.sh 2>&1)" && echo "ok: contact rule (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(config/check-appwidgets.test.sh 2>&1)" && echo "ok: appwidget tripwire (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(config/check-invariants.test.sh 2>&1)" && echo "ok: catalog invariants (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(config/check-hosts.test.sh 2>&1)" && echo "ok: allowed hosts (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(config/gen-updater.test.sh 2>&1)" && echo "ok: updater config generation (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(config/gen-obtainium.test.sh 2>&1)" && echo "ok: obtainium import (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(bash config/gen-launcher.test.sh 2>&1)" && echo "ok: launcher gesture defaults and overrides (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@out="$$(tests/andashi-catalog.test.sh 2>&1)" && echo "ok: andashi catalog commands (cases)" || { printf '%s\n' "$$out" >&2; exit 1; }
	@config/check-schema.sh
	@config/check-contacts.sh
	@config/check-appwidgets.sh
	@config/check-invariants.sh
	@config/check-hosts.sh
	@t=$$(mktemp); OUT=$$t config/gen-obtainium.sh >/dev/null; \
	  if diff -q <(jq -S . $$t) <(jq -S . config/obtainium.json) >/dev/null; then \
	    echo "ok: obtainium.json in sync"; else \
	    echo "obtainium.json is stale - run 'make obtainium'"; diff <(jq -S . config/obtainium.json) <(jq -S . $$t) | head -20; \
	    rm -f $$t; exit 1; fi; rm -f $$t
	@t=$$(mktemp -d); OUT_DIR=$$t config/gen-launcher.sh >/dev/null; \
	  if diff -rq -x ".*" config/launcher $$t >/dev/null; then \
	    echo "ok: launcher/*.json in sync"; else \
	    echo "config/launcher is stale - run 'make launcher-config'"; diff -r config/launcher $$t | head -20; \
	    rm -rf $$t; exit 1; fi; rm -rf $$t

	@t=$$(mktemp -d); OUT_DIR=$$t config/gen-updater.sh >/dev/null; \
	  if diff -rq -x ".*" config/updater $$t >/dev/null; then \
	    echo "ok: updater/*.json in sync"; else \
	    echo "config/updater is stale - run 'make updater-config'"; diff -r config/updater $$t | head -20; \
	    rm -rf $$t; exit 1; fi; rm -rf $$t

schema: ## Refresh config/schema/launcher.schema.json from the newest launcher release
	@tag=$$(gh release view --repo andashi/home --json tagName -q .tagName); \
	  tmp=$$(mktemp -d); \
	  gh release download $$tag --repo andashi/home --pattern 'launcher.schema.json' --dir $$tmp; \
	  gh release download $$tag --repo andashi/home --pattern 'SHA256SUMS' --dir $$tmp; \
	  want=$$(awk '$$2 ~ /launcher\.schema\.json$$/ { print $$1 }' $$tmp/SHA256SUMS); \
	  got=$$(sha256sum $$tmp/launcher.schema.json | cut -d' ' -f1); \
	  [ -n "$$want" ] || { echo "$$tag: SHA256SUMS names no launcher.schema.json"; rm -rf $$tmp; exit 1; }; \
	  [ "$$want" = "$$got" ] || { echo "$$tag: schema hash mismatch"; echo "  want $$want"; echo "  got  $$got"; rm -rf $$tmp; exit 1; }; \
	  mv $$tmp/launcher.schema.json config/schema/launcher.schema.json; \
	  printf '%s\n%s  launcher.schema.json\n' "$$tag" "$$got" > config/schema/FROM; \
	  rm -rf $$tmp; \
	  echo "schema from $$tag, hash verified"; \
	  config/check-schema.sh

todo: ## List unverified package names
	@jq -r '.apps[]|select(.pkg_status=="unverified")|"  \(.label)  ->  \(.pkg)"' config/apps.json

obtainium: ## Regenerate config/obtainium.json
	@config/gen-obtainium.sh

launcher-config: ## Regenerate config/launcher/*.json
	@config/gen-launcher.sh

updater-config: ## Regenerate config/updater/*.json
	@config/gen-updater.sh

manual: ## Regenerate MANUAL.md
	@provision/90-manual.sh

update: ## Fetch newer APKs, verify them, bring every zone to them
	@apks/fetch.sh
	@apks/verify.sh
	@provision/run.sh

lint: ## bash -n, shellcheck and actionlint over every script and workflow (needs both tools on PATH)
	@tests/lint.sh

apks: ## Verify APK hashes + signer certs (offline)
	@apks/verify.sh

lock: ## Maintainer: write apks/lock.json from the verified inventory (after fetch + apks)
	@apks/lock.sh

from-lock: ## Get the APKs from apks/lock.json - curl, sha256sum, jq, nothing else
	@apks/from-lock.sh

provenance: ## Re-audit where each pinned signer comes from (needs network)
	@apks/provenance.sh

emulator: ## Check emulator prerequisites
	@emulator/build.sh prereqs

.PHONY: help check lint todo obtainium launcher-config updater-config manual update apks lock from-lock provenance emulator
