#!/bin/zsh
# J07 — menu bar, single instance, installer (PLAN.md §4 MenuBar/Single-instance rows, §6, §10).
# Scratch folder /tmp/cloppy-J07 only; the named pasteboard com.lez.litdoc.test-J07 keeps
# everything off the real clipboard. The install tests use ONLY the test label
# com.lez.litdoc.test-J07 with --prefix /tmp/cloppy-J07/inst — the real label,
# ~/Library/LaunchAgents and ~/Library/Application Support are never written (I1/I3 verify).
# Tests stop only the instances they started; the launchd test label is booted out again by
# --uninstall at the end. Sections: M1 menu dump, M2 pause semantics (arrivals during a
# pause stay untouched after Resume, M2b: an in-flight file finishes), M4 open-log (dry),
# M3 menu quit, L1 single-instance lock, I1 --print, I2 test install via launchd (restart
# after kill -9, quit stays quit, uninstall), I4 uninstall safety under a fake HOME, the
# J02/J03 regressions, I3 + hygiene.

set -u

ROOT=${0:A:h:h}   # …/tests/J07.sh → repository root (build.sh, Sources/, install.sh, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J07
LABEL=com.lez.litdoc.test-J07
PREFIX_DIR=$S/inst
PBNAME=com.lez.litdoc.test-J07
LOG=$S/litdoc.log
REAL_APP="$HOME/Library/Application Support/LitDoc"
REAL_PLIST="$HOME/Library/LaunchAgents/com.lez.litdoc.plist"
REAL_CACHE="$HOME/Library/Caches/LitDoc"

PASS=0
FAIL=0
APP_PID=
typeset -a APP_PIDS   # every instance THIS test started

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
  local pattern=$1 timeout=${2:-10} waited=0
  while (( waited < timeout )); do
    grep -qF -- "$pattern" "$LOG" && return 0
    sleep 0.25
    waited=$(( waited + 0.25 ))
  done
  grep -qF -- "$pattern" "$LOG"
}

wait_new_re() {  # wait_new_re <ERE> <timeout> — waits for a NEW line matching the pattern
  local pattern=$1 timeout=${2:-10} before after waited=0
  before=$(grep -cE "$pattern" "$LOG")
  while (( waited < timeout )); do
    after=$(grep -cE "$pattern" "$LOG")
    (( after > before )) && return 0
    sleep 0.25
    waited=$(( waited + 0.25 ))
  done
  after=$(grep -cE "$pattern" "$LOG")
  (( after > before ))
}

count_log() { grep -cF -- "$1" "$LOG" }   # 0 when absent (grep prints 0, exit 1 — fine)

wait_started() {  # the NEXT "started LitDoc" line AND its debug observer: every instance
  # here runs --debug-commands, and a pid exists before its observer is registered — a
  # command posted in between is silently lost (AGENTS.md lesson, J11 round 2).
  local timeout=${1:-15} before after waited=0
  before=$(grep -c 'started LitDoc' "$LOG")
  while (( waited < timeout )); do
    after=$(grep -c 'started LitDoc' "$LOG")
    (( after > before )) && break
    sleep 0.25
    waited=$(( waited + 0.25 ))
  done
  after=$(grep -c 'started LitDoc' "$LOG")
  (( after > before )) || return 1
  wait_for "debug commands enabled" 5
}

