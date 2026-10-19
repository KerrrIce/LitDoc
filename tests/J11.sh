#!/bin/zsh
# J11 — the settings window: monitored folders and output folders (PLAN.md §5.6; brief
# /tmp/cloppy-qc/briefs/J11.md). Scratch folder /tmp/cloppy-J11 only; the named pasteboards
# com.lez.litdoc.test-J11 (results) and com.lez.litdoc.test-J11-drag (drop simulations) keep
# everything off the real clipboard and the REAL drag pasteboard. Every instance passes
# --settings-file under /tmp/cloppy-J11 — the REAL
# ~/Library/Application Support/LitDoc/settings.json is never created, read-changed or
# written by this suite. The REAL LitDoc (LaunchAgent com.lez.litdoc since the 2026-10-19
# install) stays untouched: its pid is recorded read-only at the start (launchctl print)
# and verified at the end; the retired com.lez.cloppy agent must stay unloaded (checked
# too). The installer checks run under a fake HOME with a launchctl shim that only logs (as J10).
# Every test that opens the window runs --debug-no-activate and checks the front app is
# unchanged (like J03's C13) — the suite never activates LitDoc or moves the pointer, and
# no command ever opens/shares anything (--debug-dry-open throughout). Tests stop only the
# instances they started. Checks:
#   S1  first start with a non-existent --settings-file and --debug-default-root → the
#       file is created with the three defaults under that root, valid pretty JSON;
#       --print-config --settings-file <non-existent> shows the real-home defaults and
#       creates nothing
#   S2  two monitored folders → a PNG arriving in each is optimised into the PNG output
#       (reference fixture: 133,724 bytes), one card each
#   S3  runtime add-folder with a PNG already inside → untouched; a PNG arriving after →
#       optimised; remove-folder → new PNGs there ignored; settings.json reflects both
#   S4  png-out <new> → the next screenshot copy AND the next drop land in <new>; earlier
#       copies stay where they were
#   S5  refusals (output = monitored, add = output): each refused, lastError set,
#       settings.json unchanged (sha)
#   S6  missing folder at start (--rescan-interval 2): app runs, exactly one
#       "cannot watch … missing" line over 3 rescans, the other folder works; created →
#       "watching" within one interval, later PNGs optimised; deleted while running → one
#       line; recreated → watched again
#   S7  restart → same settings (dump identical)
#   S8  command-line mode (--watch/--optimized-dir): the settings file is neither created
#       nor changed (sha/mtime); dump says mode=commandline; png-out refused
#   S9  a corrupt settings.json → renamed settings.json.corrupt-<UTC>, defaults (under
#       --debug-default-root) written and used, one log line
#   S10 window: settings open with --debug-no-activate → window visible, front app
#       unchanged; snapshots in /tmp/cloppy-J11/snap/ (normal; missing folder; inline
#       refusal); settings close → gone
#   S11 install.sh under a fake HOME with the launchctl shim: real-layout --print →
#       ProgramArguments = binary only + settings path; --watch without --label/--prefix →
#       exit 64; --uninstall keeps a planted settings.json
#   S12 Pause covers every monitored folder: paused → PNGs arriving in both folders
#       untouched, also after Resume
#   S13 remove → re-add gets a FRESH add time: a PNG that arrived while the folder was
#       not monitored stays untouched after the re-add (§5.6 "only PNGs that arrive after
#       it was added" — the rescan must not use the folder's FIRST add time)
#   S14 the same for a folder monitored AT LAUNCH (S13's runtime add, but starting from
#       the settings file): leaving the list also drops the launch lookback — a PNG from
#       the un-monitored gap stays untouched after the re-add
#   K1–K6  the "Copy results to the clipboard" switch (§5.6/§5.7, J06 r2): K1 fresh
#       settings → clipboard=on and a screenshot's copy lands on the test pasteboard;
#       K2 `settings clipboard off` → the next screenshot AND the next PNG drop leave the
#       test pasteboard's changeCount unchanged while their copies are written and cards
#       shown; K3 with it off, Restore original still writes the original; K4 a store
#       without the key → on, and after one toggle the file contains the key; K5 the
#       setting survives a restart; K6 command-line mode with --no-clipboard → off and
#       `settings clipboard on` refused
# Re-runnable: wipes the scratch folder at the start.

set -u

ROOT=${0:A:h:h}   # …/tests/J11.sh → repository root (build.sh, Sources/, install.sh, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J11
PBNAME=com.lez.litdoc.test-J11
DRAGPB=com.lez.litdoc.test-J11-drag
LOG=$S/litdoc.log
SNAP=$S/snap
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded
REAL_SETTINGS="$HOME/Library/Application Support/LitDoc/settings.json"
REAL_OLD_SETTINGS="$HOME/Library/Application Support/Cloppy/settings.json"   # retired; absent since the LitDoc install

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

wait_for_count() {  # wait_for_count <fixed string> <want> [timeout]
  local pattern=$1 want=$2 timeout=${3:-10} waited=0
  while (( waited < timeout )); do
    (( $(grep -cF -- "$pattern" "$LOG") >= want )) && return 0
    sleep 0.25
    waited=$(( waited + 0.25 ))
  done
  (( $(grep -cF -- "$pattern" "$LOG") >= want ))
}

count_log() { grep -cF -- "$1" "$LOG" }   # 0 when absent (grep prints 0, exit 1 — fine)

sha() { shasum -a 256 -- "$1" 2>/dev/null | awk '{print $1}' }
sha_same() { [[ $(sha "$1") == "$2" ]] && echo 1 || echo 0 }   # a file vs a recorded sha
pbfield() { print -r -- "$1" | sed -n "s/^$2=//p" | head -1 }   # K block: pbdump fields

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

