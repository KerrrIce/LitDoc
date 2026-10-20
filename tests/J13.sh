#!/bin/zsh
# J13 — the second audit's confirmed findings (brief /tmp/cloppy-qc/briefs/J13.md;
# notes/audit-2026-10-15-gpt-6-astra.md, B01–B08 + the tag-original injection order).
# Scratch folder /tmp/cloppy-J13 only; the named pasteboards com.lez.litdoc.test-J13 (results)
# and com.lez.litdoc.test-J13-drag (drags) keep everything off the real clipboard and the REAL
# drag pasteboard. Every instance runs --debug-no-drag-monitor with its own cache dir under the
# scratch folder and either command-line mode (--watch/--optimized-dir) or its own
# --settings-file under /tmp, so the REAL settings.json and the REAL cache are never touched.
# The REAL LitDoc (LaunchAgent com.lez.litdoc since the 2026-10-19 install) stays untouched:
# its pid is recorded read-only at the start (launchctl print) and verified at the end; the
# retired com.lez.cloppy agent must stay unloaded (checked too); its settings.json
# sha-compared before/after. Installer checks run under a fake HOME with a launchctl shim
# that only logs; the REAL-path installer cases are PRINT-ONLY (a --print touches nothing).
# Tests stop only the instances they started. Checks:
#   R1  (B01) installer isolation: a test layout refuses the production prefix (resolved via
#       the deepest existing ancestor, so symlink aliases count), anything inside it, and
#       ~/Library/LaunchAgents — in install, uninstall AND print mode, before any launchctl
#       call or deletion; duplicates of isolation-critical options in the `--` extras
#       (--watch also never via the extras); --settings-file pointing at the real store.
#       A clean test install still works.
#   R2  (B02) nested monitored folders with REAL FSEvents: a PNG in the child and a PNG in the
#       parent are each optimised exactly once (one source line, one copy each), a .txt in the
#       child crashes nothing, both watchers report watching.
#   R3  (B03) the source is replaced right before tagging (--debug-fail replace-before-tag /
#       symlink-before-tag): the replacement gets no marker from that run, the published copy
#       is removed, the run retries; the replacement is then processed (and only then tagged);
#       a replacement SYMLINK's target never gets a marker.
#   R4  (B04) the render check runs in a killable child process: the 400,000-rectangle page
#       with --gs-timeout 1 finishes within ~3 s and publishes the copy WITH the warning
#       "not checked — render check timed out after 1 s"; a page that cannot be rendered is
#       reported as not checked (warning lists it); the missing-ink control still flags.
#   R5  (B05) a FIFO named .png (via --optimise-copy) and .pdf (via --compress-pdf) fail with
#       "not a regular file (FIFO)" within 1 s instead of hanging; a mixed drop processes the
#       next file; the drop zone's droppable check requires a regular file (lstat).
#   R6  (B06) rescan accepts nothing while paused: a PNG copied before Pause stays untouched
#       over 2 rescans; after Resume it is processed (added BEFORE the pause).
#   R7  (B07) hover on/off on a RUNNING card never starts the 8 s clock: still running after
#       9 s; the result then shows and hides 8 s after finalization; never suppressed.
#   R8  (B08) the destination reuses the monitor's background snapshot (same changeCount):
#       with --debug-slow-drag-read and --debug-slow-dest-read, dump stays responsive
#       (≤ 0.3 s) during the pending read, drop-hover and drop-sim, and destReads never grow.
#   Z   hygiene: real agent/settings untouched, scratch-only caches, no drag monitor,
#       nothing left running, log format, no temp files left.
# Re-runnable: wipes the scratch folder at the start.

set -u
zmodload zsh/datetime   # EPOCHREALTIME for the latency/elapsed measurements (R4/R5/R8)

ROOT=${0:A:h:h}   # …/tests/J13.sh → repository root (build.sh, Sources/, build/, install.sh)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J13
PBNAME=com.lez.litdoc.test-J13
DRAGPB=com.lez.litdoc.test-J13-drag
LOG=$S/litdoc.log
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded
REAL_SETTINGS="$HOME/Library/Application Support/LitDoc/settings.json"
REAL_APP_SUPPORT="$HOME/Library/Application Support/LitDoc"
REAL_OLD_SETTINGS="$HOME/Library/Application Support/Cloppy/settings.json"   # retired; absent since the LitDoc install (still refused by install.sh)
REAL_OLD_APP_SUPPORT="$HOME/Library/Application Support/Cloppy"   # retired but still present (emptied) — still refused
REAL_LAUNCHAGENTS="$HOME/Library/LaunchAgents"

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

# Any exit path stops every instance THIS test started (J05's rule: an orphaned instance
# would keep answering the same debug channel after the script is gone — run1 of this very
# suite crashed mid-R7 once, and the orphan then double-processed run2's files).
cleanup_instances() {
  local pid
  for pid in ${APP_PIDS:-}; do kill -TERM $pid 2>/dev/null; done
  for pid in ${APP_PIDS:-}; do wait $pid 2>/dev/null; done
}
trap cleanup_instances EXIT

dbg() { "$S/postdebug" "$1" >/dev/null 2>&1 }
dbg_now() { dbg "$@"; sleep 0.6 }   # post a debug command, let its log lines land
menu() { dbg "menu${1:+ $1}" }

cards_now() {  # posts a dump, prints the newest "cards <n>" count
  dbg dump >/dev/null 2>&1
  sleep 0.5
  grep -E 'Z cards [0-9]+$' "$LOG" | tail -1 | awk '{print $NF}'
}

