# 0002 — Work as a managed profile under Home

**Status:** accepted (2026-09-16)

## Context

The work zone was originally planned as an ordinary secondary user, like every
other zone — it isolates best that way. One everyday requirement broke that plan:
an incoming customer call should show a name, and the contacts that carry those
names live in the company's account.

Android resolves contacts across a profile boundary at ring time only for
**managed** profiles (`InCallController` branches on `isManagedProfile`). A
secondary user would leave every business call showing a bare number, unless
company contacts were copied into the private zone — which is exactly what the
zone model exists to prevent.

## Decision

Work is a managed profile under Home, not a secondary user. Its profile owner is
Shelter (`net.typeblog.shelter`), a local open-source profile owner.

A 2023 GrapheneOS report described Intune Company Portal failing to create a
work profile while reporting that Google Play Store was missing. The issue
discussion explains that a new work profile cannot use Play from its parent
and that GrapheneOS does not preinstall sandboxed Play in the new profile.
This informed the choice to use Shelter for the local profile. Employer-managed
enrollment compatibility depends on the employer's provisioning flow and
policies. [GrapheneOS issue #1938](https://github.com/GrapheneOS/os-issue-tracker/issues/1938).

`00-profiles.sh` installs that one package from the catalog itself rather than
relying on `10-apps.sh` having run first, because on a fresh device it has not.
Android sets `no_install_unknown_sources` when it assigns a managed profile
owner. Once Work is running, the step invokes Shelter's `FINALIZE_PROVISION`
activity in Work if that restriction is effective. It checks the effective
policy for the Work user before reporting success. Clearing the restriction
lets the user authorize sandboxed Play as an install source in Work.

## Consequences

- Business calls show names; no company contact is copied into Home.
- **Work isolates more weakly than a secondary user.** It runs alongside its
  parent and the framework deliberately opens channels between them. This is
  acceptable only because those apps already hold all the company's data.
- Shelter's finalization replaces the profile owner's cross-profile intent
  filters with Shelter's own. These include intents for communicating with
  Shelter in Work and Work-to-Home filters for web links and sharing. It also
  sets `allow_parent_profile_app_linking`, which lets matching Home apps
  handle links from Work when they declare a host. Android still resolves
  individual links using its normal rules.
- Work does not consume one of the three running slots — profiles of the current
  user are started unconditionally.
- Only one managed profile exists per device, so this slot is spent. A second
  "work-like" container would have to be an ordinary zone.
- Whether MAM policies behave inside it is untested; that needs real hardware with
  sandboxed Play.