STARTED_AT_COUNT=0
start_app() {  # start_app [extra args…] — FILE mode (settings.json) unless overridden;
  # every path under $S. $SETTINGS selects the store file.
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  "$APP_BIN" --settings-file "$SETTINGS" --cache-dir "$S/cache" --log "$LOG" \
    --pasteboard "$PBNAME" --rescan-interval "${RESCAN:-5}" --debug-commands \
    --debug-dry-open --debug-no-drag-monitor --drag-pasteboard "$DRAGPB" \
    --debug-no-activate "$@" \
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

wait_started() {  # the NEXT "started LitDoc" line AND its debug observer: every instance
  # here runs --debug-commands, and a pid exists before its observer is registered — a
  # command posted in between is silently lost (AGENTS.md lesson, J11 round 2).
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

# Any exit path stops every instance THIS test started (J05's rule: an orphaned instance
# would keep answering the same debug channel after the script is gone).
cleanup_instances() {
  local pid
  for pid in ${APP_PIDS:-}; do kill -TERM $pid 2>/dev/null; done
  for pid in ${APP_PIDS:-}; do wait $pid 2>/dev/null; done
}
trap cleanup_instances EXIT

settings_cmd() { "$S/postdebug" "settings $*" >/dev/null 2>&1 }

# The newest "settings mode=…" line, timestamp off. (Log.write prefixes every line with
# the ISO timestamp, so no grep may anchor on the bare "settings" word start.)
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

cards_count() {  # posts a dump, prints the newest "cards <n>" count
  "$S/postdebug" dump >/dev/null 2>&1
  sleep 0.5
  grep -E 'Z cards [0-9]+$' "$LOG" | tail -1 | awk '{print $NF}'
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
for tool in pbdump; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PB="$S/pbdump"

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)
[[ -f $REF ]] || { print "FAIL setup — reference fixture not found: $REF"; exit 1 }
check S0-fixture $(( $(stat -f %z "$REF") == 486642 )) "reference fixture: ${REF:t} ($(stat -f %z "$REF") bytes, need 486642)"

REF2=$(echo "$FIX"/Screenshot\ 2026-10-08\ at\ 15.16.30.png)
[[ -f $REF2 ]] || { print "FAIL setup — second fixture not found"; exit 1 }

# ================================================================ S1 first start + print-config

SETTINGS=$S/first-start/settings.json
mkdir -p $S/first-start
DEFROOT=$S/defroot
start_app --debug-default-root "$DEFROOT"    # the settings file does NOT exist yet
if wait_started 15; then
  S1_CREATED=0; [[ -f $SETTINGS ]] && S1_CREATED=1
  check S1-file-created $S1_CREATED "a non-existent --settings-file is created on first start: $SETTINGS"
else
  check S1-file-created 0 "app did not start within 15 s"
  print "J11: $PASS passed, $FAIL failed (aborted)"; exit 1
fi
stop_app_checked S1-stop
S1_JSON_OK=$(python3 -I - "$SETTINGS" "$DEFROOT" <<'PY'
import json, sys
path, root = sys.argv[1], sys.argv[2]
d = json.load(open(path))
want = {
    "version": 1,
    "monitoredFolders": [root + "/Documents/ScreenShots"],
    "pngOutputFolder": root + "/Documents/LitDocBk",
    "pdfOutputFolder": root + "/Documents/LitDocBk",
    "copyToClipboard": True,   # J06 r2 (§5.6): on by default
}
ok = d == want
pretty = open(path).read()
# "pretty-printed JSON": every top-level key on its own line
indented = all(("  \"" + k) in pretty for k in want)
print(1 if ok and indented else 0)
PY
)
check S1-defaults-under-root $(( S1_JSON_OK == 1 )) \
  "the three defaults live under the --debug-default-root (ScreenShots + LitDocBk ×2), pretty JSON, version 1"
S1_LOGGED=$(( $(count_log "settings: created $SETTINGS with defaults") == 1 ))
check S1-created-line $S1_LOGGED "exactly one 'settings: created … with defaults' line ($(count_log "settings: created $SETTINGS with defaults"))"

# --print-config with a non-existent settings file: the REAL-home defaults, nothing created
S1_PC_OUT=$("$APP_BIN" --print-config --settings-file "$S/never-created.json" 2>&1)
S1_PC_RC=$?
S1_NONE=0; [[ ! -e $S/never-created.json ]] && S1_NONE=1
S1_HOME=0
grep -qF "settingsMode: file" <<< "$S1_PC_OUT" \
  && grep -qF "monitoredFolders: $HOME/Documents/ScreenShots" <<< "$S1_PC_OUT" \
  && grep -qF "pngOutputFolder: $HOME/Documents/LitDocBk" <<< "$S1_PC_OUT" \
  && grep -qF "pdfOutputFolder: $HOME/Documents/LitDocBk" <<< "$S1_PC_OUT" && S1_HOME=1
check S1-print-config $(( S1_PC_RC == 0 && S1_HOME && S1_NONE )) \
  "--print-config (rc=$S1_PC_RC) shows the real-home defaults and creates no file"
# and the real store is untouched (this suite must never create or write it). It EXISTS
# since the live J11 install created it with its defaults (2026-10-14) — so the check is
# byte-identity, not absence.
REAL_SETTINGS_SHA0=$(sha "$REAL_SETTINGS" 2>/dev/null || true)
REAL_OLD_SETTINGS_SHA0=$(sha "$REAL_OLD_SETTINGS" 2>/dev/null || true)
# J17: BOTH stores count — the live LitDoc one since the 2026-10-19 install, the old
# Cloppy one retired (absent; it must not reappear). Whichever exists must stay
# byte-identical, and neither may appear from nothing.
S1_REAL=0
if [[ ! -e $REAL_SETTINGS ]]; then
  S1_REAL=1
elif [[ $(sha "$REAL_SETTINGS") == "$REAL_SETTINGS_SHA0" ]]; then
  S1_REAL=1
fi
S1_OLD_REAL=0
if [[ ! -e $REAL_OLD_SETTINGS ]]; then
  S1_OLD_REAL=1
elif [[ $(sha "$REAL_OLD_SETTINGS") == "$REAL_OLD_SETTINGS_SHA0" ]]; then
  S1_OLD_REAL=1
fi
check S1-real-store-untouched $(( S1_REAL && S1_OLD_REAL )) \
  "the REAL settings stores are untouched (new: ${REAL_SETTINGS_SHA0:0:12}…, old: ${REAL_OLD_SETTINGS_SHA0:0:12}…)"

# ================================================================ S2 two monitored folders

W2=$S/s2; mkdir -p $W2/dir1 $W2/dir2 $W2/out
SETTINGS=$W2/settings.json
cat > $SETTINGS <<EOF
{
  "pdfOutputFolder" : "$W2/pdfout",
  "monitoredFolders" : [
    "$W2/dir1",
    "$W2/dir2"
  ],
  "pngOutputFolder" : "$W2/out",
  "version" : 1
}
EOF
DIR1=$(realpath $W2/dir1); DIR2=$(realpath $W2/dir2)
start_app
wait_started 15 || check S2-start 0 "app did not start"
wait_for "Z watching $DIR1" 5
wait_for "Z watching $DIR2" 5
check S2-both-watched $(( $(count_log "watching $DIR1") == 1 && $(count_log "watching $DIR2") == 1 )) \
  "both folders watched at start (watching lines: dir1=$(count_log "watching $DIR1") dir2=$(count_log "watching $DIR2"))"

cp "$REF" $W2/dir1/s2-one.png; chmod u+w $W2/dir1/s2-one.png
cp "$REF2" $W2/dir2/s2-two.png; chmod u+w $W2/dir2/s2-two.png
wait_for "optimised $W2/out/s2-one.png " 20
wait_for "optimised $W2/out/s2-two.png " 20
S2_A=$(stat -f %z $W2/out/s2-one.png 2>/dev/null || echo 0)
S2_B=$(stat -f %z $W2/out/s2-two.png 2>/dev/null || echo 0)
check S2-both-optimised $(( S2_A == 133724 )) \
  "the PNG from dir1 optimised into the store's output: $S2_A bytes (need 133724)"
check S2-second-folder $(( S2_B > 0 && S2_B < 238814 )) \
  "the PNG from dir2 optimised into the same output: $S2_B bytes (< its 238814)"
S2_CARDS=none
for i in {1..10}; do
  C=$(cards_count)
  [[ $C == 2 ]] && { S2_CARDS=$C; break }
  sleep 0.5
done
[[ $S2_CARDS == none ]] && S2_CARDS=${C:-0}
check S2-one-card-each $(( S2_CARDS == 2 )) "dump shows $S2_CARDS card(s) (need 2 — one per folder)"
S2_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised $W2/dir1/s2-one.png 2>/dev/null) == true ]] && S2_TAG=1
check S2-originals-tagged $S2_TAG "the dir1 original carries the marker (untouched otherwise)"

