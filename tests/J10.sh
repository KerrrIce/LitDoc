#!/bin/zsh
# J10 — the audit fixes (job J10, brief /tmp/cloppy-qc/briefs/J10.md; findings A01–A06, A09,
# A10 of notes/audit-2026-10-13-gpt-6-sol.md + two small items). Scratch folder /tmp/cloppy-J10
# only; the named pasteboard com.lez.litdoc.test-J10 keeps everything off the real clipboard.
# The REAL install stays untouched: its pid is recorded read-only (the live agent is
# com.lez.litdoc since the 2026-10-19 install; the retired com.lez.cloppy agent must stay
# unloaded — both are checked) at the start (launchctl print) and verified at the end; the
# installer checks run under a fake
# HOME with a launchctl shim that only logs, so no real launchctl/launchd is ever invoked.
# Tests stop only the instances they started. Checks:
#   N1/N2  symlink sources (absolute + relative) refused by --optimise-copy (A01)
#   N3     a symlink in a watched folder is skipped (A01, watch mode)
#   N4     24 concurrent one-shots, one shared optimized dir: 24 distinct, correct files (A02)
#   N5     a pre-existing <name>.png is never replaced (A02)
#   N6     --debug-fail tag-copy|publish|tag-original: error, nothing left behind (A06)
#   N7     stale .cloppy-*.tmp in the optimized dir removed at startup (A02)
#   N8     a hung pngquant is killed after --tool-timeout; the queue carries on (A04)
#   N9     a tool flooding 50 MB of stderr: bounded capture, no hang (A04)
#   N10    a file that grows past 50 MB after acceptance fails "too large" (A09)
#   N11–N13 installer pairing rule: --label/--prefix only together, never the live label (A03)
#   N14    test installs never share the real watch/cache/log/optimized paths; XML escaping (A10)
#   N15    bootout only after the new plist lints; unlintable plist leaves the old job alone (A10)
#   N16    a screen-parameter change with no card on screen does/ logs nothing (small #7)

set -u

ROOT=${0:A:h:h}   # …/tests/J10.sh → repository root (build.sh, Sources/, install.sh, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J10
PBNAME=com.lez.litdoc.test-J10
LOG=$S/litdoc.log
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded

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

wait_for() {  # wait_for <fixed string> <timeout seconds> — greps the log until found (wall clock)
  local pattern=$1
  local timeout=${2:-10}
  local deadline=$(( $(date +%s) + timeout ))
  while (( $(date +%s) < deadline )); do
    grep -qF -- "$pattern" "$LOG" && return 0
    sleep 0.25
  done
  grep -qF -- "$pattern" "$LOG"
}

count_log() { grep -cF -- "$1" "$LOG" }   # 0 when absent (grep prints 0, exit 1 — fine)

sha() { shasum -a 256 -- "$1" 2>/dev/null | awk '{print $1}' }

wait_started() {  # the NEXT "started LitDoc" line; the before-count comes from start_app
  local before=$STARTED_AT_COUNT after
  local timeout=${1:-15}
  local deadline=$(( $(date +%s) + timeout ))
  while (( $(date +%s) < deadline )); do
    after=$(grep -c 'started LitDoc' "$LOG")
    (( after > before )) && return 0
    sleep 0.25
  done
  after=$(grep -c 'started LitDoc' "$LOG")
  (( after > before ))
}