# The last full dump block (cards + zone line), timestamps stripped — R5/R8 parse it.
dump_now() {
  local before after waited=0
  before=$(grep -cE '^[0-9-]+T[0-9:]+Z zone visible=' "$LOG")
  dbg dump
  while (( waited < 5 )); do
    after=$(grep -cE '^[0-9-]+T[0-9:]+Z zone visible=' "$LOG")
    (( after > before )) && break
    sleep 0.1
    waited=$(( waited + 0.1 ))
  done
  DUMP=$(sed -E 's/^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:-]+Z //' "$LOG" | awk '
    /^debug dump$/ { buf = ""; go = 1; next }
    go { buf = buf $0 "\n"; if ($0 ~ /^cards [0-9]+$/) { go = 0; last = buf } }
    END { printf "%s", last }')
  ZONE=$(grep -E 'Z zone visible=' "$LOG" | tail -1 | sed -E 's/^[0-9-]+T[0-9:]+Z //')
}
zone_field() { print -r -- "$ZONE" | sed -E "s/.* $1=([^ ]+).*/\1/" }

# dump_latency: posts a dump and prints how many seconds passed until its zone line landed
# (99 when it never did within 6 s) — R8's responsiveness probe (need ≤ 0.3 s).
dump_latency() {
  local before t0 t1
  before=$(grep -c 'Z zone visible=' "$LOG")
  t0=$EPOCHREALTIME
  dbg dump
  local deadline=$(( $(date +%s) + 6 ))
  while (( $(date +%s) < deadline )); do
    if (( $(grep -c 'Z zone visible=' "$LOG") > before )); then
      t1=$EPOCHREALTIME
      awk -v a="$t0" -v b="$t1" 'BEGIN{ printf "%.2f", b - a }'
      return 0
    fi
    sleep 0.03
  done
  print -r -- 99
}

STARTED_AT_COUNT=0
DEBUG_AT_COUNT=0
start_app() {  # start_app [extra args…] — command-line watch mode; $WATCH/$OPT/$TAG preset.
  # Both before-counts are taken BEFORE the launch (the J07 lesson: a pid exists before its
  # debug observer is registered, and a command posted in between is silently lost).
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  DEBUG_AT_COUNT=$(grep -c 'debug commands enabled' "$LOG")
  "$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache-$TAG" --log "$LOG" \
    --optimized-dir "$OPT" --pasteboard "$PBNAME" --rescan-interval 5 \
    --debug-commands --debug-dry-open --debug-no-drag-monitor --debug-no-activate \
    --drag-pasteboard "$DRAGPB" "$@" \
    >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
  APP_PID=$!
  APP_PIDS+=($APP_PID)
}

# File-mode instance (R2): everything from a scratch settings.json under $S.
SETTINGS_FILE=
start_settings_app() {  # start_settings_app [extra args…] — needs $SETTINGS_FILE + $TAG
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  DEBUG_AT_COUNT=$(grep -c 'debug commands enabled' "$LOG")
  "$APP_BIN" --settings-file "$SETTINGS_FILE" --cache-dir "$S/cache-$TAG" --log "$LOG" \
    --pasteboard "$PBNAME" --rescan-interval 5 \
    --debug-commands --debug-dry-open --debug-no-drag-monitor --debug-no-activate \
    --drag-pasteboard "$DRAGPB" "$@" \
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

# run_bounded <seconds> <cmd…>: runs a one-shot with a watchdog; sets RUN_RC (124 = had to be
# killed) and RUN_ELAPSED (seconds, 2 decimals). Only its own child is ever killed (R5).
run_bounded() {
  local limit=$1; shift
  local t0=$EPOCHREALTIME deadline done=0
  "$@" > "$S/bounded-out.txt" 2> "$S/bounded-err.txt" &
  local pid=$!
  APP_PIDS+=($pid)
  deadline=$(( $(date +%s) + limit ))
  while (( $(date +%s) < deadline )); do
    kill -0 $pid 2>/dev/null || { done=1; break; }
    sleep 0.05
  done
  if (( done )); then
    wait $pid
    RUN_RC=$?
  else
    kill -TERM $pid 2>/dev/null
    wait $pid 2>/dev/null
    RUN_RC=124
  fi
  local t1=$EPOCHREALTIME
  RUN_ELAPSED=$(awk -v a="$t0" -v b="$t1" 'BEGIN{ printf "%.2f", b - a }')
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

# A previous run aborted mid-flight can leave an instance answering the same debug channel
# with the same scratch paths; its unique --drag-pasteboard name identifies it. Stop it.
STRAGGLERS=$(pgrep -f 'drag-pasteboard com\.lez\.litdoc\.test-J13-drag' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover J13 instance(s) from an earlier run: ${(f)STRAGGLERS}"
  for pid in ${(f)STRAGGLERS}; do kill -TERM $pid 2>/dev/null; done
  sleep 1
fi

rm -rf "$S"
mkdir -p "$S"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
for tool in postdebug pbwrite; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PBWRITE="$S/pbwrite"

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)   # narrow-space names: glob it
OTHER=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 9.49.39*PM.png)
[[ -f $REF && $(stat -f %z "$REF") -gt 50000 ]] || { print "FAIL setup — reference fixture missing"; exit 1 }
[[ -f $OTHER && $(stat -f %z "$OTHER") -gt 50000 ]] || { print "FAIL setup — second fixture missing"; exit 1 }
check S1 1 "fixtures ready ($(stat -f %z "$REF") + $(stat -f %z "$OTHER") bytes)"

# ================================================================ R1: installer isolation (B01)
# Everything under a fake HOME with a launchctl shim that only logs; the REAL-path cases at
# the end are --print only (a --print touches nothing, and the guard must fire anyway).

SHIMDIR=$S/shim
FAKEHOME=$S/fakehome
SHIMLOG=$S/launchctl-calls.log
mkdir -p "$SHIMDIR" "$FAKEHOME/Library/LaunchAgents" "$FAKEHOME/Library/Application Support" \
         "$FAKEHOME/Library/Caches" "$FAKEHOME/Library/Logs" "$FAKEHOME/Documents/ScreenShots" \
         "$FAKEHOME/Documents/LitDocBk" "$S/r1/watch"
cat > "$SHIMDIR/launchctl" <<'SHIM'
#!/bin/zsh
# J13 launchctl shim — records the call; does nothing
print -r -- "launchctl $*" >> "$CLOPPY_SHIM_LOG"
exit 0
SHIM
chmod +x "$SHIMDIR/launchctl"
: > "$SHIMLOG"
FAKE_REAL="$FAKEHOME/Library/Application Support/LitDoc"   # the "production" prefix for the fake HOME

run_install() {  # run_install <install.sh args…> — under the fake HOME + shim
  ( cd "$ROOT" && PATH="$SHIMDIR:$PATH" HOME="$FAKEHOME" \
      CLOPPY_SHIM_LOG="$SHIMLOG" ./install.sh "$@" )
}
run_install_realhome() {  # run_install_realhome <args…> — PRINT-ONLY cases on the REAL home
  ( cd "$ROOT" && PATH="$SHIMDIR:$PATH" CLOPPY_SHIM_LOG="$SHIMLOG" ./install.sh "$@" )
}
shim_is_empty() { [[ ! -s $SHIMLOG ]] && echo 1 || echo 0 }

# The production prefix itself (install): refused before anything is touched.
mkdir -p "$FAKE_REAL"; printf 'live app marker' > "$FAKE_REAL/marker.txt"
R1A_OUT=$(run_install --label com.lez.litdoc.j13a --prefix "$FAKE_REAL" --watch "$S/r1/watch" 2>&1)
R1A_RC=$?
R1A_MARKER=0; [[ -f "$FAKE_REAL/marker.txt" ]] && R1A_MARKER=1
check R1-refuses-production-prefix $(( R1A_RC == 64 && R1A_MARKER && $(shim_is_empty) == 1 )) \
  "install --prefix <production>: exit $R1A_RC ($(head -1 <<< "$R1A_OUT" | cut -c1-90)), marker intact=$R1A_MARKER, shim empty"

# Anything INSIDE the production prefix.
R1B_OUT=$(run_install --label com.lez.litdoc.j13b --prefix "$FAKE_REAL/sub" --watch "$S/r1/watch" 2>&1)
R1B_RC=$?
check R1-refuses-inside-prefix $(( R1B_RC == 64 && $(shim_is_empty) == 1 )) \
  "install --prefix <production>/sub: exit $R1B_RC ($(head -1 <<< "$R1B_OUT" | cut -c1-80))"

# ~/Library/LaunchAgents.
R1C_OUT=$(run_install --label com.lez.litdoc.j13c --prefix "$FAKEHOME/Library/LaunchAgents" \
          --watch "$S/r1/watch" 2>&1)
R1C_RC=$?
check R1-refuses-launchagents $(( R1C_RC == 64 && $(shim_is_empty) == 1 )) \
  "install --prefix ~/Library/LaunchAgents: exit $R1C_RC ($(head -1 <<< "$R1C_OUT" | cut -c1-80))"

# A symlink alias of the production prefix — the resolution must follow it.
ln -s "$FAKE_REAL" "$S/r1/alias"
R1D_OUT=$(run_install --label com.lez.litdoc.j13d --prefix "$S/r1/alias" --watch "$S/r1/watch" 2>&1)
R1D_RC=$?
R1D_MARKER=0; [[ -f "$FAKE_REAL/marker.txt" ]] && R1D_MARKER=1
check R1-refuses-symlink-alias $(( R1D_RC == 64 && R1D_MARKER && $(shim_is_empty) == 1 )) \
  "install --prefix <symlink alias of production>: exit $R1D_RC ($(head -1 <<< "$R1D_OUT" | cut -c1-80)), marker intact=$R1D_MARKER"

# The same guard must protect UNINSTALL (rm -rf) — refused before any bootout/deletion.
R1E_OUT=$(run_install --uninstall --label com.lez.litdoc.j13e --prefix "$FAKE_REAL" 2>&1)
R1E_RC=$?
R1E_MARKER=0; [[ -f "$FAKE_REAL/marker.txt" ]] && R1E_MARKER=1
check R1-refuses-uninstall $(( R1E_RC == 64 && R1E_MARKER && $(shim_is_empty) == 1 )) \
  "uninstall --prefix <production>: exit $R1E_RC ($(head -1 <<< "$R1E_OUT" | cut -c1-80)), marker intact=$R1E_MARKER"

# --print shows the same plan an install would run — the refusal must fire there too.
R1F_OUT=$(run_install --print --label com.lez.litdoc.j13f --prefix "$FAKE_REAL" --watch "$S/r1/watch" 2>&1)
R1F_RC=$?
check R1-refuses-print $(( R1F_RC == 64 && $(shim_is_empty) == 1 )) \
  "--print --prefix <production>: exit $R1F_RC ($(head -1 <<< "$R1F_OUT" | cut -c1-80))"

# Duplicates of isolation-critical options in the `--` extras, and --watch via the extras.
typeset -a R1G_PARTS
R1G_OK=1; R1G_DETAIL=""
for spec in \
  "watch-in-extras|--watch $S/r1/watch2" \
  "dup-cache|--cache-dir $S/r1/c1 --cache-dir $S/r1/c2" \
  "dup-log|--log $S/r1/l1 --log $S/r1/l2" \
  "dup-opt|--optimized-dir $S/r1/o1 --optimized-dir $S/r1/o2" \
  "dup-pdf|--pdf-dir $S/r1/p1 --pdf-dir $S/r1/p2" \
  "dup-settings|--settings-file $S/r1/s1 --settings-file $S/r1/s2"; do
  R1G_PARTS=("${(s:|:)spec}")
  DESC=${R1G_PARTS[1]}
  ARGS_EXTRA=${R1G_PARTS[2]}
  OUT_G=$(run_install --print --label com.lez.litdoc.j13g --prefix "$S/r1/inst-$DESC" \
          --watch "$S/r1/watch" -- ${=ARGS_EXTRA} 2>&1)
  RC_G=$?
  [[ $RC_G == 64 ]] || { R1G_OK=0; R1G_DETAIL="$R1G_DETAIL [$DESC: exit $RC_G]"; }
done
check R1-refuses-duplicate-extras $(( R1G_OK && $(shim_is_empty) == 1 )) \
  "--watch via extras + one duplicate of each isolation-critical option: all exit 64:${R1G_DETAIL:- all refused}"

# --settings-file pointing at the REAL store (fake home's production path).
R1H_OUT=$(run_install --print --label com.lez.litdoc.j13h --prefix "$S/r1/inst-h" \
          --watch "$S/r1/watch" -- --settings-file "$FAKE_REAL/settings.json" 2>&1)
R1H_RC=$?
check R1-refuses-real-settings $(( R1H_RC == 64 && $(shim_is_empty) == 1 )) \
  "--settings-file <production>/settings.json: exit $R1H_RC ($(head -1 <<< "$R1H_OUT" | cut -c1-80))"

# A single, scratch-valued occurrence of each option stays legal (only duplicates refuse).
R1I_OUT=$(run_install --print --label com.lez.litdoc.j13i --prefix "$S/r1/inst-i" \
          --watch "$S/r1/watch" -- --cache-dir "$S/r1/i-cache" --log "$S/r1/i.log" \
          --pdf-dir "$S/r1/i-pdf" --settings-file "$S/r1/i-settings.json" 2>&1)
R1I_RC=$?
R1I_ARGS=0
grep -qF -- "--cache-dir" <<< "$R1I_OUT" && grep -qF -- "--pdf-dir" <<< "$R1I_OUT" \
  && grep -qF -- "--settings-file" <<< "$R1I_OUT" && R1I_ARGS=1
check R1-single-extras-ok $(( R1I_RC == 0 && R1I_ARGS )) \
  "one --cache-dir/--pdf-dir/--settings-file each in the extras: exit $R1I_RC, plan shows them"

# PRINT-ONLY, REAL home: the actual production prefix, its interior, LaunchAgents, real
# symlink aliases (of the NEW live app folder and of the retired OLD one) and the real
# settings.json as --settings-file. Nothing is installed.
R1J_OK=1; R1J_DETAIL=""
# Since the 2026-10-19 install the NEW set (LitDoc) is live and its alias resolves. The
# OLD app folder was deleted after that install (observed 2026-10-20; DECISIONS #37:
# links to deleted old Cloppy paths no longer resolve and pass by design), so its alias
# case runs only while the target exists; the old settings.json is gone, but naming it
# directly is still refused (resolve_existing compares the lexical spelling through the
# deepest existing ancestor).
ln -sfn "$REAL_APP_SUPPORT" "$S/r1/realalias-new"
ln -sfn "$REAL_OLD_APP_SUPPORT" "$S/r1/realalias"
typeset -a R1J_SPECS
R1J_SPECS=(
  "real-prefix|$REAL_APP_SUPPORT|"
  "real-inside|$REAL_APP_SUPPORT/sub|"
  "real-launchagents|$REAL_LAUNCHAGENTS|"
  "real-alias-new|$S/r1/realalias-new|"
  "real-settings|$S/r1/inst-realsettings|$REAL_SETTINGS"
  "real-old-prefix|$REAL_OLD_APP_SUPPORT|"
  "real-old-settings|$S/r1/inst-realoldsettings|$REAL_OLD_SETTINGS"
)
if [[ -d $REAL_OLD_APP_SUPPORT ]]; then
  R1J_SPECS+=("real-alias|$S/r1/realalias|")
else
  print "info: J13 R1: $REAL_OLD_APP_SUPPORT no longer exists (deleted after the 2026-10-19 install; DECISIONS #37) — its symlink-alias refusal case is skipped"
fi
for spec in "${R1J_SPECS[@]}"; do
  R1G_PARTS=("${(s:|:)spec}")
  DESC=${R1G_PARTS[1]}
  FLAGVAL=${R1G_PARTS[2]}
  SETTING=${R1G_PARTS[3]}
  if [[ -n $SETTING ]]; then
    ARGS_J=(--print --label com.lez.litdoc.j13j --prefix "$FLAGVAL" --watch "$S/r1/watch" \
            -- --settings-file "$SETTING")
  else
    ARGS_J=(--print --label com.lez.litdoc.j13j --prefix "$FLAGVAL" --watch "$S/r1/watch")
  fi
  OUT_J=$(run_install_realhome "${ARGS_J[@]}" 2>&1)
  RC_J=$?
  [[ $RC_J == 64 ]] || { R1J_OK=0; R1J_DETAIL="$R1J_DETAIL [$DESC: exit $RC_J]"; }
done
check R1-refuses-real-paths-print $(( R1J_OK && $(shim_is_empty) == 1 )) \
  "PRINT-ONLY on the real home: production prefix/interior/LaunchAgents/aliases (new and old)/real settings.json (new and old) all exit 64:${R1J_DETAIL:- all refused}"

# Control: a clean test install still works end to end (app installed, plist lints).
: > "$SHIMLOG"
mkdir -p "$S/r1/watch-ok"
P1K=$S/r1/inst-ok; L1K=com.lez.litdoc.j13ok
R1K_OUT=$(run_install --label "$L1K" --prefix "$P1K" --watch "$S/r1/watch-ok" 2>&1)
R1K_RC=$?
R1K_LINT=$(plutil -lint "$P1K/$L1K.plist" 2>&1)
R1K_LINT_OK=0; [[ $R1K_LINT == *"OK"* ]] && R1K_LINT_OK=1
R1K_APP=0; [[ -d "$P1K/LitDoc.app" ]] && R1K_APP=1
check R1-clean-install-ok $(( R1K_RC == 0 && R1K_LINT_OK && R1K_APP )) \
  "clean test install: exit $R1K_RC, plist lints ($R1K_LINT), app present=$R1K_APP"
check R1-real-layout-print $(( $(cd "$ROOT" && ./install.sh --print >/dev/null 2>&1; echo $?) == 0 )) \
  "the REAL layout's plain --print still exits 0"

# ================================================================ R2: nested monitored folders (B02)

R2=$S/r2
rm -rf "$R2"; mkdir -p "$R2/parent/child" "$R2/out"
SETTINGS_FILE=$R2/settings.json
python3 -I - "$SETTINGS_FILE" "$R2/parent" "$R2/parent/child" "$R2/out" <<'PY'
import json, sys
path, parent, child, out = sys.argv[1:5]
json.dump({
    "version": 1,
    "monitoredFolders": [parent, child],
    "pngOutputFolder": out,
    "pdfOutputFolder": out,
    "copyToClipboard": False,
}, open(path, "w"), indent=2)
PY
TAG=r2
start_settings_app
if wait_started 15; then check R2-start 1 "app started in file mode with parent+child monitored"; else check R2-start 0 "app did not start"; fi
PARENT=$(realpath "$R2/parent"); CHILD=$PARENT/child
wait_for "watching $PARENT" 10
R2_WATCHING=$(grep -cF "watching $CHILD" "$LOG")
check R2-both-watching $(( $(grep -cF "watching $PARENT" "$LOG") >= 1 && R2_WATCHING >= 1 )) \
  "both watchers up: parent lines=$(grep -cF "watching $PARENT" "$LOG"), child lines=$R2_WATCHING"

# A PNG in the CHILD: optimised exactly once (both streams deliver it; only the child's own
# watcher may process it — the parent's stream must ignore the deeper path).
cp "$REF" "$CHILD/inchild.png"; chmod u+w "$CHILD/inchild.png"
if wait_for "optimised $R2/out/inchild.png " 20; then
  R2A_SOURCES=$(count_log "source $CHILD/inchild.png")
  R2A_LINES=$(count_log "optimised $R2/out/inchild.png ")
  R2A_TAG=0; tagged "$CHILD/inchild.png" && R2A_TAG=1
  check R2-child-once $(( R2A_SOURCES == 1 && R2A_LINES == 1 && R2A_TAG )) \
    "child PNG: source lines=$R2A_SOURCES optimised lines=$R2A_LINES marker=$R2A_TAG (need 1/1/tagged): $(grep -F "optimised $R2/out/inchild.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-90)"
else
  check R2-child-once 0 "no optimised line for the child PNG within 20 s (app alive: $(kill -0 $APP_PID 2>/dev/null && print yes || print no))"
fi

# A PNG in the PARENT: same, exactly once.
cp "$OTHER" "$PARENT/inparent.png"; chmod u+w "$PARENT/inparent.png"
if wait_for "optimised $R2/out/inparent.png " 20; then
  R2B_SOURCES=$(count_log "source $PARENT/inparent.png")
  R2B_LINES=$(count_log "optimised $R2/out/inparent.png ")
  check R2-parent-once $(( R2B_SOURCES == 1 && R2B_LINES == 1 )) \
    "parent PNG: source lines=$R2B_SOURCES optimised lines=$R2B_LINES (need 1/1)"
else
  check R2-parent-once 0 "no optimised line for the parent PNG within 20 s"
fi

# A .txt in the child: the parent's recursive stream delivers it too — no crash.
printf 'not a picture' > "$CHILD/note.txt"
sleep 3
R2_ALIVE=0; kill -0 $APP_PID 2>/dev/null && R2_ALIVE=1
R2_OUT_COUNT=$(ls "$R2/out" | grep -c '\.png$')
check R2-txt-no-crash $R2_ALIVE "app still running 3 s after a .txt in the child (SIGTRAP would mean cross-queue routing)"
check R2-only-two-copies $(( R2_OUT_COUNT == 2 )) "$R2_OUT_COUNT png copy(ies) in out (need exactly 2)"
stop_app_checked R2-stop

# ================================================================ R3: the source replaced before tagging (B03)

# 3a: a NEW FILE takes the source's path right before the tag step.
R3=$S/r3a
rm -rf "$R3"; mkdir -p "$R3/watch" "$R3/out"
WATCH=$(realpath "$R3/watch"); OPT=$R3/out; TAG=r3a
start_app --debug-fail replace-before-tag
if wait_started 15; then check R3a-start 1 "app started with --debug-fail replace-before-tag"; else check R3a-start 0 "app did not start"; fi
cp "$REF" "$WATCH/race.png"; chmod u+w "$WATCH/race.png"
if wait_for "changed during optimisation, retrying $WATCH/race.png" 30; then
  # Right after the retry decision: the replacement has NO marker, the published copy is gone.
  sleep 0.3
  R3A_TAG=0; tagged "$WATCH/race.png" && R3A_TAG=1
  R3A_LEFT=$(ls -A "$OPT" | wc -l | tr -d ' ')
  check R3a-no-marker-no-copy $(( R3A_TAG == 0 && R3A_LEFT == 0 )) \
    "right after the retry: replacement marker=$R3A_TAG (need 0), out dir holds $R3A_LEFT file(s) (need 0)"
else
  check R3a-no-marker-no-copy 0 "no 'changed during optimisation, retrying' line within 30 s"
fi
# The replacement is processed afterwards — and only then tagged, exactly one copy.
if wait_for "optimised $OPT/race.png " 40; then
  R3A_SOURCES=$(count_log "source $WATCH/race.png")
  R3A_COPIES=$(ls "$OPT" | grep -c '^race.*png$')
  R3A_TAG2=0; tagged "$WATCH/race.png" && R3A_TAG2=1
  check R3a-replacement-processed $(( R3A_SOURCES == 1 && R3A_COPIES == 1 && R3A_TAG2 )) \
    "after the retry: source lines=$R3A_SOURCES (need 1), copies=$R3A_COPIES (need 1), marker now=$R3A_TAG2 (its OWN run): $(grep -F "optimised $OPT/race.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-90)"
