#!/usr/bin/env bash
# Runs scripts/build-local.sh inside the logged-in user's GUI (Aqua) launchd
# domain instead of the calling shell. Over SSH the build has no GUI session,
# so codesign cannot reach the keychain and the watchOS widget fails with
# errSecInternalComponent. Needs the Mac to be logged in (screen may be locked).
#
# Each app+tag gets its own launchd label. A ship stops any other ship of the
# same app, since the newer release obsoletes it. Ships of different apps are
# left alone: build-local.sh queues them on a machine-wide lock.
#
# Returns once the ship is under way, not when it ends: GitHub's hosted runner
# loses its connection about 20 minutes into a job. The build reports how it
# went as commit statuses on SHIP_REPORT_SHA (default: the tag's commit).
#
# Usage: scripts/ship-gui.sh vX.Y.Z   (exits non-zero if the
# build could not start; the log is in ~/Library/Logs)
set -euo pipefail
REF="${1:?usage: ship-gui.sh vX.Y.Z}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
APP="$(basename "$REPO")"
LOG="$HOME/Library/Logs/$APP-ship-$REF.log"
if [[ -z "${SHIP_REPORT_SHA:-}" ]]; then
  git -C "$REPO" fetch --tags --quiet || true
  SHIP_REPORT_SHA="$(git -C "$REPO" rev-parse "refs/tags/$REF^{commit}")"
fi
READY="$(mktemp -u "${TMPDIR:-/tmp}/$APP-ship-ready.XXXXXX")"
DONE="$(mktemp -u "${TMPDIR:-/tmp}/$APP-ship-done.XXXXXX")"
LABEL="com.beezyworks.ship.$APP.${REF//[^A-Za-z0-9.]/_}"
PLIST="$(mktemp "${TMPDIR:-/tmp}/$LABEL.XXXXXX.plist")"
UIDN="$(id -u)"
chmod 600 "$PLIST"
: > "$LOG"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>RunAtLoad</key><true/>
  <!-- Time to report "superseded" before it is killed. -->
  <key>ExitTimeOut</key><integer>60</integer>
  <key>WorkingDirectory</key><string>$REPO</string>
  <key>EnvironmentVariables</key><dict>
    <key>SHIP_REPORT_SHA</key><string>$SHIP_REPORT_SHA</string>
    <key>SHIP_READY</key><string>$READY</string>
    <key>HOME</key><string>$HOME</string>
    <key>PATH</key><string>$PATH</string>
  </dict>
  <key>ProgramArguments</key><array>
    <string>/bin/zsh</string><string>-lc</string>
    <string>caffeinate -i scripts/build-local.sh ios --ref $REF; echo \$? &gt; $DONE</string>
  </array>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
PL
for old in $(launchctl list | awk -v p="com.beezyworks.ship.$APP." 'index($3, p) == 1 {print $3}'); do
  echo "==> stopping superseded ship $old"
  launchctl bootout "gui/$UIDN/$old" 2>/dev/null || true
done
launchctl bootstrap "gui/$UIDN" "$PLIST"
rm -f "$PLIST"
while [[ ! -s "$READY" && ! -s "$DONE" ]]; do
  if ! launchctl print "gui/$UIDN/$LABEL" >/dev/null 2>&1; then
    echo "==> $REF was superseded by a newer ship" >&2
    exit 1
  fi
  sleep 2
done
cat "$LOG"
if [[ ! -s "$READY" ]]; then
  RC="$(cat "$DONE")"; rm -f "$DONE"
  # It ended before it was under way, which is a failure unless it succeeded.
  exit "$RC"
fi
rm -f "$READY"
echo "==> $REF is building. Results: commit statuses on ${SHIP_REPORT_SHA:0:8}; log: $LOG"
