#!/usr/bin/env bash
# Smoke test against the RUNNING plugin: drives every service command over IPC and
# checks data.json after each step. Needs noctalia running with halti/pill-tracker enabled.
# Your real data.json is backed up first and restored on exit (even on Ctrl-C).
# Uses times 00:00 (always due) and 23:59 (never due, unless run in that minute).
set -u
D=~/.local/state/noctalia/plugins/data/halti/pill-tracker
F=$D/data.json
BACKUP=$(mktemp)
cp "$F" "$BACKUP" 2>/dev/null || echo '{"pills":[],"nextId":1}' > "$BACKUP"
TODAY=$(date +%F)

ipc() { noctalia msg plugin halti/pill-tracker:service all "$@" >/dev/null; sleep 0.7; }
reload() { noctalia msg plugins disable halti/pill-tracker >/dev/null && sleep 1 && noctalia msg plugins enable halti/pill-tracker >/dev/null; sleep 2; }
q() { python3 -c "import json;d=json.load(open('$F'));print($1)"; }
restore() { cp "$BACKUP" "$F"; rm -f "$BACKUP" "$F.broken"; rmdir "$F.tmp" 2>/dev/null; reload; }
trap restore EXIT
pass=0; fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1: got [$2] want [$3]"; fi; }
fresh() { echo '{"pills":[],"nextId":1}' > $F; reload; }

# ── v1 -> v2 migration (old global reminder time becomes each pill's time) ──
echo "{\"nextId\":5,\"pills\":[{\"alt\":true,\"anchor\":\"2026-11-29\",\"dose\":\"40\",\"doseB\":\"60\",\"id\":4,\"name\":\"A\",\"unit\":\"mg\"}],\"remind\":{\"enabled\":true,\"every\":30,\"hour\":8,\"minute\":5},\"takenDate\":\"$TODAY\"}" > $F; reload
ipc cmd '{"op":"settings","enabled":true,"every":30}'   # any write persists the migrated form
check "v1 pill kept with id/anchor" "$(q 'd["pills"][0]["id"], d["pills"][0]["anchor"], d["pills"][0]["alt"]')" "4 2026-11-29 True"
check "v1 reminder time -> pill time" "$(q 'd["pills"][0]["times"]')" "['08:05']"
check "v1 takenDate today -> slot taken" "$(q 'd["taken"]')" "{'4@08:05': True}"

# ── add / validation ──
fresh
ipc cmd '{"op":"add","name":"A","dose":"40","doseB":"60","unit":"mg","alt":true,"times":["00:00","23:59"]}'
check "add alt with two times" "$(q 'd["pills"][0]["alt"], d["pills"][0]["times"], d["pills"][0]["anchor"]')" "True ['00:00', '23:59'] $TODAY"
ipc cmd '{"op":"add","name":"","dose":"1","times":["09:00"]}'
ipc cmd '{"op":"add","name":"X","dose":"1","times":[]}'
ipc cmd '{"op":"add","name":"X","dose":"1","times":["25:00"]}'
ipc cmd '{"op":"add","name":123,"dose":{"x":1},"times":["09:00"]}'
check "invalid adds ignored" "$(q 'len(d["pills"])')" "1"
ipc cmd '{"op":"add","name":"B","dose":"1","unit":"caps","alt":true,"doseB":"","times":["0:01","00:01"]}'
check "alt w/o doseB off, times normalized+deduped" "$(q 'd["pills"][1]["alt"], d["pills"][1]["times"]')" "False ['00:01']"
ipc cmd '{"op":"add","name":"E","dose":"1","times":["00:00"],"sched":"every","every":1}'
ipc cmd '{"op":"add","name":"W","dose":"1","times":["00:00"],"sched":"weekdays","days":[]}'
check "every<2 and empty weekdays rejected" "$(q 'len(d["pills"])')" "2"
ipc cmd '{"op":"add","name":"E","dose":"1","times":["00:00"],"sched":"every","every":3,"alt":true,"doseB":"2"}'
check "every-N stored, alt forced off" "$(q 'd["pills"][2]["sched"], d["pills"][2]["every"], d["pills"][2]["alt"]')" "every 3 False"
ipc cmd '{"op":"add","name":"W","dose":"1","times":["00:00"],"sched":"weekdays","days":[5,1,1,9]}'
check "weekdays sorted, deduped, range-checked" "$(q 'd["pills"][3]["days"]')" "[1, 5]"
check "ids unique" "$(q '[p["id"] for p in d["pills"]]')" "[1, 2, 3, 4]"

