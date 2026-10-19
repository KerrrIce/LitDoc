#!/bin/zsh
# J06 — PDFs on the drop zone + the re-drop skip rule (PLAN.md §5.3, §5.5; brief
# /tmp/cloppy-qc/briefs/J06.md). Scratch folder /tmp/cloppy-J06 only; the named pasteboards
# com.lez.litdoc.test-J06 (results) and com.lez.litdoc.test-J06-drag (the drag source) keep
# everything off the real clipboard and the REAL drag pasteboard. Every instance runs
# --debug-no-drag-monitor and either its own --settings-file under /tmp or command-line mode
# (--watch/--optimized-dir/--pdf-dir), so the REAL settings.json is never touched. The REAL
# LitDoc (LaunchAgent com.lez.litdoc since the 2026-10-19 install) stays untouched: its pid
# is recorded read-only at the start and verified at the end; the retired com.lez.cloppy
# agent must stay unloaded (checked too). The four test PDFs are copied READ-ONLY out of
# ~/Academía into the scratch folder first — the originals' sha256/size/dates are verified
# unchanged at the end. Tests stop only the instances they started (and, in P7, the fake gs it planted).
# Cards really appear on the user's screen while this runs (like J03/J05); nothing is ever
# opened or shared (--debug-dry-open throughout). Drop paths are space-free copies — the
# debug command channel splits on spaces (the manual keeps its CJK name, minus spaces).
# Checks:
#   P1  the four PDFs dropped (drop-sim) → chosen DPI paper 300 (lossless), tng 150,
#       thesis 150, manual 100 (as the research found); savings paper −25±5, thesis −52±5,
#       manual −65±5, tng smaller (number reported); no warning on any line; copies
#       <name>.pdf in the PDF output folder, tagged; the originals' sha/size/birth/mtime/
#       xattr names unchanged and NO marker; running card at once with the ring, done card
#       two lines ("23.3 → 17.3 MB" / "−26 % · 300 dpi"), buttons Close|Show in Finder|Share;
#       Author/Title kept, CreationDate/ModDate blank (PDFKit documentAttributes; Producer:
#       gs ≥10.08 hard-stamps its own — accepted and reported, see PDFCompressor.swift);
#       the LAST copy (manual) ends up on the results pasteboard as a file item (§5.7)
#   P2  --debug-pdf-recipe ebook15: the paper's copy → warning naming pages 9 and 33 (the
#       research's lost figures), the card shows the orange "Check pages 9, 33" line and
#       still the copy; P1's good lines carry no warning
#   P3  an encrypted PDF (pdfmake, user password) → error card, nothing written
#   P4  name clash → "<name> 2.pdf", the first unchanged
#   P5  not smaller → "Already optimal", no copy (a qpdf-9-maximised blank page — the
#       brief's "P1 output with the marker removed" re-compresses 0.1 % smaller, so it is
#       NOT already optimal; this fixture genuinely is, gs makes it larger)
#   P6  own queue: a fake gs (via --tools-dir; real pngquant/oxipng symlinked) sleeping
#       20 s; while it runs, a PNG arriving in the watched folder is optimised within 3 s
#   P7  --gs-timeout 3 with a hanging fake gs → error "gs timed out after 3 s", the fake's
#       pid gone, the next PDF still processed (a second timeout line)
#   P8  zone: drag-moved with a PDF URL → visible; a mixed PNG + PDF drop → both handled,
#       ONE clipboard write with BOTH results in drop order (§5.7, J15 "All results
#       together": PNG item + PDF file item)
#   P9  re-drop: a marked PNG and a marked PDF dropped → two "Already optimised by LitDoc"
#       cards (buttons Close|Show in Finder), nothing new written, two log lines
#   P10 a symlink to a PDF → ignored at the door (lstat regular required, J13), target unchanged
#   P11 PDF and PNG outputs set to different folders (settings pdf-out) → each lands in
#       its own folder
#   C1–C4  the clipboard contract (§5.7, round 2): C1 a screenshot's item has EXACTLY
#       public.png + public.file-url + public.utf8-plain-text + com.lez.litdoc.optimised,
#       naming the published copy, and "marked before copied" is proven by the
#       --debug-commands hook that logs the marker state AT the moment of the write
#       ("clipboard write: marker present …"); C2 the same for a dropped PNG; C3 a PDF
#       drop → file item (file-url + path + marker, NO data types); C4 Restore original →
#       com.lez.litdoc.restored present, the optimised type ABSENT, the ORIGINAL's bytes
#   L1–L4  card legibility without eyes (round 2): over an all-white picture (white PNG
#       fixture, blank white PDF page) the caption band's mean luminance ≤ 0.35, the text
#       lines lie inside the text area (marginok=1, widest ≤ 352 px at 2×) and the PDF
#       status is two lines / warning a third (cardpix counts them)
#   C5  the "Copy results to the clipboard" switch off (settings clipboard off): a PNG
#       drop and a PDF drop still write their copies and cards, but NOTHING lands on the
#       pasteboard (changeCount unchanged, no marker-verify line)
# Snapshots for the supervisor in /tmp/cloppy-J06/snap/: a done PDF card, a PDF card with
# the warning, the re-drop card over a white picture, a PNG card over a white picture, a
# white-page PDF card, the zone with both icons, the Settings window with the checkbox.
# Re-runnable: wipes the scratch folder at the start.

set -u
zmodload zsh/datetime   # EPOCHREALTIME for the latency checks (P1/P6/P8)

ROOT=${0:A:h:h}   # …/tests/J06.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J06
PBNAME=com.lez.litdoc.test-J06
DRAGPB=com.lez.litdoc.test-J06-drag
LOG=$S/litdoc.log
SNAP=$S/snap
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded
QPDF=/opt/homebrew/bin/qpdf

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

post_and_wait() {  # post_and_wait <command> <pattern> [timeout] — count before, post, wait
  local command=$1 pattern=$2 timeout=${3:-10}
  local before; before=$(grep -cF -- "$pattern" "$LOG")
  "$S/postdebug" "$command"
  wait_for_count "$pattern" $(( before + 1 )) "$timeout"
}

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

xattr_names() {  # sorted xattr names, one per line
  xattr -l -- "$1" 2>/dev/null | while IFS= read -r line; do print -r -- "${line%%:*}"; done | sort
}

pbfield() { print -r -- "$1" | sed -n "s/^$2=//p" | head -1 }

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

# ---------------------------------------------------------------- debug-channel helpers

