#!/bin/zsh
# J16 — reach LitDoc without its menu-bar icon (PLAN.md §5.6 "Reaching LitDoc without the
# menu-bar icon" + §4 Single-instance row, DECISIONS #30; brief
# ~/Customization/cloppy-qc/briefs/J16.md; user 2026-10-17: "Yes, add both"). Scratch
# folder /tmp/cloppy-J16 only; the named pasteboard com.lez.litdoc.test-J16 keeps
# everything off the real clipboard. Every instance runs in COMMAND-LINE mode
# (--watch/--optimized-dir — which proves the new Pause switch works there too) with its
# own scratch cache/log, --debug-no-drag-monitor and --debug-no-activate (a window may
# open at any moment here). The REAL LitDoc (LaunchAgent com.lez.litdoc since the
# 2026-10-19 install) stays untouched: its state (running with the same pid, or quit by
# the user) must be exactly the same at the end, and the retired com.lez.cloppy agent
# must stay unloaded; its settings.json sha is recorded and verified at the end. No test
# ever opens an app through LaunchServices (that could reach the user's copy); the reopen
# path is driven by the `reopen` debug command instead. Tests stop only the instances they
# started. Checks:
#   R1 (b) a "by-hand" second launch: --debug-as-user-launch makes an argument-carrying
#       test instance behave exactly like a hand-started second copy for the
#       single-instance check → exit 75 AND the running instance opens its Settings
#       window (log "settings opened (second launch)", dump window=1, front app unchanged)
#   R2 a normal test launch (arguments, no flag) → exit 75 and NOTHING opens (no log
#       line, window stays 0)
#   R3 the same by-hand launch with XPC_SERVICE_NAME set (launchd) → exit 75, nothing
#       opens — a KeepAlive restart loop can never pop windows up
#   R4 (a) the reopen handler: the `reopen` debug command calls
#       applicationShouldHandleReopen exactly as AppKit would → the window opens ("settings
#       opened (reopen)"), the front app is unchanged (--debug-no-activate)
#   R5 the Settings window's Pause switch: `settings pause on` (the switch's exact code
#       path) → dump paused=1, menu icon=pause.circle paused=yes, pause.json paused; a PNG
#       arriving while paused stays untouched, also after `menu resume` (dump paused=0,
#       the toggle shows off); a PNG arriving after the resume IS optimised
#   S   snapshots of the Settings window with the Pause switch on and off (snap/) — the
#       two must differ (the switch renders differently)
#   B   build.sh writes build.noindex/LitDoc.app; build is a symlink resolving to it (so
#       every existing build/LitDoc.app path keeps working); the binary runs; mdfind
#       lists no build copy under the worktree (Spotlight ignores *.noindex)
# + hygiene: the real agent unchanged (running with the same pid, or still quit), the old
#   agent still unloaded, the real settings.json sha unchanged,
#   every started instance stopped, no real drag-monitor line, scratch caches only, log
#   format, fixtures unchanged.
# Re-runnable: wipes the scratch folder at the start.

set -u

ROOT=${0:A:h:h}   # …/tests/J16.sh → repository root (build.sh, Sources/, install.sh, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"   # via the build symlink (B checks it)
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J16
PBNAME=com.lez.litdoc.test-J16
LOG=$S/litdoc.log
SNAP=$S/snap
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded
REAL_SETTINGS="$HOME/Library/Application Support/LitDoc/settings.json"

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

count_log() { grep -cF -- "$1" "$LOG" }   # 0 when absent (grep prints 0, exit 1 — fine)

sha() { shasum -a 256 -- "$1" 2>/dev/null | awk '{print $1}' }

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

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

pause_json_field() {  # pause_json_field <file> <expr over d> — with d = the decoded JSON
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$1" "$2"
}

tagged() { [[ $(xattr -p com.lez.litdoc.optimised "$1" 2>/dev/null) == true ]] }

