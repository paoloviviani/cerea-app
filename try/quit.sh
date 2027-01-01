#!/bin/bash
# Trial only. "Restart Now" with edits that are not saved, and with a logout's quit on top of it.
eval "$(sed -n '/^app=/,/^start()/p' try/real.sh)"
# The quit that loginwindow sends each app at a logout: aevt/quit with the reason 'rlgo'.
logout() { t 20 osascript -l JavaScript -e '
ObjC.import("Foundation");
function code(s){return s.split("").reduce((a,c)=>a*256+c.charCodeAt(0),0)}
var D=$.NSAppleEventDescriptor;
var e=D.appleEventWithEventClassEventIDTargetDescriptorReturnIDTransactionID(code("aevt"),code("quit"),D.descriptorWithBundleIdentifier("org.cerea.app.native"),-1,0);
e.setAttributeDescriptorForKeyword(D.descriptorWithTypeCode(code("rlgo")),code("why?"));
var err=Ref(); var r=e.sendEventWithOptionsTimeoutError(1,5,err); r.isNil()?"not sent: "+ObjC.unwrap(err[0].localizedDescription):"sent"'; }
# As fresh() of real.sh, but nothing of the case before may be left.
fresh() { quit; pkill -9 -f "^$app/Contents/MacOS/Cerea" && { echo "KILLED: it did not quit"; sleep 2; }; rm -rf $app /Applications/.cerea-update*; ditto $built $app; }
# How long until the app runs again, as another process than $1.
back() { for i in $(seq 90); do p=$(pgrep -f "^$app/Contents/MacOS/Cerea"); [ -n "$p" ] && [ "$p" != "$1" ] && { echo "opened again after $i s"; return; }; sleep 1; done; echo "never opened again"; ps -axo pid,etime,command | grep -E 'usr/bin/open|kill -0|Cerea' | grep -v grep; }
pid() { pgrep -f "^$app/Contents/MacOS/Cerea"; }
log() { grep try: /tmp/try.log; }
# An alert hangs while the runner's icon service does not answer (as in app.yml).
sudo killall -9 iconservicesd iconservicesagent 2>/dev/null
clang -fobjc-arc -framework AppKit scripts/warm-icons.m -o /tmp/warm && t 120 /tmp/warm "$built"
sw_vers
say "1 the edit is saved first: updated"
fresh; start --try-update --try-edit --try-saves; await 'try: restart'; back "$(pid)"; log; sleep 12; state
say "2 it can't be saved, Cancel: the app stays and nothing is installed; then again, Quit Anyway: updated"
fresh; start --try-update --try-edit --try-twice --try-press "Cancel,Quit Anyway"; await 'try: alert'; sleep 2; shot q2-alert; await 'try: still here'; state; old=$(pid); await 'press Quit'; back "$old"; log; sleep 12; state
say "3 a logout while the restart shuts down: the app ends, no update, not opened again"
fresh; start --try-update --try-slow; await 'try: shutting down'; sleep 2; logout; sleep 25; log; state; start; sleep 12; state
say "4 a logout while the alert is up, then Quit Anyway: the same"
fresh; start --try-update --try-edit --try-press "Quit Anyway"; await 'try: alert'; logout; sleep 30; log; state
say "5 a logout while the alert is up, then Cancel: the app stays"
fresh; start --try-update --try-edit --try-press "Cancel"; await 'try: alert'; logout; sleep 20; log; state
say "6 a logout with an update ready and nothing asked: not installed"
fresh; start --try-ready; await 'try: ready'; logout; sleep 10; log; state
say "7 control: a slow restart without a logout: updated"
fresh; start --try-update --try-slow; old=$(pid); await 'try: shutting down'; back "$old"; log; sleep 12; state
quit; exit 0
