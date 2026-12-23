# Sourced by build-local.sh. Posts how each part of a ship went as GitHub commit
# statuses ("ship/ios build", "ship/android submit"...) on SHIP_REPORT_SHA, so
# the CI job can return as soon as the build has started. Does nothing unless
# SHIP_REPORT_SHA is set (ship-gui.sh sets it).
#
# The state is kept in files because the platforms build in subshells.

REPORT_DIR=""

report_init() {
  [[ -n "${SHIP_REPORT_SHA:-}" ]] || return 0
  REPORT_REPO="$(git -C "$1" remote get-url origin | sed -E 's#.*github\.com[:/]##; s#\.git$##')"
  REPORT_TOKEN="$(gh auth token --user "${REPORT_REPO%%/*}" 2>/dev/null || gh auth token)" ||
    { echo "error: no GitHub token to report with (run: gh auth login)" >&2; return 1; }
  REPORT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ship-report.XXXXXX")"
}

# report <name> <pending|success|failure|error> <description>
# A status that can't be posted never stops a build, unless REPORT_STRICT=1.
report() {
  [[ -n "$REPORT_DIR" ]] || return 0
  echo "$2" > "$REPORT_DIR/$1"
  local try
  for try in 1 2 3; do
    GH_TOKEN="$REPORT_TOKEN" gh api "repos/$REPORT_REPO/statuses/$SHIP_REPORT_SHA" \
      -f state="$2" -f context="ship/$1" -f description="${3:0:140}" >/dev/null && return 0
    sleep "$try"
  done
  echo "warning: could not report ship/$1 $2" >&2
  return "${REPORT_STRICT:-0}"
}

# Whatever is still pending when the build exits never finished.
report_finish() {
  [[ -n "$REPORT_DIR" ]] || return 0
  local f
  for f in "$REPORT_DIR"/*; do
    [[ -f "$f" && "$(cat "$f")" == pending ]] && report "$(basename "$f")" error "$1"
  done
  rm -rf "$REPORT_DIR"
}