# ── marks / take / untake ──
ipc cmd '{"op":"remove","id":3}'; ipc cmd '{"op":"remove","id":4}'
ipc cmd '{"op":"mark","id":1,"time":"23:59"}'
check "mark one slot" "$(q 'sorted(d["taken"].keys())')" "['1@23:59']"
ipc cmd '{"op":"mark","id":1,"time":"23:59"}'
check "mark again toggles off" "$(q 'len(d["taken"])')" "0"
ipc cmd '{"op":"mark","id":1,"time":"12:34"}'
ipc cmd '{"op":"mark","id":99,"time":"00:00"}'
check "mark unknown time/id ignored" "$(q 'len(d["taken"])')" "0"
ipc take
check "take marks only overdue slots" "$(q 'sorted(d["taken"].keys())')" "['1@00:00', '2@00:01']"
ipc take
check "take with none overdue marks next time" "$(q 'sorted(d["taken"].keys())')" "['1@00:00', '1@23:59', '2@00:01']"
ipc untake
check "untake clears today" "$(q 'len(d["taken"])')" "0"

# ── edit / swap / remove ──
ipc cmd '{"op":"edit","id":1,"name":"A2","dose":"40","doseB":"60","unit":"mg","alt":true,"times":["07:00"]}'
check "edit keeps anchor when cycle unchanged" "$(q 'd["pills"][0]["name"], d["pills"][0]["times"], d["pills"][0]["anchor"]')" "A2 ['07:00'] $TODAY"
ipc cmd '{"op":"swap","id":1}'
check "swap moves anchor +1 day" "$(q 'd["pills"][0]["anchor"]')" "$(date -d tomorrow +%F)"
ipc cmd '{"op":"edit","id":1,"name":"A2","dose":"40","unit":"mg","times":["07:00"],"sched":"every","every":2}'
check "edit with new schedule restarts cycle today" "$(q 'd["pills"][0]["sched"], d["pills"][0]["anchor"]')" "every $TODAY"
ipc cmd '{"op":"swap","id":2}'
check "swap on non-alt pill ignored" "$(q 'd["pills"][1]["anchor"]')" "$TODAY"
ipc cmd '{"op":"edit","id":42,"name":"Z","dose":"1","times":["07:00"]}'
ipc cmd '{"op":"remove","id":42}'
check "edit/remove unknown id ignored" "$(q 'len(d["pills"])')" "2"

# ── settings / junk ──
ipc cmd '{"op":"settings","enabled":false,"every":15}'
check "settings valid" "$(q 'd["remind"]')" "{'enabled': False, 'every': 15}"
ipc cmd '{"op":"settings","every":4}'
ipc cmd '{"op":"settings","every":"x"}'
check "bad interval rejected" "$(q 'd["remind"]["every"]')" "15"
ipc cmd 'not json'; ipc cmd '{"op":"rm -rf"}'; ipc bogus-event
check "junk ipc changes nothing" "$(q 'len(d["pills"])')" "2"
check "no tmp file left" "$(ls $D | grep -c tmp)" "0"

# ── load robustness ──
echo '{"pills":[5,"x",{"name":"noid"},{"id":7,"name":"Q","dose":"1","unit":"mg","times":["09:00"]}]}' > $F; reload
ipc cmd '{"op":"add","name":"N","dose":"2","unit":"mg","times":["09:00"]}'
check "bad rows dropped, nextId > max id" "$(q '[p["id"] for p in d["pills"]]')" "[7, 8]"
echo 'garbage{' > $F; rm -f $F.broken; reload
check "corrupt copied to .broken" "$(cat $F.broken)" "garbage{"
rm -f $F.broken

# ── failed save: file untouched and change rolled back in memory ──
fresh
before=$(cat $F); mkdir $F.tmp
ipc cmd '{"op":"add","name":"FAIL","dose":"1","unit":"mg","times":["09:00"]}'
check "failed save keeps data.json" "$(cat $F)" "$before"
rmdir $F.tmp
ipc cmd '{"op":"settings","enabled":true,"every":30}'
check "rolled-back add not written later" "$(q 'len(d["pills"])')" "0"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