dump_now() {  # posts dump, waits for the zone line, sets DUMP and ZONE (timestamps off)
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
card_file()   { print -r -- "$(card_line $1)" | sed -E 's/^card [0-9]+ kind=[^ ]+ file=(.*) status=.*/\1/' }
card_status() { print -r -- "$(card_line $1)" | sed -nE 's/^.* status="([^"]*)".*/\1/p' }
card_warning() { print -r -- "$(card_line $1)" | sed -nE 's/.* warning="([^"]*)".*/\1/p' }
card_buttons() { print -r -- "$(card_line $1)" | sed -nE 's/.* buttons=(.*) state=.*/\1/p' }
dump_count() { print -r -- "$DUMP" | sed -nE 's/^cards ([0-9]+)$/\1/p' }
card_log_line() { print -r -- "$(grep -E "Z card [0-9]+ kind=[^ ]+ file=$1 " "$LOG" | tail -1)"; }
index_of_file() {  # index_of_file <name> → INDEX (empty when absent)
  INDEX=
  local i
  for i in 0 1 2 3 4; do
    [[ $(card_line $i) == "" ]] && continue
    [[ $(card_file $i) == "$1" ]] && { INDEX=$i; return }
  done
}
zone_field() { print -r -- "$ZONE" | sed -E "s/.* $1=([^ ]+).*/\1/" }

# "… compressed <path> <before> -> <after> bytes (-NN%) dpi=<n>[ warning pages=…]" →
# C_BEFORE/C_AFTER/C_PCT/C_DPI/C_WARN (0/empty when the line does not match).
parse_compressed() {  # parse_compressed <path>
  local line
  line=$(grep -F "compressed $1 " "$LOG" | tail -1 \
         | sed -E 's/.* ([0-9]+) -> ([0-9]+) bytes \(-([0-9]+)%\) dpi=([0-9]+)( warning( pages=(.*))?)?$/\1 \2 \3 \4 \6/')
  C_BEFORE=0; C_AFTER=0; C_PCT=0; C_DPI=0; C_WARN=
  local warn
  [[ -n $line ]] && read -r C_BEFORE C_AFTER C_PCT C_DPI warn <<< "$line"
  [[ -n $warn ]] && C_WARN=$warn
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
STRAGGLERS=$(pgrep -f 'drag-pasteboard com\.lez\.litdoc\.test-J06-drag' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover J06 instance(s) from an earlier run: ${(f)STRAGGLERS}"
  for pid in ${(f)STRAGGLERS}; do kill -TERM $pid 2>/dev/null; done
  sleep 1
fi

rm -rf "$S"
mkdir -p "$S/drop" "$S/watch" "$S/cache" "$S/src" "$SNAP/done" "$SNAP/warning" \
         "$SNAP/skipped" "$SNAP/zone" "$SNAP/png-white" "$SNAP/white-pdf" "$SNAP/settings" \
         "$S/s11/watch"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
for tool in postdebug pbdump pbwrite pdfmake pdfmeta cardpix whitemake; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PB="$S/pbdump"
PBWRITE="$S/pbwrite"
PDFMAKE="$S/pdfmake"
PDFMETA="$S/pdfmeta"
CARDPIX="$S/cardpix"
WHITEMAKE="$S/whitemake"

# The four test PDFs — READ-ONLY copies out of ~/Academía (space-free names; the manual
# keeps its CJK characters). The originals are sha'd now and re-checked at the end.
typeset -a ACAD ACAD_KEYS
ACAD+=("/Users/lez/Academía/paper/manuscript.pdf");                          ACAD_KEYS+=(paper)
ACAD+=("/Users/lez/Academía/TNG.pdf");                                       ACAD_KEYS+=(tng)
ACAD+=("/Users/lez/Academía/Thesis/manuscript.pdf");                         ACAD_KEYS+=(thesis)
ACAD+=("/Users/lez/Academía/graduation/国科大论文格式检测-学生操作手册 2023.pdf"); ACAD_KEYS+=(手册2023)
typeset -a ACAD_SHA ORIG_SHA ORIG_SIZE ORIG_BIRTH ORIG_MTIME ORIG_XATTRS
for i in 0 1 2 3; do
  [[ -f ${ACAD[$(( i + 1 ))]} ]] || { print "FAIL setup — test PDF missing: ${ACAD[$(( i + 1 ))]}"; exit 1 }
  cp -- "${ACAD[$(( i + 1 ))]}" "$S/src/${ACAD_KEYS[$(( i + 1 ))]}.pdf"
  ACAD_SHA+=("$(sha "${ACAD[$(( i + 1 ))]}")")
  ORIG_SHA+=("$(sha "$S/src/${ACAD_KEYS[$(( i + 1 ))]}.pdf")")
  ORIG_SIZE+=("$(stat -f %z "$S/src/${ACAD_KEYS[$(( i + 1 ))]}.pdf")")
  ORIG_BIRTH+=("$(stat -f '%B' "$S/src/${ACAD_KEYS[$(( i + 1 ))]}.pdf")")
  ORIG_MTIME+=("$(stat -f '%m' "$S/src/${ACAD_KEYS[$(( i + 1 ))]}.pdf")")
  ORIG_XATTRS+=("$(xattr_names "$S/src/${ACAD_KEYS[$(( i + 1 ))]}.pdf")")
done
SRC=$S/src

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)
[[ -f $REF ]] || { print "FAIL setup — reference fixture not found: $REF"; exit 1 }
cp -- "$REF" "$S/drop/ref.png"; chmod u+w "$S/drop/ref.png"

# The all-white picture for the L contrast checks (worst case: white text on white).
"$WHITEMAKE" "$S/drop/white.png" 3400 2200
WHITE_SHA=$(sha "$S/drop/white.png")

GENERAL0=$($PB --general-changecount)

# ================================================================ run 1: P1, P8, P9, P10
# Command-line mode: --watch/--optimized-dir given → settings.json is neither read nor
# written; --pdf-dir points the PDF output at its own folder.

PNGOUT=$S/pngout
PDFFOUT=$S/pdfout
start_app --watch "$(realpath "$S/watch")" --optimized-dir "$PNGOUT" --pdf-dir "$PDFFOUT"
wait_started 15 || { check S1 0 "app did not start"; print "J06: $PASS passed, $FAIL failed (aborted)"; exit 1 }
check S1 1 "app started (command-line mode, --pdf-dir $PDFFOUT)"

# ---------------------------------------------------------------- P1 the four PDFs

T1=$EPOCHREALTIME
"$S/postdebug" "drop-sim $SRC/paper.pdf $SRC/tng.pdf $SRC/thesis.pdf $SRC/手册2023.pdf"
P1_RUNNING=0; P1_T=0
for i in {1..12}; do   # the running card appears at once with the ring (§5.3 step 7)
  dump_now
  if [[ $(card_field 0 state) == running && $(card_field 0 kind) == pdf ]]; then
    P1_RUNNING=1; P1_T=$(( EPOCHREALTIME - T1 )); break
  fi
  sleep 0.1
done
check P1-card-at-once $(( P1_RUNNING && $(awk -v t="$P1_T" 'BEGIN { print (t <= 1.5) ? 1 : 0 }') )) \
  "running PDF card after ${P1_T}s (need <= 1.50 s, found=$P1_RUNNING)"

wait_for "dropped 4 file(s)" 5
check P1-dropped-line $(( $? == 0 )) "log line: $(grep -F 'dropped 4 file(s)' "$LOG" | tail -1 | sed 's/^[^ ]* //')"

# DPI choices exactly as the research found (paper 300 → lossless pass, tng 150, thesis
# 150, manual 100); savings within ±5 points of the research (tng: the file changed since,
# only "smaller" is asserted — the number is reported). Cards are checked right after each
# compressed line (they auto-hide 8 s after the result — the queue serialises the four, so
# the first card would be gone by the time the last line lands).
typeset -a WANT_DPI WANT_LO WANT_HI
WANT_DPI=(300 150 150 100); WANT_LO=(20 0 47 60); WANT_HI=(30 100 57 70)
P1_CARDS=1
for i in 0 1 2 3; do
  n=${ACAD_KEYS[$(( i + 1 ))]}
  wait_for "compressed $PDFFOUT/$n.pdf " 120
  parse_compressed "$PDFFOUT/$n.pdf"
  DPI_OK=0; [[ $C_DPI == ${WANT_DPI[$(( i + 1 ))]} ]] && DPI_OK=1
  check "P1-$n-dpi" $DPI_OK "chosen dpi=$C_DPI (need ${WANT_DPI[$(( i + 1 ))]} — as notes/pdf-research.md found)"
  SIZE_OK=0; [[ $C_BEFORE == ${ORIG_SIZE[$(( i + 1 ))]} && $C_AFTER -lt $C_BEFORE ]] && SIZE_OK=1
  check "P1-$n-smaller" $SIZE_OK "$C_BEFORE -> $C_AFTER bytes (original ${ORIG_SIZE[$(( i + 1 ))]})"
  PCT_OK=0
  if [[ $n == tng ]]; then
    [[ $C_AFTER -lt $C_BEFORE ]] && PCT_OK=1   # the file changed since the research
  elif (( C_PCT >= WANT_LO[$(( i + 1 ))] && C_PCT <= WANT_HI[$(( i + 1 ))] )); then
    PCT_OK=1
  fi
  check "P1-$n-saving" $PCT_OK "−$C_PCT % (research: paper −25, thesis −52, manual −65, tng: smaller — file changed since)"
  check "P1-$n-no-warning" $(( ${#C_WARN} == 0 )) "no warning on the line (warn='${C_WARN}')"
  TAG=0; [[ $(xattr -p com.lez.litdoc.optimised "$PDFFOUT/$n.pdf" 2>/dev/null) == true ]] && TAG=1
  check "P1-$n-copy-tagged" $TAG "the copy carries com.lez.litdoc.optimised"
  sleep 0.4; dump_now   # let the result event land, then check THIS card
  index_of_file "$n.pdf"
  CARD_OK=0
  if [[ -n $INDEX ]]; then
    # two lines: "23.3 → 17.3 MB" / "−26 % · 300 dpi" — the dump flattens the newline to " | "
    if [[ $(card_field $INDEX kind) == pdf && $(card_field $INDEX state) == done \
          && $(card_warning $INDEX) == "" \
          && $(card_buttons $INDEX) == "Close|Show in Finder|Share" \
          && $(card_status $INDEX) == *" MB | −"*" % · "*" dpi" ]]; then CARD_OK=1; fi
  fi
  check "P1-$n-card" $CARD_OK \
    "done card: kind=$( [[ -n $INDEX ]] && card_field $INDEX kind ) status=\"$( [[ -n $INDEX ]] && card_status $INDEX )\" buttons=$( [[ -n $INDEX ]] && card_buttons $INDEX )"
  [[ $CARD_OK == 1 ]] || P1_CARDS=0
done
check P1-cards $P1_CARDS "all four PDF cards: kind=pdf, two-line status ('… → … MB | −N % · dpi'), buttons Close|Show in Finder|Share, no warning"
"$S/postdebug" "snapshot $SNAP/done"; sleep 0.6

# L1: the done PDF card over a white page — dark caption band, two text lines, no overflow
L1=$($CARDPIX "$SNAP/done/card-0.png" 110)
L1_BAND=$(print -r -- "$L1" | sed -nE 's/.*band=([0-9.]+).*/\1/p')
L1_LINES=$(print -r -- "$L1" | sed -nE 's/.* lines=([0-9]+).*/\1/p')
L1_OK=0
if (( $(awk -v b="$L1_BAND" 'BEGIN { print (b <= 0.35) ? 1 : 0 }') && L1_LINES == 2 \
      && $(print -r -- "$L1" | grep -q 'marginok=1' && echo 1) )); then L1_OK=1; fi
check L1-done-pdf-contrast $L1_OK "paper card: $L1 (need band ≤ 0.35, 2 lines, marginok=1)"

# the originals: sha, size, birth/mtime, xattr names unchanged, and NO marker
for i in 0 1 2 3; do
  f="$S/src/${ACAD_KEYS[$(( i + 1 ))]}.pdf"
  OK=0
  [[ $(sha "$f") == ${ORIG_SHA[$(( i + 1 ))]} \
     && $(stat -f %z "$f") == ${ORIG_SIZE[$(( i + 1 ))]} \
     && $(stat -f '%B' "$f") == ${ORIG_BIRTH[$(( i + 1 ))]} \
     && $(stat -f '%m' "$f") == ${ORIG_MTIME[$(( i + 1 ))]} \
     && "$(xattr_names "$f")" == "$(print -r -- "${ORIG_XATTRS[$(( i + 1 ))]}")" ]] && OK=1
  NOMARK=1; xattr -p com.lez.litdoc.optimised "$f" >/dev/null 2>&1 && NOMARK=0
  check "P1-${ACAD_KEYS[$(( i + 1 ))]}-original-untouched" $(( OK && NOMARK )) \
    "original: sha/size/birth/mtime/xattrs unchanged ($OK) and no marker ($NOMARK)"
done

# metadata: Author/Title kept, CreationDate/ModDate blank (PDFKit documentAttributes).
# Producer: gs ≥10.08 hard-stamps its own at close (even Clop's bundled gs does — today's
# TNG.pdf) — the gs stamp is accepted and counted, blanks would pass too.
META=$($PDFMETA "$SRC/paper.pdf" "$PDFFOUT/paper.pdf" "$SRC/tng.pdf" "$PDFFOUT/tng.pdf" \
                "$SRC/thesis.pdf" "$PDFFOUT/thesis.pdf" "$SRC/手册2023.pdf" "$PDFFOUT/手册2023.pdf")
meta_field() {  # meta_field <pdfmeta-line> <field> — the field's value, cut at the next tab
  print -r -- "$1" | awk -F'\t' -v key="$2" '{
    for (i = 3; i <= NF; i++) if ($i ~ "^" key "=") { sub("^" key "=", "", $i); print $i; exit }
  }'
}
P1_META_KEPT=1; P1_META_DATES=1; P1_META_PROD_OK=1; P1_PROD_BLANK=0; P1_PROD_STAMP=0
for pair in "paper tng thesis 手册2023"; do
  for n in ${=pair}; do
    O=$(print -r -- "$META" | grep -F "$SRC/$n.pdf")
    C=$(print -r -- "$META" | grep -F "$PDFFOUT/$n.pdf")
    [[ $(meta_field "$O" author) == $(meta_field "$C" author) \
       && $(meta_field "$O" title) == $(meta_field "$C" title) ]] || P1_META_KEPT=0
    CP=$(meta_field "$C" producer)
    if [[ $CP == "-" || $CP == "<empty>" ]]; then
      P1_PROD_BLANK=$(( P1_PROD_BLANK + 1 ))
    elif [[ $CP == "GPL Ghostscript "* ]]; then
      P1_PROD_STAMP=$(( P1_PROD_STAMP + 1 ))
    else
      P1_META_PROD_OK=0
    fi
    [[ $(meta_field "$C" creation) == "-" || $(meta_field "$C" creation) == "<empty>" ]] || P1_META_DATES=0
    [[ $(meta_field "$C" mod) == "-" || $(meta_field "$C" mod) == "<empty>" ]] || P1_META_DATES=0
  done
done
check P1-metadata-kept $P1_META_KEPT "Author/Title kept on all four copies (like Clop)"
check P1-metadata-dates $P1_META_DATES "CreationDate/ModDate blank on all four copies"
check P1-metadata-producer $P1_META_PROD_OK \
  "Producer: $P1_PROD_BLANK blank + $P1_PROD_STAMP gs-stamped of 4 (gs ≥10.08 stamps its own at close — accepted; nothing else)"

# the four done cards were checked per file above; nothing left to assert here

# The four PDFs were dropped AT ONCE → they are ONE batch (§5.7, J15 "All results
# together"): ONE clipboard write with all four copies as file items, in drop order.
sleep 0.8   # the batch write hops to the main thread just after the last result line
PB1=$($PB "$PBNAME")
P1_CLIP=0
[[ $(pbfield "$PB1" items) == 4 \
      && $(pbfield "$PB1" item0-string) == "$PDFFOUT/paper.pdf" \
      && $(pbfield "$PB1" item1-string) == "$PDFFOUT/tng.pdf" \
      && $(pbfield "$PB1" item2-string) == "$PDFFOUT/thesis.pdf" \
      && $(pbfield "$PB1" item3-string) == "$PDFFOUT/手册2023.pdf" \
      && $(pbfield "$PB1" item3-marker) == true ]] && P1_CLIP=1
P1_TYPES=$(print -r -- "$PB1" | sed -n 's/^item0-types=//p')
P1_NOTYPES=0; [[ $P1_TYPES == "com.lez.litdoc.optimised,public.file-url,public.utf8-plain-text" ]] && P1_NOTYPES=1
check P1-clipboard-batch $(( P1_CLIP && P1_NOTYPES )) \
  "ONE write with all four PDF copies as file items, in drop order (types: $P1_TYPES; no data types)"
check P1-batch-line $(( $(count_log "clipboard: 4 results of a 4-file drop") == 1 )) \
  "log: clipboard: 4 results of a 4-file drop (nothing per file)"

# ---------------------------------------------------------------- P8 the zone with a PDF + mixed drop

"$PBWRITE" "$DRAGPB" "file=$SRC/tng.pdf"
post_and_wait drag-moved "zone shown" 5
dump_now
check P8-zone-pdf $(( $(zone_field visible) == 1 )) "drag-moved with a PDF URL → zone visible: $ZONE"
"$S/postdebug" "snapshot $SNAP/zone"; sleep 0.6
"$S/postdebug" drag-up; sleep 0.3

T8=$EPOCHREALTIME
"$S/postdebug" "drop-sim $S/drop/ref.png $SRC/手册2023.pdf"
wait_for "optimised $PNGOUT/ref.png " 30 && wait_for "compressed $PDFFOUT/手册2023 2.pdf " 60
P8_BOTH=$(( $(count_log "optimised $PNGOUT/ref.png ") == 1 && $(count_log "compressed $PDFFOUT/手册2023 2.pdf ") == 1 ))
check P8-mixed-both $P8_BOTH "mixed drop: the PNG optimised into pngout and the PDF compressed into pdfout (clash → ' 2')"
sleep 0.8   # the ONE batch write hops to the main thread just after the last result line
# §5.7 (J15, "All results together"): a mixed 2-file drop → ONE write with BOTH results,
# in drop order — the PNG item (with its data) first, the PDF file item second.
PB8=$($PB "$PBNAME")
P8_PNG_TYPES=$(print -r -- "$PB8" | sed -n 's/^item0-types=//p')
P8_PDF_TYPES=$(print -r -- "$PB8" | sed -n 's/^item1-types=//p')
P8_PB=0
[[ $(pbfield "$PB8" items) == 2 \
   && $(pbfield "$PB8" item0-png-sha256) == $(sha "$PNGOUT/ref.png") \
   && $(pbfield "$PB8" item0-fileurl) == "file://$PNGOUT/ref.png" \
   && $P8_PNG_TYPES == "com.lez.litdoc.optimised,public.file-url,public.png,public.utf8-plain-text" \
   && $(pbfield "$PB8" item1-string) == "$PDFFOUT/手册2023 2.pdf" \
   && $(pbfield "$PB8" item1-marker) == true \
   && $P8_PDF_TYPES == "com.lez.litdoc.optimised,public.file-url,public.utf8-plain-text" ]] && P8_PB=1
check P8-pasteboard-batch $P8_PB \
  "ONE write with both results in drop order: the PNG item, then the PDF file item (types: $P8_PNG_TYPES / $P8_PDF_TYPES)"
check P8-batch-line $(( $(count_log "clipboard: 2 results of a 2-file drop") == 1 )) \
  "log: clipboard: 2 results of a 2-file drop (nothing per file)"

# ---------------------------------------------------------------- P9 re-drop of marked files

cp -- "$PDFFOUT/tng.pdf" "$S/drop/marked.pdf"
cp -- "$S/drop/white.png" "$S/drop/marked.png"   # a marked WHITE picture: the skip card's
xattr -w com.lez.litdoc.optimised true "$S/drop/marked.png"   # scrim gets measured (L3)
PNG_BEFORE=$(ls "$PNGOUT" | wc -l | tr -d ' ')
PDF_BEFORE=$(ls "$PDFFOUT" | wc -l | tr -d ' ')
"$S/postdebug" "drop-sim $S/drop/marked.png $S/drop/marked.pdf"
wait_for_count "skipped $S/drop/marked.png: already optimised by LitDoc" 1 10
wait_for_count "skipped $S/drop/marked.pdf: already optimised by LitDoc" 1 10
check P9-log-lines $(( $(count_log ": already optimised by LitDoc") == 2 )) \
  "two 'skipped <path>: already optimised by LitDoc' lines"
sleep 0.5; dump_now
P9_CARDS=0
if (( $(dump_count) >= 2 )); then
  P9_CARDS=1
  for n in marked.png marked.pdf; do
    index_of_file "$n"
    [[ -n $INDEX ]] || { P9_CARDS=0; continue; }
    [[ $(card_field $INDEX kind) == skipped ]] || P9_CARDS=0
    [[ $(card_status $INDEX) == "Already optimised by LitDoc" ]] || P9_CARDS=0
    [[ $(card_buttons $INDEX) == "Close|Show in Finder" ]] || P9_CARDS=0
  done
fi
check P9-cards $P9_CARDS "two 'Already optimised by LitDoc' cards, buttons Close|Show in Finder"
P9_NOTHING=0
[[ $(ls "$PNGOUT" | wc -l | tr -d ' ') == $PNG_BEFORE && $(ls "$PDFFOUT" | wc -l | tr -d ' ') == $PDF_BEFORE ]] && P9_NOTHING=1
check P9-nothing-written $P9_NOTHING "nothing new written (pngout $PNG_BEFORE files, pdfout $PDF_BEFORE files — unchanged)"
# Both members were skipped → the batch has NO survivor → NO write at all (§5.7, J15):
# the pasteboard still holds P8's two-item write and no new clipboard line was logged.
check P9-no-clipboard-write $(( $(count_log "clipboard: ") == 2 )) \
  "both skipped → no batch write (still 2 'clipboard: ' lines: P1's and P8's; now $(count_log 'clipboard: '))"
"$S/postdebug" "snapshot $SNAP/skipped"; sleep 0.6

# ---------------------------------------------------------------- P10 a symlink to a PDF
# J13 (audit B05): the droppable check requires a REGULAR file (lstat) — a dropped
# symlink is ignored at the door (one log line, no card); the target is untouched.

P10_SHA=$(sha "$SRC/手册2023.pdf")
ln -s "$SRC/手册2023.pdf" "$S/drop/manuallink.pdf"
"$S/postdebug" "drop-sim $S/drop/manuallink.pdf"
wait_for "ignored $S/drop/manuallink.pdf: not a PNG or PDF" 15
check P10-ignored-line $(( $? == 0 )) "ignored line: $(grep -F "ignored $S/drop/manuallink.pdf" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
sleep 0.8; dump_now
index_of_file "manuallink.pdf"
check P10-no-card $(( ${#INDEX} == 0 )) "no card for the dropped symlink (index=${INDEX:-none}, need none)"
P10_SAME=0; [[ $(sha "$SRC/手册2023.pdf") == "$P10_SHA" ]] && P10_SAME=1
check P10-target-unchanged $P10_SAME "the symlink's target is byte-identical"
check P10-nothing-written $(( $(ls "$PDFFOUT" | grep -c '^manuallink') == 0 )) "no manuallink* copy in the PDF output"

# ---------------------------------------------------------------- C1/C4 screenshot + Restore
# §5.7 (r2). The exact item, and the order proof: the --debug-commands hook logs the
# published file's marker state AT the moment of the clipboard write.
cp -- "$REF" "$S/watch/c1.png"; chmod u+w "$S/watch/c1.png"
wait_for "optimised $PNGOUT/c1.png " 30
sleep 0.8   # the pasteboard write hops to the main thread just after the log line
PBC1=$($PB "$PBNAME")
C1_TYPES=$(print -r -- "$PBC1" | sed -n 's/^item0-types=//p')
C1_OK=0
[[ $(pbfield "$PBC1" items) == 1 \
      && $C1_TYPES == "com.lez.litdoc.optimised,public.file-url,public.png,public.utf8-plain-text" \
      && $(pbfield "$PBC1" item0-png-sha256) == $(sha "$PNGOUT/c1.png") \
      && $(pbfield "$PBC1" item0-fileurl) == "file://$PNGOUT/c1.png" \
      && $(pbfield "$PBC1" item0-string) == "$PNGOUT/c1.png" \
      && $(pbfield "$PBC1" item0-marker) == true ]] && C1_OK=1
check C1-screenshot-item $C1_OK "a screenshot's item: exactly png+file-url+path+marker, naming the published copy (types: $C1_TYPES)"
check C1-marked-before-copied $(( $(count_log "clipboard write: marker present on $PNGOUT/c1.png") == 1 )) \
  "the marker was on the copy at the moment of the write: $(grep -F 'clipboard write: marker present on $PNGOUT/c1.png' "$LOG" | tail -1 | sed 's/^[^ ]* //')"

# C4 (before the card auto-hides): Restore original → com.lez.litdoc.restored, NOT the
# optimised marker, and the ORIGINAL's bytes — an explicit action, not an optimised file.
dump_now
index_of_file "c1.png"
C4_CARD=0; [[ -n $INDEX && $(card_buttons $INDEX) == "Close|Restore original|Show in Finder|Share" ]] && C4_CARD=1
if [[ $C4_CARD == 1 ]]; then
  "$S/postdebug" "action $INDEX restore"
  sleep 0.5
  PBC4=$($PB "$PBNAME")
  C4_TYPES=$(print -r -- "$PBC4" | sed -n 's/^item0-types=//p')
  C4_OK=0
  C4_ORIG=$(realpath "$S/watch/c1.png")
  [[ $(pbfield "$PBC4" items) == 1 \
     && $(pbfield "$PBC4" item0-restored) == true \
     && $(pbfield "$PBC4" item0-png-sha256) == $(sha "$S/watch/c1.png") \
     && $(pbfield "$PBC4" item0-string) == "$C4_ORIG" ]] && C4_OK=1
  C4_NOMARK=0; [[ $C4_TYPES != *com.lez.litdoc.optimised* ]] && C4_NOMARK=1
  check C4-restore-item $(( C4_OK && C4_NOMARK )) \
    "Restore original: restored type present, optimised type ABSENT, the original's bytes (types: $C4_TYPES)"
else
  check C4-restore-item 0 "no folder card with a Restore button found for c1.png"
fi

# ---------------------------------------------------------------- C2 a dropped PNG's item
cp -- "$REF" "$S/drop/c2.png"; chmod u+w "$S/drop/c2.png"
"$S/postdebug" "drop-sim $S/drop/c2.png"
wait_for "optimised $PNGOUT/c2.png " 30
sleep 0.8
PBC2=$($PB "$PBNAME")
C2_TYPES=$(print -r -- "$PBC2" | sed -n 's/^item0-types=//p')
C2_OK=0
[[ $(pbfield "$PBC2" items) == 1 \
      && $C2_TYPES == "com.lez.litdoc.optimised,public.file-url,public.png,public.utf8-plain-text" \
      && $(pbfield "$PBC2" item0-png-sha256) == $(sha "$PNGOUT/c2.png") \
      && $(pbfield "$PBC2" item0-fileurl) == "file://$PNGOUT/c2.png" ]] && C2_OK=1
check C2-dropped-png-item $C2_OK "a dropped PNG's item: exactly png+file-url+path+marker (types: $C2_TYPES)"
check C2-marked-before-copied $(( $(count_log "clipboard write: marker present on $PNGOUT/c2.png") == 1 )) \
  "marked before copied for the drop too"

# ---------------------------------------------------------------- C3 a PDF drop's item
"$S/postdebug" "drop-sim $SRC/tng.pdf"   # tng.pdf again → 'tng 2.pdf' (clash)
wait_for "compressed $PDFFOUT/tng 2.pdf " 60
sleep 0.8
PBC3=$($PB "$PBNAME")
C3_TYPES=$(print -r -- "$PBC3" | sed -n 's/^item0-types=//p')
C3_OK=0
[[ $(pbfield "$PBC3" items) == 1 \
      && $C3_TYPES == "com.lez.litdoc.optimised,public.file-url,public.utf8-plain-text" \
      && $(pbfield "$PBC3" item0-marker) == true \
      && $(pbfield "$PBC3" item0-string) == "$PDFFOUT/tng 2.pdf" ]] && C3_OK=1   # the STRING is
# the exact raw path — file URLs percent-encode the space in "tng 2.pdf"
C3_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised "$PDFFOUT/tng 2.pdf" 2>/dev/null) == true ]] && C3_TAG=1
check C3-pdf-file-item $(( C3_OK && C3_TAG )) \
  "a PDF drop's item: file-url+path+marker only, NO data types (types: $C3_TYPES); the copy carries the xattr"
check C3-marked-before-copied $(( $(count_log "clipboard write: marker present on $PDFFOUT/tng 2.pdf") == 1 )) \
  "marked before copied for the PDF file item"

# ---------------------------------------------------------------- L3/L4 white pictures
# L3: the skip card over the all-white picture (marked.png was dropped in P9)
L3=$($CARDPIX "$SNAP/skipped/card-0.png" 110)
L3_BAND=$(print -r -- "$L3" | sed -nE 's/.*band=([0-9.]+).*/\1/p')
L3_OK=0
if (( $(awk -v b="$L3_BAND" 'BEGIN { print (b <= 0.35) ? 1 : 0 }') \
      && $(print -r -- "$L3" | grep -q 'marginok=1' && echo 1) )); then L3_OK=1; fi
check L3-skip-card-contrast $L3_OK "skip card over white: $L3 (need band ≤ 0.35, marginok=1)"

# L4a: a PNG card over the all-white picture
"$S/postdebug" "drop-sim $S/drop/white.png"
wait_for "optimised $PNGOUT/white.png " 30 || wait_for "already optimal $PNGOUT/white.png " 30
sleep 0.5; dump_now
index_of_file "white.png"
L4A_CARD=0; [[ -n $INDEX && $(card_field $INDEX kind) == dropped ]] && L4A_CARD=1
check L4a-white-png-card $L4A_CARD "the white PNG has a dropped card (kind=$( [[ -n $INDEX ]] && card_field $INDEX kind ))"
"$S/postdebug" "snapshot $SNAP/png-white"; sleep 0.6
L4A=$($CARDPIX "$SNAP/png-white/card-$INDEX.png" 110)
L4A_BAND=$(print -r -- "$L4A" | sed -nE 's/.*band=([0-9.]+).*/\1/p')
L4A_OK=0
if (( $(awk -v b="$L4A_BAND" 'BEGIN { print (b <= 0.35) ? 1 : 0 }') \
      && $(print -r -- "$L4A" | grep -q 'marginok=1' && echo 1) )); then L4A_OK=1; fi
check L4a-white-png-contrast $L4A_OK "PNG card over white: $L4A (need band ≤ 0.35, marginok=1)"

# L4b: an "Already optimal" PDF card over a blank white page (its file is the ORIGINAL —
# the picture is the original's first page, white).
"$PDFMAKE" --blank "$S/drop/whitepage.pdf" 2>/dev/null
"$S/postdebug" "drop-sim $S/drop/whitepage.pdf"
wait_for "already optimal $S/drop/whitepage.pdf [pdf]" 30   # grep -F: literal [pdf]
sleep 0.5; dump_now
index_of_file "whitepage.pdf"
L4B_CARD=0
if [[ -n $INDEX ]]; then
  [[ $(card_field $INDEX kind) == pdf && $(card_status $INDEX) == "Already optimal" ]] && L4B_CARD=1
fi
check L4b-white-pdf-card $L4B_CARD "the blank PDF's card: Already optimal (a copy would also be fine for the contrast)"
"$S/postdebug" "snapshot $SNAP/white-pdf"; sleep 0.6
L4B=$($CARDPIX "$SNAP/white-pdf/card-$INDEX.png" 110)
L4B_BAND=$(print -r -- "$L4B" | sed -nE 's/.*band=([0-9.]+).*/\1/p')
L4B_OK=0
if (( $(awk -v b="$L4B_BAND" 'BEGIN { print (b <= 0.35) ? 1 : 0 }') \
      && $(print -r -- "$L4B" | grep -q 'marginok=1' && echo 1) )); then L4B_OK=1; fi
check L4b-white-pdf-contrast $L4B_OK "PDF card over a white page: $L4B (need band ≤ 0.35, marginok=1)"

stop_app_checked A-stop

# ================================================================ run 2: P2, P3, P4, P5 (ebook15 recipe)

PDFFOUT2=$S/pdfout2
start_app --watch "$(realpath "$S/watch")" --optimized-dir "$S/pngout2" --pdf-dir "$PDFFOUT2" \
  --debug-pdf-recipe ebook15
wait_started 15 || { check S2 0 "app did not start (run 2)"; print "J06: $PASS passed, $FAIL failed (aborted)"; exit 1 }

# P2: the known-bad recipe drops the paper's figures on pages 9 and 33
"$S/postdebug" "drop-sim $SRC/paper.pdf"
wait_for "compressed $PDFFOUT2/paper.pdf " 120
parse_compressed "$PDFFOUT2/paper.pdf"
P2_LINE=$(grep -F "compressed $PDFFOUT2/paper.pdf " "$LOG" | tail -1 | sed 's/^[^ ]* //')
P2_WARN=0
if [[ $(grep -cF "compressed $PDFFOUT2/paper.pdf " "$LOG") == 1 \
      && "$P2_LINE" == *" dpi=300 warning pages=9, 33"* ]]; then P2_WARN=1; fi
check P2-warning-pages $P2_WARN \
  "the ebook15 line carries the warning naming pages 9 and 33: $P2_LINE"
sleep 0.5; dump_now
index_of_file "paper.pdf"
P2_CARD=0
if [[ -n $INDEX ]]; then
  if [[ $(card_field $INDEX kind) == pdf && $(card_warning $INDEX) == "Check pages 9, 33" \
        && $(card_status $INDEX) == *" dpi" && -f "$PDFFOUT2/paper.pdf" ]]; then P2_CARD=1; fi
fi
check P2-card $P2_CARD "the card shows the orange 'Check pages 9, 33' line and still the copy (status=\"$( [[ -n $INDEX ]] && card_status $INDEX )\")"
"$S/postdebug" "snapshot $SNAP/warning"; sleep 0.6   # at REST — the hover face would
# hide the warning line (the 8 s auto-hide clock started at the result; the snapshot is
# well inside it)
# L2: the warning card — three text lines (2 status + orange warning), all inside the area
L2=$($CARDPIX "$SNAP/warning/card-0.png" 110)
L2_BAND=$(print -r -- "$L2" | sed -nE 's/.*band=([0-9.]+).*/\1/p')
L2_LINES=$(print -r -- "$L2" | sed -nE 's/.* lines=([0-9]+).*/\1/p')
L2_OK=0
if (( $(awk -v b="$L2_BAND" 'BEGIN { print (b <= 0.35) ? 1 : 0 }') && L2_LINES == 3 \
      && $(print -r -- "$L2" | grep -q 'marginok=1' && echo 1) )); then L2_OK=1; fi
check L2-warning-contrast $L2_OK "warning card: $L2 (need band ≤ 0.35, 3 lines, marginok=1)"

# P3: an encrypted PDF → error card, nothing written
"$PDFMAKE" "$S/drop/enc.pdf" --password userpw 2>/dev/null
P3_BEFORE=$(ls "$PDFFOUT2" | wc -l | tr -d ' ')
"$S/postdebug" "drop-sim $S/drop/enc.pdf"
wait_for "error $S/drop/enc.pdf: encrypted PDF — not compressed" 15
check P3-error-line $(( $? == 0 )) "error line: $(grep -F "error $S/drop/enc.pdf" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
sleep 0.4; dump_now
index_of_file "enc.pdf"
P3_CARD=0; [[ -n $INDEX && $(card_field $INDEX kind) == error \
             && $(card_status $INDEX) == "encrypted PDF — not compressed" ]] && P3_CARD=1
check P3-error-card $P3_CARD "error card 'encrypted PDF — not compressed'"
check P3-nothing-written $(( $(ls "$PDFFOUT2" | wc -l | tr -d ' ') == P3_BEFORE )) \
  "nothing written ($P3_BEFORE files in the PDF output, unchanged)"

# P4: name clash → "<name> 2.pdf", the first unchanged
"$S/postdebug" "drop-sim $SRC/thesis.pdf"
wait_for "compressed $PDFFOUT2/thesis.pdf " 90
P4_FIRST=$(sha "$PDFFOUT2/thesis.pdf")
"$S/postdebug" "drop-sim $SRC/thesis.pdf"
wait_for "compressed $PDFFOUT2/thesis 2.pdf " 90
P4_NAME=0; [[ -f "$PDFFOUT2/thesis 2.pdf" ]] && P4_NAME=1
check P4-clash-name $P4_NAME "second drop → $(ls "$PDFFOUT2" | grep '^thesis' | tr '\n' ' ')"
P4_SAME=0; [[ $(sha "$PDFFOUT2/thesis.pdf") == "$P4_FIRST" ]] && P4_SAME=1
check P4-first-unchanged $P4_SAME "the first copy is unchanged"
P4_BOTH=0
[[ $(xattr -p com.lez.litdoc.optimised "$PDFFOUT2/thesis.pdf" 2>/dev/null) == true \
   && $(xattr -p com.lez.litdoc.optimised "$PDFFOUT2/thesis 2.pdf" 2>/dev/null) == true ]] && P4_BOTH=1
check P4-both-tagged $P4_BOTH "both copies tagged"

# P5: not smaller → "Already optimal", no copy
"$PDFMAKE" --blank "$S/drop/blank.pdf" 2>/dev/null
"$QPDF" --recompress-flate --compression-level=9 --object-streams=generate \
  "$S/drop/blank.pdf" "$S/drop/blank-q9.pdf"
P5_BEFORE=$(ls "$PDFFOUT2" | wc -l | tr -d ' ')
"$S/postdebug" "drop-sim $S/drop/blank-q9.pdf"
wait_for "already optimal $S/drop/blank-q9.pdf [pdf]" 30
check P5-already-optimal $(( $? == 0 && $(count_log "already optimal $S/drop/blank-q9.pdf [pdf]") == 1 )) \
  "'already optimal <original> [pdf]' logged once"
sleep 0.4; dump_now
index_of_file "blank-q9.pdf"
P5_CARD=0
if [[ -n $INDEX ]]; then
  [[ $(card_field $INDEX kind) == pdf && $(card_status $INDEX) == "Already optimal" ]] && P5_CARD=1
fi
check P5-card $P5_CARD "card 'Already optimal', the card's file is the original"
check P5-no-copy $(( $(ls "$PDFFOUT2" | wc -l | tr -d ' ') == P5_BEFORE )) \
  "no copy written ($P5_BEFORE files, unchanged)"

stop_app_checked B-stop

# ================================================================ run 3: P6 own queue (slow fake gs)

TOOLS6=$S/tools6
mkdir -p "$TOOLS6"
ln -sf /opt/homebrew/bin/pngquant "$TOOLS6/pngquant"
ln -sf /opt/homebrew/bin/oxipng "$TOOLS6/oxipng"
cat > "$TOOLS6/gs" <<'FAKE'
#!/bin/zsh
# J06 P6: a fake gs that occupies the PDF queue for 20 s, then fails.
sleep 20
exit 1
FAKE
chmod +x "$TOOLS6/gs"

start_app --watch "$(realpath "$S/watch")" --optimized-dir "$S/pngout6" --pdf-dir "$S/pdfout6" \
  --tools-dir "$TOOLS6"
wait_started 15 || { check S3 0 "app did not start (run 3)"; print "J06: $PASS passed, $FAIL failed (aborted)"; exit 1 }

"$S/postdebug" "drop-sim $SRC/tng.pdf"   # the fake gs holds the PDF queue for 20 s
sleep 1
T6=$EPOCHREALTIME
cp -- "$REF" "$S/watch/arrives.png"
chmod u+w "$S/watch/arrives.png"
P6_OK=0
for i in {1..12}; do   # the PNG must be optimised while gs still runs (fake sleeps 20 s)
  if grep -qF "optimised $S/pngout6/arrives.png " "$LOG"; then P6_OK=1; break; fi
  sleep 0.25
done
P6_T=$(( EPOCHREALTIME - T6 ))
check P6-own-queue $(( P6_OK && $(awk -v t="$P6_T" 'BEGIN { print (t <= 3.0) ? 1 : 0 }') )) \
  "PNG in the watched folder optimised after ${P6_T}s while the fake gs still ran (need <= 3.00 s, found=$P6_OK)"
wait_for "error $SRC/tng.pdf: gs exited 1" 40   # the fake's verdict (~20 s in)
check P6-fake-gs-error $(( $? == 0 )) "the fake gs's exit reached its error card after its 20 s"

stop_app_checked C-stop

# ================================================================ run 4: P7 gs timeout

TOOLS7=$S/tools7
FAKE_PIDFILE=$S/fake-gs.pid
mkdir -p "$TOOLS7"
ln -sf /opt/homebrew/bin/pngquant "$TOOLS7/pngquant"
ln -sf /opt/homebrew/bin/oxipng "$TOOLS7/oxipng"
cat > "$TOOLS7/gs" <<'FAKE'
#!/bin/zsh
# J06 P7: a hanging fake gs. Writes its pid (kept by the exec) so the test can verify the
# timeout really terminated and reaped it.
print -r -- $$ > "$FAKE_GS_PIDFILE"
exec /bin/sleep 300
FAKE
chmod +x "$TOOLS7/gs"
export FAKE_GS_PIDFILE=$FAKE_PIDFILE   # the fake inherits it through the app

start_app \
  --watch "$(realpath "$S/watch")" --optimized-dir "$S/pngout7" --pdf-dir "$S/pdfout7" \
  --tools-dir "$TOOLS7" --gs-timeout 3
wait_started 15 || { check S4 0 "app did not start (run 4)"; print "J06: $PASS passed, $FAIL failed (aborted)"; exit 1 }

"$S/postdebug" "drop-sim $SRC/tng.pdf"
wait_for "error $SRC/tng.pdf: gs timed out after 3 s" 30
check P7-timeout-line $(( $? == 0 )) "error line: $(grep -F 'error $SRC/tng.pdf: gs timed out' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
sleep 0.5
FAKE_PID=$(cat "$FAKE_PIDFILE" 2>/dev/null)
P7_GONE=0
[[ -n $FAKE_PID ]] && ! kill -0 $FAKE_PID 2>/dev/null && P7_GONE=1
check P7-fake-gone $P7_GONE "the fake gs (pid ${FAKE_PID:-?}) is terminated and reaped"
# the queue carried on: the next PDF is processed (and times out too)
"$S/postdebug" "drop-sim $SRC/thesis.pdf"
wait_for "error $SRC/thesis.pdf: gs timed out after 3 s" 30
check P7-next-processed $(( $? == 0 )) "the next PDF was processed after the timeout (its own error line logged)"

stop_app_checked D-stop

# ================================================================ run 5: P11 separate output folders (file mode)

W11=$S/s11
SETTINGS=$W11/settings.json
cat > $SETTINGS <<EOF
{
  "pdfOutputFolder" : "$W11/pdfout",
  "monitoredFolders" : [
    "$W11/watch"
  ],
  "pngOutputFolder" : "$W11/bothout",
  "version" : 1
}
EOF
start_app --settings-file "$SETTINGS"
wait_started 15 || { check S5 0 "app did not start (run 5)"; print "J06: $PASS passed, $FAIL failed (aborted)"; exit 1 }
wait_for "Z watching $(realpath "$W11/watch")" 5

# settings pdf-out moves the PDF output; each type then lands in its own folder
"$S/postdebug" "settings pdf-out $W11/pdfnew"
wait_for "settings: PDF output $W11/pdfnew" 5
check P11-pdf-out-line $(( $(count_log "settings: PDF output $W11/pdfnew") == 1 )) "log: settings: PDF output"
cp -- "$REF" "$S/drop/p11.png"; chmod u+w "$S/drop/p11.png"
"$S/postdebug" "drop-sim $S/drop/p11.png $SRC/tng.pdf"
wait_for "optimised $W11/bothout/p11.png " 30
wait_for "compressed $W11/pdfnew/tng.pdf " 60
P11_OK=0
[[ -f "$W11/bothout/p11.png" && -f "$W11/pdfnew/tng.pdf" && ! -e "$W11/pdfout/tng.pdf" ]] && P11_OK=1
check P11-own-folders $P11_OK "PNG → $W11/bothout/p11.png, PDF → $W11/pdfnew/tng.pdf (pdfout untouched)"
P11_TAG=0
[[ $(xattr -p com.lez.litdoc.optimised "$W11/pdfnew/tng.pdf" 2>/dev/null) == true ]] && P11_TAG=1
check P11-pdf-tagged $P11_TAG "the PDF copy in its own folder is tagged"

# ---------------------------------------------------------------- C5 the switch off (§5.6)
# With "Copy results to the clipboard" off, a PNG drop and a PDF drop still write their
# copies and show their cards, but NOTHING lands on the pasteboard (changeCount frozen,
# no marker-verify line — the write is gated before it).
"$S/postdebug" "settings clipboard off"
wait_for "settings: copy to clipboard off" 5
check C5-switch-line $(( $(count_log "settings: copy to clipboard off") == 1 )) "log: settings: copy to clipboard off"
sleep 0.3
C5_CC0=$($PB "$PBNAME" | sed -n 's/^changecount=//p')
C5_VERIFY0=$(count_log "clipboard write: marker present")
cp -- "$REF" "$S/drop/c5.png"; chmod u+w "$S/drop/c5.png"
"$S/postdebug" "drop-sim $S/drop/c5.png $SRC/thesis.pdf"
wait_for "optimised $W11/bothout/c5.png " 30
wait_for "compressed $W11/pdfnew/thesis.pdf " 90
sleep 0.8
C5_CC1=$($PB "$PBNAME" | sed -n 's/^changecount=//p')
C5_VERIFY1=$(count_log "clipboard write: marker present")
C5_FILES=0
[[ -f "$W11/bothout/c5.png" && -f "$W11/pdfnew/thesis.pdf" ]] && C5_FILES=1
sleep 0.3; dump_now
C5_CARDS=0; (( $(dump_count) >= 2 )) && C5_CARDS=1
check C5-nothing-written $(( C5_CC0 == C5_CC1 && C5_VERIFY0 == C5_VERIFY1 )) \
  "off: pasteboard changeCount $C5_CC0 -> $C5_CC1, marker-verify lines $C5_VERIFY0 -> $C5_VERIFY1 (need both unchanged)"
check C5-files-and-cards $(( C5_FILES && C5_CARDS )) \
  "off: the copies still land ($C5_FILES) and the cards still show ($C5_CARDS cards on screen)"

# the Settings window with the checkbox (§5.6) — snapshot for the supervisor
"$S/postdebug" "settings open"
sleep 1
"$S/postdebug" "snapshot $SNAP/settings"
sleep 0.8
C5_SNAP=0; [[ -s "$SNAP/settings/settings.png" && $(stat -f %z "$SNAP/settings/settings.png") -gt 5000 ]] && C5_SNAP=1
check SNAP-settings $C5_SNAP "the Settings window snapshot with the checkbox: $SNAP/settings/settings.png ($(stat -f %z "$SNAP/settings/settings.png" 2>/dev/null) bytes)"
"$S/postdebug" "settings close"

stop_app_checked E-stop

# ---------------------------------------------------------------- hygiene

SNAP_OK=1; SNAP_DETAIL=""
for f in "$SNAP/done/card-0.png" "$SNAP/warning/card-0.png" "$SNAP/skipped/card-0.png" \
         "$SNAP/zone/zone.png" "$SNAP/png-white/card-0.png" "$SNAP/white-pdf/card-0.png" \
         "$SNAP/settings/settings.png"; do
  if [[ ! -f $f || $(stat -f %z "$f" 2>/dev/null) -le 1000 ]]; then
    SNAP_OK=0; SNAP_DETAIL="$SNAP_DETAIL missing:$f"
  fi
done
check SNAP-all $SNAP_OK "snapshots in /tmp/cloppy-J06/snap (done, warning, skipped, zone)${SNAP_DETAIL:+ —$SNAP_DETAIL}"

# ~/Academía untouched: the four originals still match their starting sha256
ACAD_OK=1; ACAD_DETAIL=""
for i in 0 1 2 3; do
  now=$(sha "${ACAD[$(( i + 1 ))]}")
  [[ $now == ${ACAD_SHA[$(( i + 1 ))]} ]] || { ACAD_OK=0; ACAD_DETAIL="$ACAD_DETAIL ${ACAD_KEYS[$(( i + 1 ))]}" }
done
check Z-academia $ACAD_OK "~/Academía originals untouched (sha256${ACAD_DETAIL:+ changed:$ACAD_DETAIL})"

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
print "J06: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0

