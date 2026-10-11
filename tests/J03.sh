#!/bin/zsh
# J03 — result cards (PLAN.md §5.4, §9 "Cards"): position/stacking/hover/8 s auto-hide,
# Restore/Copy/Close, error and already-optimal cards, screenshot hiding, snapshot, drag,
# never-activates. Cards are inspected through the --debug-commands channel (postdebug helper).
# Scratch folder /tmp/cloppy-J03 only; pasteboard checks use com.lez.cloppy.test-J03.
# NOTE: the cards really appear on the user's screen while this runs; `action … show` is never
# triggered here (it would open Finder windows — the supervisor checks it by hand).
# Re-runnable: wipes the scratch folder (incl. snap-final) at the start.

set -u

ROOT=${0:A:h:h}   # …/tests/J03.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/Cloppy.app/Contents/MacOS/Cloppy"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J03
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
card_field() { print -r -- "$(card_line $1)" | sed -E "s/.* $2=([^ ]+).*/\1/" }  # kind/sharing/level/hovered/hidesIn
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

close_file() {  # close_file <name> — remove that card now
  dump_now
  index_of_file "$1"
  [[ -n $INDEX ]] && "$S/postdebug" "action $INDEX close"
}

# ---------------------------------------------------------------- setup

pkill -x Cloppy 2>/dev/null
sleep 0.3
rm -rf "$S"
mkdir -p "$S/watch" "$S/cache" "$S/opt" "$S/empty" "$S/snap" "$SNAPFINAL"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"
WATCH=$(realpath "$S/watch")   # the app realpath's --watch; log lines carry the resolved path

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
for tool in postdebug pbdump; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PB="$S/pbdump"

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
(( FW == 340 )) && (( (VX + VW) - (FX + FW) == 16 )) && (( FY - VY == 16 )) && C1_PLACE=1
check C1-placement $C1_PLACE \
  "width=$FW, right edge $(( (VX+VW)-(FX+FW) )) pt from screen edge, bottom $(( FY - VY )) pt (visible ${VW}x${VH})"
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

# ---------------------------------------------------------------- C7 close + gap closing

dump_now
N_BEFORE=$(dump_count)
index_of_file "$NAME5"
"$S/postdebug" "action $INDEX close"
sleep 0.3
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

# close run-3 leftovers so the final four cards are alone on screen
close_file "$NAME9"; close_file "already.png"; close_file "$NAME15"
sleep 0.3

# ---------------------------------------------------------------- snap-final (supervisor QC)

fresh_copy "${OTHERS[5]}"; NAMEF=$REPLY
wait_for "optimised $WATCH/$NAMEF " 25
sleep 0.3
hover_on "$NAMEF" || true

fresh_copy "$REF"; NAMER=$REPLY
wait_for "optimised $WATCH/$NAMER " 25
sleep 0.3
dump_now
index_of_file "$NAMER"
"$S/postdebug" "action $INDEX restore"
wait_for "restored $WATCH/$NAMER from" 10
sleep 0.3
hover_on "$NAMER" || true

cp "$WATCH/$NAME9" "$WATCH/already2.png"   # REF-optimised bytes: >= 50 KB, so the watcher takes it
chmod u+w "$WATCH/already2.png"
xattr -d com.lez.cloppy.optimised "$WATCH/already2.png" 2>/dev/null
wait_for "already optimal $WATCH/already2.png " 25
sleep 0.3
hover_on "already2.png" || true

cp "${OTHERS[1]}" "$WATCH/readonly2.png"
chmod 444 "$WATCH/readonly2.png"
wait_for "error $WATCH/readonly2.png" 25
sleep 0.3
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
"$S/postdebug" "snapshot $SNAPFINAL"
sleep 1
typeset -a SF_PNGS
SF_PNGS=("$SNAPFINAL"/card-*.png(N))
SF_OK=0
if (( ${#SF_PNGS[@]} == SF_COUNT )); then
  SF_OK=1
  for f in "${SF_PNGS[@]}"; do (( $(stat -f %z "$f") > 1000 )) || SF_OK=0; done
fi
check SF-snapshots $SF_OK "${#SF_PNGS[@]} snapshot PNG(s) in $SNAPFINAL ($(ls -l "$SNAPFINAL" | tail -n +2 | awk '{print $9, $5}' | tr '\n' ' '))"

stop_app_checked C-stop

# ================================================================ C16 memory: closed cards are freed

# 30 results through a fresh app; "Physical footprint" (vmmap -summary) at three points.
# PASS when 5 visible cards cost ≤ 50 MB and the 20 results between (b) and (c) — whose cards
# have all auto-hidden — grow the footprint by ≤ 10 MB (the old Card↔hosting-view retain cycle
# + full-size thumbnails leaked ≈ 8.7 MB per card: 284.9 MB after 30).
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
C16_A=$(awk -v a="$FP_A" 'BEGIN { print (a <= 50) ? 1 : 0 }')
C16_D=$(awk -v c="$FP_C" -v b="$FP_B" 'BEGIN { print (c - b <= 10) ? 1 : 0 }')
check C16-five-cards $C16_A "after 5 results (cards visible): $FP_A MB (limit 50)"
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
