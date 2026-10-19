#!/bin/zsh
# J12 — the last audit findings (brief /tmp/cloppy-qc/briefs/J12.md): A07 (pause: a delayed
# FSEvents arrival must get the same pause-window test the rescan uses, and the pause state
# must survive a restart via <cache>/pause.json) and A12 (failure records for deleted files
# are pruned on every rescan / on a removed event; a hard cap of 1000 records, oldest first).
# Scratch folder /tmp/cloppy-J12 only; the named pasteboard com.lez.litdoc.test-J12 keeps
# everything off the real clipboard; every instance runs --debug-no-drag-monitor with its own
# cache dir under the scratch folder and in command-line mode (--watch/--optimized-dir), so
# the REAL settings.json and the REAL cache are never touched. The REAL LitDoc (LaunchAgent
# com.lez.litdoc since the 2026-10-19 install) stays untouched: its pid is recorded read-only
# at the start (launchctl print) and verified at the end; the retired com.lez.cloppy agent
# must stay unloaded (checked too); its settings.json sha-compared before/after. Tests stop
# only the instances they started. Checks:
#   Q1  pause → PNG in the folder → Resume → `fsevent <png>` (the debug command that feeds
#       the exact FSEvents-callback code): the file stays untouched (no marker, no copy)
#       over 2 rescans; a PNG added after Resume and fed through `fsevent` IS optimised (A07a)
#   Q2  pause → PNG in → SIGTERM → restart on the same cache: starts paused (dump + restored
#       line), the PNG stays untouched over 2 rescans, `menu resume` keeps it untouched, a
#       new PNG is optimised; pause.json checked at every step (A07b)
#   Q3  corrupt pause.json → starts running, exactly one restored line (saying so), works
#   Q4  three failing PNGs → failures=3 (settings dump); deleted → failures=0 after the next
#       rescan (--debug-no-fsevents, so only the rescan can prune); the watcher still works;
#       with --debug-failure-cap 2 only 2 records survive; a Removed event prunes at once
#       with real FSEvents and no rescan due (A12)
#   Q5  FSEvents coalesces flags per path: an EXISTING new PNG fed with
#       `fsevent <png> created,removed` is still an arrival → optimised; a failed, then
#       deleted file fed with `fsevent <path> removed` → its failure record is gone (r2)
#   Z   hygiene: real agent/settings untouched, scratch-only caches, no drag monitor,
#       nothing left running, log format, no temp files left
# Re-runnable: wipes the scratch folder at the start.

set -u

ROOT=${0:A:h:h}   # …/tests/J12.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J12
PBNAME=com.lez.litdoc.test-J12
LOG=$S/litdoc.log
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded
REAL_SETTINGS="$HOME/Library/Application Support/LitDoc/settings.json"

PASS=0
FAIL=0
APP_PID=
typeset -a APP_PIDS   # every instance THIS test started
WATCH= OPT= TAG=

check() {  # check <id> <ok(0/1)> <detail with numbers>
  if (( $2 )); then
    print "PASS $1 — $3"
    PASS=$(( PASS + 1 ))
  else
    print "FAIL $1 — $3"
    FAIL=$(( FAIL + 1 ))
  fi
}

wait_for() {  # wait_for <fixed string> <timeout seconds> — greps the log until found
  local pattern=$1 timeout=${2:-10}
  local deadline=$(( $(date +%s) + timeout ))
  while (( $(date +%s) < deadline )); do
    grep -qF -- "$pattern" "$LOG" && return 0
    sleep 0.25
  done
  grep -qF -- "$pattern" "$LOG"
}

count_log() { grep -cF -- "$1" "$LOG" }   # 0 when absent (grep prints 0, exit 1 — fine)

sha() { shasum -a 256 -- "$1" 2>/dev/null | awk '{print $1}' }

tagged() { [[ $(xattr -p com.lez.litdoc.optimised "$1" 2>/dev/null) == true ]] }

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

