# 0014 — Home is the Owner profile

**Status:** accepted (2026-12-01)

## Context

Home is the everyday workspace for calls and messages. The dialer needs to
resolve incoming numbers against contacts in the managed Work profile, as
described in [0002](0002-work-as-managed-profile.md). Private Space is a child
profile of the main user. A secondary Home user would need an explicit
allowance for calls and SMS, and Private Space would stay under the main user.
See [Android multi-user behavior](https://source.android.com/docs/devices/admin/multi-user)
and [Private Space](https://source.android.com/docs/security/features/private-space).

## Decision

Keep Home as the Owner and main user (user 0) on the provisioned phone. Use
Home for telephony, attach managed Work to Home, and create Private Space
under Home when enabled. The Home dialer can then resolve Work caller names
through Android without copying the contacts into Home.

Place infrastructure administration in the separate Ops user. Ops contains
the business VPN and management access, stays stopped between sessions, and
uses GrapheneOS fingerprint unlock with a second-factor PIN.

## Consequences

- Everyday calls, the managed Work profile, and Private Space are available
  from Home without switching users. Work retains the cross-profile channels
  documented in [0002](0002-work-as-managed-profile.md).
- Ops separates infrastructure credentials and tools. Ending its session
  stops its apps and returns its encrypted data to rest.
- Android device administration remains with Home. The Owner controls ADB,
  device-wide USB settings, and creation and removal of users. These
  controls stay reachable from the everyday workspace, and putting
  infrastructure administration in Ops does not reduce the Owner's
  authority over the phone.
