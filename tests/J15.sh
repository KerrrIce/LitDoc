#!/bin/zsh
# J15 — a multi-file drop puts ALL its results on the clipboard together (PLAN.md §5.5/§5.7,
# DECISIONS #29; brief /tmp/cloppy-qc/briefs/J15.md; user 2026-10-17: "All results together",
# like ⌘C on several files in Finder). Scratch folder /tmp/cloppy-J15 only; the named
# pasteboards com.lez.litdoc.test-J15 (results) and com.lez.litdoc.test-J15-drag (the drag
# source) keep everything off the real clipboard and the REAL drag pasteboard. Every
# instance runs --debug-no-drag-monitor and either command-line mode
# (--watch/--optimized-dir/--pdf-dir) or its own --settings-file under /tmp, so the REAL
# settings.json is never touched. The REAL LitDoc (LaunchAgent com.lez.litdoc since the
# 2026-10-19 install) stays untouched: its pid is recorded read-only at the start and
# verified at the end; the retired com.lez.cloppy agent must stay unloaded (checked too).
# The test PDF (TNG.pdf) is copied READ-ONLY from the configured fixture directory (notes/pdf-research.md) and
# its sha256 verified unchanged at the end. Cards really appear on the user's screen while this runs;
# nothing is ever opened or shared (--debug-dry-open throughout). Drop paths are space-free
# copies — the debug command channel splits on spaces.
# Checks:
#   M1  a 4-file drop (3 different PNGs + TNG.pdf), --debug-slow-tools 1 so the batch runs
#       long enough to sample: the pasteboard's changeCount advances EXACTLY ONCE — never
#       before the batch line `clipboard: 4 results of a 4-file drop`; afterwards it holds
#       exactly 4 items in DROP ORDER with today's exact types (PNG: png+file-url+path+
#       marker naming the published copy, whose bytes match the item's PNG data; PDF: file
#       item), and every published copy carries the marker xattr "true"
#   M2  one member fails (a corrupt PNG > 50 KB) → 3 items, none for the failed one, the
#       changeCount still advances exactly once ("3 results of a 4-file drop")
#   M3  every member fails (two corrupt PNGs) → changeCount UNCHANGED, no clipboard line
#   M4  a single-file drop → today's behaviour: one item written when the file is done, no
#       batch line
#   M5  "Copy results to the clipboard" off (settings clipboard off) → a 2-file drop writes
#       its copies and cards but NOTHING to the pasteboard
#   M6  a member already marked by LitDoc (skipped) → left out; one survivor → that single
#       item, "1 results of a 2-file drop"
#   M7  the batch waits for its slowest member: a fake gs sleeping 5 s then failing — the
#       two PNGs finish first, the changeCount stays frozen until the PDF's error lands
#       (~5 s after the drop), then ONE write ("2 results of a 3-file drop")
# Re-runnable: wipes the scratch folder at the start.

set -u
zmodload zsh/datetime   # EPOCHREALTIME for M7's timing

ROOT=${0:A:h:h}   # …/tests/J15.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J15
PBNAME=com.lez.litdoc.test-J15
DRAGPB=com.lez.litdoc.test-J15-drag
LOG=$S/litdoc.log
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded
ACAD_TNG="${LITDOC_PDF_FIXTURES:-/tmp/cloppy-fixtures/pdf}/tng.pdf"
[[ -f $ACAD_TNG ]] || { print -u2 "FAIL setup — test PDF missing: $ACAD_TNG (see notes/pdf-research.md)"; exit 1 }

PASS=0
FAIL=0
APP_PID=
typeset -a APP_PIDS    # every instance THIS test started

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

pbfield() { print -r -- "$1" | sed -n "s/^$2=//p" | head -1 }
pbcc() { $PB "$1" | sed -n 's/^changecount=//p' }   # a named pasteboard's changeCount

# Any exit path stops every instance THIS test started (J05's rule: an orphaned instance
# would keep answering the same debug channel after the script is gone).
cleanup_instances() {
  local pid
  for pid in ${APP_PIDS:-}; do kill -TERM $pid 2>/dev/null; done
  for pid in ${APP_PIDS:-}; do wait $pid 2>/dev/null; done
}
trap cleanup_instances EXIT

