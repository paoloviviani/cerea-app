/bin/bash -c 'set -euo pipefail
app=/Applications/Cerea.app id=org.cerea.app.native
case $(sysctl -n hw.optional.arm64 2>/dev/null || true) in 1) chip=apple-silicon ;; *) chip=intel ;; esac
url=https://github.com/paoloviviani/cerea-app/releases
version=$(curl -fsSLo /dev/null -w "%{url_effective}" "$url/latest"); version=${version##*/v}
new=$(mktemp -d /Applications/.cerea-update.XXXXXX); trap "rm -rf \"$new\"" EXIT
echo "Downloading Cerea $version for $chip"
curl -fL --progress-bar -o "$new/app.zip" "$url/download/v$version/Cerea-$version-$chip.zip"
ditto -x -k "$new/app.zip" "$new"
codesign --verify --deep --strict -R="identifier \"$id\" and certificate leaf = H\"dd732598d8534dde0bbe7a05e4c0293e00ad08d4\"" "$new/Cerea.app"
if [ -e "$app" ] && [ "$(defaults read "$app/Contents/Info" CFBundleIdentifier)" != "$id" ]; then echo "$app is another app: move it away first"; exit 1; fi
if pgrep -f "^$app/Contents/MacOS/Cerea" >/dev/null; then osascript -e "quit app id \"$id\"" || true; fi
for i in $(seq 30); do pgrep -f "^$app/Contents/MacOS/Cerea" >/dev/null || break; sleep 1; done
if pgrep -f "^$app/Contents/MacOS/Cerea" >/dev/null; then echo "Quit Cerea first, then run this again"; exit 1; fi
if [ -e "$app" ]; then mv "$app" "$new/old.app"; fi
mv "$new/Cerea.app" "$app" || { [ -e "$new/old.app" ] && mv "$new/old.app" "$app"; exit 1; }
open "$app"; echo "Cerea $version is installed"'
