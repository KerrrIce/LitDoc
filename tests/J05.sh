#!/bin/zsh
# J05 — the drop zone, PNGs only (PLAN.md §5.5, §9 "Drop zone"; brief /tmp/cloppy-qc/briefs/J05.md).
# Scratch folder /tmp/cloppy-J05 only; the named pasteboards com.lez.litdoc.test-J05 (results)
# and com.lez.litdoc.test-J05-drag (the drag source) keep everything off the real clipboard
# and the REAL drag pasteboard — nothing ever writes NSPasteboard(name: .drag) or reads the
# general one. Every instance runs --debug-no-drag-monitor, so the user's own drags during
# the test can never show a test instance's zone, and --debug-mouse-buttons-up /
# --debug-slow-drag-read drive the safety net and the slow read without touching the real
# mouse. The REAL LitDoc (LaunchAgent com.lez.litdoc since the 2026-10-19 install) stays
# untouched: its pid is recorded read-only at the start (launchctl print) and verified at
# the end; the retired com.lez.cloppy agent must stay unloaded (checked too). Tests stop
# only the instances they started. Cards and the zone really appear on the user's screen
# while this runs (like J03); nothing is ever opened or shared (--debug-dry-open throughout).
# Drop paths are space-free copies in drop/ — the debug command channel splits on spaces.
# Checks:
#   D1  drag-moved with a PNG on the drag pasteboard → zone visible, bottom-right of ITS
#       screen, 196 pt wide (± height ~120); with 2 cards on screen directly above the top
#       card (same 8 pt gap); sharingType none (D13's first half)
#   D2  never for a .txt, a folder, a folder NAMED .png, plain text, a missing PNG, a
#       marker drag; a mixed PNG + .txt drag does show it. (J06 changed the spec: a PDF
#       drag DOES show the zone now — checked here as D2-pdf-shows.)
#   D3  drag-up without a drop hides it; an unchanged changeCount does not read again
#   D4  safety net: --debug-mouse-buttons-up, one drag-moved, then nothing → hidden ≤ 3 s
#   D5  --debug-slow-drag-read 3: dump answers within 0.3 s while the read is pending
#       (visible=0 there), the zone appears only after the read
#   D6  drop-sim of the reference PNG → copy in opt/ ≈133724 bytes, 3138×662, 144 dpi,
#       tagged; the original's sha/size/birth/mtime/xattrs unchanged and NO marker; a
#       running card within 0.5 s, then done "487 KB → 134 KB (−73 %)" with buttons
#       Close|Show in Finder|Share; the pasteboard holds the copy's bytes + file URL;
#       the zone is hidden after the drop
#   D7  3 PNGs + 1 .txt → 3 copies, 3 cards, one ignored line; ONE clipboard write with
#       all three copies in drop order (§5.7, J15 "All results together")
#   D8  the same PNG dropped twice → <name>.png and "<name> 2.png", the first unchanged
#   D9  a symlink to a PNG → ignored at the door (regular-file rule, J13); the target
#       unchanged, no copy of that name
#   D10 while paused (menu pause) a drop still works
#   D11 drop-hover png → highlighted=1; drop-exit → 0; drop-hover txt → 0
#   D12 drag-item <i> on a done card lists the file URL type AND com.lez.litdoc.optimised
#   D13 sharingType none without --show-in-screenshots, readOnly with it
#   D14 the safety timer runs only while the zone is visible: off before any drag, on while
#       shown, off after drag-up and after the safety-net hide (J05 round 2)
#   D15 draggingUpdated never re-reads the pasteboard: drop-hover + 20 drop-update calls
#       grow destReads by exactly 1 and the highlight stays on (J05 round 2)
# Snapshots for the supervisor: /tmp/cloppy-J05/snap/ — zone alone, zone highlighted,
# zone above two cards (a composite of the separate cacheDisplay renders).
# Re-runnable: wipes the scratch folders at the start.

set -u
zmodload zsh/datetime   # EPOCHREALTIME for the latency checks (D4/D5/D6)

ROOT=${0:A:h:h}   # …/tests/J05.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J05
PBNAME=com.lez.litdoc.test-J05
DRAGPB=com.lez.litdoc.test-J05-drag
LOG=$S/litdoc.log
SNAP=$S/snap
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded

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

pbfield() { print -r -- "$1" | sed -n "s/^$2=//p" | head -1 }

xattr_names() {  # sorted xattr names, one per line
  xattr -l -- "$1" 2>/dev/null | while IFS= read -r line; do print -r -- "${line%%:*}"; done | sort
}

sips_val() { sips -g "$1" "$2" 2>/dev/null | tail -1 | awk '{print $2}' }