dbg() { "$S/postdebug" "$1" >/dev/null 2>&1 }
dbg_now() { dbg "$@"; sleep 0.6 }   # post a debug command, let its log lines land
menu() { dbg "menu${1:+ $1}" }
menu_now() { menu "$@"; sleep 0.6 }
menu_line() { grep -E "Z menu $1" "$LOG" | tail -1 }   # newest "menu …" line

settings_cmd() { dbg "settings $*" }
settings_line() { grep -E 'Z settings mode=' "$LOG" | tail -1 }   # newest dump line

# Posts a dump and prints the failure total it reports: <n> for "failures=[…=<n>…]", 0 for
# "failures=[]", and "" when the line carries no failures field at all (older build).
failures_now() {
  settings_cmd dump >/dev/null 2>&1
  sleep 0.5
  local line field
  line=$(settings_line)
  field=$(print -r -- "$line" | sed -nE 's/.* (failures=\[[^]]*\]).*/\1/p')
  if [[ -z $field ]]; then print -r -- ""; return; fi
  if [[ $field == 'failures=[]' ]]; then print 0; return; fi
  print -r -- "$field" | sed -nE 's/failures=\[[^] ]*=([0-9]+).*/\1/p'
}

wait_failures() {  # wait_failures <n> <timeout> — until the dump reports exactly <n>
  local want=$1 timeout=${2:-20}
  local deadline=$(( $(date +%s) + timeout )) got
  while (( $(date +%s) < deadline )); do
    got=$(failures_now)
    [[ $got == $want ]] && return 0
    sleep 0.5
  done
  [[ $(failures_now) == $want ]]
}

cards_now() {  # posts a dump, prints the newest "cards <n>" count
  dbg dump >/dev/null 2>&1
  sleep 0.5
  grep -E 'Z cards [0-9]+$' "$LOG" | tail -1 | awk '{print $NF}'
}

STARTED_AT_COUNT=0
DEBUG_AT_COUNT=0
start_app() {  # start_app [extra args…] — manual instance; $WATCH/$OPT/$TAG set by the caller.
  # Both before-counts are taken BEFORE the launch: a warm app can log its lines faster than
  # any count taken after it. The debug-observer count is the J07 lesson — a pid exists
  # before its observer is registered, and a command posted in between is silently lost.
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  DEBUG_AT_COUNT=$(grep -c 'debug commands enabled' "$LOG")
  "$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache-$TAG" --log "$LOG" \
    --optimized-dir "$OPT" --pasteboard "$PBNAME" --rescan-interval 5 \
    --debug-commands --debug-dry-open --debug-no-drag-monitor "$@" \
    >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
  APP_PID=$!
  APP_PIDS+=($APP_PID)
}

wait_started() {  # the NEXT started line AND its own "debug commands enabled" line
  local timeout=${1:-15}
  local deadline=$(( $(date +%s) + timeout ))
  while (( $(date +%s) < deadline )); do
    (( $(grep -c 'started LitDoc' "$LOG") > STARTED_AT_COUNT )) \
      && (( $(grep -c 'debug commands enabled' "$LOG") > DEBUG_AT_COUNT )) && return 0
    sleep 0.25
  done
  (( $(grep -c 'debug commands enabled' "$LOG") > DEBUG_AT_COUNT ))
}

stop_app() {
  local rc=0
  if [[ -n $APP_PID ]] && kill -0 $APP_PID 2>/dev/null; then
    kill -TERM $APP_PID
    wait $APP_PID
    rc=$?
  fi
  APP_PID=
  return $rc
}

stop_app_checked() {  # stop_app_checked <id> — SIGTERM: exit 0 + a new "stopped" line
  local id=$1 before after rc
  before=$(grep -c 'stopped (signal' "$LOG")
  stop_app
  rc=$?
  after=$(grep -c 'stopped (signal' "$LOG")
  check "$id-sigterm-exit0" $(( rc == 0 )) "SIGTERM exit status $rc"
  check "$id-sigterm-stopped-line" $(( after > before )) "stopped line logged (before=$before after=$after)"
}

