#!/bin/zsh
# J03 — result cards (PLAN.md §5.4, §9 "Cards"): position/stacking/hover/8 s auto-hide,
# Restore semantics, error and already-optimal cards, screenshot hiding, snapshot, drag,
# never-activates. Cards are inspected through the --debug-commands channel (postdebug helper).
# J03b additions: button rows with Share (C17), the share-menu contents (C18), click-select
# + ⌘C instead of the Copy button (C19–C21). J03b round 2: Clop-like 196×148 cards with a
# picture background and hover buttons (C1/C2/C17 geometry, overlay states in C22), Space →
# Quick Look (C23, dry), double-click → Preview (C24, dry), drag-right-to-close (C25) and
# swipe-closable error cards with no buttons (C26); the hover veil's darkening is measured
# from snapshots (C27). Snapshots: /tmp/cloppy-J03b/snap-final/{rest,hover,collapsed,copied};
# NOTE: the cards really appear on the user's screen while this runs; `action … show` is never
# triggered here (it would open Finder windows — the supervisor checks it by hand), and no
# command ever actually shares, opens Preview or shows Quick Look (dry variants only).
# J03c additions: the share anchor — an invisible window centred on the stack screen's
# visible frame that share UIs anchor to instead of the corner card (C28) — and
# `clicks <i> <n> dry`, n down/up pairs with clickCount 1…n through the real mouseUp path:
# a double AND a triple click open Preview exactly once (C29, J03c bug 2).
# J03c round 2: the Open button in the row (C17 now expects 4 buttons, C30 logs the
# default-app open dry), the Quick Look panel's dry frame — centred on the stack screen
# like the share anchor (C31) — and snapshot sets for the supervisor in
# /tmp/cloppy-J03c/snap-final/{rest,hover} (the 4-button row must fit the 196 pt card).
# J03d: the hand-off plan (C32) — `share-plan <i> <service>` logs the steps a real share
# would take (activate, anchor key, yield to <bundle id>, focus return) without sharing
# anything: Blip and LocalSend yield activation to their own app and never return focus;
# AirDrop and Mail yield nothing and keep today's focus return.
# Re-runnable: wipes the scratch folders (incl. snap-final) at the start.

set -u

ROOT=${0:A:h:h}   # …/tests/J03.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/Cloppy.app/Contents/MacOS/Cloppy"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J03
SNAPFINAL2=/tmp/cloppy-J03b/snap-final   # the J03b round-2 snapshot sets (rest/hover/collapsed/copied)
SNAPFINAL3=/tmp/cloppy-J03c/snap-final   # J03c round-2 sets (rest/hover): the 4-button row
PBNAME=com.lez.cloppy.test-J03
LOG=$S/cloppy.log
SNAPFINAL=$S/snap-final

PASS=0
FAIL=0
APP_PID=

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

count_log() { grep -cF -- "$1" "$LOG" }
sha() { shasum -a 256 -- "$1" | awk '{print $1}' }
pbfield() { print -r -- "$1" | sed -n "s/^$2=//p" | head -1 }