# ================================================================ S3 runtime add/remove

W3=$S/s3; mkdir -p $W3/dir3
cp "$REF" $W3/dir3/pre-existing.png; chmod u+w $W3/dir3/pre-existing.png
PRE_SHA=$(sha $W3/dir3/pre-existing.png)
DIR3=$(realpath $W3/dir3)
settings_cmd "add-folder $W3/dir3"
wait_for "Z watching $DIR3" 5
check S3-add-watched $(( $(count_log "settings: added monitored folder $W3/dir3") == 1 )) \
  "log: settings: added monitored folder (add lines: $(count_log "settings: added monitored folder"))"
sleep 7   # ≥ one rescan at 5 s must NOT pick the pre-existing file up
S3_PRE_LINES=$(( $(count_log "source $DIR3/pre-existing.png") + $(count_log "error $DIR3/pre-existing.png") ))
S3_PRE_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised $W3/dir3/pre-existing.png 2>/dev/null) == true ]] && S3_PRE_TAG=1
S3_PRE_SHA_OK=$(sha_same $W3/dir3/pre-existing.png $PRE_SHA)
check S3-preexisting-untouched $(( S3_PRE_LINES == 0 && S3_PRE_TAG == 0 && S3_PRE_SHA_OK )) \
  "the PNG already inside dir3: $S3_PRE_LINES result lines, marker=$S3_PRE_TAG, byte-identical (sha ok=$S3_PRE_SHA_OK)"
S3_OUT_PRE=0; [[ ! -e $W2/out/pre-existing.png ]] && S3_OUT_PRE=1
check S3-preexisting-no-copy $S3_OUT_PRE "no copy of it in the output folder"

cp "$REF2" $W3/dir3/fresh.png; chmod u+w $W3/dir3/fresh.png
wait_for "optimised $W2/out/fresh.png " 20
check S3-arriving-optimised $(( $(count_log "optimised $W2/out/fresh.png ") == 1 )) \
  "a PNG arriving in dir3 AFTER the add IS optimised"

settings_cmd "remove-folder $W2/dir1"
wait_for "no longer watching $DIR1" 5
check S3-remove-line $(( $(count_log "settings: removed monitored folder $W2/dir1") == 1 )) \
  "log: settings: removed monitored folder"
cp "$REF" $W2/dir1/after-remove.png; chmod u+w $W2/dir1/after-remove.png
sleep 7   # a rescan + FSEvents window: nothing may pick it up (no watcher any more)
S3_GONE=$(( $(count_log "source $DIR1/after-remove.png") + $(count_log "error $DIR1/after-remove.png") ))
S3_NOCOPY=0; [[ ! -e $W2/out/after-remove.png ]] && S3_NOCOPY=1
check S3-removed-ignored $(( S3_GONE == 0 && S3_NOCOPY )) \
  "a new PNG in the removed folder is ignored ($S3_GONE lines, no copy=$S3_NOCOPY)"

S3_JSON=$(python3 -I - "$W2/settings.json" "$W2/dir2" "$W3/dir3" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print(1 if d["monitoredFolders"] == [sys.argv[2], sys.argv[3]] else 0)
PY
)
check S3-store-reflected $(( S3_JSON == 1 )) \
  "settings.json still valid JSON with [dir2, dir3] (dir1 gone, dir3 appended, order kept)"

# ================================================================ S4 png-out applies from the next file on

W4=$S/s4; mkdir -p $W4/newout
settings_cmd "png-out $W4/newout"
wait_for "settings: PNG output $W4/newout" 5
check S4-line $(( $(count_log "settings: PNG output $W4/newout") == 1 )) "log: settings: PNG output"
# next screenshot copy → newout (dir2 is still monitored after S3)
cp "$REF" $W2/dir2/s4-shot.png; chmod u+w $W2/dir2/s4-shot.png
wait_for "optimised $W4/newout/s4-shot.png " 20
check S4-screenshot-copy $(( $(stat -f %z $W4/newout/s4-shot.png 2>/dev/null || echo 0) == 133724 )) \
  "the next screenshot copy lands in the new output ($(stat -f %z $W4/newout/s4-shot.png 2>/dev/null) bytes)"
# next drop → newout too
cp "$REF" $W4/dropme.png; chmod u+w $W4/dropme.png
"$S/postdebug" "drop-sim $W4/dropme.png" >/dev/null 2>&1
wait_for "optimised $W4/newout/dropme.png " 20
S4_DROP=0; [[ -f $W4/newout/dropme.png && $(xattr -p com.lez.litdoc.optimised $W4/dropme.png 2>/dev/null) != true ]] && S4_DROP=1
check S4-drop-copy $S4_DROP "the next drop lands there too; the dropped original untouched"
# earlier copies stay where they were
S4_STAY=0; [[ -f $W2/out/s2-one.png && -f $W2/out/fresh.png ]] && S4_STAY=1
check S4-earlier-copies-stay $S4_STAY "the earlier copies still sit in the old output (out/s2-one.png, out/fresh.png)"
DUMP=$(settings_dump)
S4_PNG=$(settings_field "$DUMP" png)
S4_PNG_OK=0; [[ $S4_PNG == $W4/newout ]] && S4_PNG_OK=1
check S4-dump-png $S4_PNG_OK "dump: png=$S4_PNG (need $W4/newout)"

# ================================================================ S5 refusals

S5_SHA0=$(sha $W2/settings.json)
settings_cmd "png-out $W2/dir2"          # = a monitored folder
settings_cmd "pdf-out $W3/dir3"          # = a monitored folder (added at runtime in S3)
settings_cmd "add-folder $W4/newout"     # = the PNG output
sleep 1
S5_REFUSED=$(grep -c 'Z settings refused:' "$LOG")
check S5-refusal-lines $(( S5_REFUSED == 3 )) \
  "three 'settings refused:' lines (got $S5_REFUSED): $(grep '^settings refused:' "$LOG" | tail -3 | sed 's/^[^ ]* //' | tr '\n' ' ')"
DUMP=$(settings_dump)
S5_LAST=$(settings_field "$DUMP" lastError)
S5_ERR=0; [[ -n $S5_LAST && $S5_LAST != none ]] && S5_ERR=1
check S5-last-error $S5_ERR "dump lastError='$S5_LAST' (set by the last refusal)"
S5_SHA1=$(sha $W2/settings.json)
S5_SAME=$(sha_same $W2/settings.json $S5_SHA0)
S5_NEVER=0; [[ ! -e $W2/out/after-remove.png ]] && S5_NEVER=1
check S5-store-unchanged $(( S5_SAME )) \
  "settings.json byte-identical after the refusals (sha ${S5_SHA0:0:12}…, same=$S5_SAME)"
