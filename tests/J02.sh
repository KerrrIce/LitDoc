#!/bin/zsh
# J02 — PNG optimiser + folder watcher, headless (PLAN.md §9 "PNG quality" + "PNG, folder").
# Scratch folder /tmp/cloppy-J02 only; all pasteboard checks use the named pasteboard
# com.lez.cloppy.test-J02 — the user's real clipboard is never written or read (T11 reads only
# NSPasteboard.general.changeCount). Re-runnable: wipes the scratch folder at the start.
# J02b (2026-10-13): folder mode writes an optimised COPY into opt/ (--optimized-dir) and puts
# that copy on the pasteboard; the original in watch/ is never modified (bytes, dates, xattrs)
# and only gains the marker xattr. Logging is two grep-able lines per result: "source
# <original>" then "optimised <copy> … [folder]". No backups any more (T12: the backups dir
# is not even created). New checks: T1' (original untouched + copy in opt/), T2' (5 copies,
# originals untouched), T7' (unchanged copy, "Already optimal"), T7b (name clash " 2.png"),
# T7c (--watch == --optimized-dir refused, exit 64).
# J02b round 2: the copy is written BEFORE the original is tagged — a failed copy write
# (T7d: unwritable opt dir) leaves the original unmarked and retryable; a failed original
# tag removes the copy again. T7d covers the unwritable-dir case end to end.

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

urldecode() { printf '%b' "${1//\%/\\x}" }   # %20 → space, %E2%80%AF → U+202F (macOS puts a
                                              # narrow no-break space before AM/PM in screenshot names)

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
    --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 \
    --debug-no-drag-monitor "$@" \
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
OPT="$S/opt"                    # --optimized-dir as configured (NOT realpath'd: the copy's log
                                # lines, card paths and pasteboard URLs carry this spelling)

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
# J02b: the original stays untouched in watch/ (bytes, size, dates, xattrs — plus the marker);
# the optimised COPY lands in opt/ (tagged) and on the test pasteboard.

HIDDEN="$WATCH/.Screenshot-tmp.png"
cp "$REF" "$HIDDEN"
chmod u+w "$HIDDEN"
sleep 1.2   # the app must see (and ignore) the hidden temp file first, like screencapture's
BIRTH0=$(stat -f '%B' "$HIDDEN")
MTIME0=$(stat -f '%m' "$HIDDEN")
XATTRS0=$(xattr_names "$HIDDEN")
mv "$HIDDEN" "$WATCH/$REF_NAME"

if wait_for "optimised $OPT/$REF_NAME " 10; then
  check T1-optimised 1 "one 'optimised' line for the copy opt/$REF_NAME"
else
  check T1-optimised 0 "no 'optimised' line for opt/$REF_NAME within 10 s"
fi
sleep 1.5   # let error/extra lines surface too

parse_result "$OPT/$REF_NAME"
SIZE_NOW=$(stat -f %z "$OPT/$REF_NAME")
check T1-line-count $(( $(count_log "optimised $OPT/$REF_NAME ") == 1 \
                      && $(count_log "already optimal $OPT/$REF_NAME ") == 0 \
                      && $(count_log "error $WATCH/$REF_NAME") == 0 )) \
  "optimised=$(count_log "optimised $OPT/$REF_NAME ") already=$(count_log "already optimal $OPT/$REF_NAME ") error=$(count_log "error $WATCH/$REF_NAME")"
check T1-source-line $(( $(count_log "source $WATCH/$REF_NAME") == 1 )) \
  "one 'source' line naming the original ($(count_log "source $WATCH/$REF_NAME") found)"
check T1-hidden-ignored $(( $(count_log "source $HIDDEN") == 0 )) "hidden temp file got no source line"
NUM_OK=0; [[ $BEFORE == 486642 && $AFTER == $SIZE_NOW && $MODE == folder ]] && NUM_OK=1
check T1-numbers $NUM_OK "log says $BEFORE -> $AFTER bytes [$MODE], copy on disk $SIZE_NOW bytes (fixture 486642)"
check T1-expected-size $(( (AFTER >= 131000 && AFTER <= 136000) )) \
  "copy size $AFTER bytes (expected ≈133724 from png-research.md)"
