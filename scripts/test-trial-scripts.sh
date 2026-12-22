#!/bin/bash
# Tests of the trial's shell scripts, with stand-ins for the Mac's tools. Runs on Linux and macOS
# and touches nothing outside its own temporary directory.
#
#   bash scripts/test-trial-scripts.sh [directory of the scripts to test]
set -uo pipefail

SCRIPTS=$(cd -P "${1:-$(dirname "$0")}" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/trial-scripts.XXXXXX")
T=$(cd -P "$T" && pwd)
STARTED=""
FAILED=0

cleanup() {
  local pid
  for pid in $STARTED; do kill -KILL "$pid" 2>/dev/null; done
  rm -rf "$T"
}
trap cleanup EXIT

check() { # <what> <command>...
  local what=$1
  shift
  if "$@" >"$T/last" 2>&1; then echo "ok   $what"; else echo "FAIL $what"; sed 's/^/     /' "$T/last"; FAILED=1; fi
}
not() { ! "$@"; }
# Running, not merely unreaped.
alive() {
  kill -0 "$1" 2>/dev/null || return 1
  [ ! -r "/proc/$1/stat" ] || [ "$(sed 's/.*) //' "/proc/$1/stat" | cut -c1)" != Z ]
}

# Stand-ins -------------------------------------------------------------------------------------

mkdir -p "$T/bin" "$T/copy/scripts" "$T/fake"
cat >"$T/fake/security" <<'FAKE'
#!/bin/bash
echo "$*" >>"$FAKE_DIR/security.log"
case "$1 $2" in
  "list-keychains -d")
    if [ "${4:-}" = -s ]; then exit 0; fi
    case $(cat "$FAKE_DIR/list-mode") in
      ok) echo '    "/Users/x/Library/Keychains/login.keychain-db"' ;;
      empty) ;;
      fail) exit 1 ;;
    esac ;;
  "-i ")
    while read -r line; do
      case $line in create-keychain*) file=${line%\"}; : >"${file##*\"}" ;; esac
    done ;;
  delete-keychain*) rm -f "$2" ;;
  delete-generic-password*) exit 44 ;;
esac
exit 0
FAKE
cat >"$T/fake/codesign" <<'FAKE'
#!/bin/bash
exit "$(cat "$FAKE_DIR/codesign-status")"
FAKE
chmod +x "$T/fake/security" "$T/fake/codesign"
export FAKE_DIR="$T/fake"
sed -e "s#/usr/bin/security#$T/fake/security#g" -e "s#/usr/bin/codesign#$T/fake/codesign#g" \
  -e 's#\[ "$(uname)" = Darwin \]#true#' "$SCRIPTS/make-signing-cert.sh" >"$T/copy/scripts/make-signing-cert.sh"

cert() { bash "$T/copy/scripts/make-signing-cert.sh" "$1" --dir "$T/signing"; }
reset_cert() {
  rm -rf "$T/signing" "$T/fake/security.log"
  echo "${1:-ok}" >"$T/fake/list-mode"
  echo 0 >"$T/fake/codesign-status"
}
list_written() { grep -q '^list-keychains -d user -s' "$T/fake/security.log"; }
secrets_left() { ls "$T/signing"/tmp.* "$T/signing"/probe.* >/dev/null 2>&1; }

# The certificate script ------------------------------------------------------------------------

for mode in fail empty; do
  reset_cert $mode
  check "create stops when the keychain search list is $mode" not cert create
  check "  and does not write one" not list_written
done

reset_cert
check "create works" cert create
check "  keeping the login keychain in the list" grep -q '^list-keychains -d user -s /Users/x/Library/Keychains/login.keychain-db' "$T/fake/security.log"

for mode in fail empty; do
  echo $mode >"$T/fake/list-mode"
  rm -f "$T/fake/security.log"
  check "remove stops when the search list is $mode" not cert remove
  check "  writing no list" not list_written
  check "  and keeping the keychain" test -f "$T/signing/cereatrial.keychain-db"