DUMP=$(settings_dump)
S5_MON=0
[[ $(settings_field "$DUMP" png) == $W4/newout && $(settings_field "$DUMP" pdf) == $W2/pdfout ]] && S5_MON=1
check S5-values-unchanged $S5_MON "png/pdf outputs unchanged in the dump (refused values never applied)"

# ================================================================ S6 missing folder lifecycle

stop_app_checked S6-stop
W6=$S/s6; mkdir -p $W6/live
SETTINGS=$W6/settings.json
cat > $SETTINGS <<EOF
{
  "pdfOutputFolder" : "$W6/pdfout",
  "monitoredFolders" : [
    "$W6/live",
    "$W6/gone"
  ],
  "pngOutputFolder" : "$W6/out",
  "version" : 1
}
EOF
RESCAN=2
start_app
wait_started 15 || check S6-start 0 "app did not start"
wait_for "watching $(realpath $W6/live)" 5
sleep 7   # ≥ 3 rescans at 2 s while the folder stays missing
S6_MISSING1=$(count_log "cannot watch $W6/gone: missing")
check S6-missing-once $(( S6_MISSING1 == 1 )) \
  "exactly $S6_MISSING1 'cannot watch … missing' line over 3+ rescans (need 1)"
DUMP=$(settings_dump)
S6_STATE=$(print -r -- "$DUMP" | sed -nE "s#.*${W6}/gone:([a-z]+).*#\1#p")
S6_LIVE_STATE=$(print -r -- "$DUMP" | sed -nE "s#.*${W6}/live:([a-z]+).*#\1#p")
S6_STATES_OK=0; [[ $S6_STATE == missing && $S6_LIVE_STATE == watching ]] && S6_STATES_OK=1
check S6-dump-states $S6_STATES_OK \
  "dump states: live=$S6_LIVE_STATE gone=$S6_STATE (need watching/missing)"
cp "$REF" $W6/live/works.png; chmod u+w $W6/live/works.png
wait_for "optimised $W6/out/works.png " 20
check S6-other-folder-works $(( $(stat -f %z $W6/out/works.png 2>/dev/null || echo 0) == 133724 )) \
  "the other folder works while one is missing"

mkdir -p $W6/gone
wait_for "Z watching $(realpath $W6/gone)" 5   # within one interval ("Z watching" never
                                               # matches a "no longer watching" line)
check S6-reappears $(( $? == 0 )) "'watching' logged within one interval of the folder appearing"
cp "$REF" $W6/gone/arrived.png; chmod u+w $W6/gone/arrived.png
wait_for "optimised $W6/out/arrived.png " 20
check S6-arriving-after $(( $(stat -f %z $W6/out/arrived.png 2>/dev/null || echo 0) == 133724 )) \
  "a PNG arriving after the folder reappeared is optimised"

rm -rf $W6/gone
wait_for_count "cannot watch $W6/gone: missing" 2 8
sleep 5   # more rescans: the line must not repeat
S6_MISSING2=$(count_log "cannot watch $W6/gone: missing")
check S6-deleted-one-line $(( S6_MISSING2 == 2 )) \
  "deleted while running: exactly one NEW missing line ($S6_MISSING2 total; need 2)"
mkdir -p $W6/gone
wait_for_count "Z watching $(realpath $W6/gone)" 2 10
S6_WATCHING=$(grep -c "Z watching $(realpath $W6/gone)" "$LOG")
check S6-recreated $(( S6_WATCHING == 2 )) \
  "recreated: watched again ($S6_WATCHING 'watching' lines for it; need 2)"

# ================================================================ S7 restart keeps the settings
# The S6 instance is still running on $W6/settings.json: dump it, restart the app on the
# SAME store, dump again — the two lines must be identical.

DUMP_BEFORE=$(settings_dump)
S7_SHA0=$(sha $W6/settings.json)
stop_app_checked S7-stop
start_app
wait_started 15 || check S7-start 0 "app did not restart"
wait_for "Z watching $(realpath $W6/live)" 5
wait_for "Z watching $(realpath $W6/gone)" 5
DUMP_AFTER=$(settings_dump)
S7_SAME=0; [[ $DUMP_BEFORE == $DUMP_AFTER ]] && S7_SAME=1
check S7-dump-identical $S7_SAME "dump identical after the restart ($DUMP_BEFORE -> $DUMP_AFTER)"
S7_SAME=$(sha_same $W6/settings.json $S7_SHA0)
check S7-store-identical $S7_SAME "settings.json unchanged by the restart itself (sha ${S7_SHA0:0:12}…, same=$S7_SAME)"
stop_app_checked S7b-stop

# ================================================================ S8 command-line mode

# (a) a non-existent file is not created
SETTINGS=$W2/settings.json
S8_NEW=$S/s8/never.json
mkdir -p $S/s8
"$APP_BIN" --watch "$(realpath $W2/dir2)" --optimized-dir $W2/out \
  --cache-dir $S/cache2 --log "$LOG" --pasteboard "$PBNAME" --debug-commands \
  --debug-dry-open --debug-no-drag-monitor --debug-no-activate --settings-file "$S8_NEW" \
  --rescan-interval 5 \
  >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
S8A_PID=$!
APP_PIDS+=($S8A_PID)
APP_PID=$S8A_PID
wait_started 15 || check S8-start 0 "command-line instance did not start"
S8_NOTCREATED=0; [[ ! -e $S8_NEW ]] && S8_NOTCREATED=1
check S8-no-file-created $S8_NOTCREATED "command-line mode: $S8_NEW was never created"
# (b) an existing file keeps its bytes and mtime
S8_SHA0=$(sha $W2/settings.json); S8_M0=$(stat -f %m $W2/settings.json)
sleep 3
S8_SHA1=$(sha $W2/settings.json); S8_M1=$(stat -f %m $W2/settings.json)
S8_SAME=$(sha_same $W2/settings.json $S8_SHA0)
check S8-existing-untouched $(( S8_SAME && S8_M0 == S8_M1 )) \
  "the existing settings.json keeps sha+mtime (sha ${S8_SHA0:0:12}…, same=$S8_SAME, mtime $S8_M0 -> $S8_M1)"
# (c) the dump reports command-line mode; a change is refused
DUMP=$(settings_dump)
S8_MODE=$(settings_field "$DUMP" mode)
S8_WATCH=$(print -r -- "$DUMP" | sed -nE 's/.* watch=\[[^ ]*:([a-z]+)\].*/\1/p')
S8_MODE_OK=0; [[ $S8_MODE == commandline && $S8_WATCH == watching ]] && S8_MODE_OK=1
check S8-dump-commandline $S8_MODE_OK \
  "dump: mode=$S8_MODE, the --watch folder state=$S8_WATCH"