check T1-percent $(( PCT == 73 )) "saving reported -$PCT% (expected -73%)"

# the original: untouched (bytes, size, dates, xattrs) apart from the marker xattr
ORIG_SHA=$(sha "$WATCH/$REF_NAME"); ORIG_SIZE=$(stat -f %z "$WATCH/$REF_NAME")
ORIG_SHA_OK=0; [[ $ORIG_SHA == $REF_SHA ]] && ORIG_SHA_OK=1
check T1-original-bytes $ORIG_SHA_OK "original byte-identical to the fixture (${ORIG_SHA:0:12}…)"
check T1-original-size $(( ORIG_SIZE == 486642 )) "original still $ORIG_SIZE bytes (486642)"
BIRTH1=$(stat -f '%B' "$WATCH/$REF_NAME"); MTIME1=$(stat -f '%m' "$WATCH/$REF_NAME")
check T1-original-dates $(( BIRTH0 == BIRTH1 && MTIME0 == MTIME1 )) \
  "original birth $BIRTH0 -> $BIRTH1, mtime $MTIME0 -> $MTIME1 (both unchanged)"
XATTRS1=$(xattr_names "$WATCH/$REF_NAME")
XATTRS_EXPECTED=$( { print -r -- "$XATTRS0"; print com.lez.cloppy.optimised; } | sort )
XA_OK=0; [[ $XATTRS1 == $XATTRS_EXPECTED ]] && XA_OK=1
check T1-original-xattrs $XA_OK "original xattrs = its $(print -r -- "$XATTRS0" | grep -c .) original name(s) + com.lez.cloppy.optimised"

# the copy: a valid optimised PNG in opt/, tagged
PW=$(sips_val pixelWidth "$OPT/$REF_NAME"); PH=$(sips_val pixelHeight "$OPT/$REF_NAME"); PD=$(sips_val dpiWidth "$OPT/$REF_NAME")
check T1-copy-pixels $(( PW == 3138 && PH == 662 )) "copy pixel size ${PW}x${PH} (fixture 3138x662)"
check T1-copy-dpi $(( ${PD%%.*} == 144 )) "copy dpiWidth $PD (pHYs kept, 144 dpi)"
T1_COPY_TAG=0; [[ $(xattr -p com.lez.cloppy.optimised "$OPT/$REF_NAME" 2>/dev/null) == true ]] && T1_COPY_TAG=1
check T1-copy-tagged $T1_COPY_TAG "copy carries com.lez.cloppy.optimised"

sleep 0.6   # pasteboard write is dispatched to the main thread just after the log line
PBOUT=$($PB "$PBNAME")
PBITEMS=$(pbfield "$PBOUT" items)
PBTYPES=$(pbfield "$PBOUT" item0-types)
PBSHA=$(pbfield "$PBOUT" item0-png-sha256)
PBSTR=$(pbfield "$PBOUT" item0-string)
PBURL=$(pbfield "$PBOUT" item0-fileurl)
check T1-pb-items $(( PBITEMS == 1 )) "pasteboard holds $PBITEMS item"
TY_OK=0; [[ $PBTYPES == "com.lez.cloppy.optimised,public.file-url,public.png,public.utf8-plain-text" ]] && TY_OK=1
check T1-pb-types $TY_OK "types: $PBTYPES"
PN_OK=0; [[ $PBSHA == $(sha "$OPT/$REF_NAME") ]] && PN_OK=1
check T1-pb-png $PN_OK "public.png sha256 == the COPY's sha256 ($(sha "$OPT/$REF_NAME"))"
ST_OK=0; [[ $PBSTR == "$OPT/$REF_NAME" && $(urldecode "$PBURL") == "file://$OPT/$REF_NAME" ]] && ST_OK=1
check T1-pb-copy $ST_OK "path + file URL point at the copy: $PBSTR"

