#!/usr/bin/env bash
# Shared ADB transport for the shell-gated configuration providers.

# content write into an ingest URI, with a bounded retry for the moment right
# after `am start-user -w`: the user is already UNLOCKED, but its external
# storage and its package resolution land a little later. The provider then
# answers "External files directory unavailable", or the shell does not find
# the provider at all ("Could not find provider"). Measured in the full chain
# from the clean snapshot (2026-09-19): Cloud and Gadgets failed exactly
# there while Ops and Lab passed on the same run - a race, not a launcher
# error. Only those two messages are retried, for up to ~30 s; anything else
# is a real failure and fails at once. Deliberately WITHOUT the ash wrapper:
# it forces stdin from /dev/null, here stdin MUST be the file (adb shell v2
# is binary-safe). Sets WRITE_OUT (empty on success) and INGEST_RETRIES.
ingest_write() {   # $1=uri $2=file $3=uid
  local attempt=0
  INGEST_RETRIES=""
  INGEST_HINT=""
  _adb_args
  while :; do
    WRITE_OUT="$("$ADB" "${_AA[@]}" shell "content write --user $3 --uri $1" < "$2" 2>&1 | tr -d '\r')" || WRITE_OUT="${WRITE_OUT:-content write failed}"
    [ -z "$WRITE_OUT" ] && return 0
    case "$WRITE_OUT" in
      *"External files directory unavailable"*|*"Could not find provider"*)
        attempt=$((attempt+1))
        # Returned to the launcher caller.
        # shellcheck disable=SC2034
        INGEST_RETRIES=$attempt
        [ $attempt -ge 15 ] && return 1
        sleep 2;;
      # Not a race, so not retried: the app cannot create a file in its own
      # per-user external directory. That directory survives an uninstall and
      # keeps the ownership of the install that made it, so a build installed
      # with a different signer - release traded for debug, which is what
      # launcher work does - finds a directory it may not write to and every
      # upload into that zone fails for good. Measured 2026-09-24 on
      # emulator-5558: twelve attempts over 24s, always
      # "IOException: Permission denied" in File.createTempFile, and a
      # `pm clear` for that user fixed it immediately - but only while the
      # user was running. On a stopped user the same command prints Success
      # and changes nothing, because its storage is not mounted.
      #
      # Only the hint is given, never the command: `pm clear` also destroys the
      # arrangement somebody made on the device, and this step exists to
      # protect exactly that.
      *"getFileDescriptor()"*|*"Permission denied"*)
        # Returned to the launcher caller.
        # shellcheck disable=SC2034
        INGEST_HINT="the per-user data of $PKG is from an earlier install (different signer?). The user has to be RUNNING for the clear to take, it reports Success either way: adb -s ${ADB_SERIAL:-<serial>} shell am start-user -w $3 \&\& adb -s ${ADB_SERIAL:-<serial>} shell pm clear --user $3 $PKG"
        return 1;;
      *) return 1;;
    esac
  done
}
