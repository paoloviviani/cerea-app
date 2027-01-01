#!/bin/bash
# Trial only: what Gatekeeper and App Management do with our release on a runner.
app=/Applications/Cerea.app
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
say() { date +%T; echo; echo "== $*"; }
running() { pgrep -fl "^$app/Contents/MacOS/Cerea" || echo "not running"; }
say system; sw_vers; csrutil status; spctl --status; t 20 sudo spctl --global-enable; spctl --status; id -Gn | tr ' ' '\n' | grep -x admin; sysctl -n hw.optional.arm64
chip=intel; [ "$(uname -m)" = arm64 ] && chip=apple-silicon
base=https://github.com/paoloviviani/cerea-app/releases/download
say "0.8.2 as a browser downloads it"
mkdir -p /tmp/old && curl -fsSL -o /tmp/old/a.zip $base/v0.8.2/Cerea-0.8.2-$chip.zip && ditto -x -k /tmp/old/a.zip /tmp/old
xattr -lr /tmp/old/Cerea.app | grep -c quarantine
ditto /tmp/old/Cerea.app $app
xattr -w -r com.apple.quarantine "0083;$(printf %x $(date +%s));Safari;$(uuidgen)" $app
t 30 spctl --assess -vv $app; 
t 20 open $app; echo "open: $?"; sleep 15; running; t 20 screencapture -x /tmp/quarantined.png
t 60 log show --last 1m --predicate 'process == "syspolicyd"' --style compact 2>/dev/null | grep -iE 'cerea|notari|denied|prompt' | tail -12
killall CoreServicesUIAgent 2>/dev/null; pkill -f "^$app" ; rm -rf $app
say "0.8.2 without the mark, started"
ditto /tmp/old/Cerea.app $app; xattr -l $app; t 20 open $app; echo "open: $?"; sleep 15; running; t 20 screencapture -x /tmp/unmarked.png
say "the command, over the running 0.8.2"
time t 200 bash try/update.sh; echo "exit $?"; sleep 12; running
defaults read $app/Contents/Info CFBundleShortVersionString; xattr -lr $app | sort | uniq -c | head; ls -la /Applications | grep -i cerea; t 20 screencapture -x /tmp/updated.png
codesign --display --requirements - $app
say "the same again, the signature not ours"
sed 's/dd732598/aa732598/' try/update.sh > /tmp/bad.sh; t 200 bash /tmp/bad.sh; echo "exit $?"; running; ls -la /Applications | grep -i cerea
say "a changed file"
ditto $app /tmp/changed.app; echo x >> /tmp/changed.app/Contents/Info.plist; codesign --verify --deep --strict /tmp/changed.app; echo "exit $?"
say "first install"
t 30 osascript -e 'quit app id "org.cerea.app.native"'; sleep 4; running; rm -rf $app; t 200 bash try/update.sh; echo "exit $?"; sleep 10; running
exit 0