else
  check R3a-replacement-processed 0 "the replacement was never optimised (skipped as 'already processed'?)"
fi
stop_app_checked R3a-stop

# 3b: a SYMLINK to a bait file takes the source's path right before the tag step.
R3=$S/r3b
rm -rf "$R3"; mkdir -p "$R3/watch" "$R3/out"
WATCH=$(realpath "$R3/watch"); OPT=$R3/out; TAG=r3b
start_app --debug-fail symlink-before-tag
if wait_started 15; then check R3b-start 1 "app started with --debug-fail symlink-before-tag"; else check R3b-start 0 "app did not start"; fi
cp "$REF" "$WATCH/baitme.png"; chmod u+w "$WATCH/baitme.png"
BAIT="$WATCH/baitme.png.bait"
if wait_for "changed during optimisation, retrying $WATCH/baitme.png" 30; then
  sleep 0.3
  R3B_SYMLINK=0; [[ -L "$WATCH/baitme.png" ]] && R3B_SYMLINK=1
  R3B_BAIT_TAG=0; tagged "$BAIT" && R3B_BAIT_TAG=1
  R3B_LEFT=$(ls -A "$OPT" | wc -l | tr -d ' ')
  check R3b-bait-untouched $(( R3B_SYMLINK && R3B_BAIT_TAG == 0 && R3B_LEFT == 0 )) \
    "the path is now a symlink=$R3B_SYMLINK; the bait carries marker=$R3B_BAIT_TAG (need 0); out dir holds $R3B_LEFT file(s) (need 0)"
