#!/bin/bash
# Everything the trial downloads, each pinned by version and SHA-256. Sourced by trial-build.sh.

GALOPIN_REPO=https://github.com/paoloviviani/Cerea
GALOPIN_TAG=v0.95.1
GALOPIN_VERSION=0.95.1
GALOPIN_COMMIT=4f59f65a40d4d778fbd5e4a59539abfa3be5845e

GO_VERSION=1.27.5
GO_SHA_arm64=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0
GO_SHA_x64=830cfc7aa9cac957f03908131bee2a0e0e5d5b22f1596e2b5dcdd8740e1ee597

NODE_VERSION=24.22.2
NODE_SHA_arm64=aa9549349e47dffaa42dcf95d6e06ade8c4bdafc980979883b88767670df385a
NODE_SHA_x64=d5e336d588c45be0c37dbd52cc29895593009ca4997a77a1fd02815131ed0e52

XCODEGEN_VERSION=2.49.1
XCODEGEN_SHA=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b

REACT_SHA=8d9bed01a672e7eaf387942d781ad47c6a43089a30a0306060f9fd5ac7870347
REACT_DOM_SHA=031d4427a99f2f3f6cac18bbbf308594a67e4f47d10f4896fdec446505b040e0
BABEL_SHA=a5ba508ad77acdaa5236deaa33a8fe84a6cd0eb3cd11309ea7a08b11db7ca1ff

die() { echo "trial: $*" >&2; exit 1; }

# fetch <url> <sha256> <file>: nothing is used unless the checksum is the pinned one.
fetch() {
  local url=$1 sha=$2 file=$3
  if [ -f "$file" ] && [ "$(shasum -a 256 "$file" | cut -d' ' -f1)" = "$sha" ]; then return 0; fi
  rm -f "$file"
  curl --fail --silent --show-error --location --proto '=https' --max-time 600 --retry 2 -o "$file.part" "$url" \
    || die "could not download $url"
  [ "$(shasum -a 256 "$file.part" | cut -d' ' -f1)" = "$sha" ] || { rm -f "$file.part"; die "checksum mismatch for $url"; }
  mv "$file.part" "$file"
}

# React 18 (the last with ready-made browser files) and Babel. All MIT.
fetch_web() { # <destination> <work>
  local out=$1 dl="$2/downloads" name url sha inner tmp
  mkdir -p "$dl" "$out"
  : >"$out/LICENSES.txt"
  while read -r name url sha inner; do
    fetch "$url" "$sha" "$dl/$name.tgz"
    tmp=$(mktemp -d "$dl/unpack.XXXXXX")
    tar -xzf "$dl/$name.tgz" -C "$tmp" "package/$inner" package/LICENSE
    cp "$tmp/package/$inner" "$out/"
    { echo "== $name"; cat "$tmp/package/LICENSE"; echo; } >>"$out/LICENSES.txt"
    rm -rf "$tmp"
  done <<LIST
react-18.3.1 https://registry.npmjs.org/react/-/react-18.3.1.tgz $REACT_SHA umd/react.production.min.js
react-dom-18.3.1 https://registry.npmjs.org/react-dom/-/react-dom-18.3.1.tgz $REACT_DOM_SHA umd/react-dom.production.min.js
babel-standalone-7.29.21 https://registry.npmjs.org/@babel/standalone/-/standalone-7.29.21.tgz $BABEL_SHA babel.min.js
LIST
}

# Node's and Go's name for a processor as macOS names it.
node_arch() { if [ "$1" = x86_64 ]; then echo x64; else echo "$1"; fi; }

# The official Node, trimmed like Cerea's desktop app trims it, with the record the app checks its copy against.
fetch_node() { # <arm64|x64> <work>
  local arch=$1 work=$2 sha out="$2/node-$1" p
  eval "sha=\$NODE_SHA_$arch"
  mkdir -p "$work/downloads"
  fetch "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-darwin-$arch.tar.gz" "$sha" "$work/downloads/node-$arch.tar.gz"
  rm -rf "$out"
  mkdir -p "$out"
  tar -xzf "$work/downloads/node-$arch.tar.gz" -C "$out" --strip-components=1
  for p in include share CHANGELOG.md README.md lib/node_modules/corepack bin/corepack; do rm -rf "${out:?}/$p"; done
  printf '%s\n%s\n' "$(shasum -a 256 "$out/bin/node" | cut -d' ' -f1)" "$NODE_VERSION" >"$out/.node-sha256"
}

fetch_xcodegen() { # <work>; sets XCODEGEN
  local work=$1
  mkdir -p "$work/downloads"
  fetch "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip" "$XCODEGEN_SHA" \
    "$work/downloads/xcodegen.zip"
  rm -rf "$work/xcodegen"
  /usr/bin/ditto -x -k "$work/downloads/xcodegen.zip" "$work/xcodegen"
  XCODEGEN="$work/xcodegen/xcodegen/bin/xcodegen"
  [ -x "$XCODEGEN" ] || die "XcodeGen is not where it was expected"
}

# galopin from the public repository at the pinned tag; the commit is checked too.
build_galopin() { # <work> <arm64|x86_64>...: makes <work>/galopin-<arch>
  local work=$1 src="$1/cerea-source" go arch sha target
  shift
  rm -rf "$src"
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$GALOPIN_TAG" "$GALOPIN_REPO" "$src" || die "could not clone $GALOPIN_REPO"
  [ "$(git -C "$src" rev-parse HEAD)" = "$GALOPIN_COMMIT" ] || die "$GALOPIN_TAG is not the commit this trial pins"
  go=$(command -v go || true)
  # The module needs Go 1.24 or newer.
  if [ -z "$go" ] || ! GOTOOLCHAIN=local "$go" env GOVERSION | grep -Eq '^go1\.(2[4-9]|[3-9][0-9])'; then
    arch=$(node_arch "$(host_arch)")
    eval "sha=\$GO_SHA_$arch"
    mkdir -p "$work/downloads"
    fetch "https://go.dev/dl/go$GO_VERSION.darwin-$([ "$arch" = x64 ] && echo amd64 || echo arm64).tar.gz" "$sha" \
      "$work/downloads/go.tar.gz"
    rm -rf "$work/go"
    tar -xzf "$work/downloads/go.tar.gz" -C "$work"
    go="$work/go/bin/go"
  fi
  for arch in "$@"; do
    target=$([ "$arch" = x86_64 ] && echo amd64 || echo arm64)
    # Go's caches stay in the work folder, writable so that removing it works.
    (cd "$src/agent" && GOTOOLCHAIN=local CGO_ENABLED=0 GOOS=darwin GOARCH="$target" GOPATH="$work/gopath" \
      GOMODCACHE="$work/gopath/pkg/mod" GOCACHE="$work/go-cache" "$go" build -modcacherw -trimpath \
      -ldflags="-s -w -X main.agentVersion=$GALOPIN_VERSION" -o "$work/galopin-$arch" .)
  done
}