# pause_json_field <file> <expr over d> — prints eval(expr) with d = the decoded pause.json
pause_json_field() {
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$1" "$2"
}

# ---------------------------------------------------------------- setup

# The REAL agent is LitDoc (com.lez.litdoc) since the 2026-10-19 install; the OLD Cloppy
# label is retired and must stay unloaded. Record both read-only and the sha of the live
# settings.json; the last section proves none of them changed (a live agent the user has
# quit is not a failure — only a change is).
REAL_AGENT_PID=$(agent_pid_of "$REAL_LABEL")
REAL_OLD_AGENT_PID=$(agent_pid_of "$REAL_OLD_LABEL")
if [[ -n $REAL_AGENT_PID ]]; then
  print "info: real agent com.lez.litdoc pid=$REAL_AGENT_PID (must be unchanged at the end)"
else
  print "info: real agent com.lez.litdoc not running (its state must be unchanged at the end)"
fi
if [[ -n $REAL_OLD_AGENT_PID ]]; then
  print "info: real old agent com.lez.cloppy pid=$REAL_OLD_AGENT_PID (must be unchanged at the end)"
else
  print "info: real old agent com.lez.cloppy not loaded (must stay not loaded)"
fi
REAL_SETTINGS_SHA0=none
[[ -f $REAL_SETTINGS ]] && REAL_SETTINGS_SHA0=$(sha "$REAL_SETTINGS")

rm -rf "$S"
mkdir -p "$S"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
if ! swiftc -O -swift-version 5 -o "$S/postdebug" "$ROOT/tests/postdebug.swift" 2> "$S/postdebug-build.err"; then
  print "FAIL setup — postdebug build failed"; cat "$S/postdebug-build.err"; exit 1
fi

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)   # narrow-space names: glob it
OTHER=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 9.49.39*PM.png)
[[ -f $REF && $(stat -f %z "$REF") -gt 50000 ]] || { print "FAIL setup — reference fixture missing"; exit 1 }
[[ -f $OTHER && $(stat -f %z "$OTHER") -gt 50000 ]] || { print "FAIL setup — second fixture missing"; exit 1 }
check S1 1 "fixtures ready ($(stat -f %z "$REF") + $(stat -f %z "$OTHER") bytes)"

# ================================================================ Q1: the delayed event (A07a)

# --debug-no-fsevents gives full control of arrival: nothing reaches the watcher except the
# rescans and the `fsevent <path>` debug command, which feeds the exact code the FSEvents
# callback runs. The PNG is copied while paused, THEN Resume, THEN the event — the "late"
# delivery the audit described.
Q1=$S/q1
rm -rf "$Q1"; mkdir -p "$Q1/watch" "$Q1/opt"
WATCH=$(realpath "$Q1/watch"); OPT=$Q1/opt; TAG=q1
start_app --debug-no-fsevents
wait_started 15 || check Q1-start 0 "app did not start"
check Q1-start 1 "app started with --debug-commands --debug-no-fsevents"

menu pause
wait_for "Z paused" 3
check Q1-paused $(( $? == 0 )) "pause logged: $(grep -F 'Z paused' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
cp "$REF" "$WATCH/late.png"; chmod u+w "$WATCH/late.png"
sleep 1
menu resume
wait_for "Z resumed" 3
check Q1-resumed $(( $? == 0 )) "resume logged: $(grep -F 'Z resumed' "$LOG" | tail -1 | sed 's/^[^ ]* //')"