else
  check R3b-bait-untouched 0 "no 'changed during optimisation, retrying' line within 30 s"
fi
# The retry hands the symlink back to the watcher's stability wait, which refuses it as
# non-regular (the J10 N3 policy: watched symlinks are skipped silently) — the bait NEVER
# gets a marker, nothing is ever written, and the path is never optimised through the link.
sleep 3
R3B_OPT_LINES=$(count_log "optimised $OPT/baitme.png ")
R3B_BAIT_TAG2=0; tagged "$BAIT" && R3B_BAIT_TAG2=1
R3B_LEFT2=$(ls -A "$OPT" | wc -l | tr -d ' ')
R3B_ALIVE=0; kill -0 $APP_PID 2>/dev/null && R3B_ALIVE=1
check R3b-symlink-refused $(( R3B_BAIT_TAG2 == 0 && R3B_LEFT2 == 0 && R3B_OPT_LINES == 0 && R3B_ALIVE )) \
  "retry refused the symlink: optimised lines=$R3B_OPT_LINES, bait marker=$R3B_BAIT_TAG2 (need 0), out dir holds $R3B_LEFT2 file(s), app alive=$R3B_ALIVE"
stop_app_checked R3b-stop

# 3c (J13 round 2): the source is opened READ-ONLY in every mode — never O_RDWR/O_WRONLY
# (a file LitDoc must never modify; fsetxattr on an O_RDONLY descriptor works whenever the
# user may write the file's xattrs). A read-only original keeps the exact old error text;
# a writable one is still tagged through the descriptor.
R3=$S/r3c
rm -rf "$R3"; mkdir -p "$R3/watch" "$R3/out"
WATCH=$(realpath "$R3/watch"); OPT=$R3/out; TAG=r3c
cp "$REF" "$WATCH/writable.png"; chmod u+w "$WATCH/writable.png"
cp "$OTHER" "$WATCH/locked.png"; chmod 444 "$WATCH/locked.png"
start_app
if wait_started 15; then check R3c-start 1 "app started for the read-only/writable tag checks"; else check R3c-start 0 "app did not start"; fi
if wait_for "error $WATCH/locked.png: cannot set xattr com.lez.litdoc.optimised: Permission denied" 30; then
  R3C_TAG=0; tagged "$WATCH/locked.png" && R3C_TAG=1
  check R3c-readonly-error-text 1 "read-only original: $(grep -F "error $WATCH/locked.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check R3c-readonly-error-text 0 "no exact 'cannot set xattr …: Permission denied' line for locked.png (last: $(grep locked.png "$LOG" | tail -1 | cut -c1-110))"
  R3C_TAG=0; tagged "$WATCH/locked.png" && R3C_TAG=1