STARTED_AT_COUNT=0
start_app() {  # start_app [extra args…] — every path under $S, own settings/pasteboards
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  "$APP_BIN" --cache-dir "$S/cache" --log "$LOG" \
    --pasteboard "$PBNAME" --rescan-interval 5 --debug-commands \
    --debug-dry-open --debug-no-drag-monitor --drag-pasteboard "$DRAGPB" "$@" \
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

# Samples the named pasteboard's changeCount every 0.25 s until <pattern> lands in the log
# (timeout <seconds>). A sample counts as a VIOLATION only while the batch is still running:
# COMPLETE_PATTERNS (set by the caller, ERE alternations) are the LAST possible outcome
# lines of every member — once they are all in the log the batch is complete and its write
# may land any moment (the changeCount moves a heartbeat BEFORE the log line is fsynced,
# and that gap is not a per-file write). Sets SAMPLE_SEEN to the number of violating
# samples and SAMPLE_LAST to the final count — a batch must show SAMPLE_SEEN == 0 while it
# runs and SAMPLE_LAST == start + 1 once its line is there.
typeset -a COMPLETE_PATTERNS   # set before sample_until; empty = every move is a violation

sample_until() {  # sample_until <start-cc> <until-pattern> <timeout>
  SAMPLE_SEEN=0
  SAMPLE_LAST=$1
  local pattern=$2 timeout=$3 waited=0 cc done p
  while (( waited < timeout )); do
    grep -qF -- "$pattern" "$LOG" && return 0
    done=1
    for p in "${COMPLETE_PATTERNS[@]}"; do grep -qE -- "$p" "$LOG" || done=0; done
    cc=$(pbcc "$PBNAME")
    [[ -n $cc ]] && SAMPLE_LAST=$cc
    if (( ! done )) && [[ $cc != $1 ]]; then SAMPLE_SEEN=$(( SAMPLE_SEEN + 1 )); fi
    sleep 0.25
    waited=$(( waited + 0.25 ))
  done
  grep -qF -- "$pattern" "$LOG"
}

# ---------------------------------------------------------------- setup

# The REAL agent is LitDoc (com.lez.litdoc) since the 2026-10-19 install; the OLD Cloppy
# label is retired and must stay unloaded. Record both read-only; the last section proves
# neither changed (a live agent the user has quit is not a failure — only a change is).
# Everything below uses only scratch paths.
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

# A previous run aborted mid-flight can leave an instance answering the same debug channel
# with the same scratch paths; its unique --drag-pasteboard name identifies it. Stop it.
STRAGGLERS=$(pgrep -f 'drag-pasteboard com\.lez\.litdoc\.test-J15-drag' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover J15 instance(s) from an earlier run: ${(f)STRAGGLERS}"
  for pid in ${(f)STRAGGLERS}; do kill -TERM $pid 2>/dev/null; done
  sleep 1
fi

rm -rf "$S"
mkdir -p "$S/drop" "$S/cache" "$S/src"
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

# The fixtures (read-only copies in /tmp/cloppy-fixtures/png) and the test PDF.
REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)   # narrow-space names: glob
F2=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 9.49.39*PM.png)
F3=$(echo "$FIX"/Screenshot\ 2026-10-10\ at\ 13.41.04.png)
for f in "$REF" "$F2" "$F3"; do
  [[ -f $f ]] || { print "FAIL setup — fixture missing: $f"; exit 1 }
done
cp -- "$ACAD_TNG" "$S/src/tng.pdf" || { print "FAIL setup — test PDF missing: $ACAD_TNG"; exit 1 }
TNG_SHA=$(sha "$ACAD_TNG")
chmod u+w "$S/src/tng.pdf"   # a fresh scratch copy (the original stays read-only)