dbg "fsevent $WATCH/late.png"   # the delayed arrival, after the Resume
sleep 11                        # ≥ 2 rescans at the 5 s interval
Q1_OPT=$(( $(count_log "optimised $OPT/late.png ") == 0 ))
Q1_TAG=0; tagged "$WATCH/late.png" && Q1_TAG=1
Q1_COPY=0; [[ -e $OPT/late.png ]] && Q1_COPY=1
Q1_CARDS=$(cards_now)
check Q1-late-untouched $(( Q1_OPT && ! Q1_TAG && ! Q1_COPY && Q1_CARDS == 0 )) \
  "late.png after Resume+fsevent: optimised lines=$(count_log "optimised $OPT/late.png ") marker=$Q1_TAG copy=$Q1_COPY cards=$Q1_CARDS (2 rescans passed)"
check Q1-late-line $(( $(count_log "ignored $WATCH/late.png: added during pause") >= 1 )) \
  "the window test ran on the event: $(grep -F "ignored $WATCH/late.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"

cp "$OTHER" "$WATCH/fresh.png"; chmod u+w "$WATCH/fresh.png"
dbg "fsevent $WATCH/fresh.png"   # added after the Resume: must go through
if wait_for "optimised $OPT/fresh.png " 15; then
  check Q1-fresh-optimised 1 "file added after Resume IS optimised: $(grep -F "optimised $OPT/fresh.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check Q1-fresh-optimised 0 "fresh.png not optimised within 15 s of its fsevent"
fi
sleep 0.6
Q1_FRESH_CARDS=$(cards_now)
check Q1-fresh-card $(( Q1_FRESH_CARDS == 1 )) "dump shows $Q1_FRESH_CARDS card(s) for fresh.png (need 1)"
stop_app_checked Q1-stop

# ================================================================ Q2: the pause survives a restart (A07b)

Q2=$S/q2
rm -rf "$Q2"; mkdir -p "$Q2/watch" "$Q2/opt"
WATCH=$(realpath "$Q2/watch"); OPT=$Q2/opt; TAG=q2
PJ=$S/cache-q2/pause.json
start_app
wait_started 15 || check Q2-start 0 "app did not start"
check Q2-start 1 "app started (real FSEvents)"

menu pause
wait_for "Z paused" 3
PAUSE_AT=$(date +%s)
Q2_JSON=0
[[ -f $PJ ]] && [[ $(pause_json_field "$PJ" 'd["paused"]') == True ]] && Q2_JSON=1
check Q2-json-paused $Q2_JSON "pause.json written at Pause: $( [[ -f $PJ ]] && head -c 60 "$PJ" | tr '\n' ' ' || print "missing")"

cp "$REF" "$WATCH/during.png"; chmod u+w "$WATCH/during.png"
sleep 6   # a rescan passes while paused: the file is skipped
Q2A_OPT=$(( $(count_log "optimised $OPT/during.png ") == 0 ))
Q2A_TAG=0; tagged "$WATCH/during.png" && Q2A_TAG=1
Q2A_COPY=0; [[ -e $OPT/during.png ]] && Q2A_COPY=1
check Q2-while-paused $(( Q2A_OPT && ! Q2A_TAG && ! Q2A_COPY )) \
  "while paused: optimised lines=$(count_log "optimised $OPT/during.png ") marker=$Q2A_TAG copy=$Q2A_COPY"

stop_app_checked Q2a-stop
Q2_JSON2=0
[[ -f $PJ ]] && [[ $(pause_json_field "$PJ" 'd["paused"]') == True ]] && Q2_JSON2=1
check Q2-json-still-paused $Q2_JSON2 "pause.json still says paused after the SIGTERM"

start_app   # same cache dir → the persisted pause state is loaded
wait_started 15 || check Q2b-start 0 "app did not restart"
check Q2b-start 1 "app restarted on the same cache"
if wait_for "pause state restored (paused" 10; then
  Q2_RESTORED=$(grep -F 'pause state restored (paused' "$LOG" | tail -1 | sed 's/^[^ ]* //')
  check Q2-restored-line 1 "log: $Q2_RESTORED"
