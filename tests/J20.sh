#!/bin/zsh
# J20 — the promise-failure fix + the installer's hand-started-copy stop (job J20). Scratch
# folder /tmp/cloppy-J20 only; the named pasteboards com.lez.litdoc.test-J20 (results) and
# com.lez.litdoc.test-J20-drag (the drag source) keep everything off the real clipboard and
# the REAL drag pasteboard. Every app instance runs --debug-no-drag-monitor
# --debug-no-activate in command-line mode (--optimized-dir, no --watch) with its own cache
# dir under the scratch folder, so the REAL settings.json, the REAL cache and the REAL
# LitDoc (LaunchAgent com.lez.litdoc) stay untouched: its pid is recorded read-only at the
# start (launchctl print + ps) and verified at the end, together with the real settings.json
# sha256 and the LitDocBk listing. The installer checks run under a fake HOME with a
# launchctl shim that only logs (the J10/J17 pattern) — no real launchctl/launchd is ever
# invoked, and every process the suite signals is one it started itself under /tmp paths.
# Checks:
#   O1  a reader outcome of error + bogus URL (the 2026-10-21 live shape) → ONE
#       "promise failed: <domain> <code>: <desc>" line, the URL IGNORED, the dragged data
#       used as the fallback, the result optimised and published (clipboard: bytes + URL +
#       marker); no "promise received" success line anywhere in the run
#   O2  error + no data in the drag → the error card names a NON-EMPTY name, the log line
#       says "the promise failed and the drag carried no data", nothing written, no
#       clipboard write
#   O3  a success URL outside the receive folder → refused with a "promise failed:" line,
#       the data fallback used, the result published
#   O4  an EMPTY promised name + data → the sanitised fallback name ("Dragged image <date>
#       at <time>.png"), published under that name
#   O5  an empty promised name + error + no data → the error card and log NEVER show an
#       empty name (the fallback name instead)
#   D1  the drop diagnostics: a promise drag with no readable receiver logs so (test
#       drags have none — a real drag logs its receivers' fileTypes/fileNames/destination)
#   I1  a scratch install whose INSTALLED binary is then started BY HAND (no launchd):
#       running install.sh again prints the pid, stops it (SIGTERM, "stopped (signal 15)"),
#       and the new agent is bootstrapped (shim)
#   I1b the own-uid filter: with a test-only override of the expected uid (honoured ONLY
#       in a test layout), the same hand-started copy is neither listed nor signalled
#   I2  a process running a DIFFERENT path with the same name (the repo build binary) is
#       NOT touched by the install
#   I3  --print lists what it would stop (the pid) and stops nothing; no launchctl call
#   Z   hygiene: the real agent/process/settings/LitDocBk unchanged, nothing left running,
#       no real drag-monitor line, general pasteboard untouched, log format, fixtures
# Re-runnable: wipes the scratch folder at the start.

set -u

ROOT=${0:A:h:h}   # …/tests/J20.sh → repository root (build.sh, Sources/, build/, install.sh)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J20
PBNAME=com.lez.litdoc.test-J20
DRAGPB=com.lez.litdoc.test-J20-drag
LOG=$S/litdoc.log
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_BIN="/Users/lez/Library/Application Support/LitDoc/LitDoc.app/Contents/MacOS/LitDoc"
REAL_SETTINGS="/Users/lez/Library/Application Support/LitDoc/settings.json"
REAL_BK="/Users/lez/Documents/LitDocBk"

PASS=0
FAIL=0
APP_PID=
typeset -a APP_PIDS    # every instance THIS test started (incl. the hand-started ones)

check() {  # check <id> <ok(0/1)> <detail with numbers>
  if (( $2 )); then
    print "PASS $1 — $3"
    PASS=$(( PASS + 1 ))
  else
    print "FAIL $1 — $3"
    FAIL=$(( FAIL + 1 ))
  fi
}

count_log() { grep -cF -- "$1" "$LOG" }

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

wait_for_count() {  # wait_for_count <fixed string> <want> [timeout]
  local pattern=$1 want=$2 timeout=${3:-10} waited=0
  while (( waited < timeout )); do
    (( $(grep -cF -- "$pattern" "$LOG") >= want )) && return 0
    sleep 0.25
    waited=$(( waited + 0.25 ))
  done
  (( $(grep -cF -- "$pattern" "$LOG") >= want ))
}

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