fi
check R3c-readonly-untagged $(( R3C_TAG == 0 )) "the read-only original carries no marker (marker=$R3C_TAG)"
check R3c-readonly-nothing-left $(( $(ls "$OPT" | grep -c '^locked') == 0 )) "no locked* copy in out (holds: $(ls "$OPT" | tr '\n' ' '))"
if wait_for "optimised $OPT/writable.png " 30; then
  R3C_WTAG=0; tagged "$WATCH/writable.png" && R3C_WTAG=1
  R3C_COPYTAG=0; [[ $(xattr -p com.lez.litdoc.optimised "$OPT/writable.png" 2>/dev/null) == true ]] && R3C_COPYTAG=1
  check R3c-writable-tagged $(( R3C_WTAG == 1 && R3C_COPYTAG == 1 )) \
    "the writable original is still tagged through the read-only descriptor (original marker=$R3C_WTAG, copy tagged=$R3C_COPYTAG): $(grep -F "optimised $OPT/writable.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-90)"
else
  check R3c-writable-tagged 0 "writable.png never optimised"
fi
stop_app_checked R3c-stop

# ================================================================ R4: the render-check deadline (B04)

R4=$S/r4
rm -rf "$R4"; mkdir -p "$R4/tools"
python3 -I - "$R4" <<'PY'
import sys, zlib
from pathlib import Path
root = Path(sys.argv[1])
def pdf(path, content, box='0 0 612 792'):
    stream = zlib.compress(content)
    objs = [b'<< /Type /Catalog /Pages 2 0 R >>', b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
            ('<< /Type /Page /Parent 2 0 R /MediaBox [' + box + '] /Resources << >> /Contents 4 0 R >>').encode(),
            b'<< /Filter /FlateDecode /Length ' + str(len(stream)).encode() + b' >>\nstream\n' + stream + b'\nendstream']
    data = b'%PDF-1.4\n'; offsets = [0]
    for i, obj in enumerate(objs, 1):
        offsets.append(len(data)); data += str(i).encode() + b' 0 obj\n' + obj + b'\nendobj\n'
    start = len(data); data += b'xref\n0 5\n0000000000 65535 f \n'
    for off in offsets[1:]: data += ('%010d 00000 n \n' % off).encode()
    data += b'trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n' + str(start).encode() + b'\n%%EOF\n'
    path.write_bytes(data)