# Space-free drop copies of the three PNG fixtures (distinct base names per check).
cp -- "$REF" "$S/drop/m1a.png"; cp -- "$F2" "$S/drop/m1b.png"; cp -- "$F3" "$S/drop/m1c.png"
cp -- "$REF" "$S/drop/m2a.png"; cp -- "$F2" "$S/drop/m2b.png"; cp -- "$F3" "$S/drop/m2c.png"
cp -- "$REF" "$S/drop/m4.png"
cp -- "$REF" "$S/drop/m6good.png"
cp -- "$F2" "$S/drop/m5a.png"; cp -- "$F3" "$S/drop/m5b.png"
cp -- "$REF" "$S/drop/m7a.png"; cp -- "$F2" "$S/drop/m7b.png"
chmod -R u+w "$S/drop"
# The corrupt PNG members (> 50 KB of garbage — pngquant refuses them, the batch carries on).
head -c 120000 /dev/urandom > "$S/drop/m2bad.png"
head -c 80000  /dev/urandom > "$S/drop/m3a.png"
head -c 80000  /dev/urandom > "$S/drop/m3b.png"
# M6's marked member: a real PNG copy carrying LitDoc's marker (skipped at the door).
cp -- "$F3" "$S/drop/m6marked.png"
xattr -w com.lez.litdoc.optimised true "$S/drop/m6marked.png"

GENERAL0=$($PB --general-changecount)

# ================================================================ run 1: M1 (the 4-file batch)

PNGOUT=$S/pngout
PDFFOUT=$S/pdfout
start_app --optimized-dir "$PNGOUT" --pdf-dir "$PDFFOUT" \
  --debug-slow-tools 1
wait_started 15 || { check S1 0 "app did not start"; print "J15: $PASS passed, $FAIL failed (aborted)"; exit 1 }
check S1 1 "app started (command-line mode, --debug-slow-tools 1 for a long-running batch)"

# The drop order is the argument order: m1a.png, m1b.png, m1c.png, tng.pdf.
M1_CC0=$(pbcc "$PBNAME")
M1_T0=$EPOCHREALTIME
"$S/postdebug" "drop-sim $S/drop/m1a.png $S/drop/m1b.png $S/drop/m1c.png $S/src/tng.pdf"
wait_for "dropped 4 file(s)" 5
check M1-dropped-line $(( $? == 0 )) "log line: $(grep -F 'dropped 4 file(s)' "$LOG" | tail -1 | sed 's/^[^ ]* //')"

# While the four files run (three slowed PNGs ≈ 10 s, gs on TNG longer), the changeCount
# must stay FROZEN — no per-file writes — and then advance exactly once with the batch line.
COMPLETE_PATTERNS=(
  "(optimised|already optimal) $PNGOUT/m1a.png "
  "(optimised|already optimal) $PNGOUT/m1b.png "
  "(optimised|already optimal) $PNGOUT/m1c.png "
  "(compressed $PDFFOUT/tng.pdf |already optimal $S/src/tng.pdf |error $S/src/tng.pdf:)"
)
sample_until "$M1_CC0" "clipboard: 4 results of a 4-file drop" 150
check M1-batch-line $(( $? == 0 )) \
  "log line: $(grep -F 'clipboard: 4 results of a 4-file drop' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
check M1-frozen-while-running $(( SAMPLE_SEEN == 0 )) \
  "$SAMPLE_SEEN sample(s) with a moved changeCount while the batch ran (need 0; every 0.25 s)"
sleep 0.5
M1_CC1=$(pbcc "$PBNAME")
check M1-exactly-one-write $(( M1_CC1 == M1_CC0 + 1 )) "changeCount $M1_CC0 -> $M1_CC1 (need +1 exactly)"

# The four items, in drop order, with today's exact types and paths.
PB1=$($PB "$PBNAME")
M1_ITEMS=$(pbfield "$PB1" items)
M1_T0_PNG="com.lez.litdoc.optimised,public.file-url,public.png,public.utf8-plain-text"
M1_T_PDF="com.lez.litdoc.optimised,public.file-url,public.utf8-plain-text"
M1_OK=1; M1_DETAIL=""
[[ $M1_ITEMS == 4 ]] || { M1_OK=0; M1_DETAIL=" items=$M1_ITEMS"; }
for i in 0 1 2; do
  n="m1$(print abc | cut -c $(( i + 1 )) ).png"
  types=$(pbfield "$PB1" "item$i-types")
  [[ $(pbfield "$PB1" "item$i-types") == $M1_T0_PNG ]] || { M1_OK=0; M1_DETAIL="$M1_DETAIL item$i-types=$types"; }
  [[ $(pbfield "$PB1" "item$i-string") == "$PNGOUT/$n" ]] || { M1_OK=0; M1_DETAIL="$M1_DETAIL item$i-string=$(pbfield "$PB1" "item$i-string")"; }
  [[ $(pbfield "$PB1" "item$i-fileurl") == "file://$PNGOUT/$n" ]] || { M1_OK=0; M1_DETAIL="$M1_DETAIL item$i-fileurl=$(pbfield "$PB1" "item$i-fileurl")"; }
  [[ $(pbfield "$PB1" "item$i-marker") == true ]] || { M1_OK=0; M1_DETAIL="$M1_DETAIL item$i-marker=$(pbfield "$PB1" "item$i-marker")"; }
  [[ $(pbfield "$PB1" "item$i-png-sha256") == $(sha "$PNGOUT/$n") ]] || { M1_OK=0; M1_DETAIL="$M1_DETAIL item$i-png≠copy"; }
