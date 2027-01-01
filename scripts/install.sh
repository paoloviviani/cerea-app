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
# The staging folder, and whether the new app is in place.
new='' installed=''

fail() { echo "$*" >&2; exit 1; }

# Removes the staging folder, unless it holds the only copy of the old app.
cleanup() {
  [ -n "$new" ] || return 0
  if [ -z "$installed" ] && [ -e "$new/old.app" ]; then
    if [ -e "$app" ] || ! mv "$new/old.app" "$app"; then
      echo "Your previous Cerea is in $new/old.app: move it back to $app" >&2
      return 0
    fi
  fi
  rm -rf "$new"
}

running() { pgrep -f "^$app/Contents/MacOS/Cerea" >/dev/null; }

main() {
  set -euo pipefail
  local chip version other
  [ "$(uname -s)" = Darwin ] || fail "This installs Cerea for Mac: it needs macOS"
  [ -d /Applications ] && [ -w /Applications ] || fail "You can't write to /Applications: run this from an administrator's account"
  if [ -e "$app" ]; then
    other=$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null || true)
    [ "$other" = "$id" ] || fail "$app is another app: move it away first"
  fi
  # The processor of this Mac, also in a Terminal under Rosetta.
  case $(sysctl -n hw.optional.arm64 2>/dev/null || true) in 1) chip=apple-silicon ;; *) chip=intel ;; esac
  version=$(curl -fsSLo /dev/null -w "%{url_effective}" "$releases/latest")
  version=${version##*/tag/v}
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Could not tell which is the latest release of Cerea"

  trap cleanup EXIT
  new=$(mktemp -d /Applications/.cerea-update.XXXXXX)
  # So that an app starting meanwhile leaves the folder alone.
  echo $$ >"$new/pid"
  echo "Downloading Cerea $version for $chip"
  curl -fL --progress-bar -o "$new/app.zip" "$releases/download/v$version/Cerea-$version-$chip.zip"
  ditto -x -k "$new/app.zip" "$new"
  codesign --verify --deep --strict -R="identifier \"$id\" and certificate leaf = H\"$certificate\"" "$new/Cerea.app" \
    || fail "The download is not signed as Cerea's releases are: nothing was changed"

  if running; then osascript -e "quit app id \"$id\"" >/dev/null || true; fi
  for _ in $(seq 30); do
    running || break
    sleep 1
  done
  if running; then fail "Quit Cerea first, then run this again"; fi
  if [ -e "$app" ]; then mv "$app" "$new/old.app"; fi
  if ! mv "$new/Cerea.app" "$app"; then
    fail "Could not put the new app in place"
  fi
  installed=1
  echo "Cerea $version is installed"
  open "$app" || echo "Open it from Applications"
}

main "$@" </dev/null
