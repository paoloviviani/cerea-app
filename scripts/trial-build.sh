#!/bin/bash
# Builds CereaTrial twice (builds 1 and 2) and signs each both ways: ad hoc, and with the
# certificate made by make-signing-cert.sh.
#
#   trial-build.sh --work DIR --signing-dir DIR [--arch arm64|x86_64]... [--galopin FILE]
#
# Without --arch, for this Mac's processor. Cross builds are built and signed, not run.
# Result: DIR/apps/<arch>/<adhoc|cert>/<1|2>/CereaTrial.app, DIR/galopin-<arch> and
# DIR/zips/CereaTrial-<arch>-<family>-<n>.zip
set -euo pipefail

SCRIPT_DIR=$(cd -P "$(dirname "$0")" && pwd)
REPO=$(dirname "$SCRIPT_DIR")
# shellcheck source=trial-deps.sh
. "$SCRIPT_DIR/trial-deps.sh"
# shellcheck source=trial-host.sh
. "$SCRIPT_DIR/trial-host.sh"

WORK="" SIGNING="" GALOPIN="" ARCHITECTURES=""
while [ $# -gt 0 ]; do
  case $1 in
    --work) WORK=$2; shift 2 ;;
    --signing-dir) SIGNING=$2; shift 2 ;;
    --galopin) GALOPIN=$2; shift 2 ;;
    --arch) case $2 in arm64|x86_64) ;; *) die "unknown processor $2" ;; esac; ARCHITECTURES="$ARCHITECTURES $2"; shift 2 ;;
    *) echo "usage: trial-build.sh --work DIR --signing-dir DIR [--arch arm64|x86_64]... [--galopin FILE]" >&2; exit 2 ;;
  esac
done
[ -n "$WORK" ] && [ -n "$SIGNING" ] || { echo "trial-build.sh: --work and --signing-dir are needed" >&2; exit 2; }
[ -f "$REPO/Trial/project.yml" ] || die "this needs the source checkout"
command -v xcodebuild >/dev/null || die "Xcode is needed"
[ -f "$SIGNING/identity" ] || die "no certificate in the signing directory: run make-signing-cert.sh create"
mkdir -p "$WORK"
WORK=$(cd -P "$WORK" && pwd)

[ -n "$ARCHITECTURES" ] || ARCHITECTURES=$(host_arch)
# shellcheck disable=SC2086
set -- $ARCHITECTURES

if [ -z "$GALOPIN" ]; then
  echo "== galopin $GALOPIN_TAG"
  build_galopin "$WORK" "$@"
else
  [ $# -eq 1 ] || die "--galopin is one file, for one processor"
  cp "$GALOPIN" "$WORK/galopin-$1"
fi
echo "== React, Babel and Node"
fetch_web "$REPO/Trial/Vendor/web" "$WORK"
echo "== XcodeGen"
fetch_xcodegen "$WORK"
"$XCODEGEN" generate --spec "$REPO/Trial/standalone.yml" >/dev/null

build() { # <arch> <number> [extra setting]
  local arch=$1 number=$2
  echo "== Build $number, $arch"
  local log="$WORK/xcodebuild-$arch-$number.log" derived="$WORK/derived-$arch-$number"
  if ! xcodebuild -project "$REPO/Trial/CereaTrial.xcodeproj" -scheme CereaTrial -configuration Release \
    -destination "generic/platform=macOS" ARCHS="$arch" ONLY_ACTIVE_ARCH=NO -derivedDataPath "$derived" \
    CURRENT_PROJECT_VERSION="$number" CODE_SIGNING_ALLOWED=NO ${3:+"$3"} build >"$log" 2>&1; then
    grep -E 'error:' "$log" | head -60 || true
    tail -30 "$log"
    die "build $number for $arch failed"
  fi
  no_near_misses "$log" || die "build $number for $arch: see above"
  local app="$derived/Build/Products/Release/CereaTrial.app"
  mkdir -p "$app/Contents/Helpers" "$app/Contents/Resources"
  cp "$WORK/galopin-$arch" "$app/Contents/Helpers/galopin"
  chmod 755 "$app/Contents/Helpers/galopin"
  rm -rf "$app/Contents/Resources/node"
  cp -R "$WORK/node-$(node_arch "$arch")" "$app/Contents/Resources/node"
  local binary
  for binary in MacOS/CereaTrial Helpers/galopin Resources/node/bin/node; do
    [ "$(lipo -archs "$app/Contents/$binary")" = "$arch" ] || die "$binary of build $number is not $arch"
  done
}

for arch in "$@"; do
  fetch_node "$(node_arch "$arch")" "$WORK"
  build "$arch" 1
  build "$arch" 2 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=TRIAL_V2'
done

IDENTITY=$(cat "$SIGNING/identity")
KEYCHAIN="$SIGNING/cereatrial.keychain-db"
printf 'unlock-keychain -p "%s" "%s"\n' "$(cat "$SIGNING/keychain-password")" "$KEYCHAIN" | /usr/bin/security -i >/dev/null

rm -rf "$WORK/apps" "$WORK/zips"
mkdir -p "$WORK/zips"
for arch in "$@"; do
  for family in adhoc cert; do
    for number in 1 2; do
      app="$WORK/apps/$arch/$family/$number/CereaTrial.app"
      mkdir -p "$(dirname "$app")"
      /usr/bin/ditto "$WORK/derived-$arch-$number/Build/Products/Release/CereaTrial.app" "$app"
      bundle=org.cerea.trial
      args=(--sign "$IDENTITY" --keychain "$KEYCHAIN")
      if [ "$family" = adhoc ]; then
        # Its own bundle id, so that the two signatures do not share permissions.
        bundle=org.cerea.trial.adhoc
        args=(--sign -)
        /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle" "$app/Contents/Info.plist"
      fi
      # Inside out, and not --deep: Node keeps the signature it came with.
      /usr/bin/codesign --force --timestamp=none "${args[@]}" --identifier "$bundle.galopin" "$app/Contents/Helpers/galopin"
      /usr/bin/codesign --force --timestamp=none "${args[@]}" "$app"
      /usr/bin/codesign --verify --strict "$app" || die "the signature of $family build $number ($arch) does not verify"
      /usr/bin/ditto -c -k --keepParent "$app" "$WORK/zips/CereaTrial-$arch-$family-$number.zip"
    done
  done
done
echo "== Built: $WORK/apps"