else
  check Q2-restored-line 0 "no 'pause state restored (paused…' line after the restart"
fi
menu_now
Q2_ICON=$(menu_line 'icon=' | sed -nE 's/.*Z menu icon=([A-Za-z0-9.-]+) .*/\1/p')
Q2_TITLE=$(menu_line 'item 1' | sed -nE 's/.*title="([^"]*)".*/\1/p')
Q2_PAUSED=0
[[ $(menu_line 'icon=' | grep -c 'paused=yes') == 1 && $Q2_TITLE == "Resume automatic optimisation" ]] && Q2_PAUSED=1
check Q2-starts-paused $Q2_PAUSED \
  "restart while paused: icon='$Q2_ICON', item 1='$Q2_TITLE' (dump: $(menu_line 'icon=' | sed 's/^[^ ]* //'))"

sleep 11   # ≥ 2 rescans after the restart: the loaded windows keep them off during.png
Q2B_OPT=$(( $(count_log "optimised $OPT/during.png ") == 0 ))
Q2B_TAG=0; tagged "$WATCH/during.png" && Q2B_TAG=1
Q2B_COPY=0; [[ -e $OPT/during.png ]] && Q2B_COPY=1
Q2B_CARDS=$(cards_now)
check Q2-untouched-after-restart $(( Q2B_OPT && ! Q2B_TAG && ! Q2B_COPY && Q2B_CARDS == 0 )) \
  "after restart+2 rescans: optimised lines=$(count_log "optimised $OPT/during.png ") marker=$Q2B_TAG copy=$Q2B_COPY cards=$Q2B_CARDS"

menu resume
wait_for "Z resumed" 3
sleep 6   # 1+ rescan after the resume: the closed (restored) window still covers it
Q2C_OPT=$(( $(count_log "optimised $OPT/during.png ") == 0 ))
Q2C_TAG=0; tagged "$WATCH/during.png" && Q2C_TAG=1
Q2C_COPY=0; [[ -e $OPT/during.png ]] && Q2C_COPY=1
check Q2-after-resume-untouched $(( Q2C_OPT && ! Q2C_TAG && ! Q2C_COPY )) \
  "after menu resume: optimised lines=$(count_log "optimised $OPT/during.png ") marker=$Q2C_TAG copy=$Q2C_COPY (still untouched)"

cp "$OTHER" "$WATCH/after.png"; chmod u+w "$WATCH/after.png"
if wait_for "optimised $OPT/after.png " 15; then
  check Q2-new-file 1 "file after the resume IS optimised: $(grep -F "optimised $OPT/after.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check Q2-new-file 0 "after.png not optimised within 15 s of the resume"
fi