settings_cmd "png-out $W4/newout"
sleep 0.8
DUMP=$(settings_dump)
S8_ERR=$(settings_field "$DUMP" lastError)
S8_ERR_SET=0; [[ -n $S8_ERR && $S8_ERR != none ]] && S8_ERR_SET=1
check S8-png-out-refused $S8_ERR_SET \
  "settings png-out refused in command-line mode (lastError='$S8_ERR')"
stop_app_checked S8-stop

# ================================================================ S9 corrupt settings.json

W9=$S/s9; mkdir -p $W9
SETTINGS=$W9/settings.json
printf 'this is { definitely not json …\n' > $SETTINGS
DEFROOT=$W9/defroot
start_app --debug-default-root "$DEFROOT"
wait_started 15 || check S9-start 0 "app did not start (corrupt settings)"
S9_CORRUPT=$(ls $W9/settings.json.corrupt-* 2>/dev/null | head -1)
S9_RENAMED=0; [[ -n $S9_CORRUPT && $(cat "$S9_CORRUPT") == 'this is { definitely not json …' ]] && S9_RENAMED=1
check S9-renamed $S9_RENAMED "the corrupt file was renamed: ${S9_CORRUPT:t}"
S9_SETTINGS_LINES=$(count_log "settings: $SETTINGS")   # every line about THIS store
check S9-one-line $(( S9_SETTINGS_LINES == 1 )) \
  "exactly one settings log line for the whole event ($S9_SETTINGS_LINES line(s) naming the store — no extra created/loaded line)"
S9_JSON=$(python3 -I - "$SETTINGS" "$DEFROOT" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
root = sys.argv[2]
ok = d["monitoredFolders"] == [root + "/Documents/ScreenShots"] \
     and d["pngOutputFolder"] == root + "/Documents/LitDocBk" \
     and d["pdfOutputFolder"] == root + "/Documents/LitDocBk"
print(1 if ok else 0)
PY
)
check S9-defaults-written $(( S9_JSON == 1 )) "defaults (under --debug-default-root) written and used"
stop_app_checked S9-stop

# ================================================================ S10 the window

W10=$S/s10; mkdir -p $W10/dir1 $W10/out
SETTINGS=$W10/settings.json
cat > $SETTINGS <<EOF
{
  "pdfOutputFolder" : "$W10/out",
  "monitoredFolders" : [
    "$W10/dir1"
  ],
  "pngOutputFolder" : "$W10/out",
  "version" : 1
}
EOF
RESCAN=2
start_app
wait_started 15 || check S10-start 0 "app did not start"
wait_for "Z watching $(realpath $W10/dir1)" 5
# The window is up and stays up: open() only re-orders it now, so a second attempt is
# immune to a one-off user click on the freshly popped-up window (the user works on this
# Mac; clicking the window WOULD front LitDoc — that is the user's click, not ours).
front_check() {  # front_check → 1 when the front app survives an `open`
  local front0 front1
  front0=$(lsappinfo front 2>/dev/null)
  settings_cmd open
  sleep 1.2
  front1=$(lsappinfo front 2>/dev/null)
  [[ -n $front0 && $front0 == $front1 ]] && echo 1 || echo 0
}
settings_cmd open
sleep 1.2
DUMP=$(settings_dump)
S10_OPEN=$(settings_field "$DUMP" window)
check S10-window-visible $(( S10_OPEN == 1 )) "settings open: dump window=$S10_OPEN (need 1)"
S10_FRONT=$(front_check)
[[ $S10_FRONT == 0 ]] && S10_FRONT=$(front_check)   # one retry, see above
check S10-front-unchanged $(( S10_FRONT == 1 ))   "front app unchanged by settings open (--debug-no-activate; the window opens bottom-left, out of the user's way)"
FRONT_NOW=$(lsappinfo front 2>/dev/null)
FRONT_BUNDLE=$(lsappinfo info -only bundleid "$FRONT_NOW" 2>/dev/null)
S10_NOT_CLOPPY=0; [[ -n $FRONT_BUNDLE && $FRONT_BUNDLE != *com.lez.cloppy* && $FRONT_BUNDLE != *com.lez.litdoc* ]] && S10_NOT_CLOPPY=1
check S10-front-not-cloppy $S10_NOT_CLOPPY \
  "front bundle: ${FRONT_BUNDLE:-none} (--debug-no-activate never activates LitDoc; old and new ids alike)"

mkdir -p $SNAP
"$S/postdebug" "snapshot $SNAP/normal" >/dev/null 2>&1
sleep 1
S10_SNAP1=0; [[ -s $SNAP/normal/settings.png && $(stat -f %z $SNAP/normal/settings.png) -gt 5000 ]] && S10_SNAP1=1
check S10-snapshot-normal $S10_SNAP1 \
  "snapshot with the window open: $SNAP/normal/settings.png ($(stat -f %z $SNAP/normal/settings.png 2>/dev/null) bytes)"

rm -rf $W10/dir1
wait_for "cannot watch $W10/dir1: missing" 6
sleep 0.5   # the window model refreshes with the states change
"$S/postdebug" "snapshot $SNAP/missing" >/dev/null 2>&1
sleep 1
S10_SNAP2=0; [[ -s $SNAP/missing/settings.png && $(stat -f %z $SNAP/missing/settings.png) -gt 5000 ]] && S10_SNAP2=1
check S10-snapshot-missing $S10_SNAP2 \
  "snapshot with a missing folder: $SNAP/missing/settings.png ($(stat -f %z $SNAP/missing/settings.png 2>/dev/null) bytes)"

settings_cmd "png-out $W10/dir1"   # refused — the inline message shows in the window
sleep 0.8
S10_REFUSED=$(grep -c 'settings refused: that folder is monitored' "$LOG")
"$S/postdebug" "snapshot $SNAP/refusal" >/dev/null 2>&1
sleep 1
S10_SNAP3=0; [[ -s $SNAP/refusal/settings.png ]] && S10_SNAP3=1
check S10-snapshot-refusal $(( S10_SNAP3 && S10_REFUSED >= 1 )) \
  "snapshot with the inline refusal: $SNAP/refusal/settings.png (refusal lines: $S10_REFUSED)"

settings_cmd close
sleep 0.8
DUMP=$(settings_dump)
check S10-close $(( $(settings_field "$DUMP" window) == 0 )) "settings close: dump window=0"
stop_app_checked S10-stop

# ================================================================ S11 install.sh (fake HOME + shim)

SHIMDIR=$S/shim
FAKEHOME=$S/fakehome
SHIMLOG=$S/launchctl-calls.log
mkdir -p "$SHIMDIR" "$FAKEHOME/Library/LaunchAgents" "$FAKEHOME/Library/Application Support/LitDoc" \
         "$FAKEHOME/Library/Caches" "$FAKEHOME/Library/Logs" "$S/watch11"
cat > "$SHIMDIR/launchctl" <<'SHIM'
#!/bin/zsh
# J11 launchctl shim — records the call; does nothing (the J10 pattern)
print -r -- "launchctl $*" >> "$CLOPPY_SHIM_LOG"
exit 0
SHIM
chmod +x "$SHIMDIR/launchctl"
: > "$SHIMLOG"