done

reset_cert
echo 1 >"$T/fake/codesign-status"
check "create fails when codesign does" not cert create
check "  leaving no temporary secrets" not secrets_left
check "  and no identity" test ! -f "$T/signing/identity"
# As an interrupted run would leave it: a temporary secret beside a keychain.
mkdir -p "$T/signing/tmp.left"
echo secret >"$T/signing/tmp.left/p12-password"
echo 0 >"$T/fake/codesign-status"
check "create again over that works" cert create
check "  with an identity" test -s "$T/signing/identity"
check "  and no temporary secrets" not secrets_left

echo mine >"$T/signing/stray"
check "remove says what it left" not cert remove
cp "$T/last" "$T/said"
check "  naming it" grep -q stray "$T/said"
check "  with the key gone" test ! -f "$T/signing/key.pem"
rm "$T/signing/stray"
check "remove then finishes" cert remove
check "  and the directory is gone" test ! -e "$T/signing"

# --clean ---------------------------------------------------------------------------------------

export HOME="$T/home"
INSTALL="$HOME/Applications/CereaTrial"
DOCUMENTS="$HOME/Documents/CereaTrial"
# From a copy: in a source checkout --clean also removes the generated project and downloads.
mkdir -p "$T/clean/scripts"
cp "$SCRIPTS"/*.sh "$T/clean/scripts/"
printf '#!/bin/bash\nexit 0\n' >"$T/fake/tccutil"
chmod +x "$T/fake/tccutil"
clean() { PATH="$T/fake:$PATH" TMPDIR="$T/tmp" bash "$T/clean/scripts/trial-session.sh" --clean; }

mkdir -p "$INSTALL" "$DOCUMENTS"
echo mine >"$INSTALL/mine"
echo mine >"$DOCUMENTS/notes.txt"
# Something that only has a file of the trial on its command line, as an editor would.
editor=$( (bash -c 'sleep 60; true' "$INSTALL/report.md" >/dev/null 2>&1 & echo $!) )
STARTED="$STARTED $editor"
check "--clean runs" clean
check "  leaving a program that only names a trial file" alive "$editor"
check "  leaving an Applications folder it did not make" test -f "$INSTALL/mine"
check "  leaving a Documents folder it did not make" test -f "$DOCUMENTS/notes.txt"

: >"$INSTALL/.cerea-trial"
: >"$DOCUMENTS/.cerea-trial"
check "--clean runs again" clean
check "  removing the folders that are marked" test ! -e "$INSTALL" -a ! -e "$DOCUMENTS"

# An rm that cannot remove what has "stuck" in its name.
mkdir -p "$T/stuck-rm"
cat >"$T/stuck-rm/rm" <<'FAKE'
#!/bin/bash
status=0
for arg in "$@"; do
  case $arg in
    -*) ;;
    *) if [ -n "$(find "$arg" -name '*stuck*' 2>/dev/null)" ]; then echo "rm: $arg: not permitted" >&2; status=1; else /bin/rm -rf "$arg"; fi ;;
  esac
done
exit $status
FAKE
chmod +x "$T/stuck-rm/rm"
SUPPORT="$HOME/Library/Application Support/CereaTrial"
mkdir -p "$SUPPORT" "$INSTALL" "$DOCUMENTS"
: >"$SUPPORT/stuck"
: >"$INSTALL/.cerea-trial"
: >"$INSTALL/stuck"
: >"$DOCUMENTS/.cerea-trial"
PATH="$T/stuck-rm:$PATH" clean >"$T/said" 2>&1
check "--clean fails when something cannot be removed" test $? -eq 1
check "  saying which" grep -qx "  $SUPPORT" "$T/said"
check "  each of them" grep -qx "  $INSTALL" "$T/said"
check "  after removing the rest" test ! -e "$DOCUMENTS"
check "  keeping the mark for the next run" test -f "$INSTALL/.cerea-trial"
check "  and not claiming to be done" not grep -qx "Done." "$T/said"
rm "$SUPPORT/stuck" "$INSTALL/stuck"
check "the next --clean finishes" clean
check "  with everything gone" test ! -e "$INSTALL" -a ! -e "$SUPPORT"

# The shared functions --------------------------------------------------------------------------

if [ -f "$SCRIPTS/trial-host.sh" ]; then
  # shellcheck source=trial-host.sh
  . "$SCRIPTS/trial-host.sh"

  check "a folder that is not there is made and marked" claim_folder "$T/claim/a"
  check "  and accepted again" claim_folder "$T/claim/a"
  mkdir -p "$T/claim/b"
  check "a folder that was there is refused" not claim_folder "$T/claim/b"
  check "  and not marked" test ! -e "$T/claim/b/.cerea-trial"
  ln -s "$T/claim/a" "$T/claim/link"
  check "a link is refused" not claim_folder "$T/claim/link"

  cat >"$T/fake/sysctl" <<'FAKE'
#!/bin/bash
[ -f "$FAKE_DIR/arm" ] && echo 1
FAKE
  chmod +x "$T/fake/sysctl"
  arch_of() { PATH="$T/fake:$PATH" host_arch; }
  : >"$T/fake/arm"
  check "Apple silicon is seen, whatever uname says" test "$(arch_of)" = arm64
  rm "$T/fake/arm"
  check "Intel is seen" test "$(arch_of)" = x86_64
  rm "$T/fake/sysctl"

  printf '%s\n' "ld: warning: something else" >"$T/build.log"
  check "a build log with other warnings passes" no_near_misses "$T/build.log"
  echo "a.swift:1:6: warning: instance method nearly matches optional requirement of protocol" >>"$T/build.log"
  check "one with a near miss fails" not no_near_misses "$T/build.log"

  mkdir -p "$T/zips"
  : >"$T/zips/CereaTrial-x86_64-cert-1.zip"
  check "the zips for this processor are found" test "$(zips_for x86_64 "$T/none" "$T/zips")" = "$T/zips"
  zips_for arm64 "$T/zips" >"$T/out" 2>"$T/err"
  check "zips for another processor stop it" test $? -eq 2
  check "  saying which" grep -q 'for x86_64, but this Mac is arm64' "$T/err"
  zips_for arm64 "$T/none" >/dev/null 2>&1
  check "no zips at all is not a mismatch" test $? -eq 1

  # A stand-in ps: the table holds "pid<TAB>executable", for real processes.
  cat >"$T/fake/ps" <<'FAKE'
#!/bin/bash
alive() { kill -0 "$1" 2>/dev/null && [ "$(sed 's/.*) //' "/proc/$1/stat" 2>/dev/null | cut -c1)" != Z ]; }
want=""
all="$*"
case " $all " in *" -p "*) want=${all##*-p } ;; esac
while IFS=$'\t' read -r pid path; do
  alive "$pid" || continue
  if [ -n "$want" ]; then
    [ "$pid" = "$want" ] && echo "$path"
  else
    echo "$pid $(id -u) $path"
  fi
done <"$FAKE_DIR/table"
FAKE
  chmod +x "$T/fake/ps"
  APP="$T/Library/Application Support/CereaTrial/bin/galopin"
  start() { ( bash -c "$1" >/dev/null 2>&1 & echo $! ); }
  polite=$(start 'exec sleep 60')
  stubborn=$(start 'trap "" TERM; while :; do sleep 0.1; done')
  other=$(start 'exec sleep 60')
  STARTED="$STARTED $polite $stubborn $other"
  printf '%s\t%s\n' "$polite" "$APP" "$stubborn" "$APP" "$other" "/usr/bin/vim $APP" >"$T/fake/table"
  sleep 0.3
  check "programs are matched by their whole executable path" test "$(PATH="$T/fake:$PATH" pids_of "$APP" | wc -l | tr -d ' ')" = 2
  stop() { PATH="$T/fake:$PATH" stop_programs 1 "$APP"; }
  check "they are stopped, by force when need be, and waited for" stop
  check "  the one that ignores SIGTERM too" not alive "$stubborn"
  check "  and nothing else" alive "$other"

  rm -f "$T/fake/ps"

  # lsof, the real one: a program is found by the file it runs, whatever it calls itself.
  if command -v lsof >/dev/null 2>&1 || [ -x /usr/sbin/lsof ]; then
    sleeper=$(command -v sleep)
    support="$T/Application Support/CereaTrial"
    node="$support/node/24.0.0/bin/node"
    mkdir -p "$(dirname "$node")" "$support/bin/galopin-goose" "$support/bin/galopin-vibe/venv/lib" "$T/own"
    cp "$sleeper" "$node"
    cp "$sleeper" "$T/own/node"
    [ "$(uname)" != Darwin ] || codesign --force --sign - "$node" "$T/own/node" 2>/dev/null
    renamed=$( (bash -c 'exec -a node "$1" 60' _ "$node" >/dev/null 2>&1 & echo $!) )
    another=$( (bash -c 'exec -a node "$1" 60' _ "$T/own/node" >/dev/null 2>&1 & echo $!) )
    reader=$( (bash -c 'exec sleep 60' <"$node" >/dev/null 2>&1 & echo $!) )
    STARTED="$STARTED $renamed $another $reader"
    sleep 1
    check "a program that calls itself something else is found by its file" test "$(pids_of "$node")" = "$renamed"
    check "  not one that only reads the file" test "$(mapped_by -p "$reader" "$node")" = ""
    check "no existing file finds nothing" test -z "$(mapped_by "$T/none" "$T/claim/link")"
    ln -s "$T/own/node" "$support/bin/link"
    check "a link does not stand for its target" test -z "$(mapped_by "$support/bin/link")"

    : >"$support/bin/galopin-vibe/venv/lib/_core.so"
    : >"$T/own/shared.so"
    ln "$T/own/shared.so" "$support/bin/galopin-vibe/venv/lib/shared.so"
    trial_programs "$support" >"$T/programs"
    check "the programs include the app's Node" grep -qxF "$node" "$T/programs"
    check "  goose, installed or not" grep -qxF "$support/bin/galopin-goose/goose" "$T/programs"
    check "  Vibe's own modules" grep -qxF "$support/bin/galopin-vibe/venv/lib/_core.so" "$T/programs"
    check "  and no module shared with another environment" not grep -q shared.so "$T/programs"

    check "it is stopped" stop_programs 5 "$node"
    check "  and is gone" not alive "$renamed"
    check "  and nothing else is" alive "$another"
    check "  nor the reader" alive "$reader"
  else
    echo "FAIL there is no lsof"
    FAILED=1
  fi

  # The real ps, which the above stands in for: on a Mac it must give the whole executable path,
  # spaces and all. (Linux gives a short name, and the trial does not run there.)
  if [ "$(uname)" = Darwin ]; then
    real="$T/Application Support/CereaTrial/bin/galopin"
    mkdir -p "$(dirname "$real")"
    cp /bin/sleep "$real"
    codesign --force --sign - "$real" 2>/dev/null
    running=$( ("$real" 60 >/dev/null 2>&1 & echo $!) )
    STARTED="$STARTED $running"
    sleep 1
    check "the real ps names a program by its whole path" test "$(pids_of "$real")" = "$running"
    check "and it is stopped" stop_programs 5 "$real"
  fi
else
  echo "FAIL there is no trial-host.sh"
  FAILED=1
fi

if [ "$FAILED" = 0 ]; then echo "All script tests passed."; else echo "Script tests FAILED."; fi
exit "$FAILED"
