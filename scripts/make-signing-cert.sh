#!/bin/bash
# A self-made code-signing certificate for the trial, in its own keychain.
#
#   make-signing-cert.sh create [--dir DIR] [--trust]
#   make-signing-cert.sh remove [--dir DIR]
#
# DIR (default ~/Library/Application Support/CereaTrial-signing) holds the private key, the
# passwords and the keychain, all readable by you only. It must be outside the repository. The
# login keychain is never written to. Nothing secret is printed.
#
# The certificate is not trusted by default: codesign signs with an untrusted identity named by its
# SHA-1 hash. `create` tries exactly that and says whether it worked. --trust adds the certificate
# to your own trust settings (never the system's) and asks first.
set -euo pipefail
umask 077

SCRIPT_DIR=$(cd -P "$(dirname "$0")" && pwd)
REPO=$(dirname "$SCRIPT_DIR")
OPENSSL=/usr/bin/openssl
NAME="CereaTrial self-made signing"

die() { echo "make-signing-cert: $*" >&2; exit 1; }

usage() { echo "usage: make-signing-cert.sh create|remove [--dir DIR] [--trust]" >&2; exit 2; }

[ $# -ge 1 ] || usage
ACTION=$1
shift
DIR="$HOME/Library/Application Support/CereaTrial-signing"
TRUST=no
while [ $# -gt 0 ]; do
  case $1 in
    --dir) [ $# -ge 2 ] || usage; DIR=$2; shift 2 ;;
    --trust) TRUST=yes; shift ;;
    *) usage ;;
  esac
done

