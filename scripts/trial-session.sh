#!/bin/bash
# The CereaTrial session on your Mac: about 20 minutes, one question at a time.
#
#   bash scripts/trial-session.sh            from a source checkout (needs Xcode), or from the
#                                            unpacked files of a CI run (no Xcode)
#   bash scripts/trial-session.sh --clean    removes everything the session made
#
# It never touches /Applications/Cerea.app, the Cerea desktop app's data or galopin's own directory.
# docs/trial.md explains each step.
set -euo pipefail

SCRIPT_DIR=$(cd -P "$(dirname "$0")" && pwd)
ROOT=$(dirname "$SCRIPT_DIR")
# shellcheck source=trial-keychain.sh
. "$SCRIPT_DIR/trial-keychain.sh"
# shellcheck source=trial-host.sh
. "$SCRIPT_DIR/trial-host.sh"

SUPPORT="$HOME/Library/Application Support/CereaTrial"
SIGNING="$HOME/Library/Application Support/CereaTrial-signing"
WORK="$HOME/Library/Caches/CereaTrial-build"
INSTALL="$HOME/Applications/CereaTrial"
DOCUMENTS="$HOME/Documents/CereaTrial"
REPORT="$SUPPORT/report"

say() { printf '\n%s\n' "$*"; }
die() { echo "trial-session: $*" >&2; exit 1; }
wait_key() { printf '%s' "${1:-Press Return when done. }"; read -r _ </dev/tty; }

# ask <question> <choices>: one letter of the choices.
ask() {
  local reply=""
  while true; do
    printf '%s [%s] ' "$1" "$2" >&2
    read -r reply </dev/tty
    case $reply in ?) case $2 in *"$reply"*) printf '%s' "$reply"; return ;; esac ;; esac
  done
}

trial_binary() { printf '%s' "$INSTALL/cert/CereaTrial.app/Contents/MacOS/CereaTrial"; }

# note <id> <part> <title> <question>: a yes/no answer goes into the report.
note() {
  local answer status=fail
  answer=$(ask "$4" yns)
  case $answer in y) status=pass ;; s) status=notrun ;; esac
  "$(trial_binary)" --note "$REPORT" "$1" "$2" "$status" "$3" "answered by hand" >/dev/null
}

