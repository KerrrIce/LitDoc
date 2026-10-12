#!/bin/zsh
# J02 — PNG optimiser + folder watcher, headless (PLAN.md §9 "PNG quality" + "PNG, folder").
# Scratch folder /tmp/cloppy-J02 only; all pasteboard checks use the named pasteboard
# com.lez.cloppy.test-J02 — the user's real clipboard is never written or read (T11 reads only
# NSPasteboard.general.changeCount). Re-runnable: wipes the scratch folder at the start.

set -u

ROOT=${0:A:h:h}   # …/tests/J02.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/Cloppy.app/Contents/MacOS/Cloppy"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J02
PBNAME=com.lez.cloppy.test-J02
LOG=$S/cloppy.log

PASS=0
FAIL=0
APP_PID=
typeset -a APP_PIDS   # J03d r2: every instance THIS test started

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

count_log() { grep -cF -- "$1" "$LOG" }   # 0 when absent (grep prints 0, exit 1 — fine)

count_optimised() { grep -c ' optimised ' "$LOG" }

sha() { shasum -a 256 -- "$1" | awk '{print $1}' }

xattr_names() {  # sorted xattr names, one per line
  xattr -l -- "$1" | while IFS= read -r line; do print -r -- "${line%%:*}"; done | sort
}

sips_val() { sips -g "$1" "$2" 2>/dev/null | tail -1 | awk '{print $2}' }

pbfield() { print -r -- "$1" | sed -n "s/^$2=//p" | head -1 }

# Optimised-line parser: “… optimised <path> <before> -> <after> bytes (-NN%) [folder|copy]”.
parse_result() {  # parse_result <path>  → BEFORE/AFTER/PCT/MODE (0/empty when no line matched)
  local line
  line=$(grep -F "optimised $1 " "$LOG" | head -1 \
         | sed -E 's/.* ([0-9]+) -> ([0-9]+) bytes \(-([0-9]+)%\) \[(folder|copy)\]$/\1 \2 \3 \4/')
  BEFORE=0; AFTER=0; PCT=0; MODE=
  [[ -n $line ]] && read -r BEFORE AFTER PCT MODE <<< "$line"
}

start_app() {  # start_app [extra args…]
  "$APP_BIN" --watch "$S/watch" --cache-dir "$S/cache" --log "$LOG" \
    --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 "$@" \
    >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
  APP_PID=$!
  APP_PIDS+=($APP_PID)   # J03d r2: tests stop only what they started — no blanket kills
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

stop_app_checked() {  # stop_app_checked <id> — SIGTERM: exit 0 + a new "stopped" line (J01 rule)
  local id=$1 before after rc
  before=$(grep -c 'stopped (signal' "$LOG")
  stop_app
  rc=$?
  after=$(grep -c 'stopped (signal' "$LOG")
  check "$id-sigterm-exit0" $(( rc == 0 )) "SIGTERM exit status $rc"
  check "$id-sigterm-stopped-line" $(( after > before )) "stopped line logged (before=$before after=$after)"
}

wait_started() {  # wait_started [timeout] — the NEXT "started Cloppy" line, not an earlier
  local timeout=${1:-15} before after waited=0   # run's (the log spans the whole suite)
  before=$(grep -c 'started Cloppy' "$LOG")
  while (( waited < timeout )); do
    after=$(grep -c 'started Cloppy' "$LOG")
    (( after > before )) && return 0
    sleep 0.25
    waited=$(( waited + 0.25 ))
  done
  after=$(grep -c 'started Cloppy' "$LOG")
  (( after > before ))
}

# ---------------------------------------------------------------- setup

# No pattern-based kill at setup (J03d r2): it could take down the user's own live Cloppy.
# Tests stop only the instances they started (APP_PIDS); anything else running is left
# alone and reported by T12.
rm -rf "$S"
mkdir -p "$S/watch" "$S/cache" "$S/opt" "$S/empty"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"
WATCH=$(realpath "$S/watch")   # the app realpath's --watch; log lines carry the resolved path

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
if ! swiftc -O -swift-version 5 -o "$S/pbdump" "$ROOT/tests/pbdump.swift" 2> "$S/pbdump-build.err"; then
  print "FAIL setup — pbdump build failed"; cat "$S/pbdump-build.err"; exit 1
fi
PB="$S/pbdump"

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)
[[ -f $REF ]] || { print "FAIL setup — reference fixture not found: $REF"; exit 1 }
REF_NAME=${REF:t}
REF_SHA=$(sha "$REF")
SMALL="$FIX/Screenshot 2026-10-11 at 15.57.53.png"   # 29,621 bytes — under the 50 KB filter