# The installed app may ALSO be running as a plain process (a hand-started copy holds the
# single-instance lock — J16's reopen design). Record its pid read-only; it must be
# unchanged at the end (this suite never matches it: every stop below names a /tmp path).
hand_pid_of() {  # hand_pid_of <absolute executable path>
  local line pid uid comm
  while IFS= read -r line; do
    [[ -z $line ]] && continue
    read -r pid uid comm <<< "$line"
    [[ $comm == "$1" ]] && { print -r -- "$pid"; return 0; }
  done < <(ps -axo pid=,uid=,comm= 2>/dev/null | awk -v uid="$(id -u)" '$2 == uid')
  return 0
}

pbfield() { print -r -- "$1" | sed -n "s/^$2=//p" | head -1 }
pbcc() { $PB "$1" | sed -n 's/^changecount=//p' }   # a named pasteboard's changeCount

# Any exit path stops every instance THIS test started — and every helper still holding the
# drag pasteboard (they stop themselves after --seconds; stop them by this suite's unique
# pasteboard name only).
cleanup_instances() {
  local pid
  for pid in ${APP_PIDS:-}; do kill -TERM $pid 2>/dev/null; done
  for pid in ${APP_PIDS:-}; do wait $pid 2>/dev/null; done
  local strays
  strays=$(pgrep -f 'litdoc\.test-J20-drag' 2>/dev/null)
  for pid in ${=strays:-}; do kill -TERM $pid 2>/dev/null; done
}
trap cleanup_instances EXIT