start_app() {  # start_app [extra args…] — manual instance, all paths under $S
  "$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache" --log "$LOG" \
    --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 \
    --debug-commands --debug-dry-open --debug-no-drag-monitor "$@" \
    >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
  APP_PID=$!
  APP_PIDS+=($APP_PID)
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

menu() { "$S/postdebug" "menu${1:+ $1}" >/dev/null 2>&1 }
menu_now() { menu "$@"; sleep 0.6 }   # post a menu command, let its log lines land

menu_line() { grep -E "Z menu $1" "$LOG" | tail -1 }   # newest "menu …" line

cards_now() {  # posts a dump, prints the newest "cards <n>" count
  "$S/postdebug" dump >/dev/null 2>&1
  sleep 0.5
  grep -E '^[0-9T:-]+Z cards [0-9]+$' "$LOG" | tail -1 | awk '{print $NF}'
}

agent_pid() {  # pid of the launchd test label, empty when it has none
  launchctl print "gui/$(id -u)/$LABEL" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

agent_state() {  # the job's own state line (the first "state = " of launchctl print)
  launchctl print "gui/$(id -u)/$LABEL" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*state = (.*)$/\1/p' | head -1
}

tagged() { [[ $(xattr -p com.lez.litdoc.optimised "$1" 2>/dev/null) == true ]] }

# ---------------------------------------------------------------- setup

rm -rf "$S"
mkdir -p "$S/watch" "$S/cache" "$S/cache2" "$S/opt"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"
WATCH=$(realpath "$S/watch")   # the app realpath's --watch; log lines carry /private/tmp/…
OPT="$S/opt"                    # --optimized-dir as configured (NOT realpath'd, like J02)

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
if ! swiftc -O -swift-version 5 -o "$S/postdebug" "$ROOT/tests/postdebug.swift" 2> "$S/postdebug-build.err"; then
  print "FAIL setup — postdebug build failed"; cat "$S/postdebug-build.err"; exit 1
fi

# The LIVE install is LitDoc (com.lez.litdoc, ~/Library/Application Support/LitDoc,
# ~/Library/Caches/LitDoc) since the user ran the new install.sh on 2026-10-19; the OLD
# Cloppy set (agent com.lez.cloppy, …/Cloppy, ~/Library/Caches/Cloppy) is retired and
# mostly gone — BOTH sets are still treated as real here. Everything below must leave
# whichever exists exactly as it was: the app folders and plists identical at the end
# (I1/I3), the caches present-if-present, and the agents (read-only launchctl print) in
# the SAME STATE — running with the same pid, or still quit: the user may quit their
# agent at any time (J15 QC: they did, mid-session), a quit agent is not "not installed",
# and the retired old agent must stay not loaded.
REAL_OLD_LABEL=com.lez.cloppy
REAL_OLD_APP="$HOME/Library/Application Support/Cloppy"
REAL_OLD_PLIST="$HOME/Library/LaunchAgents/com.lez.cloppy.plist"
REAL_OLD_CACHE="$HOME/Library/Caches/Cloppy"
REAL_OLD_AGENT_PID=$(launchctl print "gui/$(id -u)/$REAL_OLD_LABEL" 2>/dev/null \
  | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1)
REAL_AGENT_PID=$(launchctl print "gui/$(id -u)/com.lez.litdoc" 2>/dev/null \
  | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1)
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

# The live-set snapshot the I1/I3 checks replay: app folders and plists by mtime (they
# change only when an install touches them), the caches by existence (their contents churn
# as the live app runs).
real_state() {
  local p
  for p in "$REAL_OLD_APP" "$REAL_OLD_PLIST" "$REAL_APP" "$REAL_PLIST"; do
    if [[ -e $p ]]; then print -r -- "$p mtime=$(stat -f %m "$p")"; else print -r -- "$p absent"; fi
  done
  for p in "$REAL_OLD_CACHE" "$REAL_CACHE"; do
    if [[ -d $p ]]; then print -r -- "$p present"; else print -r -- "$p absent"; fi
  done
}
REAL_STATE0=$(real_state)

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)
[[ -f $REF ]] || { print "FAIL setup — reference fixture not found: $REF"; exit 1 }
OTHER=""   # a second fixture over 50 KB for the "new file after resume" part
for f in "$FIX"/Screenshot*.png(N); do
  [[ $f == $REF ]] && continue
  (( $(stat -f %z "$f") > 50000 )) && { OTHER=$f; break }
done
[[ -n $OTHER ]] || { print "FAIL setup — no second fixture over 50 KB found"; exit 1 }
check S1 1 "fixtures ready (${REF:t} + ${OTHER:t})"

# ================================================================ run 1: menu, pause, open-log, quit

start_app
if wait_started 15; then
  check S2 1 "app started with --debug-commands"
else
  check S2 0 "app did not log 'started' within 15 s"
  print "J07: $PASS passed, $FAIL failed (aborted)"; exit 1
fi
wait_for "debug commands enabled" 5
check S3 $(( $? == 0 )) "debug channel registered"

# ---------------------------------------------------------------- M1 menu dump

menu_now
wait_for "menu icon=" 5
ICON=$(menu_line 'icon=' | sed -nE 's/.*Z menu icon=([A-Za-z0-9.-]+) .*/\1/p')
M1_ICON=0; [[ -n $ICON ]] && M1_ICON=1
check M1-icon $M1_ICON "menu dump reports an icon: '$ICON'"
wait_for 'menu item 0 title="Settings…"' 5
check M1-item-settings $(( $? == 0 )) "item 0: $(menu_line 'item 0' | sed 's/^[^ ]* //')"
wait_for 'menu item 1 title="Pause automatic optimisation"' 5
check M1-item-pause $(( $? == 0 )) "item 1: $(menu_line 'item 1' | sed 's/^[^ ]* //')"
wait_for 'menu item 2 title="Open log"' 5
check M1-item-openlog $(( $? == 0 )) "item 2: $(menu_line 'item 2' | sed 's/^[^ ]* //')"
wait_for 'menu item 3 title="Quit LitDoc"' 5
check M1-item-quit $(( $? == 0 )) "item 3: $(menu_line 'item 3' | sed 's/^[^ ]* //')"
check M1-not-paused $(( $(menu_line 'icon=' | grep -c 'paused=no') == 1 )) \
  "state at start: $(menu_line 'icon=' | sed 's/^[^ ]* //')"

# ---------------------------------------------------------------- M2 pause semantics

menu pause
wait_for "Z paused" 3
check M2-paused-line $(( $? == 0 )) "log line: $(grep -F 'Z paused' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
menu_now
M2_ICON=$(menu_line 'icon=' | sed -nE 's/.*Z menu icon=([A-Za-z0-9.-]+) .*/\1/p')
M2_TITLE=$(menu_line 'item 1' | sed -nE 's/.*title="([^"]*)".*/\1/p')
M2_APP=0
[[ -n $M2_ICON && $M2_ICON != $ICON && $M2_TITLE == "Resume automatic optimisation" ]] && M2_APP=1
check M2-paused-appearance $M2_APP \
  "while paused: icon '$ICON' -> '$M2_ICON', item 1 now '$M2_TITLE'"

cp "$REF" "$WATCH/paused-a.png"; chmod u+w "$WATCH/paused-a.png"
sleep 7   # rescan every 5 s: at least one rescan must have seen (and skipped) it
M2A_OPT=$(( $(count_log "optimised $OPT/paused-a.png ") == 0 ))
M2A_TAG=0; tagged "$WATCH/paused-a.png" && M2A_TAG=1
M2A_COPY=0; [[ -e $OPT/paused-a.png ]] && M2A_COPY=1
M2A_CARDS=$(cards_now)
check M2-event-skipped $(( $(count_log "ignored $WATCH/paused-a.png: paused") >= 1 )) \
  "the arrival event was gated: $(grep -F "ignored $WATCH/paused-a.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
check M2-while-paused $(( M2A_OPT && ! M2A_TAG && ! M2A_COPY && M2A_CARDS == 0 )) \
  "after 7 s paused: optimised lines=$(count_log "optimised $OPT/paused-a.png ") marker=$M2A_TAG copy=$M2A_COPY cards=$M2A_CARDS"

menu resume
wait_for "Z resumed" 3
check M2-resumed-line $(( $? == 0 )) "log line: $(grep -F 'Z resumed' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
sleep 7   # 1-2 rescans after the resume: the file arrived inside the pause window
M2B_OPT=$(( $(count_log "optimised $OPT/paused-a.png ") == 0 ))
M2B_TAG=0; tagged "$WATCH/paused-a.png" && M2B_TAG=1
M2B_COPY=0; [[ -e $OPT/paused-a.png ]] && M2B_COPY=1
M2B_CARDS=$(cards_now)
check M2-after-resume $(( M2B_OPT && ! M2B_TAG && ! M2B_COPY && M2B_CARDS == 0 )) \
  "7 s after resume: paused-a.png still untouched (optimised=$(count_log "optimised $OPT/paused-a.png ") marker=$M2B_TAG copy=$M2B_COPY cards=$M2B_CARDS)"
menu_now
check M2-resumed-appearance $(( $(menu_line 'icon=' | grep -cE "icon=$ICON paused=no") == 1 )) \
  "after resume the icon is back: $(menu_line 'icon=' | sed 's/^[^ ]* //')"

cp "$OTHER" "$WATCH/fresh-b.png"; chmod u+w "$WATCH/fresh-b.png"
if wait_for "optimised $OPT/fresh-b.png " 15; then
  check M2-new-file 1 "file after the resume IS processed: $(grep -F "optimised $OPT/fresh-b.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check M2-new-file 0 "fresh-b.png not optimised within 15 s of the resume"
fi
sleep 0.6
M2C_CARDS=$(cards_now)
check M2-new-file-card $(( M2C_CARDS == 1 )) "dump shows $M2C_CARDS card(s) for fresh-b.png (need 1)"
check M2-old-still-untouched $(( $(count_log "optimised $OPT/paused-a.png ") == 0 )) \
  "paused-a.png optimised lines still 0 while fresh-b.png went through"

# ---------------------------------------------------------------- M4 open log (dry)

menu open-log
wait_for "open $LOG" 5
check M4-dry-open $(( $? == 0 )) "menu open-log logs: $(grep -F "open $LOG" "$LOG" | tail -1 | sed 's/^[^ ]* //')"

# ---------------------------------------------------------------- M3 quit via the menu

menu quit
M3_RC=0
wait $APP_PID 2>/dev/null
M3_RC=$?
APP_PIDS[-1]=()   # it is gone by its own hand; nothing left to SIGTERM
wait_for "Z stopped (quit)" 5
M3_LOGGED=$?
check M3-exit0 $(( M3_RC == 0 && M3_LOGGED == 0 )) \
  "menu quit: exit $M3_RC, log: $(grep -F 'Z stopped (quit)' "$LOG" | tail -1 | sed 's/^[^ ]* //')"

# ================================================================ run 2: in-flight file finishes (M2b)

rm -f "$WATCH"/paused-a.png "$WATCH"/inflight.png   # fresh-b stays (tagged, ignored)
start_app --debug-slow-tools 4
wait_started 15 || { check M2b-start 0 "app did not start"; print "J07: $PASS passed, $FAIL failed (aborted)"; exit 1; }
cp "$REF" "$WATCH/inflight.png"; chmod u+w "$WATCH/inflight.png"
RUN_SEEN=0
for i in {1..20}; do
  "$S/postdebug" dump >/dev/null 2>&1
  sleep 0.25
  grep -qE "Z card [0-9]+ kind=folder file=inflight.png .*state=running" "$LOG" && { RUN_SEEN=1; break }
done
menu pause   # the file is INSIDE the pipeline now (4 s of sleep before each tool)
wait_new_re 'Z paused' 3
PAUSE_LINE=$(grep -n 'Z paused' "$LOG" | tail -1 | cut -d: -f1)
if wait_for "optimised $OPT/inflight.png " 40; then
  OPT_LINE=$(grep -n "Z optimised $OPT/inflight.png " "$LOG" | tail -1 | cut -d: -f1)
  check M2b-inflight-finishes $RUN_SEEN \
    "in-flight file finished while paused (running card seen): $(grep -F "optimised $OPT/inflight.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
  check M2b-pause-before-finish $(( PAUSE_LINE > 0 && OPT_LINE > PAUSE_LINE )) \
    "'paused' is log line $PAUSE_LINE, 'optimised' line $OPT_LINE (pause first, the running file finished after it)"
else
  check M2b-inflight-finishes 0 "in-flight file never finished after pause (running seen=$RUN_SEEN)"
  check M2b-pause-before-finish 0 "no optimised line for inflight.png within 40 s"
fi
# J12 (A07): the pause now survives a restart via <cache>/pause.json, and the I2 launchd
# agent below shares this cache dir — resume before stopping, so it starts RUNNING. The
# before-count is taken BEFORE the post (a warm app can log faster than a count taken
# after it, like wait_started).
RESUMED_BEFORE=$(grep -c 'Z resumed' "$LOG")
menu resume
for i in {1..12}; do
  (( $(grep -c 'Z resumed' "$LOG") > RESUMED_BEFORE )) && break
  sleep 0.25
done
check M2b-resumed $(( $(grep -c 'Z resumed' "$LOG") > RESUMED_BEFORE )) \
  "resumed again before the stop: $(grep -F 'Z resumed' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
stop_app_checked M2b-stop

# ================================================================ L1 single instance

start_app
wait_started 15 || { check L1-start 0 "first instance did not start"; print "J07: $PASS passed, $FAIL failed (aborted)"; exit 1; }
STARTED_BEFORE=$(grep -c 'started LitDoc' "$LOG")
"$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache" --log "$LOG" \
  --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 \
  --debug-no-drag-monitor > "$S/second-stdout.log" 2> "$S/second-stderr.log" &
SECOND_PID=$!
APP_PIDS+=($SECOND_PID)
wait $SECOND_PID 2>/dev/null
SECOND_RC=$?
SECOND_MSG=0; grep -q "another LitDoc is running on $S/cache" "$S/second-stderr.log" && SECOND_MSG=1
check L1-second-exits75 $(( SECOND_RC == 75 && SECOND_MSG )) \
  "second instance on the same cache: exit $SECOND_RC, stderr: $(head -1 "$S/second-stderr.log")"
check L1-second-log-line $(( $(count_log "another LitDoc is running on $S/cache; exiting") == 1 )) \
  "log line: $(grep -F 'another LitDoc is running' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
check L1-second-never-started $(( $(grep -c 'started LitDoc' "$LOG") == STARTED_BEFORE )) \
  "second instance logged no 'started' line (still $STARTED_BEFORE)"

"$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache2" --log "$LOG" \
  --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 \
  --debug-commands --debug-no-drag-monitor >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
THIRD_PID=$!
APP_PIDS+=($THIRD_PID)
if wait_started 15; then
  check L1-other-cache-starts 1 "third instance on cache2 started (pid $THIRD_PID)"
else
  check L1-other-cache-starts 0 "third instance on cache2 did not start"
fi
kill -TERM $THIRD_PID 2>/dev/null; wait $THIRD_PID 2>/dev/null
stop_app_checked L1-stop   # the first instance

# ================================================================ I1 --print installs nothing

I1_OUT=$(cd "$ROOT" && ./install.sh --print 2>&1)
I1_A=0; grep -qF "$REAL_APP" <<< "$I1_OUT" && I1_A=1
check I1-app-path $I1_A "--print shows the real app path ($REAL_APP)"
I1_B=0; grep -qF "$REAL_PLIST" <<< "$I1_OUT" && I1_B=1
check I1-plist-path $I1_B "--print shows the real plist path ($REAL_PLIST)"
# J11: the real layout passes no --watch — the app reads its folders from settings.json
I1_C=0; grep -qF "$HOME/Library/Application Support/LitDoc/settings.json" <<< "$I1_OUT" && I1_C=1
check I1-settings-path $I1_C "--print shows the settings file path (no --watch any more)"
I1_E=1; grep -qF -- "--watch" <<< "$I1_OUT" && I1_E=0
check I1-no-watch-arg $I1_E "--print shows NO --watch (folders are set in the Settings window)"
I1_D=0; grep -qF "$HOME/Library/Logs/litdoc.log" <<< "$I1_OUT" && I1_D=1
check I1-log-path $I1_D "--print shows the real log path (litdoc.log)"
# --print installed nothing: whichever LIVE paths exist are byte-for-byte where they were
I1_REAL=0; [[ $(real_state) == "$REAL_STATE0" ]] && I1_REAL=1
check I1-real-install-untouched $I1_REAL \
  "after --print: every live path unchanged (old and new sets alike)"

# ================================================================ I2 test install under launchd

rm -f "$WATCH"/fresh-b.png "$WATCH"/i2-shot.png   # a clean watch folder for the launchd runs
I2_INSTALL=$(cd "$ROOT" && ./install.sh --label "$LABEL" --prefix "$PREFIX_DIR" --watch "$WATCH" -- \
  --optimized-dir "$S/opt" --cache-dir "$S/cache" --log "$LOG" --pasteboard "$PBNAME" \
  --debug-commands --debug-dry-open --debug-no-drag-monitor --rescan-interval 5 2>&1)
I2_RC=$?
check I2-installed $(( I2_RC == 0 && $(grep -c 'Installed and started' <<< "$I2_INSTALL") == 1 )) \
  "install.sh (rc=$I2_RC): $(grep -E '^(  label|  app|  plist|  watch)' <<< "$I2_INSTALL" | tr '\n' ' ')"
I2_PLIST_TXT=$(plutil -p "$PREFIX_DIR/$LABEL.plist" 2>/dev/null)
I2_PLIST_OK=0
if [[ -n $I2_PLIST_TXT ]] && grep -qF "$PREFIX_DIR/LitDoc.app/Contents/MacOS/LitDoc" <<< "$I2_PLIST_TXT" \
   && grep -qF -- "--watch" <<< "$I2_PLIST_TXT" && grep -qF "$WATCH" <<< "$I2_PLIST_TXT" \
   && grep -q 'SuccessfulExit" => false' <<< "$I2_PLIST_TXT"; then I2_PLIST_OK=1; fi
check I2-plist $I2_PLIST_OK "plist: ProgramArguments + KeepAlive SuccessfulExit=false ($(print -r -- "$I2_PLIST_TXT" | grep -o 'SuccessfulExit.*' | head -1))"
I2_STATE=$(agent_state)
I2_PID=$(agent_pid)
I2_RUN=0; [[ $I2_STATE == running && -n $I2_PID ]] && I2_RUN=1
check I2-running $I2_RUN "launchctl print: state='$I2_STATE' pid=$I2_PID"

cp "$REF" "$WATCH/i2-shot.png"; chmod u+w "$WATCH/i2-shot.png"
if wait_for "optimised $OPT/i2-shot.png " 30; then
  I2_COPY=0; [[ -f $OPT/i2-shot.png ]] && I2_COPY=1
  check I2-fixture-optimised $I2_COPY "fixture arriving in watch/ got its copy in opt/ ($(stat -f %z "$OPT/i2-shot.png" 2>/dev/null) bytes)"
else
  check I2-fixture-optimised 0 "no optimised copy of i2-shot.png within 30 s"
fi

kill -9 $I2_PID   # the test label's own pid — a crash must be restarted by KeepAlive
I2_NEWPID=
for i in {1..30}; do
  sleep 0.5
  I2_NEWPID=$(agent_pid)
  [[ -n $I2_NEWPID && $I2_NEWPID != $I2_PID ]] && break
done
I2_RESTART=0; [[ -n $I2_NEWPID && $I2_NEWPID != $I2_PID ]] && I2_RESTART=1
check I2-restart-after-kill $I2_RESTART \
  "kill -9 $I2_PID -> launchd restarted it (new pid ${I2_NEWPID:-none} within 15 s)"

# The RESTARTED instance must register its debug observer before `menu quit` is posted —
# a pid exists long before the observer, and a command posted in between is silently lost
# (the I2-quit-stays-quit flake, J11 round 2 / AGENTS.md lesson). The wait is anchored to
# the restarted instance's OWN "started LitDoc" line (a count would race: the observer
# line can land before the new pid is even observed).
I2_START_LINE=$(grep -n 'Z started LitDoc' "$LOG" | tail -1 | cut -d: -f1)
I2_OBS=0
I2_DEBUG_WAITED=0
while (( I2_DEBUG_WAITED < 20 )); do
  if sed -n "$(( I2_START_LINE + 1 )),\$p" "$LOG" | grep -q 'Z debug commands enabled'; then
    I2_OBS=1
    break
  fi
  sleep 0.5
  I2_DEBUG_WAITED=$(( I2_DEBUG_WAITED + 0.5 ))
done
check I2-restart-observer $I2_OBS \
  "the restarted instance registered its debug observer (${I2_DEBUG_WAITED}s after its started line)"

menu quit   # exit 0 — Quit stays quit (KeepAlive SuccessfulExit=false)
wait_new_re 'Z stopped \(quit\)' 10
sleep 15
I2_QUIT_PID=$(agent_pid)
I2_QUIT_PROC=$(pgrep -f "$PREFIX_DIR/LitDoc.app/Contents/MacOS/LitDoc" | head -1)
check I2-quit-stays-quit $(( ${#I2_QUIT_PID} == 0 && ${#I2_QUIT_PROC} == 0 )) \
  "menu quit -> exit 0, NOT restarted (agent pid='${I2_QUIT_PID:-none}', process '${I2_QUIT_PROC:-none}' 15 s later)"

I2_UNINSTALL=$(cd "$ROOT" && ./install.sh --uninstall --label "$LABEL" --prefix "$PREFIX_DIR" 2>&1)
check I2-uninstalled $(( $? == 0 )) "uninstall: $(grep -E '^(  )' <<< "$I2_UNINSTALL" | tr '\n' ' ')"
I2_GONE=0; launchctl list 2>/dev/null | grep -q "$LABEL" || I2_GONE=1
I2_PREFIX_GONE=0; [[ ! -e $PREFIX_DIR ]] && I2_PREFIX_GONE=1
check I2-label-gone $I2_GONE "label $LABEL gone from launchctl list"
check I2-prefix-removed $I2_PREFIX_GONE "prefix $PREFIX_DIR removed"
I2_AFTER=$(agent_state)
check I2-agent-unloaded $(( ${#I2_AFTER} == 0 )) "launchctl print knows the label no more (state='$I2_AFTER')"

# ================================================================ I4 uninstall safety (fake HOME)
# install.sh must refuse dangerous targets (a typo in --prefix must never cost the home
# directory) and remove ONLY what it created. Everything runs with HOME=$S/fakehome, so
# even a broken guard could only damage the fake home, never the real one.

FAKEHOME=$S/fakehome
rm -rf "$FAKEHOME"
mkdir -p "$FAKEHOME/Library/LaunchAgents" "$FAKEHOME/Library/Application Support" "$FAKEHOME/Documents"
: > "$FAKEHOME/marker.txt"

# (a) --prefix == the (fake) HOME -> refused, home intact (J10: --label and --prefix go
# together now, so the dangerous-target checks are reached with BOTH flags given)
I4A_OUT=$(cd "$ROOT" && HOME="$FAKEHOME" ./install.sh --uninstall --label com.lez.litdoc.t \
          --prefix "$FAKEHOME" 2>&1)
I4A_RC=$?
I4A_INTACT=0
[[ -f $FAKEHOME/marker.txt && -d $FAKEHOME/Library && -d $FAKEHOME/Documents ]] && I4A_INTACT=1
check I4a-refuses-home $(( I4A_RC == 64 && I4A_INTACT )) \
  "--prefix \$HOME -> exit $I4A_RC, fake home intact ($(head -1 <<< "$I4A_OUT"))"

# (a2) --prefix / -> refused
I4A2_OUT=$(cd "$ROOT" && HOME="$FAKEHOME" ./install.sh --uninstall --label com.lez.litdoc.t \
          --prefix / 2>&1)
I4A2_RC=$?
check I4a2-refuses-root $(( I4A2_RC == 64 )) "--prefix / -> exit $I4A2_RC ($(head -1 <<< "$I4A2_OUT"))"

# (c) a foreign label -> refused
I4C_OUT=$(cd "$ROOT" && HOME="$FAKEHOME" ./install.sh --uninstall --label org.other --prefix "$S/inst2" 2>&1)
I4C_RC=$?
check I4c-refuses-foreign-label $(( I4C_RC == 64 )) "--label org.other -> exit $I4C_RC ($(head -1 <<< "$I4C_OUT"))"

# (b) a test install PLUS an unrelated file: uninstall removes only LitDoc's own bits
I4B_INSTALL=$(cd "$ROOT" && HOME="$FAKEHOME" ./install.sh --label "$LABEL" --prefix "$S/inst2" --watch "$WATCH" -- \
  --optimized-dir "$S/opt" --cache-dir "$S/cache" --log "$LOG" --pasteboard "$PBNAME" \
  --debug-no-drag-monitor --rescan-interval 5 2>&1)
I4B_INSTOK=$(( $? == 0 && $(grep -c 'Installed and started' <<< "$I4B_INSTALL") == 1 ))
check I4b-installed $I4B_INSTOK "test install into inst2 under the fake HOME"
: > "$S/inst2/keep.txt"   # the unrelated file that must survive the uninstall
I4B_OUT=$(cd "$ROOT" && HOME="$FAKEHOME" ./install.sh --uninstall --label "$LABEL" --prefix "$S/inst2" 2>&1)
I4B_RC=$?
I4B_APP=0; [[ ! -e $S/inst2/LitDoc.app ]] && I4B_APP=1
I4B_PLIST=0; [[ ! -e $S/inst2/$LABEL.plist ]] && I4B_PLIST=1
I4B_LO=0; [[ ! -e $S/inst2/launchd.out ]] && I4B_LO=1
I4B_KEPT=0; [[ -f $S/inst2/keep.txt && -d $S/inst2 ]] && I4B_KEPT=1
I4B_LABEL=0; launchctl list 2>/dev/null | grep -q "$LABEL" || I4B_LABEL=1
check I4b-removes-only-cloppy $(( I4B_RC == 0 && I4B_APP && I4B_PLIST && I4B_LO )) \
  "uninstall: rc=$I4B_RC, LitDoc.app/plist/launchd.out removed"
check I4b-keeps-unrelated $I4B_KEPT "keep.txt and inst2/ still there (now holds: $(ls -A "$S/inst2" | tr '\n' ' '))"
check I4b-label-booted-out $I4B_LABEL "label gone from launchctl list"

# ================================================================ regressions (their own scratch + cache dirs)

print ""
print "info: running tests/J02.sh …"
J02OUT=$(cd "$ROOT" && zsh tests/J02.sh 2>&1)
J02_RC=$?
J02_SUMMARY=$(print -r -- "$J02OUT" | grep -E '^J02: [0-9]+ passed' | tail -1)
if (( J02_RC == 0 )); then
  check R-j02 1 "tests/J02.sh: $J02_SUMMARY"
else
  check R-j02 0 "tests/J02.sh: $J02_SUMMARY"
  print -r -- "$J02OUT" | grep '^FAIL'
fi

print ""
print "info: running tests/J03.sh (includes its own J02 regression) …"
J03OUT=$(cd "$ROOT" && zsh tests/J03.sh 2>&1)
J03_RC=$?
J03_SUMMARY=$(print -r -- "$J03OUT" | grep -E '^J03: [0-9]+ passed' | tail -1)
if (( J03_RC == 0 )); then
  check R-j03 1 "tests/J03.sh: $J03_SUMMARY"
else
  check R-j03 0 "tests/J03.sh: $J03_SUMMARY"
  print -r -- "$J03OUT" | grep '^FAIL'
fi

# ================================================================ I3 + hygiene

# No TEST label may survive this suite — under the NEW prefix (com.lez.litdoc.<x>) or the
# old one (com.lez.cloppy.<x>) — and the live set (both shapes) must be exactly as it was.
I3_A=$(launchctl list 2>/dev/null | awk '$3 ~ /^com\.lez\.litdoc\./ && $3 != "com.lez.litdoc"')
I3_A2=$(launchctl list 2>/dev/null | awk '$3 ~ /^com\.lez\.cloppy\./ && $3 != "com.lez.cloppy"')
check I3-no-test-labels $(( ${#I3_A} == 0 && ${#I3_A2} == 0 )) \
  "launchctl list: no test labels left (litdoc: '${I3_A:-none}', old cloppy: '${I3_A2:-none}')"
I3_B=$(ls "$HOME/Library/LaunchAgents" 2>/dev/null | grep -E '^com\.lez\.(litdoc|cloppy)\.' \
         | grep -v '^com\.lez\.cloppy\.plist$' | grep -v '^com\.lez\.litdoc\.plist$')
check I3-no-test-plists $(( ${#I3_B} == 0 )) \
  "~/Library/LaunchAgents: no test plists left (the two live ones excepted; others: '${I3_B:-none}')"
I3_C=0; [[ $(real_state) == "$REAL_STATE0" ]] && I3_C=1
check I3-live-install-untouched $I3_C \
  "the live set (old Cloppy + new LitDoc: app folders, plists, caches) is untouched"
I3_OLD_AFTER=$(launchctl print "gui/$(id -u)/$REAL_OLD_LABEL" 2>/dev/null \
  | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1)
I3_NEW_AFTER=$(launchctl print "gui/$(id -u)/com.lez.litdoc" 2>/dev/null \
  | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1)
I3_AGENTS_OK=0
[[ $I3_OLD_AFTER == "$REAL_OLD_AGENT_PID" && $I3_NEW_AFTER == "$REAL_AGENT_PID" ]] && I3_AGENTS_OK=1
check I3-live-agents-same-state $I3_AGENTS_OK \
  "the live agents keep their state (old: ${REAL_OLD_AGENT_PID:-quit} -> ${I3_OLD_AFTER:-quit}, new: ${REAL_AGENT_PID:-quit} -> ${I3_NEW_AFTER:-quit})"

LEFT=0; LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    LEFT=$(( LEFT + 1 ))
    LEFT_DETAIL="$LEFT_DETAIL $pid"
  fi
done
check I3-nothing-running $(( LEFT == 0 )) "every instance this test started has exited (still running:${LEFT_DETAIL:- none})"
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
# sandbox_extension_*: the sandboxed test parent's exec bookkeeping, not LitDoc's output
# (see J02's T12; the J16 build symlink trips issue_file_to_process too).
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check I3-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "manual instances wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr (should be none)"
check I3-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") real drag-monitor line(s) — every instance (incl. the I2 agent) runs --debug-no-drag-monitor"

# ---------------------------------------------------------------- summary

print ""
print "J07: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