pdf(root/'heavy-cand.pdf', b'0 g\n' + b'50 50 400 600 re f\n' * 400000)      # the auditor's slow page
(root/'heavy-src.pdf').write_bytes((root/'heavy-cand.pdf').read_bytes()
                                  + b'\n%' + b'x' * 80000 + b'\n')                    # padded: compresses smaller
pdf(root/'zero-cand.pdf', b'0 g 50 50 400 600 re f\n', box='0 0 0 0')        # cannot be rendered
(root/'zero-src.pdf').write_bytes((root/'zero-cand.pdf').read_bytes()
                                + b'\n%' + b'x' * 80000 + b'\n')
pdf(root/'ink.pdf', b'0 g 50 50 400 600 re f\n')
pdf(root/'blank.pdf', b'')
(root/'ink-src.pdf').write_bytes((root/'ink.pdf').read_bytes()
                               + b'\n%' + b'x' * 80000 + b'\n')
PY
# A fake gs: copies the fixed candidate to the -o path (the renderer is not under test here;
# the compression must be "smaller" so the render check runs at all).
mk_fake_gs_cand() {  # mk_fake_gs_cand <candidate>
  { printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do\n  if [ "$1" = -o ]; then shift; /bin/cp "'
    printf '%s' "$1"
    printf '" "$1"; exit $?; fi\n  shift\ndone\nexit 1\n'; } > "$R4/tools/gs"
  chmod +x "$R4/tools/gs"
}

# 4a: the slow page, --gs-timeout 1 — bounded by the deadline, copy published WITH a warning.
# (25 s bound: the unfixed code needs ~11 s in-process; the FIXED one must land in ~3 s.)
mk_fake_gs_cand "$R4/heavy-cand.pdf"
cp "$R4/heavy-src.pdf" "$R4/source.pdf"
run_bounded 25 "$APP_BIN" --compress-pdf "$R4/source.pdf" --tools-dir "$R4/tools" \
  --pdf-dir "$R4/out-a" --cache-dir "$R4/cache-a" --log "$LOG" --pasteboard "$PBNAME" \
  --drag-pasteboard "$DRAGPB" --debug-no-drag-monitor --gs-timeout 1
R4A_ERR=$(cat "$S/bounded-err.txt")
R4A_OUTLINE=$(cat "$S/bounded-out.txt")
R4A_COPY=0; [[ -f "$R4/out-a/source.pdf" ]] && R4A_COPY=1
R4A_WARNED=0; [[ "$R4A_OUTLINE" == *"timed out after 1 s"* ]] && R4A_WARNED=1
check R4-deadline-bounded $(( RUN_RC == 0 && $(awk -v t="$RUN_ELAPSED" 'BEGIN{ print (t <= 4.0) ? 1 : 0 }') )) \
  "--gs-timeout 1 on the 400k-rect page: rc=$RUN_RC elapsed=${RUN_ELAPSED}s (need <= ~3 s)"
check R4-timeout-warning $(( R4A_COPY == 1 && R4A_WARNED )) \
  "copy published WITH the timeout warning: copy=$R4A_COPY, stdout: $R4A_OUTLINE"
check R4-timeout-log $(( $(grep -cF "warning (render check timed out after 1 s)" "$LOG") >= 1 )) \
  "log line: $(grep -F "warning (render check timed out" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"

# 4b: a page that cannot be rendered → reported as not checked, never silently clean.
mk_fake_gs_cand "$R4/zero-cand.pdf"
cp "$R4/zero-src.pdf" "$R4/source.pdf"
run_bounded 15 "$APP_BIN" --compress-pdf "$R4/source.pdf" --tools-dir "$R4/tools" \
  --pdf-dir "$R4/out-b" --cache-dir "$R4/cache-b" --log "$LOG" --pasteboard "$PBNAME" \
  --drag-pasteboard "$DRAGPB" --debug-no-drag-monitor --gs-timeout 30
R4B_OUTLINE=$(cat "$S/bounded-out.txt")
R4B_PAGES=0; [[ "$R4B_OUTLINE" == *"pages 1"* ]] && R4B_PAGES=1
R4B_NOCHECK=0; [[ "$R4B_OUTLINE" == *"not checked"* ]] && R4B_NOCHECK=1
check R4-unchecked-pages $(( RUN_RC == 0 && R4B_PAGES && R4B_NOCHECK )) \
  "0×0 MediaBox page: stdout names it not checked: $R4B_OUTLINE"
check R4-unchecked-log $(( $(grep -cF "warning unchecked pages=1" "$LOG") >= 1 )) \
  "log line: $(grep -F "warning unchecked" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"

# 4c: the missing-ink control still flags (the child-process port kept the metric).
mk_fake_gs_cand "$R4/blank.pdf"
cp "$R4/ink-src.pdf" "$R4/source.pdf"
run_bounded 15 "$APP_BIN" --compress-pdf "$R4/source.pdf" --tools-dir "$R4/tools" \
  --pdf-dir "$R4/out-c" --cache-dir "$R4/cache-c" --log "$LOG" --pasteboard "$PBNAME" \
  --drag-pasteboard "$DRAGPB" --debug-no-drag-monitor --gs-timeout 30
R4C_OUTLINE=$(cat "$S/bounded-out.txt")
R4C_FLAGGED=0; [[ "$R4C_OUTLINE" == *"warning Check pages 1"* ]] && R4C_FLAGGED=1
check R4-ink-control $(( RUN_RC == 0 && R4C_FLAGGED )) \
  "black original vs blank candidate: $R4C_OUTLINE"

# ================================================================ R5: FIFO input (B05)

R5=$S/r5
rm -rf "$R5"; mkdir -p "$R5/out" "$R5/cache" "$R5/drop"
mkfifo "$R5/fifo.png"
mkfifo "$R5/fifo.pdf"
cp "$OTHER" "$R5/drop/good.png"

# Via --optimise-copy: error "not a regular file (FIFO)" within ~1 s (not a hang).
run_bounded 3 "$APP_BIN" --optimise-copy "$R5/fifo.png" --optimized-dir "$R5/out" \
  --cache-dir "$R5/cache" --log "$LOG" --tool-timeout 1
R5A_ERR=$(cat "$S/bounded-err.txt")
R5A_OK=0; [[ $RUN_RC != 0 && $RUN_RC != 124 ]] && grep -q "not a regular file (FIFO)" <<< "$R5A_ERR" && R5A_OK=1
check R5-fifo-png $(( R5A_OK && $(awk -v t="$RUN_ELAPSED" 'BEGIN{ print (t <= 1.5) ? 1 : 0 }') )) \
  "FIFO .png via --optimise-copy: rc=$RUN_RC elapsed=${RUN_ELAPSED}s, stderr: $(head -c 90 <<< "$R5A_ERR")"

# Via --compress-pdf: the same.
run_bounded 3 "$APP_BIN" --compress-pdf "$R5/fifo.pdf" --pdf-dir "$R5/out" \
  --cache-dir "$R5/cache" --log "$LOG" --tool-timeout 1
R5B_ERR=$(cat "$S/bounded-err.txt")
R5B_OK=0; [[ $RUN_RC != 0 && $RUN_RC != 124 ]] && grep -q "not a regular file (FIFO)" <<< "$R5B_ERR" && R5B_OK=1
check R5-fifo-pdf $(( R5B_OK && $(awk -v t="$RUN_ELAPSED" 'BEGIN{ print (t <= 1.5) ? 1 : 0 }') )) \
  "FIFO .pdf via --compress-pdf: rc=$RUN_RC elapsed=${RUN_ELAPSED}s, stderr: $(head -c 90 <<< "$R5B_ERR")"

# Via the drop zone: a mixed [FIFO, good PNG] drop — the FIFO is not droppable (lstat regular
# required), the good file IS processed (the queue carries on).
R5APP=$S/r5app
rm -rf "$R5APP"; mkdir -p "$R5APP/watch" "$R5APP/opt"
WATCH=$(realpath "$R5APP/watch"); OPT=$R5APP/opt; TAG=r5
start_app
if wait_started 15; then check R5-start 1 "app started for the drop-zone FIFO check"; else check R5-start 0 "app did not start"; fi
dbg "drop-sim $R5/fifo.png $R5/drop/good.png"
R5_DROPPED=0
wait_for "ignored $R5/fifo.png: not a PNG or PDF" 10 && R5_DROPPED=1
if wait_for "optimised $OPT/good.png " 20; then
  R5_CARDS=$(cards_now)
  check R5-drop-mixed $(( R5_DROPPED && R5_CARDS == 1 )) \
    "mixed drop: FIFO ignored=$R5_DROPPED, good.png optimised, cards=$R5_CARDS (need 1): $(grep -F "optimised $OPT/good.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-80)"