STARTED_AT_COUNT=0
start_app() {  # start_app [extra args…] — every path under $S, drops only, own pasteboards
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  "$APP_BIN" --cache-dir "$S/cache" --log "$LOG" \
    --pasteboard "$PBNAME" --rescan-interval 5 --debug-commands \
    --debug-dry-open --debug-no-drag-monitor --debug-no-activate \
    --drag-pasteboard "$DRAGPB" "$@" \
    >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
  APP_PID=$!
  APP_PIDS+=($APP_PID)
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

# ---------------------------------------------------------------- dump helpers (like J05/J19)

dump_now() {
  local before after waited=0
  before=$(grep -cE '^[0-9-]+T[0-9:]+Z zone visible=' "$LOG")
  "$S/postdebug" dump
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

card_line() { print -r -- "$DUMP" | grep -F "card $1 kind=" }
card_field() { print -r -- "$(card_line $1)" | sed -E "s/.* $2=([^ ]+).*/\1/" }
card_status() { print -r -- "$(card_line $1)" | sed -nE 's/^.* status="(.*)" frame=.*/\1/p' }
card_file()   { print -r -- "$(card_line $1)" | sed -E 's/^card [0-9]+ kind=[^ ]+ file=(.*) status=.*/\1/' }
dump_count() { print -r -- "$DUMP" | sed -nE 's/^cards ([0-9]+)$/\1/p' }

# The drag-source helper (built from tests/helpers/promisesrc.swift).
HELPER=$S/promisesrc
helper_put() {  # helper_put <record-file> <args…> — starts the helper in the background
  local record=$1; shift
  rm -f "$record" "$S/stop-helper"
  "$HELPER" put "$DRAGPB" "$@" --record "$record" --stop-file "$S/stop-helper" --seconds 40 \
    > "$record.out" 2>&1 &
  HELPER_PIDS+=($!)
  sleep 1   # the items must be on the pasteboard before the drag is simulated
}
helper_stop() {
  touch "$S/stop-helper"
  local pid
  for pid in "${HELPER_PIDS[@]:-}"; do wait $pid 2>/dev/null; done
  HELPER_PIDS=()
}
typeset -a HELPER_PIDS

# ---------------------------------------------------------------- setup

# The REAL agent (read-only; a change is a failure, a quit agent staying quit is not) and a
# possible hand-started copy of the installed binary — plus the real settings.json and the
# LitDocBk listing for the end-of-run comparison.
REAL_AGENT_PID=$(agent_pid_of "$REAL_LABEL")
REAL_HAND_PID=$(hand_pid_of "$REAL_BIN")
REAL_SETTINGS_SHA=; [[ -f $REAL_SETTINGS ]] && REAL_SETTINGS_SHA=$(sha "$REAL_SETTINGS")
real_listing() { ls -la "$1" 2>/dev/null | awk '{print $1, $5, $9}' | sort | shasum -a 256 | awk '{print $1}' }
REAL_BK_LISTING=$(real_listing "$REAL_BK")
if [[ -n $REAL_AGENT_PID ]]; then
  print "info: real agent com.lez.litdoc pid=$REAL_AGENT_PID (must be unchanged at the end)"
else
  print "info: real agent com.lez.litdoc not running (its state must be unchanged at the end)"
fi
print "info: hand-started installed LitDoc: pid=${REAL_HAND_PID:-none} (must be unchanged at the end)"

# Leftovers from an aborted earlier run answer the same debug channel / hold the same
# pasteboard name — stop them first (this suite's unique names only).
STRAGGLERS=$(pgrep -f 'com\.lez\.litdoc\.test-J20' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover J20 instance(s)/helper(s): ${(f)STRAGGLERS}"
  for pid in ${(f)STRAGGLERS}; do kill -TERM $pid 2>/dev/null; done
  sleep 1
fi

rm -rf "$S"
mkdir -p "$S/drop" "$S/cache" "$S/rec"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
for tool in postdebug pbdump; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PB="$S/pbdump"
swiftc -O -swift-version 5 -o "$HELPER" "$ROOT/tests/helpers/promisesrc.swift" 2> "$S/helper-build.err" \
  || { print "FAIL setup — promisesrc build failed"; cat "$S/helper-build.err"; exit 1 }

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)   # 486642-byte reference
[[ -f $REF ]] || { print "FAIL setup — fixture missing: $REF"; exit 1 }
cp -- "$REF" "$S/drop/o1.png"
chmod u+w "$S/drop/o1.png"

OPT=$S/opt
PDFF=$S/pdfout
GENERAL0=$($PB --general-changecount)

# ================================================================ run 1: the reader-outcome logic

start_app --optimized-dir "$OPT" --pdf-dir "$PDFF" --debug-promise-timeout 3
wait_started 15 || { check S1 0 "app did not start"; print "J20: $PASS passed, $FAIL failed (aborted)"; exit 1 }
check S1 1 "app started (--debug-no-drag-monitor --debug-no-activate, named pasteboards, drops only)"

# ---------------------------------------------------------------- O1 error + bogus URL (the live shape)

helper_put "$S/rec/o1.txt" safari --name "Failed promise.png" --png "$S/drop/o1.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-outcome error-url
wait_for "debug: the next promise-drop's reader outcome is 'error-url'" 5
check O1-hook-armed $(( $? == 0 )) \
  "log: $(grep -F "reader outcome is 'error-url'" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
O1_CC0=$(pbcc "$PBNAME")
"$S/postdebug" promise-drop
if wait_for "promise failed: com.lez.litdoc.debug 1:" 10; then
  check O1-error-wins 1 "the reader's ERROR wins over its URL: $(grep -F 'promise failed: com.lez.litdoc.debug 1:' "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-100)"
else
  check O1-error-wins 0 "no 'promise failed:' line for the error+URL outcome"
fi
wait_for "debug: promise outcome 'error-url' fed to 1 promise item(s)" 5
check O1-seeded $(( $? == 0 )) "the outcome was fed to the promise item"
O1_LINE=$(grep -F 'promise failed: com.lez.litdoc.debug 1:' "$LOG" | tail -1)
O1_REDACT=0
[[ $(print -r -- "$O1_LINE" | grep -c 'secret') == 0 && $(print -r -- "$O1_LINE" | grep -c 'tracking') == 0 ]] && O1_REDACT=1
check O1-redacted $O1_REDACT \
  "the failure line carries no path and no web address: $(print -r -- "$O1_LINE" | sed 's/^[^ ]* //' | cut -c1-110)"
if wait_for "promise fell back to dragged data" 15; then
  check O1-fallback 1 "the item's own data was used: $(grep -F 'promise fell back to dragged data' "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"
else
  check O1-fallback 0 "no fallback line after the failed promise"
fi
if wait_for "optimised $OPT/Failed promise.png " 25; then
  check O1-published 1 "the fallback data was optimised into $OPT/Failed promise.png"
else
  check O1-published 0 "no optimised line for $OPT/Failed promise.png"
fi
sleep 0.8   # the clipboard write hops to the main thread just after the result line
PB1=$($PB "$PBNAME")
O1_PB=0
[[ $(pbfield "$PB1" items) == 1 \
   && $(pbfield "$PB1" item0-string) == "$OPT/Failed promise.png" \
   && $(pbfield "$PB1" item0-png-sha256) == $(sha "$OPT/Failed promise.png") \
   && $(pbfield "$PB1" item0-marker) == true ]] && O1_PB=1
check O1-clipboard $O1_PB "the clipboard holds exactly the copy (path + bytes + marker): $(pbfield "$PB1" item0-string)"
check O1-one-write $(( $(pbcc "$PBNAME") == O1_CC0 + 1 )) "changeCount $O1_CC0 -> $(pbcc "$PBNAME") (need +1 exactly)"
helper_stop

# ---------------------------------------------------------------- O2 error + no data → the error card

O2_CC0=$(pbcc "$PBNAME")
helper_put "$S/rec/o2.txt" safari --nodata --name "No data.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-outcome error
"$S/postdebug" promise-drop
wait_for_count "promise failed: com.lez.litdoc.debug 1:" 2 10
if wait_for "error No data.png: could not receive the file from the other app" 15; then
  check O2-error-line 1 "log: $(grep -F 'error No data.png' "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-120)"
