#!/bin/bash
# Trial only. The app, as 0.8.99, updates itself to the published 0.9.0.
app=/Applications/Cerea.app built=build/x/Build/Products/Release/Cerea.app
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
say() { echo; echo "== $* $(date +%T)"; }
version() { defaults read $app/Contents/Info CFBundleShortVersionString; }
running() { pgrep -fl "^$app/Contents/MacOS/Cerea" || echo "not running"; }
left() { ls -Ad /Applications/.cerea-update* 2>/dev/null || echo "no staging folder"; }
state() { echo "version $(version)"; running; left; }
shot() { t 20 screencapture -x /tmp/$1.png; }
# Ends the app and waits; not a walk of the app itself.
quit() { t 20 osascript -e 'quit app id "org.cerea.app.native"'; for _ in $(seq 20); do pgrep -f "^$app/Contents/MacOS/Cerea" >/dev/null || break; sleep 1; done; }
fresh() { quit; rm -rf $app /Applications/.cerea-update*; ditto ${1:-$built} $app; }
await() { for _ in $(seq 90); do grep -q "$1" /tmp/try.log && return; sleep 1; done; echo "never: $1"; }
start() { : >/tmp/try.log; t 30 open --stdout /tmp/try.log --stderr /tmp/try.log $app --args "$@"; }
sw_vers; csrutil status; spctl --status
say "1 the app updates itself"
fresh; start --try-update; await 'try: restart'; old=$(pgrep -f "^$app/Contents/MacOS/Cerea"); sleep 25; grep try: /tmp/try.log; echo "was $old"; state; xattr -r $app | grep -c quarantine; shot 1-updated
codesign --verify --deep --strict $app && echo "signature holds"
say "2 what is left goes at the next start of a version that sweeps"
quit; rm -rf $app; ditto $built $app; start; sleep 12; state
say "3 ready, then an ordinary quit: nothing is installed"
fresh; start --try-ready; await 'try: ready'; shot 3-ready; left; quit; sleep 4; state; start; sleep 12; state
say "4 the swap is refused by the system: the old app comes back and says so"
fresh; start --try-update --try-wait; await 'try: ready'; chflags uchg $app; await 'try: restart'; sleep 25; grep try: /tmp/try.log; state; defaults read org.cerea.app.native 2>/dev/null | grep -i updateFailed; shot 4-failed; chflags nouchg $app
say "5 a changed download is not installed at the restart"
fresh; start --try-update --try-wait; await 'try: ready'; echo x >> /Applications/.cerea-update.*/Cerea.app/Contents/Info.plist; await 'try: restart'; sleep 25; state
say "6 signed ad hoc: it says that it can't"
fresh build/adhoc.app; start --try-update; sleep 20; grep try: /tmp/try.log; state; shot 6-adhoc
say "7 the command over it, from a file and piped"
fresh; start; sleep 8; running; t 200 bash -c 'cat scripts/install.sh | bash'; echo "exit $?"; sleep 10; state
say "8 two commands at once"
fresh; (t 200 bash scripts/install.sh; echo "a $?") & (t 200 bash scripts/install.sh; echo "b $?") & wait; sleep 8; state; ls $app; codesign --verify --deep --strict $app && echo "signature holds"
say "9 the command never goes back to an older one"
quit; rm -rf $app; ditto $built $app; /usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 9.0.0' $app/Contents/Info.plist; t 200 bash scripts/install.sh; echo "exit $?"; state
say "10 an interrupted command"
quit; rm -rf $app; mkdir /Applications/.cerea-update.abcdef; ditto $built /Applications/.cerea-update.abcdef/old.app; echo 99999 > /Applications/.cerea-update.abcdef/pid; t 200 bash scripts/install.sh; echo "exit $?"; sleep 8; state
quit; exit 0