typeset -a BURST
for f in "$FIX"/*.png(N); do
  [[ $f == $REF ]] && continue
  (( $(stat -f %z "$f") > 50000 )) && BURST+=("$f")
done
check S1 $(( ${#BURST[@]} == 5 )) "${#BURST[@]} fixtures over 50 KB found for the burst (need 5)"

GENERAL0=$($PB --general-changecount)

start_app
if wait_started 15; then
  check S2 1 "app started, log at $LOG"
else
  check S2 0 "app did not log 'started' within 15 s"
  print "J02: $PASS passed, $FAIL failed (aborted)"; exit 1
fi

# ---------------------------------------------------------------- T1 screenshot-like arrival

HIDDEN="$WATCH/.Screenshot-tmp.png"
cp "$REF" "$HIDDEN"
chmod u+w "$HIDDEN"
sleep 1.2   # the app must see (and ignore) the hidden temp file first, like screencapture's
INODE0=$(stat -f '%i' "$HIDDEN")
BIRTH0=$(stat -f '%B' "$HIDDEN")
XATTRS0=$(xattr_names "$HIDDEN")
mv "$HIDDEN" "$WATCH/$REF_NAME"

if wait_for "optimised $WATCH/$REF_NAME " 10; then
  check T1-optimised 1 "one 'optimised' line for $REF_NAME"
else
  check T1-optimised 0 "no 'optimised' line for $REF_NAME within 10 s"
fi
sleep 1.5   # let error/extra lines surface too

parse_result "$WATCH/$REF_NAME"
SIZE_NOW=$(stat -f %z "$WATCH/$REF_NAME")
check T1-line-count $(( $(count_log "optimised $WATCH/$REF_NAME ") == 1 \
                      && $(count_log "already optimal $WATCH/$REF_NAME ") == 0 \
                      && $(count_log "error $WATCH/$REF_NAME") == 0 )) \
  "optimised=$(count_log "optimised $WATCH/$REF_NAME ") already=$(count_log "already optimal $WATCH/$REF_NAME ") error=$(count_log "error $WATCH/$REF_NAME")"
check T1-hidden-ignored $(( $(count_log "optimised $HIDDEN ") == 0 )) "hidden temp file got no optimised line"
NUM_OK=0; [[ $BEFORE == 486642 && $AFTER == $SIZE_NOW && $MODE == folder ]] && NUM_OK=1
check T1-numbers $NUM_OK "log says $BEFORE -> $AFTER bytes [$MODE], file on disk $SIZE_NOW bytes (fixture 486642)"
check T1-expected-size $(( (AFTER >= 131000 && AFTER <= 136000) )) \
  "optimised size $AFTER bytes (expected ≈133724 from png-research.md)"
check T1-percent $(( PCT == 73 )) "saving reported -$PCT% (expected -73%)"
PW=$(sips_val pixelWidth "$WATCH/$REF_NAME"); PH=$(sips_val pixelHeight "$WATCH/$REF_NAME"); PD=$(sips_val dpiWidth "$WATCH/$REF_NAME")
check T1-pixels $(( PW == 3138 && PH == 662 )) "pixel size ${PW}x${PH} (fixture 3138x662)"
check T1-dpi $(( ${PD%%.*} == 144 )) "dpiWidth $PD (pHYs kept, 144 dpi)"
INODE1=$(stat -f '%i' "$WATCH/$REF_NAME"); BIRTH1=$(stat -f '%B' "$WATCH/$REF_NAME")
check T1-inode $(( INODE0 == INODE1 )) "inode kept: $INODE0 -> $INODE1"
check T1-birth $(( BIRTH0 == BIRTH1 )) "birth time kept: $BIRTH0 -> $BIRTH1"
XATTRS1=$(xattr_names "$WATCH/$REF_NAME")
XATTRS_EXPECTED=$( { print -r -- "$XATTRS0"; print com.lez.cloppy.optimised; } | sort )
XA_OK=0; [[ $XATTRS1 == $XATTRS_EXPECTED ]] && XA_OK=1
check T1-xattrs $XA_OK "xattrs = original $(print -r -- "$XATTRS0" | grep -c .) names + com.lez.cloppy.optimised"
BACKUPS=("$S/cache/backups"/*.png(N))
BK_OK=0; [[ ${#BACKUPS[@]} == 1 && $(sha "${BACKUPS[1]}") == $REF_SHA ]] && BK_OK=1
check T1-backup $BK_OK "${#BACKUPS[@]} backup(s) in cache/backups, byte-identical to fixture: $(sha "${BACKUPS[1]}") vs $REF_SHA"

sleep 0.6   # pasteboard write is dispatched to the main thread just after the log line
PBOUT=$($PB "$PBNAME")
PBITEMS=$(pbfield "$PBOUT" items)
PBTYPES=$(pbfield "$PBOUT" item0-types)
PBSHA=$(pbfield "$PBOUT" item0-png-sha256)
PBSTR=$(pbfield "$PBOUT" item0-string)
check T1-pb-items $(( PBITEMS == 1 )) "pasteboard holds $PBITEMS item"
TY_OK=0; [[ $PBTYPES == "com.lez.cloppy.optimised,public.file-url,public.png,public.utf8-plain-text" ]] && TY_OK=1
check T1-pb-types $TY_OK "types: $PBTYPES"
PN_OK=0; [[ $PBSHA == $(sha "$WATCH/$REF_NAME") ]] && PN_OK=1
check T1-pb-png $PN_OK "public.png sha256 == file sha256 ($(sha "$WATCH/$REF_NAME"))"
ST_OK=0; [[ $PBSTR == "$WATCH/$REF_NAME" ]] && ST_OK=1
check T1-pb-path $ST_OK "public.utf8-plain-text = $PBSTR"

# ---------------------------------------------------------------- T2 burst of 5

for f in "${BURST[@]}"; do
  cp "$f" "$WATCH/${f:t}"
  chmod u+w "$WATCH/${f:t}"
done

BURST_OK=0
WAITED=0
while (( WAITED < 90 )); do
  BURST_OK=1
  for f in "${BURST[@]}"; do
    (( $(count_log "optimised $WATCH/${f:t} ") == 1 )) || BURST_OK=0
  done
  (( BURST_OK )) && break
  sleep 1
  WAITED=$(( WAITED + 1 ))
done
NAMES_OK=1; SMALLER_OK=1; DETAIL=""
for f in "${BURST[@]}"; do
  parse_result "$WATCH/${f:t}"
  DETAIL="$DETAIL ${f:t}:$BEFORE->$AFTER"
  [[ $(count_log "optimised $WATCH/${f:t} ") == 1 ]] || NAMES_OK=0
  (( AFTER < BEFORE )) || SMALLER_OK=0
done
check T2-five-lines $(( BURST_OK && NAMES_OK )) "one optimised line per file after ${WAITED}s:$DETAIL"
check T2-all-smaller $(( SMALLER_OK )) "every result strictly smaller:$DETAIL"

sleep 0.6
PBOUT=$($PB "$PBNAME")
PBSHA=$(pbfield "$PBOUT" item0-png-sha256)
PB_MATCH=0
for f in "${BURST[@]}"; do
  [[ $PBSHA == $(sha "$WATCH/${f:t}") ]] && PB_MATCH=1
done
check T2-pb-last $(( $(pbfield "$PBOUT" items) == 1 && PB_MATCH == 1 )) \
  "pasteboard holds 1 item, one of the five (sha ${PBSHA:0:12}…)"

# ---------------------------------------------------------------- T3 ignored files

printf 'not a png at all' > "$WATCH/note.txt"
cp "$SMALL" "$WATCH/.hidden.png";       chmod u+w "$WATCH/.hidden.png"
cp "$SMALL" "$WATCH/small.png";         chmod u+w "$WATCH/small.png"
mkfile 51m "$WATCH/big.png"
mkdir -p "$WATCH/sub"
cp "${BURST[2]}" "$WATCH/sub/inner.png"; chmod u+w "$WATCH/sub/inner.png"
cp "${BURST[3]}" "$WATCH/tagged.png";    chmod u+w "$WATCH/tagged.png"
xattr -w com.lez.cloppy.optimised true "$WATCH/tagged.png"

IGN_PATHS=("$WATCH/note.txt" "$WATCH/.hidden.png" "$WATCH/small.png" "$WATCH/big.png" "$WATCH/sub/inner.png" "$WATCH/tagged.png")
IGN_SHA_BEFORE=()
for p in "${IGN_PATHS[@]}"; do IGN_SHA_BEFORE+=("$(sha "$p")"); done
sleep 7   # ≥ one rescan (interval 5 s) on top of FSEvents

IGN_UNCHANGED=1; IGN_NOLINES=1; IGN_DETAIL=""
for i in {1..${#IGN_PATHS[@]}}; do
  p=${IGN_PATHS[i]}
  [[ $(sha "$p") == ${IGN_SHA_BEFORE[i]} ]] || IGN_UNCHANGED=0
  (( $(count_log "optimised $p ") == 0 && $(count_log "already optimal $p ") == 0 && $(count_log "error $p") == 0 )) || IGN_NOLINES=0
  IGN_DETAIL="$IGN_DETAIL ${p:t}"
done
check T3-byte-identical $(( IGN_UNCHANGED )) "all 6 ignored files byte-identical after 7 s (incl. a rescan)"
check T3-no-result-lines $(( IGN_NOLINES )) "no optimised/already-optimal/error line for any of them"

# ---------------------------------------------------------------- T4 no re-processing

REOPT0=$(count_optimised)
sleep 12   # two rescans at 5 s
REOPT1=$(count_optimised)
check T4-no-reprocessing $(( REOPT1 == REOPT0 )) "optimised lines $REOPT0 -> $REOPT1 after 12 s (two rescans)"

# ---------------------------------------------------------------- T5 slow write (two halves)

TOT=$(stat -f %z "$REF")
HALF=$(( TOT / 2 ))
head -c $HALF "$REF" > "$WATCH/slow.png"
sleep 3
tail -c $(( TOT - HALF )) "$REF" >> "$WATCH/slow.png"

SLOW_OK=0
WAITED=0
while (( WAITED < 25 )); do
  (( $(count_log "optimised $WATCH/slow.png ") == 1 )) && { SLOW_OK=1; break }
  sleep 1
  WAITED=$(( WAITED + 1 ))
done
sleep 1
parse_result "$WATCH/slow.png"
SLOW_ERRORS=$(count_log "error $WATCH/slow.png")
check T5-one-line $(( SLOW_OK && $(count_log "optimised $WATCH/slow.png ") == 1 )) \
  "exactly one optimised line for slow.png after ${WAITED}s ($BEFORE -> $AFTER bytes)"
check T5-no-error-lines $(( SLOW_ERRORS == 0 )) \
  "$SLOW_ERRORS error line(s) for slow.png (IEND check keeps the truncated first half out of the optimiser)"
PW=$(sips_val pixelWidth "$WATCH/slow.png"); PH=$(sips_val pixelHeight "$WATCH/slow.png")
check T5-valid-png $(( PW == 3138 && PH == 662 )) "result is a valid PNG, ${PW}x${PH} (fixture 3138x662)"

# ---------------------------------------------------------------- T6 missed event (rescan only)

stop_app_checked T6-stop
start_app --debug-no-fsevents
wait_for "fsevents disabled" 10
cp "${BURST[4]}" "$WATCH/missed.png"
chmod u+w "$WATCH/missed.png"
wait_for "found by rescan $WATCH/missed.png" 12
check T6-rescan-found $(( $(count_log "found by rescan $WATCH/missed.png") >= 1 )) \
  "'found by rescan' line for missed.png (count $(count_log "found by rescan $WATCH/missed.png"))"
wait_for "optimised $WATCH/missed.png " 20
check T6-optimised $(( $(count_log "optimised $WATCH/missed.png ") == 1 )) \
  "missed.png optimised without FSEvents (count $(count_log "optimised $WATCH/missed.png "))"

# ---------------------------------------------------------------- T7 already optimal

cp "$WATCH/$REF_NAME" "$WATCH/notsmaller.png"
chmod u+w "$WATCH/notsmaller.png"
xattr -d com.lez.cloppy.optimised "$WATCH/notsmaller.png" 2>/dev/null

T7_MODE=none
WAITED=0
while (( WAITED < 25 )); do
  grep -qF "already optimal $WATCH/notsmaller.png " "$LOG" && { T7_MODE=already; break }
  grep -qF "optimised $WATCH/notsmaller.png " "$LOG" && { T7_MODE=optimised; break }
  sleep 0.5
  WAITED=$(( WAITED + 0.5 ))
done
sleep 0.5
if [[ $T7_MODE == already ]]; then
  T7_IDENTICAL=0; [[ $(sha "$WATCH/notsmaller.png") == $(sha "$WATCH/$REF_NAME") ]] && T7_IDENTICAL=1
  print "info T7 — observed: 'already optimal' (byte-identical to the T1 output: $T7_IDENTICAL)"
else
  parse_result "$WATCH/notsmaller.png"
  T7_IDENTICAL=$(( AFTER < BEFORE ))
  print "info T7 — observed: tiny saving $BEFORE -> $AFTER bytes"
fi
T7_TAGGED=0; [[ $(xattr -p com.lez.cloppy.optimised "$WATCH/notsmaller.png" 2>/dev/null) == true ]] && T7_TAGGED=1
check T7-tagged $(( T7_TAGGED )) "file carries com.lez.cloppy.optimised (mode: $T7_MODE)"
if [[ $T7_MODE == already ]]; then
  check T7-byte-identical $(( T7_IDENTICAL )) "untagged already-optimised copy reported 'already optimal' and left byte-identical"
else
  check T7-smaller $(( T7_IDENTICAL )) "result still strictly smaller ($BEFORE -> $AFTER)"
fi

# ---------------------------------------------------------------- T8 missing tools

stop_app_checked T8-stop
start_app --tools-dir "$S/empty"
wait_started 10
cp "${BURST[5]}" "$WATCH/notools.png"
chmod u+w "$WATCH/notools.png"
NOTOOLS_SHA0=$(sha "$WATCH/notools.png")
wait_for "error $WATCH/notools.png" 15
check T8-error-line $(( $(count_log "error $WATCH/notools.png") >= 1 )) \
  "error line with --tools-dir empty: $(grep -F "error $WATCH/notools.png" "$LOG" | head -1 | sed 's/^[^ ]* //')"
sleep 12   # two+ rescans at 5 s: the failure memory must suppress any retry
E1=$(count_log "error $WATCH/notools.png")
check T8-one-error-line $(( E1 == 1 )) "$E1 error line(s) after 12 s (failure memory; need exactly 1)"
touch "$WATCH/notools.png"   # the file changed: one retry, one new error line
E2=0
WAITED=0
while (( WAITED < 10 )); do
  E2=$(count_log "error $WATCH/notools.png")
  (( E2 == 2 )) && break
  sleep 0.5
  WAITED=$(( WAITED + 0.5 ))
done
check T8-retry-on-change $(( E2 == 2 )) \
  "after touch: $E2 error line(s) in total within ${WAITED}s (changed file retried exactly once more)"
sleep 1
T8_OK=0; [[ $(sha "$WATCH/notools.png") == $NOTOOLS_SHA0 ]] && T8_OK=1
check T8-byte-identical $T8_OK "file byte-identical after failed optimisation"
T8_ALIVE=0; kill -0 $APP_PID 2>/dev/null && T8_ALIVE=1
check T8-app-alive $T8_ALIVE "app still running (pid $APP_PID, pgrep count $(pgrep -x Cloppy | wc -l | tr -d ' '))"
stop_app_checked T8-sigterm

# ---------------------------------------------------------------- T9 one-shot copy mode

T9_BASE=${REF_NAME:r}
OUT1=$("$APP_BIN" --optimise-copy "$REF" --optimized-dir "$S/opt" --cache-dir "$S/cache" --log "$LOG")
RC1=$?
OUT2=$("$APP_BIN" --optimise-copy "$REF" --optimized-dir "$S/opt" --cache-dir "$S/cache" --log "$LOG")
RC2=$?
check T9-exit0 $(( RC1 == 0 && RC2 == 0 )) "both one-shot runs exited 0 (rc $RC1, $RC2)"
T9S_OK=0; [[ $OUT1 == "$S/opt/$T9_BASE.png" && $OUT2 == "$S/opt/$T9_BASE 2.png" ]] && T9S_OK=1
check T9-stdout $T9S_OK "stdout names the outputs: '$OUT1' / '$OUT2'"
SZ1=$(stat -f %z "$S/opt/$T9_BASE.png" 2>/dev/null || echo 0)
SZ2=$(stat -f %z "$S/opt/$T9_BASE 2.png" 2>/dev/null || echo 0)
check T9-files $(( SZ1 > 0 && SZ2 > 0 && SZ1 < 486642 && SZ2 < 486642 )) \
  "both files exist and are smaller: $SZ1 and $SZ2 bytes (< 486642)"
T9T_OK=0
[[ $(xattr -p com.lez.cloppy.optimised "$S/opt/$T9_BASE.png" 2>/dev/null) == true ]] && \
[[ $(xattr -p com.lez.cloppy.optimised "$S/opt/$T9_BASE 2.png" 2>/dev/null) == true ]] && T9T_OK=1
check T9-tagged $T9T_OK "both copies tagged com.lez.cloppy.optimised"
T9U_OK=0; [[ $(sha "$REF") == $REF_SHA ]] && T9U_OK=1
check T9-source-untouched $T9U_OK "reference fixture unchanged ($(sha "$REF"))"

# ---------------------------------------------------------------- T10 fixtures unchanged

cd "$FIX"
if shasum -a 256 -c ../png-sha256.txt > "$S/t10.out" 2>&1; then
  check T10-fixtures $(( $(grep -c ': OK' "$S/t10.out") == 7 )) "all 7 fixture checksums OK"
else
  check T10-fixtures 0 "$(cat "$S/t10.out")"
fi
cd - >/dev/null

# ---------------------------------------------------------------- T11 real clipboard untouched

GENERAL1=$($PB --general-changecount)
if (( GENERAL0 == GENERAL1 )); then
  check T11-general-untouched 1 "NSPasteboard.general.changeCount unchanged ($GENERAL0)"
else
  check T11-general-untouched 0 "general pasteboard changeCount changed: $GENERAL0 -> $GENERAL1 (did something else copy meanwhile?)"
fi

# ---------------------------------------------------------------- T12 leftovers

WORK_LEFT=$(ls -A "$S/cache/work" 2>/dev/null | wc -l | tr -d ' ')
check T12-work-clean $(( WORK_LEFT == 0 )) "$WORK_LEFT files left in cache/work"
# Only the instances THIS test started need to be gone — no blanket kill (J03d r2). Other
# Cloppy instances (the user's own) are left alone and merely reported.
T12_LEFT=0; T12_LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    T12_LEFT=$(( T12_LEFT + 1 ))
    T12_LEFT_DETAIL="$T12_LEFT_DETAIL $pid"
  fi
done
check T12-nothing-running $(( T12_LEFT == 0 )) \
  "every instance this test started has exited (still running:${T12_LEFT_DETAIL:- none})"
for pid in ${(f)"$(pgrep -f 'MacOS/Cloppy' 2>/dev/null)"}; do
  print "info: other Cloppy instance $pid left alone"
done
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
STDERR_LEFT=$(wc -c < "$S/app-stderr.log" | tr -d ' ')
check T12-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "app wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr (should be none)"

# ---------------------------------------------------------------- T13 log format

BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
TOTALLINES=$(wc -l < "$LOG" | tr -d ' ')
check T13-log-format $(( BADLINES == 0 )) \
  "$BADLINES malformed line(s) out of $TOTALLINES (every line: ISO-8601 UTC prefix, single line)"

# ---------------------------------------------------------------- T14 echo noise

ECHO=$(grep -c 'ignored .*: already optimised' "$LOG")
check T14-no-echo-noise $(( ECHO == 0 )) \
  "$ECHO 'ignored …: already optimised' line(s) for files Cloppy optimised itself in T1/T2"

# ---------------------------------------------------------------- summary

print ""
print "J02: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