else
  check O2-error-line 0 "no error line for No data.png"
fi
O2_REASON=0
grep -qF 'error No data.png: could not receive the file from the other app (the promise failed and the drag carried no data)' "$LOG" && O2_REASON=1
check O2-reason $O2_REASON "the reason names the failed promise, not a timeout"
sleep 0.8
dump_now
O2_CARD=0
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  if [[ $(card_file $i) == "No data.png" ]]; then
    [[ $(card_field $i kind) == error && $(card_status $i) == "Could not receive the file from the other app" ]] && O2_CARD=1
    break
  fi
done
check O2-error-card $O2_CARD "error card 'Could not receive the file from the other app' naming No data.png"
check O2-nothing-written $(( $(ls "$OPT" | grep -c '^No data') == 0 && $(pbcc "$PBNAME") == O2_CC0 )) \
  "nothing written, no clipboard write (No data* copies: $(ls "$OPT" | grep -c '^No data'))"
helper_stop

# ---------------------------------------------------------------- O3 a success URL outside the folder

helper_put "$S/rec/o3.txt" safari --name "Outside.png" --png "$S/drop/o1.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-outcome url-outside
"$S/postdebug" promise-drop
if wait_for "promise failed: the reader returned a URL outside the receive folder" 10; then
  check O3-outside-refused 1 "a reader URL outside the receive folder is refused: $(grep -F 'promise failed: the reader returned' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check O3-outside-refused 0 "no refusal line for the outside URL"
fi
if wait_for "optimised $OPT/Outside.png " 25; then
  check O3-fallback-published 1 "the data fallback was used after the refusal ($OPT/Outside.png)"
else
  check O3-fallback-published 0 "no optimised line for $OPT/Outside.png"
fi
helper_stop

# ---------------------------------------------------------------- O4 an EMPTY promised name + data

helper_put "$S/rec/o4.txt" safari --name "" --png "$S/drop/o1.png"
"$S/postdebug" drag-moved
sleep 0.6
O4_BEFORE=$(grep -cF 'promise fell back to dragged data' "$LOG")
"$S/postdebug" promise-drop
O4_NAME=
if wait_for_count "promise fell back to dragged data" $(( O4_BEFORE + 1 )) 15; then
  O4_NAME=$(grep -F 'promise fell back to dragged data' "$LOG" | tail -1 | sed 's|^.*dragged data .*/||')
  check O4-fallback-name $(( $(print -r -- "$O4_NAME" | grep -cE '^Dragged image .+\.png$') == 1 )) \
    "an empty promised name becomes the fallback name: '$O4_NAME'"
else
  check O4-fallback-name 0 "no fallback line for this drop within 15 s"
fi
if [[ -n $O4_NAME ]] && wait_for "optimised $OPT/$O4_NAME " 25; then
  check O4-published 1 "published under the fallback name: $OPT/$O4_NAME"
else
  check O4-published 0 "no optimised line for the fallback name"
fi
helper_stop

# ---------------------------------------------------------------- O5 empty name + error + no data

