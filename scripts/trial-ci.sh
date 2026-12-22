#!/bin/bash
# Everything of the trial that runs unattended: certificate, two builds signed two ways, the signing
# and keychain checks, then `CereaTrial --auto`. Exits non-zero when a check that counts fails.
#
#   trial-ci.sh <work dir>
set -euo pipefail

SCRIPT_DIR=$(cd -P "$(dirname "$0")" && pwd)
# shellcheck source=trial-keychain.sh
. "$SCRIPT_DIR/trial-keychain.sh"
[ $# -eq 1 ] || { echo "usage: trial-ci.sh <work dir>" >&2; exit 2; }
mkdir -p "$1"
WORK=$(cd -P "$1" && pwd)
REPORT="$WORK/report"
rm -rf "$REPORT"

# A certificate made for this run only; it goes when the run ends.
"$SCRIPT_DIR/make-signing-cert.sh" create --dir "$WORK/signing"
trap '"$SCRIPT_DIR/make-signing-cert.sh" remove --dir "$WORK/signing" || true' EXIT

"$SCRIPT_DIR/trial-build.sh" --work "$WORK" --signing-dir "$WORK/signing"
signing_checks "$WORK/apps" "$WORK/installed" "$REPORT"

status=0
"$WORK/installed/cert/CereaTrial.app/Contents/MacOS/CereaTrial" --auto "$REPORT" || status=$?
[ -f "$REPORT/report.md" ] || { echo "trial-ci: no report was written" >&2; exit 1; }
exit "$status"
