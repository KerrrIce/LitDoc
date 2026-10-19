#!/bin/zsh
# J03 — result cards (PLAN.md §5.4, §9 "Cards"): position/stacking/hover/8 s auto-hide,
# Restore semantics, error and already-optimal cards, screenshot hiding, snapshot, drag,
# never-activates. Cards are inspected through the --debug-commands channel (postdebug helper).
# J03b additions: button rows with Share (C17), the share-menu contents (C18); click-select
# + ⌘C (C19–C21), Space → Quick Look (C23), double-click → Preview (C24) and the click-
# collapse overlay states (C22) existed until J03e round 2 removed those interactions.
# J03b round 2: Clop-like 196×148 cards with a
# picture background and hover buttons (C1/C2/C17 geometry); the ⓧ-closable error card with
# only the ⓧ for buttons (C26); the hover veil's darkening is measured
# from snapshots (C27). Snapshots: /tmp/cloppy-J03b/snap-final/{rest,hover};
# NOTE: the cards really appear on the user's screen while this runs; `action … show` is never
# triggered here (it would open Finder windows — the supervisor checks it by hand), and no
# command ever actually shares or opens anything (opens are log-only via --debug-dry-open).
# J03c additions: the share anchor — an invisible window centred on the stack screen's
# visible frame that share UIs anchor to instead of the corner card (C28). The clicks/dry
# machinery (C29) and the Quick Look dry frame (C31) went away with their features (J03e r2).
# J03c round 2: snapshot sets for the supervisor in
# /tmp/cloppy-J03c/snap-final/{rest,hover} (the button row must fit and stay centred on the
# 196 pt card).
# J03d: the hand-off plan (C32) — `share-plan <i> <service>` logs the steps a real share
# would take (activate, anchor key, yield to <bundle id>, focus return) without sharing
# anything: Blip and LocalSend yield activation to their own app and never return focus;
# AirDrop and Mail yield nothing and keep today's focus return.
# J03d round 2: the tiny 2×2 pt share anchor (C28: no more grey rectangle behind AirDrop),
# `drag <i> <dx> <steps>` synthetic drags through the REAL event path, cards that appear the
# moment the watcher accepts a file with a progress ring (C33 running state via
# --debug-slow-tools, C34 appearance latency, C35 no auto-hide while running, C36→C38
# close-while-running, running snapshots in /tmp/cloppy-J03d/snap-final/running), and no
# pattern-based kills: tests stop only the instances they started (C14) and leave any other
# LitDoc alone.
# J03e: the drag-to-close gesture is GONE — a red ⓧ at every card's top-left corner closes
# it (C7/C26/C38: done, running and error cards; `action <i> close` is the button's path,
# `close-click <i>` clicks it through the REAL event path at its frame), and a drag in ANY
# direction is the file drag-out (C25: `drag <i> 120 12` and `drag <i> -60 6` both record
# mode=fileDrag and never move or close the card). C39 drives the REAL share delegate path
# with `share-finish <i> <service> [ok|cancel]` — bookkeeping without performing, then the
# card's own delegate callback with a FRESH service instance; LocalSend ok and Blip cancel
# must end "handed off to <bundle id>", AirDrop/Mail ok "shared" (the J03e hand-off fix).
# J03e round 2 (user, 2026-10-13 — LitDoc's Quick Look offers no Markup, so the interaction
# was simplified): a single click on a done card opens the file with its DEFAULT app
# (C40; running and error cards ignore clicks); no Open button, no selection, no ⌘C, no
# Space/Quick Look, no double-click, no click-to-collapse — those checks went with the
# features. Every run passes --debug-dry-open, so a click only logs `open … with default
# app` and no test ever opens Preview/Finder. The ⓧ button-row check (btncenter) proves the
# three remaining buttons stay centred on the 196 pt card.
# J02b (2026-10-13): folder cards are about the COPY in opt/ — the log lines, the open/Finder/
# Share/drag paths and the pasteboard all name the copy, while error lines still name the
# original in watch/. "Restore original" (C5) changes no file: it puts the untouched
# watch-folder original on the pasteboard (log "restored <original> to the clipboard").
# J02b round 2: LocalSend is no longer a share extension — its menu item opens the card's
# file WITH LocalSend.app (C32 plan "open with …", C41 share-pick logs "would open" under
# --debug-dry-open, share-finish refuses it); Blip keeps its extension hand-off exactly.
# Snapshots: /tmp/cloppy-J03e/snap-final/hover (hovered done + running + error cards, the ⓧ
# on light and dark faces).
# Re-runnable: wipes the scratch folders (incl. snap-final) at the start.

set -u
zmodload zsh/datetime   # EPOCHREALTIME for the latency checks (J03d r2)

ROOT=${0:A:h:h}   # …/tests/J03.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J03
SNAPFINAL2=/tmp/cloppy-J03b/snap-final   # the J03b round-2 snapshot sets (rest/hover)
SNAPFINAL3=/tmp/cloppy-J03c/snap-final   # J03c round-2 sets (rest/hover): the 4-button row
SNAPFINALE=/tmp/cloppy-J03e/snap-final   # J03e: hovered done/running/error cards — the ⓧ
PBNAME=com.lez.litdoc.test-J03
LOG=$S/litdoc.log
SNAPFINAL=$S/snap-final
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded

PASS=0
FAIL=0
APP_PID=
typeset -a APP_PIDS    # every instance THIS test started (J03d r2: no pattern-based kills)

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

log_epoch() {  # log_epoch "<2026-10-14T08:01:02Z>" → epoch seconds (the log's own clock)
  date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s
}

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

# Every instance runs --debug-commands; the debug line in each "debug …" echo below is the
# APP-SIDE moment a command was received — the C3/C4 clocks are measured from those.