STARTED_AT_COUNT=0
start_app() {  # start_app [extra args…] — manual instance; $WATCH/$OPT/$TAG set the folders.
  # The before-count is taken BEFORE the launch: a warm app can log its started line faster
  # than any count taken after it, which would make wait_started wait for a line already there.
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  "$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache-$TAG" --log "$LOG" \
    --optimized-dir "$OPT" --pasteboard "$PBNAME" --rescan-interval 5 \
    --debug-no-drag-monitor "$@" \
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

cards_count() {  # posts a dump, prints the newest "cards <n>" count ("" when none logged yet)
  "$S/postdebug" dump >/dev/null 2>&1
  sleep 0.5
  grep -E 'Z cards [0-9]+$' "$LOG" | tail -1 | awk '{print $NF}'
}

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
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

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)
[[ -f $REF ]] || { print "FAIL setup — reference fixture not found: $REF"; exit 1 }
typeset -a FIXTURES   # the six fixtures over 50 KB (486642/159754/238814/614249/237177/145550)
for f in "$FIX"/*.png(N); do
  (( $(stat -f %z "$f") > 50000 )) && FIXTURES+=("$f")
done
check S1 $(( ${#FIXTURES[@]} == 6 )) "${#FIXTURES[@]} fixtures over 50 KB found (need 6)"

# ---------------------------------------------------------------- N1/N2 symlink sources (A01)
# An already-optimal PNG with a tEXt chunk, reached through a symlink: --optimise-copy must
# refuse it (rc != 0, "not a regular file"), write nothing anywhere, and leave the TARGET
# untouched (sha256, size, mtime, birth). Built like /tmp/cloppy-qc/audit-verify/a01.sh.

SYM=$S/symlink
rm -rf "$SYM"; mkdir -p "$SYM/in" "$SYM/out" "$SYM/cache" "$SYM/pre"
cp "$REF" "$SYM/in/fixture.png"
"$APP_BIN" --optimise-copy "$SYM/in/fixture.png" --optimized-dir "$SYM/pre" \
  --cache-dir "$SYM/cache" --log "$SYM/pre.log" >/dev/null 2>&1
python3 -I - "$SYM/pre/fixture.png" "$SYM/in/target.png" <<'PY'
import sys, zlib, struct
d = open(sys.argv[1], 'rb').read()
body = b'tEXt' + b'Comment\x00test'
chunk = struct.pack('>I', len(body) - 4) + body + struct.pack('>I', zlib.crc32(body) & 0xffffffff)
open(sys.argv[2], 'wb').write(d[:-12] + chunk + d[-12:])
PY
ln -s "$SYM/in/target.png" "$SYM/in/link.png"          # absolute
ln -s "target.png" "$SYM/in/rlink.png"                 # relative, same folder

for N in 1 2; do
  case $N in
    1) LINK=$SYM/in/link.png; DESC=absolute ;;
    2) LINK=$SYM/in/rlink.png; DESC=relative ;;
  esac
  T_SHA=$(sha "$SYM/in/target.png"); T_SIZE=$(stat -f %z "$SYM/in/target.png")
  T_MTIME=$(stat -f %m "$SYM/in/target.png"); T_BIRTH=$(stat -f %B "$SYM/in/target.png")
  ERR=$("$APP_BIN" --optimise-copy "$LINK" --optimized-dir "$SYM/out" \
        --cache-dir "$SYM/cache" --log "$LOG" 2>&1 >/dev/null)
  RC=$?
  T_SHA2=$(sha "$SYM/in/target.png"); T_SIZE2=$(stat -f %z "$SYM/in/target.png")
  T_MTIME2=$(stat -f %m "$SYM/in/target.png"); T_BIRTH2=$(stat -f %B "$SYM/in/target.png")
  N_REFUSED=0; [[ $RC != 0 ]] && grep -q "not a regular file" <<< "$ERR" && N_REFUSED=1
  check "N$N-refused" $N_REFUSED "$DESC symlink: rc=$RC, stderr: $(head -c 120 <<< "$ERR")"
  N_BYTES=0; [[ $T_SHA == $T_SHA2 && $T_SIZE == $T_SIZE2 ]] && N_BYTES=1
  check "N$N-target-bytes" $N_BYTES \
    "$DESC symlink target unchanged: $T_SIZE -> $T_SIZE2 bytes, sha ${T_SHA:0:12} -> ${T_SHA2:0:12}"
  check "N$N-target-dates" $(( T_MTIME == T_MTIME2 && T_BIRTH == T_BIRTH2 )) \
    "$DESC symlink target mtime $T_MTIME -> $T_MTIME2, birth $T_BIRTH -> $T_BIRTH2"
  check "N$N-nothing-written" $(( $(ls -A "$SYM/out" | wc -l | tr -d ' ') == 0 )) \
    "$DESC symlink: out dir holds '$(ls -A "$SYM/out" | tr '\n' ' ')'; work left with $(ls -A "$SYM/cache/work" | wc -l | tr -d ' ') entries"
done

# ---------------------------------------------------------------- N3 symlink in a watched folder (A01)
# Watch mode: a symlink appearing in the watched folder is skipped entirely (no source line,
# no copy, no error) and its target stays untouched.

N3=$S/n3
rm -rf "$N3"; mkdir -p "$N3/watch" "$N3/opt" "$N3/cache"
WATCH=$(realpath "$N3/watch"); OPT=$N3/opt; TAG=n3
cp "$SYM/in/target.png" "$N3/watch-target.png"
ln -s "$N3/watch-target.png" "$N3/watch/dropped-link.png"
T_SHA=$(sha "$N3/watch-target.png"); T_SIZE=$(stat -f %z "$N3/watch-target.png")
T_MTIME=$(stat -f %m "$N3/watch-target.png")
start_app
wait_started 15 || check N3-start 0 "app did not start"
sleep 6   # an FSEvents event plus at least one rescan at 5 s
T_SHA2=$(sha "$N3/watch-target.png"); T_SIZE2=$(stat -f %z "$N3/watch-target.png")
T_MTIME2=$(stat -f %m "$N3/watch-target.png")
N3_LINES=$(( $(count_log "source $WATCH/dropped-link.png") + $(count_log "error $WATCH/dropped-link.png") ))
N3_TARGET_OK=0; [[ $T_SHA == $T_SHA2 && $T_SIZE == $T_SIZE2 && $T_MTIME == $T_MTIME2 ]] && N3_TARGET_OK=1
check N3-skipped $(( N3_LINES == 0 && $(ls -A "$N3/opt" | wc -l | tr -d ' ') == 0 )) \
  "watched symlink: $N3_LINES result/error lines, opt holds '$(ls -A "$N3/opt" | tr '\n' ' ')'"
check N3-target-unchanged $N3_TARGET_OK \
  "target via watched symlink: $T_SIZE -> $T_SIZE2 bytes, mtime $T_MTIME -> $T_MTIME2, sha ${T_SHA:0:12} -> ${T_SHA2:0:12}"
stop_app_checked N3-stop

# ---------------------------------------------------------------- N4 concurrent one-shots (A02)
# 24 simultaneous --optimise-copy processes, six different fixtures copied cyclically to
# race/in-<n>/same.png, one shared --optimized-dir: all succeed, every run gets its OWN
# name (24 distinct paths, 24 files), and each file's size equals a serial run of the same
# fixture (a lost result would leave somebody else's bytes under the reported name).

RACE=$S/race
rm -rf "$RACE"; mkdir -p "$RACE/serial-out" "$RACE/out" "$RACE/cache"
typeset -a SERIAL_SIZE
for i in {1..6}; do
  OUT=$("$APP_BIN" --optimise-copy "${FIXTURES[i]}" --optimized-dir "$RACE/serial-out" \
        --cache-dir "$RACE/cache" --log "$LOG")
  SERIAL_SIZE[i]=$(stat -f %z "$OUT" 2>/dev/null || echo 0)
done
N4_BASE=0; [[ ${(j.:.)SERIAL_SIZE[@]} != "0.0.0.0.0.0" ]] && N4_BASE=1
check N4-serial-baseline $N4_BASE "serial reference sizes: ${SERIAL_SIZE[*]} bytes"

for n in {0..23}; do
  mkdir -p "$RACE/in-$n"
  cp "${FIXTURES[$(( n % 6 + 1 ))]}" "$RACE/in-$n/same.png"
done
for n in {0..23}; do
  ( "$APP_BIN" --optimise-copy "$RACE/in-$n/same.png" --optimized-dir "$RACE/out" \
      --cache-dir "$RACE/cache" --log "$LOG" > "$RACE/out-$n.txt" 2> "$RACE/err-$n.txt"
    echo $? > "$RACE/rc-$n.txt" ) &
done
wait
N4_RC_OK=1; N4_RC_DETAIL=""
for n in {0..23}; do
  RC_N=$(<"$RACE/rc-$n.txt")
  [[ $RC_N == 0 ]] || { N4_RC_OK=0; N4_RC_DETAIL="$N4_RC_DETAIL n=$n:rc$RC_N"; }
done
check N4-all-exit0 $N4_RC_OK "all 24 concurrent runs exited 0 (problems:${N4_RC_DETAIL:- none})"
DISTINCT=$(cat "$RACE"/out-*.txt | sort -u | grep -c .)
check N4-distinct-paths $(( DISTINCT == 24 )) "$DISTINCT distinct reported paths out of 24 runs"
check N4-24-files $(( $(ls "$RACE/out" | grep -c '\.png$') == 24 )) \
  "$(ls "$RACE/out" | grep -c '\.png$') files in the shared out dir (need 24)"
N4_SIZE_OK=1; N4_SIZE_DETAIL=""
for n in {0..23}; do
  REPORTED=$(<"$RACE/out-$n.txt")
  WANT=${SERIAL_SIZE[$(( n % 6 + 1 ))]}
  GOT=$(stat -f %z "$REPORTED" 2>/dev/null || echo missing)
  [[ $GOT == $WANT ]] || { N4_SIZE_OK=0; N4_SIZE_DETAIL="$N4_SIZE_DETAIL n=$n:$GOT!=$WANT"; }
done
check N4-each-correct-size $N4_SIZE_OK \
  "every reported file holds its own fixture's result (${N4_SIZE_DETAIL:-all 24 match the serial sizes})"
check N4-no-temp-left $(( $(ls -A "$RACE/out" | grep -c '^\.cloppy-.*\.tmp$') == 0 )) \
  "no .cloppy-*.tmp left in the shared out dir ($(ls -A "$RACE/out" | grep -c '^\.cloppy-') hidden leftovers)"

# ---------------------------------------------------------------- N5 a pre-existing name is never replaced (A02)

N5=$S/n5
rm -rf "$N5"; mkdir -p "$N5/out" "$N5/cache"
printf 'previous copy, do not touch' > "$N5/out/meta.png"
N5_SHA=$(sha "$N5/out/meta.png")
N5_EXIST_OK=0; [[ $(sha "$N5/out/meta.png") == $N5_SHA ]] && N5_EXIST_OK=1
cp "${FIXTURES[1]}" "$N5/meta.png"
OUT=$("$APP_BIN" --optimise-copy "$N5/meta.png" --optimized-dir "$N5/out" \
      --cache-dir "$N5/cache" --log "$LOG" 2>/dev/null)
RC=$?
N5_NAME=0; [[ $OUT == "$N5/out/meta 2.png" ]] && N5_NAME=1
check N5-clash-name $(( RC == 0 && N5_NAME )) "pre-existing meta.png -> new copy at: $OUT (rc=$RC)"
check N5-existing-untouched $N5_EXIST_OK \
  "the pre-existing meta.png is byte-identical ($(stat -f %z "$N5/out/meta.png") bytes, 'previous copy…')"
N5_NEW=0; [[ -f "$N5/out/meta 2.png" ]] && N5_NEW=1
check N5-new-file-ok $N5_NEW "the new copy exists alongside it"

# ---------------------------------------------------------------- N6 --debug-fail steps (A06)
# tag-copy and publish (one-shot): the step fails -> error, and NOTHING stays in the output
# folder (no .png, no .cloppy-*.tmp). tag-original (watch mode): same, plus the original
# keeps no marker (the published copy is removed again, exactly like a real tag failure).

for STEP in tag-copy publish; do
  N6=$S/n6-$STEP
  rm -rf "$N6"; mkdir -p "$N6/out" "$N6/cache"
  cp "${FIXTURES[2]}" "$N6/src.png"
  N6_SHA=$(sha "$N6/src.png")
  ERR=$("$APP_BIN" --optimise-copy "$N6/src.png" --optimized-dir "$N6/out" \
        --cache-dir "$N6/cache" --log "$LOG" --debug-fail "$STEP" 2>&1 >/dev/null)
  RC=$?
  N6_ERR=0; [[ $RC != 0 ]] && grep -q "debug-fail $STEP" <<< "$ERR" && N6_ERR=1
  N6_SRC_OK=0; [[ $(sha "$N6/src.png") == $N6_SHA ]] && N6_SRC_OK=1
  check "N6-$STEP-error" $N6_ERR "$STEP: rc=$RC, stderr: $(head -c 100 <<< "$ERR")"
  check "N6-$STEP-nothing-left" $(( $(ls -A "$N6/out" | wc -l | tr -d ' ') == 0 )) \
    "$STEP: out dir left with $(ls -A "$N6/out" | wc -l | tr -d ' ') entries: '$(ls -A "$N6/out" | tr '\n' ' ')'"
  check "N6-$STEP-source-unchanged" $N6_SRC_OK "$STEP: source byte-identical"
done

N6O=$S/n6-tag-original
rm -rf "$N6O"; mkdir -p "$N6O/watch" "$N6O/out" "$N6O/cache"
WATCH=$(realpath "$N6O/watch"); OPT=$N6O/out; TAG=n6
cp "${FIXTURES[2]}" "$N6O/watch/tagorig.png"
chmod u+w "$N6O/watch/tagorig.png"   # J13: a WRITABLE source — the debug injection must
                                     # come BEFORE the real setxattr, or the marker survives
                                     # the simulated failure (audit-2's test-injection note)
N6O_SHA=$(sha "$N6O/watch/tagorig.png")
start_app --debug-fail tag-original
wait_started 15
if wait_for "error $WATCH/tagorig.png" 20; then
  check N6-tag-original-error 1 "error line: $(grep -F "error $WATCH/tagorig.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-100)"
else
  check N6-tag-original-error 0 "no error line for tagorig.png within 20 s"
fi
sleep 1
N6O_TAGGED=0; [[ $(xattr -p com.lez.litdoc.optimised "$N6O/watch/tagorig.png" 2>/dev/null) == true ]] && N6O_TAGGED=1
N6O_SRC_OK=0; [[ $(sha "$N6O/watch/tagorig.png") == $N6O_SHA ]] && N6O_SRC_OK=1
check N6-tag-original-nothing-left $(( $(ls -A "$N6O/out" | wc -l | tr -d ' ') == 0 )) \
  "tag-original (watch mode): out dir left with $(ls -A "$N6O/out" | wc -l | tr -d ' ') entries: '$(ls -A "$N6O/out" | tr '\n' ' ')'"
check N6-tag-original-untagged $(( N6O_TAGGED == 0 )) "the original carries NO marker after the failed tag"
check N6-tag-original-source-unchanged $N6O_SRC_OK \
  "original byte-identical after the failed tag"
stop_app_checked N6-stop

# ---------------------------------------------------------------- N7/N7b/N7c stale temps at startup (A02)
# Only temps left over by an interrupted run (mtime > 10 min ago) are swept: a FRESH
# .cloppy-*.tmp belongs to a run in progress (maybe another process) and must survive; and
# the sweep runs only after the single-instance lock is taken, so an instance about to exit
# 75 (another LitDoc owns the cache) removes nothing at all.

OLD_TS=$(date -v-1H +%Y%m%d%H%M.%S)   # one hour ago, for `touch -t`
N7=$S/n7
rm -rf "$N7"; mkdir -p "$N7/watch" "$N7/opt" "$N7/cache"
printf 'stale one' > "$N7/opt/.cloppy-x.tmp"
printf 'stale two' > "$N7/opt/.cloppy-6C9E2E11-1111-4222-8333-444455556666.tmp"
printf 'fresh run' > "$N7/opt/.cloppy-new.tmp"   # mtime now: an in-flight temp must survive
touch -t "$OLD_TS" "$N7/opt/.cloppy-x.tmp" "$N7/opt/.cloppy-6C9E2E11-1111-4222-8333-444455556666.tmp"
printf 'not cloppy' > "$N7/opt/.cloppy-keep.tmpx"   # wrong suffix: must survive
printf 'keep me'    > "$N7/opt/keep.txt"
cp "${FIXTURES[3]}" "$N7/opt/real.png"
WATCH=$(realpath "$N7/watch"); OPT=$N7/opt; TAG=n7
start_app
wait_started 15
sleep 1.5   # the startup cleanup runs before the first watch log line settles
N7_REMOVED=$(count_log "removed leftover temp")
N7_OLD_GONE=0
[[ ! -e "$N7/opt/.cloppy-x.tmp" && ! -e "$N7/opt/.cloppy-6C9E2E11-1111-4222-8333-444455556666.tmp" ]] && N7_OLD_GONE=1
N7_OTHER_OK=0
[[ $(cat "$N7/opt/.cloppy-keep.tmpx" 2>/dev/null) == "not cloppy" \
   && $(cat "$N7/opt/keep.txt" 2>/dev/null) == "keep me" \
   && -f "$N7/opt/real.png" ]] && N7_OTHER_OK=1
check N7-stale-removed $(( N7_REMOVED == 2 && N7_OLD_GONE )) \
  "$N7_REMOVED 'removed leftover temp' lines, the two OLD temps gone=$N7_OLD_GONE (need exactly the 2 old ones removed)"
N7B_FRESH=0; [[ $(cat "$N7/opt/.cloppy-new.tmp" 2>/dev/null) == "fresh run" ]] && N7B_FRESH=1
check N7b-fresh-survives $N7B_FRESH \
  "the fresh .cloppy-new.tmp (mtime now — a run in progress) is untouched"
check N7-others-untouched $N7_OTHER_OK ".cloppy-keep.tmpx, keep.txt and real.png all untouched"
stop_app_checked N7-stop

# N7c: a second instance on the SAME cache exits 75 and sweeps nothing (plant the temp
# only after the first instance is running, so the exiting one is the only possible sweeper)
N7C=$S/n7c
rm -rf "$N7C"; mkdir -p "$N7C/watch" "$N7C/opt"
WATCH=$(realpath "$N7C/watch"); OPT=$N7C/opt; TAG=n7c
start_app
wait_started 15
printf 'old temp' > "$N7C/opt/.cloppy-old.tmp"
touch -t "$OLD_TS" "$N7C/opt/.cloppy-old.tmp"
"$APP_BIN" --watch "$WATCH" --cache-dir "$S/cache-n7c" --log "$LOG" \
  --optimized-dir "$OPT" --pasteboard "$PBNAME" --rescan-interval 5 \
  --debug-no-drag-monitor > "$N7C/second-out.txt" 2> "$N7C/second-err.txt" &
N7C_PID=$!
APP_PIDS+=($N7C_PID)
wait $N7C_PID
N7C_RC=$?
N7C_MSG=0; grep -q "another LitDoc is running on $S/cache-n7c" "$N7C/second-err.txt" && N7C_MSG=1
check N7c-second-exits75 $(( N7C_RC == 75 && N7C_MSG )) \
  "second instance on the same cache: exit $N7C_RC, stderr: $(head -1 "$N7C/second-err.txt" | cut -c1-80)"
N7C_KEPT=0; [[ $(cat "$N7C/opt/.cloppy-old.tmp" 2>/dev/null) == "old temp" ]] && N7C_KEPT=1
check N7c-sweeps-nothing $N7C_KEPT \
  "the old .cloppy-old.tmp is still there — an instance about to exit 75 removes nothing"
stop_app_checked N7c-stop

# ---------------------------------------------------------------- N8 hung tool (A04)
# Fake tools dir: its pngquant execs the real one unless the hang flag exists (then it
# records its PID and sleeps). --tool-timeout 2 must kill it, fail the file with "pngquant
# timed out after 2 s" within 6 s, and the SAME queue must optimise the next file normally.

N8=$S/n8
rm -rf "$N8"; mkdir -p "$N8/watch" "$N8/opt" "$N8/cache" "$N8/tools"
cat > "$N8/tools/pngquant" <<'FAKE'
#!/bin/zsh
# J10 fake pngquant: hang (and record the pid) while the flag exists, else the real tool
if [[ -e /tmp/cloppy-J10/hang ]]; then
  print -r -- $$ > /tmp/cloppy-J10/hang.pid
  exec sleep 1000
fi
exec /opt/homebrew/bin/pngquant "$@"
FAKE
chmod +x "$N8/tools/pngquant"
ln -s /opt/homebrew/bin/oxipng "$N8/tools/oxipng"
WATCH=$(realpath "$N8/watch"); OPT=$N8/opt; TAG=n8
start_app --tools-dir "$N8/tools" --tool-timeout 2
wait_started 15 || check N8-start 0 "app did not start"

touch "$S/hang"
cp "${FIXTURES[1]}" "$N8/watch/hang1.png"
chmod u+w "$N8/watch/hang1.png"   # fixtures are read-only; the tag step needs write access
T0=$SECONDS
# The pid file only appears once the watcher has accepted the file and handed it over —
# under load the stability wait can delay that well past 5 s, so wait up to 20 s for it
# and time the kill FROM THERE (what the check proves is the kill after --tool-timeout,
# not the pipeline's latency).
N8_PIDFILE_WAIT=0
N8_PIDFILE_AT=0
for i in {1..80}; do
  [[ -f $S/hang.pid ]] && { N8_PIDFILE_WAIT=1; N8_PIDFILE_AT=$i; break; }; sleep 0.25
done
if wait_for "pngquant timed out after 2 s" 10; then
  N8_HANG_AT=$(( T0 + N8_PIDFILE_AT / 4 ))
  N8_ELAPSED=$(( SECONDS - N8_HANG_AT ))
  check N8-timeout-line 1 "error line: $(grep -F 'pngquant timed out after 2 s' "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-100)"
  check N8-within-6s $(( N8_ELAPSED <= 6 )) \
    "kill ${N8_ELAPSED}s after the hang started (pid file seen=$N8_PIDFILE_WAIT after $(( N8_PIDFILE_AT / 4 ))s; need <= 6 s)"
else
  N8_ELAPSED=$(( SECONDS - T0 ))
  check N8-timeout-line 0 "no 'pngquant timed out after 2 s' line within 10 s"
  check N8-within-6s 0 "no timeout observed (elapsed ${N8_ELAPSED}s, pid file seen=$N8_PIDFILE_WAIT)"
fi
sleep 1   # let the kill fully land before checking the recorded pid
HANG_PID=none; [[ -f $S/hang.pid ]] && HANG_PID=$(<"$S/hang.pid")
N8_PID_GONE=0
[[ $HANG_PID != none ]] && ! kill -0 $HANG_PID 2>/dev/null && N8_PID_GONE=1
check N8-hung-pid-gone $N8_PID_GONE \
  "the hung fake pngquant (pid $HANG_PID) is no longer running after the timeout"

rm -f "$S/hang"
cp "${FIXTURES[2]}" "$N8/watch/after-hang.png"
chmod u+w "$N8/watch/after-hang.png"
if wait_for "optimised $OPT/after-hang.png " 30; then
  check N8-queue-carries-on 1 "the next file was optimised normally: $(grep -F "optimised $OPT/after-hang.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-100)"
else
  check N8-queue-carries-on 0 "the queue never recovered (no optimised line for after-hang.png)"
fi
N8_ALIVE=0; kill -0 $APP_PID 2>/dev/null && N8_ALIVE=1
check N8-app-alive $N8_ALIVE "app still running after the timeout (pid $APP_PID)"
stop_app_checked N8-stop

# ---------------------------------------------------------------- N9 stderr flood (A04)
# A fake tool that writes 50 MB to stderr and exits 1: the error must carry a bounded
# snippet (first 16 KB) and the run must finish (no hang, no unbounded capture).

N9=$S/n9
rm -rf "$N9"; mkdir -p "$N9/tools" "$N9/out" "$N9/cache"
cat > "$N9/tools/pngquant" <<'FAKE'
#!/bin/zsh
# J10 fake pngquant: floods stderr with 50 MB, then fails
yes 0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789 | head -c 50000000 >&2
exit 1
FAKE
chmod +x "$N9/tools/pngquant"
ln -s /opt/homebrew/bin/oxipng "$N9/tools/oxipng"
cp "${FIXTURES[4]}" "$N9/src.png"
"$APP_BIN" --optimise-copy "$N9/src.png" --optimized-dir "$N9/out" --cache-dir "$N9/cache" \
  --log "$LOG" --tools-dir "$N9/tools" > "$N9/stdout.txt" 2> "$N9/stderr.txt" &
N9_PID=$!
APP_PIDS+=($N9_PID)
N9_DONE=0
for i in {1..60}; do kill -0 $N9_PID 2>/dev/null || { N9_DONE=1; break; }; sleep 1; done
if (( N9_DONE )); then
  check N9-no-hang 1 "the one-shot finished on its own (50 MB of stderr fully drained)"
else
  kill -TERM $N9_PID 2>/dev/null; wait $N9_PID 2>/dev/null
  check N9-no-hang 0 "the one-shot was still running after 60 s — killed by the test"
fi
wait $N9_PID 2>/dev/null
N9_RC=$?
N9_ERRLINE=$(grep -F 'pngquant exited 1' "$LOG" | tail -1)
N9_LEN=${#N9_ERRLINE}
check N9-error-line $(( N9_RC != 0 && N9_LEN > 0 )) \
  "rc=$N9_RC; error line present, ${N9_LEN} chars long, starts: $(print -r -- "$N9_ERRLINE" | cut -c1-80)"
check N9-bounded $(( N9_LEN > 0 && N9_LEN < 20000 )) "the captured stderr is bounded (${N9_LEN} chars, need < 20000)"

# ---------------------------------------------------------------- N10 growth past 50 MB (A09)

N10=$S/n10
rm -rf "$N10"; mkdir -p "$N10/watch" "$N10/opt" "$N10/cache"
WATCH=$(realpath "$N10/watch"); OPT=$N10/opt; TAG=n10
start_app --debug-commands
wait_started 15 || check N10-start 0 "app did not start"
wait_for "debug commands enabled" 5
head -c 100000 "$REF" > "$WATCH/grow.png"   # appears small, without IEND -> accepted, waiting
sleep 1.5
python3 -I - "$WATCH/grow.png" <<'PY'
import sys
# grow past the 50 MB ceiling, then close with the IEND trailer so the watcher hands it over
with open(sys.argv[1], 'ab') as f:
    f.write(b'\0' * 50_000_000)
    f.write(b'\x00\x00\x00\x00IEND\xae\x42\x60\x82')
PY
if wait_for ": too large (" 20; then
  N10_LINE=$(grep -E 'error .*grow\.png: too large \([0-9]+ bytes\)' "$LOG" | tail -1)
  check N10-too-large 1 "error line: $(print -r -- "$N10_LINE" | sed 's/^[^ ]* //' | cut -c1-110)"
else
  check N10-too-large 0 "no 'too large' error line within 20 s (last grow.png line: $(grep grow.png "$LOG" | tail -1 | cut -c1-110))"
fi
sleep 0.5
check N10-nothing-written $(( $(ls -A "$N10/opt" | wc -l | tr -d ' ') == 0 )) \
  "opt holds '$(ls -A "$N10/opt" | tr '\n' ' ')' (need nothing)"
N10_CARDS=$(cards_count)
check N10-one-card $(( N10_CARDS == 1 )) "dump shows $N10_CARDS card(s) (need exactly 1 — the error card)"
sleep 11   # two rescans at 5 s: the failure memory must keep the error unique
check N10-one-error $(( $(grep -cE 'error .*grow\.png: too large' "$LOG") == 1 )) \
  "$(grep -cE 'error .*grow\.png: too large' "$LOG") 'too large' line(s) after two rescans (failure memory; need 1)"
stop_app_checked N10-stop

# ---------------------------------------------------------------- installer checks (A03/A10)
# Everything under a fake HOME, with a launchctl shim first on PATH that only records its
# arguments (and whether the FINAL plist is in place at call time — the proof for N15 that
# bootout happens only after the new plist validated). No real launchctl is ever invoked,
# nothing outside /tmp/cloppy-J10 and the repo's build/ dir is touched.

SHIMDIR=$S/shim
FAKEHOME=$S/fakehome
SHIMLOG=$S/launchctl-calls.log
mkdir -p "$SHIMDIR" "$FAKEHOME/Library/LaunchAgents" "$FAKEHOME/Library/Application Support" \
         "$FAKEHOME/Library/Caches" "$FAKEHOME/Library/Logs" "$FAKEHOME/Documents/ScreenShots" \
         "$FAKEHOME/Documents/LitDocBk" "$FAKEHOME/Documents/CloppyBk"
cat > "$SHIMDIR/launchctl" <<'SHIM'
#!/bin/zsh
# J10 launchctl shim — records the call plus whether the final plist exists yet; does nothing
print -r -- "launchctl $* plist=$([[ -e $CLOPPY_TEST_PLIST ]] && print yes || print no)" >> "$CLOPPY_SHIM_LOG"
exit 0
SHIM
chmod +x "$SHIMDIR/launchctl"
: > "$SHIMLOG"

run_install() {  # run_install <final plist path for the shim> <install.sh args…>
  local plist=$1; shift
  ( cd "$ROOT" && PATH="$SHIMDIR:$PATH" HOME="$FAKEHOME" \
      CLOPPY_SHIM_LOG="$SHIMLOG" CLOPPY_TEST_PLIST="$plist" ./install.sh "$@" )
}
shim_is_empty() {  # echoes 1 when the shim was never called, else 0
  [[ ! -s $SHIMLOG ]] && echo 1 || echo 0
}

# N11: --label alone (uninstall) -> exit 64 before any launchctl call, nothing deleted
N11_PLANT="$FAKEHOME/Library/Application Support/LitDoc"
mkdir -p "$N11_PLANT"; printf 'live app marker' > "$N11_PLANT/marker.txt"
N11_OUT=$(run_install "$FAKEHOME/Library/LaunchAgents/com.lez.litdoc.t.plist" \
          --uninstall --label com.lez.litdoc.t 2>&1)
N11_RC=$?
N11_MSG=0; grep -q "together" <<< "$N11_OUT" && N11_MSG=1
N11_PLANT_OK=0; [[ -f "$N11_PLANT/marker.txt" ]] && N11_PLANT_OK=1
check N11-pairing-label $(( N11_RC == 64 && N11_MSG && $(shim_is_empty) == 1 )) \
  "--uninstall --label alone: exit $N11_RC, message mentions pairing ($(head -1 <<< "$N11_OUT" | cut -c1-90)), shim log empty"
check N11-nothing-deleted $N11_PLANT_OK "the (fake) live app folder is intact"

# N12: --prefix alone (uninstall) -> exit 64, nothing deleted
mkdir -p "$S/n12prefix/LitDoc.app"; printf 'test app marker' > "$S/n12prefix/LitDoc.app/keepme"
N12_OUT=$(run_install "$S/n12prefix/com.lez.litdoc.t.plist" --uninstall --prefix "$S/n12prefix" 2>&1)
N12_RC=$?
N12_KEEP=0; [[ -f "$S/n12prefix/LitDoc.app/keepme" ]] && N12_KEEP=1
check N12-pairing-prefix $(( N12_RC == 64 && $(shim_is_empty) == 1 )) \
  "--uninstall --prefix alone: exit $N12_RC ($(head -1 <<< "$N12_OUT" | cut -c1-90)), shim log empty"
check N12-nothing-deleted $N12_KEEP "the test app folder is intact"

# N13: --label com.lez.litdoc WITH --prefix -> the live label must never be a test layout
# (J17: the live label moved from com.lez.cloppy to com.lez.litdoc; the old spelling is now
# refused outright by the must-start-with-com.lez.litdoc guard)
mkdir -p "$S/n13prefix" "$S/watch13"; printf 'marker' > "$S/n13prefix/marker.txt"
N13_OUT=$(run_install "$S/n13prefix/com.lez.litdoc.plist" \
          --label com.lez.litdoc --prefix "$S/n13prefix" --watch "$S/watch13" 2>&1)
N13_RC=$?
N13B_OUT=$(run_install "$S/n13prefix/com.lez.litdoc.plist" \
          --label com.lez.cloppy --prefix "$S/n13prefix" --watch "$S/watch13" 2>&1)
N13B_RC=$?
N13_MSG=0; grep -q "must not be exactly com.lez.litdoc" <<< "$N13_OUT" && N13_MSG=1
N13_OK=0; [[ -f "$S/n13prefix/marker.txt" && ! -e "$S/n13prefix/LitDoc.app" ]] && N13_OK=1
check N13-never-live-label $(( N13_RC == 64 && N13_MSG && $(shim_is_empty) == 1 )) \
  "--label com.lez.litdoc + --prefix: exit $N13_RC ($(head -1 <<< "$N13_OUT" | cut -c1-90)), shim log empty"
check N13-nothing-installed $N13_OK "the prefix is untouched (marker intact, no app installed)"

# N14: a full test install with nasty characters, auto-appended scratch paths, escaping
W14="$S/watch R&D <1> \"q\""
mkdir -p "$W14"
P14=$S/inst14; L14=com.lez.litdoc.J10
N14_OUT=$(run_install "$P14/$L14.plist" --label "$L14" --prefix "$P14" --watch "$W14" 2>&1)
N14_RC=$?
N14_LINT=$(plutil -lint "$P14/$L14.plist" 2>&1)
N14_LINT_OK=0; [[ $N14_LINT == *"OK"* ]] && N14_LINT_OK=1
A2=$(plutil -extract ProgramArguments.2 raw "$P14/$L14.plist" 2>/dev/null)
A3=$(plutil -extract ProgramArguments.3 raw "$P14/$L14.plist" 2>/dev/null)
A4=$(plutil -extract ProgramArguments.4 raw "$P14/$L14.plist" 2>/dev/null)
A5=$(plutil -extract ProgramArguments.5 raw "$P14/$L14.plist" 2>/dev/null)
A6=$(plutil -extract ProgramArguments.6 raw "$P14/$L14.plist" 2>/dev/null)
A7=$(plutil -extract ProgramArguments.7 raw "$P14/$L14.plist" 2>/dev/null)
A8=$(plutil -extract ProgramArguments.8 raw "$P14/$L14.plist" 2>/dev/null)
N14_ARGS_OK=0
[[ $A2 == "$W14" && $A3 == "--cache-dir" && $A4 == "$P14/cache" \
   && $A5 == "--log" && $A6 == "$P14/litdoc.log" \
   && $A7 == "--optimized-dir" && $A8 == "$P14/opt" ]] && N14_ARGS_OK=1
check N14-install-ok $(( N14_RC == 0 && $(grep -c 'Installed and started' <<< "$N14_OUT") == 1 )) \
  "test install rc=$N14_RC into '$P14' ($(grep -c 'Installed and started' <<< "$N14_OUT") success line)"
check N14-plist-lints $N14_LINT_OK "plutil -lint: $N14_LINT"
check N14-escaped-watch $N14_ARGS_OK \
  "ProgramArguments: [2]='$A2' == the raw watch path; auto-appended --cache-dir/--log/--optimized-dir under the prefix"
N14_APP=0; [[ -d "$P14/LitDoc.app" ]] && N14_APP=1
check N14-app-installed $N14_APP "the app bundle was installed under the prefix"

# N14 refusals: a test layout must never share the real watch/cache/log/optimized paths
N14R_OK=1; N14R_DETAIL=""
: > "$SHIMLOG"   # the refusals must not reach launchctl at all
for i in 1 2 3 4 5 6 7; do
  case $i in
    1) DESC="no --watch";        ARGS=(--label com.lez.litdoc.J10r --prefix "$S/inst14r$i") ;;
    2) DESC="--watch real";      ARGS=(--label com.lez.litdoc.J10r --prefix "$S/inst14r$i" --watch "$FAKEHOME/Documents/ScreenShots") ;;
    3) DESC="--cache-dir new";   ARGS=(--label com.lez.litdoc.J10r --prefix "$S/inst14r$i" --watch "$W14" -- --cache-dir "$FAKEHOME/Library/Caches/LitDoc") ;;
    4) DESC="--log old";         ARGS=(--label com.lez.litdoc.J10r --prefix "$S/inst14r$i" --watch "$W14" -- --log "$FAKEHOME/Library/Logs/cloppy.log") ;;
    5) DESC="--optimized new";   ARGS=(--label com.lez.litdoc.J10r --prefix "$S/inst14r$i" --watch "$W14" -- --optimized-dir "$FAKEHOME/Documents/LitDocBk") ;;
    6) DESC="--cache-dir old";   ARGS=(--label com.lez.litdoc.J10r --prefix "$S/inst14r$i" --watch "$W14" -- --cache-dir "$FAKEHOME/Library/Caches/Cloppy") ;;
    7) DESC="--optimized old";   ARGS=(--label com.lez.litdoc.J10r --prefix "$S/inst14r$i" --watch "$W14" -- --optimized-dir "$FAKEHOME/Documents/CloppyBk") ;;
  esac
  OUT_R=$(run_install "$S/inst14r$i/com.lez.litdoc.J10r.plist" "${ARGS[@]}" 2>&1)
  RC_R=$?
  [[ $RC_R == 64 ]] || { N14R_OK=0; N14R_DETAIL="$N14R_DETAIL [$DESC: exit $RC_R, not 64]"; }
done
check N14-refuses-shared-paths $(( N14R_OK && $(shim_is_empty) == 1 )) \
  "all 7 shared/missing-path test installs refused (old and new live paths; exit 64, shim empty):${N14R_DETAIL:- all refused}"

# N15: order of operations + the unlintable plist guard
P15=$S/inst15; L15=com.lez.litdoc.J10b
mkdir -p "$S/watch15"
: > "$SHIMLOG"
N15_OUT=$(run_install "$P15/$L15.plist" --label "$L15" --prefix "$P15" --watch "$S/watch15" 2>&1)
N15_RC=$?
N15_LINES=$(grep -c . "$SHIMLOG")
N15_BOOT=$(grep 'bootout' "$SHIMLOG" | head -1)
N15_BOOTSTRAP=$(grep 'bootstrap' "$SHIMLOG" | head -1)
N15_ORDER=0
[[ $N15_LINES == 2 && $N15_BOOT == *"plist=no"* && $N15_BOOTSTRAP == *"plist=yes"* ]] && N15_ORDER=1
check N15-order $(( N15_RC == 0 && N15_ORDER )) \
  "rc=$N15_RC; launchctl calls: 1) '${N15_BOOT:-none}' 2) '${N15_BOOTSTRAP:-none}' — bootout while only the temp plist existed, bootstrap after the final one"

P15B=$S/inst15b; L15B=com.lez.litdoc.J10c
: > "$SHIMLOG"
N15B_OUT=$(run_install "$P15B/$L15B.plist" --label "$L15B" --prefix "$P15B" --watch "$S/watch15" \
           -- --pasteboard $'a\xffb' 2>&1)   # invalid UTF-8: the plist cannot lint
N15B_RC=$?
N15B_OK=0; [[ ! -e "$P15B/$L15B.plist" && ! -e "$P15B/LitDoc.app" ]] && N15B_OK=1
check N15-unlintable-refused $(( N15B_RC != 0 && N15B_RC != 64 && $(shim_is_empty) == 1 )) \
  "unlintable plist (invalid UTF-8 arg): exit $N15B_RC, $(head -1 <<< "$N15B_OUT" | cut -c1-90); the old job was never booted out (shim log empty)"
check N15-unlintable-nothing-left $N15B_OK \
  "no final plist and no app left in $P15B ($(ls -A "$P15B" 2>/dev/null | tr '\n' ' '))"

# N17: --print in a test layout shows exactly the plan an install would run (the appended
# --cache-dir/--log/--optimized-dir), and refuses real paths in print mode too
P17=$S/inst17; L17=com.lez.litdoc.J17
mkdir -p "$S/watch17"
N17_OUT=$(run_install "$P17/$L17.plist" --label "$L17" --prefix "$P17" --watch "$S/watch17" --print 2>&1)
N17_RC=$?
N17_ARGS=0
grep -qF -- "--cache-dir" <<< "$N17_OUT" && grep -qF "$P17/cache" <<< "$N17_OUT" \
  && grep -qF -- "--log" <<< "$N17_OUT" && grep -qF "$P17/litdoc.log" <<< "$N17_OUT" \
  && grep -qF -- "--optimized-dir" <<< "$N17_OUT" && grep -qF "$P17/opt" <<< "$N17_OUT" \
  && N17_ARGS=1
check N17-print-shows-plan $(( N17_RC == 0 && N17_ARGS && $(shim_is_empty) == 1 )) \
  "--print (rc=$N17_RC) lists the args install would run: $(grep -E '^    --' <<< "$N17_OUT" | tr '\n' ' ')"
N17B_OUT=$(run_install "$S/inst17b/$L17.plist" --label "$L17" --prefix "$S/inst17b" --watch "$S/watch17" \
           --print -- --cache-dir "$FAKEHOME/Library/Caches/LitDoc" 2>&1)
N17B_RC=$?
check N17-print-refuses $(( N17B_RC == 64 && $(shim_is_empty) == 1 )) \
  "--print with a real --cache-dir: exit $N17B_RC ($(head -1 <<< "$N17B_OUT" | cut -c1-80)); no launchctl call either"

# ---------------------------------------------------------------- N16 screen change with no cards

N16=$S/n16
rm -rf "$N16"; mkdir -p "$N16/watch" "$N16/opt" "$N16/cache"
WATCH=$(realpath "$N16/watch"); OPT=$N16/opt; TAG=n16
start_app --debug-commands --debug-dry-open
wait_started 15 || check N16-start 0 "app did not start"
wait_for "debug commands enabled" 5
cp "${FIXTURES[5]}" "$N16/watch/card.png"
chmod u+w "$N16/watch/card.png"   # fixtures are read-only; the tag step needs write access
N16_SEEN=0; C=""
for i in {1..30}; do
  C=$(cards_count)
  [[ $C == 1 ]] && { N16_SEEN=1; break; }
  sleep 0.5
done
check N16-card-shown $N16_SEEN "a card appeared for card.png (dump says ${C:-none} card(s))"
"$S/postdebug" "action 0 close" >/dev/null 2>&1
N16_CLOSED=0
for i in {1..30}; do
  C=$(cards_count)
  [[ $C == 0 ]] && { N16_CLOSED=1; break; }
  sleep 0.5
done
check N16-card-closed $N16_CLOSED "the card was closed again (dump says ${C:-none} card(s))"
S0=$(count_log "stack screen disconnected")
"$S/postdebug" "screen-change drop" >/dev/null 2>&1   # simulate: the stack's display went away
sleep 1
S1=$(count_log "stack screen disconnected")
C=$(cards_count)
N16_ALIVE=0; kill -0 $APP_PID 2>/dev/null && N16_ALIVE=1
check N16-silent-screen-change $(( S1 == S0 && C == 0 && N16_ALIVE )) \
  "screen-parameter change with no cards: $S0 -> $S1 'stack screen disconnected' lines, still $C card(s), app alive"
stop_app_checked N16-stop

# ---------------------------------------------------------------- the real agent + hygiene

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
# sandbox_extension_*: the sandboxed test parent's exec bookkeeping, not LitDoc's output
# (see J02's T12; the J16 build symlink trips issue_file_to_process too).
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "watch-mode instances wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr (should be none)"
HANG_LEFT=0
[[ $HANG_PID != none ]] && kill -0 $HANG_PID 2>/dev/null && HANG_LEFT=1
check Z-hang-tool-gone $(( HANG_LEFT == 0 )) "the fake hung pngquant left nothing running"
check Z-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"

# ---------------------------------------------------------------- summary

print ""
print "J10: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
