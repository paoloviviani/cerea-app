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

# Processes are told apart by the path of their executable, compared whole: a match on the command
# line would also hit an editor that has one of the trial's files open.

# pids_of <executable>...: this user's processes that run one of them.
pids_of() {
  local me pid uid comm path
  me=$(id -u)
  ps -axww -o pid=,uid=,comm= | while read -r pid uid comm; do
    [ "$uid" = "$me" ] || continue
    for path in "$@"; do
      if [ "$comm" = "$path" ]; then echo "$pid"; break; fi
    done
  done
}

# signal_programs <signal> <executable>...
signal_programs() {
  local signal=$1 pid now path
  shift
  for pid in $(pids_of "$@"); do
    # Looked at again right before the signal: a number can pass to another process.
    now=$(ps -ww -o comm= -p "$pid" 2>/dev/null || true)
    for path in "$@"; do
      if [ "$now" = "$path" ]; then kill "-$signal" "$pid" 2>/dev/null || true; fi
    done
  done
}

# gone_within <seconds> <executable>...
gone_within() {
  local tries=$(($1 * 5))
  shift
  while [ -n "$(pids_of "$@")" ]; do
    [ "$tries" -gt 0 ] || return 1
    tries=$((tries - 1))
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
