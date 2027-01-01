#!/bin/bash
# Installs Cerea for Mac from the latest release, or updates it:
#
#   curl -fsSL https://github.com/paoloviviani/cerea-app/releases/latest/download/install.sh | bash
#
# What curl downloads is not marked as from the internet, so macOS opens it; the signature is checked
# here instead. It is run as it arrives: everything is in main, called on the last line, so that a
# download cut off does nothing, and nothing reads stdin, which is this script.

app=/Applications/Cerea.app
id=org.cerea.app.native
# The certificate releases are signed with (docs/packaging.md).
certificate=dd732598d8534dde0bbe7a05e4c0293e00ad08d4
releases=https://github.com/paoloviviani/cerea-app/releases
# One run at a time.
lock=/Applications/.cerea-update.lock
# The staging folder, whether the new app is in place, and whether the lock is ours.
new='' installed='' locked=''

fail() { echo "$*" >&2; exit 1; }

# Removes the staging folder, unless it holds the only copy of the old app, and the lock.
cleanup() {
  remove_staging
  if [ -n "$locked" ]; then rm -rf "$lock"; fi
}

remove_staging() {
  [ -n "$new" ] || return 0
  if [ -z "$installed" ] && [ -e "$new/old.app" ]; then
    if [ -e "$app" ] || ! mv "$new/old.app" "$app"; then
      echo "Your previous Cerea is in $new/old.app: move it back to $app" >&2
      return 0
    fi
  fi
  rm -rf "$new"
}

# -a: pgrep on macOS leaves out its own ancestors otherwise.
running() { pgrep -a -f "^$app/Contents/MacOS/Cerea" >/dev/null; }

inside_cerea() {
  local pid=$$
  while [ "${pid:-0}" -gt 1 ]; do
    case $(ps -o command= -p "$pid" 2>/dev/null) in "$app/Contents/MacOS/Cerea"*) return 0 ;; esac
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
  done
  return 1
}

# Whether the process written in a folder's pid file is still there: this script or the app. After a
# restart of the Mac the number can be another program's.
alive() {
  local pid
  pid=$(cat "$1/pid" 2>/dev/null || true)
  [ -n "$pid" ] || return 1
  case $(ps -o command= -p "$pid" 2>/dev/null) in *bash* | *Cerea*) return 0 ;; esac
  return 1
}

take_lock() {
  local busy="Another install of Cerea is running: wait for it to end. If there is none, delete $lock and run this again" holder
  if ! mkdir "$lock" 2>/dev/null; then
    # Its process may not be written yet.
    [ -s "$lock/pid" ] || sleep 2
    alive "$lock" && fail "$busy"
    # Left by a run that was cut off. Moved away first, so that only one run takes it over.
    holder=$(cat "$lock/pid" 2>/dev/null || true)
    mv "$lock" "$lock.$$" 2>/dev/null || fail "$busy"
    if [ "$(cat "$lock.$$/pid" 2>/dev/null || true)" != "$holder" ]; then
      mv "$lock.$$" "$lock"
      fail "$busy"
    fi
    rm -rf "$lock.$$"
    mkdir "$lock" 2>/dev/null || fail "$busy"
  fi
  locked=1
  echo $$ >"$lock/pid"
}

# A run, or an update in the app, cut off between its two renames leaves the app only in its folder.
put_back() {
  local folder
  [ -e "$app" ] || [ -L "$app" ] && return 0
  for folder in /Applications/.cerea-update.*; do
    [ -d "$folder/old.app" ] && [ ! -L "$folder" ] || continue
    if alive "$folder"; then continue; fi
    [ "$(cat "$folder/place" 2>/dev/null || echo Cerea.app)" = Cerea.app ] || continue
    [ "$(bundle "$folder/old.app" CFBundleIdentifier)" = "$id" ] || continue
    mv "$folder/old.app" "$app"
    rm -rf "$folder"
    echo "Put back the Cerea that an interrupted run had set aside"
    return 0
  done
}

