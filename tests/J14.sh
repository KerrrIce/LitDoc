#!/bin/zsh
# J14 — the third audit pass's findings (brief /tmp/cloppy-qc/briefs/J14.md;
# notes/audit-2026-10-15-gpt-6-astra-part2.md, C01–C05) plus the supervisor's log-noise
# item from the live log. Scratch folder /tmp/cloppy-J14 only; the named pasteboards
# com.lez.litdoc.test-J14 (results) and com.lez.litdoc.test-J14-drag (drags) keep
# everything off the real clipboard and the REAL drag pasteboard. Every instance runs
# --debug-no-drag-monitor with its own cache dir under the scratch folder, in command-line
# mode (--optimized-dir, no --watch: drops only), so the REAL settings.json and the REAL
# cache are never touched. The REAL LitDoc (LaunchAgent com.lez.litdoc since the 2026-10-19
# install) stays untouched: its pid is recorded read-only at the start (launchctl print)
# and verified at the end; the retired com.lez.cloppy agent must stay unloaded (checked
# too); its settings.json sha-compared before/after. Installer checks run under a fake HOME
# with a launchctl shim that only logs; the REAL-path installer cases are PRINT-ONLY (a
# --print touches nothing). Tests stop only the instances they started. Checks:
#   C1  (audit C01) installer isolation, complete: EVERY effective resource destination of
#       a test layout — the --watch folder and the effective --cache-dir/--log/
#       --optimized-dir/--pdf-dir/--settings-file (explicit extras AND the ones
#       install.sh appends) — is resolved PHYSICALLY (realpath of the deepest existing
#       ancestor, the same helper as the prefix) and refused (exit 64, in install,
#       uninstall and print mode, before any launchctl call or deletion) when it equals or
#       lies inside a live location: ~/Documents/ScreenShots, ~/Documents/LitDocBk,
#       ~/Library/Caches/LitDoc, ~/Library/Logs/cloppy.log, ~/Library/Application
#       Support/LitDoc (settings.json included), ~/Library/LaunchAgents — and the folders
#       the real settings.json currently lists (monitored + both outputs, read read-only).
#       Scratch symlink aliases to each live path are refused; a direct live --pdf-dir
#       too; a clean test plan still installs.
#   C2  (audit C02) the asynchronous drop fallback only ever processes the drag that was
#       dropped: with --debug-slow-dest-read 2, replacing the named drag pasteboard while
#       the read is pending (right after the drop = "changed before", 3 s later =
#       "changed during") → one "drop ignored (pasteboard changed …)" line, no files
#       processed — never the replacement file.
#   C3  (audit C03) hovering without a snapshot does NO main-thread work: types-only
#       acceptance plus a background validation that corrects the highlight;
#       --debug-slow-dest-read 2 keeps dump ≤ 0.3 s through drop-hover, drop-update and
#       drop-sim; the cached (snapshot) path stays fast and read-free; the async
#       validation turns a .txt hover's provisional highlight off again.
#   C3b (J14 r2) the correction also releases the mouse-up: after hovering a .txt with no
#       snapshot and waiting for the correction, a plain drag-up hides the zone within
#       0.5 s (dropInProgress follows the validated result — not the provisional one).
#   C4  (audit C04) a PDF with lost ink on page 1 AND an unrenderable page 2 carries BOTH
#       lists — "Check pages 1; not checked: pages 2" on stdout, "warning pages=1
#       unchecked pages=2" in the log; one category never hides another.
#   C5  (audit C05) real error causes survive cleanup: a 0555 output folder makes the PNG
#       and PDF pipelines report "cannot write into <dir>: Permission denied" (the open's
#       EACCES, not a post-cleanup ENOENT), rc 1, nothing left behind, source unchanged.
#   C6  (supervisor) the per-drag "drag ignored (…)" lines are debug-only: with
#       --debug-commands they still appear; in the source every one of them goes through
#       DragMonitor.logIgnoredDrag (gated on config.debugCommands) — the installed app
#       stays quiet about ignored drags (zone shown/hidden and drop lines stay).
#   Z   hygiene: real agent/settings untouched, scratch-only caches, no drag monitor,
#       nothing left running, log format, no temp files left.
# Re-runnable: wipes the scratch folder at the start.

set -u
zmodload zsh/datetime   # EPOCHREALTIME for the latency measurements (C3)

ROOT=${0:A:h:h}   # …/tests/J14.sh → repository root (build.sh, Sources/, build/, install.sh)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J14
PBNAME=com.lez.litdoc.test-J14
DRAGPB=com.lez.litdoc.test-J14-drag
LOG=$S/litdoc.log
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded
REAL_SETTINGS="$HOME/Library/Application Support/LitDoc/settings.json"
REAL_APP_SUPPORT="$HOME/Library/Application Support/LitDoc"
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

wait_for_more() {  # wait_for_more <fixed string> <baseline count> <timeout seconds> — until
  local pattern=$1 baseline=$2 timeout=${3:-10}   # the count EXCEEDS the baseline
  local deadline=$(( $(date +%s) + timeout ))
  while (( $(date +%s) < deadline )); do
    (( $(grep -cF -- "$pattern" "$LOG") > baseline )) && return 0
    sleep 0.25
  done
  (( $(grep -cF -- "$pattern" "$LOG") > baseline ))
}

sha() { shasum -a 256 -- "$1" 2>/dev/null | awk '{print $1}' }

tagged() { [[ $(xattr -p com.lez.litdoc.optimised "$1" 2>/dev/null) == true ]] }

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

# Any exit path stops every instance THIS test started (J05's rule: an orphaned instance
# would keep answering the same debug channel after the script is gone).
cleanup_instances() {
  local pid
  for pid in ${APP_PIDS:-}; do kill -TERM $pid 2>/dev/null; done
  for pid in ${APP_PIDS:-}; do wait $pid 2>/dev/null; done
}
trap cleanup_instances EXIT

