#!/bin/bash
# Publishes the app that a finished run of app.yml built and tested as a GitHub release of this
# repository: the same files, nothing is built again. For the owner, or where the owner releases from.
#
#   scripts/publish.sh RUN_ID [--check] [--adhoc]
#
# --check: everything but the release itself. --adhoc: also a build without our certificate, after
# which macOS asks users for their permissions again. Needs gh, signed in, and jq.
set -euo pipefail

die() { echo "publish: $*" >&2; exit 1; }

check= adhoc=
for option in "${@:2}"; do
  case $option in --check) check=1 ;; --adhoc) adhoc=1 ;; *) die "unknown option: $option" ;; esac
done
run=${1:-} repo=${GITHUB_REPOSITORY:-paoloviviani/cerea-app}
[[ $run =~ ^[0-9]+$ ]] || die "usage: publish.sh RUN_ID [--check] [--adhoc]"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

gh api "repos/$repo/actions/runs/$run" >"$work/run.json"
field() { jq -r "$1" "$work/run.json"; }
[ "$(field .path)" = .github/workflows/app.yml ] || die "run $run is not a run of app.yml"
[ "$(field .conclusion)" = success ] || die "run $run did not succeed"
# What a pull request built is not ours to publish.
case $(field .event) in workflow_dispatch | push) ;; *) die "run $run was started by a pull request" ;; esac
[ "$(field .head_repository.full_name)" = "$repo" ] || die "run $run is of another repository"
sha=$(field .head_sha)

mkdir "$work/app"
gh run download "$run" --repo "$repo" --name Cerea-mac --dir "$work/app"
cd "$work/app"
[ -f build.json ] || die "run $run has no build.json: it is older than this script"
version=$(jq -r .version build.json) build=$(jq -r .build build.json)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "odd version: $version"
[ "$(jq -r .commit build.json)" = "$sha" ] || die "build.json names another commit than the run"
tag="v$version"
[ -n "$adhoc" ] || [ "$(jq -r .certificate build.json)" = true ] || die "the build is not signed with our certificate (--adhoc publishes it anyway)"
# Only a clear "not found" says that the tag is free.
if answer=$(gh api "repos/$repo/git/ref/tags/$tag" 2>&1); then die "$tag is already there"; fi
[[ $answer == *"HTTP 404"* ]] || die "could not ask for $tag: $answer"
# Drafts have no tag yet: one left by a try that broke off would be published instead of this one.
drafts=$(gh api "repos/$repo/releases?per_page=100" --jq ".[] | select(.tag_name == \"$tag\") | .html_url")
[ -z "$drafts" ] || die "$tag already has a release or a draft, delete it first: $drafts"

gh api "repos/$repo/contents/docs/releases/$version.md?ref=$sha" -H 'Accept: application/vnd.github.raw' >"$work/notes.md" \
  || die "docs/releases/$version.md is missing at $sha"
mv Cerea-arm64.zip "Cerea-$version-apple-silicon.zip"
mv Cerea-x86_64.zip "Cerea-$version-intel.zip"
files=(./*.zip)
# The install command and the app's own updater take only builds with our certificate.
signed=$(jq -r .certificate build.json)
if [ "$signed" = true ]; then
  gh api "repos/$repo/contents/scripts/install.sh?ref=$sha" -H 'Accept: application/vnd.github.raw' >install.sh \
    || die "scripts/install.sh is missing at $sha"
  files+=(install.sh)
fi
shasum -a 256 "${files[@]}" | sed 's|\./||' >SHA256SUMS.txt
files+=(SHA256SUMS.txt)
{
  echo
  echo "## Install"
  echo
  if [ "$signed" = true ]; then
    echo "In Terminal, for a first install and for updates:"
    echo
    echo '```'
    echo "curl -fsSL https://github.com/$repo/releases/latest/download/install.sh | bash"
    echo '```'
    echo
    echo "It downloads the latest release for your Mac, checks its signature, puts it in Applications and opens it."
    echo
    echo "From 0.10.0 on, Cerea can also update itself: Settings, About, **Update Cerea**."
    echo
    echo "By hand:"
    echo
  fi
  echo "1. Download \`Cerea-$version-apple-silicon.zip\` for a Mac with an Apple chip, or \`Cerea-$version-intel.zip\` for one with an Intel processor, and open it."
  echo "2. Quit Cerea if it is open, then move the new app to Applications, replacing the old one."
  echo "3. Open it. The app isn't notarised by Apple, so macOS blocks every copy downloaded with a browser, each time: go to System Settings, Privacy & Security, and press **Open Anyway**."
  echo
  if [ "$signed" = true ]; then
    echo "This build is signed with the project's own certificate: macOS keeps the permissions you give the app when you update to another build signed with it."
  else
    echo "This build has no certificate: after an update, macOS can ask again for the permissions you gave the app."
  fi
  echo
  echo "Build $build, with galopin $(jq -r .galopin build.json)."
} >>"$work/notes.md"
cat "$work/notes.md" SHA256SUMS.txt
[ -z "$check" ] || { echo "publish: $tag can be published"; exit 0; }

# The install command and the app take the latest release: a build they would refuse is not it.
latest=true
[ -z "$adhoc" ] || latest=false
# A draft first: the release shows only when all its files are there.
gh release create "$tag" "${files[@]}" --repo "$repo" --target "$sha" --title "Cerea for Mac $version" \
  --notes-file "$work/notes.md" --draft
gh release edit "$tag" --repo "$repo" --draft=false --latest="$latest"
echo "publish: released $tag"