else
  check R5-drop-mixed 0 "good.png never optimised after the FIFO in the same drop (FIFO ignored=$R5_DROPPED)"
fi
# The droppable check itself: hovering the FIFO does not highlight the zone.
dbg "drop-hover $R5/fifo.png"
sleep 0.8
dump_now
check R5-hover-fifo $(( $(zone_field highlighted) == 0 )) "drop-hover fifo.png → highlighted=$(zone_field highlighted)"
dbg drop-exit
stop_app_checked R5-stop

# ================================================================ R6: rescan accepts nothing while paused (B06)

R6=$S/r6
rm -rf "$R6"; mkdir -p "$R6/watch" "$R6/opt"
WATCH=$(realpath "$R6/watch"); OPT=$R6/opt; TAG=r6
start_app --debug-no-fsevents --rescan-interval 5
if wait_started 15; then check R6-start 1 "app started (--debug-no-fsevents, rescan every 5 s)"; else check R6-start 0 "app did not start"; fi
cp "$REF" "$WATCH/during.png"; chmod u+w "$WATCH/during.png"
sleep 1.1            # the file lands BEFORE the pause (added < pauseStart)
menu pause
wait_for "Z paused" 3
sleep 11             # ≥ 2 rescans while paused
R6A_FOUND=$(count_log "found by rescan $WATCH/during.png")
R6A_OPT=$(( $(count_log "optimised $OPT/during.png ") == 0 ))
R6A_TAG=0; tagged "$WATCH/during.png" && R6A_TAG=1
R6A_COPY=0; [[ -e $OPT/during.png ]] && R6A_COPY=1
check R6-while-paused $(( R6A_FOUND == 0 && R6A_OPT && R6A_TAG == 0 && R6A_COPY == 0 )) \
  "while paused (2 rescans): 'found by rescan' lines=$R6A_FOUND, optimised lines=$(count_log "optimised $OPT/during.png "), marker=$R6A_TAG, copy=$R6A_COPY"
menu resume
wait_for "Z resumed" 3
# Added BEFORE the pause → the pause-window rule does not cover it → processed after Resume.
if wait_for "optimised $OPT/during.png " 20; then
  R6B_FOUND=$(count_log "found by rescan $WATCH/during.png")
  check R6-after-resume 1 "after Resume the pre-pause file IS processed (found-by-rescan lines=$R6B_FOUND): $(grep -F "optimised $OPT/during.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-90)"
else
  check R6-after-resume 0 "during.png never optimised after the Resume"
fi
stop_app_checked R6-stop

# ================================================================ R7: running cards never auto-hide (B07)

R7=$S/r7
rm -rf "$R7"; mkdir -p "$R7/watch" "$R7/opt"
WATCH=$(realpath "$R7/watch"); OPT=$R7/opt; TAG=r7
start_app --debug-slow-tools 7 --debug-no-fsevents --rescan-interval 1
if wait_started 15; then check R7-start 1 "app started (--debug-slow-tools 7, rescan every 1 s)"; else check R7-start 0 "app did not start"; fi
cp "$REF" "$WATCH/slow.png"; chmod u+w "$WATCH/slow.png"
R7_RUNNING=0
for i in {1..20}; do
  C=$(cards_now)
  [[ $C == 1 ]] && { R7_RUNNING=1; break; }
  sleep 0.5
done
check R7-card-shown $R7_RUNNING "the running card appeared (cards=$(cards_now))"
dbg "hover 0 on"; sleep 0.3; dbg "hover 0 off"; sleep 0.3
sleep 9   # well past the 8 s clock a hover-exit used to start
dump_now
R7_STATE=$(print -r -- "$DUMP" | sed -nE 's/^card 0 .* state=([^ ]+).*/\1/p')
R7_COUNT=$(print -r -- "$DUMP" | sed -nE 's/^cards ([0-9]+)$/\1/p')
R7_ISRUN=0; [[ $R7_STATE == running ]] && R7_ISRUN=1
check R7-running-survives-hover $(( R7_COUNT == 1 && R7_ISRUN )) \
  "9 s after hover on/off: cards=$R7_COUNT state=$R7_STATE (need 1/running)"
if wait_for "optimised $OPT/slow.png " 60; then
  sleep 2   # the result is on the card, the 8 s clock just started
  dump_now
  R7_DONE=$(print -r -- "$DUMP" | sed -nE 's/^card 0 .* state=([^ ]+).*/\1/p')
  R7_ISDONE=0; [[ $R7_DONE == done ]] && R7_ISDONE=1
  R7_STATUS=$(print -r -- "$DUMP" | sed -nE 's/^card 0 .* status="([^"]*)".*/\1/p')
  R7_LISTED=$(( $(print -r -- "$DUMP" | sed -nE 's/^cards ([0-9]+)$/\1/p') == 1 ))
  R7_ARROW=0; [[ "$R7_STATUS" == *"→"* ]] && R7_ARROW=1
  check R7-result-shown $(( R7_LISTED && R7_ISDONE && R7_ARROW )) \
    "the result replaced the ring (state=$R7_DONE, status=\"$R7_STATUS\") — never suppressed"
  sleep 7   # 9 s after the result in total — auto-hidden now
  R7_GONE=$(cards_now)
  check R7-hides-after-result $(( R7_GONE == 0 )) "9 s after the result: cards=$R7_GONE (need 0)"