done
[[ $(pbfield "$PB1" item3-types) == $M1_T_PDF ]] || { M1_OK=0; M1_DETAIL="$M1_DETAIL item3-types=$(pbfield "$PB1" item3-types)"; }
[[ $(pbfield "$PB1" item3-string) == "$PDFFOUT/tng.pdf" ]] || { M1_OK=0; M1_DETAIL="$M1_DETAIL item3-string=$(pbfield "$PB1" item3-string)"; }
[[ $(pbfield "$PB1" item3-marker) == true ]] || { M1_OK=0; M1_DETAIL="$M1_DETAIL item3-marker=$(pbfield "$PB1" item3-marker)"; }
check M1-four-items-in-order $M1_OK "4 items in drop order (m1a, m1b, m1c PNGs with the copy's bytes, tng.pdf file item)${M1_DETAIL:+ —$M1_DETAIL}"
M1_XATTR=0
[[ $(xattr -p com.lez.litdoc.optimised "$PNGOUT/m1a.png" 2>/dev/null) == true \
   && $(xattr -p com.lez.litdoc.optimised "$PNGOUT/m1b.png" 2>/dev/null) == true \
   && $(xattr -p com.lez.litdoc.optimised "$PNGOUT/m1c.png" 2>/dev/null) == true \
   && $(xattr -p com.lez.litdoc.optimised "$PDFFOUT/tng.pdf" 2>/dev/null) == true ]] && M1_XATTR=1
check M1-copies-marked $M1_XATTR "every published copy carries the marker xattr 'true'"

stop_app_checked A-stop

# ================================================================ run 2: M2, M3, M4, M6, M5
# File mode (own --settings-file under /tmp) so `settings clipboard off` works; the outputs
# are scratch folders written into the settings JSON.

W2=$S/s2
SETTINGS=$W2/settings.json
mkdir -p "$W2"   # the app would otherwise CREATE the settings file — with the REAL home-
                 # folder defaults (~/Documents/LitDocBk outputs); never let it fall back
cat > $SETTINGS <<EOF
{
  "monitoredFolders" : [
  ],
  "pngOutputFolder" : "$W2/pngout",
  "pdfOutputFolder" : "$W2/pdfout",
  "version" : 1
}
EOF
[[ -s $SETTINGS ]] || { print "FAIL setup — cannot write $SETTINGS"; exit 1 }
start_app --settings-file "$SETTINGS"
wait_started 15 || { check S2 0 "app did not start (run 2)"; print "J15: $PASS passed, $FAIL failed (aborted)"; exit 1 }
S2_LINE=$(grep 'started LitDoc' "$LOG" | tail -1)
S2_OK=0; [[ $S2_LINE == *" optimized=$W2/pngout "* ]] && S2_OK=1
check S2 $S2_OK "app started (file mode, $SETTINGS, PNG output $W2/pngout — a wrong output folder aborts the run)"
(( S2_OK )) || { print "J15: $PASS passed, $FAIL failed (aborted — wrong output folder)"; exit 1 }

# ---------------------------------------------------------------- M2 one member fails
M2_CC0=$(pbcc "$PBNAME")
M2_LINES0=$(count_log "clipboard: ")
"$S/postdebug" "drop-sim $S/drop/m2a.png $S/drop/m2bad.png $S/drop/m2b.png $S/drop/m2c.png"
wait_for "dropped 4 file(s)" 5
wait_for "error $S/drop/m2bad.png: pngquant exited" 30
check M2-failed-line $(( $? == 0 )) \
  "the corrupt member failed: $(grep -F "error $S/drop/m2bad.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-70)"