run_install() {  # run_install <install.sh args…> — under the fake HOME with the shim
  ( cd "$ROOT" && PATH="$SHIMDIR:$PATH" HOME="$FAKEHOME" \
      CLOPPY_SHIM_LOG="$SHIMLOG" ./install.sh "$@" )
}

# (a) real-layout --print: ProgramArguments = the binary ONLY, settings path shown
S11_OUT=$(run_install --print)
S11_RC=$?
S11_ARGS=$(sed -n '/program arguments:/,$p' <<< "$S11_OUT" | grep -c '^    ')
S11_BIN=0; grep -qF "    $FAKEHOME/Library/Application Support/LitDoc/LitDoc.app/Contents/MacOS/LitDoc" <<< "$S11_OUT" && S11_BIN=1
S11_SETTINGS=0; grep -qF "$FAKEHOME/Library/Application Support/LitDoc/settings.json" <<< "$S11_OUT" && S11_SETTINGS=1
S11_NOWATCH=1; grep -qF -- "--watch" <<< "$S11_OUT" && S11_NOWATCH=0
check S11-print-args $(( S11_RC == 0 && S11_ARGS == 1 && S11_BIN && S11_NOWATCH )) \
  "real-layout --print (rc=$S11_RC): ProgramArguments = the binary only ($S11_ARGS argument line(s), --watch absent=$S11_NOWATCH)"
check S11-print-settings $S11_SETTINGS "--print shows the settings file path"

# (b) --watch without --label/--prefix: exit 64, the Settings-window message, no launchctl
: > "$SHIMLOG"
S11B_OUT=$(run_install --watch "$S/watch11" 2>&1)
S11B_RC=$?
S11B_MSG=0; grep -qF "folders are set in LitDoc's Settings window now" <<< "$S11B_OUT" && S11B_MSG=1
S11B_SHIM=1; [[ -s $SHIMLOG ]] && S11B_SHIM=0
check S11-watch-refused $(( S11B_RC == 64 && S11B_MSG && S11B_SHIM )) \
  "--watch without --label/--prefix: exit $S11B_RC, message shown, no launchctl call"

# (c) --uninstall keeps a planted settings.json (and says so)
printf '{\n  "planted" : true\n}\n' > "$FAKEHOME/Library/Application Support/LitDoc/settings.json"
S11_PLANT_SHA=$(sha "$FAKEHOME/Library/Application Support/LitDoc/settings.json")
mkdir -p "$FAKEHOME/Library/Application Support/LitDoc/LitDoc.app/Contents/MacOS"
printf 'fake binary' > "$FAKEHOME/Library/Application Support/LitDoc/LitDoc.app/Contents/MacOS/LitDoc"
S11C_OUT=$(run_install --uninstall)
S11C_RC=$?
S11C_KEPT=0
[[ -f "$FAKEHOME/Library/Application Support/LitDoc/settings.json" \
   && $(sha "$FAKEHOME/Library/Application Support/LitDoc/settings.json") == $S11_PLANT_SHA ]] && S11C_KEPT=1
S11C_APP=0; [[ ! -e "$FAKEHOME/Library/Application Support/LitDoc/LitDoc.app" ]] && S11C_APP=1
S11C_SAYS=0; grep -qF "kept settings: $FAKEHOME/Library/Application Support/LitDoc/settings.json" <<< "$S11C_OUT" && S11C_SAYS=1
check S11-uninstall-keeps $(( S11C_RC == 0 && S11C_KEPT && S11C_APP && S11C_SAYS )) \
  "--uninstall (rc=$S11C_RC): app removed, settings.json kept and named in the output"

# ================================================================ S12 Pause covers every folder

W12=$S/s12; mkdir -p $W12/dir1 $W12/dir2 $W12/out
SETTINGS=$W12/settings.json
cat > $SETTINGS <<EOF
{
  "pdfOutputFolder" : "$W12/out",
  "monitoredFolders" : [
    "$W12/dir1",
    "$W12/dir2"
  ],
  "pngOutputFolder" : "$W12/out",
  "version" : 1
}
EOF
RESCAN=5
start_app
wait_started 15 || check S12-start 0 "app did not start"
wait_for "Z watching $(realpath $W12/dir1)" 5
wait_for "Z watching $(realpath $W12/dir2)" 5
"$S/postdebug" "menu pause" >/dev/null 2>&1
wait_for "Z paused" 5
cp "$REF" $W12/dir1/paused-1.png; chmod u+w $W12/dir1/paused-1.png
cp "$REF2" $W12/dir2/paused-2.png; chmod u+w $W12/dir2/paused-2.png
sleep 12   # arrivals + ≥ 2 rescans at 5 s, all paused
S12_P1=$(( $(count_log "optimised $W12/out/paused-1.png ") + $(count_log "optimised $W12/out/paused-2.png ") ))
S12_T1=0; [[ $(xattr -p com.lez.litdoc.optimised $W12/dir1/paused-1.png 2>/dev/null) != true \
          && $(xattr -p com.lez.litdoc.optimised $W12/dir2/paused-2.png 2>/dev/null) != true ]] && S12_T1=1
check S12-paused-untouched $(( S12_P1 == 0 && S12_T1 )) \
  "while paused: both folders' PNGs untouched (optimised lines=$S12_P1, markers=none)"
"$S/postdebug" "menu resume" >/dev/null 2>&1
wait_for "Z resumed" 5
sleep 12   # ≥ 2 rescans after the resume: the pause window memory keeps them skipped
S12_P2=$(( $(count_log "optimised $W12/out/paused-1.png ") + $(count_log "optimised $W12/out/paused-2.png ") ))
check S12-after-resume $(( S12_P2 == 0 )) \
  "after Resume: still untouched ($S12_P2 optimised line(s) — they arrived inside the pause window)"
cp "$REF" $W12/dir1/after-resume.png; chmod u+w $W12/dir1/after-resume.png
wait_for "optimised $W12/out/after-resume.png " 20
check S12-new-file-processed $(( $(stat -f %z $W12/out/after-resume.png 2>/dev/null || echo 0) == 133724 )) \
  "a file arriving after the Resume IS processed (133724 bytes)"
stop_app_checked S12-stop

# ================================================================ S13 remove → re-add (fresh add time)