# ---------------------------------------------------------------- T2 burst of 5
# J02b: 5 copies in opt/, originals in watch/ untouched.

for f in "${BURST[@]}"; do
  cp "$f" "$WATCH/${f:t}"
  chmod u+w "$WATCH/${f:t}"
done

BURST_OK=0
WAITED=0
while (( WAITED < 90 )); do
  BURST_OK=1
  for f in "${BURST[@]}"; do
    (( $(count_log "optimised $OPT/${f:t} ") == 1 )) || BURST_OK=0
  done
  (( BURST_OK )) && break
  sleep 1
  WAITED=$(( WAITED + 1 ))
done
NAMES_OK=1; SMALLER_OK=1; ORIGS_OK=1; DETAIL=""
for f in "${BURST[@]}"; do
  parse_result "$OPT/${f:t}"
  DETAIL="$DETAIL ${f:t}:$BEFORE->$AFTER"
  [[ $(count_log "optimised $OPT/${f:t} ") == 1 && -f "$OPT/${f:t}" ]] || NAMES_OK=0
  (( AFTER < BEFORE )) || SMALLER_OK=0
  [[ $(sha "$WATCH/${f:t}") == $(sha "$f") ]] || ORIGS_OK=0
done
check T2-five-lines $(( BURST_OK && NAMES_OK )) "one optimised line + copy in opt/ per file after ${WAITED}s:$DETAIL"
check T2-all-smaller $(( SMALLER_OK )) "every copy strictly smaller than its original:$DETAIL"
check T2-originals-untouched $(( ORIGS_OK )) "all 5 originals in watch/ byte-identical to their fixtures"

sleep 0.6
PBOUT=$($PB "$PBNAME")
PBSHA=$(pbfield "$PBOUT" item0-png-sha256)
PB_MATCH=0
for f in "${BURST[@]}"; do
  [[ $PBSHA == $(sha "$OPT/${f:t}") ]] && PB_MATCH=1
done
check T2-pb-last $(( $(pbfield "$PBOUT" items) == 1 && PB_MATCH == 1 )) \
  "pasteboard holds 1 item, one of the five copies (sha ${PBSHA:0:12}…)"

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
  (( $(count_log "source $p") == 0 && $(count_log "error $p") == 0 )) || IGN_NOLINES=0
  [[ ! -e "$OPT/${p:t}" ]] || IGN_NOLINES=0   # no copy written for an ignored file either
  IGN_DETAIL="$IGN_DETAIL ${p:t}"
done
check T3-byte-identical $(( IGN_UNCHANGED )) "all 6 ignored files byte-identical after 7 s (incl. a rescan)"
check T3-no-result-lines $(( IGN_NOLINES )) "no source/error line and no copy in opt/ for any of them"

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
  (( $(count_log "optimised $OPT/slow.png ") == 1 )) && { SLOW_OK=1; break }
  sleep 1
  WAITED=$(( WAITED + 1 ))
done
sleep 1
parse_result "$OPT/slow.png"
SLOW_ERRORS=$(count_log "error $WATCH/slow.png")
check T5-one-line $(( SLOW_OK && $(count_log "optimised $OPT/slow.png ") == 1 )) \
  "exactly one optimised line for the slow.png copy after ${WAITED}s ($BEFORE -> $AFTER bytes)"
check T5-no-error-lines $(( SLOW_ERRORS == 0 )) \
  "$SLOW_ERRORS error line(s) for slow.png (IEND check keeps the truncated first half out of the optimiser)"
PW=$(sips_val pixelWidth "$OPT/slow.png"); PH=$(sips_val pixelHeight "$OPT/slow.png")
check T5-valid-png $(( PW == 3138 && PH == 662 )) "copy is a valid PNG, ${PW}x${PH} (fixture 3138x662)"
SLOW_ORIG=0; [[ $(sha "$WATCH/slow.png") == $REF_SHA ]] && SLOW_ORIG=1
check T5-original-untouched $SLOW_ORIG "slow.png original in watch/ byte-identical to the fixture"