start_app() {  # start_app [extra args…]
  "$APP_BIN" --watch "$S/watch" --cache-dir "$S/cache" --log "$LOG" \
    --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 --debug-commands "$@" \
    >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
  APP_PID=$!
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

# ---------------------------------------------------------------- debug-channel helpers

# Posts `dump`, waits for the response block, sets DUMP to the card lines + "cards N" of the
# most recent dump (ISO timestamp prefix stripped).
dump_now() {
  local before after waited=0
  before=$(grep -cE '^[0-9T:-]+Z cards [0-9]+$' "$LOG")
  "$S/postdebug" dump
  while (( waited < 5 )); do
    after=$(grep -cE '^[0-9T:-]+Z cards [0-9]+$' "$LOG")
    (( after > before )) && break
    sleep 0.1
    waited=$(( waited + 0.1 ))
  done
  DUMP=$(sed -E 's/^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:-]+Z //' "$LOG" | awk '
    /^debug dump$/ { buf = ""; go = 1; next }
    go { buf = buf $0 "\n"; if ($0 ~ /^cards [0-9]+$/) { go = 0; last = buf } }
    END { printf "%s", last }')
}

card_line() { print -r -- "$DUMP" | grep -F "card $1 kind=" }   # indexes 0..4 only (max 5 cards)
card_field() { print -r -- "$(card_line $1)" | sed -E "s/.* $2=([^ ]+).*/\1/" }  # kind/sharing/level/hovered/hidesIn/selected/key
card_buttons() { print -r -- "$(card_line $1)" | sed -nE 's/.* buttons=(.*) selected=.*/\1/p' }
card_file()   { print -r -- "$(card_line $1)" | sed -E 's/^card [0-9]+ kind=[^ ]+ file=(.*) status=.*/\1/' }
card_status() { print -r -- "$(card_line $1)" | sed -E 's/^.* status="(.*)" frame=.*/\1/' }
# frame=x,y,w,h visible=x,y,w,h → "x y w h vx vy vw vh"
card_nums()   { print -r -- "$(card_line $1)" | sed -nE 's/.* frame=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+) visible=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+).*/\1 \2 \3 \4 \5 \6 \7 \8/p' }
dump_count() { print -r -- "$DUMP" | sed -nE 's/^cards ([0-9]+)$/\1/p' }

index_of_file() {  # index_of_file <name> → INDEX (empty when absent)
  INDEX=
  local i
  for i in 0 1 2 3 4; do
    [[ $(card_line $i) == "" ]] && continue
    [[ $(card_file $i) == "$1" ]] && { INDEX=$i; return }
  done
}

hover_on() {  # hover_on <name> — pause that card's auto-hide, verified via dump
  dump_now
  index_of_file "$1"
  [[ -n $INDEX ]] || return 1
  "$S/postdebug" "hover $INDEX on"
  dump_now
  [[ $(card_field $INDEX hovered) == true && $(card_field $INDEX hidesIn) == paused ]]
}

close_file() {  # close_file <name> — swipe that card away now (no Close button since J03b r2)
  dump_now
  index_of_file "$1"
  [[ -n $INDEX ]] && "$S/postdebug" "swipe $INDEX 120"
}

hover_all() {  # debug-hover every listed card — overrides any real mouse exit caused by the
  local i    # user's pointer resting in the stack corner (the stack shifts on every new card)
  for i in 0 1 2 3 4; do
    [[ $(card_line $i) == "" ]] || "$S/postdebug" "hover $i on"
  done
}

# ---------------------------------------------------------------- setup

pkill -x Cloppy 2>/dev/null
sleep 0.3
rm -rf "$S" "$SNAPFINAL2" "$SNAPFINAL3"
mkdir -p "$S/watch" "$S/cache" "$S/opt" "$S/empty" "$S/snap" "$SNAPFINAL" \
  "$SNAPFINAL2/rest" "$SNAPFINAL2/hover" "$SNAPFINAL2/collapsed" "$SNAPFINAL2/copied" \
  "$SNAPFINAL3/rest" "$SNAPFINAL3/hover"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"
WATCH=$(realpath "$S/watch")   # the app realpath's --watch; log lines carry the resolved path

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
for tool in postdebug pbdump cardlum; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PB="$S/pbdump"
CARDLUM="$S/cardlum"

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)
[[ -f $REF ]] || { print "FAIL setup — reference fixture not found: $REF"; exit 1 }
REF_NAME=${REF:t}
REF_SHA=$(sha "$REF")

# Fixtures for extra results (zsh arrays are 1-based). Copies get fresh names, so each is a
# new result; the same fixture can be reused under a new name.
typeset -a OTHERS
for f in "$FIX"/*.png(N); do
  [[ $f == $REF ]] && continue
  (( $(stat -f %z "$f") > 50000 )) && OTHERS+=("$f")
done
check S1 $(( ${#OTHERS[@]} >= 5 )) "${#OTHERS[@]} fixtures over 50 KB available (need >= 5)"
SHOT=0
fresh_copy() {  # fresh_copy <fixture> — new untagged copy in the watch folder; name in $REPLY
  # (no command substitution: that runs in a subshell and loses the counter)
  SHOT=$(( SHOT + 1 ))
  REPLY=shot-$(printf %02d $SHOT).png
  cp -- "$1" "$WATCH/$REPLY"
  chmod u+w "$WATCH/$REPLY"
}

GENERAL0=$($PB --general-changecount)
FRONT0=$(lsappinfo front 2>/dev/null)

# ================================================================ run 1: the main card flow

start_app
wait_for "started Cloppy" 15 || { check S2 0 "app did not start"; print "J03: $PASS passed, $FAIL failed (aborted)"; exit 1 }
check S2 1 "app started with --debug-commands"
wait_for "debug commands enabled" 5
check S3 $(( $? == 0 )) "debug channel registered"

# ---------------------------------------------------------------- C1 one card, exactly placed

fresh_copy "$REF"; NAME1=$REPLY
wait_for "optimised $WATCH/$NAME1 " 20
sleep 0.6   # card event + pasteboard write hop to the main thread just after the log line
dump_now

check C1-one-card $(( $(dump_count) == 1 )) "dump shows $(dump_count) card(s)"
C1_KIND=$(card_field 0 kind)
[[ $C1_KIND == folder ]]; check C1-kind $(( $? == 0 )) "kind=$C1_KIND"
[[ $(card_file 0) == $NAME1 ]]; check C1-file $(( $? == 0 )) "file=$(card_file 0)"
[[ $(card_status 0) == "487 KB → 134 KB (−73 %)" ]]; check C1-status $(( $? == 0 )) "status=\"$(card_status 0)\""
read -r FX FY FW FH VX VY VW VH <<< "$(card_nums 0)"
C1_PLACE=0
(( FW == 196 )) && (( FH == 148 )) && (( (VX + VW) - (FX + FW) == 16 )) && (( FY - VY == 16 )) && C1_PLACE=1
check C1-placement $C1_PLACE \
  "${FW}x${FH} (need 196x148), right edge $(( (VX+VW)-(FX+FW) )) pt from screen edge, bottom $(( FY - VY )) pt (visible ${VW}x${VH})"
[[ $(card_field 0 sharing) == none ]]; check C10a-screenshots-off $(( $? == 0 )) "sharing=$(card_field 0 sharing) without --show-in-screenshots"
check C1-level $(( $(card_field 0 level) >= 3 )) "level=$(card_field 0 level) (floating=3)"

FRONT1=$(lsappinfo front 2>/dev/null)
FRONT_BUNDLE=$(lsappinfo info -only bundleid "$FRONT1" 2>/dev/null)
[[ -n $FRONT0 && $FRONT0 == $FRONT1 ]]; check C13-front-unchanged $(( $? == 0 )) "front app unchanged: ${FRONT0:-none} -> ${FRONT1:-none}"
[[ -n $FRONT_BUNDLE && $FRONT_BUNDLE != *com.lez.cloppy* ]]; check C13-not-cloppy $(( $? == 0 )) "front bundle: $FRONT_BUNDLE"

hover_on "$NAME1" || check C1-hover 0 "could not pause the first card"

# ---------------------------------------------------------------- C2 stacking, max 5

# 3 more results (4 total); each card is paused as soon as it appears (auto-hide is 8 s).
typeset -a ORDER=("$NAME1")
for i in 2 3 4; do
  fresh_copy "${OTHERS[$(( i - 1 ))]}"; N=$REPLY
  ORDER+=("$N")
  wait_for "optimised $WATCH/$N " 25
  sleep 0.4
  hover_on "$N" || true
  dump_now; hover_all
done
dump_now
check C2-four-cards $(( $(dump_count) == 4 )) "dump shows $(dump_count) card(s) after 3 more results"

# newest lowest, 8 pt gaps, no overlap, all right-aligned, index 0 = oldest = top
ORDER_OK=1
typeset -a YS HS XS
for i in 0 1 2 3; do
  read -r X Y W H VX VY VW VH <<< "$(card_nums $i)"
  XS+=("$X"); YS+=("$Y"); HS+=("$H")
  [[ $(card_file $i) == ${ORDER[$(( i + 1 ))]} ]] || ORDER_OK=0
done
GAPS_OK=1; RIGHT_OK=1
for i in 1 2 3; do   # zsh arrays are 1-based: YS[1] is card 0 (top)
  (( YS[$i] - (YS[$(( i + 1 ))] + HS[$(( i + 1 ))]) == 8 )) || GAPS_OK=0
  (( XS[$i] == XS[$(( i + 1 ))] )) || RIGHT_OK=0
done
read -r X4 Y4 W4 H4 VX VY VW VH <<< "$(card_nums 3)"
check C2-order $ORDER_OK "top->bottom: $(card_file 0) / $(card_file 1) / $(card_file 2) / $(card_file 3)"
check C2-gaps $GAPS_OK "vertical gaps 8 pt (y: ${(j:, :)YS}, heights: ${(j:, :)HS})"
check C2-right-aligned $(( RIGHT_OK && Y4 - VY == 16 )) "all right edges at x=${XS[1]}, newest bottom $(( Y4 - VY )) pt above the screen edge"

# 3 more results -> 7 in total -> exactly 5 cards, the 2 oldest evicted
for i in 5 6 7; do
  fresh_copy "${OTHERS[$(( i - 4 ))]}"; N=$REPLY
  wait_for "optimised $WATCH/$N " 25
  sleep 0.4
  hover_on "$N" || true
  dump_now; hover_all
done
dump_now
check C2-max-five $(( $(dump_count) == 5 )) "7 results -> $(dump_count) cards"
EVICT_OK=0
if (( $(dump_count) == 5 )); then
  FOUND_OLD=0
  for i in 0 1 2 3 4; do
    [[ $(card_file $i) == ${ORDER[1]} || $(card_file $i) == ${ORDER[2]} ]] && FOUND_OLD=1
  done
  [[ $(card_file 4) == shot-07.png ]] && EVICT_OK=$(( 1 - FOUND_OLD ))
fi
check C2-eviction $EVICT_OK "oldest two (${ORDER[1]}, ${ORDER[2]}) gone; newest at the bottom: $(card_file 4)"

# ---------------------------------------------------------------- C3 auto-hide (no hover)

fresh_copy "${OTHERS[1]}"; NAME3=$REPLY
wait_for "optimised $WATCH/$NAME3 " 25   # the card appears right after this line; hides at +8 s
sleep 7
dump_now
index_of_file "$NAME3"
check C3-visible-at-7s $(( ${#INDEX} > 0 )) \
  "at ~7 s: card for $NAME3 still listed (index ${INDEX:-none}, hidesIn=$(card_field ${INDEX:-0} hidesIn))"
sleep 2.5
dump_now
index_of_file "$NAME3"
check C3-gone-at-9.5s $(( ${#INDEX} == 0 )) "at ~9.5 s: card gone (index=${INDEX:-none})"

# ---------------------------------------------------------------- C4 hover pauses the hide

fresh_copy "${OTHERS[2]}"; NAME4=$REPLY
wait_for "optimised $WATCH/$NAME4 " 25
sleep 0.4
hover_on "$NAME4" || true
sleep 12
dump_now
index_of_file "$NAME4"
[[ -n $INDEX && $(card_field $INDEX hidesIn) == paused ]]; check C4-hover-pauses $(( $? == 0 )) \
  "after 12 s hovered: index=${INDEX:-none} hidesIn=$(card_field ${INDEX:-none} hidesIn)"
dump_now
index_of_file "$NAME4"
"$S/postdebug" "hover $INDEX off"
sleep 7
dump_now
index_of_file "$NAME4"
check C4-still-at-7s $(( ${#INDEX} > 0 )) "7 s after hover off: still listed"
sleep 2.5
dump_now
index_of_file "$NAME4"
check C4-gone-at-9.5s $(( ${#INDEX} == 0 )) "9.5 s after hover off: gone"

# ---------------------------------------------------------------- C5 restore

fresh_copy "${OTHERS[3]}"; NAME5=$REPLY
F5_SHA=$(sha "${OTHERS[3]}")
wait_for "optimised $WATCH/$NAME5 " 25
sleep 0.4
hover_on "$NAME5" || true          # keep it alive through C5-C7
dump_now
index_of_file "$NAME5"
INODE5=$(stat -f %i "$WATCH/$NAME5")
"$S/postdebug" "action $INDEX restore"
wait_for "restored $WATCH/$NAME5 from" 10
sleep 0.4
R_SHA=$(sha "$WATCH/$NAME5"); R_INODE=$(stat -f %i "$WATCH/$NAME5")
[[ $R_SHA == $F5_SHA ]]; check C5-bytes $(( $? == 0 )) "restored sha ${R_SHA:0:12}... == fixture ${F5_SHA:0:12}..."
check C5-inode $(( R_INODE == INODE5 )) "same inode: $INODE5 -> $R_INODE"
[[ $(xattr -p com.lez.cloppy.optimised "$WATCH/$NAME5" 2>/dev/null) == true ]]; check C5-tag $(( $? == 0 )) "tag com.lez.cloppy.optimised still present"
PBOUT=$($PB "$PBNAME")
[[ $(pbfield "$PBOUT" items) == 1 \
   && $(pbfield "$PBOUT" item0-types) == "com.lez.cloppy.optimised,public.file-url,public.png,public.utf8-plain-text" ]]; check C5-pb-item $(( $? == 0 )) \
  "pasteboard: $(pbfield "$PBOUT" items) item, types $(pbfield "$PBOUT" item0-types)"
[[ $(pbfield "$PBOUT" item0-png-sha256) == $F5_SHA ]]; check C5-pb-png $(( $? == 0 )) "pasteboard png sha256 == fixture sha"
dump_now
index_of_file "$NAME5"
[[ $(card_status $INDEX) == "Restored original" ]]; check C5-status $(( $? == 0 )) "card status=\"$(card_status ${INDEX:-none})\""
OPT_BEFORE=$(count_log "optimised $WATCH/$NAME5 ")
sleep 12   # two rescans at 5 s: the tag must keep the restored file out
OPT_AFTER=$(count_log "optimised $WATCH/$NAME5 ")
check C5-no-reoptimise $(( OPT_AFTER == OPT_BEFORE )) "optimised lines $OPT_BEFORE -> $OPT_AFTER after 12 s (need still 1)"

# ---------------------------------------------------------------- C6 copy

CC0=$(pbfield "$($PB "$PBNAME")" changecount)
dump_now
index_of_file "$NAME5"
"$S/postdebug" "action $INDEX copy"
sleep 0.5
PBOUT=$($PB "$PBNAME")
CC1=$(pbfield "$PBOUT" changecount)
[[ $CC1 -gt $CC0 && $(pbfield "$PBOUT" item0-png-sha256) == $(sha "$WATCH/$NAME5") ]]; check C6-copy $(( $? == 0 )) \
  "copy: changeCount $CC0 -> $CC1, pasteboard png sha == file sha ($(sha "$WATCH/$NAME5" | cut -c1-12)...)"

# ---------------------------------------------------------------- C7 drag-right close + gap closing
# (no Close button since round 2 — the swipe feeds the same drag-to-close handler a real
# rightward drag uses)

dump_now
N_BEFORE=$(dump_count)
index_of_file "$NAME5"
"$S/postdebug" "swipe $INDEX 120"
sleep 0.8
dump_now
N_AFTER=$(dump_count)
index_of_file "$NAME5"
check C7-gone $(( N_AFTER == N_BEFORE - 1 && ${#INDEX} == 0 )) "cards $N_BEFORE -> $N_AFTER, $NAME5 absent (index=${INDEX:-none})"
CLOSE_GAP=1
typeset -a CY CH
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  read -r _X _Y _W _H _VX _VY _VW _VH <<< "$(card_nums $i)"
  CY+=("$_Y"); CH+=("$_H")
done
for i in 1 2 3 4; do
  (( i < ${#CY[@]} )) || break
  (( CY[$i] - (CY[$(( i + 1 ))] + CH[$(( i + 1 ))]) == 8 )) || CLOSE_GAP=0
done
check C7-gap-closed $CLOSE_GAP "remaining $N_AFTER card(s) re-stacked with 8 pt gaps (y: ${(j:, :)CY})"

stop_app_checked A-stop

# ================================================================ run 2: error card (no tools)

start_app --tools-dir "$S/empty"
wait_for "started Cloppy" 10
fresh_copy "${OTHERS[4]}"; NAME8=$REPLY
wait_for "error $WATCH/$NAME8" 25
sleep 0.6
dump_now
[[ $(dump_count) == 1 && $(card_field 0 kind) == error ]]; check C8-one-error-card $(( $? == 0 )) \
  "1 card kind=$(card_field 0 kind), status=\"$(card_status 0)\""
[[ $(card_status 0) == *"tool not found"* ]]; check C8-names-tool $(( $? == 0 )) "status names the missing tool"
hover_on "$NAME8" || true
sleep 12
dump_now
E_LINES=$(count_log "error $WATCH/$NAME8")
check C8-still-one $(( $(dump_count) == 1 && E_LINES == 1 )) \
  "after 12 s: $(dump_count) card(s), $E_LINES error line(s) (failure memory)"
stop_app_checked B-stop
rm -f "$WATCH/$NAME8"   # keep the untagged failure out of the next run's startup rescan

# ================================================================ run 3: already-optimal, snapshot, drag, read-only

start_app --show-in-screenshots
wait_for "started Cloppy" 10

fresh_copy "$REF"; NAME9=$REPLY   # a fresh optimisation (also the byte source for C9)
wait_for "optimised $WATCH/$NAME9 " 25
sleep 0.4
hover_on "$NAME9" || true

# C9: an untagged copy of an already-optimised file
cp "$WATCH/$NAME9" "$WATCH/already.png"
chmod u+w "$WATCH/already.png"
xattr -d com.lez.cloppy.optimised "$WATCH/already.png" 2>/dev/null
wait_for "already optimal $WATCH/already.png " 25
sleep 0.5
dump_now
index_of_file "already.png"
[[ -n $INDEX && $(card_status $INDEX) == "Already optimal" ]]; check C9-status $(( $? == 0 )) \
  "status=\"$(card_status ${INDEX:-none})\" for an untagged already-optimised copy"
[[ $(card_field ${INDEX:-0} sharing) == readOnly ]]; check C10b-screenshots-on $(( $? == 0 )) \
  "sharing=$(card_field ${INDEX:-0} sharing) with --show-in-screenshots"

# C27: the hover veil really darkens the picture — mean luminance of the bare-picture band
# (top third: above the buttons, the pill and the rest gradient) in hover vs rest snapshots
# of the optimised reference card. cacheDisplay does not draw NSVisualEffectView, so this
# measures the plain black tint the veil now guarantees (J03b QC #1).
hover_on "$NAME9" || true   # the reference card, overlay shown
dump_now
index_of_file "$NAME9"
"$S/postdebug" "snapshot $S/c27-hover"
sleep 0.4
"$S/postdebug" "hover $INDEX off"
sleep 0.4
"$S/postdebug" "snapshot $S/c27-rest"
sleep 0.4
"$S/postdebug" "hover $INDEX on"
LUM_HOVER=$("$CARDLUM" "$S/c27-hover/card-$INDEX.png" 0.33)
LUM_REST=$("$CARDLUM" "$S/c27-rest/card-$INDEX.png" 0.33)
C27_OK=$(awk -v h="$LUM_HOVER" -v r="$LUM_REST" 'BEGIN { print (r > 0 && h <= 0.6 * r) ? 1 : 0 }')
check C27-hover-veil $C27_OK "hover mean $LUM_HOVER vs rest mean $LUM_REST over the top third (need <= 0.6 x rest)"

# C11: every listed card renders to points x backing scale
"$S/postdebug" "snapshot $S/snap"
sleep 1
SNAP_CARDS=$(dump_count)
SNAP_LINES=$(grep -cF "snapshot $S/snap/card-" "$LOG")
SNAP_OK=0; SNAP_DETAIL="no card-0.png"
if [[ -f $S/snap/card-0.png ]]; then
  PW=$(sips -g pixelWidth "$S/snap/card-0.png" 2>/dev/null | tail -1 | awk '{print $2}')
  PH=$(sips -g pixelHeight "$S/snap/card-0.png" 2>/dev/null | tail -1 | awk '{print $2}')
  BYTES=$(stat -f %z "$S/snap/card-0.png")
  read -r X0 Y0 W0 H0 VX VY VW VH <<< "$(card_nums 0)"
  SCALE_X=$(( PW * 100 / W0 )); SCALE_Y=$(( PH * 100 / H0 ))
  if (( SNAP_LINES == SNAP_CARDS && SNAP_LINES >= 1 && BYTES > 0 \
     && SCALE_X == SCALE_Y && (SCALE_X == 100 || SCALE_X == 200 || SCALE_X == 300) \
     && PW == W0 * SCALE_X / 100 && PH == H0 * SCALE_Y / 100 )); then
    SNAP_OK=1
  fi
  SNAP_DETAIL="card-0.png: ${PW}x${PH} px for ${W0}x${H0} pt (scale $(printf '%d.%02d' $(( SCALE_X / 100 )) $(( SCALE_X % 100 )))), $BYTES bytes; $SNAP_LINES PNG(s) for $SNAP_CARDS card(s)"
fi
check C11-snapshot $SNAP_OK "$SNAP_DETAIL"

# C12: the thumbnail drag provides public.file-url with the card's file
FIRSTIDX=0
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] || { FIRSTIDX=$i; break; }
done
DRAGFILE=$(card_file $FIRSTIDX)
"$S/postdebug" "drag $FIRSTIDX"
sleep 0.5
DRAGLINE=$(grep -E "drag $FIRSTIDX types=" "$LOG" | tail -1)
[[ -n $DRAGLINE && $DRAGLINE == *"public.file-url"* && $DRAGLINE == *"$DRAGFILE"* ]]; check C12-drag $(( $? == 0 )) "${DRAGLINE#*Z }"

# C15: read-only PNG -> error card naming the reason; file byte-identical
NAME15=readonly.png
cp "$REF" "$WATCH/$NAME15"
chmod 444 "$WATCH/$NAME15"
wait_for "error $WATCH/$NAME15" 25
sleep 0.6
dump_now
index_of_file "$NAME15"
[[ -n $INDEX && $(card_field $INDEX kind) == error && $(card_status $INDEX) == *"Permission denied"* ]]; check C15-error-card $(( $? == 0 )) \
  "error card: \"$(card_status ${INDEX:-none})\""
RO_OK=0; [[ $(sha "$WATCH/$NAME15") == $REF_SHA ]] && RO_OK=1
check C15-byte-identical $RO_OK "read-only file byte-identical, mode still $(stat -f %Sp "$WATCH/$NAME15")"
check C15-reason $(( $(grep -cF "cannot set xattr com.lez.cloppy.optimised: Permission denied" "$LOG") >= 1 )) \
  "log line: $(grep -E 'Z error .*cannot set xattr' "$LOG" | tail -1 | sed 's/^[^ ]* //')"

hover_on "$NAME15" || true   # keep the error card alive for C17
hover_on "already.png" || true # keep the already-optimal card alive through C17–C20 (J03b)

# ---------------------------------------------------------------- C17–C21 (J03b): buttons, share, select, ⌘C

# C17: the new button rows — optimised folder card, error card; "Already optimal" keeps
# Restore disabled (a restore attempt must do nothing at all)
dump_now
index_of_file "$NAME9"
[[ $(card_buttons $INDEX) == "Restore original|Open|Show in Finder|Share" ]]; check C17-buttons-optimised $(( $? == 0 )) \
  "optimised card buttons=$(card_buttons ${INDEX:-none})"
index_of_file "$NAME15"
[[ $(card_buttons $INDEX) == "" ]]; check C17-buttons-error $(( $? == 0 )) \
  "error card buttons='$(card_buttons ${INDEX:-none})' (none)"
dump_now
index_of_file "already.png"
IDX_ALR=$INDEX
PB17A=$(pbfield "$($PB "$PBNAME")" changecount)
"$S/postdebug" "action $IDX_ALR restore"
sleep 0.5
REST17=$(count_log "restored $WATCH/already.png")
PB17B=$(pbfield "$($PB "$PBNAME")" changecount)
dump_now
index_of_file "already.png"
ALR_STATUS=$(card_status $INDEX)
[[ $ALR_STATUS == "Already optimal" ]]; ST17=$?
check C17-already-restore-disabled $(( REST17 == 0 && PB17A == PB17B && ST17 == 0 )) \
  "restore on Already optimal: $REST17 restored lines, changeCount $PB17A -> $PB17B, status=\"$ALR_STATUS\""

# C30: the Open button's path, dry (J03c round 2) — logs the default-app open without opening
"$S/postdebug" "action $IDX_ALR open dry"
wait_for "open $WATCH/already.png with default app" 5
check C30-open-dry $(( $? == 0 )) \
  "$(grep -F "open $WATCH/already.png with default app" "$LOG" | tail -1 | sed 's/^[^ ]* //')"

# C18: the Share menu contains exactly AirDrop, Mail, Blip, LocalSend, in this order
dump_now
index_of_file "$NAME9"
"$S/postdebug" "share-menu $INDEX"
wait_for "share-menu $INDEX AirDrop, Mail, Blip, LocalSend" 5
check C18-share-menu $(( $? == 0 )) \
  "share-menu $INDEX -> $(grep -F "share-menu $INDEX " "$LOG" | tail -1 | sed 's/^[^ ]* //')"
MISSING18=$(count_log " not available")
check C18-none-missing $(( MISSING18 == 0 )) "services missing: $MISSING18"

# C19: `select` selects exactly one card and makes its panel key — without activating Cloppy
FRONTB=$(lsappinfo front 2>/dev/null)
dump_now
index_of_file "$NAME9"
IDX9=$INDEX
"$S/postdebug" "select $IDX9"
sleep 0.3
dump_now
SEL19=0; OTHERS19=1
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  if (( i == IDX9 )); then
    [[ $(card_field $i selected) == true && $(card_field $i key) == true ]] || SEL19=1
  else
    [[ $(card_field $i selected) == false && $(card_field $i key) == false ]] || OTHERS19=0
  fi
done
check C19-selected-key $(( SEL19 == 0 )) \
  "card $IDX9 ($NAME9): selected=$(card_field $IDX9 selected) key=$(card_field $IDX9 key)"
check C19-only-one $(( OTHERS19 == 1 )) "every other card selected=false key=false"
FRONTC=$(lsappinfo front 2>/dev/null)
FRONTC_BUNDLE=$(lsappinfo info -only bundleid "$FRONTC" 2>/dev/null)
[[ -n $FRONTB && $FRONTB == $FRONTC ]]; check C19-front-unchanged $(( $? == 0 )) \
  "front app unchanged: ${FRONTB:-none} -> ${FRONTC:-none}"
[[ -n $FRONTC_BUNDLE && $FRONTC_BUNDLE != *com.lez.cloppy* ]]; check C19-front-not-cloppy $(( $? == 0 )) \
  "front bundle: $FRONTC_BUNDLE"

# C21: selecting another card deselects the first
"$S/postdebug" "select $IDX_ALR"
sleep 0.3
dump_now
[[ $(card_field $IDX_ALR selected) == true && $(card_field $IDX_ALR key) == true ]]; C21A=$?
[[ $(card_field $IDX9 selected) == false && $(card_field $IDX9 key) == false ]]; C21B=$?
check C21-reselect $(( C21A == 0 && C21B == 0 )) \
  "card $IDX_ALR selected=$(card_field $IDX_ALR selected) key=$(card_field $IDX_ALR key);" \
  "card $IDX9 selected=$(card_field $IDX9 selected) key=$(card_field $IDX9 key)"

# C20: ⌘C copies the selected card's file; other keys do nothing
CC0=$(pbfield "$($PB "$PBNAME")" changecount)
"$S/postdebug" "keys $IDX_ALR cmd-c"
sleep 0.4
PBOUT=$($PB "$PBNAME")
CC1=$(pbfield "$PBOUT" changecount)
[[ $CC1 -gt $CC0 && $(pbfield "$PBOUT" item0-png-sha256) == $(sha "$WATCH/already.png") ]]; check C20-copy $(( $? == 0 )) \
  "cmd-c: changeCount $CC0 -> $CC1, pasteboard png sha == file sha ($(sha "$WATCH/already.png" | cut -c1-12)...)"
dump_now
index_of_file "already.png"
C20_COPIED=$(card_status $INDEX)
[[ $C20_COPIED == "Copied" ]]; check C20-status-copied $(( $? == 0 )) "status right after: \"$C20_COPIED\""
sleep 2.2
dump_now
index_of_file "already.png"
C20_BACK=$(card_status $INDEX)
[[ $C20_BACK == "Already optimal" ]]; check C20-status-reverted $(( $? == 0 )) "status after ~2 s: \"$C20_BACK\""
CC2=$(pbfield "$($PB "$PBNAME")" changecount)
"$S/postdebug" "keys $IDX_ALR cmd-x"
"$S/postdebug" "keys $IDX_ALR c"
sleep 0.5
CC3=$(pbfield "$($PB "$PBNAME")" changecount)
dump_now
index_of_file "already.png"
C20_OTHER=$(card_status $INDEX)
[[ $C20_OTHER == "Already optimal" ]]; C20_ST=$?
check C20-other-keys $(( CC3 == CC2 && C20_ST == 0 )) \
  "cmd-x and plain c: changeCount $CC2 -> $CC3, status=\"$C20_OTHER\""

# C22: `click` collapses the hover overlay and selects; leaving + re-entering shows it again
hover_on "$NAME9" || true   # fresh pause — the user's mouse may have crossed this card
dump_now
index_of_file "$NAME9"
"$S/postdebug" "click $INDEX"
sleep 0.3
dump_now
index_of_file "$NAME9"
C22_A=1; C22_B=1
[[ $(card_field $INDEX overlay) == collapsed && $(card_field $INDEX selected) == true ]] && C22_A=0
[[ $(card_field $INDEX key) == true ]] && C22_B=0
check C22-click-collapses $(( C22_A == 0 )) \
  "click: overlay=$(card_field ${INDEX:-none} overlay) selected=$(card_field ${INDEX:-none} selected)"
check C22-click-selects $(( C22_B == 0 )) "click: key=$(card_field ${INDEX:-none} key)"
"$S/postdebug" "hover $INDEX off"
sleep 0.2
"$S/postdebug" "hover $INDEX on"
sleep 0.2
dump_now
index_of_file "$NAME9"
[[ $(card_field $INDEX overlay) == shown ]]; check C22-overlay-returns $(( $? == 0 )) \
  "after off + on: overlay=$(card_field ${INDEX:-none} overlay)"

# C23: Space → Quick Look, dry (logs only; the real panel is the supervisor's hand check)
"$S/postdebug" "keys $INDEX space dry"
wait_for "quicklook $WATCH/$NAME9" 5
check C23-quicklook-dry $(( $? == 0 )) \
  "$(grep -F "quicklook $WATCH/$NAME9" "$LOG" | tail -1 | sed 's/^[^ ]* //')"

# C31 (J03c round 2): the Quick Look panel's dry frame — inside the stack screen's visible
# frame and centred on it within 2 pt, like the share anchor (C28); the panel itself opens on
# the same screen in the real path (QuickLookController.show centred on the same visible
# frame, re-centred on content resize)
C31_TXT=$(grep -E "Z quicklook $WATCH/$NAME9 frame=" "$LOG" | tail -1 \
  | sed -nE 's/.* frame=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+) visible=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+).*/\1 \2 \3 \4 \5 \6 \7 \8/p')
read -r QX QY QW QH QVX QVY QVW QVH <<< "$C31_TXT"
C31_IN=0
[[ -n $C31_TXT ]] && (( QX >= QVX && QY >= QVY && QX + QW <= QVX + QVW && QY + QH <= QVY + QVH )) && C31_IN=1
check C31-inside-visible $C31_IN \
  "quicklook ${QW:-?}x${QH:-?} at ${QX:-?},${QY:-?} inside visible ${QVX:-?},${QVY:-?} ${QVW:-?}x${QVH:-?}"
C31_C=$(awk -v qx=${QX:-0} -v qw=${QW:-0} -v qy=${QY:-0} -v qh=${QH:-0} -v vx=${QVX:-0} -v vw=${QVW:-0} -v vy=${QVY:-0} -v vh=${QVH:-0} 'BEGIN {
  dx = (qx + qw / 2) - (vx + vw / 2); dy = (qy + qh / 2) - (vy + vh / 2)
  print ((dx < 0 ? -dx : dx) <= 2 && (dy < 0 ? -dy : dy) <= 2) ? 1 : 0 }')
check C31-centred $C31_C \
  "quicklook centre $(( ${QX:-0} + ${QW:-0} / 2 )),$(( ${QY:-0} + ${QH:-0} / 2 )) — both offsets from the visible centre <= 2 pt"

# C24: double-click → Preview, dry (logs only; the real open is the supervisor's hand check)
"$S/postdebug" "doubleclick $INDEX dry"
wait_for "open $WATCH/$NAME9 with /System/Applications/Preview.app" 5
check C24-preview-dry $(( $? == 0 )) \
  "$(grep -F "open $WATCH/$NAME9 with" "$LOG" | tail -1 | sed 's/^[^ ]* //')"

# C28: the share anchor (J03c bug 1) — a share from a card anchors to an invisible window
# centred on the stack screen's visible frame, never to the card in the corner (the AirDrop
# picker anchored there hung off the right/bottom screen edges)
hover_on "$NAME9" || true
dump_now
index_of_file "$NAME9"
"$S/postdebug" "share-anchor $INDEX"
wait_for "share-anchor frame=" 5
C28_TXT=$(grep -E 'Z share-anchor frame=' "$LOG" | tail -1 \
  | sed -nE 's/.*share-anchor frame=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+) visible=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+).*/\1 \2 \3 \4 \5 \6 \7 \8/p')
read -r AX AY AW AH AVX AVY AVW AVH <<< "$C28_TXT"
C28_IN=0
[[ -n $C28_TXT ]] && (( AX >= AVX && AY >= AVY && AX + AW <= AVX + AVW && AY + AH <= AVY + AVH \
   && AW >= 480 && AH >= 360 )) && C28_IN=1
check C28-inside-visible $C28_IN \
  "anchor ${AW:-?}x${AH:-?} at ${AX:-?},${AY:-?} fully inside visible ${AVX:-?},${AVY:-?} ${AVW:-?}x${AVH:-?} (need >= 480x360)"
C28_C=$(awk -v ax=${AX:-0} -v aw=${AW:-0} -v ay=${AY:-0} -v ah=${AH:-0} -v vx=${AVX:-0} -v vw=${AVW:-0} -v vy=${AVY:-0} -v vh=${AVH:-0} 'BEGIN {
  dx = (ax + aw / 2) - (vx + vw / 2); dy = (ay + ah / 2) - (vy + vh / 2)
  print ((dx < 0 ? -dx : dx) <= 2 && (dy < 0 ? -dy : dy) <= 2) ? 1 : 0 }')
check C28-centred $C28_C \
  "anchor centre $(( ${AX:-0} + ${AW:-0} / 2 )),$(( ${AY:-0} + ${AH:-0} / 2 )) — both offsets from the visible centre <= 2 pt"
read -r C28X C28Y C28W C28H _V _V _V _V <<< "$(card_nums $INDEX)"
C28_DIFF=0
[[ -n $C28_TXT && "$C28X,$C28Y,$C28W,$C28H" != "$AX,$AY,$AW,$AH" ]] && C28_DIFF=1
check C28-not-the-card $C28_DIFF \
  "anchor frame ${AX:-?},${AY:-?},${AW:-?},${AH:-?} != card frame ${C28X:-?},${C28Y:-?},${C28W:-?},${C28H:-?}"

# C32 (J03d): `share-plan <i> <service>` — the steps a real share would take, logged without
# performing anything. The two hand-off services (Blip, LocalSend) yield activation to their
# own app and never pull focus back; AirDrop and Mail yield nothing and keep today's focus
# return. And nothing may be performed: no "share <service> <path>" line may appear.
dump_now
index_of_file "$NAME9"
"$S/postdebug" "share-plan $INDEX AirDrop"
"$S/postdebug" "share-plan $INDEX Mail"
"$S/postdebug" "share-plan $INDEX Blip"
"$S/postdebug" "share-plan $INDEX LocalSend"
"$S/postdebug" "share-plan $INDEX Nonsense"
sleep 0.4
plan_line() { grep -F "share-plan $1:" "$LOG" | tail -1 }
P32A=$(plan_line AirDrop)
P32M=$(plan_line Mail)
P32B=$(plan_line Blip)
P32L=$(plan_line LocalSend)
C32_SYS=0
[[ $P32A == *"activate no, anchor key no, yield none, focus return yes"* ]] \
  && [[ $P32M == *"activate no, anchor key no, yield none, focus return yes"* ]] && C32_SYS=1
check C32-system-services $C32_SYS \
  "AirDrop: ${P32A#*Z } | Mail: ${P32M#*Z }"
C32_HAND=0
[[ $P32B == *"activate yes, anchor key yes, yield to net.blip.macos, focus return no"* ]] \
  && [[ $P32L == *"activate yes, anchor key yes, yield to org.localsend.localsendApp, focus return no"* ]] && C32_HAND=1
check C32-hand-off-services $C32_HAND \
  "Blip: ${P32B#*Z } | LocalSend: ${P32L#*Z }"
check C32-unknown-service $(( $(count_log "share-plan: unknown service: Nonsense") == 1 )) \
  "$(grep -F 'share-plan: unknown service: Nonsense' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
C32_PERFORMED=$(grep -cE 'Z share (AirDrop|Mail|Blip|LocalSend) ' "$LOG")
check C32-nothing-shared $(( C32_PERFORMED == 0 )) "$C32_PERFORMED share perform line(s) in the log (need 0)"

# C29 (J03c bug 2): a triple click opens Preview exactly once — `clicks <i> <n> dry`
# delivers n down/up pairs with clickCount 1…n through the real mouseUp path
dump_now
index_of_file "$NAME9"
C29_OK=1; C29_DET=""
for N29 in 2 3; do
  C29_BEFORE=$(count_log "open $WATCH/$NAME9 with /System/Applications/Preview.app")
  "$S/postdebug" "clicks $INDEX $N29 dry"
  sleep 0.6
  C29_AFTER=$(count_log "open $WATCH/$NAME9 with /System/Applications/Preview.app")
  C29_LINES=$(( C29_AFTER - C29_BEFORE ))
  [[ $C29_LINES == 1 ]] || { C29_OK=0; C29_DET="$C29_DET clicks-$N29:$C29_LINES line(s)" }
done
check C29-clicks-once $C29_OK "clicks 2 dry and clicks 3 dry: exactly one Preview line each${C29_DET}"

# C25: drag right — 30 pt springs back to the same frame, 120 pt slides off and closes
dump_now
index_of_file "$NAME9"
read -r B25X B25Y B25W B25H _V _V _V _V <<< "$(card_nums $INDEX)"
"$S/postdebug" "swipe $INDEX 30"
sleep 1.2   # spring-back animation
GONE25=0
dump_now
index_of_file "$NAME9"
read -r A25X A25Y A25W A25H _V _V _V _V <<< "$(card_nums ${INDEX:-0})"
[[ -n $INDEX ]] || GONE25=1
[[ $A25X == $B25X && $A25Y == $B25Y ]] || GONE25=1
check C25-springs-back $(( GONE25 == 0 )) \
  "swipe 30: card still listed at $B25X,$B25Y -> now ${A25X:-gone},${A25Y:-gone} (same frame)"
N25_BEFORE=$(dump_count)
"$S/postdebug" "swipe $INDEX 120"
sleep 1.2   # slide-off + removal
GONE26=0
dump_now
index_of_file "$NAME9"
[[ -z $INDEX ]] || GONE26=1
check C25-slides-off $(( GONE26 == 0 && $(dump_count) == N25_BEFORE - 1 )) \
  "swipe 120: gone within 1 s, cards $N25_BEFORE -> $(dump_count)"
CLOSE_GAP=1
typeset -a CY25 CH25
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  read -r _X _Y _W _H _VX _VY _VW _VH <<< "$(card_nums $i)"
  CY25+=("$_Y"); CH25+=("$_H")
done
for i in 1 2 3 4; do
  (( i < ${#CY25[@]} )) || break
  (( CY25[$i] - (CY25[$(( i + 1 ))] + CH25[$(( i + 1 ))]) == 8 )) || CLOSE_GAP=0
done
check C25-gap-closed $CLOSE_GAP "remaining $(dump_count) card(s) re-stacked with 8 pt gaps (y: ${(j:, :)CY25})"

# C26: error card — no buttons, kind=error, closes by swiping right
dump_now
index_of_file "$NAME15"
C26_KIND=$(card_field $INDEX kind)
C26_BTNS=$(card_buttons $INDEX)
"$S/postdebug" "swipe $INDEX 120"
sleep 1.2
dump_now
index_of_file "$NAME15"
C26_GONE=1
[[ -z $INDEX ]] && C26_GONE=0
[[ $C26_KIND == error && -z $C26_BTNS ]]; C26_OK=$?
check C26-error-card $(( C26_OK == 0 )) \
  "error card: kind=$C26_KIND buttons='$C26_BTNS' (none)"
check C26-error-swipe $(( C26_GONE == 0 )) "after swipe 120: index=${INDEX:-none} (gone)"

# close run-3 leftovers so the final four cards are alone on screen
close_file "$NAME9"; close_file "already.png"; close_file "$NAME15"
sleep 0.3

# ---------------------------------------------------------------- snap-final (supervisor QC)
# Four cards, never hovered while they appear, so the first snapshot shows them all at rest
# (each card hides 8 s after it appears — the set builds in ~6 s, snapshot straight after).

fresh_copy "${OTHERS[5]}"; NAMEF=$REPLY
wait_for "optimised $WATCH/$NAMEF " 25
sleep 0.3

fresh_copy "$REF"; NAMER=$REPLY
wait_for "optimised $WATCH/$NAMER " 25
sleep 0.3
dump_now
index_of_file "$NAMER"
"$S/postdebug" "action $INDEX restore"
wait_for "restored $WATCH/$NAMER from" 10
sleep 0.2

cp "$WATCH/$NAME9" "$WATCH/already2.png"   # REF-optimised bytes: >= 50 KB, so the watcher takes it
chmod u+w "$WATCH/already2.png"
xattr -d com.lez.cloppy.optimised "$WATCH/already2.png" 2>/dev/null
wait_for "already optimal $WATCH/already2.png " 25
sleep 0.2

cp "${OTHERS[1]}" "$WATCH/readonly2.png"
chmod 444 "$WATCH/readonly2.png"
wait_for "error $WATCH/readonly2.png" 25
sleep 0.2

"$S/postdebug" "snapshot $SNAPFINAL2/rest"     # card-0 ≈ 6 s old: everything at rest
"$S/postdebug" "snapshot $SNAPFINAL3/rest"     # J03c round-2 set (4-button row, supervisor QC)
sleep 0.4

hover_on "$NAMEF" || true                     # from here the hover pauses keep them alive
hover_on "$NAMER" || true
hover_on "already2.png" || true
hover_on "readonly2.png" || true

dump_now
SF_COUNT=$(dump_count)
SF_OPT=0; SF_RES=0; SF_ALR=0; SF_ERR=0
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  ST=$(card_status $i)
  case "$ST" in
    "Restored original")    SF_RES=1 ;;
    "Already optimal")      SF_ALR=1 ;;
    *"Permission denied"*)  SF_ERR=1 ;;
    *"→"*)                  SF_OPT=1 ;;
  esac