helper_put "$S/rec/o5.txt" safari --nodata --name ""
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-outcome error
O5_BEFORE=$(grep -cF 'could not receive the file from the other app' "$LOG")
"$S/postdebug" promise-drop
wait_for_count "promise failed: com.lez.litdoc.debug 1:" 3 10
O5_LINE=
for i in {1..40}; do
  (( $(grep -cF 'could not receive the file from the other app' "$LOG") > O5_BEFORE )) || { sleep 0.25; continue; }
  O5_LINE=$(grep -E 'error [^ ].*: could not receive the file from the other app' "$LOG" | tail -1)
  [[ -n $O5_LINE ]] && break
  sleep 0.25
done
O5_OK=0
[[ -n $O5_LINE ]] && [[ $(print -r -- "$O5_LINE" | grep -cE 'error Dragged image .+\.png: could not receive') == 1 ]] && O5_OK=1
check O5-nonempty-name $O5_OK \
  "the error line NEVER shows an empty name: $(print -r -- "$O5_LINE" | sed 's/^[^ ]* //' | cut -c1-110)"
sleep 0.8
dump_now
O5_CARD=0
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  if [[ $(card_field $i kind) == error ]]; then
    [[ -n $(card_file $i) ]] && O5_CARD=1
    break
  fi
done
check O5-error-card $O5_CARD "the error card's file is non-empty: '$(card_file 0)'"
helper_stop

# D1: the drop diagnostics — a promise drop that cannot start a real receive (test drags)
# says so explicitly; a real drop additionally logs each receiver's fileTypes/fileNames and
# the destination next to the receive call itself (checked by code review: no real drag
# can be driven headlessly).
check D1-no-real-session-line $(( $(count_log 'promise drop without a real drag session') >= 1 )) \
  "$(count_log 'promise drop without a real drag session') 'without a real drag session' line(s) (drop diagnostics present)"
# No fake success anywhere in this run: a failed promise never logs "promise received".
check O1-no-fake-success $(( $(count_log 'promise received') == 0 )) \
  "$(count_log 'promise received') 'promise received' line(s) in a run where every promise failed (need 0)"

stop_app_checked A-stop

# ================================================================ run 2: the installer

# One launchctl shim first on PATH — it only records its arguments (and whether the final
# plist is in place at call time). No real launchctl/launchd is ever invoked; every install
# below runs under its OWN fake HOME. The processes install.sh stops are instances THIS
# suite started from /tmp paths (never the real installed binary — its path never matches).
SHIMDIR=$S/shim
FAKEHOME=$S/fakehome
SHIMLOG=$S/shim.log
mkdir -p "$SHIMDIR" "$FAKEHOME/Library/LaunchAgents" "$FAKEHOME/Library/Caches" \
         "$FAKEHOME/Library/Logs" "$FAKEHOME/Library/Application Support" \
         "$FAKEHOME/Documents/ScreenShots" "$FAKEHOME/Documents/LitDocBk"
cat > "$SHIMDIR/launchctl" <<'SHIM'
#!/bin/zsh
# J20 launchctl shim — records the call plus whether the final plist exists yet; does nothing
print -r -- "launchctl $* plist=$([[ -e $J20_TEST_PLIST ]] && print yes || print no)" >> "$J20_SHIM_LOG"
exit 0
SHIM
chmod +x "$SHIMDIR/launchctl"
: > "$SHIMLOG"

run_install() {  # run_install <final plist path> <install.sh args…>
  local plist=$1; shift
  ( cd "$ROOT" && PATH="$SHIMDIR:$PATH" HOME="$FAKEHOME" \
      J20_SHIM_LOG="$SHIMLOG" J20_TEST_PLIST="$plist" ./install.sh "$@" )
}

LABELI=com.lez.litdoc.test-J20i
PREFIXI=$S/inst
WATCHI=$S/watch
mkdir -p "$WATCHI"

I1_INSTALL=$(run_install "$PREFIXI/$LABELI.plist" --label "$LABELI" --prefix "$PREFIXI" --watch "$WATCHI" \
             -- --cache-dir "$S/icache" --log "$LOG" --pasteboard "$PBNAME" \
             --debug-no-drag-monitor --rescan-interval 30 2>&1)