# ---------------------------------------------------------------- T6 missed event (rescan only)

stop_app_checked T6-stop
start_app --debug-no-fsevents
wait_for "fsevents disabled" 10
cp "${BURST[4]}" "$WATCH/missed.png"
chmod u+w "$WATCH/missed.png"
wait_for "found by rescan $WATCH/missed.png" 12
check T6-rescan-found $(( $(count_log "found by rescan $WATCH/missed.png") >= 1 )) \
  "'found by rescan' line for missed.png (count $(count_log "found by rescan $WATCH/missed.png"))"
wait_for "optimised $OPT/missed.png " 20
check T6-optimised $(( $(count_log "optimised $OPT/missed.png ") == 1 )) \
  "missed.png copy in opt/ without FSEvents (count $(count_log "optimised $OPT/missed.png "))"

# ---------------------------------------------------------------- T7 already optimal
# J02b: not smaller -> an unchanged copy in opt/, the original tagged and untouched.

cp "$OPT/$REF_NAME" "$WATCH/notsmaller.png"   # the T1 output: already pngquant+oxipng-optimised
chmod u+w "$WATCH/notsmaller.png"
xattr -d com.lez.cloppy.optimised "$WATCH/notsmaller.png" 2>/dev/null
T7_INPUT_SHA=$(sha "$OPT/$REF_NAME")

T7_MODE=none
WAITED=0
while (( WAITED < 25 )); do
  grep -qF "already optimal $OPT/notsmaller.png " "$LOG" && { T7_MODE=already; break }
  grep -qF "optimised $OPT/notsmaller.png " "$LOG" && { T7_MODE=optimised; break }
  sleep 0.5
  WAITED=$(( WAITED + 0.5 ))
done
sleep 0.5
if [[ $T7_MODE == already ]]; then
  T7_COPY_OK=0; [[ $(sha "$OPT/notsmaller.png") == $T7_INPUT_SHA ]] && T7_COPY_OK=1
  print "info T7 — observed: 'already optimal' (copy byte-identical to the input: $T7_COPY_OK)"
else
  parse_result "$OPT/notsmaller.png"
  T7_COPY_OK=$(( AFTER < BEFORE ))
  print "info T7 — observed: tiny saving $BEFORE -> $AFTER bytes"
fi
T7_ORIG_TAG=0; [[ $(xattr -p com.lez.cloppy.optimised "$WATCH/notsmaller.png" 2>/dev/null) == true ]] && T7_ORIG_TAG=1
check T7-original-tagged $T7_ORIG_TAG "original in watch/ carries com.lez.cloppy.optimised (mode: $T7_MODE)"
T7_COPY_TAG=0; [[ $(xattr -p com.lez.cloppy.optimised "$OPT/notsmaller.png" 2>/dev/null) == true ]] && T7_COPY_TAG=1
check T7-copy-tagged $T7_COPY_TAG "copy in opt/ tagged too (mode: $T7_MODE)"
T7_SRC=0; [[ $(count_log "source $WATCH/notsmaller.png") == 1 ]] && T7_SRC=1
check T7-source-line $T7_SRC "one 'source' line naming the original (mode: $T7_MODE)"
if [[ $T7_MODE == already ]]; then
  check T7-copy-unchanged $T7_COPY_OK "unchanged copy in opt/, byte-identical to the input ('Already optimal')"
  T7_ORIG_OK=0; [[ $(sha "$WATCH/notsmaller.png") == $T7_INPUT_SHA ]] && T7_ORIG_OK=1
  check T7-original-unchanged $T7_ORIG_OK "original in watch/ byte-identical to the input"
else
  check T7-smaller $T7_COPY_OK "copy still strictly smaller ($BEFORE -> $AFTER)"
fi