else
  check R7-result-shown 0 "slow.png never finished (no optimised line)"
  check R7-hides-after-result 0 "—"
fi
stop_app_checked R7-stop

# ================================================================ R8: destination pasteboard reads (B08)
# --debug-slow-drag-read 3 stretches the monitor's background read, --debug-slow-dest-read 3
# any read the DESTINATION makes itself. A dump posted while a main-thread read would be in
# flight can only stay fast if the destination reused the monitor's snapshot.

R8=$S/r8
rm -rf "$R8"; mkdir -p "$R8/opt"
OPT=$R8/opt; TAG=r8
STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
DEBUG_AT_COUNT=$(grep -c 'debug commands enabled' "$LOG")
"$APP_BIN" --cache-dir "$S/cache-r8" --log "$LOG" --optimized-dir "$OPT" \
  --pasteboard "$PBNAME" --drag-pasteboard "$DRAGPB" --debug-commands --debug-dry-open \
  --debug-no-drag-monitor --debug-no-activate \
  --debug-slow-drag-read 3 --debug-slow-dest-read 3 >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
APP_PID=$!
APP_PIDS+=($APP_PID)
if wait_started 15; then check R8-start 1 "app started (--debug-slow-drag-read 3 --debug-slow-dest-read 3)"; else check R8-start 0 "app did not start (unknown debug flag?)"; fi

cp "$OTHER" "$R8/dragged.png"; chmod u+w "$R8/dragged.png"
"$PBWRITE" "$DRAGPB" "file=$R8/dragged.png"
dbg drag-moved
R8_PENDING=$(dump_latency)   # the 3 s monitor read is in flight — main must stay free
check R8-responsive-while-reading $(( $(awk -v t="$R8_PENDING" 'BEGIN{ print (t <= 0.3) ? 1 : 0 }') )) \
  "dump ${R8_PENDING}s while the background read is pending (need <= 0.3)"
wait_for "zone shown" 10
dump_now
R8_BASE=$(zone_field destReads)
dbg "drop-hover $R8/dragged.png"
R8_HOVER=$(dump_latency)
dump_now
R8_HL=$(zone_field highlighted)
R8_READS=$(zone_field destReads)
check R8-hover-reuses-snapshot $(( $(awk -v t="$R8_HOVER" 'BEGIN{ print (t <= 0.3) ? 1 : 0 }') && R8_HL == 1 && R8_READS == R8_BASE )) \
  "drop-hover: dump ${R8_HOVER}s, highlighted=$R8_HL, destReads $R8_BASE -> $R8_READS (need fast/1/unchanged)"
dbg "drop-sim $R8/dragged.png"
R8_DROP=$(dump_latency)
if wait_for "dropped 1 file(s)" 15; then
  dump_now
  R8_READS2=$(zone_field destReads)
  check R8-drop-reuses-snapshot $(( $(awk -v t="$R8_DROP" 'BEGIN{ print (t <= 0.3) ? 1 : 0 }') && R8_READS2 == R8_BASE )) \
    "drop-sim: dump ${R8_DROP}s, destReads $R8_BASE -> $R8_READS2 (need fast/unchanged — no destination read)"
  if wait_for "optimised $OPT/dragged.png " 25; then
    check R8-drop-optimised 1 "the dropped file was optimised through the snapshot path: $(grep -F "optimised $OPT/dragged.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-90)"
  else
    check R8-drop-optimised 0 "dragged.png never optimised"
  fi
else
  check R8-drop-reuses-snapshot $(( $(awk -v t="$R8_DROP" 'BEGIN{ print (t <= 0.3) ? 1 : 0 }') )) \
    "drop-sim: dump ${R8_DROP}s, but 'dropped 1 file(s)' never landed"
  check R8-drop-optimised 0 "—"
fi
dbg drag-up
stop_app_checked R8-stop

# ================================================================ R9: static source check (J13 round 2)
# The user's source must NEVER be opened for writing, in any mode. Checked at STATEMENT
# level (opens span lines): any statement mentioning O_RDWR/O_WRONLY must also carry
# O_CREAT — i.e. it creates one of LitDoc's OWN work/temp files (writeNewFile's
# O_WRONLY|O_CREAT|O_EXCL), never opens the user's source. A read-write source open in
# any spelling fails here. The twin asserts the guarded read-only flags survive.
R9_WRITABLE=$(cat "$ROOT/Sources/PNGOptimizer.swift" "$ROOT/Sources/PDFCompressor.swift" \
  | perl -0777 -ne 'for (split /;/) { s/\s+/ /g; print "$_\n" if /O_(?:RDWR|WRONLY)/ && !/O_CREAT/ }')
R9_RDONLY=$(grep -cE 'O_RDONLY \| O_NOFOLLOW \| O_CLOEXEC \| O_NONBLOCK' \
  "$ROOT/Sources/PNGOptimizer.swift")
R9_RDONLY_PDF=$(grep -cE 'O_RDONLY \| O_NOFOLLOW \| O_CLOEXEC \| O_NONBLOCK' \
  "$ROOT/Sources/PDFCompressor.swift")
check R9-source-never-writable $(( ${#R9_WRITABLE} == 0 && R9_RDONLY >= 1 && R9_RDONLY_PDF >= 1 )) \
  "no statement opens anything read-write without O_CREAT (offenders: ${R9_WRITABLE:-none}); the guarded source opens stay O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK (png=$R9_RDONLY, pdf=$R9_RDONLY_PDF)"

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

BAD_CACHES=$(grep 'started LitDoc' "$LOG" | grep -vc 'cache=/tmp/cloppy-J13' || true)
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
# The pasteboard server prints "sandbox_extension_consume failed" to the app's stderr when
# a FIFO's file URL is read off a pasteboard (R5 does exactly that, on purpose); it is a
# system diagnostic, not app output — everything else must be empty.
STDERR_BAD=$(grep -vc '^sandbox_extension_' "$S/app-stderr.log" || true)
STDERR_SANDBOX=$(grep -c '^sandbox_extension_' "$S/app-stderr.log" || true)
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_BAD == 0 )) \
  "app-mode instances wrote $STDOUT_LEFT bytes to stdout; stderr: $STDERR_BAD unexpected line(s) + $STDERR_SANDBOX known pasteboard-server FIFO diagnostic(s)"
BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
check Z-log-format $(( BADLINES == 0 )) "$BADLINES malformed log line(s) (every line: ISO-8601 UTC prefix)"
TMP_LEFT=$(find "$S" -name '.cloppy-*.tmp' -o -name '.settings.json.tmp-*' 2>/dev/null | wc -l | tr -d ' ')
check Z-no-temp-left $(( TMP_LEFT == 0 )) "$TMP_LEFT temp file(s) left behind in the scratch tree"

# ---------------------------------------------------------------- summary

print ""
print "J13: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