W13=$S/s13; mkdir -p $W13/dir $W13/again $W13/out
SETTINGS=$W13/settings.json
SETTINGS_JSON=$(cat <<JSON
{
  "pdfOutputFolder" : "$W13/out",
  "monitoredFolders" : [
    "$W13/dir"
  ],
  "pngOutputFolder" : "$W13/out",
  "version" : 1
}
JSON
)
print -r -- "$SETTINGS_JSON" > $SETTINGS
RESCAN=2
start_app
wait_started 15 || check S13-start 0 "app did not start"
wait_for "Z watching $(realpath $W13/dir)" 5
DIR13=$(realpath $W13/again)
settings_cmd "add-folder $W13/again"
wait_for "Z watching $DIR13" 5
settings_cmd "remove-folder $W13/again"
wait_for "no longer watching $DIR13" 5
# a PNG arrives while the folder is NOT monitored …
cp "$REF" $W13/again/stale.png; chmod u+w $W13/again/stale.png
sleep 2
# … and the folder is added again: the re-add must record a FRESH add time, so the
# rescan (2 s interval) must keep skipping stale.png over the next rescans.
settings_cmd "add-folder $W13/again"
wait_for_count "Z watching $DIR13" 2 8
sleep 6   # ≥ 2 rescans at 2 s after the re-add
S13_LINES=$(( $(count_log "source $DIR13/stale.png") + $(count_log "error $DIR13/stale.png") ))
S13_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised $W13/again/stale.png 2>/dev/null) != true ]] && S13_TAG=1
S13_NOCOPY=0; [[ ! -e $W13/out/stale.png ]] && S13_NOCOPY=1
check S13-stale-untouched $(( S13_LINES == 0 && S13_TAG && S13_NOCOPY )) \
  "PNG from the un-monitored gap untouched after the re-add ($S13_LINES result lines, marker kept off=$S13_TAG, no copy=$S13_NOCOPY)"
cp "$REF2" $W13/again/fresh13.png; chmod u+w $W13/again/fresh13.png
wait_for "optimised $W13/out/fresh13.png " 20
check S13-arriving-optimised $(( $(stat -f %z $W13/out/fresh13.png 2>/dev/null || echo 0) == 229464 )) \
  "a PNG arriving after the re-add IS optimised ($(stat -f %z $W13/out/fresh13.png 2>/dev/null) bytes)"
stop_app_checked S13-stop

# ================================================================ S14 launch folder, removed → re-added

W14=$S/s14; mkdir -p $W14/dir1 $W14/out
SETTINGS=$W14/settings.json
SETTINGS_JSON=$(cat <<JSON
{
  "pdfOutputFolder" : "$W14/out",
  "monitoredFolders" : [
    "$W14/dir1"
  ],
  "pngOutputFolder" : "$W14/out",
  "version" : 1
}
JSON
)
print -r -- "$SETTINGS_JSON" > $SETTINGS
DIR14=$(realpath $W14/dir1)
RESCAN=2
start_app
wait_started 15 || check S14-start 0 "app did not start"
wait_for "Z watching $DIR14" 5          # monitored at LAUNCH → 10-min lookback
settings_cmd "remove-folder $W14/dir1"
wait_for "no longer watching $DIR14" 5
# a PNG arrives while the folder is NOT monitored …
cp "$REF" $W14/dir1/gap.png; chmod u+w $W14/dir1/gap.png
sleep 2
# … and the launch folder is added back: leaving the list must ALSO drop the launch
# lookback, so the rescan (2 s interval) must keep skipping gap.png after the re-add.
settings_cmd "add-folder $W14/dir1"
wait_for_count "Z watching $DIR14" 2 8
sleep 6   # ≥ 2 rescans at 2 s after the re-add
S14_LINES=$(( $(count_log "source $DIR14/gap.png") + $(count_log "error $DIR14/gap.png") ))
S14_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised $W14/dir1/gap.png 2>/dev/null) != true ]] && S14_TAG=1
S14_NOCOPY=0; [[ ! -e $W14/out/gap.png ]] && S14_NOCOPY=1
check S14-gap-untouched $(( S14_LINES == 0 && S14_TAG && S14_NOCOPY )) \
  "launch-folder PNG from the un-monitored gap untouched after the re-add ($S14_LINES result lines, marker kept off=$S14_TAG, no copy=$S14_NOCOPY)"
cp "$REF2" $W14/dir1/after14.png; chmod u+w $W14/dir1/after14.png
wait_for "optimised $W14/out/after14.png " 20
check S14-arriving-optimised $(( $(stat -f %z $W14/out/after14.png 2>/dev/null || echo 0) == 229464 )) \
  "a PNG arriving after the re-add IS optimised ($(stat -f %z $W14/out/after14.png 2>/dev/null) bytes)"
stop_app_checked S14-stop

# ================================================================ K1–K6 the clipboard switch (§5.6/§5.7, J06 r2)

WK=$S/kblock; mkdir -p $WK/dir $WK/out $WK/drop
SETTINGS=$WK/settings.json
# K4 part 1: a store WITHOUT the key — it must mean ON
printf '{\n  "pdfOutputFolder" : "%s/out",\n  "monitoredFolders" : [ "%s/dir" ],\n  "pngOutputFolder" : "%s/out",\n  "version" : 1\n}\n' $WK $WK $WK > $SETTINGS
RESCAN=2
start_app
wait_started 15 || check K0-start 0 "app did not start (K block)"
wait_for "Z watching $(realpath $WK/dir)" 5
DUMP=$(settings_dump)
K4_ON=$(settings_field "$DUMP" clipboard)
K4_ONOK=0; [[ $K4_ON == on ]] && K4_ONOK=1
check K4-absent-key-means-on $K4_ONOK "a settings.json without copyToClipboard → clipboard=$K4_ON (need on)"

# K1: on → a screenshot's copy lands on the test pasteboard
K1_PB_BEFORE=$($PB "$PBNAME" | sed -n 's/^changecount=//p')
cp "$REF" $WK/dir/k1.png; chmod u+w $WK/dir/k1.png
wait_for "optimised $WK/out/k1.png " 20
sleep 0.8   # the write hops to the main thread just after the log line
K1_OUT=$($PB "$PBNAME")
K1_OK=0
if [[ $(pbfield "$K1_OUT" items) == 1 \
      && $(pbfield "$K1_OUT" item0-png-sha256) == $(sha $WK/out/k1.png) \
      && $(pbfield "$K1_OUT" item0-fileurl) == "file://$WK/out/k1.png" \
      && $(pbfield "$K1_OUT" item0-marker) == true ]]; then K1_OK=1; fi
check K1-screenshot-copied $K1_OK "clipboard=on: the screenshot's copy is on the test pasteboard (item + marker)"

# K2: off → the next screenshot AND the next PNG drop write nothing, files and cards stay
settings_cmd "clipboard off"
wait_for "settings: copy to clipboard off" 5
check K2-switch-line $(( $(count_log "settings: copy to clipboard off") == 1 )) "log: settings: copy to clipboard off"
sleep 0.3
K2_CC0=$($PB "$PBNAME" | sed -n 's/^changecount=//p')
cp "$REF2" $WK/dir/k2-shot.png; chmod u+w $WK/dir/k2-shot.png
wait_for "optimised $WK/out/k2-shot.png " 20
cp "$REF" $WK/drop/k2-drop.png; chmod u+w $WK/drop/k2-drop.png
"$S/postdebug" "drop-sim $WK/drop/k2-drop.png" >/dev/null 2>&1
wait_for "optimised $WK/out/k2-drop.png " 20
sleep 0.8
K2_CC1=$($PB "$PBNAME" | sed -n 's/^changecount=//p')
K2_FILES=0
[[ -f $WK/out/k2-shot.png && -f $WK/out/k2-drop.png ]] && K2_FILES=1
K2_PB_ITEM=$(pbfield "$($PB "$PBNAME")" item0-fileurl)
K2_ITEM_OK=0; [[ $K2_PB_ITEM == "file://$WK/out/k1.png" ]] && K2_ITEM_OK=1   # still K1's — nothing new
check K2-no-clipboard-writes $(( K2_CC0 == K2_CC1 && K2_ITEM_OK )) \
  "off: changeCount $K2_CC0 -> $K2_CC1 and the pasteboard still holds K1's item ($K2_ITEM_OK)"