# ---------------------------------------------------------------- T7b name clash (J02b)
# The same screenshot name arriving twice — the second time after the first was removed from
# the watch folder and re-added under the same name — must land as "<name> 2.png" next to the
# first copy.

CLASH_BASE=${REF_NAME:r}
rm -f "$WATCH/$REF_NAME"   # the T1 original leaves; its copy opt/<name>.png stays
cp "$REF" "$WATCH/$REF_NAME"
chmod u+w "$WATCH/$REF_NAME"
if wait_for "optimised $OPT/$CLASH_BASE 2.png " 15; then
  CLASH_OK=1
else
  CLASH_OK=0
fi
CLASH_OK=$(( CLASH_OK && $(count_log "optimised $OPT/$CLASH_BASE 2.png ") == 1 ))
CLASH_BOTH=0; [[ -f "$OPT/$CLASH_BASE.png" && -f "$OPT/$CLASH_BASE 2.png" ]] && CLASH_BOTH=1
check T7b-clash-name $(( CLASH_OK && CLASH_BOTH )) \
  "same name twice -> '$CLASH_BASE 2.png' alongside '$CLASH_BASE.png'"

# ---------------------------------------------------------------- T7c same-folder guard (J02b)
# --watch and --optimized-dir resolving to the same folder must refuse to start (exit 64).

"$APP_BIN" --watch "$S/watch" --optimized-dir "$S/watch" --log "$S/guard.log" \
  >/dev/null 2> "$S/guard.err"
GUARD_RC=$?
GUARD_MSG=0; grep -q "must not be the same folder" "$S/guard.err" && GUARD_MSG=1
check T7c-same-folder $(( GUARD_RC == 64 && GUARD_MSG )) \
  "--watch == --optimized-dir refused: exit $GUARD_RC, message: $(head -1 "$S/guard.err")"
"$APP_BIN" --watch "$WATCH" --optimized-dir "$WATCH/" --log "$S/guard.log" \
  >/dev/null 2> "$S/guard2.err"
GUARD2_RC=$?
check T7c-trailing-slash $(( GUARD2_RC == 64 )) "trailing-slash + realpath'd variant refused too (exit $GUARD2_RC)"
"$APP_BIN" --watch "$WATCH" --optimized-dir "$S/opt" --log "$S/guard.log" --print-config \
  >/dev/null 2>&1
GUARD3_RC=$?
check T7c-different-ok $(( GUARD3_RC == 0 )) "different folders still accepted (exit $GUARD3_RC)"

# ---------------------------------------------------------------- T7d unwritable opt dir (J02b r2)
# When the copy cannot be written (no access to the optimized dir), the original must keep
# NO marker and nothing may land in opt/; once the dir is writable again, the (touched, so
# changed) file is retried and gets its copy plus the marker.

stop_app_checked T7d-stop
mkdir -p "$S/opt2"
chmod 555 "$S/opt2"          # a FRESH opt dir the app cannot write into
start_app --optimized-dir "$S/opt2"   # the last --optimized-dir wins
wait_started 10
cp "${BURST[2]}" "$WATCH/nodir.png"
chmod u+w "$WATCH/nodir.png"
if wait_for "error $WATCH/nodir.png" 15; then
  check T7d-error-line 1 "error line: $(grep -F "error $WATCH/nodir.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-90)…"
else
  check T7d-error-line 0 "no error line for nodir.png within 15 s"
fi
sleep 1
T7D_UNTAGGED=0; [[ $(xattr -p com.lez.cloppy.optimised "$WATCH/nodir.png" 2>/dev/null) != true ]] && T7D_UNTAGGED=1
check T7d-original-untagged $T7D_UNTAGGED "original carries NO marker after the failed write"
T7D_NOCOPY=0; [[ ! -e "$S/opt2/nodir.png" ]] && T7D_NOCOPY=1
check T7d-no-copy $T7D_NOCOPY "nothing written to opt2/"
T7D_CANNOT=0; grep -qF "cannot write into $S/opt2" "$LOG" && T7D_CANNOT=1
check T7d-cannot-write $T7D_CANNOT "the error names the write failure (J10: the copy is now staged in a hidden .cloppy-*.tmp inside the dir, so the error names the dir)"