wait_for "optimised $W2/pngout/m2c.png " 30
COMPLETE_PATTERNS=(
  "(optimised|already optimal) $W2/pngout/m2a.png "
  "(optimised|already optimal) $W2/pngout/m2b.png "
  "(optimised|already optimal) $W2/pngout/m2c.png "
  "error $S/drop/m2bad.png: pngquant exited"
)
sample_until "$M2_CC0" "clipboard: 3 results of a 4-file drop" 30
check M2-batch-line $(( $? == 0 && $(count_log "clipboard: 3 results of a 4-file drop") == 1 )) \
  "log line: $(grep -F 'clipboard: 3 results of a 4-file drop' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
check M2-frozen-while-running $(( SAMPLE_SEEN == 0 )) \
  "$SAMPLE_SEEN sample(s) with a moved changeCount while the batch ran (need 0)"
sleep 0.5
PB2=$($PB "$PBNAME")
M2_OK=0; M2_DETAIL=""
[[ $(pbfield "$PB2" items) == 3 ]] && M2_OK=1 || M2_DETAIL="items=$(pbfield "$PB2" items)"
for i in 0 1 2; do
  n="m2$(print abc | cut -c $(( i + 1 )) ).png"
  [[ $(pbfield "$PB2" "item$i-string") == "$W2/pngout/$n" ]] || { M2_OK=0; M2_DETAIL="$M2_DETAIL item$i=$(pbfield "$PB2" "item$i-string")"; }
  [[ $(pbfield "$PB2" "item$i-png-sha256") == $(sha "$W2/pngout/$n") ]] || { M2_OK=0; M2_DETAIL="$M2_DETAIL item$i-png≠copy"; }
done
check M2-three-items $M2_OK "3 items in drop order, none for the failed one${M2_DETAIL:+ —$M2_DETAIL}"

# ---------------------------------------------------------------- M3 every member fails
M3_CC0=$(pbcc "$PBNAME")
M3_LINES0=$(count_log "clipboard: ")
"$S/postdebug" "drop-sim $S/drop/m3a.png $S/drop/m3b.png"
wait_for "dropped 2 file(s)" 5
wait_for "error $S/drop/m3a.png: pngquant exited" 30
wait_for "error $S/drop/m3b.png: pngquant exited" 30
sleep 3   # a late write would land here — nothing may come
M3_CC1=$(pbcc "$PBNAME")
check M3-no-write $(( M3_CC0 == M3_CC1 && $(count_log "clipboard: ") == M3_LINES0 )) \
  "changeCount $M3_CC0 -> $M3_CC1 (unchanged), no new clipboard line (was $M3_LINES0, now $(count_log 'clipboard: '))"

# ---------------------------------------------------------------- M4 a single-file drop
M4_CC0=$(pbcc "$PBNAME")
M4_LINES0=$(count_log "clipboard: ")
"$S/postdebug" "drop-sim $S/drop/m4.png"
wait_for "optimised $W2/pngout/m4.png " 30
sleep 0.8   # the per-file write hops to the main thread just after the result line
M4_CC1=$(pbcc "$PBNAME")
PB4=$($PB "$PBNAME")
M4_OK=0
[[ $(pbfield "$PB4" items) == 1 \
   && $(pbfield "$PB4" item0-png-sha256) == $(sha "$W2/pngout/m4.png") \
   && $(pbfield "$PB4" item0-fileurl) == "file://$W2/pngout/m4.png" \
   && $(pbfield "$PB4" item0-marker) == true ]] && M4_OK=1
check M4-single-drop-writes-when-done $M4_OK \
  "a single-file drop: one PNG item written when done (changeCount $M4_CC0 -> $M4_CC1)"
check M4-no-batch-line $(( M4_CC1 == M4_CC0 + 1 && $(count_log "clipboard: ") == M4_LINES0 )) \
  "exactly one write, no batch line ($(count_log 'clipboard: ') such lines, was $M4_LINES0)"
check M4-marked-before-copied $(( $(count_log "clipboard write: marker present on $W2/pngout/m4.png") == 1 )) \
  "the single item still proves marked-before-copied"

