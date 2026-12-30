#!/usr/bin/env bash
# Builds a release tag on this Mac with xcodebuild and uploads it to TestFlight.
# GitHub runs it on the Mac mini through scripts/ship-gui.sh after each release.
#
# It only builds semver release tags (vX.Y.Z), from a throwaway git worktree, so
# the working tree is never touched. The tag is the app's version; the build
# number is the time (UTC), so it only ever goes up.
#
# The output format, the lock and .build-local/ are shared with the other apps'
# ship scripts and read by Ship Watch.
#
# Signing and upload use the App Store Connect key in ~/.appstoreconnect/eas.env.
# With SHIP_REPORT_SHA set, the build and the upload are reported as commit
# statuses on that commit (scripts/ship-report.sh).
#
# Usage: scripts/build-local.sh [ios] [options]
#   --ref <vX.Y.Z>     release tag to build (default: latest)
#   --no-submit        build only; leave the .ipa in .build-local/
#   --resubmit <file>  only upload an .ipa a ship already built
set -euo pipefail

REF=""
SUBMIT=1
RESUBMIT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    ios) ;;
    --ref) REF="$2"; shift ;;
    --no-submit) SUBMIT=0 ;;
    --resubmit) RESUBMIT="$2"; shift ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
  shift
done

REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO/.build-local"
APP="$(basename "$REPO")"
mkdir -p "$OUT"
. "$REPO/scripts/ship-report.sh"
die() { echo "error: $*" >&2; exit 1; }

[[ -f "$HOME/.appstoreconnect/eas.env" ]] && { set -a; . "$HOME/.appstoreconnect/eas.env"; set +a; }
KEY_ID="${EXPO_ASC_KEY_ID:-}" ISSUER="${EXPO_ASC_ISSUER_ID:-}" KEY="${EXPO_ASC_API_KEY_PATH:-}"
[[ -n "$KEY_ID" && -n "$ISSUER" && -f "$KEY" ]] || die "no App Store Connect key (~/.appstoreconnect/eas.env)"

upload() {
  local keydir="$HOME/.appstoreconnect/private_keys" out
  mkdir -p "$keydir"
  [[ -f "$keydir/AuthKey_$KEY_ID.p8" ]] || cp "$KEY" "$keydir/AuthKey_$KEY_ID.p8"
  # altool can fail and still exit 0. It also prints harmless ERROR lines when it works, so only its verdict counts.
  out="$(xcrun altool --upload-app --type ios --file "$1" --apiKey "$KEY_ID" --apiIssuer "$ISSUER" 2>&1)" || { echo "$out"; return 1; }
  echo "$out"
  grep -qE "UPLOAD SUCCEEDED|No errors uploading" <<<"$out"
}

# --- resubmit: upload an .ipa whose upload failed --------------------------
if [[ -n "$RESUBMIT" ]]; then
  [[ -f "$RESUBMIT" ]] || die "no such artifact: $RESUBMIT"
  [[ -n "$REF" ]] || REF="$(basename "$RESUBMIT" | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
  report_init "$REPO" || exit 1
  echo "[ios] ==> [ios] retrying the upload of $(basename "$RESUBMIT")"
  report "ios submit" pending "$REF retrying the upload"
  if upload "$RESUBMIT" 2>&1 | sed -u "s/^/[ios] /"; [[ ${PIPESTATUS[0]} -eq 0 ]]; then
    report "ios submit" success "$REF submitted"
    report_finish ""
    echo "[ios] ==> Done. Uploaded $(basename "$RESUBMIT")"
    exit 0
  fi
  report "ios submit" failure "$REF submit failed again, log on the Mac"
  report_finish ""
  echo "[ios] ==> FAILED: ios submit" >&2
  exit 1
fi