# Any exit path stops every instance THIS test started (an orphan would keep answering the
# same debug channel after the script is gone).
cleanup_instances() {
  local pid
  for pid in ${APP_PIDS:-}; do kill -TERM $pid 2>/dev/null; done
  for pid in ${APP_PIDS:-}; do wait $pid 2>/dev/null; done
}
trap cleanup_instances EXIT

STARTED_AT_COUNT=0
start_app() {  # start_app [extra args…] — command-line mode, every path under $S
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  "$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache" --log "$LOG" \
    --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 \
    --debug-commands --debug-dry-open --debug-no-drag-monitor --debug-no-activate "$@" \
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

wait_started() {  # the NEXT "started LitDoc" line AND its debug observer (AGENTS lesson:
  # a pid exists before the observer is registered; a command posted in between is lost)
  local before=$STARTED_AT_COUNT after
  local timeout=${1:-15}
  local waited=0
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

menu_now() { "$S/postdebug" "menu" >/dev/null 2>&1; sleep 0.6 }
menu_line() { grep -E "Z menu $1" "$LOG" | tail -1 }   # newest "menu …" line

settings_cmd() { "$S/postdebug" "settings $*" >/dev/null 2>&1 }

# The newest "settings mode=…" line, timestamp off.
settings_dump() {
  local before after waited=0
  before=$(grep -c 'Z settings mode=' "$LOG")
  settings_cmd dump
  while (( waited < 5 )); do
    after=$(grep -c 'Z settings mode=' "$LOG")
    (( after > before )) && break
    sleep 0.1
    waited=$(( waited + 0.1 ))
  done
  grep 'Z settings mode=' "$LOG" | tail -1 | sed 's/^[^ ]* //'
}

settings_field() { print -r -- "$1" | sed -nE "s/.* $2=([^ ]*).*/\\1/p" }

front_bundle() {  # the front app's bundle id ("" when lsappinfo has nothing to say)
  local front
  front=$(lsappinfo front 2>/dev/null)
  [[ -n $front ]] && lsappinfo info -only bundleid "$front" 2>/dev/null \
    | sed -n 's/^ *bundleID="\([^"]*\)"/\1/p' | head -1
}

typeset -a SECOND_ENV   # extra environment for the next second_launch (R3's launchd look)
second_launch() {  # second_launch <id> [extra app args…] — starts a second instance on the
  # SAME scratch cache, waits for it, prints "rc <n>". Extra env (R3) goes in SECOND_ENV:
  # `env` sets it in the app's environment directly — a shell-level XPC_SERVICE_NAME=…
  # prefix gets the substitution subshell SIGTRAPped by the system (a fake service name in
  # an already-running shell's fork), so the prefix form is unusable here.
  local logfile=$1; shift
  env "${SECOND_ENV[@]}" "$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache" --log "$LOG" \
    --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 \
    --debug-no-drag-monitor "$@" > "$S/$logfile-stdout.log" 2> "$S/$logfile-stderr.log" &
  local pid=$!
  wait $pid 2>/dev/null
  local rc=$?
  # it is gone by its own hand (exit 75) or still idling on a broken check — make sure
  if kill -0 $pid 2>/dev/null; then
    kill -TERM $pid 2>/dev/null
    wait $pid 2>/dev/null
  fi
  echo "rc $rc"
}

# ---------------------------------------------------------------- setup

# The REAL agent is LitDoc (com.lez.litdoc) since the 2026-10-19 install; the OLD Cloppy
# label is retired and must stay unloaded. Record both read-only (whether the live agent
# runs or the user quit it — either state is fine, only a CHANGE fails); the last section
# proves neither changed and this suite never touched the settings stores.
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
# Both stores stay guarded — the LitDoc one is the live file; the old Cloppy one is
# retired (absent since the 2026-10-19 migration) and must not reappear.
REAL_OLD_SETTINGS="$HOME/Library/Application Support/Cloppy/settings.json"
REAL_SETTINGS_SHA0=none
[[ -f $REAL_SETTINGS ]] && REAL_SETTINGS_SHA0=$(sha "$REAL_SETTINGS")
REAL_OLD_SETTINGS_SHA0=none
[[ -f $REAL_OLD_SETTINGS ]] && REAL_OLD_SETTINGS_SHA0=$(sha "$REAL_OLD_SETTINGS")

# A previous run aborted mid-flight can leave an instance answering the same debug channel
# with the same scratch paths; its unique --pasteboard name identifies it. Stop it.
STRAGGLERS=$(pgrep -f 'pasteboard com\.lez\.litdoc\.test-J16' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover J16 instance(s) from an earlier run: ${(f)STRAGGLERS}"
  for pid in ${(f)STRAGGLERS}; do kill -TERM $pid 2>/dev/null; done
  sleep 1
fi

rm -rf "$S"
mkdir -p "$S/watch" "$S/cache" "$S/opt" "$S/snap"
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
if ! swiftc -O -swift-version 5 -o "$S/pbdump" "$ROOT/tests/pbdump.swift" 2> "$S/pbdump-build.err"; then
  print "FAIL setup — pbdump build failed"; cat "$S/pbdump-build.err"; exit 1
fi
GENERAL0=$($S/pbdump --general-changecount)

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)   # narrow-space names: glob
OTHER=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 9.49.39*PM.png)
[[ -f $REF && $(stat -f %z "$REF") -gt 50000 ]] || { print "FAIL setup — reference fixture missing: $REF"; exit 1 }
[[ -f $OTHER && $(stat -f %z "$OTHER") -gt 50000 ]] || { print "FAIL setup — second fixture missing: $OTHER"; exit 1 }
check S1 1 "fixtures ready (${REF:t} + ${OTHER:t})"

# ================================================================ R1 a "by hand" second launch opens Settings

start_app
if wait_started 15; then
  check R1-first-started 1 "first instance started with --debug-commands --debug-no-activate"
else
  check R1-first-started 0 "first instance did not log 'started' within 15 s"
  print "J16: $PASS passed, $FAIL failed (aborted)"; exit 1
fi

SECOND_LINES0=$(count_log "settings opened (second launch)")
FRONT1=$(lsappinfo front 2>/dev/null)   # sampled BEFORE the second launch: the open must
                                         # not change the front app (--debug-no-activate)
R1_OUT=$(second_launch r1-second --debug-as-user-launch)
R1_RC=${R1_OUT##*rc }
R1_MSG=0; grep -q "another LitDoc is running on $S/cache" "$S/r1-second-stderr.log" && R1_MSG=1
check R1-second-exits75 $(( R1_RC == 75 && R1_MSG )) \
  "by-hand second instance on the same cache: exit $R1_RC, stderr: $(head -1 "$S/r1-second-stderr.log")"
if wait_for "settings opened (second launch)" 10; then
  check R1-first-opens-settings 1 \
    "the running instance logged: $(grep -F 'Z settings opened (second launch)' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check R1-first-opens-settings 0 "no 'settings opened (second launch)' line within 10 s"
fi
DUMP=$(settings_dump)
check R1-window-visible $(( $(settings_field "$DUMP" window) == 1 )) \
  "the running instance's Settings window is up (dump window=$(settings_field "$DUMP" window), need 1)"
# The front app must be untouched by the open (--debug-no-activate). Two views of it: the
# front app's bundle is NOT LitDoc (race-free — this is what activation would change) and
# it is the same app as before the launch (one retry: the user may switch apps on this Mac
# at any moment; a retry pair that is stable and still not LitDoc was their switch, not ours).
sleep 1.2
FRONT1B=$(lsappinfo front 2>/dev/null)
R1_SAME=0; [[ -n $FRONT1 && $FRONT1 == $FRONT1B ]] && R1_SAME=1
if (( ! R1_SAME )); then
  FRONT1C=$(lsappinfo front 2>/dev/null)
  sleep 1.2
  FRONT1D=$(lsappinfo front 2>/dev/null)
  [[ -n $FRONT1C && $FRONT1C == $FRONT1D ]] && R1_SAME=1
fi
R1_BUNDLE=$(front_bundle)
R1_NOTCLOPPY=0; [[ -n $R1_BUNDLE && $R1_BUNDLE != *com.lez.cloppy* && $R1_BUNDLE != *com.lez.litdoc* ]] && R1_NOTCLOPPY=1
check R1-front-not-cloppy $R1_NOTCLOPPY \
  "the front app after the open is not LitDoc: ${R1_BUNDLE:-none} (--debug-no-activate never activates LitDoc; old and new ids alike)"
check R1-front-unchanged $R1_SAME \
  "front app stable across the second launch and the window opening (${FRONT1:-none} -> ${FRONT1B:-none})"

# ================================================================ R2 a normal test launch opens nothing

settings_cmd close
sleep 0.8
DUMP=$(settings_dump)
check R2-window-closed $(( $(settings_field "$DUMP" window) == 0 )) \
  "window closed before R2 (dump window=$(settings_field "$DUMP" window))"
SECOND_LINES1=$(count_log "settings opened (second launch)")
R2_OUT=$(second_launch r2-second)   # normal test arguments, no flag
R2_RC=${R2_OUT##*rc }
check R2-second-exits75 $(( R2_RC == 75 )) \
  "normal test launch on the same cache: exit $R2_RC (as before, J07 L1)"
sleep 1   # a lost notification cannot arrive after this — but give the daemon a moment
DUMP=$(settings_dump)
check R2-no-window $(( $(settings_field "$DUMP" window) == 0 \
                    && $(count_log "settings opened (second launch)") == SECOND_LINES1 )) \
  "nothing opened: window=$(settings_field "$DUMP" window), 'second launch' lines still $(count_log 'settings opened (second launch)')"

# ================================================================ R3 launchd (XPC_SERVICE_NAME) opens nothing

SECOND_LINES2=$(count_log "settings opened (second launch)")
SECOND_ENV=(XPC_SERVICE_NAME=com.lez.litdoc.test-J16)   # look exactly like a launchd child
R3_OUT=$(second_launch r3-second --debug-as-user-launch)
SECOND_ENV=( )
R3_RC=${R3_OUT##*rc }
check R3-second-exits75 $(( R3_RC == 75 )) \
  "by-hand flag under XPC_SERVICE_NAME: exit $R3_RC (the lock check is unchanged)"
sleep 1
DUMP=$(settings_dump)
check R3-no-window $(( $(settings_field "$DUMP" window) == 0 \
                    && $(count_log "settings opened (second launch)") == SECOND_LINES2 )) \
  "launchd-looking launch opened nothing: window=$(settings_field "$DUMP" window), 'second launch' lines still $(count_log 'settings opened (second launch)') — a KeepAlive restart loop can never pop windows"

# ================================================================ R4 the reopen handler

settings_cmd close
sleep 0.8
FRONT4=$(lsappinfo front 2>/dev/null)
"$S/postdebug" reopen >/dev/null 2>&1
if wait_for "settings opened (reopen)" 10; then
  check R4-reopen-line 1 \
    "reopen logged: $(grep -F 'Z settings opened (reopen)' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check R4-reopen-line 0 "no 'settings opened (reopen)' line within 10 s"
fi
DUMP=$(settings_dump)
check R4-window-visible $(( $(settings_field "$DUMP" window) == 1 )) \
  "reopen opened the Settings window (dump window=$(settings_field "$DUMP" window), need 1)"
sleep 1.2
FRONT4B=$(lsappinfo front 2>/dev/null)
R4_SAME=0; [[ -n $FRONT4 && $FRONT4 == $FRONT4B ]] && R4_SAME=1
if (( ! R4_SAME )); then   # one retry — the user's own switching, not our open (see R1)
  FRONT4C=$(lsappinfo front 2>/dev/null)
  sleep 1.2
  FRONT4D=$(lsappinfo front 2>/dev/null)
  [[ -n $FRONT4C && $FRONT4C == $FRONT4D ]] && R4_SAME=1
fi
R4_BUNDLE=$(front_bundle)
R4_NOTCLOPPY=0; [[ -n $R4_BUNDLE && $R4_BUNDLE != *com.lez.cloppy* && $R4_BUNDLE != *com.lez.litdoc* ]] && R4_NOTCLOPPY=1
check R4-front-not-cloppy $R4_NOTCLOPPY \
  "the front app after reopen is not LitDoc: ${R4_BUNDLE:-none} (old and new ids alike)"
check R4-front-unchanged $R4_SAME \
  "front app stable across the reopen (${FRONT4:-none} -> ${FRONT4B:-none})"
settings_cmd close
sleep 0.8

# ================================================================ R5 the Pause switch in the Settings window

settings_cmd pause on
if wait_for "Z paused" 5; then
  check R5-paused-line 1 "pause engaged via the switch's path: $(grep -F 'Z paused' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check R5-paused-line 0 "no 'paused' line from 'settings pause on'"
fi
DUMP=$(settings_dump)
R5_PAUSED=$(settings_field "$DUMP" paused); [[ -n $R5_PAUSED ]] || R5_PAUSED=absent
R5_PAUSED_OK=0; [[ $R5_PAUSED == 1 ]] && R5_PAUSED_OK=1
check R5-dump-paused $R5_PAUSED_OK \
  "settings dump reports the switch: paused=$R5_PAUSED (need 1)"
menu_now
R5_ICON=$(menu_line 'icon=' | sed -nE 's/.*Z menu icon=([A-Za-z0-9.-]+) .*/\1/p')
R5_MENU=0
[[ $R5_ICON == pause.circle ]] && [[ $(menu_line 'icon=' | grep -c 'paused=yes') == 1 ]] && R5_MENU=1
check R5-menu-follows $R5_MENU \
  "the menu follows the same state: icon=$R5_ICON ($(menu_line 'icon=' | sed 's/^[^ ]* //'))"
PJ=$S/cache/pause.json
R5_JSON=0
[[ -f $PJ ]] && [[ $(pause_json_field "$PJ" 'd["paused"]') == True ]] && R5_JSON=1
check R5-pause-json $R5_JSON "pause.json persisted: $( [[ -f $PJ ]] && head -c 40 "$PJ" | tr '\n' ' ' || print "missing")"

cp "$REF" "$WATCH/paused-t.png"; chmod u+w "$WATCH/paused-t.png"
sleep 7   # rescan every 5 s: at least one rescan must have seen (and skipped) it
R5A_OPT=$(( $(count_log "optimised $OPT/paused-t.png ") == 0 ))
R5A_TAG=0; tagged "$WATCH/paused-t.png" && R5A_TAG=1
R5A_COPY=0; [[ -e $OPT/paused-t.png ]] && R5A_COPY=1
check R5-while-paused $(( R5A_OPT && ! R5A_TAG && ! R5A_COPY )) \
  "PNG arriving while paused (via the switch): optimised lines=$(count_log "optimised $OPT/paused-t.png ") marker=$R5A_TAG copy=$R5A_COPY"

"$S/postdebug" "menu resume" >/dev/null 2>&1
wait_new_re 'Z resumed' 5
DUMP=$(settings_dump)
R5_PAUSED2=$(settings_field "$DUMP" paused); [[ -n $R5_PAUSED2 ]] || R5_PAUSED2=absent
R5_PAUSED2_OK=0; [[ $R5_PAUSED2 == 0 ]] && R5_PAUSED2_OK=1
check R5-toggle-off-after-menu-resume $R5_PAUSED2_OK \
  "after 'menu resume' the window's switch shows off (dump paused=$R5_PAUSED2, need 0)"
R5_JSON2=0
[[ -f $PJ ]] && [[ $(pause_json_field "$PJ" 'd["paused"]') == False ]] && R5_JSON2=1
check R5-pause-json-resumed $R5_JSON2 "pause.json says running again"
sleep 7   # a rescan passes: the file arrived inside the pause window, it stays skipped
check R5-after-resume-untouched $(( $(count_log "optimised $OPT/paused-t.png ") == 0 )) \
  "paused-t.png still untouched after the resume (optimised lines=$(count_log "optimised $OPT/paused-t.png "))"

cp "$OTHER" "$WATCH/after-resume.png"; chmod u+w "$WATCH/after-resume.png"
if wait_for "optimised $OPT/after-resume.png " 15; then
  check R5-new-file-optimised 1 \
    "a PNG after the resume IS optimised: $(grep -F "optimised $OPT/after-resume.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check R5-new-file-optimised 0 "after-resume.png not optimised within 15 s of the resume"
fi

# ================================================================ S snapshots: the switch on and off

settings_cmd open
sleep 1
settings_cmd pause on
wait_new_re 'Z paused' 5
sleep 0.8   # the model refresh (onPauseChanged) lands before the render
"$S/postdebug" "snapshot $SNAP/pause-on" >/dev/null 2>&1
sleep 1
S_ON=0; [[ -s $SNAP/pause-on/settings.png && $(stat -f %z $SNAP/pause-on/settings.png) -gt 5000 ]] && S_ON=1
check S-snapshot-pause-on $S_ON \
  "snapshot with the switch ON: $SNAP/pause-on/settings.png ($(stat -f %z $SNAP/pause-on/settings.png 2>/dev/null) bytes)"
settings_cmd pause off
wait_new_re 'Z resumed' 5
sleep 0.8
"$S/postdebug" "snapshot $SNAP/pause-off" >/dev/null 2>&1
sleep 1
S_OFF=0; [[ -s $SNAP/pause-off/settings.png && $(stat -f %z $SNAP/pause-off/settings.png) -gt 5000 ]] && S_OFF=1
check S-snapshot-pause-off $S_OFF \
  "snapshot with the switch OFF: $SNAP/pause-off/settings.png ($(stat -f %z $SNAP/pause-off/settings.png 2>/dev/null) bytes)"
S_DIFF=0
[[ -s $SNAP/pause-on/settings.png && -s $SNAP/pause-off/settings.png \
   && $(sha "$SNAP/pause-on/settings.png") != $(sha "$SNAP/pause-off/settings.png") ]] && S_DIFF=1
check S-snapshots-differ $S_DIFF \
  "the two snapshots differ — the switch renders its state (on $(stat -f %z $SNAP/pause-on/settings.png 2>/dev/null) B, off $(stat -f %z $SNAP/pause-off/settings.png 2>/dev/null) B)"
settings_cmd close
sleep 0.8
stop_app_checked R5-stop

# ================================================================ B build.sh → build.noindex (Spotlight-blind)

B_BUILD=$(cd "$ROOT" && ./build.sh 2>&1)
check B-build-ok $(( $? == 0 )) "./build.sh: $(print -r -- "$B_BUILD" | tail -1)"
B_DIR=0; [[ -d $ROOT/build.noindex/LitDoc.app && -x $ROOT/build.noindex/LitDoc.app/Contents/MacOS/LitDoc ]] && B_DIR=1
check B-noindex-dir $B_DIR "build.noindex/LitDoc.app exists with its executable ($(ls $ROOT/build.noindex/LitDoc.app/Contents/MacOS/ 2>/dev/null))"
B_LINK=0; [[ -L $ROOT/build ]] && B_LINK=1
check B-build-symlink $B_LINK "build is a symlink: $(ls -ld $ROOT/build | sed 's/.*build -> //' 2>/dev/null)"
B_RESOLVE=0
[[ $(realpath "$ROOT/build/LitDoc.app" 2>/dev/null) == "$ROOT/build.noindex/LitDoc.app" ]] && B_RESOLVE=1
check B-build-resolves $B_RESOLVE \
  "build/LitDoc.app resolves to build.noindex/LitDoc.app ($(realpath "$ROOT/build/LitDoc.app" 2>/dev/null))"
B_HELP=$("$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc" --help 2>&1 | head -1)
check B-binary-runs $(( $? == 0 )) "the binary runs: --help -> '$B_HELP'"
# Spotlight must not list any build copy under the worktree: *.noindex folders are not
# indexed. Give the index a short settle time (fs events land quickly, but not instantly);
# a hit is any result whose realpath is the build copy — directly or through the symlink.
MD_HITS=""
MD_TRIES=0
while (( MD_TRIES < 5 )); do
  MD_HITS=""
  for p in ${(f)$(mdfind -onlyin "$ROOT" 'kMDItemFSName == "LitDoc.app"' 2>/dev/null)}; do
    [[ $(realpath "$p" 2>/dev/null) == "$ROOT/build.noindex/LitDoc.app" ]] && MD_HITS="$MD_HITS $p"
  done
  [[ -z $MD_HITS ]] && break
  sleep 3
  MD_TRIES=$(( MD_TRIES + 1 ))
done
check B-spotlight-blind $(( ${#MD_HITS} == 0 )) \
  "mdfind lists no build copy under the worktree after ${MD_TRIES} settle pass(es) (hits:${MD_HITS:- none})"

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
elif [[ $(sha "$REAL_SETTINGS") == $REAL_SETTINGS_SHA0 ]]; then
  Z_SETTINGS=1
fi
Z_OLD_SETTINGS=0
if [[ $REAL_OLD_SETTINGS_SHA0 == none ]]; then
  [[ ! -e $REAL_OLD_SETTINGS ]] && Z_OLD_SETTINGS=1
elif [[ $(sha "$REAL_OLD_SETTINGS") == $REAL_OLD_SETTINGS_SHA0 ]]; then
  Z_OLD_SETTINGS=1
fi
check Z-real-settings $(( Z_SETTINGS && Z_OLD_SETTINGS )) \
  "the REAL settings stores untouched by this suite (new: ${REAL_SETTINGS_SHA0:0:12}…, old: ${REAL_OLD_SETTINGS_SHA0:0:12}…)"

BAD_CACHES=$(grep 'started LitDoc' "$LOG" | grep -vc 'cache=/tmp/cloppy-J16' || true)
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
# The sandbox_extension_* lines are the test harness's own exec bookkeeping (the seatbelt
# parent handing file extensions to the child), not LitDoc's output — the same noise family
# J15 filters; it appears only when the suite runs from inside a sandboxed shell.
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "the first instance wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr besides the pasteboard-server noise (should be none)"
BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
check Z-log-format $(( BADLINES == 0 )) "$BADLINES malformed log line(s) (every line: ISO-8601 UTC prefix)"
WORK_LEFT=$(ls -A "$S/cache/work" 2>/dev/null | wc -l | tr -d ' ')
check Z-work-clean $(( WORK_LEFT == 0 )) "$WORK_LEFT files left in cache/work"
# The general pasteboard is informational here: nothing in J16 ever addresses it (every
# instance writes to the named $PBNAME), and the user copies things on this Mac while the
# suite runs — a hard check would fail on their activity, not on ours.
GENERAL1=$($S/pbdump --general-changecount)
if (( GENERAL0 == GENERAL1 )); then
  print "info: NSPasteboard.general.changeCount unchanged ($GENERAL0)"
else
  print "info: NSPasteboard.general.changeCount moved $GENERAL0 -> $GENERAL1 (the user's own copying — this suite writes only to $PBNAME)"
fi

cd "$FIX"
if shasum -a 256 -c ../png-sha256.txt > "$S/z-fixtures.out" 2>&1; then
  check Z-fixtures $(( $(grep -c ': OK' "$S/z-fixtures.out") == 7 )) "all 7 fixture checksums OK"
else
  check Z-fixtures 0 "$(cat "$S/z-fixtures.out")"
fi
cd - >/dev/null

# ---------------------------------------------------------------- summary

print ""
print "J16: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
