#!/bin/bash
# The second-build checks that need no one at the keyboard. Sourced by trial-ci.sh and
# trial-session.sh.

# signing_checks <apps: <family>/<n>/CereaTrial.app or CereaTrial-<family>-<n>.app> <install dir> <report dir>
# For each signature: compare the two builds, then let build 1 store a keychain item from the place
# the app is installed in, put build 2 in that place and let it read the item.
signing_checks() {
  local apps=$1 install=$2 report=$3 family app
  for family in cert adhoc; do
    app="$install/$family/CereaTrial.app"
    mkdir -p "$install/$family"
    "$apps/cert/1/CereaTrial.app/Contents/MacOS/CereaTrial" --signing-compare "$family" \
      "$apps/$family/1/CereaTrial.app" "$apps/$family/2/CereaTrial.app" "$report"
    rm -rf "$app"
    /usr/bin/ditto "$apps/$family/1/CereaTrial.app" "$app"
    "$app/Contents/MacOS/CereaTrial" --keychain write "$family" "$report" || true
    "$app/Contents/MacOS/CereaTrial" --keychain read "$family" "$report" || true
    rm -rf "$app"
    /usr/bin/ditto "$apps/$family/2/CereaTrial.app" "$app"
    "$app/Contents/MacOS/CereaTrial" --keychain read "$family" "$report" || true
    "$app/Contents/MacOS/CereaTrial" --keychain delete "$family" "$report" || true
    rm -rf "$app"
    /usr/bin/ditto "$apps/$family/1/CereaTrial.app" "$app"
  done
}