done
check SF-cards $(( SF_COUNT == 4 && SF_OPT && SF_RES && SF_ALR && SF_ERR )) \
  "$SF_COUNT cards: optimised=$SF_OPT restored=$SF_RES already=$SF_ALR error=$SF_ERR"

# hovered: buttons float on the picture cards ("Already optimal" with Restore greyed),
# the error card stays plain
"$S/postdebug" "snapshot $SNAPFINAL2/hover"
"$S/postdebug" "snapshot $SNAPFINAL3/hover"   # J03c round-2 set: hovered optimised + Already-optimal
sleep 0.4

# clicked: overlay collapsed + accent border on the optimised card
dump_now
index_of_file "$NAMEF"
IDXF=$INDEX
"$S/postdebug" "click $IDXF"
sleep 0.3
dump_now
index_of_file "$NAMEF"
[[ $(card_field $INDEX overlay) == collapsed && $(card_field $INDEX selected) == true \
   && $(card_field $INDEX key) == true ]]; check SF-selected $(( $? == 0 )) \
  "clicked card overlay=$(card_field ${INDEX:-none} overlay) selected=$(card_field ${INDEX:-none} selected) key=$(card_field ${INDEX:-none} key) ($NAMEF)"
"$S/postdebug" "snapshot $SNAPFINAL2/collapsed"
sleep 0.4