check I1-installed $(( $? == 0 && $(grep -c 'Installed and started' <<< "$I1_INSTALL") == 1 )) \
  "first test install: $(grep -E '^(  label|  app)' <<< "$I1_INSTALL" | tr '\n' ' ')"
[[ -x "$PREFIXI/LitDoc.app/Contents/MacOS/LitDoc" ]] \
  || { print "FAIL setup — installed binary missing"; exit 1; }

# I1: start the INSTALLED binary BY HAND (no launchd), then install again — install.sh must
# print the pid, stop it and still bootstrap the (shimmed) agent.
STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
"$PREFIXI/LitDoc.app/Contents/MacOS/LitDoc" --watch "$WATCHI" --cache-dir "$S/hcache" \
  --log "$LOG" --optimized-dir "$S/hopt" --pdf-dir "$S/hpdf" --settings-file "$S/hsettings.json" \
  --pasteboard "$PBNAME" --rescan-interval 30 --debug-no-drag-monitor --debug-no-activate \
  >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
HAND1=$!
APP_PIDS+=($HAND1)
for i in {1..60}; do
  (( $(grep -c 'started LitDoc' "$LOG") > STARTED_AT_COUNT )) && break
  sleep 0.25
done
check I1-hand-started $(( $(grep -c 'started LitDoc' "$LOG") > STARTED_AT_COUNT )) \
  "a copy of the installed binary runs by hand (pid $HAND1, no launchd)"
STOPPED_BEFORE=$(grep -c 'stopped (signal' "$LOG")
: > "$SHIMLOG"
I1_REINSTALL=$(run_install "$PREFIXI/$LABELI.plist" --label "$LABELI" --prefix "$PREFIXI" --watch "$WATCHI" \
               -- --cache-dir "$S/icache" --log "$LOG" --pasteboard "$PBNAME" \
               --debug-no-drag-monitor --rescan-interval 30 2>&1)
I1_RC=$?
check I1-stops-hand-started $(( I1_RC == 0 && $(grep -c "stopping a hand-started LitDoc: pid $HAND1" <<< "$I1_REINSTALL") == 1 )) \
  "install again (rc=$I1_RC): $(grep -F "stopping a hand-started" <<< "$I1_REINSTALL" | head -1)"
sleep 0.5
# Bounded wait: on code without the fix the install never stops it — the suite must
# still finish (and then clean up its own instance itself).
I1_GONE=0
for i in {1..20}; do
  kill -0 $HAND1 2>/dev/null || { I1_GONE=1; break; }
  sleep 0.25
done
STOPPED_AFTER=$(grep -c 'stopped (signal' "$LOG")
if (( ! I1_GONE )); then kill -TERM $HAND1 2>/dev/null; fi
wait $HAND1 2>/dev/null
check I1-pid-gone $I1_GONE "the hand-started pid $HAND1 is gone"
check I1-stopped-line $(( I1_GONE && STOPPED_AFTER > STOPPED_BEFORE )) \
  "it logged 'stopped (signal 15)' (LitDoc's own SIGTERM path; before=$STOPPED_BEFORE after=$STOPPED_AFTER)"
I1_BOOT=$(grep 'bootstrap' "$SHIMLOG" | head -1)
check I1-agent-bootstrapped $(( $(grep -c 'plist=yes' <<< "$I1_BOOT") == 1 )) \
  "the new agent was bootstrapped after the stop (shim: '$I1_BOOT')"

# I1b: the OWN-UID filter. install.sh must compare the process's uid against the invoking
# user's (never just read it): with a test-only override of that expected uid — honoured
# ONLY in a test layout — the very same hand-started copy (running as THIS user) must be
# neither listed nor signalled, and the install must still succeed. Proves the filter
# without needing a second user: a wrong-uid process is invisible to the stop.
STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
"$PREFIXI/LitDoc.app/Contents/MacOS/LitDoc" --watch "$WATCHI" --cache-dir "$S/hcache" \
  --log "$LOG" --optimized-dir "$S/hopt" --pdf-dir "$S/hpdf" --settings-file "$S/hsettings.json" \
  --pasteboard "$PBNAME" --rescan-interval 30 --debug-no-drag-monitor --debug-no-activate \
  >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
HAND1B=$!
APP_PIDS+=($HAND1B)
for i in {1..60}; do
  (( $(grep -c 'started LitDoc' "$LOG") > STARTED_AT_COUNT )) && break
  sleep 0.25