quit_trial() {
  # The apps first: on SIGTERM each ends its own galopin, which can take about 20 s. Then what a
  # killed app or an unattended check left running.
  stop_programs 30 "$INSTALL/cert/CereaTrial.app/Contents/MacOS/CereaTrial" \
    "$INSTALL/adhoc/CereaTrial.app/Contents/MacOS/CereaTrial" \
    || die "CereaTrial is still running and could not be stopped. Nothing more was done."
  local left=() file
  while IFS= read -r file; do left[${#left[@]}]=$file; done <<<"$(trial_programs "$SUPPORT")"
  stop_programs 10 "${left[@]}" || die "a program of the trial is still running. Nothing more was done."
}

open_and_wait() { # <app> <what to do>
  quit_trial
  # `open`, so that macOS asks about the app and not about this terminal.
  /usr/bin/open -n "$1"
  say "$2"
  wait_key "Press Return when done (the app is closed for you). "
  quit_trial
}

clean() {
  say "This removes what the trial made: the app, its data, its test folder in Documents, its"
  echo "certificate and keychain items, and the permissions given to it."
  if [ -f "$SUPPORT/galopin/credentials.json" ]; then
    say "FIRST, in Cerea, remove the computer the trial added:"
    echo "  name: $(scutil --get ComputerName 2>/dev/null || hostname)"
    if [ -f "$SUPPORT/galopin/machine-id" ]; then echo "  id:   $(head -c 64 "$SUPPORT/galopin/machine-id")"; fi
    echo "  added: $(stat -f '%Sm' "$SUPPORT/galopin/credentials.json")"
    echo "If the Cerea desktop app is also paired on this Mac it has the same name: go by the date."
    wait_key "Press Return when the computer is removed (or if you never paired). "
  fi
  quit_trial
  local signing_left=no
  if [ -d "$SIGNING" ]; then "$SCRIPT_DIR/make-signing-cert.sh" remove || signing_left=yes; fi
  local id
  for id in org.cerea.trial org.cerea.trial.adhoc; do
    tccutil reset All "$id" >/dev/null 2>&1 || true
    remove_paths "$HOME/Library/Caches/$id" "$HOME/Library/WebKit/$id" "$HOME/Library/HTTPStorages/$id" \
      "$HOME/Library/Saved Application State/$id.savedState" "$HOME/Library/Preferences/$id.plist"
  done
  while security delete-generic-password -s org.cerea.trial.probe >/dev/null 2>&1; do :; done
  remove_paths "$SUPPORT" "$WORK" "${TMPDIR:-/tmp}/CereaTrial-files"
  # Only the folders the trial made and marked as its own.
  local folder
  for folder in "$DOCUMENTS" "$INSTALL"; do
    if [ -f "$folder/.cerea-trial" ]; then
      # The mark goes last: without it a second --clean would not touch what the first one left.
      find "$folder" -mindepth 1 -maxdepth 1 ! -name .cerea-trial -exec rm -rf {} + || true
      if [ -z "$(find "$folder" -mindepth 1 -maxdepth 1 ! -name .cerea-trial)" ]; then
        remove_paths "$folder"
      else
        NOT_REMOVED[${#NOT_REMOVED[@]}]=$folder
      fi
    elif [ -e "$folder" ]; then
      echo "Left $folder alone: the trial did not make it."
    fi
  done
  if [ -f "$ROOT/Trial/project.yml" ]; then
    remove_paths "$ROOT/Trial/CereaTrial.xcodeproj" "$ROOT/Trial/Generated" "$ROOT/Trial/Vendor/web/"*.js \
      "$ROOT/Trial/Vendor/web/LICENSES.txt"
  fi
  say "What stays, because it is not only the trial's:"
  echo "  goose's sessions, in ~/.local/share/goose/sessions (with those of your own goose);"
  echo "  what uv downloaded for Vibe, in ~/.cache/uv and ~/.local/share/uv;"
  echo "  after a build from source, Go's and Xcode's own settings and logs."
  echo "Copies of the app that you unpacked yourself (Downloads, for instance) can be deleted by hand."
  if [ "$signing_left" = yes ]; then
    say "NOT all removed: the signing certificate (see above). Run  bash $SCRIPT_DIR/make-signing-cert.sh remove  again."
  fi
  if [ ${#NOT_REMOVED[@]} -gt 0 ]; then
    say "NOT all removed. Delete these by hand, or run --clean again:"
    printf '  %s\n' "${NOT_REMOVED[@]}"
  fi
  if [ "$signing_left" = yes ] || [ ${#NOT_REMOVED[@]} -gt 0 ]; then exit 1; fi
  say "Done."
}

# remove_paths <path>...: a failure does not end --clean; what is still there is noted.
NOT_REMOVED=()
remove_paths() {
  local path
  for path in "$@"; do
    rm -rf "$path" || true
    if [ -e "$path" ] || [ -L "$path" ]; then NOT_REMOVED[${#NOT_REMOVED[@]}]=$path; fi
  done
}

case ${1:-} in
  --clean) clean; exit 0 ;;
  "") ;;
  *) die "usage: trial-session.sh [--clean]" ;;
esac

[ "$(uname)" = Darwin ] || die "this needs a Mac"
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || die "this needs macOS 14 or newer"

claim_folder "$INSTALL" || die "$INSTALL already exists and was not made by this trial. Rename or move it, then run again."
mkdir -p "$SUPPORT"
chmod 700 "$SUPPORT"

# Where the two builds come from: zips made for this processor, else built from source.
ARCH=$(host_arch)
found=0
ZIPS=$(zips_for "$ARCH" "$ROOT" "$ROOT/zips" "$SCRIPT_DIR") || found=$?
[ "$found" -ne 2 ] || exit 1
APPS="$SUPPORT/apps"
if [ -n "$ZIPS" ]; then
  say "Step 0 (1 minute): unpacking the builds made by CI."
  rm -rf "$APPS"
  for family in adhoc cert; do
    for number in 1 2; do
      zip="$ZIPS/CereaTrial-$ARCH-$family-$number.zip"
      [ -f "$zip" ] || die "missing $zip"
      mkdir -p "$APPS/$family/$number"
      /usr/bin/ditto -x -k "$zip" "$APPS/$family/$number"
      # So that the scripted checks can start them; you try the first opening yourself in step 2.
      xattr -dr com.apple.quarantine "$APPS/$family/$number" 2>/dev/null || true
    done
  done
else
  [ -f "$ROOT/Trial/project.yml" ] || die "no CereaTrial zips and no source checkout here"
  command -v xcodebuild >/dev/null && xcodebuild -version >/dev/null 2>&1 || die "Xcode is needed to build from source"
  say "Step 0 (about 5 minutes): building the app twice. Nothing to do meanwhile."
  "$SCRIPT_DIR/make-signing-cert.sh" create
  "$SCRIPT_DIR/trial-build.sh" --work "$WORK" --signing-dir "$SIGNING"
  APPS="$WORK/apps/$ARCH"
  ZIPS="$WORK/zips"
fi

say "Step 1 (1 minute, nothing to do): the signatures and the keychain."
rm -rf "$REPORT"
quit_trial
signing_checks "$APPS" "$INSTALL" "$REPORT"

say "Step 2 (2 minutes): opening an app that Apple has not checked, as users would."
if xattr -p com.apple.quarantine "$ZIPS/CereaTrial-$ARCH-cert-1.zip" >/dev/null 2>&1; then
  echo "In the Finder window that opens: double-click CereaTrial-$ARCH-cert-1.zip, then double-click the CereaTrial"
  echo "that appears. If macOS blocks it: System Settings, Privacy & Security, 'Open Anyway'. Then quit it."
  /usr/bin/open -R "$ZIPS/CereaTrial-$ARCH-cert-1.zip"
  wait_key
  answer=$(ask "Did it open straight away (d), only after Open Anyway (a), or not at all (n)?" dan)
  case $answer in
    d) status=pass; detail="opened straight away" ;;
    a) status=pass; detail="blocked first, then opened with Open Anyway" ;;
    n) status=fail; detail="could not be opened" ;;
  esac
  "$(trial_binary)" --note "$REPORT" signing.gatekeeper signing "$status" "A downloaded, unnotarised build can be opened" "$detail" >/dev/null
else
  echo "Skipped: these files were not downloaded by a browser, so macOS would not check them."
  "$(trial_binary)" --note "$REPORT" signing.gatekeeper signing notrun "A downloaded, unnotarised build can be opened" \
    "the files carried no quarantine mark" >/dev/null
fi

say "Step 3 (about 6 minutes): the checks that run by themselves."
echo "Windows open and scroll. Leave the Mac alone, plugged in, until the terminal speaks again."
echo "If macOS asks to let CereaTrial (or Terminal) accept connections or find devices on your network, allow it:"
echo "the checks listen on this Mac only."
wait_key "Press Return to start. "
"$(trial_binary)" --auto "$REPORT" || echo "Some checks failed: they are in the report. The session goes on."

say "Step 4 (4 minutes): what a second build keeps."
for family in cert adhoc; do
  app="$INSTALL/$family/CereaTrial.app"
  quit_trial
  rm -rf "$app"
  /usr/bin/ditto "$APPS/$family/1/CereaTrial.app" "$app"
  open_and_wait "$app" "Build 1 ($family). Tab '2. Second build', press 'Ask for permissions' and allow everything macOS asks."
  rm -rf "$app"
  /usr/bin/ditto "$APPS/$family/2/CereaTrial.app" "$app"
  open_and_wait "$app" "Build 2 is now in its place. Same tab, press 'Check permissions'. Watch whether macOS asks anything."
  note "permission.$family.silent" signing "Build 2 asked nothing again ($family)" "Did build 2 work WITHOUT macOS asking you anything? (s = skip)"
done

say "Step 5 (2 minutes): selecting and copying in the long chat."
open_and_wait "$INSTALL/cert/CereaTrial.app" "Tab '3. Long chat'. For each of A and B: drag from the first line of one reply to its last, Command-C, 'Check what I copied'.
Then tab '4. Sealed content': the React artifact's button should count, and the MCP app should show 'sum: 5'."
note sealed.seen sealed "Both sealed samples are visibly working" "Did both sealed samples work? (s = skip)"

say "Step 6 (6 minutes): galopin with your Cerea server."
if [ "$(ask "Do it now? (y/n)" yn)" = y ]; then
  echo "In the app, tab '1. galopin':"
  echo "  a. type your Cerea address, 'Find server', 'Connect the test folder', sign in in the browser;"
  echo "  b. in Cerea, ask a chat to read hello.txt with the cerea-trial-files connector; then 'Check: connector used';"
  echo "  c. if your account may use coding agents: 'Add a coding agent', confirm the computer in Cerea, start a"
  echo "     session in its test folder and ask it to add 'banana' to notes.txt; then 'Check: file edited';"
  echo "  d. 'Stop galopin'."
  open_and_wait "$INSTALL/cert/CereaTrial.app" "Do a to d now. Keep the app open while you work in Cerea."
  note galopin.session galopin "The computer appeared in Cerea and answered" "Did Cerea see the computer and use it? (s = skip)"
fi

say "Finished. The report:"
"$(trial_binary)" --print "$REPORT"
say "Files: $REPORT/report.md and report.json"
/usr/bin/open -R "$REPORT/report.md"
say "When you have copied the report, remove everything with:  bash $0 --clean"