chmod 755 "$S/opt2"
touch "$WATCH/nodir.png"   # changed: the failure memory releases it
if wait_for "optimised $S/opt2/nodir.png " 20; then
  check T7d-retried 1 "nodir.png retried after the dir became writable"
else
  check T7d-retried 0 "nodir.png not retried within 20 s"
fi
sleep 0.5
T7D_TAGGED=0; [[ $(xattr -p com.lez.cloppy.optimised "$WATCH/nodir.png" 2>/dev/null) == true ]] && T7D_TAGGED=1
check T7d-original-tagged $T7D_TAGGED "original now carries the marker"
T7D_COPY=0; [[ -f "$S/opt2/nodir.png" && $(xattr -p com.lez.cloppy.optimised "$S/opt2/nodir.png" 2>/dev/null) == true ]] && T7D_COPY=1
check T7d-copy-there $T7D_COPY "copy in opt2/, tagged ($(stat -f %z "$S/opt2/nodir.png" 2>/dev/null) bytes)"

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
OUT1=$("$APP_BIN" --optimise-copy "$REF" --optimized-dir "$S/opt9" --cache-dir "$S/cache" --log "$LOG")
RC1=$?
OUT2=$("$APP_BIN" --optimise-copy "$REF" --optimized-dir "$S/opt9" --cache-dir "$S/cache" --log "$LOG")
RC2=$?
check T9-exit0 $(( RC1 == 0 && RC2 == 0 )) "both one-shot runs exited 0 (rc $RC1, $RC2)"
T9S_OK=0; [[ $OUT1 == "$S/opt9/$T9_BASE.png" && $OUT2 == "$S/opt9/$T9_BASE 2.png" ]] && T9S_OK=1
check T9-stdout $T9S_OK "stdout names the outputs: '$OUT1' / '$OUT2'"
SZ1=$(stat -f %z "$S/opt9/$T9_BASE.png" 2>/dev/null || echo 0)
SZ2=$(stat -f %z "$S/opt9/$T9_BASE 2.png" 2>/dev/null || echo 0)
check T9-files $(( SZ1 > 0 && SZ2 > 0 && SZ1 < 486642 && SZ2 < 486642 )) \
  "both files exist and are smaller: $SZ1 and $SZ2 bytes (< 486642)"
T9T_OK=0
[[ $(xattr -p com.lez.cloppy.optimised "$S/opt9/$T9_BASE.png" 2>/dev/null) == true ]] && \
[[ $(xattr -p com.lez.cloppy.optimised "$S/opt9/$T9_BASE 2.png" 2>/dev/null) == true ]] && T9T_OK=1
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
NOBK=0; [[ ! -e "$S/cache/backups" ]] && NOBK=1
check T12-no-backups-dir $NOBK "cache/backups no longer created (J02b: no backups — the original is the backup)"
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
# The sandbox_extension_* lines are the (sandboxed) test parent's exec bookkeeping, not
# Cloppy's output (J06 filtered the consume flavour; since J16 the app is launched through
# the build symlink, which also trips the issue_file_to_process flavour).
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check T12-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "app wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr (should be none)"

# ---------------------------------------------------------------- T13 log format

BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
TOTALLINES=$(wc -l < "$LOG" | tr -d ' ')
check T13-log-format $(( BADLINES == 0 )) \
  "$BADLINES malformed line(s) out of $TOTALLINES (every line: ISO-8601 UTC prefix, single line)"
check T15-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"

# ---------------------------------------------------------------- T14 echo noise

ECHO=$(grep -c 'ignored .*: already optimised' "$LOG")
check T14-no-echo-noise $(( ECHO == 0 )) \
  "$ECHO 'ignored …: already optimised' line(s) for files Cloppy optimised itself in T1/T2"

# ---------------------------------------------------------------- summary

print ""
print "J02: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