# Optimised-line parser: “… optimised <path> <before> -> <after> bytes (-NN%) [folder|copy]”.
parse_result() {  # parse_result <path>  → BEFORE/AFTER/PCT/MODE (0/empty when nothing matched)
  local line
  line=$(grep -F "optimised $1 " "$LOG" | head -1 \
         | sed -E 's/.* ([0-9]+) -> ([0-9]+) bytes \(-([0-9]+)%\) \[(folder|copy)\]$/\1 \2 \3 \4/')
  BEFORE=0; AFTER=0; PCT=0; MODE=
  [[ -n $line ]] && read -r BEFORE AFTER PCT MODE <<< "$line"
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

# Lines that recur (zone shown, drag ignored, source …) need the NEXT occurrence, not any
# old one: wait until the count grows by one (or to <want>).
wait_for_new() {  # wait_for_new <fixed string> [timeout]
  local pattern=$1 timeout=${2:-10}
  local before; before=$(grep -cF -- "$pattern" "$LOG")
  wait_for_count "$pattern" $(( before + 1 )) "$timeout"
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

# Any exit path — a normal end, a failed check, an aborted run — stops every instance THIS
# test started. An orphaned instance would keep answering the SAME debug channel and racing
# the SAME named pasteboards after the script is gone (its work lands in deleted log files,
# its pasteboard writes make the next run's fail with CFPasteboard errors), so nothing this
# script ever started is allowed to outlive it.
cleanup_instances() {
  local pid
  for pid in ${APP_PIDS:-}; do kill -TERM $pid 2>/dev/null; done
  for pid in ${APP_PIDS:-}; do wait $pid 2>/dev/null; done
}
trap cleanup_instances EXIT

STARTED_AT_COUNT=0
start_app() {  # start_app [extra args…] — always the J05 debug layout (see the header)
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  "$APP_BIN" --watch "$S/watch" --cache-dir "$S/cache" --log "$LOG" \
    --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 --debug-commands \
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

# ---------------------------------------------------------------- debug-channel helpers

# Posts `dump`, waits for the dump's OWN zone line ("zone visible=…", printed after "cards
# <n>" — the "zone shown/hidden" event lines never match, so they cannot end the wait
# early), sets DUMP to the card lines + "cards N" and ZONE to that line (timestamp off).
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

# post_and_wait <command> <pattern> — takes the pattern's count BEFORE posting (the app may
# answer faster than a count taken afterwards, which would wait for one occurrence too many
# and time out), posts, then waits for the next occurrence. Every visible-zone check must
# finish within ~2 s of its drag-moved: nobody holds a mouse button in a test, so the safety
# net correctly hides the zone 2 s after the last drag event.
post_and_wait() {
  local command=$1 pattern=$2 timeout=${3:-10}
  local before; before=$(grep -cF -- "$pattern" "$LOG")
  "$S/postdebug" "$command"
  wait_for_count "$pattern" $(( before + 1 )) "$timeout"
}

card_line() { print -r -- "$DUMP" | grep -F "card $1 kind=" }
card_field() { print -r -- "$(card_line $1)" | sed -E "s/.* $2=([^ ]+).*/\1/" }
card_buttons() { print -r -- "$(card_line $1)" | sed -nE 's/.* buttons=(.*) state=.*/\1/p' }
card_file()   { print -r -- "$(card_line $1)" | sed -E 's/^card [0-9]+ kind=[^ ]+ file=(.*) status=.*/\1/' }
card_status() { print -r -- "$(card_line $1)" | sed -nE 's/^.* status="(.*)" frame=.*/\1/p' }
# frame=x,y,w,h visible=x,y,w,h → "x y w h vx vy vw vh"
card_nums()   { print -r -- "$(card_line $1)" | sed -nE 's/.* frame=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+) visible=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+).*/\1 \2 \3 \4 \5 \6 \7 \8/p' }
dump_count() { print -r -- "$DUMP" | sed -nE 's/^cards ([0-9]+)$/\1/p' }
card_log_line() {  # the most recent "card …" dump line for <name>, straight from the log
  print -r -- "$(grep -E "Z card [0-9]+ kind=[^ ]+ file=$1 " "$LOG" | tail -1)"
}
index_of_file() {  # index_of_file <name> → INDEX (empty when absent)
  INDEX=
  local i
  for i in 0 1 2 3 4; do
    [[ $(card_line $i) == "" ]] && continue
    [[ $(card_file $i) == "$1" ]] && { INDEX=$i; return }
  done
}

zone_field() { print -r -- "$ZONE" | sed -E "s/.* $1=([^ ]+).*/\1/" }
zone_nums()  { print -r -- "$ZONE" | sed -nE 's/.* frame=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+) .*/\1 \2 \3 \4/p' }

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
# with the same scratch paths. Such a leftover matches this suite's unique --drag-pasteboard
# name — nothing else ever passes it (not the real agent, not the other suites) — so stop it
# before anything starts, and say so.
STRAGGLERS=$(pgrep -f 'drag-pasteboard com\.lez\.litdoc\.test-J05-drag' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover J05 instance(s) from an earlier run: ${(f)STRAGGLERS}"
  for pid in ${(f)STRAGGLERS}; do kill -TERM $pid 2>/dev/null; done
  sleep 1
fi

rm -rf "$S"
mkdir -p "$S/watch" "$S/cache" "$S/opt" "$S/drop" "$SNAP/zone-alone" "$SNAP/zone-highlighted" \
         "$SNAP/zone-cards"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"
WATCH=$(realpath "$S/watch")
OPT="$S/opt"

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
for tool in postdebug pbdump pbwrite screengeo zonecompose; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PB="$S/pbdump"
PBWRITE="$S/pbwrite"
SCREENGEO="$S/screengeo"
ZONECOMPOSE="$S/zonecompose"
GEO=$("$SCREENGEO")

screen_visible() {  # screen_visible <id> → "vx vy vw vh" of that display's visibleFrame
  print -r -- "$GEO" | grep -F "id=$1 " | sed -nE 's/.* visible=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+).*/\1 \2 \3 \4/p'
}

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)
[[ -f $REF ]] || { print "FAIL setup — reference fixture not found: $REF"; exit 1 }
REF_SHA=$(sha "$REF")

# Space-free drop sources (the debug channel splits commands on spaces), one per case.
drop_copy() {  # drop_copy <fixture> <name> — new copy in drop/; prints nothing
  cp -- "$1" "$S/drop/$2"
  chmod u+w "$S/drop/$2"
}
drop_copy "$REF" ref.png
typeset -a FIXTURES   # the six fixtures over 50 KB
for f in "$FIX"/*.png(N); do
  [[ $f == $REF ]] && continue
  (( $(stat -f %z "$f") > 50000 )) && FIXTURES+=("$f")
done
check S1 $(( ${#FIXTURES[@]} == 5 )) "${#FIXTURES[@]} fixtures over 50 KB besides the reference (need 5)"
drop_copy "${FIXTURES[1]}" d7a.png
drop_copy "${FIXTURES[2]}" d7b.png
drop_copy "${FIXTURES[3]}" d7c.png
drop_copy "${FIXTURES[4]}" d8.png
drop_copy "${FIXTURES[5]}" d9target.png
ln -s "$S/drop/d9target.png" "$S/drop/d9link.png"   # the D9 symlink
drop_copy "${FIXTURES[1]}" r3a.png                  # run 3's two cards (fresh names: opt/ holds
drop_copy "${FIXTURES[2]}" r3b.png                  # run 2's copies already, clash → " 2.png")
printf 'this is a text file, not a PNG\n' > "$S/drop/notes.txt"
mkdir -p "$S/drop/subdir" "$S/drop/dir.png"          # a folder, and a folder NAMED .png
printf '%%PDF-1.4\nnot really a pdf, but the extension is what is checked\n' > "$S/drop/paper.pdf"

GENERAL0=$($PB --general-changecount)

# ================================================================ run 1: zone behaviour, no drops

start_app
wait_started 15 || { check S2 0 "app did not start"; print "J05: $PASS passed, $FAIL failed (aborted)"; exit 1 }
check S2 1 "app started with --debug-commands --debug-no-drag-monitor --drag-pasteboard"
wait_for "debug commands enabled" 5
check S3 $(( $? == 0 )) "debug channel registered"

# ---------------------------------------------------------------- D14 the safety timer sleeps when idle

dump_now
[[ $(zone_field safetyTimer) == off ]]; D14_IDLE=$?
check D14-idle-off $(( D14_IDLE == 0 )) \
  "before any drag the safety timer is off: $ZONE"

# ---------------------------------------------------------------- D1 zone appears, bottom-right

"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
post_and_wait drag-moved "zone shown" 5
check D1-shown $(( $? == 0 )) "drag-moved with a PNG on the drag pasteboard → 'zone shown'"
dump_now
check D1-visible $(( $(zone_field visible) == 1 )) "zone line: $ZONE"
read -r ZX ZY ZW ZH <<< "$(zone_nums)"
ZSID=$(zone_field screen)
read -r VX VY VW VH <<< "$(screen_visible "$ZSID")"
D1_PLACE=0
if (( ZW == 196 && ZH >= 100 && ZH <= 140 )); then
  (( (VX + VW) - (ZX + ZW) == 16 )) && (( ZY - VY == 16 )) && D1_PLACE=1
fi
check D1-placement $D1_PLACE \
  "${ZW}x${ZH} pt (need 196 wide, ~120 high), right edge $(( (VX+VW)-(ZX+ZW) )) pt from the visible frame, bottom $(( ZY - VY )) pt (screen $ZSID, visible ${VW}x${VH})"
[[ $(zone_field sharingType) == none ]]; D13A=$?
check D13-sharing-none $(( D13A == 0 )) \
  "sharingType=$(zone_field sharingType) without --show-in-screenshots"
[[ $(zone_field safetyTimer) == on ]]; D14_ON=$?
check D14-on-while-shown $(( D14_ON == 0 )) \
  "zone shown → safety timer on: $ZONE"

# ---------------------------------------------------------------- D3 drag-up hides; no re-read

"$S/postdebug" drag-up
# Poll the app's own dump until the zone reports hidden (≤ ~1.5 s): the fade-out takes
# 0.12 s and a main-thread stall can delay both it and this sample by more than a fixed
# sleep — the zone must be GONE shortly after the mouse-up, whenever that lands (J11 r2).
D3_VISIBLE=1
for i in {1..6}; do
  sleep 0.25
  dump_now
  D3_VISIBLE=$(zone_field visible)
  [[ $D3_VISIBLE == 0 ]] && break
done
check D3-drag-up-hides $(( D3_VISIBLE == 0 )) "drag-up without a drop → hidden (last sample visible=$D3_VISIBLE)"
[[ $(zone_field safetyTimer) == off ]]; D14_OFF=$?
check D14-off-after-hide $(( D14_OFF == 0 )) \
  "hidden by drag-up → safety timer off again: $ZONE"
R3A=$(zone_field reads)
"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
post_and_wait drag-moved "zone shown" 5
dump_now
R3B=$(zone_field reads)
check D3-read-on-change $(( R3B > R3A && $(zone_field visible) == 1 )) \
  "a NEW changeCount reads again: reads $R3A -> $R3B, visible=1"
"$S/postdebug" drag-moved   # same changeCount — must NOT read again
sleep 0.5
dump_now
R3C=$(zone_field reads)
check D3-no-read-unchanged $(( R3C == R3B )) "unchanged changeCount: reads $R3B -> $R3C (need no new read)"
"$S/postdebug" drag-up
sleep 0.3

# ---------------------------------------------------------------- D2 never for …

d2_case() {  # d2_case <id> <pbwrite-specs…> — one hidden-case: drag-moved → still hidden
  local id=$1; shift
  "$PBWRITE" "$DRAGPB" "$@"
  "$S/postdebug" drag-moved
  sleep 0.5
  dump_now
  check "D2-$id" $(( $(zone_field visible) == 0 )) "zone stays hidden: $ZONE"
}
d2_case txt "file=$S/drop/notes.txt"
d2_case folder "file=$S/drop/subdir"
d2_case folder-named-png "file=$S/drop/dir.png"
d2_case text "text=just some selected text"
d2_case missing "file=$S/drop/missing.png"
d2_case marker "file=$S/drop/ref.png,marker"
check D2-ignore-lines $(( $(count_log "drag ignored (no PNG or PDF in drag)") >= 5 \
                        && $(count_log "drag ignored (own marker)") >= 1 )) \
  "$(count_log 'drag ignored (no PNG or PDF in drag)') 'no PNG or PDF' + $(count_log 'drag ignored (own marker)') 'marker' line(s)"

# … a PDF drag shows the zone since J06 (§5.5: PNG and PDF)
"$PBWRITE" "$DRAGPB" "file=$S/drop/paper.pdf"
post_and_wait drag-moved "zone shown" 5
dump_now
check D2-pdf-shows $(( $(zone_field visible) == 1 )) "drag-moved with a PDF → zone visible (J06): $ZONE"
"$S/postdebug" drag-up
sleep 0.3

# … but a mixed PNG + .txt drag shows it
"$PBWRITE" "$DRAGPB" "file=$S/drop/notes.txt" "file=$S/drop/ref.png"
post_and_wait drag-moved "zone shown" 5
dump_now
check D2-mixed $(( $(zone_field visible) == 1 )) "mixed PNG + .txt drag → visible=$(zone_field visible)"
"$S/postdebug" drag-up
sleep 0.3

# ---------------------------------------------------------------- D11 highlight on hover

"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
post_and_wait drag-moved "zone shown" 5
"$S/postdebug" "snapshot $SNAP/zone-alone"   # un-highlighted look for the supervisor
sleep 0.4
"$S/postdebug" "drop-hover $S/drop/ref.png"
sleep 0.3
dump_now
check D11-hover-png $(( $(zone_field highlighted) == 1 )) "drop-hover png → highlighted=$(zone_field highlighted)"
"$S/postdebug" "snapshot $SNAP/zone-highlighted"
sleep 0.4
"$S/postdebug" drop-exit
sleep 0.3
dump_now
check D11-exit $(( $(zone_field highlighted) == 0 )) "drop-exit → highlighted=$(zone_field highlighted)"
# J14 r2: a no-snapshot hover is provisionally accepted (types only) and corrected in
# the background. Refresh the drag event first (a new snapshot for it exists; the 2 s
# safety net stays far away), then WAIT for the correction before the mouse-up —
# D11-still-hides must test the drag-up itself, not the correction's timing or the net,
# and the correction must release the mouse-up again (dropInProgress) for a non-droppable
# drag: hovering a .txt and letting go elsewhere must hide the zone at once.
"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
"$S/postdebug" drag-moved
sleep 0.5
"$S/postdebug" "drop-hover $S/drop/notes.txt"   # new pasteboard → no snapshot → provisional
D11_CORRECTED=0
for i in {1..20}; do
  dump_now
  [[ $(zone_field highlighted) == 0 ]] && { D11_CORRECTED=1; break; }
  sleep 0.25
done
check D11-hover-txt $(( D11_CORRECTED )) "drop-hover txt: provisional highlight corrected off main (highlighted=$(zone_field highlighted))"
dump_now
D11_VISIBLE=$(zone_field visible)
"$S/postdebug" drag-up
sleep 0.3
dump_now
check D11-still-hides $(( D11_VISIBLE == 1 && $(zone_field visible) == 0 )) \
  "drag-up after the corrected .txt hover: visible $D11_VISIBLE -> $(zone_field visible) (the mouse-up hides the zone again)"

# ---------------------------------------------------------------- D15 draggingUpdated never re-reads
# Acceptance is decided ONCE per drag (draggingEntered, keyed by the dragging sequence
# number); the ~60 Hz draggingUpdated stream must return the cached decision — drop-hover
# (one entered read) plus 20 drop-update calls may grow destReads by exactly 1.

dump_now
D15A=$(zone_field destReads)
D15_OK=0; D15_WHY="destReads missing from the dump line"
if [[ $D15A == <-> ]]; then
  "$S/postdebug" "drop-hover $S/drop/ref.png"
  sleep 0.3
  "$S/postdebug" "drop-update 20"
  sleep 0.3
  dump_now
  D15B=$(zone_field destReads)
  D15_HL=$(zone_field highlighted)
  D15_WHY="destReads $D15A -> $D15B after hover + 20 updates, highlighted=$D15_HL"
  [[ $D15B == $(( D15A + 1 )) && $D15_HL == 1 ]] && D15_OK=1
fi
check D15-update-no-reread $D15_OK "$D15_WHY (need +1 exactly, highlighted=1)"
"$S/postdebug" drop-exit
sleep 0.3

stop_app_checked A-stop

# ================================================================ run 2: drops

start_app
wait_started 15 || { check S4 0 "app did not start (run 2)"; print "J05: $PASS passed, $FAIL failed (aborted)"; exit 1 }

# ---------------------------------------------------------------- D6 one PNG dropped

O_SHA=$(sha "$S/drop/ref.png"); O_SIZE=$(stat -f %z "$S/drop/ref.png")
O_BIRTH=$(stat -f '%B' "$S/drop/ref.png"); O_MTIME=$(stat -f '%m' "$S/drop/ref.png")
O_XATTRS=$(xattr_names "$S/drop/ref.png")

"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
post_and_wait drag-moved "zone shown" 5
T6A=$EPOCHREALTIME
"$S/postdebug" "drop-sim $S/drop/ref.png"
D6_RUNNING=0
for i in {1..10}; do
  "$S/postdebug" dump
  sleep 0.05
  [[ $(card_log_line ref.png) == *"state=running"* ]] && { D6_RUNNING=1; T6B=$EPOCHREALTIME; break }
  T6B=$EPOCHREALTIME
  D6_LATE=$(awk -v a="$T6A" -v b="$T6B" 'BEGIN { print (b - a > 0.5) ? 1 : 0 }')
  (( D6_LATE )) && break
done
T6B=$EPOCHREALTIME
D6_T=$(awk -v a="$T6A" -v b="$T6B" 'BEGIN { printf "%.2f", b - a }')
check D6-card-at-once $(( D6_RUNNING && $(awk -v t="$D6_T" 'BEGIN { print (t <= 0.5) ? 1 : 0 }') )) \
  "running card ${D6_T}s after the drop (need <= 0.50 s, found=$D6_RUNNING)"
wait_for "dropped 1 file(s)" 5
check D6-dropped-line $(( $? == 0 )) "log line: $(grep -F 'dropped 1 file(s)' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
if wait_for "optimised $OPT/ref.png " 25; then
  check D6-optimised 1 "one 'optimised … [copy]' line for opt/ref.png"
else
  check D6-optimised 0 "no optimised line for opt/ref.png within 25 s"
fi
sleep 0.8   # the pasteboard write hops to the main thread just after the log line
dump_now

parse_result "$OPT/ref.png"
SIZE_NOW=$(stat -f %z "$OPT/ref.png")
NUM_OK=0; [[ $BEFORE == 486642 && $MODE == copy ]] && NUM_OK=1
check D6-numbers $NUM_OK "log says $BEFORE -> $AFTER bytes [$MODE], copy on disk $SIZE_NOW bytes (dropped copy of the 486642-byte fixture)"
check D6-expected-size $(( AFTER >= 131000 && AFTER <= 136000 && SIZE_NOW == AFTER )) \
  "copy size $AFTER bytes (expected ≈133724 from png-research.md), on disk $SIZE_NOW"
check D6-source-line $(( $(count_log "source $S/drop/ref.png") == 1 )) \
  "one 'source <original>' line before it, as folder mode does"
PW=$(sips_val pixelWidth "$OPT/ref.png"); PH=$(sips_val pixelHeight "$OPT/ref.png")
PD=$(sips_val dpiWidth "$OPT/ref.png")
check D6-copy-shape $(( PW == 3138 && PH == 662 && ${PD%%.*} == 144 )) \
  "copy ${PW}x${PH} at ${PD} dpi (need 3138x662, 144 — pHYs kept)"
D6_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised "$OPT/ref.png" 2>/dev/null) == true ]] && D6_TAG=1
check D6-copy-tagged $D6_TAG "the copy carries com.lez.litdoc.optimised"

# the original: completely untouched — bytes, dates, xattr names, and NO marker
O_SHA2=$(sha "$S/drop/ref.png"); O_SIZE2=$(stat -f %z "$S/drop/ref.png")
O_BIRTH2=$(stat -f '%B' "$S/drop/ref.png"); O_MTIME2=$(stat -f '%m' "$S/drop/ref.png")
O_XATTRS2=$(xattr_names "$S/drop/ref.png")
ORIG_OK=0
[[ $O_SHA2 == $O_SHA && $O_SIZE2 == $O_SIZE && $O_BIRTH2 == $O_BIRTH && $O_MTIME2 == $O_MTIME \
   && "$(print -r -- "$O_XATTRS2")" == "$(print -r -- "$O_XATTRS")" ]] && ORIG_OK=1
check D6-original-untouched $ORIG_OK \
  "original: sha ${O_SHA2:0:12}… == ${O_SHA:0:12}…, size $O_SIZE -> $O_SIZE2, birth/mtime unchanged, xattr names unchanged"
D6_NOMARK=1; xattr -p com.lez.litdoc.optimised "$S/drop/ref.png" >/dev/null 2>&1 && D6_NOMARK=0
check D6-original-no-marker $D6_NOMARK "the dropped original carries NO marker xattr (unlike screenshots)"

# the card: done, Clop-like status, dropped buttons (no Restore)
check D6-one-card $(( $(dump_count) == 1 )) "dump shows $(dump_count) card(s)"
D6_DONE=0
if [[ $(card_field 0 state) == done && $(card_field 0 kind) == dropped \
     && $(card_status 0) == "487 KB → 134 KB (−73 %)" ]]; then D6_DONE=1; fi
check D6-card-done $D6_DONE \
  "card: kind=$(card_field 0 kind) state=$(card_field 0 state) status=\"$(card_status 0)\""
D6_BTNS=0; [[ $(card_buttons 0) == "Close|Show in Finder|Share" ]] && D6_BTNS=1
check D6-card-buttons $D6_BTNS \
  "buttons=$(card_buttons 0) (no Restore — the original was never changed)"
"$S/postdebug" "hover 0 on"   # keep the card alive through D12/D7 (auto-hide is 8 s)

# the pasteboard holds the copy's bytes and file URL
PBOUT=$($PB "$PBNAME")
D6_PB=0
[[ $(pbfield "$PBOUT" items) == 1 \
   && $(pbfield "$PBOUT" item0-png-sha256) == $(sha "$OPT/ref.png") \
   && $(pbfield "$PBOUT" item0-fileurl) == "file://$OPT/ref.png" \
   && $(pbfield "$PBOUT" item0-marker) == true ]] && D6_PB=1
check D6-pasteboard $D6_PB \
  "pasteboard: $(pbfield "$PBOUT" items) item, png sha == the copy's, file URL file://$OPT/ref.png, marker present"

# the zone is hidden after the drop
check D6-zone-hidden $(( $(zone_field visible) == 0 )) "zone hidden after the drop: $ZONE"

# ---------------------------------------------------------------- D12 the card's drag-out item

"$S/postdebug" "drag-item 0"
wait_for "drag-item 0 types=" 5
D12_LINE=$(grep -E 'Z drag-item 0 types=' "$LOG" | tail -1)
[[ $D12_LINE == *"public.file-url"* && $D12_LINE == *"com.lez.litdoc.optimised"* ]]; D12_OK=$?
check D12-drag-item $(( D12_OK == 0 )) \
  "drag-item lists the file URL type AND the marker: ${D12_LINE#*Z }"

# ---------------------------------------------------------------- D7 three PNGs + one .txt

"$S/postdebug" "drop-sim $S/drop/d7a.png $S/drop/d7b.png $S/drop/d7c.png $S/drop/notes.txt"
wait_for "dropped 3 file(s)" 5
check D7-dropped-line $(( $? == 0 )) "log line: $(grep -F 'dropped 3 file(s)' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
wait_for "optimised $OPT/d7a.png " 25
wait_for "optimised $OPT/d7b.png " 25
wait_for "optimised $OPT/d7c.png " 25
D7_OK=1
for n in d7a d7b d7c; do
  [[ -f "$OPT/$n.png" ]] || D7_OK=0
done
check D7-three-copies $(( D7_OK && $(ls "$OPT" | grep -c '^d7[abc]\.png$') == 3 )) \
  "3 copies in opt/: $(ls "$OPT" | grep '^d7' | tr '\n' ' ')"
check D7-ignored-one $(( $(count_log "ignored $S/drop/notes.txt: not a PNG or PDF") == 1 )) \
  "$(count_log "ignored $S/drop/notes.txt: not a PNG or PDF") ignored line for the .txt: $(grep -F "ignored $S/drop/notes.txt" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
sleep 0.8   # the ONE batch write lands just after the last result line (§5.7, J15)
dump_now
D7_CARDS=0
if (( $(dump_count) == 4 )); then
  D7_CARDS=1
  for n in ref.png d7a.png d7b.png d7c.png; do
    index_of_file "$n"
    [[ -n $INDEX ]] || D7_CARDS=0
  done
fi
check D7-three-cards $D7_CARDS "4 cards on screen (ref + 3 dropped): dump says $(dump_count)"
PB7=$($PB "$PBNAME")
D7_BATCH=0
[[ $(pbfield "$PB7" items) == 3 \
   && $(pbfield "$PB7" item0-png-sha256) == $(sha "$OPT/d7a.png") \
   && $(pbfield "$PB7" item1-png-sha256) == $(sha "$OPT/d7b.png") \
   && $(pbfield "$PB7" item2-png-sha256) == $(sha "$OPT/d7c.png") ]] && D7_BATCH=1
check D7-clipboard-batch $D7_BATCH \
  "ONE write: 3 items in drop order (d7a $(sha "$OPT/d7a.png" | cut -c1-8)…, d7b $(sha "$OPT/d7b.png" | cut -c1-8)…, d7c $(sha "$OPT/d7c.png" | cut -c1-8)…)"
check D7-batch-line $(( $(count_log "clipboard: 3 results of a 3-file drop") == 1 )) \
  "log: clipboard: 3 results of a 3-file drop (nothing per file)"

# ---------------------------------------------------------------- D8 the same PNG twice

"$S/postdebug" "drop-sim $S/drop/d8.png"
wait_for "optimised $OPT/d8.png " 25
sleep 0.3
D8_FIRST=$(sha "$OPT/d8.png")
"$S/postdebug" "drop-sim $S/drop/d8.png"
wait_for "optimised $OPT/d8 2.png " 25
D8_NAME=0; [[ -f "$OPT/d8 2.png" ]] && D8_NAME=1
check D8-clash-name $D8_NAME "second drop → '$(ls "$OPT" | grep '^d8' | tr '\n' ' ')'"
D8_SAME=0; [[ $(sha "$OPT/d8.png") == "$D8_FIRST" ]] && D8_SAME=1
check D8-first-unchanged $D8_SAME \
  "the first copy is unchanged (${D8_FIRST:0:12}…)"
D8_BOTH=0
[[ $(xattr -p com.lez.litdoc.optimised "$OPT/d8.png" 2>/dev/null) == true \
   && $(xattr -p com.lez.litdoc.optimised "$OPT/d8 2.png" 2>/dev/null) == true ]] && D8_BOTH=1
check D8-both-tagged $D8_BOTH "both copies tagged"

# ---------------------------------------------------------------- D9 a symlink
# J13 (audit B05): the droppable check requires a REGULAR file (lstat) — a dropped
# symlink is ignored at the door (one log line, no card), like the monitor's own
# isRegularDraggable always did; the target is never touched.

D9_SHA=$(sha "$S/drop/d9target.png")
"$S/postdebug" "drop-sim $S/drop/d9link.png"
if wait_for "ignored $S/drop/d9link.png: not a PNG or PDF" 20; then
  check D9-ignored-line 1 "ignored line: $(grep -F "ignored $S/drop/d9link.png" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check D9-ignored-line 0 "no ignored line for the symlink within 20 s (last d9: $(grep d9link "$LOG" | tail -1 | cut -c1-100))"
fi
sleep 0.8
dump_now
D9_CARD=0
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  if [[ $(card_file $i) == d9link.png ]]; then
    D9_CARD=1
    break
  fi
done
check D9-no-card $(( D9_CARD == 0 )) "no card for the dropped symlink (found=$D9_CARD, need 0)"
D9_SAME=0; [[ $(sha "$S/drop/d9target.png") == "$D9_SHA" ]] && D9_SAME=1
check D9-target-unchanged $D9_SAME \
  "the symlink's target is byte-identical (${D9_SHA:0:12}…)"
check D9-nothing-written $(( $(ls "$OPT" | grep -c '^d9link') == 0 )) \
  "no d9link* copy in opt/ (opt holds: $(ls "$OPT" | tr '\n' ' '))"

# ---------------------------------------------------------------- D10 a drop while paused

"$S/postdebug" "menu pause"
sleep 0.3
"$S/postdebug" "drop-sim $S/drop/ref.png"   # the same file again: ref 2.png this time
if wait_for "optimised $OPT/ref 2.png " 25; then
  check D10-works-while-paused 1 "paused drop → $(grep -F "optimised $OPT/ref 2.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-90)"
else
  check D10-works-while-paused 0 "no optimised line for the paused drop within 25 s"
fi
"$S/postdebug" "menu resume"
sleep 0.3

stop_app_checked B-stop

# ================================================================ run 3: the zone above two cards

start_app
wait_started 15 || { check S5 0 "app did not start (run 3)"; print "J05: $PASS passed, $FAIL failed (aborted)"; exit 1 }

"$S/postdebug" "drop-sim $S/drop/r3a.png"
wait_for "optimised $OPT/r3a.png " 25
"$S/postdebug" "drop-sim $S/drop/r3b.png"
wait_for "optimised $OPT/r3b.png " 25
sleep 0.5
dump_now
"$S/postdebug" "hover 0 on"   # pause both cards' auto-hide for the geometry + snapshot
"$S/postdebug" "hover 1 on"
sleep 0.3
"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
post_and_wait drag-moved "zone shown" 5
dump_now
read -r ZX ZY ZW ZH <<< "$(zone_nums)"
read -r C0X C0Y C0W C0H C0VX C0VY C0VW C0VH <<< "$(card_nums 0)"
ZSID=$(zone_field screen)
# Same screen? The app's visibleFrame for a display can differ from a fresh helper's by a
# menu bar / Dock strip (observed 1440 vs 1409 pt on one display), so compare with slack.
read -r SVX SVY SVW SVH <<< "$(screen_visible "$ZSID")"
STACK_ON_ZONE=1
(( SVX - C0VX <= 45 && C0VX - SVX <= 45 )) || STACK_ON_ZONE=0
(( SVY - C0VY <= 45 && C0VY - SVY <= 45 )) || STACK_ON_ZONE=0
(( SVW - C0VW <= 45 && C0VW - SVW <= 45 )) || STACK_ON_ZONE=0
(( SVH - C0VH <= 45 && C0VH - SVH <= 45 )) || STACK_ON_ZONE=0
if (( STACK_ON_ZONE )); then
  check D1-above-top-card $(( ZX == C0X && ZY == C0Y + C0H + 8 )) \
    "zone at ${ZX},${ZY} directly above the top card ${C0X},${C0Y},${C0W}x${C0H} (same x, +8 pt over its top edge)"
else
  # the pointer moved to another display mid-test (the user works while this runs): the
  # zone still sits bottom-right on ITS screen — the above-card rule only binds the stack's
  # own screen
  D1_ALT=0
  (( (SVX + SVW) - (ZX + ZW) == 16 )) && (( ZY - SVY == 16 )) && D1_ALT=1
  check D1-above-top-card $D1_ALT \
    "stack on another display (zone screen $ZSID: visible ${SVX},${SVY},${SVW}x${SVH} vs the stack's ${C0VX},${C0VY},${C0VW}x${C0VH}): zone at ${ZX},${ZY} is bottom-right of its own screen instead"
fi
"$S/postdebug" "snapshot $SNAP/zone-cards"
sleep 0.5
"$ZONECOMPOSE" "$SNAP/zone-above-two-cards.png" 260 500 \
  "$SNAP/zone-cards/zone.png,48,364" "$SNAP/zone-cards/card-0.png,48,208" "$SNAP/zone-cards/card-1.png,48,52" \
  >/dev/null 2> "$S/zonecompose.err" || { print "info: zonecompose failed: $(cat "$S/zonecompose.err")" }

stop_app_checked C-stop

# ================================================================ run 4: the safety net (D4)

start_app --debug-mouse-buttons-up
wait_started 15 || { check S6 0 "app did not start (run 4)"; print "J05: $PASS passed, $FAIL failed (aborted)"; exit 1 }
D4_BEFORE=$(count_log "zone hidden (safety net")   # runs 1/2/5 hide legitimately too
"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
T4A=$EPOCHREALTIME
post_and_wait drag-moved "zone shown" 5
D4_HIDDEN=0
T4B=$EPOCHREALTIME
for i in {1..24}; do   # 24 × 0.15 s = 3.6 s of polling at most
  dump_now
  (( $(zone_field visible) == 0 )) && { D4_HIDDEN=1; T4B=$EPOCHREALTIME; break }
  sleep 0.15
done
D4_ELAPSED=$(awk -v a="$T4A" -v b="$T4B" 'BEGIN { printf "%.2f", b - a }')
check D4-safety-net $(( D4_HIDDEN && $(awk -v t="$D4_ELAPSED" 'BEGIN { print (t <= 3.0) ? 1 : 0 }') )) \
  "no drag event, buttons treated as up → hidden after ${D4_ELAPSED}s (need <= 3.00, hidden=$D4_HIDDEN)"
[[ $(zone_field safetyTimer) == off ]]; D4_TIMER=$?
check D14-off-after-safety-net $(( D4_TIMER == 0 )) \
  "hidden by the safety net → timer off again: $ZONE"
check D4-reason $(( $(count_log "zone hidden (safety net") == D4_BEFORE + 1 )) \
  "log: $(grep -F 'zone hidden (safety net' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
stop_app_checked D-stop

# ================================================================ run 5: responsive while a read pends (D5)

start_app --debug-slow-drag-read 3
wait_started 15 || { check S7 0 "app did not start (run 5)"; print "J05: $PASS passed, $FAIL failed (aborted)"; exit 1 }
Z5D_BEFORE=$(grep -cE '^[0-9-]+T[0-9:]+Z zone visible=' "$LOG")   # dump zone lines only
"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
T5A=$EPOCHREALTIME
"$S/postdebug" drag-moved
"$S/postdebug" dump   # posted WHILE the 3 s read is pending — it must answer at once
D5_ANSWERED=0
for i in {1..40}; do
  if (( $(grep -cE '^[0-9-]+T[0-9:]+Z zone visible=' "$LOG") > Z5D_BEFORE )); then
    D5_ANSWERED=1; T5B=$EPOCHREALTIME; break
  fi
  sleep 0.02
done
D5_T=$(awk -v a="$T5A" -v b="${T5B:-$T5A}" 'BEGIN { printf "%.2f", b - a }')
D5_LINE=$(grep -E 'Z zone visible=' "$LOG" | tail -1 | sed -E 's/^[0-9-]+T[0-9:]+Z //')
check D5-dump-responsive $(( D5_ANSWERED && $(awk -v t="$D5_T" 'BEGIN { print (t <= 0.3) ? 1 : 0 }') )) \
  "dump answered after ${D5_T}s while the read was pending (need <= 0.30, answered=$D5_ANSWERED)"
check D5-zone-pending $(( $(print -r -- "$D5_LINE" | sed -nE 's/.* visible=([01]) .*/\1/p') == 0 )) \
  "that dump says the zone is not up yet: $D5_LINE"
if wait_for_new "zone shown" 8; then
  # The zone really appeared — and only AFTER the read: wait_for_new's before-count was
  # taken while the read was pending (the dump above still said visible=0), so this line
  # can only come from the completed read. (No dump-based visible=1 check here: with the
  # read stretched to 3 s and nobody holding a mouse button, the 2 s safety net correctly
  # hides the zone again right after it appears — the "zone shown" line is the proof.)
  check D5-zone-after-read 1 "the zone appeared after the read completed (zone shown logged)"
else
  check D5-zone-after-read 0 "the zone never appeared after the slow read"
fi
stop_app_checked E-stop

# ================================================================ run 6: --show-in-screenshots (D13)

start_app --show-in-screenshots
wait_started 15 || { check S8 0 "app did not start (run 6)"; print "J05: $PASS passed, $FAIL failed (aborted)"; exit 1 }
"$PBWRITE" "$DRAGPB" "file=$S/drop/ref.png"
post_and_wait drag-moved "zone shown" 5
dump_now
[[ $(zone_field sharingType) == readOnly ]]; D13B=$?
check D13-sharing-readOnly $(( D13B == 0 )) \
  "sharingType=$(zone_field sharingType) with --show-in-screenshots (same rule as the cards)"
stop_app_checked F-stop

# ---------------------------------------------------------------- snapshots + hygiene

SNAP_OK=1; SNAP_DETAIL=""
for f in "$SNAP/zone-alone/zone.png" "$SNAP/zone-highlighted/zone.png" "$SNAP/zone-cards/zone.png" \
         "$SNAP/zone-cards/card-0.png" "$SNAP/zone-cards/card-1.png"; do
  if [[ ! -f $f || $(stat -f %z "$f" 2>/dev/null) -le 1000 ]]; then
    SNAP_OK=0; SNAP_DETAIL="$SNAP_DETAIL missing:$f"
  fi
done
check SNAP-zone $SNAP_OK \
  "zone snapshots in /tmp/cloppy-J05/snap (zone-alone, zone-highlighted, zone-cards/zone+card-0+card-1)${SNAP_DETAIL:+ —$SNAP_DETAIL}"
SNAP_COMP=0; [[ -f "$SNAP/zone-above-two-cards.png" && $(stat -f %z "$SNAP/zone-above-two-cards.png") -gt 3000 ]] && SNAP_COMP=1
check SNAP-composite $SNAP_COMP \
  "composite $SNAP/zone-above-two-cards.png: $(stat -f %z "$SNAP/zone-above-two-cards.png" 2>/dev/null || echo 0) bytes"

GENERAL1=$($PB --general-changecount)
if (( GENERAL0 == GENERAL1 )); then
  check Z-general-untouched 1 "NSPasteboard.general.changeCount unchanged ($GENERAL0)"
else
  check Z-general-untouched 0 "general pasteboard changeCount changed: $GENERAL0 -> $GENERAL1"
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
# The pasteboard server logs one "sandbox_extension_consume failed" line on stderr for every
# in-process file-URL write a drop-sim does (TestDraggingInfo) — an ad-hoc-signed test app
# registering file URLs; system noise, not LitDoc output, so those exact lines are excluded.
STDERR_LEFT=$(grep -v '^sandbox_extension_' \
               "$S/app-stderr.log" | wc -c | tr -d ' ')
check Z-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "app wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr besides the pasteboard-server noise (should be none)"

check Z-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"

cd "$FIX"
if shasum -a 256 -c ../png-sha256.txt > "$S/z-fixtures.out" 2>&1; then
  check Z-fixtures $(( $(grep -c ': OK' "$S/z-fixtures.out") == 7 )) "all 7 fixture checksums OK"
else
  check Z-fixtures 0 "$(cat "$S/z-fixtures.out")"
fi
cd - >/dev/null

# ---------------------------------------------------------------- summary

print ""
print "J05: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