done
export LITDOC_J20_UID_OVERRIDE=424242   # a uid nobody here runs as — must not match
I1B_REINSTALL=$(run_install "$PREFIXI/$LABELI.plist" --label "$LABELI" --prefix "$PREFIXI" --watch "$WATCHI" \
                 -- --cache-dir "$S/icache" --log "$LOG" --pasteboard "$PBNAME" \
                 --debug-no-drag-monitor --rescan-interval 30 2>&1)
I1B_RC=$?
unset LITDOC_J20_UID_OVERRIDE
I1B_ALIVE=0; kill -0 $HAND1B 2>/dev/null && I1B_ALIVE=1
check I1b-other-uid-untouched \
  $(( I1B_RC == 0 && I1B_ALIVE && $(grep -c 'stopping a hand-started' <<< "$I1B_REINSTALL") == 0 )) \
  "with the expected uid overridden, the copy (pid $HAND1B) is neither listed nor signalled (alive=$I1B_ALIVE, rc=$I1B_RC)"
kill -TERM $HAND1B 2>/dev/null; wait $HAND1B 2>/dev/null

# I2: a process running a DIFFERENT path with the same name (the repo build binary) is
# untouched by the install.
STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
"$APP_BIN" --watch "$WATCHI" --cache-dir "$S/hcache2" \
  --log "$LOG" --optimized-dir "$S/hopt2" --pdf-dir "$S/hpdf2" --settings-file "$S/hsettings2.json" \
  --pasteboard "$PBNAME" --rescan-interval 30 --debug-no-drag-monitor --debug-no-activate \
  >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
OTHER=$!
APP_PIDS+=($OTHER)
for i in {1..60}; do
  (( $(grep -c 'started LitDoc' "$LOG") > STARTED_AT_COUNT )) && break
  sleep 0.25
done
: > "$SHIMLOG"
I2_REINSTALL=$(run_install "$PREFIXI/$LABELI.plist" --label "$LABELI" --prefix "$PREFIXI" --watch "$WATCHI" \
               -- --cache-dir "$S/icache" --log "$LOG" --pasteboard "$PBNAME" \
               --debug-no-drag-monitor --rescan-interval 30 2>&1)
I2_RC=$?
I2_ALIVE=0; kill -0 $OTHER 2>/dev/null && I2_ALIVE=1
check I2-different-path-untouched \
  $(( I2_RC == 0 && I2_ALIVE && $(grep -c "pid $OTHER" <<< "$I2_REINSTALL") == 0 )) \
  "the repo build binary (pid $OTHER, a different path) survived the install (alive=$I2_ALIVE, rc=$I2_RC)"
kill -TERM $OTHER 2>/dev/null; wait $OTHER 2>/dev/null

# I3: --print lists what it would stop and stops nothing.
STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
"$PREFIXI/LitDoc.app/Contents/MacOS/LitDoc" --watch "$WATCHI" --cache-dir "$S/hcache" \
  --log "$LOG" --optimized-dir "$S/hopt" --pdf-dir "$S/hpdf" --settings-file "$S/hsettings.json" \
  --pasteboard "$PBNAME" --rescan-interval 30 --debug-no-drag-monitor --debug-no-activate \
  >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
HAND3=$!
APP_PIDS+=($HAND3)
for i in {1..60}; do
  (( $(grep -c 'started LitDoc' "$LOG") > STARTED_AT_COUNT )) && break
  sleep 0.25
done
: > "$SHIMLOG"
I3_PRINT=$(run_install "$PREFIXI/$LABELI.plist" --label "$LABELI" --prefix "$PREFIXI" --watch "$WATCHI" \
           --print -- --cache-dir "$S/icache" --log "$LOG" --pasteboard "$PBNAME" \
           --debug-no-drag-monitor --rescan-interval 30 2>&1)
I3_RC=$?
I3_LISTED=0; grep -qF "would stop a hand-started LitDoc: pid $HAND3" <<< "$I3_PRINT" && I3_LISTED=1
I3_ALIVE=0; kill -0 $HAND3 2>/dev/null && I3_ALIVE=1
I3_SHIM_EMPTY=0; [[ ! -s $SHIMLOG ]] && I3_SHIM_EMPTY=1
check I3-print-lists $(( I3_RC == 0 && I3_LISTED )) \
  "--print (rc=$I3_RC) lists it: $(grep -F 'would stop' <<< "$I3_PRINT" | head -1)"