# The real path of DIR, whether or not it exists yet.
physical() {
  local path=$1 rest=""
  case $path in /*) ;; *) path="$PWD/$path" ;; esac
  case "/$path/" in */../*) die "the directory must not contain '..'" ;; esac
  while [ ! -d "$path" ]; do
    rest="/$(basename "$path")$rest"
    path=$(dirname "$path")
  done
  printf '%s%s' "$(cd -P "$path" && pwd)" "$rest"
}

# Refuses this repository and any other checkout of it.
refuse_inside_repo() {
  local d lower repo
  d=$DIR
  lower=$(printf '%s' "$d/" | tr '[:upper:]' '[:lower:]')
  repo=$(printf '%s' "$REPO/" | tr '[:upper:]' '[:lower:]')
  if [ -e "$REPO/.git" ] || [ -e "$REPO/Trial/project.yml" ]; then
    case $lower in "$repo"*) die "refusing to write inside the repository" ;; esac
  fi
  while [ "$d" != "/" ] && [ "$d" != "." ]; do
    if [ -e "$d/.git" ] && [ -e "$d/Trial/project.yml" ]; then die "refusing to write inside the repository"; fi
    d=$(dirname "$d")
  done
}

DIR=$(physical "$DIR")
refuse_inside_repo
KEYCHAIN="$DIR/cereatrial.keychain-db"

# Commands go to `security -i` on its standard input, so that no password shows in the process list.
security_stdin() { /usr/bin/security -i >/dev/null; }

# The user's keychain search list, one path per line.
search_list() { /usr/bin/security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//'; }

set_search_list() { # "add" or "drop" this keychain, keeping the others
  local others=() line list
  # Read first: writing back what a failed or empty answer left would drop the user's keychains.
  list=$(search_list) || die "could not read your keychain search list: it was not changed"
  [ -n "$list" ] || die "your keychain search list came back empty: it was not changed"
  while IFS= read -r line; do
    [ -n "$line" ] && [ "$line" != "$KEYCHAIN" ] && others[${#others[@]}]=$line
  done <<<"$list"
  if [ "$1" = add ]; then others[${#others[@]}]=$KEYCHAIN; fi
  # An empty list would hide the login keychain, so it is never written.
  [ ${#others[@]} -gt 0 ] || return 0
  /usr/bin/security list-keychains -d user -s "${others[@]}"
}

untrust() {
  if [ -f "$DIR/trusted" ]; then
    /usr/bin/security remove-trusted-cert "$DIR/cert.pem" || echo "Remove '$NAME' by hand in Keychain Access, under Certificates."
  fi
}

delete_keychain() {
  [ -f "$KEYCHAIN" ] || return 0
  set_search_list drop
  /usr/bin/security delete-keychain "$KEYCHAIN" || echo "The keychain could not be deleted." >&2
}

# The temporary copies of the key and passwords, whatever ended the run.
remove_temporaries() { rm -rf "$DIR"/tmp.* "$DIR"/probe.*; }

remove() {
  if [ ! -f "$DIR/cereatrial.signing" ]; then
    if [ -d "$DIR" ] && [ -n "$(ls -A "$DIR")" ]; then
      echo "Left $DIR alone, which was not made by this script. In it:"
      ls -A "$DIR"
      return 1
    fi
    echo "Nothing to remove."
    return 0
  fi
  untrust
  delete_keychain
  remove_temporaries
  rm -f "$DIR/key.pem" "$DIR/key-password" "$DIR/keychain-password" "$DIR/cert.pem" "$DIR/identity" "$DIR/trusted"
  local left
  left=$(ls -A "$DIR" | grep -vx cereatrial.signing || true)
  if [ -n "$left" ]; then
    echo "Not all removed. Left in $DIR:"
    echo "$left"
    return 1
  fi
  rm -f "$DIR/cereatrial.signing"
  rmdir "$DIR"
  echo "The trial signing certificate and its keychain are removed."
}

create() {
  [ "$(uname)" = Darwin ] || die "this needs macOS"
  if [ -f "$DIR/identity" ] && [ -f "$KEYCHAIN" ]; then
    echo "A trial signing certificate is already there."
    set_search_list add
    return
  fi
  if [ -e "$DIR" ] && [ ! -f "$DIR/cereatrial.signing" ] && [ -n "$(ls -A "$DIR")" ]; then
    die "the directory is not empty and was not made by this script"
  fi
  mkdir -p "$DIR"
  chmod 700 "$DIR"
  : >"$DIR/cereatrial.signing"
  trap remove_temporaries EXIT
  trap 'exit 130' HUP INT TERM
  # What an interrupted run left is made again from the start. `identity` is written last.
  remove_temporaries
  untrust
  delete_keychain
  rm -f "$KEYCHAIN" "$DIR/key.pem" "$DIR/cert.pem" "$DIR/identity" "$DIR/trusted"
  "$OPENSSL" rand -hex 24 >"$DIR/key-password"
  "$OPENSSL" rand -hex 24 >"$DIR/keychain-password"
  local tmp
  tmp=$(mktemp -d "$DIR/tmp.XXXXXX")
  "$OPENSSL" rand -hex 24 >"$tmp/p12-password"
  cat >"$tmp/openssl.cnf" <<CNF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
  "$OPENSSL" req -x509 -newkey rsa:2048 -days 365 -config "$tmp/openssl.cnf" \
    -keyout "$DIR/key.pem" -passout "file:$DIR/key-password" -out "$DIR/cert.pem" 2>/dev/null \
    || die "openssl could not make the certificate"
  # `security` reads only the old PKCS#12 encryption; OpenSSL 3 needs asking for it.
  local legacy=""
  case "$("$OPENSSL" version)" in "OpenSSL 3"*) legacy="-legacy" ;; esac
  # shellcheck disable=SC2086
  "$OPENSSL" pkcs12 -export $legacy -inkey "$DIR/key.pem" -passin "file:$DIR/key-password" \
    -in "$DIR/cert.pem" -out "$tmp/identity.p12" -passout "file:$tmp/p12-password" \
    || die "openssl could not pack the certificate"

  local password p12password
  password=$(cat "$DIR/keychain-password")
  p12password=$(cat "$tmp/p12-password")
  security_stdin <<COMMANDS
create-keychain -p "$password" "$KEYCHAIN"
set-keychain-settings "$KEYCHAIN"
unlock-keychain -p "$password" "$KEYCHAIN"
import "$tmp/identity.p12" -k "$KEYCHAIN" -P "$p12password" -T /usr/bin/codesign
set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$KEYCHAIN"
COMMANDS
  rm -rf "$tmp"
  [ -f "$KEYCHAIN" ] || die "the keychain was not made"
  set_search_list add
  local identity
  identity=$("$OPENSSL" x509 -in "$DIR/cert.pem" -noout -fingerprint -sha1 | sed -e 's/.*=//' -e 's/://g')

  if [ "$TRUST" = yes ]; then
    echo "This adds the certificate '$NAME' to YOUR trust settings, for code signing only."
    echo "It is not the system's trust store. macOS will ask for your password."
    printf 'Type yes to go on: '
    local answer=""
    read -r answer || true
    if [ "$answer" = yes ]; then
      /usr/bin/security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$DIR/cert.pem"
      : >"$DIR/trusted"
    else
      echo "Not trusted."
    fi
  fi

  # Does codesign work with it as it is?
  local probe
  probe=$(mktemp "$DIR/probe.XXXXXX")
  cp /usr/bin/true "$probe"
  if /usr/bin/codesign --force --sign "$identity" --keychain "$KEYCHAIN" "$probe" 2>"$probe.log"; then
    if [ -f "$DIR/trusted" ]; then
      echo "codesign signs with the trusted certificate."
    else
      echo "codesign signs with the certificate without it being trusted."
    fi
    rm -f "$probe" "$probe.log"
    echo "$identity" >"$DIR/identity"
  else
    cat "$probe.log" >&2
    rm -f "$probe" "$probe.log"
    die "codesign cannot sign with this certificate as it is (see above). Run 'remove', then 'create --trust'."
  fi
}

case $ACTION in
  create) create ;;
  remove) remove ;;
  *) usage ;;
esac