check K2-files-and-cards $K2_FILES "off: both copies still written ($K2_FILES)"

# K3: off + Restore original still writes (an explicit action, §5.6)
dump_now_cards() { "$S/postdebug" dump >/dev/null 2>&1; sleep 0.4; }
# (the K2 cards may have auto-hidden; re-drop the screenshot to get a fresh card, then restore)
cp "$REF" $WK/drop/k3.png; chmod u+w $WK/drop/k3.png
# a FOLDER card is needed for Restore: use a fresh screenshot
cp "$REF2" $WK/dir/k3-shot.png; chmod u+w $WK/dir/k3-shot.png
wait_for "optimised $WK/out/k3-shot.png " 20
sleep 0.3
K3_INDEX=
for i in 0 1 2 3 4; do
  dump_now_cards
  LINE=$(grep -E "Z card $i kind=[^ ]+ file=k3-shot.png " "$LOG" | tail -1)
  [[ -n "$LINE" ]] && { K3_INDEX=$i; break; }
done
if [[ -n $K3_INDEX ]]; then
  "$S/postdebug" "action $K3_INDEX restore" >/dev/null 2>&1
  sleep 0.5
  K3_OUT=$($PB "$PBNAME")
  K3_ORIG=$(realpath $WK/dir/k3-shot.png)   # the watcher canonicalises /tmp → /private/tmp
  K3_OK=0
  if [[ $(pbfield "$K3_OUT" items) == 1 \
        && $(pbfield "$K3_OUT" item0-restored) == true \
        && $(pbfield "$K3_OUT" item0-png-sha256) == $(sha $WK/dir/k3-shot.png) \
        && $(pbfield "$K3_OUT" item0-string) == "$K3_ORIG" ]]; then K3_OK=1; fi
  K3_NOMARK=0; [[ $(pbfield "$K3_OUT" item0-marker) == "" ]] && K3_NOMARK=1
  check K3-restore-still-writes $(( K3_OK && K3_NOMARK )) \
    "off + Restore original: the original goes on the pasteboard (restored type, no optimised marker)"
else
  check K3-restore-still-writes 0 "no folder card found for k3-shot.png"
fi

# K4 part 2: after one toggle the file contains the key
K4_KEY=$(python3 -I - "$SETTINGS" <<'PY'
import json, sys
print(1 if json.load(open(sys.argv[1])).get("copyToClipboard") is False else 0)
PY
)
check K4-key-written $K4_KEY "after one toggle the store carries \"copyToClipboard\": false"

# K5: the setting survives a restart
stop_app_checked K5-stop
start_app
wait_started 15 || check K5-start 0 "app did not restart (K block)"
DUMP=$(settings_dump)
K5_OFF=$(settings_field "$DUMP" clipboard)
K5_OK=0; [[ $K5_OFF == off ]] && K5_OK=1
check K5-survives-restart $K5_OK "after a restart: clipboard=$K5_OFF (need off)"
stop_app_checked K5b-stop

# K6: command-line mode with --no-clipboard → off; `settings clipboard on` refused
K6_SETTINGS=$WK/ignored.json
STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
"$APP_BIN" --watch "$(realpath $WK/dir)" --optimized-dir $WK/out \
  --no-clipboard --cache-dir $S/cache-k6 --log "$LOG" --pasteboard "$PBNAME" --debug-commands \
  --debug-dry-open --debug-no-drag-monitor --debug-no-activate --settings-file "$K6_SETTINGS" \
  --rescan-interval 5 \
  >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
K6_PID=$!
APP_PIDS+=($K6_PID)
APP_PID=$K6_PID
wait_started 15 || check K6-start 0 "--no-clipboard instance did not start"
DUMP=$(settings_dump)
K6_MODE=$(settings_field "$DUMP" mode)
K6_CLIP=$(settings_field "$DUMP" clipboard)
K6_OK=0; [[ $K6_MODE == commandline && $K6_CLIP == off ]] && K6_OK=1
check K6-commandline-off $K6_OK \
  "command-line mode + --no-clipboard: mode=$K6_MODE clipboard=$K6_CLIP"
settings_cmd "clipboard on"
sleep 0.8
DUMP=$(settings_dump)
K6_ERR=$(settings_field "$DUMP" lastError)
K6_REFUSED=0; [[ -n $K6_ERR && $K6_ERR != none ]] && K6_REFUSED=1
check K6-toggle-refused $K6_REFUSED "settings clipboard on refused in command-line mode (lastError='$K6_ERR')"
stop_app_checked K6-stop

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
S_REAL_SETTINGS=0
if [[ ! -e $REAL_SETTINGS ]]; then
  S_REAL_SETTINGS=1
elif [[ $(sha "$REAL_SETTINGS") == "$REAL_SETTINGS_SHA0" ]]; then
  S_REAL_SETTINGS=1
fi
check Z-real-settings $S_REAL_SETTINGS \
  "the REAL settings.json ($REAL_SETTINGS) untouched by this suite (sha ${REAL_SETTINGS_SHA0:0:12}…)"

LEFT=0; LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    LEFT=$(( LEFT + 1 ))
    LEFT_DETAIL="$LEFT_DETAIL $pid"
  fi
done
check Z-nothing-running $(( LEFT == 0 )) "every instance this test started has exited (still running:${LEFT_DETAIL:- none})"
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
# The pasteboard server logs one "sandbox_extension_consume failed" line on stderr for every
# drag-pasteboard read (J05's observation) — everything else must be silent.
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "app wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr besides the pasteboard-server noise (should be none)"
TMP_LEFT=$(ls -A "$S" 2>/dev/null | grep -c '^\.settings\.json\.tmp' || true)
TMP_LEFT2=$(ls -A "$S/first-start" "$S/s2" "$S/s6" "$S/s9" "$S/s10" 2>/dev/null | grep -c '^\.settings\.json\.tmp' || true)
check Z-no-temp-left $(( TMP_LEFT == 0 && TMP_LEFT2 == 0 )) "no .settings.json.tmp-* left behind anywhere"
BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
check Z-log-format $(( BADLINES == 0 )) "$BADLINES malformed log line(s) (every line: ISO-8601 UTC prefix)"
check Z-no-drag-monitor $(( $(count_log "drag monitor started (pasteboard=drag)") == 0 )) \
  "$(count_log 'drag monitor started (pasteboard=drag)') real drag-monitor line(s) (every instance runs --debug-no-drag-monitor)"

# ---------------------------------------------------------------- summary

print ""
print "J11: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