# --- machine-wide lock: one build at a time across every app ---------------
LOCK="${SHIP_LOCK:-$HOME/.ship.lock}"
HAVE_LOCK=0
WORKTREE=""
SUPERSEDED=0
acquire_lock() {
  local holder waited=0
  while ! mkdir "$LOCK" 2>/dev/null; do
    holder="$(cat "$LOCK/pid" 2>/dev/null || true)"
    if [[ -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then
      echo "==> clearing stale build lock (pid $holder gone)"; rm -rf "$LOCK"; continue
    fi
    if (( waited % 300 == 0 )); then
      echo "==> waiting for another build: $(cat "$LOCK/owner" 2>/dev/null || echo unknown)"
    fi
    sleep 15; waited=$((waited + 15))
  done
  HAVE_LOCK=1
  echo $$ > "$LOCK/pid"
  echo "$APP $REF" > "$LOCK/owner"
}
cleanup() {
  local rc=$?
  if [[ $SUPERSEDED -eq 1 ]]; then report_finish "superseded by a newer release"
  else report_finish "the build stopped (exit $rc), see the log on the Mac"; fi
  [[ $HAVE_LOCK -eq 1 ]] && rm -rf "$LOCK"
  if [[ -n "$WORKTREE" ]]; then git -C "$REPO" worktree remove --force "$WORKTREE" 2>/dev/null || true; fi
}
trap cleanup EXIT
# launchctl bootout, from a newer ship.
trap 'SUPERSEDED=1; exit 143' TERM

git -C "$REPO" fetch --tags --quiet || echo "warning: could not fetch tags, using local ones"
[[ -n "$REF" ]] || REF="$(git -C "$REPO" tag --list 'v*' --sort=-v:refname | head -1)"
[[ "$REF" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "--ref must be a semver tag like v1.2.0 (got '$REF')"
git -C "$REPO" rev-parse -q --verify "refs/tags/$REF" >/dev/null || die "tag $REF does not exist"

report_init "$REPO" || exit 1
# Ship Watch reads this to report a retried upload on the same commit.
[[ -n "${SHIP_REPORT_SHA:-}" ]] && echo "==> reporting to commit $SHIP_REPORT_SHA"
REPORT_STRICT=1 report "ios build" pending "$REF queued" || die "cannot post commit statuses"
[[ $SUBMIT -eq 1 ]] && report "ios submit" pending "$REF waiting for the build"
# Tells ship-gui.sh the ship is under way, so it can stop waiting.
[[ -n "${SHIP_READY:-}" ]] && echo ok > "$SHIP_READY"

acquire_lock

# --- build -----------------------------------------------------------------
WORKTREE="$(mktemp -d "${TMPDIR:-/tmp}/timers-build.XXXXXX")"
echo "==> Building $REF in $WORKTREE"
git -C "$REPO" worktree add --detach "$WORKTREE" "$REF" >/dev/null
IPA="$OUT/timers-$REF-ios-$(date +%Y%m%d-%H%M%S).ipa"
BUILD="$(date -u +%Y%m%d%H%M)"
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER")

build() {
  # The tags are the ones Ship Watch reads to say what a build is doing.
  echo "[RUN_FASTLANE] archiving ${REF#v} ($BUILD)"
  # Archived without a development certificate: the mini has none, and Xcode
  # would offer to revoke an existing one to make it. The ad hoc signatures only
  # carry the entitlements; the export signs with Apple's cloud certificate.
  xcodebuild -quiet -project "$WORKTREE/app/Timers.xcodeproj" -scheme Timers -configuration Release \
    -destination "generic/platform=iOS" -derivedDataPath "$WORKTREE/build" -archivePath "$WORKTREE/Timers.xcarchive" \
    CODE_SIGNING_ALLOWED=NO MARKETING_VERSION="${REF#v}" CURRENT_PROJECT_VERSION="$BUILD" archive || return 1
  local app="$WORKTREE/Timers.xcarchive/Products/Applications/Timers.app" config="$WORKTREE/app/Config" part rights
  # The App Clip's id isn't registered with Apple, and this key can't do it, so signing it fails the whole build. Once
  # com.beezyworks.timers.Clip is registered (see the README), take this line out.
  rm -rf "$app/AppClips"
  # Inside out: signing a bundle seals what is in it.
  for part in "$app"/Watch/Watch.app/PlugIns/*.appex "$app/Watch/Watch.app" "$app"/PlugIns/*.appex "$app"/AppClips/*.app; do
    [[ -e "$part" ]] || continue
    # Only the complication gets pushes of its own.
    rights=Extension
    [[ "$part" == */WatchWidget.appex ]] && rights=WatchWidget
    [[ "$part" == */AppClips/* ]] && rights=Clip
    codesign -f -s - --entitlements "$config/$rights.entitlements" "$part" || return 1
  done
  codesign -f -s - --entitlements "$config/Timers.entitlements" "$app" || return 1
  echo "[PREPARE_ARTIFACTS] signing for the App Store"
  xcodebuild -quiet -exportArchive -archivePath "$WORKTREE/Timers.xcarchive" -exportPath "$WORKTREE/export" \
    -exportOptionsPlist "$WORKTREE/scripts/export-options.plist" "${AUTH[@]}" || return 1
  mv "$WORKTREE"/export/*.ipa "$IPA"
}

echo "[ios] ==> [ios] building (production)"
report "ios build" pending "$REF building"
STARTED=$SECONDS
if build 2>&1 | sed -u "s/^/[ios] /"; [[ ${PIPESTATUS[0]} -ne 0 ]]; then
  report "ios build" failure "$REF failed after $(((SECONDS - STARTED) / 60))m, log on the Mac"
  [[ $SUBMIT -eq 1 ]] && report "ios submit" error "$REF not submitted: the build failed"
  echo "==> FAILED: ios build" >&2
  exit 1
fi
echo "[ios] ==> [ios] artifact: $IPA"
report "ios build" success "$REF built in $(((SECONDS - STARTED) / 60))m"

if [[ $SUBMIT -eq 1 ]]; then
  echo "[ios] ==> [ios] submitting"
  report "ios submit" pending "$REF submitting"
  if upload "$IPA" 2>&1 | sed -u "s/^/[ios] /"; [[ ${PIPESTATUS[0]} -ne 0 ]]; then
    report "ios submit" failure "$REF submit failed, log on the Mac"
    echo "==> FAILED: ios submit" >&2
    exit 1
  fi
  report "ios submit" success "$REF submitted"
fi
echo "==> Done. Artifacts in $OUT"