start_app() {  # start_app [extra args…]
  "$APP_BIN" --watch "$S/watch" --cache-dir "$S/cache" --log "$LOG" \
    --optimized-dir "$S/opt" --pasteboard "$PBNAME" --rescan-interval 5 --debug-commands \
    --debug-dry-open --debug-no-drag-monitor "$@" \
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

stop_app_checked() {  # stop_app_checked <id> — SIGTERM: exit 0 + a new "stopped" line (J01 rule)
  local id=$1 before after rc
  before=$(grep -c 'stopped (signal' "$LOG")
  stop_app
  rc=$?
  after=$(grep -c 'stopped (signal' "$LOG")
  check "$id-sigterm-exit0" $(( rc == 0 )) "SIGTERM exit status $rc"
  check "$id-sigterm-stopped-line" $(( after > before )) "stopped line logged (before=$before after=$after)"
}

wait_started() {  # wait_started [timeout] — the NEXT "started LitDoc" line AND its
  # "debug commands enabled" line: every instance here runs --debug-commands, and a pid
  # exists before its observer is registered — a command posted in between is lost
  # (AGENTS.md lesson, found as the J07 I2 quit flake in J11 round 2).
  local timeout=${1:-15} before after waited=0   # the log spans the whole suite
  before=$(grep -c 'started LitDoc' "$LOG")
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
  DUMP_EPOCH=$(log_epoch "$(grep -E '^[0-9T:-]+Z cards [0-9]+$' "$LOG" | tail -1 | cut -d' ' -f1)")
}

# hide_window <file-name> <t0-epoch> — samples dumps (~1 Hz) until the card is gone.
# Everything is measured on the APP'S clock: each dump carries its own timestamp (age =
# dump − t0) and the card's hidesIn (seconds until its scheduled hide), so
#   HIDE_AT  = age of the LAST dump that listed the card + that dump's hidesIn
#              — the app-side moment the card is scheduled to hide;
#   ABSENT_AT = age of the FIRST dump without the card (999 when it never left).
# A busy machine can only widen the sampling gaps, never fake the numbers (J11 round 2).
hide_window() {
  local name=$1 t0=$2 waited=0 age hin
  HIDE_AT=; ABSENT_AT=999
  while (( waited < 20 )); do
    dump_now
    index_of_file "$name"
    age=$(( DUMP_EPOCH - t0 ))
    if [[ -n $INDEX ]]; then
      hin=$(card_field $INDEX hidesIn)
      if [[ $hin != paused && $hin != running ]]; then   # a number ("7.4"): the clock runs
        HIDE_AT=$(( age + hin ))
        HIDE_AT=$(printf '%.1f' $HIDE_AT)
      fi
    else
      ABSENT_AT=$age
      return
    fi
    sleep 1
    waited=$(( waited + 1 ))
  done
}

card_line() { print -r -- "$DUMP" | grep -F "card $1 kind=" }   # indexes 0..4 only (max 5 cards)
card_field() { print -r -- "$(card_line $1)" | sed -E "s/.* $2=([^ ]+).*/\1/" }  # kind/sharing/level/hovered/hidesIn/selected/key
card_buttons() { print -r -- "$(card_line $1)" | sed -nE 's/.* buttons=(.*) state=.*/\1/p' }
card_log_line() {  # the most recent "card …" dump line for <name>, straight from the log
  print -r -- "$(grep -E "Z card [0-9]+ kind=[^ ]+ file=$1 " "$LOG" | tail -1)"
}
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

close_file() {  # close_file <name> — close that card now via the ⓧ's path (J03e)
  dump_now
  index_of_file "$1"
  [[ -n $INDEX ]] && "$S/postdebug" "action $INDEX close"
}

hover_all() {  # debug-hover every listed card — overrides any real mouse exit caused by the
  local i    # user's pointer resting in the stack corner (the stack shifts on every new card)
  for i in 0 1 2 3 4; do
    [[ $(card_line $i) == "" ]] || "$S/postdebug" "hover $i on"
  done
}

# ---------------------------------------------------------------- setup

# No pattern-based kill at setup (J03d r2): round 1's blanket kill once took down the
# user's own live LitDoc demo. Tests stop only the instances they started (APP_PIDS);
# anything else running is left alone and reported by C14.
rm -rf "$S" "$SNAPFINAL2" "$SNAPFINAL3" /tmp/cloppy-J03d/snap-final "$SNAPFINALE"
mkdir -p "$S/watch" "$S/cache" "$S/opt" "$S/empty" "$S/snap" "$SNAPFINAL" \
  "$SNAPFINAL2/rest" "$SNAPFINAL2/hover" \
  "$SNAPFINAL3/rest" "$SNAPFINAL3/hover" /tmp/cloppy-J03d/snap-final/running "$SNAPFINALE/hover"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"
WATCH=$(realpath "$S/watch")   # the app realpath's --watch; log lines carry the resolved path
OPT="$S/opt"                    # --optimized-dir as configured (NOT realpath'd): the copies'
                                # log lines, card paths, opens and pasteboard URLs use this

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
for tool in postdebug pbdump cardlum btncenter; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PB="$S/pbdump"
CARDLUM="$S/cardlum"
BTNCENTER="$S/btncenter"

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

# The live agent (LitDoc, com.lez.litdoc) runs while this suite drives cards on the
# user's screen; record its pid read-only (and the retired old label's loaded/not-loaded
# state) — the hygiene section proves neither changed. A live agent the user has quit is
# not a failure; only a change is.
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

# ================================================================ run 1: the main card flow

start_app
wait_started 15 || { check S2 0 "app did not start"; print "J03: $PASS passed, $FAIL failed (aborted)"; exit 1 }
check S2 1 "app started with --debug-commands"
wait_for "debug commands enabled" 5
check S3 $(( $? == 0 )) "debug channel registered"

# ---------------------------------------------------------------- C1 one card, exactly placed

fresh_copy "$REF"; NAME1=$REPLY
wait_for "optimised $OPT/$NAME1 " 20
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
# a test instance is com.lez.litdoc since J17 (before that com.lez.cloppy) — BOTH ids
# count as "ours": the front app must be neither (as J11 S10)
C13_NOTOURS=0; [[ -n $FRONT_BUNDLE && $FRONT_BUNDLE != *com.lez.cloppy* && $FRONT_BUNDLE != *com.lez.litdoc* ]] && C13_NOTOURS=1
check C13-not-cloppy $C13_NOTOURS "front bundle: $FRONT_BUNDLE (old and new ids alike)"

hover_on "$NAME1" || check C1-hover 0 "could not pause the first card"

# ---------------------------------------------------------------- C2 stacking, max 5

# 3 more results (4 total); each card is paused as soon as it appears (auto-hide is 8 s).
typeset -a ORDER=("$NAME1")
for i in 2 3 4; do
  fresh_copy "${OTHERS[$(( i - 1 ))]}"; N=$REPLY
  ORDER+=("$N")
  wait_for "optimised $OPT/$N " 25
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
  wait_for "optimised $OPT/$N " 25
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
wait_for "optimised $OPT/$NAME3 " 25   # the card appears right after this line; hides at +8 s
# C3's clock is the LOG's own timestamp of the result line (when the card went done), not
# the test's wall clock — a busy machine can delay every sleep+dump sample (J11 round 2).
C3_T0=$(log_epoch "$(grep -F "Z optimised $OPT/$NAME3 " "$LOG" | tail -1 | cut -d' ' -f1)")
hide_window "$NAME3" $C3_T0
C3_STILL=0; [[ -n $HIDE_AT ]] && (( HIDE_AT >= 6 )) && C3_STILL=1
check C3-still-at-7s $C3_STILL \
  "card for $NAME3 scheduled to hide ${HIDE_AT:-?}s after its result line (8 s timer; need ≥ 6 s)"
C3_GONE=0; [[ -n $HIDE_AT ]] && (( HIDE_AT <= 9.5 )) && (( ABSENT_AT < 999 )) && C3_GONE=1
check C3-gone-by-9.5s $C3_GONE \
  "card really gone: scheduled ${HIDE_AT:-?}s, first missed ${ABSENT_AT}s (need schedule ≤ 9.5 s and gone)"

# ---------------------------------------------------------------- C4 hover pauses the hide

fresh_copy "${OTHERS[2]}"; NAME4=$REPLY
wait_for "optimised $OPT/$NAME4 " 25
sleep 0.4
hover_on "$NAME4" || true
sleep 12
dump_now
index_of_file "$NAME4"
[[ -n $INDEX && $(card_field $INDEX hidesIn) == paused ]]; check C4-hover-pauses $(( $? == 0 )) \
  "after 12 s hovered: index=${INDEX:-none} hidesIn=$(card_field ${INDEX:-none} hidesIn)"
dump_now
index_of_file "$NAME4"
# The clock starts when the APP receives the hover-off (its own "debug hover … off" echo),
# and the hide is measured from the dumps' timestamps — not from the test's sleeps.
C4_BEFORE=$(grep -cE 'Z debug hover [0-9]+ off' "$LOG")
"$S/postdebug" "hover $INDEX off"
C4_WAITED=0
while (( C4_WAITED < 5 )); do
  (( $(grep -cE 'Z debug hover [0-9]+ off' "$LOG") > C4_BEFORE )) && break
  sleep 0.1
  C4_WAITED=$(( C4_WAITED + 0.1 ))
done
C4_T0=$(log_epoch "$(grep -E 'Z debug hover [0-9]+ off' "$LOG" | tail -1 | cut -d' ' -f1)")
hide_window "$NAME4" $C4_T0
C4_STILL=0; [[ -n $HIDE_AT ]] && (( HIDE_AT >= 6 )) && C4_STILL=1
check C4-still-at-7s $C4_STILL \
  "hide clock restarted at hover off: scheduled ${HIDE_AT:-?}s later (need ≥ 6 s)"
C4_GONE=0; [[ -n $HIDE_AT ]] && (( HIDE_AT <= 9.5 )) && (( ABSENT_AT < 999 )) && C4_GONE=1
check C4-gone-by-9.5s $C4_GONE \
  "card really gone: scheduled ${HIDE_AT:-?}s, first missed ${ABSENT_AT}s (need schedule ≤ 9.5 s and gone)"

# ---------------------------------------------------------------- C5 restore (J02b: original → clipboard)

fresh_copy "${OTHERS[3]}"; NAME5=$REPLY
F5_SHA=$(sha "${OTHERS[3]}")
wait_for "optimised $OPT/$NAME5 " 25
sleep 0.4
hover_on "$NAME5" || true          # keep it alive through C5-C7
dump_now
index_of_file "$NAME5"
ORIG5_SHA=$(sha "$WATCH/$NAME5")   # the untouched original (still the fixture bytes)
COPY5_SHA=$(sha "$OPT/$NAME5")     # the copy the card is about
"$S/postdebug" "action $INDEX restore"
wait_for "restored $WATCH/$NAME5 to the clipboard" 10
sleep 0.4
R_ORIG=$(sha "$WATCH/$NAME5"); R_COPY=$(sha "$OPT/$NAME5")
[[ $R_ORIG == "$ORIG5_SHA" && $R_COPY == "$COPY5_SHA" ]]; check C5-files-unchanged $(( $? == 0 )) \
  "no file changed: original ${R_ORIG:0:12}… (was ${ORIG5_SHA:0:12}…), copy ${R_COPY:0:12}… (was ${COPY5_SHA:0:12}…)"
[[ $R_ORIG == "$F5_SHA" ]]; check C5-original-is-fixture $(( $? == 0 )) \
  "the watch-folder original still holds the fixture bytes (${R_ORIG:0:12}… == ${F5_SHA:0:12}…)"
PBOUT=$($PB "$PBNAME")
# J06 r2 (§5.7): Restore original carries com.lez.litdoc.restored instead of the
# optimised marker — it is not an optimised file.
[[ $(pbfield "$PBOUT" items) == 1 \
   && $(pbfield "$PBOUT" item0-types) == "com.lez.litdoc.restored,public.file-url,public.png,public.utf8-plain-text" ]]; check C5-pb-item $(( $? == 0 )) \
  "pasteboard: $(pbfield "$PBOUT" items) item, types $(pbfield "$PBOUT" item0-types)"
[[ $(pbfield "$PBOUT" item0-png-sha256) == $F5_SHA ]]; check C5-pb-png $(( $? == 0 )) \
  "pasteboard png sha256 == the ORIGINAL's (fixture) sha (${F5_SHA:0:12}…)"
PB5STR=$(pbfield "$PBOUT" item0-string)
[[ $PB5STR == "$WATCH/$NAME5" ]]; check C5-pb-original $(( $? == 0 )) \
  "pasteboard path points at the original: $PB5STR"
dump_now
index_of_file "$NAME5"
[[ $(card_status $INDEX) == "Restored original" ]]; check C5-status $(( $? == 0 )) "card status=\"$(card_status ${INDEX:-none})\""
OPT_BEFORE=$(count_log "optimised $OPT/$NAME5 ")
sleep 12   # two rescans at 5 s: the tag must keep the original out
OPT_AFTER=$(count_log "optimised $OPT/$NAME5 ")
check C5-no-reoptimise $(( OPT_AFTER == OPT_BEFORE )) "optimised lines $OPT_BEFORE -> $OPT_AFTER after 12 s (need still 1)"

# ---------------------------------------------------------------- C7 ⓧ close button + gap closing
# (J03e: the ⓧ replaces drag-right-to-close — `action <i> close` runs the button's path)

dump_now
N_BEFORE=$(dump_count)
index_of_file "$NAME5"
"$S/postdebug" "action $INDEX close"
wait_for "closed $NAME5" 5
sleep 0.3
dump_now
N_AFTER=$(dump_count)
index_of_file "$NAME5"
check C7-gone $(( N_AFTER == N_BEFORE - 1 && ${#INDEX} == 0 )) "cards $N_BEFORE -> $N_AFTER, $NAME5 absent (index=${INDEX:-none}); closed at once"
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
wait_started 10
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
wait_started 10

# C34 (J03d r2): the card appears almost immediately — the time from the file's arrival (mv
# into the folder) to its first appearance in a dump is <= 0.6 s (the ~0.1 s polling
# granularity is included); also reports the time to the optimised line.
mkdir -p "$S/staging"
cp "${OTHERS[2]}" "$S/staging/lat.png"; chmod u+w "$S/staging/lat.png"
T34A=$EPOCHREALTIME
mv "$S/staging/lat.png" "$WATCH/lat.png"
C34_FOUND=0
for i in {1..12}; do
  "$S/postdebug" dump
  sleep 0.08
  grep -qE "Z card [0-9]+ kind=[^ ]+ file=lat.png " "$LOG" && { C34_FOUND=1; break; }
done
T34B=$EPOCHREALTIME
LAT_CARD=$(awk -v a="$T34A" -v b="$T34B" 'BEGIN { printf "%.2f", b - a }')
C34_OK=$(awk -v l="$LAT_CARD" 'BEGIN { print (l <= 0.6) ? 1 : 0 }')
check C34-card-quick $(( C34_FOUND && C34_OK )) \
  "first card line ${LAT_CARD}s after the mv (need <= 0.60, found=$C34_FOUND)"
wait_for "optimised $OPT/lat.png " 25
T34C=$EPOCHREALTIME
LAT_OPT=$(awk -v a="$T34A" -v c="$T34C" 'BEGIN { printf "%.2f", c - a }')
print "info: lat.png — card after ${LAT_CARD}s, optimised line after ${LAT_OPT}s"
close_file lat.png   # deterministic card set for the checks below: a hovered card can
sleep 0.3            # otherwise linger (its auto-hide paused) and shift indexes later

fresh_copy "$REF"; NAME9=$REPLY   # a fresh optimisation (also the byte source for C9)
wait_for "optimised $OPT/$NAME9 " 25
sleep 0.4
hover_on "$NAME9" || true

# C9: an untagged copy of an already-optimised file (the COPY in opt/ now holds those bytes)
cp "$OPT/$NAME9" "$WATCH/already.png"
chmod u+w "$WATCH/already.png"
xattr -d com.lez.litdoc.optimised "$WATCH/already.png" 2>/dev/null
wait_for "already optimal $OPT/already.png " 25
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
RO_COPY=0; [[ ! -e "$OPT/$NAME15" ]] && RO_COPY=1
check C15-no-copy $RO_COPY "nothing written to opt/ when the marker cannot be set (J02b)"
check C15-reason $(( $(grep -cF "cannot set xattr com.lez.litdoc.optimised: Permission denied" "$LOG") >= 1 )) \
  "log line: $(grep -E 'Z error .*cannot set xattr' "$LOG" | tail -1 | sed 's/^[^ ]* //')"

hover_on "$NAME15" || true   # keep the error card alive for C17
hover_on "already.png" || true # keep the already-optimal card alive through C17–C18 (J03b)

# ---------------------------------------------------------------- C17–C18 (J03b): buttons, share

# C17: the button rows — optimised folder card, error card; "Already optimal" keeps
# Restore disabled (a restore attempt must do nothing at all). J03e: every card's row
# starts with Close — the ⓧ, on done, running and error cards alike — and the Open button
# is gone (J03e r2: a click on the card opens the file).
dump_now
index_of_file "$NAME9"
[[ $(card_buttons $INDEX) == "Close|Restore original|Show in Finder|Share" ]]; check C17-buttons-optimised $(( $? == 0 )) \
  "optimised card buttons=$(card_buttons ${INDEX:-none})"
index_of_file "$NAME15"
[[ $(card_buttons $INDEX) == "Close" ]]; check C17-buttons-error $(( $? == 0 )) \
  "error card buttons='$(card_buttons ${INDEX:-none})' (the ⓧ only)"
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

# C18: the Share menu contains exactly AirDrop, Mail, Blip, LocalSend, in this order
dump_now
index_of_file "$NAME9"
"$S/postdebug" "share-menu $INDEX"
wait_for "share-menu $INDEX AirDrop, Mail, Blip, LocalSend" 5
check C18-share-menu $(( $? == 0 )) \
  "share-menu $INDEX -> $(grep -F "share-menu $INDEX " "$LOG" | tail -1 | sed 's/^[^ ]* //')"
MISSING18=$(count_log " not available")
check C18-none-missing $(( MISSING18 == 0 )) "services missing: $MISSING18"

# C28: the share anchor (J03c bug 1, tiny since J03d round 2) — a share from a card anchors
# to an invisible window centred on the stack screen's visible frame, never to the card in
# the corner (the AirDrop picker anchored there hung off the right/bottom screen edges). The
# anchor is a 2×2 pt POINT: macOS dims a share's source window while its picker is up, and the
# old 480×361 pt anchor showed up as a grey rectangle behind the AirDrop picker.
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
   && AW <= 2 && AH <= 2 )) && C28_IN=1
check C28-inside-visible $C28_IN \
  "anchor ${AW:-?}x${AH:-?} at ${AX:-?},${AY:-?} fully inside visible ${AVX:-?},${AVY:-?} ${AVW:-?}x${AVH:-?} (need <= 2x2 pt)"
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
# own app; AirDrop and Mail yield nothing (and nothing returns focus any more — FocusReturn
# went with Quick Look, J03e r2). And nothing may be performed: no "share <service> <path>"
# line may appear.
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
[[ $P32A == *"activate no, anchor key no, yield none"* ]] \
  && [[ $P32M == *"activate no, anchor key no, yield none"* ]] && C32_SYS=1
check C32-system-services $C32_SYS \
  "AirDrop: ${P32A#*Z } | Mail: ${P32M#*Z }"
C32_HAND=0
[[ $P32B == *"activate yes, anchor key no, yield to net.blip.macos"* ]] && C32_HAND=1
check C32-hand-off-services $C32_HAND \
  "Blip: ${P32B#*Z }"
C32_LS=0
[[ $P32L == *"open with org.localsend.localsendApp"* ]] && C32_LS=1
check C32-localsend-open-with $C32_LS \
  "LocalSend: ${P32L#*Z } (opened as an app, no extension)"
check C32-unknown-service $(( $(count_log "share-plan: unknown service: Nonsense") == 1 )) \
  "$(grep -F 'share-plan: unknown service: Nonsense' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
C32_PERFORMED=$(grep -cE 'Z share (AirDrop|Mail|Blip|LocalSend) ' "$LOG")
check C32-nothing-shared $(( C32_PERFORMED == 0 )) "$C32_PERFORMED share perform line(s) in the log (need 0)"

# C39 (J03e): `share-finish <i> <service> [ok|cancel]` — the REAL delegate path with a FRESH
# service instance: share(with:)'s bookkeeping runs for that service WITHOUT performing
# anything (no UI, no activation), then the card's own sharingService(_:didShareItems:) or
# (_:didFailToShareItems:error:) fires with a newly created NSSharingService — the way macOS
# may hand the delegate a different object than perform() was called on, which is what lost
# the associated ShareTarget and broke the Blip hand-off. Blip cancel must end in the
# hand-off branch; AirDrop/Mail ok in the system branch. LocalSend REFUSES since J02b
# round 2 — it shares nothing any more (its menu item opens the app, see C41) — and the
# ~1 s explicit-activation check skips itself in this debug path, so no other app is ever
# activated by an automated test.
dump_now
index_of_file "$NAME9"
"$S/postdebug" "share-finish $INDEX Blip cancel"
"$S/postdebug" "share-finish $INDEX AirDrop ok"
"$S/postdebug" "share-finish $INDEX Mail ok"
"$S/postdebug" "share-finish $INDEX LocalSend ok"
sleep 0.6
C39_BLIP=$(count_log "share Blip: handed off to net.blip.macos")
C39_AIR=$(count_log "share AirDrop shared")
C39_MAIL=$(count_log "share Mail shared")
check C39-blip-cancel $(( C39_BLIP >= 1 )) \
  "share-finish Blip cancel -> $(grep -F 'share Blip: handed off' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
check C39-system-services $(( C39_AIR >= 1 && C39_MAIL >= 1 )) \
  "AirDrop: $(grep -F 'share AirDrop shared' "$LOG" | tail -1 | sed 's/^[^ ]* //') | Mail: $(grep -F 'share Mail shared' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
C39_LS_REFUSED=$(count_log "share-finish: LocalSend is not a sharing service")
C39_LS_LEFT=$(grep -cE 'Z share LocalSend: (handed off|opened with)' "$LOG")
check C39-localsend-refused $(( C39_LS_REFUSED == 1 && C39_LS_LEFT == 0 )) \
  "share-finish LocalSend: refused ($C39_LS_REFUSED), no extension hand-off/open ($C39_LS_LEFT) — LocalSend goes through its menu item only (C41)"
C39_SKIP=$(count_log "activation check skipped (debug)")
check C39-activation-check-skipped $(( C39_SKIP >= 1 )) \
  "$C39_SKIP 'activation check skipped (debug)' line(s) for Blip (need >= 1)"
C39_ACT=$(grep -cE 'Z share [A-Za-z]+: activated ' "$LOG")
check C39-nothing-activated $(( C39_ACT == 0 )) "$C39_ACT explicit-activation line(s) in the log (need 0)"

# C40 (J03e r2): click opens — a single click on a non-button area of a DONE card opens the
# file with its DEFAULT app (every run passes --debug-dry-open, so this only logs); a real
# in-process mouse down/up at the card's centre (overlay hidden) takes the same hit-test
# path a real click takes. A click on an ERROR card does nothing. (The running-card half of
# C40 runs in run 4; a drag never counts as a click — C25.)
dump_now
index_of_file "$NAME9"
O40A=$(count_log "open $OPT/$NAME9 with default app")
"$S/postdebug" "click $INDEX"
wait_for "open $OPT/$NAME9 with default app" 5
O40B=$(count_log "open $OPT/$NAME9 with default app")
check C40-click-opens $(( O40B == O40A + 1 )) \
  "click on the done card -> $(grep -F "open $OPT/$NAME9 with default app" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
"$S/postdebug" "hover $INDEX off"
sleep 0.2
"$S/postdebug" "click-real $INDEX"
sleep 0.5
O40C=$(count_log "open $OPT/$NAME9 with default app")
SK40=$(grep -c 'click-real skipped' "$LOG")
check C40-real-click-opens $(( O40C == O40B + 1 && SK40 == 0 )) \
  "real mouse down/up at the card's centre (overlay hidden): opens $(( O40C - O40B )) time(s), $SK40 skip(s)"
dump_now
index_of_file "$NAME15"
O40E=$(count_log "open $WATCH/$NAME15 with default app")
"$S/postdebug" "click $INDEX"
sleep 0.6
O40E2=$(count_log "open $WATCH/$NAME15 with default app")
check C40-error-click-nothing $(( O40E2 == O40E )) \
  "click on the error card: $O40E -> $O40E2 open line(s) (need 0 new)"

# C41 (J02b r2): `share-pick <i> LocalSend` runs exactly the Share-menu item's action —
# opening the card's file WITH LocalSend.app. With --debug-dry-open (always on here) that
# only logs "would open" naming the COPY; no real open ever happens in a test, and the
# sharing services are refused (they would show real share UI).
dump_now
index_of_file "$NAME9"
"$S/postdebug" "share-pick $INDEX LocalSend"
wait_for "share LocalSend: would open $OPT/$NAME9 with org.localsend.localsendApp" 5
W41=$?
check C41-localsend-would-open $(( W41 == 0 )) \
  "share-pick LocalSend -> $(grep -F 'share LocalSend: would open' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
"$S/postdebug" "share-pick $INDEX AirDrop"
"$S/postdebug" "share-pick $INDEX Mail"
"$S/postdebug" "share-pick $INDEX Blip"
sleep 0.4
C41_REFUSED=$(grep -c 'share-pick: .* refused' "$LOG")
C41_OPENED=$(count_log "share LocalSend: opened with")
check C41-others-refused $(( C41_REFUSED == 3 && C41_OPENED == 0 )) \
  "AirDrop/Mail/Blip refused ($C41_REFUSED/3), $C41_OPENED real LocalSend open(s) (need 0)"

# C25 (J03e): a drag in ANY direction is the file drag-out — the drag-to-close gesture is
# gone (the ⓧ replaces it), so even a long rightward drag never moves the panel and never
# closes the card; `drag <i> <dx> <steps>` sends real down/dragged/up events through the
# panel's sendEvent and records mode=fileDrag both ways.
dump_now
index_of_file "$NAME9"
read -r B25X B25Y B25W B25H _V _V _V _V <<< "$(card_nums $INDEX)"
N25_BEFORE=$(dump_count)
"$S/postdebug" "drag $INDEX 120 12"
sleep 0.6
dump_now
index_of_file "$NAME9"
read -r R25X R25Y _W _H _V _V _V _V <<< "$(card_nums ${INDEX:-0})"
MODE25A=$(grep -E 'Z drag-debug mode=' "$LOG" | tail -1 | sed -nE 's/.*mode=([a-zA-Z]+).*/\1/p')
[[ $MODE25A == "fileDrag" ]]; MODE25A_OK=$?
check C25-drag-right-out $(( MODE25A_OK == 0 && ${#INDEX} > 0 && R25X == $B25X && R25Y == $B25Y )) \
  "drag 120 12 (mode=$MODE25A): frame $B25X,$B25Y -> ${R25X:-gone},${R25Y:-gone} (no move, still listed)"
"$S/postdebug" "drag $INDEX -60 6"
sleep 0.6
dump_now
index_of_file "$NAME9"
read -r L25X L25Y _W _H _V _V _V _V <<< "$(card_nums ${INDEX:-0})"
MODE25B=$(grep -E 'Z drag-debug mode=' "$LOG" | tail -1 | sed -nE 's/.*mode=([a-zA-Z]+).*/\1/p')
[[ $MODE25B == "fileDrag" ]]; MODE25B_OK=$?
check C25-drag-left-out $(( MODE25B_OK == 0 && ${#INDEX} > 0 && L25X == $B25X && L25Y == $B25Y )) \
  "drag -60 6 (mode=$MODE25B): frame $B25X,$B25Y -> ${L25X:-gone},${L25Y:-gone} (no move, still listed)"
check C25-drag-never-closes $(( $(dump_count) == N25_BEFORE )) \
  "cards $N25_BEFORE -> $(dump_count) after both drags (a drag never closes)"

# C26: error card — only the ⓧ, kind=error, closes through the button's path
dump_now
index_of_file "$NAME15"
C26_KIND=$(card_field $INDEX kind)
C26_BTNS=$(card_buttons $INDEX)
"$S/postdebug" "action $INDEX close"
wait_for "closed $NAME15" 5
sleep 0.3
dump_now
index_of_file "$NAME15"
C26_GONE=1
[[ -z $INDEX ]] && C26_GONE=0
[[ $C26_KIND == error && $C26_BTNS == "Close" ]]; C26_OK=$?
check C26-error-card $(( C26_OK == 0 )) \
  "error card: kind=$C26_KIND buttons='$C26_BTNS' (the ⓧ only)"
check C26-error-close $(( C26_GONE == 0 )) "after action close: index=${INDEX:-none} (gone)"

# close run-3 leftovers so the final four cards are alone on screen
close_file "$NAME9"; close_file "already.png"; close_file "$NAME15"
sleep 0.3

# ---------------------------------------------------------------- snap-final (supervisor QC)
# Four cards, never hovered while they appear, so the first snapshot shows them all at rest
# (each card hides 8 s after it appears — the set builds in ~6 s, snapshot straight after).

fresh_copy "${OTHERS[5]}"; NAMEF=$REPLY
wait_for "optimised $OPT/$NAMEF " 25
sleep 0.3

fresh_copy "$REF"; NAMER=$REPLY
wait_for "optimised $OPT/$NAMER " 25
sleep 0.3
dump_now
index_of_file "$NAMER"
"$S/postdebug" "action $INDEX restore"
wait_for "restored $WATCH/$NAMER to the clipboard" 10
sleep 0.2

cp "$OPT/$NAME9" "$WATCH/already2.png"   # REF-optimised bytes: >= 50 KB, so the watcher takes it
chmod u+w "$WATCH/already2.png"
xattr -d com.lez.litdoc.optimised "$WATCH/already2.png" 2>/dev/null
wait_for "already optimal $OPT/already2.png " 25
sleep 0.2

cp "${OTHERS[1]}" "$WATCH/readonly2.png"
chmod 444 "$WATCH/readonly2.png"
wait_for "error $WATCH/readonly2.png" 25
sleep 0.2

"$S/postdebug" "snapshot $SNAPFINAL2/rest"     # card-0 ≈ 6 s old: everything at rest
"$S/postdebug" "snapshot $SNAPFINAL3/rest"     # J03c round-2 set (3-button row, supervisor QC)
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
# the error card stays plain. J03e r2: the ⓧ first, then the three centred buttons; the
# btncenter helper proves the row is centred on the 196 pt card (SF-centred on the hovered
# optimised card, SF-ALREADY-centred on the greyed-restore one).
"$S/postdebug" "snapshot $SNAPFINAL2/hover"
"$S/postdebug" "snapshot $SNAPFINAL3/hover"   # J03c round-2 set: hovered optimised + Already-optimal
sleep 0.4
dump_now
index_of_file "$NAMEF"; IDXF=$INDEX
centre_check() {  # centre_check <id> <index> — the bright button glyphs' centre ≈ the card's
  local out off                              # horizontal centre (within 3 % of the width)
  out=$("$BTNCENTER" "$SNAPFINAL2/hover/card-$2.png")
  off=$(print -r -- "$out" | sed -nE 's/.* offt=([-0-9.]+)$/\1/p')
  C_C=$(awk -v o="${off:-1}" 'BEGIN { print ((o < 0 ? -o : o) <= 0.03) ? 1 : 0 }')
  check "$1" $C_C "$out -> centre offset ${off:-none} of the width (need <= 0.03)"
}
centre_check SF-centred $IDXF   # the full three-button row; the Already-optimal card's
                                # greyed Restore would not read as bright, so its row is the
                                # same layout check by construction, not by pixels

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

stop_app_checked C-stop

# Run 3's read-only failures are untagged — without this, every later instance's startup
# rescan re-accepts them (failure memory is per-process) and their running cards pollute the
# running-card checks and the memory run below.
rm -f "$WATCH/readonly.png" "$WATCH/readonly2.png"

# ================================================================ run 4 (J03d r2 + J03e): the running card, the ⓧ
# --debug-slow-tools 2 stretches each tool run so the running state is observable.

start_app --debug-slow-tools 2
wait_started 10

# C33: a card exists within 1 s of the cp, is running with only the ⓧ for buttons and the
# ring between 0 and 0.95; sampled again 1 s later the ring is larger; when the optimised
# line appears the SAME card is done at 1.00 with the result status — exactly one card for
# the file.
fresh_copy "$REF"; NAME33=$REPLY
T33A=$EPOCHREALTIME
C33_FOUND=0
for i in {1..12}; do
  "$S/postdebug" dump
  sleep 0.08
  [[ $(card_log_line $NAME33) == *"state=running"* ]] && { C33_FOUND=1; break; }
done
T33B=$EPOCHREALTIME
L33A=$(card_log_line $NAME33)
P33A=$(print -r -- "$L33A" | sed -nE 's/.* progress=([0-9.]+)$/\1/p')
B33A=$(print -r -- "$L33A" | sed -nE 's/.* buttons=(.*) state=.*/\1/p')
[[ $B33A == "Close" ]]; B33OK=$?
C33_T=$(awk -v a="$T33A" -v b="$T33B" 'BEGIN { printf "%.2f", b - a }')
C33_RING=$(awk -v p="${P33A:-1}" 'BEGIN { print (p >= 0 && p <= 0.95) ? 1 : 0 }')
check C33-card-quick $(( C33_FOUND && $(awk -v t="$C33_T" 'BEGIN { print (t <= 1.0) ? 1 : 0 }') )) \
  "running card ${C33_T}s after the cp (need <= 1.00, found=$C33_FOUND)"
check C33-running $(( C33_RING && B33OK == 0 )) \
  "state=running buttons='$B33A' progress=$P33A (need only Close, 0 <= progress <= 0.95)"
sleep 1
"$S/postdebug" dump
sleep 0.15
L33B=$(card_log_line $NAME33)
P33B=$(print -r -- "$L33B" | sed -nE 's/.* progress=([0-9.]+)$/\1/p')
check C33-ring-advances $(( $(awk -v a="${P33A:-0}" -v b="${P33B:-0}" 'BEGIN { print (b > a) ? 1 : 0 }') )) \
  "progress $P33A -> $P33B one second later (ring moves while running)"
wait_for "optimised $OPT/$NAME33 " 30
sleep 0.5
dump_now
index_of_file "$NAME33"
C33_DONE=0
if [[ $(card_field $INDEX state) == done && $(card_field $INDEX progress) == 1.00 \
      && $(card_status $INDEX) == "487 KB → 134 KB (−73 %)" ]]; then C33_DONE=1; fi
check C33-done $C33_DONE \
  "after optimised: state=$(card_field $INDEX state) progress=$(card_field $INDEX progress) status=\"$(card_status $INDEX)\""
check C33-one-card $(( $(print -r -- "$DUMP" | grep -c "file=$NAME33 ") == 1 )) \
  "exactly one card for $NAME33 in the dump (never a second one for the same file)"

# let C33's done card auto-hide so the running pair is alone on screen
sleep 9

# two running cards at different progress → the supervisor's snapshot set
fresh_copy "${OTHERS[1]}"; NAMER1=$REPLY
RUN1_FOUND=0
for i in {1..12}; do
  "$S/postdebug" dump
  sleep 0.08
  [[ $(card_log_line $NAMER1) == *"state=running"* ]] && { RUN1_FOUND=1; break; }
done
sleep 1.5   # its ring advances while …
fresh_copy "${OTHERS[2]}"; NAMER2=$REPLY   # … a second file queues behind it
RUN2_FOUND=0
for i in {1..12}; do
  "$S/postdebug" dump
  sleep 0.08
  [[ $(card_log_line $NAMER2) == *"state=running"* ]] && { RUN2_FOUND=1; break; }
done
dump_now
R1IDX=-1; R2IDX=-1
for i in 0 1 2 3 4; do
  [[ $(card_file $i) == "$NAMER1" ]] && R1IDX=$i
  [[ $(card_file $i) == "$NAMER2" ]] && R2IDX=$i
done
PR1=$(card_field $(( R1IDX >= 0 ? R1IDX : 0 )) progress)
PR2=$(card_field $(( R2IDX >= 0 ? R2IDX : 0 )) progress)
SNAP_RUN=0
if [[ $(card_field $R1IDX state) == running && $(card_field $R2IDX state) == running && $PR1 != $PR2 ]]; then
  SNAP_RUN=1
fi
check SNAP-running $(( RUN1_FOUND && RUN2_FOUND && R1IDX >= 0 && R2IDX >= 0 && SNAP_RUN )) \
  "two running cards: $NAMER1 progress=$PR1, $NAMER2 progress=$PR2 (different progress)"
"$S/postdebug" "snapshot /tmp/cloppy-J03d/snap-final/running"
sleep 0.5
typeset -a RUNPNGS
RUNPNGS=(/tmp/cloppy-J03d/snap-final/running/card-*.png(N))
RUNSNAP_OK=0
if (( ${#RUNPNGS[@]} >= 2 )); then
  RUNSNAP_OK=1
  for f in "${RUNPNGS[@]}"; do (( $(stat -f %z "$f") > 1000 )) || RUNSNAP_OK=0; done
fi
check SNAP-running-pngs $RUNSNAP_OK \
  "${#RUNPNGS[@]} snapshot PNG(s) in /tmp/cloppy-J03d/snap-final/running ($(ls -l /tmp/cloppy-J03d/snap-final/running | tail -n +2 | awk '{print $9, $5}' | tr '\n' ' '))"
wait_for "optimised $OPT/$NAMER1 " 40
wait_for "optimised $OPT/$NAMER2 " 40

# the error card for C38 and the J03e snapshot set: a read-only file fails at the tagging
# step (its own card: running first, then the error face) — hovered at once so it never
# auto-hides while the checks below run
NAMEE_ERR=readonly-j03e.png
cp "$REF" "$WATCH/$NAMEE_ERR"
chmod 444 "$WATCH/$NAMEE_ERR"
wait_for "error $WATCH/$NAMEE_ERR" 40
sleep 0.4
hover_on "$NAMEE_ERR" || true

# ---------------------------------------------------------------- C38 (J03e): the ⓧ close button

# a hovered RUNNING card shows exactly Close, and the ⓧ is really hit-testable at the
# corner: `close-click <i>` sends a real mouse down/up through the panel's sendEvent at the
# button's actual frame (hidden views are not hit-testable, so passing also proves the ⓧ is
# shown on the running face). Closing it does not stop the optimisation, the clipboard still
# gets the result, and no new card appears for it.
fresh_copy "${OTHERS[3]}"; NAME38=$REPLY
RUN38=0
for i in {1..12}; do
  "$S/postdebug" dump
  sleep 0.08
  [[ $(card_log_line $NAME38) == *"state=running"* ]] && { RUN38=1; break; }
done
dump_now
index_of_file "$NAME38"
"$S/postdebug" "hover $INDEX on"
dump_now
index_of_file "$NAME38"
B38=$(card_buttons $INDEX)
[[ $RUN38 == 1 && $B38 == "Close" ]]; B38OK=$?
check C38-running-button $(( B38OK == 0 )) \
  "hovered running card buttons='$B38' (need Close only)"

# C40's running half: a click on a RUNNING card does nothing (nothing to open yet)
O40R=$(count_log "open $WATCH/$NAME38 with default app")
"$S/postdebug" "click $INDEX"
sleep 0.6
O40R2=$(count_log "open $WATCH/$NAME38 with default app")
check C40-running-click-nothing $(( O40R2 == O40R )) \
  "click on the running card: $O40R -> $O40R2 open line(s) (need 0 new)"

"$S/postdebug" "close-click $INDEX"
wait_for "close-click frame=" 5
FRAME38=$(grep -E 'Z close-click frame=' "$LOG" | tail -1 \
  | sed -nE 's/.*close-click frame=([-0-9]+),([-0-9]+),([-0-9]+),([-0-9]+).*/\1,\2,\3,\4/p')
[[ $FRAME38 == "8,122,18,18" ]]; F38OK=$?
check C38-button-frame $(( F38OK == 0 )) \
  "ⓧ frame in the card: $FRAME38 (top-left corner, 8 pt inset, ~18 pt)"
wait_for "closed $NAME38" 5
sleep 0.3
dump_now
index_of_file "$NAME38"
check C38-close-click $(( ${#INDEX} == 0 )) \
  "a real click at the ⓧ's frame closed the running card (index=${INDEX:-none})"
wait_for "optimised $OPT/$NAME38 " 60
sleep 0.8
PB38=$(pbfield "$("$PB" "$PBNAME")" item0-png-sha256)
[[ $PB38 == $(sha "$OPT/$NAME38") ]]; PB38_OK=$?
dump_now
index_of_file "$NAME38"
check C38-optimisation-finished $(( $(count_log "optimised $OPT/$NAME38 ") == 1 )) \
  "the optimisation still finished: $(count_log "optimised $OPT/$NAME38 ") optimised line(s) (need 1)"
check C38-pasteboard $(( PB38_OK == 0 )) "test pasteboard holds the result (sha ${PB38:0:12}... == copy's sha)"
check C38-no-new-card $(( ${#INDEX} == 0 )) "no card for $NAME38 after the result (index=${INDEX:-none})"

# a hovered DONE card: the full row with Close first, `action <i> close` removes it at once
fresh_copy "$REF"; NAME38B=$REPLY
wait_for "optimised $OPT/$NAME38B " 30
sleep 0.5
hover_on "$NAME38B" || true
dump_now
index_of_file "$NAME38B"
B38B=$(card_buttons $INDEX)
[[ $B38B == "Close|Restore original|Show in Finder|Share" ]]; B38BOK=$?
check C38-done-button $(( B38BOK == 0 )) \
  "hovered done card buttons='$B38B' (Close first)"
N38B=$(dump_count)
"$S/postdebug" "action $INDEX close"
wait_for "closed $NAME38B" 5
sleep 0.3
dump_now
index_of_file "$NAME38B"
check C38-action-close $(( ${#INDEX} == 0 && $(dump_count) == N38B - 1 )) \
  "action close: cards $N38B -> $(dump_count), $NAME38B gone at once (index=${INDEX:-none})"

# the error card: Close only — the same removal path closes it
dump_now
index_of_file "$NAMEE_ERR"
B38E=$(card_buttons $INDEX)
[[ $B38E == "Close" ]]; B38EOK=$?
check C38-error-button $(( B38EOK == 0 )) \
  "hovered error card buttons='$B38E' (the ⓧ only)"

# ---------------------------------------------------------------- snap-final (J03e): the ⓧ
# a hovered done card, a hovered running card and a hovered error card together, so the
# supervisor can check the ⓧ on light and dark faces (the error card is dark, the running
# card dimmed, the done card shows it over the hover veil).
fresh_copy "${OTHERS[4]}"; NAMEE1=$REPLY
E1_FOUND=0
for i in {1..12}; do
  "$S/postdebug" dump
  sleep 0.08
  [[ $(card_log_line $NAMEE1) == *"state=running"* ]] && { E1_FOUND=1; break; }
done
fresh_copy "${OTHERS[5]}"; NAMEE2=$REPLY
E2_FOUND=0
for i in {1..12}; do
  "$S/postdebug" dump
  sleep 0.08
  [[ $(card_log_line $NAMEE2) == *"state=running"* ]] && { E2_FOUND=1; break; }
done
wait_for "optimised $OPT/$NAMEE1 " 40   # E1 done while E2 still optimises
hover_on "$NAMEE1" || true
dump_now
index_of_file "$NAMEE2"
"$S/postdebug" "hover $INDEX on"
dump_now
index_of_file "$NAMEE1"; IDX_E1=$INDEX
index_of_file "$NAMEE2"; IDX_E2=$INDEX
index_of_file "$NAMEE_ERR"; IDX_EE=$INDEX
ST_E1=$(card_field $IDX_E1 state); ST_E2=$(card_field $IDX_E2 state); KINDEE=$(card_field $IDX_EE kind)
[[ $E1_FOUND == 1 && $E2_FOUND == 1 && $ST_E1 == done && $ST_E2 == running && $KINDEE == error ]]; STATES_OK=$?
check SNAPJ3e-states $(( STATES_OK == 0 )) \
  "hovered set: $NAMEE1 $ST_E1, $NAMEE2 $ST_E2, $NAMEE_ERR kind=$KINDEE"
"$S/postdebug" "snapshot $SNAPFINALE/hover"
sleep 0.6
typeset -a EPNGS
EPNGS=("$SNAPFINALE"/hover/card-*.png(N))
ESNAP_OK=0
if (( ${#EPNGS[@]} == 3 )); then
  ESNAP_OK=1
  for f in "${EPNGS[@]}"; do (( $(stat -f %z "$f") > 1000 )) || ESNAP_OK=0; done
fi
check SNAPJ3e-pngs $ESNAP_OK \
  "${#EPNGS[@]} snapshot PNG(s) in $SNAPFINALE/hover ($(ls -l "$SNAPFINALE/hover" | tail -n +2 | awk '{print $9, $5}' | tr '\n' ' '))"
wait_for "optimised $OPT/$NAMEE2 " 40
stop_app_checked E-stop
rm -f "$WATCH/$NAMEE_ERR"   # untagged failure — keep later runs' rescans clean

# ================================================================ run 5 (J03d r2): no auto-hide while running

start_app --debug-slow-tools 10
wait_started 10
fresh_copy "$REF"; NAME35=$REPLY
C35_SEEN=0
for i in {1..12}; do
  "$S/postdebug" dump
  sleep 0.08
  [[ $(card_log_line $NAME35) == *"state=running"* ]] && { C35_SEEN=1; break; }
done
sleep 9   # well past the 8 s auto-hide — a running card must not hide
dump_now
index_of_file "$NAME35"
C35_RUN=0
[[ $(card_field ${INDEX:-0} state) == running ]] && C35_RUN=1
check C35-still-running $(( C35_SEEN && ${#INDEX} > 0 && C35_RUN )) \
  "after 9 s running: index=${INDEX:-none} state=$(card_field ${INDEX:-0} state) hidesIn=$(card_field ${INDEX:-0} hidesIn)"
wait_for "optimised $OPT/$NAME35 " 90   # 10 s of sleep per tool + the real runs
sleep 7
dump_now
index_of_file "$NAME35"
C35_AT7=$(( ${#INDEX} > 0 ))
sleep 2.5
dump_now
index_of_file "$NAME35"
check C35-hides-after-result $(( C35_AT7 && ${#INDEX} == 0 )) \
  "hides 8 s after the result: listed at +7 s=$C35_AT7, gone at +9.5 s=${#INDEX} (need gone)"
stop_app_checked F-stop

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
wait_started 10
for i in {1..30}; do
  fresh_copy "$REF"
  wait_for "optimised $OPT/$REPLY " 25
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
# Only the instances THIS test started need to be gone — never a blanket kill (J03d r2:
# round 1's setup kill once took down the user's own live LitDoc demo). Other instances are
# left alone.
C14_LEFT=0; C14_LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    C14_LEFT=$(( C14_LEFT + 1 ))
    C14_LEFT_DETAIL="$C14_LEFT_DETAIL $pid"
  fi
done
check C14-nothing-running $(( C14_LEFT == 0 )) \
  "every instance this test started has exited (still running:${C14_LEFT_DETAIL:- none})"
for pid in ${(f)"$(pgrep -f 'MacOS/LitDoc' 2>/dev/null)"}; do
  print "info: other LitDoc instance $pid left alone"
done
STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
# sandbox_extension_*: the sandboxed test parent's exec bookkeeping, not LitDoc's output
# (see J02's T12; the J16 build symlink trips issue_file_to_process too).
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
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

check Z15-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"

REAL_AGENT_AFTER=$(agent_pid_of "$REAL_LABEL")
if [[ -n $REAL_AGENT_PID ]]; then
  check Z16-real-agent $(( REAL_AGENT_AFTER == REAL_AGENT_PID )) \
    "the real agent com.lez.litdoc still runs pid=$REAL_AGENT_PID (now: ${REAL_AGENT_AFTER:-gone})"
else
  check Z16-real-agent-still-not-running $(( ${#REAL_AGENT_AFTER} == 0 )) \
    "the real agent com.lez.litdoc was not running before and still is not (now: ${REAL_AGENT_AFTER:-running}) — nothing here may start it"
fi
REAL_OLD_AGENT_AFTER=$(agent_pid_of "$REAL_OLD_LABEL")
check Z16-real-old-agent $(( REAL_OLD_AGENT_AFTER == REAL_OLD_AGENT_PID )) \
  "the old agent com.lez.cloppy: ${REAL_OLD_AGENT_PID:-not loaded} → ${REAL_OLD_AGENT_AFTER:-not loaded} (must stay not loaded)"

# ---------------------------------------------------------------- summary

print ""
print "J03: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