# pause.json after the resume: running again, one window that brackets the original pause
Q2_AFTER=$(python3 -I -c '
import json, sys, datetime
try:
    d = json.load(open(sys.argv[1]))
    w = d["windows"][0]
    p = datetime.datetime.fromtimestamp(int(sys.argv[2]), datetime.timezone.utc)
    s = datetime.datetime.fromisoformat(w["start"].replace("Z", "+00:00"))
    e = datetime.datetime.fromisoformat(w["end"].replace("Z", "+00:00"))
    print(1 if (d["paused"] is False and len(d["windows"]) >= 1 and s <= p <= e) else 0)
except Exception:
    print(0)
' "$PJ" "$PAUSE_AT")
check Q2-json-after $Q2_AFTER \
  "pause.json after resume: paused=false, window brackets the pause ($( [[ -f $PJ ]] && python3 -I -c 'import json; d=json.load(open("'"$PJ"'")); print(str(len(d.get("windows",[]))) + " window(s)")' || print "missing"))"
stop_app_checked Q2b-stop

# ================================================================ Q3: corrupt pause.json

Q3=$S/q3
rm -rf "$Q3"; mkdir -p "$Q3/watch" "$Q3/opt" "$S/cache-q3"
WATCH=$(realpath "$Q3/watch"); OPT=$Q3/opt; TAG=q3
print 'this is not json {' > "$S/cache-q3/pause.json"   # exists, but unreadable
Q3_RESTORED_BEFORE=$(grep -c 'pause state restored' "$LOG")
start_app
wait_started 15 || check Q3-start 0 "app did not start"
check Q3-start 1 "app started with a corrupt pause.json"
Q3_LINES=$(( $(grep -c 'pause state restored' "$LOG") - Q3_RESTORED_BEFORE ))
Q3_LINE=$(grep -F 'pause state restored' "$LOG" | tail -1 | sed 's/^[^ ]* //')
Q3_ONE=0
[[ $Q3_LINES == 1 && $Q3_LINE == *"unreadable"* && $Q3_LINE == *"running, 0 windows"* ]] && Q3_ONE=1
check Q3-one-line $Q3_ONE "$Q3_LINES restored line(s): '$Q3_LINE' (need exactly one, saying unreadable + running)"
menu_now
check Q3-running $(( $(menu_line 'icon=' | grep -c 'paused=no') == 1 )) \
  "starts running: $(menu_line 'icon=' | sed 's/^[^ ]* //')"
cp "$REF" "$Q3/watch/good.png"; chmod u+w "$Q3/watch/good.png"
if wait_for "optimised $OPT/good.png " 15; then
  check Q3-works 1 "a PNG is optimised normally: $(grep -F "optimised $OPT/good.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check Q3-works 0 "good.png not optimised within 15 s"
fi
stop_app_checked Q3-stop

# ================================================================ Q4: failure memory (A12)

# Three files with corrupt data but real .png names, over 50 KB: pngquant fails on each, so
# each leaves a failure record. --debug-no-fsevents: after they are deleted, only the rescan
# can prune the records.
Q4=$S/q4
rm -rf "$Q4"; mkdir -p "$Q4/watch" "$Q4/opt"
WATCH=$(realpath "$Q4/watch"); OPT=$Q4/opt; TAG=q4
for i in 1 2 3; do head -c 60000 /dev/urandom > "$WATCH/bad$i.png"; done
start_app --debug-no-fsevents
wait_started 15 || check Q4-start 0 "app did not start"
check Q4-start 1 "app started with three failing PNGs waiting"
Q4F=$(failures_now)
if wait_failures 3 40; then
  check Q4-failures-3 1 "three failures remembered: failures=$Q4F -> $(failures_now) ($(grep -cE 'Z error .*bad[0-9]+.png' "$LOG") error lines)"
else
  check Q4-failures-3 0 "failures never reached 3 (last: $(failures_now))"
fi
rm -f "$WATCH"/bad1.png "$WATCH"/bad2.png "$WATCH"/bad3.png
if wait_failures 0 20; then
  check Q4-pruned 1 "records for deleted files pruned by the next rescan: failures=$(failures_now)"
else
  check Q4-pruned 0 "failures still $(failures_now) after the files were deleted + a rescan"
fi
cp "$REF" "$Q4/watch/good.png"; chmod u+w "$Q4/watch/good.png"
if wait_for "optimised $OPT/good.png " 15; then
  check Q4-still-works 1 "the watcher still optimises after the prune: $(grep -F "optimised $OPT/good.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check Q4-still-works 0 "good.png not optimised after the prune"
fi
stop_app_checked Q4a-stop

# The cap: --debug-failure-cap 2 keeps only the two newest records (oldest drop first).
Q4C=$S/q4c
rm -rf "$Q4C"; mkdir -p "$Q4C/watch" "$Q4C/opt"
WATCH=$(realpath "$Q4C/watch"); OPT=$Q4C/opt; TAG=q4c
for i in 1 2 3; do head -c 60000 /dev/urandom > "$WATCH/bad$i.png"; done
start_app --debug-no-fsevents --debug-failure-cap 2
wait_started 15 || check Q4c-start 0 "app did not start (--debug-failure-cap 2)"
check Q4c-start 1 "app started with --debug-failure-cap 2"
if wait_failures 2 40; then
  check Q4-cap-2 1 "cap 2: three failures, only 2 records kept (failures=$(failures_now))"
else
  check Q4-cap-2 0 "failures=$(failures_now) with cap 2 (need 2)"
fi
stop_app_checked Q4c-stop

# The removed-event prune: real FSEvents, rescan every 60 s — after `rm`, the record can
# only be gone before the next rescan if the Removed event itself pruned it.
Q4B=$S/q4b
rm -rf "$Q4B"; mkdir -p "$Q4B/watch" "$Q4B/opt"
WATCH=$(realpath "$Q4B/watch"); OPT=$Q4B/opt; TAG=q4b
start_app --rescan-interval 60
wait_started 15 || check Q4b-start 0 "app did not start"
check Q4b-start 1 "app started (real FSEvents, rescan every 60 s)"
head -c 60000 /dev/urandom > "$WATCH/bad1.png"
if wait_failures 1 40; then
  check Q4b-remembered 1 "the failing PNG is remembered (failures=$(failures_now))"
else
  check Q4b-remembered 0 "failures never reached 1 (last: $(failures_now))"
fi
rm -f "$WATCH/bad1.png"
if wait_failures 0 20; then
  check Q4b-removed-event 1 "the Removed event pruned the record at once: failures=$(failures_now) (no rescan due)"
else
  check Q4b-removed-event 0 "failures still $(failures_now) after the removal (no rescan had run)"
fi
stop_app_checked Q4b-stop

# ================================================================ Q5: coalesced flags (r2)

# FSEvents coalesces flags per path: a delete + re-create, or a fresh file in a busy
# folder, can deliver Created|Removed together. The EXISTING file must still be treated
# as an arrival; only an event whose path no longer exists is a removal. --debug-no-fsevents
# with a 60 s rescan: nothing but the fsevent command can drive the watcher here, so the
# optimisation (part 1) and the prune (part 2) are provably the event's doing.
Q5=$S/q5
rm -rf "$Q5"; mkdir -p "$Q5/watch" "$Q5/opt"
WATCH=$(realpath "$Q5/watch"); OPT=$Q5/opt; TAG=q5
start_app --debug-no-fsevents --rescan-interval 60
wait_started 15 || check Q5-start 0 "app did not start"
check Q5-start 1 "app started (--debug-no-fsevents, rescan every 60 s)"

cp "$REF" "$WATCH/coalesced.png"; chmod u+w "$WATCH/coalesced.png"
dbg "fsevent $WATCH/coalesced.png created,removed"   # coalesced flags, file EXISTS
if wait_for "optimised $OPT/coalesced.png " 15; then
  Q5A_TAG=0; tagged "$WATCH/coalesced.png" && Q5A_TAG=1
  Q5A_COPY=0; [[ -f $OPT/coalesced.png ]] && Q5A_COPY=1
  check Q5-coalesced-arrival $(( Q5A_TAG && Q5A_COPY )) \
    "existing file + Created|Removed flags → arrival: marker=$Q5A_TAG copy=$Q5A_COPY ($(grep -F "optimised $OPT/coalesced.png" "$LOG" | tail -1 | sed 's/^[^ ]* //'))"
else
  check Q5-coalesced-arrival 0 "coalesced.png never optimised — the Removed bit dropped a live arrival (no rescan was due)"
fi

head -c 60000 /dev/urandom > "$WATCH/gone.png"
dbg "fsevent $WATCH/gone.png created"   # arrives, fails pngquant → one failure record
if wait_failures 1 40; then
  check Q5-failed-remembered 1 "the failing PNG is remembered (failures=$(failures_now))"
else
  check Q5-failed-remembered 0 "failures never reached 1 (last: $(failures_now))"
fi
rm -f "$WATCH/gone.png"
dbg "fsevent $WATCH/gone.png removed"   # the path is gone now: a removal → record pruned
if wait_failures 0 15; then
  check Q5-removed-prunes 1 "the removed event pruned the record at once: failures=$(failures_now) (no rescan due)"
else
  check Q5-removed-prunes 0 "failures still $(failures_now) after the removed event (no rescan had run)"
fi
stop_app_checked Q5-stop

# ================================================================ hygiene

REAL_AGENT_AFTER=$(agent_pid_of "$REAL_LABEL")
if [[ -n $REAL_AGENT_PID ]]; then
  check Z-real-agent $(( REAL_AGENT_AFTER == REAL_AGENT_PID )) \
    "the real agent com.lez.litdoc still runs pid=$REAL_AGENT_PID (now: ${REAL_AGENT_AFTER:-gone})"
else
  check Z-real-agent-still-not-running $(( ${#REAL_AGENT_AFTER} == 0 )) \
    "the real agent com.lez.litdoc was not running before and still is not (now: ${REAL_AGENT_AFTER:-running}) — nothing here may start it"
fi
REAL_OLD_AGENT_AFTER=$(agent_pid_of "$REAL_OLD_LABEL")
check Z-real-old-agent $(( REAL_OLD_AGENT_AFTER == REAL_OLD_AGENT_PID )) \
  "the old agent com.lez.cloppy: ${REAL_OLD_AGENT_PID:-not loaded} → ${REAL_OLD_AGENT_AFTER:-not loaded} (must stay not loaded)"
Z_SETTINGS=0
if [[ $REAL_SETTINGS_SHA0 == none ]]; then
  [[ ! -e $REAL_SETTINGS ]] && Z_SETTINGS=1
elif [[ $(sha "$REAL_SETTINGS") == "$REAL_SETTINGS_SHA0" ]]; then
  Z_SETTINGS=1
fi
check Z-real-settings $Z_SETTINGS \
  "the REAL settings.json untouched by this suite (sha ${REAL_SETTINGS_SHA0:0:12}…)"

BAD_CACHES=$(grep 'started LitDoc' "$LOG" | grep -vc 'cache=/tmp/cloppy-J12' || true)
check Z-scratch-caches $(( BAD_CACHES == 0 )) \
  "$BAD_CACHES instance(s) ran outside the scratch cache ($S) — the real cache was never used"
BAD_MONITOR=$(grep 'started LitDoc' "$LOG" | grep -vc 'noDragMonitor=true' || true)
check Z-no-drag-monitor $(( BAD_MONITOR == 0 && $(count_log "drag monitor started (pasteboard=drag)") == 0 )) \
  "$BAD_MONITOR started line(s) without the flag; $(count_log 'drag monitor started (pasteboard=drag)') real drag-monitor line(s)"

LEFT=0; LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    LEFT=$(( LEFT + 1 ))
    LEFT_DETAIL="$LEFT_DETAIL $pid"
  fi
done
check Z-nothing-running $(( LEFT == 0 )) "every instance this test started has exited (still running:${LEFT_DETAIL:- none})"
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
# sandbox_extension_*: the sandboxed test parent's exec bookkeeping, not LitDoc's output
# (see J02's T12; the J16 build symlink trips issue_file_to_process too).
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "watch-mode instances wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr (should be none)"
BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
check Z-log-format $(( BADLINES == 0 )) "$BADLINES malformed log line(s) (every line: ISO-8601 UTC prefix)"
TMP_LEFT=$(find "$S" -name '.pause.json.tmp-*' -o -name '.settings.json.tmp-*' 2>/dev/null | wc -l | tr -d ' ')
check Z-no-temp-left $(( TMP_LEFT == 0 )) "$TMP_LEFT temp file(s) (pause.json/settings.json) left behind"

# ---------------------------------------------------------------- summary

print ""
print "J12: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