dbg() { "$S/postdebug" "$1" >/dev/null 2>&1 }

# dump_now: captures the LAST zone line (C3 parses it)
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
  ZONE=$(grep -E 'Z zone visible=' "$LOG" | tail -1 | sed -E 's/^[0-9-]+T[0-9:]+Z //')
}
zone_field() { print -r -- "$ZONE" | sed -E "s/.* $1=([^ ]+).*/\1/" }

# dump_latency: posts a dump and prints how many seconds passed until its zone line landed
# (99 when it never did within 6 s) — C3's responsiveness probe (need ≤ 0.3 s).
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
start_app() {  # start_app [extra args…] — command-line mode, drops only (no --watch:
               # the app neither watches nor reads/writes any settings file)
  # Both before-counts are taken BEFORE the launch (the J07 lesson: a pid exists before
  # its debug observer is registered, and a command posted in between is silently lost).
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  DEBUG_AT_COUNT=$(grep -c 'debug commands enabled' "$LOG")
  "$APP_BIN" --cache-dir "$S/cache-$TAG" --log "$LOG" --optimized-dir "$OPT" \
    --pasteboard "$PBNAME" --drag-pasteboard "$DRAGPB" --debug-commands --debug-dry-open \
    --debug-no-drag-monitor --debug-no-activate "$@" \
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

stop_app_checked() {  # stop_app_checked <id> — SIGTERM: exit 0 + a new "stopped" line
  local id=$1 before after rc
  before=$(grep -c 'stopped (signal' "$LOG")
  if [[ -n $APP_PID ]] && kill -0 $APP_PID 2>/dev/null; then
    kill -TERM $APP_PID
    wait $APP_PID
    rc=$?
  else
    rc=0
  fi
  after=$(grep -c 'stopped (signal' "$LOG")
  check "$id-sigterm-exit0" $(( rc == 0 )) "SIGTERM exit status $rc"
  check "$id-sigterm-stopped-line" $(( after > before )) "stopped line logged (before=$before after=$after)"
  APP_PID=
}

# run_bounded <seconds> <cmd…>: runs a one-shot with a watchdog; sets RUN_RC (124 = had to
# be killed), RUN_STDOUT and RUN_STDERR. Only its own child is ever killed.
run_bounded() {
  local limit=$1; shift
  local deadline done=0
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
  RUN_STDOUT=$(cat "$S/bounded-out.txt")
  RUN_STDERR=$(cat "$S/bounded-err.txt")
}

fast() { awk -v t="$1" 'BEGIN{ print (t <= 0.3) ? 1 : 0 }' }   # the ≤ 0.3 s responsiveness bound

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
STRAGGLERS=$(pgrep -f 'drag-pasteboard com\.lez\.litdoc\.test-J14-drag' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover J14 instance(s) from an earlier run: ${(f)STRAGGLERS}"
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
[[ -f $REF && $(stat -f %z "$REF") -gt 50000 ]] || { print "FAIL setup — reference fixture missing"; exit 1 }
check S1 1 "fixtures ready ($(stat -f %z "$REF") bytes)"

# ================================================================ C1: installer isolation (audit C01)
# Fake-HOME cases can install (shimmed launchctl); REAL-path cases are PRINT-ONLY. The
# refusal must be exit 64 BEFORE any launchctl call or deletion (the shim log stays empty
# and every planted marker survives).

SHIMDIR=$S/shim
FAKEHOME=$S/fakehome
SHIMLOG=$S/launchctl-calls.log
mkdir -p "$SHIMDIR" "$FAKEHOME/Library/LaunchAgents" "$FAKEHOME/Library/Application Support/LitDoc" \
         "$FAKEHOME/Library/Application Support/Cloppy" \
         "$FAKEHOME/Library/Caches/LitDoc" "$FAKEHOME/Library/Caches/Cloppy" "$FAKEHOME/Library/Logs" \
         "$FAKEHOME/Documents/ScreenShots" "$FAKEHOME/Documents/LitDocBk" "$FAKEHOME/Documents/CloppyBk" \
         "$FAKEHOME/Custom/Watched" "$FAKEHOME/Custom/Out" \
         "$S/r1/watch"
cat > "$SHIMDIR/launchctl" <<'SHIM'
#!/bin/zsh
# J14 launchctl shim — records the call; does nothing
print -r -- "launchctl $*" >> "$CLOPPY_SHIM_LOG"
exit 0
SHIM
chmod +x "$SHIMDIR/launchctl"
: > "$SHIMLOG"
FAKE_REAL="$FAKEHOME/Library/Application Support/LitDoc"
printf 'live app marker' > "$FAKE_REAL/marker.txt"
printf 'live cache marker' > "$FAKEHOME/Library/Caches/LitDoc/marker.txt"
printf 'live screenshots marker' > "$FAKEHOME/Documents/ScreenShots/marker.txt"
printf 'live output marker' > "$FAKEHOME/Documents/LitDocBk/marker.txt"
# J17: the OLD Cloppy set is live as well until the user runs the migration
printf 'live old cache marker' > "$FAKEHOME/Library/Caches/Cloppy/marker.txt"
printf 'live old output marker' > "$FAKEHOME/Documents/CloppyBk/marker.txt"
printf 'live log line' > "$FAKEHOME/Library/Logs/cloppy.log"

# The fake home's "real" settings store lists a monitored folder and both outputs under
# Custom/ — a test layout must refuse those too (they are what the live app uses today).
cat > "$FAKE_REAL/settings.json" <<EOF
{
  "monitoredFolders" : [
    "$FAKEHOME/Custom/Watched"
  ],
  "pdfOutputFolder" : "$FAKEHOME/Custom/Out",
  "pngOutputFolder" : "$FAKEHOME/Custom/Out",
  "version" : 1
}
EOF

run_install() {  # run_install <install.sh args…> — under the fake HOME + shim
  ( cd "$ROOT" && PATH="$SHIMDIR:$PATH" HOME="$FAKEHOME" \
      CLOPPY_SHIM_LOG="$SHIMLOG" ./install.sh "$@" )
}
run_install_realhome() {  # run_install_realhome <args…> — PRINT-ONLY cases on the REAL home
  ( cd "$ROOT" && PATH="$SHIMDIR:$PATH" CLOPPY_SHIM_LOG="$SHIMLOG" ./install.sh --print "$@" )
}
shim_is_empty() { [[ ! -s $SHIMLOG ]] && echo 1 || echo 0 }
markers_intact() {
  [[ -f "$FAKE_REAL/marker.txt" && -f "$FAKEHOME/Library/Caches/LitDoc/marker.txt" \
     && -f "$FAKEHOME/Documents/ScreenShots/marker.txt" \
     && -f "$FAKEHOME/Documents/LitDocBk/marker.txt" \
     && -f "$FAKEHOME/Library/Caches/Cloppy/marker.txt" \
     && -f "$FAKEHOME/Documents/CloppyBk/marker.txt" \
     && -f "$FAKEHOME/Library/Logs/cloppy.log" ]] && echo 1 || echo 0
}

# Every effective destination, EXPLICIT and APPENDED, on the fake home — each via a
# scratch symlink ALIAS of the live path (the physical resolution must follow it), plus
# the settings-listed folders and an interior path.
ln -sfn "$FAKEHOME/Documents/ScreenShots" "$S/r1/alias-watch"
ln -sfn "$FAKEHOME/Library/Caches/LitDoc" "$S/r1/alias-cache"
ln -sfn "$FAKEHOME/Library/Logs/cloppy.log" "$S/r1/alias-log"
ln -sfn "$FAKEHOME/Library/Caches/Cloppy" "$S/r1/alias-old-cache"   # J17: old set, alias target exists
ln -sfn "$FAKEHOME/Documents/LitDocBk" "$S/r1/alias-opt"
ln -sfn "$FAKEHOME/Documents/LitDocBk" "$S/r1/alias-pdf"
ln -sfn "$FAKE_REAL/settings.json" "$S/r1/alias-settings"

typeset -a C1_CASES
C1_CASES=(
  "watch-alias|--watch $S/r1/alias-watch|"
  "cache-alias|-- --cache-dir $S/r1/alias-cache|"
  "log-alias|-- --log $S/r1/alias-log|"
  "opt-alias|-- --optimized-dir $S/r1/alias-opt|"
  "pdf-alias|-- --pdf-dir $S/r1/alias-pdf|"
  "settings-alias|-- --settings-file $S/r1/alias-settings|"
  "cache-interior|-- --cache-dir $FAKEHOME/Library/Caches/LitDoc/deep/sub|"
  "old-cache-alias|-- --cache-dir $S/r1/alias-old-cache|"
  "old-opt-direct|-- --optimized-dir $FAKEHOME/Documents/CloppyBk|"
  "old-cache-direct|-- --cache-dir $FAKEHOME/Library/Caches/Cloppy|"
  "watch-settings-listed|--watch $FAKEHOME/Custom/Watched|"
  "pdf-settings-listed|-- --pdf-dir $FAKEHOME/Custom/Out|"
  "opt-settings-listed|-- --optimized-dir $FAKEHOME/Custom/Out|"
)
C1_OK=1; C1_DETAIL=""
for spec in "${C1_CASES[@]}"; do
  c1_parts=("${(s:|:)spec}")
  DESC=${c1_parts[1]}
  ARGS_TAIL=${c1_parts[2]}
  OUT_C=$(run_install --label com.lez.litdoc.j14-$DESC --prefix "$S/r1/inst-$DESC" \
           --watch "$S/r1/watch" ${=ARGS_TAIL} 2>&1)
  RC_C=$?
  [[ $RC_C == 64 ]] || { C1_OK=0; C1_DETAIL="$C1_DETAIL [$DESC: exit $RC_C]"; }
done
check C1-refuses-every-destination $(( C1_OK && $(shim_is_empty) == 1 && $(markers_intact) == 1 )) \
  "aliases + settings-listed + interior destinations all exit 64 (install mode, shim empty, markers intact):${C1_DETAIL:- all refused}"

# The APPENDED destinations are checked too: a prefix inside the live cache makes the
# auto-appended --cache-dir <prefix>/cache a live path — refused in print mode.
OUT_CA=$(run_install --print --label com.lez.litdoc.j14a --prefix "$FAKEHOME/Library/Caches/LitDoc/j14app" \
          --watch "$S/r1/watch" 2>&1)
RC_CA=$?
check C1-refuses-appended-cache $(( RC_CA == 64 && $(shim_is_empty) == 1 && $(markers_intact) == 1 )) \
  "appended --cache-dir inside the live cache (prefix inside Caches/LitDoc): exit $RC_CA, shim empty, markers intact"

# UNINSTALL mode refuses a live --watch the same way — before any bootout or deletion.
OUT_CU=$(run_install --uninstall --label com.lez.litdoc.j14u --prefix "$S/r1/inst-u" \
          --watch "$S/r1/alias-watch" 2>&1)
RC_CU=$?
check C1-refuses-uninstall-watch $(( RC_CU == 64 && $(shim_is_empty) == 1 && $(markers_intact) == 1 )) \
  "uninstall with --watch <alias of the live watch>: exit $RC_CU, shim empty, markers intact"

# PRINT-ONLY, REAL home: scratch aliases of every REAL live path of the NEW LitDoc set
# (live since the 2026-10-19 install), the kept old log, a DIRECT live --pdf-dir, a direct
# live --watch, interior live paths, and prefixes inside the real cache / the LitDoc app
# folder. A --print touches nothing; the guard must fire anyway.
ln -sfn "$HOME/Documents/ScreenShots" "$S/r1/real-alias-watch"
ln -sfn "$HOME/Library/Caches/LitDoc" "$S/r1/real-alias-new-cache"
ln -sfn "$HOME/Library/Logs/litdoc.log" "$S/r1/real-alias-new-log"
ln -sfn "$HOME/Documents/LitDocBk" "$S/r1/real-alias-new-out"
ln -sfn "$HOME/Library/Application Support/LitDoc/settings.json" "$S/r1/real-alias-new-settings"
ln -sfn "$HOME/Library/Application Support/LitDoc" "$S/r1/real-alias-new-app"
ln -sfn "$HOME/Library/Logs/cloppy.log" "$S/r1/real-alias-log"          # old log, KEPT by the migration
typeset -a C1R_CASES
C1R_CASES=(
  "real-watch-alias|--watch $S/r1/real-alias-watch|$S/r1/inst-r"
  "real-new-cache-alias|-- --cache-dir $S/r1/real-alias-new-cache|$S/r1/inst-r2"
  "real-new-log-alias|-- --log $S/r1/real-alias-new-log|$S/r1/inst-r3"
  "real-new-opt-alias|-- --optimized-dir $S/r1/real-alias-new-out|$S/r1/inst-r4"
  "real-new-pdf-alias|-- --pdf-dir $S/r1/real-alias-new-out|$S/r1/inst-r5"
  "real-new-settings-alias|-- --settings-file $S/r1/real-alias-new-settings|$S/r1/inst-r6"
  "real-new-app-alias-prefix|-|$S/r1/real-alias-new-app"
  "real-log-alias|-- --log $S/r1/real-alias-log|$S/r1/inst-r14"          # old log kept → still refused
  "real-pdf-direct|-- --pdf-dir $HOME/Documents/LitDocBk|$S/r1/inst-r7"
  "real-watch-direct|--watch $HOME/Documents/ScreenShots|$S/r1/inst-r8"
  "real-cache-interior|-- --cache-dir $HOME/Library/Caches/LitDoc/work|$S/r1/inst-r9"
  "real-launchagents-watch|--watch $REAL_LAUNCHAGENTS/mine|$S/r1/inst-r10"
  "real-prefix-in-cache|-|$HOME/Library/Caches/LitDoc/j14"
  "real-new-cache-direct|-- --cache-dir $HOME/Library/Caches/LitDoc|$S/r1/inst-r11"
  "real-old-prefix-direct|-|$HOME/Library/Application Support/Cloppy|$S/r1/inst-r13"
)
C1R_OK=1; C1R_DETAIL=""
for spec in "${C1R_CASES[@]}"; do
  c1r_parts=("${(s:|:)spec}")
  DESC=${c1r_parts[1]}
  ARGS_TAIL=${c1r_parts[2]}
  PREFIX_VAL=${c1r_parts[3]}
  if [[ $ARGS_TAIL == - ]]; then
    OUT_R=$(run_install_realhome --label com.lez.litdoc.j14r --prefix "$PREFIX_VAL" \
             --watch "$S/r1/watch" 2>&1)
  else
    OUT_R=$(run_install_realhome --label com.lez.litdoc.j14r --prefix "$PREFIX_VAL" \
             --watch "$S/r1/watch" ${=ARGS_TAIL} 2>&1)
  fi
  RC_R=$?
  [[ $RC_R == 64 ]] || { C1R_OK=0; C1R_DETAIL="$C1R_DETAIL [$DESC: exit $RC_R]"; }
done
# the new store's path contains a space — it cannot ride through the pipe-spec word
# splitting above, so it gets its own explicit run
OUT_R2=$(run_install_realhome --label com.lez.litdoc.j14s --prefix "$S/r1/inst-r12" \
          --watch "$S/r1/watch" -- --settings-file "$REAL_SETTINGS" 2>&1)
RC_R2=$?
[[ $RC_R2 == 64 ]] || { C1R_OK=0; C1R_DETAIL="$C1R_DETAIL [real-new-settings-direct: exit $RC_R2]"; }
check C1-refuses-real-paths-print $(( C1R_OK && $(shim_is_empty) == 1 )) \
  "PRINT-ONLY on the real home: new-set aliases (cache/log/out as opt+pdf/settings/app prefix) + kept old-log alias + direct live --pdf-dir/--watch + interior + prefix-in-cache + both settings stores all exit 64:${C1R_DETAIL:- all refused}"

# The OTHER old-path aliases now dangle (the 2026-10-19 migration deleted the old cache,
# CloppyBk and the old settings.json; install.sh refuses the old paths only while they
# still resolve): keep the cases, reported as info — no longer refusals, install.sh
# deliberately unchanged (J18).
ln -sfn "$HOME/Library/Caches/Cloppy" "$S/r1/real-alias-old-cache"
ln -sfn "$HOME/Documents/CloppyBk" "$S/r1/real-alias-old-opt"
ln -sfn "$HOME/Documents/CloppyBk" "$S/r1/real-alias-old-pdf"
ln -sfn "$HOME/Library/Application Support/Cloppy/settings.json" "$S/r1/real-alias-old-settings"
typeset -a C1R_DANGLING
C1R_DANGLING=(
  "old-cache-alias|-- --cache-dir $S/r1/real-alias-old-cache"
  "old-opt-alias|-- --optimized-dir $S/r1/real-alias-old-opt"
  "old-pdf-alias|-- --pdf-dir $S/r1/real-alias-old-pdf"
  "old-settings-alias|-- --settings-file $S/r1/real-alias-old-settings"
)
for spec in "${C1R_DANGLING[@]}"; do
  c1d_parts=("${(s:|:)spec}")
  OUT_D=$(run_install_realhome --label com.lez.litdoc.j14d --prefix "$S/r1/inst-dangling-${c1d_parts[1]}" \
           --watch "$S/r1/watch" ${=c1d_parts[2]} 2>&1)
  RC_D=$?
  print "info: dangling old ${c1d_parts[1]} (target deleted 2026-10-19): exit $RC_D — no longer refused; the old paths themselves stay refused while they exist"
done

# Controls: a clean test plan still installs end to end, and its --print still exits 0.
: > "$SHIMLOG"
P1K=$S/r1/inst-ok; L1K=com.lez.litdoc.j14ok
OUT_K=$(run_install --label "$L1K" --prefix "$P1K" --watch "$S/r1/watch" \
         -- --pdf-dir "$S/r1/ok-pdf" --settings-file "$S/r1/ok-settings.json" 2>&1)
RC_K=$?
K_LINT=$(plutil -lint "$P1K/$L1K.plist" 2>&1)
K_LINT_OK=0; [[ $K_LINT == *"OK"* ]] && K_LINT_OK=1
K_APP=0; [[ -d "$P1K/LitDoc.app" ]] && K_APP=1
check C1-clean-install-ok $(( RC_K == 0 && K_LINT_OK && K_APP )) \
  "clean test install with explicit --pdf-dir/--settings-file: exit $RC_K, plist lints ($K_LINT), app present=$K_APP"
OUT_KP=$(run_install --print --label com.lez.litdoc.j14p --prefix "$S/r1/inst-p" --watch "$S/r1/watch" 2>&1)
RC_KP=$?
check C1-clean-print-ok $(( RC_KP == 0 )) "clean test --print still exits 0 ($RC_KP)"
check C1-real-layout-print $(( $(cd "$ROOT" && ./install.sh --print >/dev/null 2>&1; echo $?) == 0 )) \
  "the REAL layout's plain --print still exits 0"

# ================================================================ C2: the stale drop read (audit C02)

C2=$S/c2
rm -rf "$C2"; mkdir -p "$C2/out"
OPT=$C2/out; TAG=c2
start_app --debug-slow-dest-read 2
if wait_started 15; then check C2-start 1 "app started (--debug-slow-dest-read 2, named drag pasteboard)"; else check C2-start 0 "app did not start"; fi

# Control first: an untouched pasteboard → the drop IS processed through the same path.
cp "$REF" "$C2/control.png"; chmod u+w "$C2/control.png"
dbg "drop-sim $C2/control.png"
if wait_for "optimised $C2/out/control.png " 25; then
  check C2-control-drop 1 "control drop processed: $(grep -F "optimised $C2/out/control.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-80)"
else
  check C2-control-drop 0 "control drop never processed (the fallback path itself is broken?)"
fi

# Case A — the pasteboard changes RIGHT AFTER the drop ("changed BEFORE the read"):
cp "$REF" "$C2/intended.png"; chmod u+w "$C2/intended.png"
cp "$REF" "$C2/not-dropped.png"; chmod u+w "$C2/not-dropped.png"
C2A_BASE=$(grep -cF "drop ignored (pasteboard changed" "$LOG")
dbg "drop-sim $C2/intended.png"
"$PBWRITE" "$DRAGPB" "file=$C2/not-dropped.png"
if wait_for_more "drop ignored (pasteboard changed" "$C2A_BASE" 15; then
  check C2a-drop-ignored-line 1 "case A log line: $(grep -F "drop ignored (pasteboard changed" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check C2a-drop-ignored-line 0 "no 'drop ignored (pasteboard changed …)' line within 15 s (case A)"
fi

# Case B — the change lands WHILE the read is pending ("changed DURING the read"):
cp "$REF" "$C2/intended2.png"; chmod u+w "$C2/intended2.png"
cp "$REF" "$C2/not-dropped2.png"; chmod u+w "$C2/not-dropped2.png"
C2B_BASE=$(grep -cF "drop ignored (pasteboard changed" "$LOG")
dbg "drop-sim $C2/intended2.png"
sleep 3   # the 2 s validation read has finished; the 2 s drop read is mid-flight
"$PBWRITE" "$DRAGPB" "file=$C2/not-dropped2.png"
if wait_for_more "drop ignored (pasteboard changed" "$C2B_BASE" 15; then
  check C2b-drop-ignored-line 1 "case B log line: $(grep -F "drop ignored (pasteboard changed" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check C2b-drop-ignored-line 0 "no second 'drop ignored (pasteboard changed …)' line within 15 s (case B)"
fi
sleep 1   # let anything wrongly queued land, if the guard were broken

C2_STALE_SRC=$(grep -cF "source $C2/not-dropped" "$LOG")
C2_STALE_OPT=$(grep -cE "optimised .*not-dropped" "$LOG")
C2_OUT_OTHER=$(ls "$C2/out" | grep -vc '^control\.png$' || true)
check C2-nothing-processed $(( C2_STALE_SRC == 0 && C2_STALE_OPT == 0 && C2_OUT_OTHER == 0 )) \
  "the replacement file was never processed: source lines=$C2_STALE_SRC, optimised lines=$C2_STALE_OPT, out holds only '$(ls "$C2/out" | tr '\n' ' ')')"
check C2-ignored-lines $(( $(grep -cF "drop ignored (pasteboard changed" "$LOG") >= 2 )) \
  "$(grep -cF 'drop ignored (pasteboard changed' "$LOG") discard line(s) (need ≥ 2: before + during)"

# C6's runtime half needs a live instance — do it here (same instance, --debug-commands on).
"$PBWRITE" "$DRAGPB" "file=$C2/quiet.txt"
dbg drag-moved
sleep 1.2
check C6-ignored-line-debug-on $(( $(count_log "drag ignored (no PNG or PDF in drag)") >= 1 )) \
  "with --debug-commands the 'drag ignored (no PNG or PDF in drag)' line still appears ($(count_log 'drag ignored (no PNG or PDF in drag)') line(s))"
stop_app_checked C2-stop

# ================================================================ C3: no main-thread work in hover (audit C03)

C3=$S/c3
rm -rf "$C3"; mkdir -p "$C3/out"
OPT=$C3/out; TAG=c3
cp "$REF" "$C3/hovered.png"; chmod u+w "$C3/hovered.png"
cp "$REF" "$C3/dropped.png"; chmod u+w "$C3/dropped.png"
printf 'not a picture' > "$C3/notes.txt"
start_app --debug-slow-dest-read 2
if wait_started 15; then check C3-start 1 "app started (--debug-slow-dest-read 2, no snapshot yet)"; else check C3-start 0 "app did not start"; fi

# The CACHED path first: a completed monitor snapshot (drag-moved, fast read) → drop-hover
# reuses it — fast, no destination read.
"$PBWRITE" "$DRAGPB" "file=$C3/hovered.png"
dbg drag-moved
wait_for "zone shown" 10
dump_now
C3_BASE=$(zone_field destReads)
dbg "drop-hover $C3/hovered.png"
C3_SNAP=$(dump_latency)
dump_now
check C3-cached-hover-fast $(( $(fast "$C3_SNAP") && $(zone_field destReads) == C3_BASE && $(zone_field highlighted) == 1 )) \
  "cached path: drop-hover dump ${C3_SNAP}s, destReads $C3_BASE -> $(zone_field destReads) (need ≤ 0.3 s / unchanged / highlighted=1)"
dbg drop-exit
sleep 0.3

# The NO-SNAPSHOT path: a file the monitor never read → draggingEntered answers from the
# TYPES only (provisional accept) and validates in the background — main stays free.
dbg "drop-hover $C3/dropped.png"
C3_COLD=$(dump_latency)
dump_now
check C3-cold-hover-fast $(( $(fast "$C3_COLD") && $(zone_field highlighted) == 1 )) \
  "no snapshot: drop-hover dump ${C3_COLD}s (need ≤ 0.3 s), provisionally highlighted=1"
dbg "drop-update 5"
sleep 0.3
C3_UPD=$(dump_latency)
dump_now
check C3-cold-update-fast $(( $(fast "$C3_UPD") && $(zone_field destReads) == $(( C3_BASE + 1 )) )) \
  "drop-update 5x: dump ${C3_UPD}s, destReads $C3_BASE -> $(zone_field destReads) (one kicked read, none on main)"
dbg "drop-sim $C3/dropped.png"
C3_DROP=$(dump_latency)
check C3-cold-drop-fast $(( $(fast "$C3_DROP") )) "drop-sim: dump ${C3_DROP}s (need ≤ 0.3 s — the read is off main)"
if wait_for "optimised $C3/out/dropped.png " 25; then
  check C3-cold-drop-processed 1 "the dropped file was processed through the off-main read: $(grep -F "optimised $C3/out/dropped.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-80)"
else
  check C3-cold-drop-processed 0 "dropped.png never optimised"
fi

# The background validation CORRECTS a wrong provisional accept: a .txt hover highlights
# at once (types only) and loses the highlight once the real read lands (J05's behaviour).
dbg "drop-hover $C3/notes.txt"
C3_TXT=$(dump_latency)
dump_now
C3_THL1=$(zone_field highlighted)
sleep 3   # the 2 s validation read lands
dump_now
C3_THL2=$(zone_field highlighted)
check C3-txt-hover-corrected $(( $(fast "$C3_TXT") && C3_THL1 == 1 && C3_THL2 == 0 )) \
  ".txt hover: dump ${C3_TXT}s, highlighted $C3_THL1 -> $C3_THL2 after the background validation (need fast/1/0)"
dbg drop-exit
dbg drag-up
sleep 0.3
stop_app_checked C3-stop

# ================================================================ C3b: the correction releases the mouse-up (J14 r2)
# The provisional acceptance sets dropInProgress; the background validation's correction
# must set it from the VALIDATED result too — otherwise a plain mouse-up after hovering a
# non-PNG/PDF file no longer hides the zone (it lingered until the 2 s safety net; J05's
# D11). No slow hook here: the correction lands within ~tens of ms and the fresh
# drag-moved keeps the safety net ≥ 2 s away, so the drag-up is the ONLY thing that can
# hide the zone — the check cannot pass through the net.

C3B=$S/c3b
rm -rf "$C3B"; mkdir -p "$C3B/out"
OPT=$C3B/out; TAG=c3b
cp "$REF" "$C3B/hover.png"; chmod u+w "$C3B/hover.png"
printf 'not a picture' > "$C3B/notes.txt"
start_app
if wait_started 15; then check C3b-start 1 "app started (no slow hook — the correction lands at once)"; else check C3b-start 0 "app did not start"; fi
"$PBWRITE" "$DRAGPB" "file=$C3B/hover.png"
dbg drag-moved
wait_for "zone shown" 10   # a fresh drag event: the safety net is ≥ 2 s away
dbg "drop-hover $C3B/notes.txt"   # new pasteboard → no snapshot → provisional accept
C3B_CORRECTED=0
for i in {1..20}; do
  dump_now
  [[ $(zone_field highlighted) == 0 ]] && { C3B_CORRECTED=1; break; }
  sleep 0.1
done
check C3b-correction-lands $(( C3B_CORRECTED )) \
  "the .txt hover's provisional highlight was corrected off main (highlighted=$(zone_field highlighted))"
dump_now
C3B_VISIBLE=$(zone_field visible)
C3B_MOUSEUP0=$(grep -c 'zone hidden (mouse-up)' "$LOG")
dbg drag-up
C3B_T0=$EPOCHREALTIME
C3B_HIDDEN=0
for i in {1..20}; do   # ≤ ~1.6 s: well under the 2 s safety net
  dbg dump
  sleep 0.05
  ZONE=$(grep -E 'Z zone visible=' "$LOG" | tail -1 | sed -E 's/^[0-9-]+T[0-9:]+Z //')
  [[ $(zone_field visible) == 0 ]] && { C3B_HIDDEN=1; break; }
done
C3B_ELAPSED=$(awk -v a="$C3B_T0" -v b="$EPOCHREALTIME" 'BEGIN{ printf "%.2f", b - a }')
C3B_LAST=$(zone_field visible)
C3B_MOUSEUP=$(grep -c 'zone hidden (mouse-up)' "$LOG")
C3B_FAST=0; awk -v t="$C3B_ELAPSED" 'BEGIN{ exit (t <= 0.5) ? 0 : 1 }' && C3B_FAST=1
check C3b-mouseup-hides $(( C3B_VISIBLE == 1 && C3B_HIDDEN && C3B_FAST && C3B_MOUSEUP > C3B_MOUSEUP0 )) \
  "drag-up after the corrected .txt hover: visible $C3B_VISIBLE -> $C3B_LAST in ${C3B_ELAPSED}s (need 1 -> 0 ≤ 0.5 s, 'zone hidden (mouse-up)' logged: $(( C3B_MOUSEUP > C3B_MOUSEUP0 )))"
stop_app_checked C3b-stop

# ================================================================ C4: combined PDF warnings (audit C04)

C4=$S/c4
rm -rf "$C4"; mkdir -p "$C4/tools"
python3 -I - "$C4" <<'PY'
import sys, zlib
from pathlib import Path
root = Path(sys.argv[1])
def pdf(path, pages):
    objs = [b'<< /Type /Catalog /Pages 2 0 R >>',
            ('<< /Type /Pages /Kids [' + ' '.join(str(3+i*2) + ' 0 R' for i in range(len(pages)))
             + '] /Count ' + str(len(pages)) + ' >>').encode()]
    for i, (content, box) in enumerate(pages):
        stream = zlib.compress(content)
        objs += [('<< /Type /Page /Parent 2 0 R /MediaBox [' + box + '] /Resources << >> /Contents '
                  + str(4+i*2) + ' 0 R >>').encode(),
                 b'<< /Filter /FlateDecode /Length ' + str(len(stream)).encode()
                 + b' >>\nstream\n' + stream + b'\nendstream']
    data = b'%PDF-1.4\n'; offsets = [0]
    for i, obj in enumerate(objs, 1):
        offsets.append(len(data)); data += str(i).encode() + b' 0 obj\n' + obj + b'\nendobj\n'
    start = len(data); data += b'xref\n0 ' + str(len(objs)+1).encode() + b'\n0000000000 65535 f \n'
    for off in offsets[1:]: data += ('%010d 00000 n \n' % off).encode()
    data += (b'trailer\n<< /Size ' + str(len(objs)+1).encode() + b' /Root 1 0 R >>\nstartxref\n'
             + str(start).encode() + b'\n%%EOF\n')
    path.write_bytes(data)
# The auditor's mixed fixture: page 1 has ink, page 2 a zero-size MediaBox (unrenderable).
# The padded original "compresses" to the much smaller candidate, whose page 1 lost its ink.
pdf(root/'mixed-src.pdf', [(b'0 g 50 50 400 600 re f\n', '0 0 612 792'), (b'', '0 0 0 0')])
(root/'mixed-src.pdf').write_bytes((root/'mixed-src.pdf').read_bytes()
                                  + b'\n%' + b'x' * 80000 + b'\n')
pdf(root/'mixed-cand.pdf', [(b'', '0 0 612 792'), (b'', '0 0 0 0')])
pdf(root/'ink-src.pdf', [(b'0 g 50 50 400 600 re f\n', '0 0 612 792')])
(root/'ink-src.pdf').write_bytes((root/'ink-src.pdf').read_bytes()
                                + b'\n%' + b'x' * 80000 + b'\n')
pdf(root/'blank.pdf', [(b'', '0 0 612 792')])
PY
mk_fake_gs_cand() {  # mk_fake_gs_cand <candidate> — a fake gs that copies it to -o
  { printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do\n  if [ "$1" = -o ]; then shift; /bin/cp "'
    printf '%s' "$1"
    printf '" "$1"; exit $?; fi\n  shift\ndone\nexit 1\n'; } > "$C4/tools/gs"
  chmod +x "$C4/tools/gs"
}

# Sanity: the render-check child itself sees BOTH conditions.
run_bounded 15 "$APP_BIN" --render-check "$C4/mixed-src.pdf" "$C4/mixed-cand.pdf"
C4_CHILD=$RUN_STDOUT
C4_CHILD_OK=0
[[ $RUN_RC == 0 && "$C4_CHILD" == *"flagged=1"* && "$C4_CHILD" == *"unchecked=2"* ]] && C4_CHILD_OK=1
check C4-child-sees-both $C4_CHILD_OK "render-check child: $C4_CHILD"

# The pipeline must carry BOTH lists to stdout, log and copy.
mk_fake_gs_cand "$C4/mixed-cand.pdf"
run_bounded 25 "$APP_BIN" --compress-pdf "$C4/mixed-src.pdf" --tools-dir "$C4/tools" \
  --pdf-dir "$C4/out" --cache-dir "$S/cache-c4" --log "$LOG" --pasteboard "$PBNAME" \
  --drag-pasteboard "$DRAGPB" --debug-no-drag-monitor --gs-timeout 30
C4_OUTLINE=$RUN_STDOUT
C4_COPY=0; [[ -f "$C4/out/mixed-src.pdf" ]] && C4_COPY=1
C4_TAG=0; tagged "$C4/out/mixed-src.pdf" && C4_TAG=1
C4_BOTH=0
[[ "$C4_OUTLINE" == *"Check pages 1"* && "$C4_OUTLINE" == *"not checked: pages 2"* ]] && C4_BOTH=1
check C4-both-lists-stdout $(( RUN_RC == 0 && C4_BOTH && C4_COPY && C4_TAG )) \
  "stdout carries BOTH lists: $C4_OUTLINE (copy=$C4_COPY tagged=$C4_TAG)"
check C4-both-lists-log $(( $(grep -cF "warning pages=1 unchecked pages=2" "$LOG") >= 1 )) \
  "log line: $(grep -F "warning pages=1 unchecked" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"

# ================================================================ C5: the real error cause (audit C05)

C5=$S/c5
rm -rf "$C5"; mkdir -p "$C5/out-png" "$C5/out-pdf" "$C5/cache"
cp "$REF" "$C5/source.png"; chmod u+w "$C5/source.png"
cp "$C4/ink-src.pdf" "$C5/source.pdf"
C5_PNG_SHA=$(sha "$C5/source.png"); C5_PDF_SHA=$(sha "$C5/source.pdf")
mk_fake_gs_cand "$C4/blank.pdf"   # much smaller than the padded source → publish attempted

chmod 0555 "$C5/out-png"
run_bounded 15 "$APP_BIN" --optimise-copy "$C5/source.png" --optimized-dir "$C5/out-png" \
  --cache-dir "$S/cache-c5" --log "$LOG" --pasteboard "$PBNAME" --drag-pasteboard "$DRAGPB" \
  --debug-no-drag-monitor
C5P_RC=$RUN_RC; C5P_ERR=$RUN_STDERR
chmod 0555 "$C5/out-pdf"
run_bounded 25 "$APP_BIN" --compress-pdf "$C5/source.pdf" --tools-dir "$C4/tools" \
  --pdf-dir "$C5/out-pdf" --cache-dir "$S/cache-c5" --log "$LOG" --pasteboard "$PBNAME" \
  --drag-pasteboard "$DRAGPB" --debug-no-drag-monitor --gs-timeout 30
C5F_RC=$RUN_RC; C5F_ERR=$RUN_STDERR
chmod 0755 "$C5/out-png" "$C5/out-pdf"   # restore, whatever happened

C5P_PERM=0; [[ "$C5P_ERR" == *"cannot write into $C5/out-png: Permission denied"* ]] && C5P_PERM=1
C5P_LEFT=$(ls -A "$C5/out-png" | wc -l | tr -d ' ')
C5P_SAME=0; [[ $(sha "$C5/source.png") == "$C5_PNG_SHA" ]] && C5P_SAME=1
check C5-png-permission-denied $(( C5P_RC == 1 && C5P_PERM && C5P_LEFT == 0 && C5P_SAME )) \
  "PNG, 0555 output: rc=$C5P_RC, stderr '$C5P_ERR' (need Permission denied, not 'No such file or directory'), $C5P_LEFT file(s) left, source unchanged=$C5P_SAME"
check C5-png-log $(( $(grep -cF "error $C5/source.png: cannot write into $C5/out-png: Permission denied" "$LOG") >= 1 )) \
  "log line: $(grep -F "error $C5/source.png: cannot write into" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"
C5F_PERM=0; [[ "$C5F_ERR" == *"cannot write into $C5/out-pdf: Permission denied"* ]] && C5F_PERM=1
C5F_LEFT=$(ls -A "$C5/out-pdf" | wc -l | tr -d ' ')
C5F_SAME=0; [[ $(sha "$C5/source.pdf") == "$C5_PDF_SHA" ]] && C5F_SAME=1
check C5-pdf-permission-denied $(( C5F_RC == 1 && C5F_PERM && C5F_LEFT == 0 && C5F_SAME )) \
  "PDF, 0555 output: rc=$C5F_RC, stderr '$C5F_ERR', $C5F_LEFT file(s) left, source unchanged=$C5F_SAME"
check C5-pdf-log $(( $(grep -cF "error $C5/source.pdf: cannot write into $C5/out-pdf: Permission denied" "$LOG") >= 1 )) \
  "log line: $(grep -F "error $C5/source.pdf: cannot write into" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"

# ================================================================ C6: ignored-drag lines are debug-only

# Runtime half ran in C2 (--debug-commands on → the line appears). Source half: every
# "drag ignored (…)" write goes through DragMonitor.logIgnoredDrag, which is gated on
# config.debugCommands — no direct Log.write("drag ignored …") may remain.
C6_DIRECT=$(grep -c 'Log\.write("drag ignored' "$ROOT/Sources/DropZone.swift")
C6_GATED=$(grep -c 'logIgnoredDrag(' "$ROOT/Sources/DropZone.swift")
check C6-source-gated $(( C6_DIRECT == 1 && C6_GATED >= 3 )) \
  "source: $C6_DIRECT direct 'drag ignored' write(s) (need exactly 1 — the logIgnoredDrag funnel itself, behind the config.debugCommands guard), $C6_GATED logIgnoredDrag occurrence(s) (need ≥ 3: def + calls)"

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

BAD_CACHES=$(grep 'started LitDoc' "$LOG" | grep -vc 'cache=/tmp/cloppy-J14' || true)
check Z-scratch-caches $(( BAD_CACHES == 0 )) \
  "$BAD_CACHES instance(s) ran outside the scratch cache ($S) — the real cache was never used"
check Z-no-drag-monitor $(( $(count_log "drag monitor started (pasteboard=drag)") == 0 )) \
  "$(count_log 'drag monitor started (pasteboard=drag)') real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"

LEFT=0; LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    LEFT=$(( LEFT + 1 ))
    LEFT_DETAIL="$LEFT_DETAIL $pid"
  fi
done
check Z-nothing-running $(( LEFT == 0 )) "every instance this test started has exited (still running:${LEFT_DETAIL:- none})"
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
STDERR_BAD=$(grep -vc '^sandbox_extension_' "$S/app-stderr.log" || true)
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_BAD == 0 )) \
  "app-mode instances wrote $STDOUT_LEFT bytes to stdout; $STDERR_BAD unexpected stderr line(s)"
BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
check Z-log-format $(( BADLINES == 0 )) "$BADLINES malformed log line(s) (every line: ISO-8601 UTC prefix)"
TMP_LEFT=$(find "$S" -name '.cloppy-*.tmp' -o -name '.settings.json.tmp-*' 2>/dev/null | wc -l | tr -d ' ')
check Z-no-temp-left $(( TMP_LEFT == 0 )) "$TMP_LEFT temp file(s) left behind in the scratch tree"

# ---------------------------------------------------------------- summary

print ""
print "J14: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