# ---------------------------------------------------------------- M6 a skipped member
M6_CC0=$(pbcc "$PBNAME")
"$S/postdebug" "drop-sim $S/drop/m6marked.png $S/drop/m6good.png"
wait_for "skipped $S/drop/m6marked.png: already optimised by LitDoc" 10
check M6-skip-line $(( $? == 0 )) "the marked member was skipped: $(grep -F "skipped $S/drop/m6marked.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
wait_for "optimised $W2/pngout/m6good.png " 30
COMPLETE_PATTERNS=(
  "skipped $S/drop/m6marked.png: already optimised by LitDoc"
  "(optimised|already optimal) $W2/pngout/m6good.png "
)
sample_until "$M6_CC0" "clipboard: 1 results of a 2-file drop" 20
check M6-batch-line $(( $? == 0 )) \
  "log line: $(grep -F 'clipboard: 1 results of a 2-file drop' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
sleep 0.5
PB6=$($PB "$PBNAME")
M6_OK=0
[[ $(pbfield "$PB6" items) == 1 \
   && $(pbfield "$PB6" item0-png-sha256) == $(sha "$W2/pngout/m6good.png") \
   && $(pbfield "$PB6" item0-string) == "$W2/pngout/m6good.png" ]] && M6_OK=1
check M6-one-survivor $M6_OK "the skipped member is left out; the one survivor is the single item"
check M6-exactly-one-write $(( $(pbcc "$PBNAME") == M6_CC0 + 1 )) "changeCount $M6_CC0 -> $(pbcc "$PBNAME") (need +1 exactly)"

# ---------------------------------------------------------------- M5 the switch off
"$S/postdebug" "settings clipboard off"
wait_for "settings: copy to clipboard off" 5
check M5-switch-line $(( $(count_log "settings: copy to clipboard off") == 1 )) "log: settings: copy to clipboard off"
sleep 0.3
M5_CC0=$(pbcc "$PBNAME")
M5_LINES0=$(count_log "clipboard: ")
"$S/postdebug" "drop-sim $S/drop/m5a.png $S/drop/m5b.png"
wait_for "optimised $W2/pngout/m5a.png " 30
wait_for "optimised $W2/pngout/m5b.png " 30
sleep 3   # nothing may land, however long we wait
M5_CC1=$(pbcc "$PBNAME")
M5_FILES=0
[[ -f "$W2/pngout/m5a.png" && -f "$W2/pngout/m5b.png" ]] && M5_FILES=1
check M5-no-write $(( M5_CC0 == M5_CC1 && $(count_log "clipboard: ") == M5_LINES0 )) \
  "off: changeCount $M5_CC0 -> $M5_CC1 (unchanged), no new clipboard line"
check M5-files-still-written $M5_FILES "off: the copies still land (m5a, m5b in $W2/pngout)"
"$S/postdebug" "settings clipboard on"   # leave the store as it was
wait_for "settings: copy to clipboard on" 5

stop_app_checked B-stop

# ================================================================ run 3: M7 (waits for the slowest)

TOOLS7=$S/tools7
mkdir -p "$TOOLS7"
ln -sf /opt/homebrew/bin/pngquant "$TOOLS7/pngquant"
ln -sf /opt/homebrew/bin/oxipng "$TOOLS7/oxipng"
cat > "$TOOLS7/gs" <<'FAKE'
#!/bin/zsh
# J15 M7: a fake gs that occupies the PDF queue for ~5 s, then fails — the batch must
# wait for it (the two PNGs are long done by then).
sleep 5
exit 1
FAKE
chmod +x "$TOOLS7/gs"

PNGOUT7=$S/pngout7
PDFFOUT7=$S/pdfout7
start_app --optimized-dir "$PNGOUT7" --pdf-dir "$PDFFOUT7" \
  --tools-dir "$TOOLS7"
wait_started 15 || { check S3 0 "app did not start (run 3)"; print "J15: $PASS passed, $FAIL failed (aborted)"; exit 1 }
check S3 1 "app started (fake gs sleeping 5 s, real pngquant/oxipng)"