# A value of an app's Info.plist; nothing when it isn't there.
bundle() { defaults read "$1/Contents/Info" "$2" 2>/dev/null || true; }

numbers() { [[ $1 =~ ^[0-9]+(\.[0-9]+)*$ ]]; }

# Whether version $1 is below version $2, as numbers; a part that isn't there is 0.
older() {
  local i x y
  local -a a b
  IFS=. read -r -a a <<<"$1"
  IFS=. read -r -a b <<<"$2"
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    x=$((10#${a[i]:-0})) y=$((10#${b[i]:-0}))
    if ((x != y)); then ((x < y)); return; fi
  done
  return 1
}

main() {
  set -euo pipefail
  local chip version found had minimum system
  [ "$(uname -s)" = Darwin ] || fail "This installs Cerea for Mac: it needs macOS"
  [ -d /Applications ] && [ -w /Applications ] || fail "You can't write to /Applications: run this from an administrator's account"
  if inside_cerea; then fail "Run this in Terminal, not in Cerea: it has to quit Cerea"; fi
  trap cleanup EXIT
  take_lock
  put_back
  if [ -e "$app" ]; then
    [ "$(bundle "$app" CFBundleIdentifier)" = "$id" ] || fail "$app is another app: move it away first"
  fi
  # The processor of this Mac, also in a Terminal under Rosetta.
  case $(sysctl -n hw.optional.arm64 2>/dev/null || true) in 1) chip=apple-silicon ;; *) chip=intel ;; esac
  version=$(curl -fsSLo /dev/null -w "%{url_effective}" "$releases/latest")
  version=${version##*/tag/v}
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Could not tell which is the latest release of Cerea"

  new=$(mktemp -d /Applications/.cerea-update.XXXXXX)
  # So that an app starting meanwhile leaves the folder alone.
  echo $$ >"$new/pid"
  echo "Downloading Cerea $version for $chip"
  curl -fL --progress-bar -o "$new/app.zip" "$releases/download/v$version/Cerea-$version-$chip.zip"
  ditto -x -k "$new/app.zip" "$new"
  codesign --verify --deep --strict -R="identifier \"$id\" and certificate leaf = H\"$certificate\"" "$new/Cerea.app" \
    || fail "The download is not signed as Cerea's releases are: nothing was changed"
  found=$(bundle "$new/Cerea.app" CFBundleShortVersionString)
  [ "$found" = "$version" ] || fail "The download is version ${found:-unknown}, not $version: nothing was changed"
  # The same version again is a repair.
  had=$(bundle "$app" CFBundleShortVersionString)
  if numbers "$had" && older "$version" "$had"; then
    fail "Cerea $had is installed, newer than the latest release, $version: nothing was changed"
  fi
  minimum=$(bundle "$new/Cerea.app" LSMinimumSystemVersion)
  if [ -n "$minimum" ]; then
    system=$(sw_vers -productVersion)
    numbers "$minimum" && numbers "$system" && ! older "$system" "$minimum" \
      || fail "Cerea $version needs macOS $minimum or newer, and this Mac has $system: nothing was changed"
  fi

  if running; then osascript -e "quit app id \"$id\"" >/dev/null || true; fi
  for _ in $(seq 30); do
    running || break
    sleep 1
  done
  if running; then fail "Quit Cerea first, then run this again"; fi
  if [ -e "$app" ]; then mv "$app" "$new/old.app"; fi
  # Moved onto a folder, the new app would land inside it.
  if [ -e "$app" ] || [ -L "$app" ]; then fail "Something else is at $app now: run this again"; fi
  if ! mv "$new/Cerea.app" "$app"; then
    fail "Could not put the new app in place"
  fi
  installed=1
  echo "Cerea $version is installed"
  open "$app" || echo "Open it from Applications"
}

main "$@" </dev/null