check I3-print-stops-nothing $(( I3_ALIVE && I3_SHIM_EMPTY )) \
  "--print stopped nothing (pid $HAND3 alive=$I3_ALIVE) and made no launchctl call (shim empty=$I3_SHIM_EMPTY)"
kill -TERM $HAND3 2>/dev/null; wait $HAND3 2>/dev/null

# ---------------------------------------------------------------- Z: hygiene

REAL_AGENT_AFTER=$(agent_pid_of "$REAL_LABEL")
if [[ -n $REAL_AGENT_PID ]]; then
  check Z-real-agent $(( REAL_AGENT_AFTER == REAL_AGENT_PID )) \
    "the real agent com.lez.litdoc still runs pid=$REAL_AGENT_PID (now: ${REAL_AGENT_AFTER:-gone})"
else
  check Z-real-agent-still-not-running $(( ${#REAL_AGENT_AFTER} == 0 )) \
    "the real agent com.lez.litdoc was not running before and still is not (now: ${REAL_AGENT_AFTER:-running})"
fi
REAL_HAND_AFTER=$(hand_pid_of "$REAL_BIN")
check Z-real-hand-process $(( REAL_HAND_AFTER == "$REAL_HAND_PID" )) \
  "the installed binary's hand-started process: ${REAL_HAND_PID:-none} -> ${REAL_HAND_AFTER:-none} (must be unchanged)"
Z_SETTINGS=0
if [[ -n $REAL_SETTINGS_SHA ]]; then
  [[ $(sha "$REAL_SETTINGS") == "$REAL_SETTINGS_SHA" ]] && Z_SETTINGS=1
  check Z-real-settings $Z_SETTINGS "the real settings.json sha256 unchanged (${REAL_SETTINGS_SHA:0:12}…)"
else
  check Z-real-settings-absent $(( ! -f $REAL_SETTINGS )) "the real settings.json stays absent"
fi
Z_BK=0; [[ $(real_listing "$REAL_BK") == "$REAL_BK_LISTING" ]] && Z_BK=1
check Z-real-litdocbk $Z_BK "the LitDocBk listing is unchanged"

LEFT=0; LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    LEFT=$(( LEFT + 1 ))
    LEFT_DETAIL="$LEFT_DETAIL $pid"
  fi
done
check Z-nothing-running $(( LEFT == 0 )) "every instance this test started has exited (still running:${LEFT_DETAIL:- none})"
HLEFT=$(pgrep -f 'litdoc\.test-J20-drag' 2>/dev/null | wc -l | tr -d ' ')
check Z-helpers-exited $(( HLEFT == 0 )) "$HLEFT helper process(es) still holding the drag pasteboard"
GENERAL1=$($PB --general-changecount)
check Z-general-untouched $(( GENERAL0 == GENERAL1 )) "general pasteboard changeCount unchanged ($GENERAL0)"
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "app instances wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr besides the pasteboard-server noise (should be none)"
BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
check Z-log-format $(( BADLINES == 0 )) "$BADLINES malformed log line(s) (every line: ISO-8601 UTC prefix)"
check Z-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)') real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"
WORK_LEFT=$(ls -A "$S/cache/work" 2>/dev/null | wc -l | tr -d ' ')
check Z-work-clean $(( WORK_LEFT == 0 )) "$WORK_LEFT files left in cache/work"
SCRATCH_OUTSIDE=$(find "$S" -name 'received-*' -maxdepth 4 2>/dev/null | wc -l | tr -d ' ')
check Z-no-received-left $(( SCRATCH_OUTSIDE == 0 )) "$SCRATCH_OUTSIDE received-… folder(s) anywhere under the scratch folder"

cd "$FIX"
if shasum -a 256 -c ../png-sha256.txt > "$S/z-fixtures.out" 2>&1; then
  check Z-fixtures $(( $(grep -c ': OK' "$S/z-fixtures.out") == 7 )) "all 7 fixture checksums OK"
else
  check Z-fixtures 0 "$(cat "$S/z-fixtures.out")"
fi
cd - >/dev/null

# ---------------------------------------------------------------- summary

print ""
print "J20: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