M7_CC0=$(pbcc "$PBNAME")
"$S/postdebug" "drop-sim $S/drop/m7a.png $S/drop/m7b.png $S/src/tng.pdf"
wait_for "dropped 3 file(s)" 5
wait_for "optimised $PNGOUT7/m7a.png " 30    # both PNGs are done long before the 5 s gs
wait_for "optimised $PNGOUT7/m7b.png " 30
M7_PNG_DONE_AT=$EPOCHREALTIME
COMPLETE_PATTERNS=(
  "(optimised|already optimal) $PNGOUT7/m7a.png "
  "(optimised|already optimal) $PNGOUT7/m7b.png "
  "error $S/src/tng.pdf: gs exited 1"
)
sample_until "$M7_CC0" "clipboard: 2 results of a 3-file drop" 40
check M7-batch-line $(( $? == 0 )) \
  "log line: $(grep -F 'clipboard: 2 results of a 3-file drop' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
check M7-frozen-until-pdf-done $(( SAMPLE_SEEN == 0 )) \
  "$SAMPLE_SEEN sample(s) with a moved changeCount after both PNGs finished (need 0 — the batch waits)"
M7_BATCH_AT=$EPOCHREALTIME
M7_WAITED=$(( M7_BATCH_AT - M7_PNG_DONE_AT ))
check M7-waited-for-slowest $(( $(awk -v t="$M7_WAITED" 'BEGIN { print (t >= 1.0) ? 1 : 0 }') )) \
  "the write came ${M7_WAITED}s after the last PNG (the ~5 s PDF was still running; need >= 1.0 s)"
sleep 0.5
PB7=$($PB "$PBNAME")
M7_OK=0
[[ $(pbfield "$PB7" items) == 2 \
   && $(pbfield "$PB7" item0-png-sha256) == $(sha "$PNGOUT7/m7a.png") \
   && $(pbfield "$PB7" item1-png-sha256) == $(sha "$PNGOUT7/m7b.png") ]] && M7_OK=1
check M7-two-items $M7_OK "2 items (the failed PDF is left out), in drop order"
check M7-exactly-one-write $(( $(pbcc "$PBNAME") == M7_CC0 + 1 )) "changeCount $M7_CC0 -> $(pbcc "$PBNAME") (need +1 exactly)"
check M7-pdf-error-line $(( $(count_log "error $S/src/tng.pdf: gs exited 1") == 1 )) "the fake gs's failure reached its member"

stop_app_checked C-stop

# ---------------------------------------------------------------- hygiene

GENERAL1=$($PB --general-changecount)
if (( GENERAL0 == GENERAL1 )); then
  check Z-general-untouched 1 "NSPasteboard.general.changeCount unchanged ($GENERAL0)"
else
  check Z-general-untouched 0 "general pasteboard changeCount changed: $GENERAL0 -> $GENERAL1"
fi

if [[ $(sha "$ACAD_TNG") == "$TNG_SHA" ]]; then
  check Z-academia 1 "the tng.pdf fixture unchanged (sha256 ${TNG_SHA:0:12}…)"
else
  check Z-academia 0 "the tng.pdf fixture CHANGED — must never be touched"
fi

WORK_LEFT=$(ls -A "$S/cache/work" 2>/dev/null | wc -l | tr -d ' ')
check Z-work-clean $(( WORK_LEFT == 0 )) "$WORK_LEFT files left in cache/work"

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

LEFT=0; LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    LEFT=$(( LEFT + 1 ))
    LEFT_DETAIL="$LEFT_DETAIL $pid"
  fi
done
check Z-nothing-running $(( LEFT == 0 )) "every instance this test started has exited (still running:${LEFT_DETAIL:- none})"
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "app wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr besides the pasteboard-server noise (should be none)"
BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
check Z-log-format $(( BADLINES == 0 )) "$BADLINES malformed log line(s) (every line: ISO-8601 UTC prefix)"
check Z-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)') real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"

cd "$FIX"
if shasum -a 256 -c ../png-sha256.txt > "$S/z-fixtures.out" 2>&1; then
  check Z-fixtures $(( $(grep -c ': OK' "$S/z-fixtures.out") == 7 )) "all 7 fixture checksums OK"
else
  check Z-fixtures 0 "$(cat "$S/z-fixtures.out")"
fi
cd - >/dev/null

# ---------------------------------------------------------------- summary

print ""
print "J15: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
