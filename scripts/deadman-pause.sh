#!/usr/bin/env bash
# Pauses the healthchecks.io check so tearing the cluster down does not page the owner.
# The first Watchdog ping after the next up.sh resumes it (healthchecks.io default behaviour).
# Needs a read-write API key in ~/.secrets/healthchecks-api-key; never fails the caller.
set -uo pipefail
URL_F=~/.secrets/healthchecks-ping-url; KEY_F=~/.secrets/healthchecks-api-key
[ -s "$URL_F" ] || exit 0                       # dead-man's switch not configured
if [ ! -s "$KEY_F" ]; then
  echo "WARN: no $KEY_F, so the healthchecks.io check is not paused and will report DOWN." >&2; exit 0
fi
UUID=$(sed -E 's#^https://hc-ping\.com/##' "$URL_F")
# The key goes in through a here-string header file, so it never appears in the process list.
if curl -fsS -m 15 -o /dev/null -X POST -H @- "https://healthchecks.io/api/v3/checks/$UUID/pause" \
     <<<"X-Api-Key: $(cat "$KEY_F")"; then
  echo "Dead-man's switch paused (resumes on the next ping)."
else
  echo "WARN: could not pause the healthchecks.io check; it may report DOWN." >&2
fi
exit 0
