#!/usr/bin/env bash
# Smoke test against the RUNNING plugin: drives every service command over IPC and
# checks data.json after each step. Needs noctalia running with halti/pill-tracker enabled.
# Your real data.json is backed up first and restored on exit (even on Ctrl-C).
set -u
D=~/.local/state/noctalia/plugins/data/halti/pill-tracker
F=$D/data.json
BACKUP=$(mktemp)
cp "$F" "$BACKUP" 2>/dev/null || echo '{"pills":[],"takenDate":"","nextId":1}' > "$BACKUP"
ipc() { noctalia msg plugin halti/pill-tracker:service all "$@" >/dev/null; sleep 0.7; }
reload() { noctalia msg plugins disable halti/pill-tracker >/dev/null && sleep 1 && noctalia msg plugins enable halti/pill-tracker >/dev/null; sleep 2; }
q() { python3 -c "import json,sys;d=json.load(open('$F'));print($1)"; }
restore() { cp "$BACKUP" "$F"; rm -f "$BACKUP" "$F.broken"; rmdir "$F.tmp" 2>/dev/null; reload; }
trap restore EXIT
pass=0; fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1: got [$2] want [$3]"; fi; }

echo '{"pills":[],"takenDate":"","nextId":1}' > $F; reload
check "empty start" "$(q 'len(d["pills"])')" "0"

ipc cmd '{"op":"add","name":"A","dose":"40","doseB":"60","unit":"mg","alt":true}'
check "add alt" "$(q 'd["pills"][0]["alt"], d["pills"][0]["anchor"]')" "True $(date +%F)"
ipc cmd '{"op":"add","name":"","dose":"1"}'
check "add without name ignored" "$(q 'len(d["pills"])')" "1"
ipc cmd '{"op":"add","name":"B","dose":"1","unit":"caps","alt":true,"doseB":""}'
check "alt without doseB -> not alt" "$(q 'd["pills"][1]["alt"]')" "False"
ipc cmd '{"op":"add","name":123,"dose":{"x":1}}'
check "non-string fields ignored" "$(q 'len(d["pills"])')" "2"
check "ids unique" "$(q '[p["id"] for p in d["pills"]]')" "[1, 2]"

ipc cmd '{"op":"swap","id":1}'
check "swap moves anchor +1 day" "$(q 'd["pills"][0]["anchor"]')" "$(date -d tomorrow +%F)"
ipc cmd '{"op":"swap","id":999}'
check "swap unknown id no-op" "$(q 'd["pills"][0]["anchor"]')" "$(date -d tomorrow +%F)"

ipc take
check "take" "$(q 'd["takenDate"]')" "$(date +%F)"
ipc take
check "take twice idempotent" "$(q 'd["takenDate"]')" "$(date +%F)"
ipc untake
check "untake" "$(q 'd["takenDate"]')" ""

ipc cmd '{"op":"settings","enabled":false,"hour":7,"minute":30,"every":15}'
check "settings valid" "$(q 'd["remind"]')" "{'enabled': False, 'every': 15, 'hour': 7, 'minute': 30}"
ipc cmd '{"op":"settings","hour":24,"minute":0,"every":30}'
check "hour 24 rejected" "$(q 'd["remind"]["hour"]')" "7"
ipc cmd '{"op":"settings","hour":9,"minute":0,"every":4}'
check "every 4 rejected" "$(q 'd["remind"]["every"]')" "15"
ipc cmd '{"op":"settings","hour":"x","minute":0,"every":30}'
check "hour text rejected" "$(q 'd["remind"]["hour"]')" "7"

ipc cmd 'not json'
ipc cmd '{"op":"rm -rf"}'
ipc bogus-event
check "junk ipc changes nothing" "$(q 'len(d["pills"])')" "2"

ipc cmd '{"op":"remove","id":2}'
check "remove" "$(q '[p["id"] for p in d["pills"]]')" "[1]"
ipc cmd '{"op":"remove","id":2}'
check "remove twice no-op" "$(q '[p["id"] for p in d["pills"]]')" "[1]"
check "no tmp file left" "$(ls $D | grep -c tmp)" "0"

# malformed rows + missing nextId
echo '{"pills":[5,"x",{"name":"noid"},{"id":7,"name":"Q","dose":"1","unit":"mg"}],"takenDate":""}' > $F; reload
ipc cmd '{"op":"add","name":"N","dose":"2","unit":"mg"}'
check "bad rows dropped, nextId > max id" "$(q '[p["id"] for p in d["pills"]]')" "[7, 8]"

# corrupt file kept
echo 'garbage{' > $F; rm -f $F.broken; reload
check "corrupt copied to .broken" "$(cat $F.broken)" "garbage{"
rm -f $F.broken

# failed save leaves data.json untouched (a directory blocks the temp file)
before=$(cat $F); mkdir $F.tmp
ipc cmd '{"op":"add","name":"FAIL","dose":"1","unit":"mg"}'
check "failed save keeps data.json" "$(cat $F)" "$before"
rmdir $F.tmp

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
