#!/bin/bash
# What the trial's scripts need to know about the Mac they run on. Sourced by trial-build.sh,
# trial-ci.sh and trial-session.sh.

# The processor of the hardware. `uname -m` says x86_64 in a terminal running under Rosetta.
host_arch() {
  if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then echo arm64; else echo x86_64; fi
}

# zips_for <arch> <directory>...: the first directory with the session zips for this processor.
# Fails, and says why when there are zips for another one (status 2).
zips_for() {
  local arch=$1 dir found=""
  shift
  for dir in "$@"; do
    if [ -f "$dir/CereaTrial-$arch-cert-1.zip" ]; then printf '%s' "$dir"; return 0; fi
    for found in "$dir"/CereaTrial-*-cert-1.zip; do
      [ -f "$found" ] || continue
      found=${found##*/CereaTrial-}
      echo "These builds are for ${found%-cert-1.zip}, but this Mac is $arch. Download the CereaTrial-session files made for $arch." >&2
      return 2
    done
  done
  return 1
}

# claim_folder <path>: makes it and marks it as the trial's, or accepts one already marked. A folder
# that was there before is not the trial's to fill or delete: refused.
claim_folder() {
  mkdir -p "$(dirname "$1")"
  if mkdir "$1" 2>/dev/null; then
    echo "made by CereaTrial" >"$1/.cerea-trial"
    return 0
  fi
  [ -d "$1" ] && [ ! -L "$1" ] && [ -f "$1/.cerea-trial" ]
}

# no_near_misses <xcodebuild log>: fails when it holds that warning. A delegate method whose signature
# only "nearly matches" the protocol is never called, so the web view would allow every navigation.
no_near_misses() {
  if grep 'nearly matches' "$1" >&2; then
    echo "A delegate method does not match its protocol and would never be called." >&2
    return 1
  fi
}

# Processes are told apart by the file they execute: a match on the command line would also hit an
# editor that has one of the trial's files open. Two views of that file, either of which counts:
# - lsof: the files mapped as program text (the executable and its libraries), whatever the process
#   calls itself. A script started through `#!/usr/bin/env node` is "node" to ps, and only this
#   finds it;
# - ps `comm`, which on a Mac is argv[0]: the whole path when the program was started by it. It
#   still names a program whose file has been replaced or deleted since.

# mapped_by [-p <pid>] <file>...: this user's processes (or that one) that run one of the files.
mapped_by() {
  local only="" file files=()
  if [ "$1" = -p ]; then only=$2; shift 2; fi
  for file in "$@"; do
    # A link would stand for its target, which may be anyone's (a venv's python is one).
    if [ -f "$file" ] && [ ! -L "$file" ]; then files[${#files[@]}]=$file; fi
  done
  # With no file, lsof would list every process that runs anything.
  [ ${#files[@]} -gt 0 ] || return 0
  # lsof exits non-zero when one of the files is not in use.
  "$(command -v lsof || echo /usr/sbin/lsof)" -w -n -P -a -u "$(id -u)" ${only:+-p "$only"} -d txt -t -- "${files[@]}" 2>/dev/null || true
}

# pids_of <executable>...: this user's processes that run one of them.
pids_of() {
  local me pid uid comm path
  me=$(id -u)
  {
    ps -axww -o pid=,uid=,comm= | while read -r pid uid comm; do
      [ "$uid" = "$me" ] || continue
      for path in "$@"; do
        if [ "$comm" = "$path" ]; then echo "$pid"; break; fi
      done
    done
    mapped_by "$@"
  } | sort -un
}

# signal_programs <signal> <executable>...
signal_programs() {
  local signal=$1 pid now path same
  shift
  for pid in $(pids_of "$@"); do
    # Looked at again right before the signal: a number can pass to another process.
    now=$(ps -ww -o comm= -p "$pid" 2>/dev/null || true)
    same=no
    for path in "$@"; do
      if [ "$now" = "$path" ]; then same=yes; break; fi
    done
    if [ "$same" = no ] && [ -n "$(mapped_by -p "$pid" "$@")" ]; then same=yes; fi
    if [ "$same" = yes ]; then kill "-$signal" "$pid" 2>/dev/null || true; fi
  done
}

# gone_within <seconds> <executable>...
gone_within() {
  local end=$((SECONDS + $1 + 1))
  shift
  while [ -n "$(pids_of "$@")" ]; do
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 0.2
  done
}

# stop_programs <grace seconds> <executable>...: SIGTERM, then SIGKILL, and waits for the exit.
# Fails when one is still there.
stop_programs() {
  local grace=$1
  shift
  signal_programs TERM "$@"
  gone_within "$grace" "$@" && return 0
  signal_programs KILL "$@"
  gone_within 10 "$@"
}

# trial_programs <the app's data directory>: one path per line, of what galopin and its engines run
# from there, in the session and in the unattended checks.
trial_programs() {
  local support=$1 base file
  for base in "$support" "$support/unattended"; do
    printf '%s\n' "$base/bin/galopin" "$base/bin/galopin-goose/goose"
    for file in "$base"/node/*/bin/node; do
      if [ -e "$file" ]; then printf '%s\n' "$file"; fi
    done
    # Vibe runs on a Python that is not the trial's (the venv links to it), so it is known by the
    # compiled modules it loads from its own environment. A module that is also linked from
    # elsewhere is left out: it would name that program too.
    if [ -d "$base/bin/galopin-vibe" ]; then
      find "$base/bin/galopin-vibe" -type f -links 1 \( -name '*.so' -o -name '*.dylib' \) 2>/dev/null || true
    fi
  done
}