# "Copied": ⌘C on the selected card, snapshotted inside the 1.5 s flash
"$S/postdebug" "keys $IDXF cmd-c"
sleep 0.2
"$S/postdebug" "snapshot $SNAPFINAL2/copied"
sleep 0.3
dump_now
index_of_file "$NAMEF"
C_SF_COPIED=$(card_status $INDEX)
[[ $C_SF_COPIED == "Copied" ]]; SF_COPIED_ST=$?
check SF-copied $(( SF_COPIED_ST == 0 )) "status at snapshot time: \"$C_SF_COPIED\""

snap_set_check() {  # snap_set_check <id> <dir> — SF_COUNT PNGs over 1000 bytes each
  typeset -a pngs
  pngs=("$2"/card-*.png(N))
  local ok=0
  if (( ${#pngs[@]} == SF_COUNT )); then
    ok=1
    for f in "${pngs[@]}"; do (( $(stat -f %z "$f") > 1000 )) || ok=0; done
  fi
  check "$1" $ok "${#pngs[@]} snapshot PNG(s) in $2 ($(ls -l "$2" | tail -n +2 | awk '{print $9, $5}' | tr '\n' ' '))"
}
snap_set_check SF-snaps-rest "$SNAPFINAL2/rest"
snap_set_check SF-snaps-hover "$SNAPFINAL2/hover"
snap_set_check SF3-snaps-rest "$SNAPFINAL3/rest"
snap_set_check SF3-snaps-hover "$SNAPFINAL3/hover"
snap_set_check SF-snaps-collapsed "$SNAPFINAL2/collapsed"
snap_set_check SF-snaps-copied "$SNAPFINAL2/copied"

stop_app_checked C-stop

# ================================================================ C16 memory: closed cards are freed

# 30 results through a fresh app; "Physical footprint" (vmmap -summary) at three points.
# PASS when 5 visible cards cost ≤ 80 MB (fill-size pictures since J03b round 2) and the 20
# results between (b) and (c) — whose cards have all auto-hidden — grow the footprint by
# ≤ 10 MB (the old Card↔hosting-view retain cycle + full-size thumbnails leaked ≈ 8.7 MB per
# card: 284.9 MB after 30).
footprint() {  # prints MB (float) of the running $APP_PID
  vmmap -summary $APP_PID 2>/dev/null | awk '/Physical footprint:/ {print $3; exit}' | awk '
    /^[0-9.]+G/ { printf "%.1f", $1 * 1024; exit }
    /^[0-9.]+M/ { printf "%.1f", $1; exit }
    /^[0-9.]+K/ { printf "%.1f", $1 / 1024; exit }'
}

start_app
wait_for "started Cloppy" 10
rm -f "$WATCH/readonly.png" "$WATCH/readonly2.png"   # keep run-3's untagged 444 failures out of the startup rescan
for i in {1..30}; do
  fresh_copy "$REF"
  wait_for "optimised $WATCH/$REPLY " 25
  if (( i == 5 )); then
    sleep 1   # 5 cards visible
    FP_A=$(footprint)
  elif (( i == 10 )); then
    sleep 9.5   # every card auto-hid (8 s) — nothing visible, all freed
    FP_B=$(footprint)
  fi
done
sleep 9.5   # last cards hidden; 20 more results came and went since (b)
FP_C=$(footprint)
OPT30=$(grep -c ' optimised ' "$LOG")
C16_A=$(awk -v a="$FP_A" 'BEGIN { print (a <= 80) ? 1 : 0 }')
C16_D=$(awk -v c="$FP_C" -v b="$FP_B" 'BEGIN { print (c - b <= 10) ? 1 : 0 }')
check C16-five-cards $C16_A "after 5 results (cards visible): $FP_A MB (limit 80)"
check C16-no-leak $C16_D "after 30: $FP_C MB vs $FP_B MB at 10 — growth $(awk -v c="$FP_C" -v b="$FP_B" 'BEGIN { printf "%.1f", c - b }') MB (limit 10), $OPT30 optimised lines total"
stop_app_checked D-stop

# ================================================================ C14 regression + hygiene

GENERAL1=$($PB --general-changecount)
if (( GENERAL0 == GENERAL1 )); then
  check C14-general-untouched 1 "NSPasteboard.general.changeCount unchanged ($GENERAL0)"
else
  check C14-general-untouched 0 "general pasteboard changeCount changed: $GENERAL0 -> $GENERAL1"
fi

WORK_LEFT=$(ls -A "$S/cache/work" 2>/dev/null | wc -l | tr -d ' ')
check C14-work-clean $(( WORK_LEFT == 0 )) "$WORK_LEFT files left in cache/work"
RUNNING=$(pgrep -fl Cloppy 2>/dev/null)   # capture first: a live pipe would match the grep itself
RUNNING_APP=$(print -r -- "$RUNNING" | grep 'MacOS/Cloppy')
check C14-nothing-running $(( ${#RUNNING_APP} == 0 )) "no Cloppy process left (pgrep: '${RUNNING_APP:-none}')"
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
STDERR_LEFT=$(wc -c < "$S/app-stderr.log" | tr -d ' ')
check C14-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "app wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr (should be none)"

cd "$FIX"
if shasum -a 256 -c ../png-sha256.txt > "$S/c14-fixtures.out" 2>&1; then
  check C14-fixtures $(( $(grep -c ': OK' "$S/c14-fixtures.out") == 7 )) "all 7 fixture checksums OK"
else
  check C14-fixtures 0 "$(cat "$S/c14-fixtures.out")"
fi
cd - >/dev/null

J02OUT=$(cd "$ROOT" && zsh tests/J02.sh 2>&1)
J02_RC=$?
J02_SUMMARY=$(print -r -- "$J02OUT" | grep -E '^J02: [0-9]+ passed' | tail -1)
if (( J02_RC == 0 )); then
  check C14-j02-regression 1 "tests/J02.sh: $J02_SUMMARY"
else
  check C14-j02-regression 0 "tests/J02.sh: $J02_SUMMARY"
  print -r -- "$J02OUT" | grep '^FAIL'
fi

# ---------------------------------------------------------------- summary

print ""
print "J03: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
