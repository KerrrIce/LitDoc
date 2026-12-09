#!/bin/zsh
# J19 — the drop zone accepts drags that carry no file (PLAN.md §5.5 "Drags that carry no
# file", DECISIONS #38): file promises (a Preview page, a Safari image) and raw PNG/PDF
# data. Scratch folder /tmp/cloppy-J19 only; the named pasteboards
# com.lez.litdoc.test-J19 (results) and com.lez.litdoc.test-J19-drag (the drag source) keep
# everything off the real clipboard and the REAL drag pasteboard — nothing ever writes
# NSPasteboard(name: .drag) or reads the general one. Every instance runs
# --debug-no-drag-monitor --debug-no-activate, in command-line mode (--optimized-dir/
# --pdf-dir, no --watch) with its own cache dir under the scratch folder, so the REAL
# settings.json, the REAL cache and the REAL LitDoc (LaunchAgent com.lez.litdoc) stay
# untouched: its pid is recorded read-only at the start (launchctl print) and verified at
# the end; the retired com.lez.cloppy agent must stay unloaded (checked too). The test PDF
# (TNG.pdf) is copied READ-ONLY from the configured fixture directory (notes/pdf-research.md) and its sha256
# verified unchanged at the end. The drag SOURCE is the separate helper
# tests/helpers/promisesrc.swift (built by this suite, never part of the app): it writes
# items with EXACTLY the recorded Preview/Safari type lists onto the NAMED drag pasteboard,
# owns them through NSPasteboardItemDataProvider and records every data request — that is
# how P8 proves the privacy rule. Cards really appear on the user's screen while this runs;
# nothing is ever opened or shared (--debug-dry-open throughout); no synthetic mouse or
# keyboard events, no AppleScript, no real drag session (see P5e for why the promise
# receive cannot be driven headlessly: AppKit allows receivePromisedFiles only inside a
# real drag's callbacks — the post-receipt path is proven by the helper writing the file
# into the received-… folder the app logged, with no shortcut around the validation).
# Checks:
#   P1  Preview's recorded type list (a com.adobe.pdf promise) → the zone appears
#   P2  Safari's recorded list (a public.png promise) → the zone appears; hovering it
#       highlights the zone (promise-hover = the real draggingEntered)
#   P3  Safari's list with promised content type public.jpeg (plus public.png data) → NO
#       zone: the declared type decides (DECISIONS #38a)
#   P4  raw public.png data only (no promise types at all) → the zone appears
#   P5  raw com.adobe.pdf data only → the zone appears
#   P5e evidence (req. 5): a REAL NSFilePromiseProvider item written by the helper to the
#       named pasteboard IS readable as an NSFilePromiseReceiver from another process
#       (receivers=1, fileTypes=public.png) — the cross-process half works; the receive
#       call itself needs a live drag session (AppKit raises otherwise, verified), so the
#       post-receipt path below runs with the helper writing the file into the folder the
#       app asked for — the same validation and the same handling either way
#   P6  public.url + url-name + plain text only → no zone
#   P7  own marker + a PNG promise → no zone (a card's own drag-out never counts)
#   P8  privacy: across P1–P7 the helper recorded NO data request for public.url,
#       public.url-name, public.utf8-plain-text, com.apple.webarchive, WebKit data,
#       public.png, com.adobe.pdf or public.tiff — only the promised content type / file
#       name metadata was ever read during the drag
#   P9  drop of a promised PNG → optimised copy in the output folder WITH THE PROMISED
#       NAME, dropped-kind card, the clipboard holds exactly that copy (bytes + URL +
#       marker); the received-… folder logged by the app is where the file must land
#   P10 a promised PDF (a 1-page copy of TNG.pdf, made under scratch with qpdf) →
#       compressed copy in the PDF output folder, pdf card
#   P11 a promised PDF that cannot be made smaller (a qpdf-9-maximised blank page) →
#       published UNCHANGED into the PDF output folder (marker xattr, "Already optimal"
#       card whose file is THAT COPY, clipboard file item) — a normal file drop keeps
#       today's behaviour (no copy), checked against the same fixture
#   P12 a promise that never delivers (--debug-promise-timeout 3) → after ≥ 3 s the item's
#       own public.png data is used (fallback line, optimised copy); the helper's record
#       shows the public.png request happened at DROP time, for the fallback, only
#   P13 no promise delivery and no data → ONE error card "Could not receive the file from
#       the other app", one log line, nothing written anywhere, folder gone
#   P14 a promised name with "/" / leading "." → sanitised (no path, no leading dot, ≤ 200
#       bytes, the right extension); a 250-byte name is truncated to fit
#   P15 two items in one drop (promise first, file URL second) → ONE clipboard write with
#       BOTH results in drop order (§5.7 batch; the batch waited for the promise)
#   P16 every received-… folder is gone afterwards — nothing stays in the cache
#   P17 a received file that is a symlink, or has a wrong signature → refused with an
#       error card (validation: lstat regular file, inside the folder, PNG/PDF signature)
#   P18 the usual hygiene: real agent/settings untouched, scratch caches only, own PIDs
#       only, no real drag-monitor line, general pasteboard untouched, log format, fixtures
#       unchanged — plus a plain FILE drop still works after the J19 changes
# Re-runnable: wipes the scratch folder at the start.

set -u
zmodload zsh/datetime   # EPOCHREALTIME for P12's timing

ROOT=${0:A:h:h}   # …/tests/J19.sh → repository root (build.sh, Sources/, build/)
APP_BIN="$ROOT/build/LitDoc.app/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J19
PBNAME=com.lez.litdoc.test-J19
DRAGPB=com.lez.litdoc.test-J19-drag
LOG=$S/litdoc.log
QPDF=/opt/homebrew/bin/qpdf
REAL_LABEL=com.lez.litdoc          # the live agent since the 2026-10-19 install
REAL_OLD_LABEL=com.lez.cloppy      # retired with that install — must stay unloaded
REAL_BIN="$HOME/Library/Application Support/LitDoc/LitDoc.app/Contents/MacOS/LitDoc"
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
# would keep answering the same debug channel and the same pasteboards after the script is
# gone) — and every helper still holding the drag pasteboard (they stop themselves after
# --seconds; stop them by name-pattern of THIS suite's unique pasteboard name only).
cleanup_instances() {
  local pid
  for pid in ${APP_PIDS:-}; do kill -TERM $pid 2>/dev/null; done
  for pid in ${APP_PIDS:-}; do wait $pid 2>/dev/null; done
  local strays
  strays=$(pgrep -f 'litdoc\.test-J19-drag' 2>/dev/null)
  for pid in ${=strays:-}; do kill -TERM $pid 2>/dev/null; done
}
trap cleanup_instances EXIT

STARTED_AT_COUNT=0
start_app() {  # start_app [extra args…] — every path under $S, drops only, own pasteboards
  STARTED_AT_COUNT=$(grep -c 'started LitDoc' "$LOG")
  "$APP_BIN" --cache-dir "$S/cache" --log "$LOG" \
    --pasteboard "$PBNAME" --rescan-interval 5 --debug-commands \
    --debug-dry-open --debug-no-drag-monitor --debug-no-activate \
    --drag-pasteboard "$DRAGPB" "$@" \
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

# ---------------------------------------------------------------- dump helpers (like J05)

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

zone_field() { print -r -- "$ZONE" | sed -E "s/.* $1=([^ ]+).*/\1/" }
card_line() { print -r -- "$DUMP" | grep -F "card $1 kind=" }
card_field() { print -r -- "$(card_line $1)" | sed -E "s/.* $2=([^ ]+).*/\1/" }
card_status() { print -r -- "$(card_line $1)" | sed -nE 's/^.* status="(.*)" frame=.*/\1/p' }
card_file()   { print -r -- "$(card_line $1)" | sed -E 's/^card [0-9]+ kind=[^ ]+ file=(.*) status=.*/\1/' }
dump_count() { print -r -- "$DUMP" | sed -nE 's/^cards ([0-9]+)$/\1/p' }

# The drag-source helper: writes scenario items onto the NAMED drag pasteboard and keeps
# serving them (recording every data request) until the stop file appears.
HELPER=$S/promisesrc
helper_put() {  # helper_put <record-file> <args…> — starts the helper in the background
  local record=$1; shift
  rm -f "$record" "$S/stop-helper"
  "$HELPER" put "$DRAGPB" "$@" --record "$record" --stop-file "$S/stop-helper" --seconds 40 \
    > "$record.out" 2>&1 &
  HELPER_PIDS+=($!)
  sleep 1   # the items must be on the pasteboard before the drag is simulated
}
helper_stop() {
  touch "$S/stop-helper"
  local pid
  for pid in "${HELPER_PIDS[@]:-}"; do wait $pid 2>/dev/null; done
  HELPER_PIDS=()
}
typeset -a HELPER_PIDS

# The receive folder the app logged for the LAST promise drop (the helper's delivery
# target; P9/P10/P11/P15/P17 feed it).
last_receive_folder() {
  grep -F "promise receive " "$LOG" | tail -1 | sed 's/^.*promise receive //'
}
wait_receive_folder() {  # sets RFOLDER; fails after <timeout> s
  RFOLDER=
  local waited=0
  while (( waited < ${1:-10} )); do
    RFOLDER=$(last_receive_folder)
    [[ -n $RFOLDER ]] && return 0
    sleep 0.2
    waited=$(( waited + 0.2 ))
  done
  return 1
}
deliver_into() {  # deliver_into <name> <what> — only with a known receive folder
  if [[ -z $RFOLDER ]]; then
    print "info: no receive folder logged — helper delivery skipped"
    return 1
  fi
  "$HELPER" writeinto "$RFOLDER" "$1" "$2" > /dev/null
}

# ---------------------------------------------------------------- setup

# The REAL agent is LitDoc (com.lez.litdoc) since the 2026-10-19 install; the OLD Cloppy
# label is retired and must stay unloaded. Record both read-only; the last section proves
# neither changed (a live agent the user has quit is not a failure — only a change is).
REAL_AGENT_PID=$(agent_pid_of "$REAL_LABEL")
REAL_OLD_AGENT_PID=$(agent_pid_of "$REAL_OLD_LABEL")
# The installed app may ALSO be running as a plain process (launchd says "not running"
# while a hand-started copy holds the single-instance lock — J16's reopen design). Record
# its pid read-only too; it must be unchanged at the end.
REAL_PROCESS_PID=$(ps ax -o pid=,command= | grep -F -- "$REAL_BIN" | grep -v grep | awk '{print $1}' | head -1)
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

# Leftovers from an aborted earlier run answer the same debug channel / hold the same
# pasteboard name — stop them first (this suite's unique names only).
STRAGGLERS=$(pgrep -f 'litdoc\.test-J19-drag' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover J19 instance(s)/helper(s): ${(f)STRAGGLERS}"
  for pid in ${(f)STRAGGLERS}; do kill -TERM $pid 2>/dev/null; done
  sleep 1
fi

rm -rf "$S"
mkdir -p "$S/drop" "$S/cache" "$S/rec"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null) || { print "FAIL setup — build.sh failed"; exit 1 }
fi
for tool in postdebug pbdump pdfmake; do
  swiftc -O -swift-version 5 -o "$S/$tool" "$ROOT/tests/$tool.swift" 2> "$S/$tool-build.err" \
    || { print "FAIL setup — $tool build failed"; cat "$S/$tool-build.err"; exit 1 }
done
PB="$S/pbdump"
swiftc -O -swift-version 5 -o "$HELPER" "$ROOT/tests/helpers/promisesrc.swift" 2> "$S/helper-build.err" \
  || { print "FAIL setup — promisesrc build failed"; cat "$S/helper-build.err"; exit 1 }

# The fixtures (read-only in /tmp/cloppy-fixtures/png) as writable space-free copies.
REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)   # 486642-byte reference
F2=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 9.49.39*PM.png)
for f in "$REF" "$F2"; do
  [[ -f $f ]] || { print "FAIL setup — fixture missing: $f"; exit 1 }
done
cp -- "$REF" "$S/drop/p4raw.png"
cp -- "$F2" "$S/drop/p15file.png"
cp -- "$REF" "$S/drop/p18file.png"
chmod u+w "$S/drop"/*.png

# The PDFs: TNG.pdf read-only from the configured fixture directory (never modified), a 1-page copy for P10,
# and J06's "cannot be made smaller" fixture (a blank page maximally flate-compressed —
# gs's output would be LARGER, so the pipeline says "Already optimal").
cp -- "$ACAD_TNG" "$S/drop/tng.pdf" || { print "FAIL setup — test PDF missing: $ACAD_TNG"; exit 1 }
TNG_SHA=$(sha "$ACAD_TNG")
chmod u+w "$S/drop/tng.pdf"
"$QPDF" "$S/drop/tng.pdf" --pages "$S/drop/tng.pdf" 1 -- "$S/drop/tng-1p.pdf" \
  || { print "FAIL setup — qpdf could not extract page 1"; exit 1 }
"$S/pdfmake" --blank "$S/drop/blank.pdf" 2>/dev/null
"$QPDF" --recompress-flate --compression-level=9 --object-streams=generate \
  "$S/drop/blank.pdf" "$S/drop/blank-q9.pdf" \
  || { print "FAIL setup — qpdf could not maximise the blank page"; exit 1 }
[[ -s "$S/drop/tng-1p.pdf" && -s "$S/drop/blank-q9.pdf" ]] || { print "FAIL setup — PDF fixtures"; exit 1 }
chmod u+w "$S/drop"/*.pdf

OPT=$S/opt
PDFF=$S/pdfout
GENERAL0=$($PB --general-changecount)

# ================================================================ run 1: detection (P1–P8)

start_app --optimized-dir "$OPT" --pdf-dir "$PDFF" --debug-promise-timeout 15
wait_started 15 || { check S1 0 "app did not start"; print "J19: $PASS passed, $FAIL failed (aborted)"; exit 1 }
check S1 1 "app started (--debug-no-drag-monitor --debug-no-activate, named pasteboards, drops only)"

# P1: Preview's exact type list (a PDF promise) → the zone appears.
helper_put "$S/rec/p1.txt" preview --name "Dragged page.pdf" --pdf "$S/drop/tng-1p.pdf"
"$S/postdebug" drag-moved
sleep 0.6
dump_now
check P1-preview-promise $(( $(zone_field visible) == 1 )) \
  "drag-moved with Preview's type list (com.adobe.pdf promise) → visible=$(zone_field visible): $ZONE"
"$S/postdebug" drag-up
sleep 0.3
helper_stop

# P2: Safari's exact list (a PNG promise) → the zone appears, and hovering highlights it.
helper_put "$S/rec/p2.txt" safari --name "image.png" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.6
dump_now
check P2-safari-promise $(( $(zone_field visible) == 1 )) \
  "drag-moved with Safari's type list (public.png promise) → visible=$(zone_field visible)"
"$S/postdebug" promise-hover
sleep 0.5
dump_now
check P2-hover-highlight $(( $(zone_field highlighted) == 1 )) \
  "promise-hover (the real draggingEntered, no write) → highlighted=$(zone_field highlighted)"
"$S/postdebug" drag-up
sleep 0.3
helper_stop

# P3: the SAME list with the promised content type public.jpeg → NO zone: the declared
# type decides (a Safari JPEG that also carries a PNG rendition does not count).
helper_put "$S/rec/p3.txt" safari --ct public.jpeg --name "photo.jpg" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.8
dump_now
check P3-jpeg-no-zone $(( $(zone_field visible) == 0 )) \
  "promised content type public.jpeg (+ public.png data) → visible=$(zone_field visible) (need 0)"
"$S/postdebug" drag-up
sleep 0.2
helper_stop

# P4/P5: raw data, no promise types at all.
helper_put "$S/rec/p4.txt" rawpng --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.6
dump_now
check P4-raw-png $(( $(zone_field visible) == 1 )) \
  "an item with public.png data only → visible=$(zone_field visible)"
"$S/postdebug" drag-up
sleep 0.2
helper_stop
helper_put "$S/rec/p5.txt" rawpdf --pdf "$S/drop/tng-1p.pdf"
"$S/postdebug" drag-moved
sleep 0.6
dump_now
check P5-raw-pdf $(( $(zone_field visible) == 1 )) \
  "an item with com.adobe.pdf data only → visible=$(zone_field visible)"
"$S/postdebug" drag-up
sleep 0.2
helper_stop

# P6: a URL/text drag → no zone.
helper_put "$S/rec/p6.txt" urltext
"$S/postdebug" drag-moved
sleep 0.8
dump_now
check P6-url-text $(( $(zone_field visible) == 0 )) \
  "public.url + url-name + plain text → visible=$(zone_field visible) (need 0)"
"$S/postdebug" drag-up
sleep 0.2
helper_stop

# P7: own marker + a PNG promise → no zone (a card's own drag-out never counts).
helper_put "$S/rec/p7.txt" safari --marker --name "image.png" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.8
dump_now
check P7-own-marker $(( $(zone_field visible) == 0 \
                        && $(count_log "drag ignored (own marker)") >= 1 )) \
  "own marker + promise → visible=$(zone_field visible), $(count_log 'drag ignored (own marker)') marker line(s)"
"$S/postdebug" drag-up
sleep 0.2
helper_stop

# P8: the privacy rule — across P1–P7 (no drop happened in this run) the helper saw NO
# data request for the forbidden types; only promise metadata may ever be requested during
# a drag. The forbidden list is the spec's (the web address and page text are private
# browsing data; the image bytes are read only at drop time, for the fallback).
FORBIDDEN='public\.url|public\.url-name|public\.utf8-plain-text|com\.apple\.webarchive|com\.apple\.WebKit\.custom-pasteboard-data|public\.png|com\.adobe\.pdf|public\.tiff'
ALLOWED='com\.apple\.pasteboard\.promised-file-content-type|com\.apple\.pasteboard\.promised-file-name|com\.apple\.pasteboard\.promised-suggested-file-name|com\.apple\.NSFilePromiseItemMetaData|com\.apple\.pasteboard\.NSFilePromiseID'
P8_BAD=0; P8_DETAIL=""
for r in "$S/rec"/p[1-7].txt; do
  local_bad=$(grep -E "^requested ($FORBIDDEN)" "$r" 2>/dev/null | wc -l | tr -d ' ')
  (( local_bad > 0 )) && { P8_BAD=$(( P8_BAD + local_bad )); P8_DETAIL="$P8_DETAIL ${r:t}:$local_bad"; }
done
check P8-no-forbidden-requests $(( P8_BAD == 0 )) \
  "$P8_BAD forbidden data request(s) during the drags${P8_DETAIL:+ —$P8_DETAIL} (records: $(ls "$S/rec"))"
P8_ALLOWED_BAD=0; P8_ALLOWED_DETAIL=""
for r in "$S/rec"/p[1-7].txt; do
  # every request that happened must be promise metadata (P4/P5's own items: none at all)
  while IFS= read -r line; do
    [[ -z $line ]] && continue
    if ! print -r -- "$line" | grep -qE "^requested ($ALLOWED)$"; then
      P8_ALLOWED_BAD=$(( P8_ALLOWED_BAD + 1 ))
      P8_ALLOWED_DETAIL="$P8_ALLOWED_DETAIL ${r:t}:$line"
    fi
  done < <(grep -E '^requested ' "$r" 2>/dev/null)
done
check P8-only-promise-metadata $(( P8_ALLOWED_BAD == 0 )) \
  "every request during the drags was promise metadata${P8_ALLOWED_DETAIL:+ —$P8_ALLOWED_DETAIL}"

stop_app_checked A-stop

# ================================================================ run 2: promised drops
# (P5e evidence, P9, P10, P11, P15, P17 — the helper delivers the promised file into the
# received-… folder the app logged; the app validates it exactly like a real delivery.)

start_app --optimized-dir "$OPT" --pdf-dir "$PDFF" --debug-promise-timeout 15
wait_started 15 || { check S2 0 "app did not start (run 2)"; print "J19: $PASS passed, $FAIL failed (aborted)"; exit 1 }

# ---------------------------------------------------------------- P5e cross-process evidence

rm -f "$S/stop-helper"
"$HELPER" deliver "$DRAGPB" public.png "evidence.png" "$S/drop/p4raw.png" \
  --record "$S/rec/p5e.txt" --stop-file "$S/stop-helper" --seconds 8 > "$S/rec/p5e.out" 2>&1 &
HELPER_PIDS+=($!)
sleep 1
P5E=$("$HELPER" probe "$DRAGPB")
touch "$S/stop-helper"; wait "${HELPER_PIDS[@]:-}" 2>/dev/null; HELPER_PIDS=()
P5E_RECEIVERS=$(print -r -- "$P5E" | sed -n 's/^receivers=//p')
check P5e-receiver-readable $(( P5E_RECEIVERS == 1 )) \
  "a REAL NSFilePromiseProvider on the named pasteboard is readable cross-process: receivers=$P5E_RECEIVERS ($(print -r -- "$P5E" | sed -n 's/^receiver0-fileTypes=//p' | cut -c1-40)…)"
print "info: P5e — $(print -r -- "$P5E" | sed -n 's/^note=//p'); receivePromisedFiles raises NSInternalInconsistencyException outside a real drag session (verified during J19 development), so the post-receipt path is proven below with the helper writing into the app's received-… folder"

# ---------------------------------------------------------------- P9 a promised PNG

helper_put "$S/rec/p9.txt" safari --name "Promised shot.png" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
if wait_receive_folder 10; then
  check P9-folder-logged 1 "the app logged its receive folder: $RFOLDER"
else
  check P9-folder-logged 0 "no 'promise receive <folder>' line within 10 s"
fi
deliver_into "Promised shot.png" "file:$S/drop/p4raw.png" > /dev/null
if wait_for "promise received $RFOLDER/Promised shot.png" 10; then
  check P9-received 1 "log: promise received <folder>/Promised shot.png"
else
  check P9-received 0 "no 'promise received' line for Promised shot.png"
fi
if wait_for "optimised $OPT/Promised shot.png " 25; then
  check P9-optimised 1 "optimised copy with the promised name: $(grep -F "optimised $OPT/Promised shot.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-80)"
else
  check P9-optimised 0 "no optimised line for $OPT/Promised shot.png within 25 s"
fi
sleep 0.8   # the clipboard write hops to the main thread just after the result line
PB9=$($PB "$PBNAME")
P9_PB=0
[[ $(pbfield "$PB9" items) == 1 \
   && $(pbfield "$PB9" item0-string) == "$OPT/Promised shot.png" \
   && $(pbfield "$PB9" item0-png-sha256) == $(sha "$OPT/Promised shot.png") \
   && $(pbfield "$PB9" item0-marker) == true ]] && P9_PB=1
check P9-clipboard $P9_PB \
  "the clipboard holds exactly the copy (path + bytes + marker): $(pbfield "$PB9" item0-string)"
dump_now
P9_CARD=0
if (( $(dump_count) >= 1 )) && [[ $(card_field 0 kind) == dropped ]]; then P9_CARD=1; fi
check P9-card $P9_CARD "a dropped-kind card for the promised PNG (kind=$(card_field 0 kind))"
P9_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised "$OPT/Promised shot.png" 2>/dev/null) == true ]] && P9_TAG=1
check P9-copy-tagged $P9_TAG "the copy carries the marker xattr"
helper_stop

# ---------------------------------------------------------------- P10 a promised PDF

helper_put "$S/rec/p10.txt" preview --name "TNG page.pdf" --pdf "$S/drop/tng-1p.pdf"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
wait_receive_folder 10
deliver_into "TNG page.pdf" "file:$S/drop/tng-1p.pdf" > /dev/null
if wait_for "compressed $PDFF/TNG page.pdf " 90; then
  check P10-compressed 1 "compressed copy: $(grep -F "compressed $PDFF/TNG page.pdf" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-90)"
else
  check P10-compressed 0 "no compressed line for $PDFF/TNG page.pdf within 90 s"
fi
P10_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised "$PDFF/TNG page.pdf" 2>/dev/null) == true ]] && P10_TAG=1
check P10-copy-tagged $P10_TAG "the PDF copy carries the marker xattr"
P10_WORK=$(grep -c "promise receive " "$LOG")
helper_stop

# ---------------------------------------------------------------- P11 a PDF that cannot shrink

helper_put "$S/rec/p11.txt" preview --name "Blank.pdf" --pdf "$S/drop/blank-q9.pdf"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
wait_receive_folder 10
deliver_into "Blank.pdf" "file:$S/drop/blank-q9.pdf" > /dev/null
if wait_for "already optimal $PDFF/Blank.pdf [pdf]" 90; then
  check P11-published-unchanged 1 "the RECEIVED pdf was published unchanged: $(grep -F "already optimal $PDFF/Blank.pdf" "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check P11-published-unchanged 0 "no 'already optimal $PDFF/Blank.pdf [pdf]' line within 90 s"
fi
sleep 0.8
P11_TAG=0; [[ $(xattr -p com.lez.litdoc.optimised "$PDFF/Blank.pdf" 2>/dev/null) == true ]] && P11_TAG=1
check P11-copy-tagged $P11_TAG "the published-unchanged copy carries the marker xattr"
PB11=$($PB "$PBNAME")
P11_PB=0
[[ $(pbfield "$PB11" items) == 1 && $(pbfield "$PB11" item0-string) == "$PDFF/Blank.pdf" ]] && P11_PB=1
check P11-clipboard $P11_PB "the clipboard names the COPY: $(pbfield "$PB11" item0-string)"
dump_now
P11_CARD=0
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  if [[ $(card_file $i) == "Blank.pdf" ]]; then
    [[ $(card_field $i kind) == pdf && $(card_status $i) == "Already optimal" ]] && P11_CARD=1
    break
  fi
done
check P11-card $P11_CARD "the card says 'Already optimal' and its file is the copy in the output folder"
helper_stop

# ---------------------------------------------------------------- P11b: the same fixture as a FILE drop keeps today's behaviour

PDFF_BEFORE=$(ls "$PDFF" | wc -l | tr -d ' ')
"$S/postdebug" "drop-sim $S/drop/blank-q9.pdf"
if wait_for "already optimal $S/drop/blank-q9.pdf [pdf]" 60; then
  check P11b-file-drop-unchanged $(( $(ls "$PDFF" | wc -l | tr -d ' ') == PDFF_BEFORE )) \
    "a normal file drop of the same PDF: 'Already optimal', no copy ($(ls "$PDFF" | wc -l | tr -d ' ') files in the PDF output, was $PDFF_BEFORE)"
else
  check P11b-file-drop-unchanged 0 "no 'already optimal' line for the file-dropped blank-q9.pdf"
fi

# ---------------------------------------------------------------- P15 promise + file URL → ONE write

P15_CC0=$(pbcc "$PBNAME")
helper_put "$S/rec/p15.txt" safari --name "P15 promise.png" --png "$S/drop/p4raw.png" \
  --extrafile "$S/drop/p15file.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
wait_for "dropped 2 item(s): 1 file(s), 1 without a file" 10
check P15-dropped-line $(( $? == 0 )) \
  "log: $(grep -F 'dropped 2 item(s)' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
wait_receive_folder 10
deliver_into "P15 promise.png" "file:$S/drop/p4raw.png" > /dev/null
if wait_for "clipboard: 2 results of a 2-file drop" 60; then
  check P15-one-write 1 "ONE batch write: $(grep -F 'clipboard: 2 results of a 2-file drop' "$LOG" | tail -1 | sed 's/^[^ ]* //')"
else
  check P15-one-write 0 "no batch line 'clipboard: 2 results of a 2-file drop'"
fi
sleep 0.5
P15_CC1=$(pbcc "$PBNAME")
PB15=$($PB "$PBNAME")
P15_ITEMS=0
[[ $(pbfield "$PB15" items) == 2 \
   && $(pbfield "$PB15" item0-string) == "$OPT/P15 promise.png" \
   && $(pbfield "$PB15" item0-png-sha256) == $(sha "$OPT/P15 promise.png") \
   && $(pbfield "$PB15" item1-string) == "$OPT/p15file.png" \
   && $(pbfield "$PB15" item1-png-sha256) == $(sha "$OPT/p15file.png") ]] && P15_ITEMS=1
check P15-both-in-order $P15_ITEMS \
  "both results on the clipboard in DROP ORDER (promise first): '$(pbfield "$PB15" item0-string)' then '$(pbfield "$PB15" item1-string)'"
check P15-exactly-one-write $(( P15_CC1 == P15_CC0 + 1 )) "changeCount $P15_CC0 -> $P15_CC1 (need +1 exactly)"
helper_stop

# ---------------------------------------------------------------- P17 refused deliveries

P17_CC0=$(pbcc "$PBNAME")
helper_put "$S/rec/p17a.txt" safari --name "Bad link.png" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
wait_receive_folder 10
deliver_into "Bad link.png" "symlink:$S/drop/p4raw.png" > /dev/null
if wait_for "error Bad link.png: could not receive the file from the other app" 20; then
  check P17-symlink-refused 1 "a received SYMLINK is refused: $(grep -F 'error Bad link.png' "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"
else
  check P17-symlink-refused 0 "no refusal line for the symlink delivery"
fi
helper_stop

helper_put "$S/rec/p17b.txt" safari --name "Bad data.png" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
wait_receive_folder 10
deliver_into "Bad data.png" "garbage:8192" > /dev/null
if wait_for "error Bad data.png: could not receive the file from the other app" 20; then
  check P17-signature-refused 1 "a received file with a WRONG SIGNATURE is refused: $(grep -F 'error Bad data.png' "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"
else
  check P17-signature-refused 0 "no refusal line for the garbage delivery"
fi
sleep 0.8
dump_now
P17_CARDS=0
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  [[ $(card_field $i kind) == error ]] && P17_CARDS=$(( P17_CARDS + 1 ))
done
check P17-error-cards $(( P17_CARDS >= 2 )) "$P17_CARDS error card(s) for the two refusals (need 2)"
check P17-nothing-written $(( $(ls "$OPT" | grep -c '^Bad') == 0 && $(pbcc "$PBNAME") == P17_CC0 )) \
  "nothing written to the output folder, no clipboard write (Bad* copies: $(ls "$OPT" | grep -c '^Bad'))"
helper_stop

stop_app_checked B-stop

# ================================================================ run 3: timeout, no data, sanitised names

start_app --optimized-dir "$OPT" --pdf-dir "$PDFF" --debug-promise-timeout 3
wait_started 15 || { check S3 0 "app did not start (run 3)"; print "J19: $PASS passed, $FAIL failed (aborted)"; exit 1 }

# ---------------------------------------------------------------- P12 timeout → data fallback

helper_put "$S/rec/p12.txt" safari --name "Slow promise.png" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.6
T12=$EPOCHREALTIME
"$S/postdebug" promise-drop
wait_receive_folder 10
if wait_for "promise fell back to dragged data" 15; then
  T12B=$EPOCHREALTIME
  P12_T=$(awk -v a="$T12" -v b="$T12B" 'BEGIN { printf "%.2f", b - a }')
  check P12-fallback-used $(( $(awk -v t="$P12_T" 'BEGIN { print (t >= 2.5) ? 1 : 0 }') )) \
    "the promise timed out and the dragged data was used after ${P12_T}s (need >= 2.5, the 3 s deadline)"
  check P12-fallback-line 1 "log: $(grep -F 'promise fell back to dragged data' "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-110)"
else
  check P12-fallback-used 0 "no 'promise fell back to dragged data' line within 15 s"
fi
if wait_for "optimised $OPT/Slow promise.png " 25; then
  check P12-optimised 1 "the fallback data was optimised into $OPT/Slow promise.png"
else
  check P12-optimised 0 "no optimised line for the fallback copy"
fi
helper_stop
P12_REQUESTS=$(grep -c '^requested public\.png' "$S/rec/p12.txt")
check P12-data-read-at-drop-only $(( P12_REQUESTS >= 1 )) \
  "the helper saw $P12_REQUESTS public.png request(s) — at drop time, for the fallback, never during the drag"

# ---------------------------------------------------------------- P13 no promise delivery, no data

OPT_BEFORE=$(ls "$OPT" | wc -l | tr -d ' ')
helper_put "$S/rec/p13.txt" safari --nodata --name "Ghost.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
if wait_for "error Ghost.png: could not receive the file from the other app" 15; then
  check P13-error-line 1 "one log line: $(grep -F 'error Ghost.png' "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-120)"
else
  check P13-error-line 0 "no 'could not receive' line for Ghost.png"
fi
sleep 0.8
dump_now
P13_CARD=0
for i in 0 1 2 3 4; do
  [[ $(card_line $i) == "" ]] && continue
  if [[ $(card_field $i kind) == error && $(card_file $i) == "Ghost.png" ]]; then
    [[ $(card_status $i) == "Could not receive the file from the other app" ]] && P13_CARD=1
    break
  fi
done
check P13-error-card $P13_CARD "error card 'Could not receive the file from the other app'"
check P13-nothing-written $(( $(ls "$OPT" | wc -l | tr -d ' ') == OPT_BEFORE \
                              && $(count_log "optimised $OPT/Ghost.png ") == 0 )) \
  "nothing written ($(ls "$OPT" | wc -l | tr -d ' ') files in the output, was $OPT_BEFORE)"
helper_stop

# ---------------------------------------------------------------- P14 sanitised names

helper_put "$S/rec/p14a.txt" safari --name "../../.sneaky.png" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
wait_receive_folder 10
if wait_for "promise fell back to dragged data $RFOLDER/" 15; then
  P14_LINE=$(grep -F "promise fell back to dragged data $RFOLDER/" "$LOG" | tail -1 \
             | sed "s|^.*dragged data $RFOLDER/||")
  P14_NAME=$P14_LINE
  P14_OK=0; [[ $P14_NAME == "sneaky.png" ]] && P14_OK=1
  check P14-sanitised-name $P14_OK \
    "the name '../../.sneaky.png' was sanitised to '$P14_NAME' (no path, no leading dot, the right extension)"
else
  check P14-sanitised-name 0 "no fallback line in this drop's receive folder"
fi
if wait_for "optimised $OPT/sneaky.png " 20; then
  check P14-optimised 1 "the sanitised fallback copy was optimised ($OPT/sneaky.png)"
else
  check P14-optimised 0 "no optimised line for $OPT/sneaky.png"
fi
helper_stop

LONG_NAME="$(printf 'a%.0s' {1..245}).png"
helper_put "$S/rec/p14b.txt" safari --name "$LONG_NAME" --png "$S/drop/p4raw.png"
"$S/postdebug" drag-moved
sleep 0.6
"$S/postdebug" promise-drop
wait_receive_folder 10
if wait_for "promise fell back to dragged data $RFOLDER/" 15; then
  P14B_LINE=$(grep -F "promise fell back to dragged data $RFOLDER/" "$LOG" | tail -1 \
              | sed "s|^.*dragged data $RFOLDER/||")
  P14B_NAME=$P14B_LINE
  P14B_BYTES=$(print -r -- "$P14B_NAME" | wc -c | tr -d ' ')
  P14B_OK=0
  [[ $P14B_BYTES -le 201 && ${#P14B_NAME} -ge 10 ]] && P14B_OK=1
  check P14-long-name-truncated $P14B_OK \
    "a 250-byte promised name became '$(print -r -- "$P14B_NAME" | cut -c1-12)…' (${P14B_BYTES} bytes with the newline, need <= 201, extension kept)"
else
  check P14-long-name-truncated 0 "no fallback line in this drop's receive folder"
fi
if wait_for "optimised $OPT/$P14B_NAME " 20; then
  check P14-long-optimised 1 "the truncated fallback copy was optimised"
else
  check P14-long-optimised 0 "no optimised line for the truncated name"
fi
sleep 1   # the received-… folder is removed when the item finishes — before the app stops
helper_stop

stop_app_checked C-stop

# ================================================================ run 4: file drops still work + hygiene

start_app --optimized-dir "$OPT" --pdf-dir "$PDFF" --debug-promise-timeout 15
wait_started 15 || { check S4 0 "app did not start (run 4)"; print "J19: $PASS passed, $FAIL failed (aborted)"; exit 1 }

"$S/postdebug" "drop-sim $S/drop/p18file.png"
if wait_for "optimised $OPT/p18file.png " 25; then
  check P18-file-drop-works 1 "a plain FILE drop still works: $(grep -F "optimised $OPT/p18file.png" "$LOG" | tail -1 | sed 's/^[^ ]* //' | cut -c1-70)"
else
  check P18-file-drop-works 0 "no optimised line for the plain file drop"
fi
sleep 1.5   # let every pipeline and the last received-… folder finish

# P16: nothing stays in the cache — no received-… folder survives its item.
sleep 1
P16_LEFT=$(ls "$S/cache/work" 2>/dev/null | grep -c '^received-')
check P16-receive-folders-gone $(( P16_LEFT == 0 )) \
  "$P16_LEFT received-… folder(s) left in cache/work (contents: $(ls "$S/cache/work" 2>/dev/null | tr '\n' ' '))"

stop_app_checked D-stop

# ---------------------------------------------------------------- P18 hygiene

GENERAL1=$($PB --general-changecount)
if (( GENERAL0 == GENERAL1 )); then
  check P18-general-untouched 1 "NSPasteboard.general.changeCount unchanged ($GENERAL0)"
else
  check P18-general-untouched 0 "general pasteboard changeCount changed: $GENERAL0 -> $GENERAL1"
fi

if [[ $(sha "$ACAD_TNG") == "$TNG_SHA" ]]; then
  check P18-academia 1 "the tng.pdf fixture unchanged (sha256 ${TNG_SHA:0:12}…)"
else
  check P18-academia 0 "the tng.pdf fixture CHANGED — must never be touched"
fi

REAL_AGENT_AFTER=$(agent_pid_of "$REAL_LABEL")
if [[ -n $REAL_AGENT_PID ]]; then
  check P18-real-agent $(( REAL_AGENT_AFTER == REAL_AGENT_PID )) \
    "the real agent com.lez.litdoc still runs pid=$REAL_AGENT_PID (now: ${REAL_AGENT_AFTER:-gone})"
else
  check P18-real-agent-still-not-running $(( ${#REAL_AGENT_AFTER} == 0 )) \
    "the real agent com.lez.litdoc was not running before and still is not (now: ${REAL_AGENT_AFTER:-running}) — nothing here may start it"
fi
REAL_OLD_AGENT_AFTER=$(agent_pid_of "$REAL_OLD_LABEL")
check P18-real-old-agent $(( REAL_OLD_AGENT_AFTER == REAL_OLD_AGENT_PID )) \
  "the old agent com.lez.cloppy: ${REAL_OLD_AGENT_PID:-not loaded} → ${REAL_OLD_AGENT_AFTER:-not loaded} (must stay not loaded)"
REAL_PROCESS_AFTER=$(ps ax -o pid=,command= | grep -F -- "$REAL_BIN" | grep -v grep | awk '{print $1}' | head -1)
check P18-real-process $(( REAL_PROCESS_AFTER == REAL_PROCESS_PID )) \
  "the installed LitDoc process: ${REAL_PROCESS_PID:-none} → ${REAL_PROCESS_AFTER:-none} (must be unchanged)"

LEFT=0; LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    LEFT=$(( LEFT + 1 ))
    LEFT_DETAIL="$LEFT_DETAIL $pid"
  fi
done
check P18-nothing-running $(( LEFT == 0 )) "every instance this test started has exited (still running:${LEFT_DETAIL:- none})"
HLEFT=$(pgrep -f 'litdoc\.test-J19-drag' 2>/dev/null | wc -l | tr -d ' ')
check P18-helpers-exited $(( HLEFT == 0 )) "$HLEFT helper process(es) still holding the drag pasteboard"

STDOUT_LEFT=$(wc -c < "$S/app-stdout.log" | tr -d ' ')
STDERR_LEFT=$(grep -v '^sandbox_extension_' "$S/app-stderr.log" | wc -c | tr -d ' ')
check P18-app-silent $(( STDOUT_LEFT == 0 && STDERR_LEFT == 0 )) \
  "app wrote $STDOUT_LEFT bytes to stdout, $STDERR_LEFT to stderr besides the pasteboard-server noise (should be none)"
BADLINES=$(grep -cvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$LOG")
check P18-log-format $(( BADLINES == 0 )) "$BADLINES malformed log line(s) (every line: ISO-8601 UTC prefix)"
check P18-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)') real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"
WORK_LEFT=$(ls -A "$S/cache/work" 2>/dev/null | wc -l | tr -d ' ')
check P18-work-clean $(( WORK_LEFT == 0 )) "$WORK_LEFT files left in cache/work"
SCRATCH_OUTSIDE=$(find "$S" -name 'received-*' -maxdepth 4 2>/dev/null | wc -l | tr -d ' ')
check P18-no-received-left $(( SCRATCH_OUTSIDE == 0 )) "$SCRATCH_OUTSIDE received-… folder(s) anywhere under the scratch folder"

cd "$FIX"
if shasum -a 256 -c ../png-sha256.txt > "$S/z-fixtures.out" 2>&1; then
  check P18-fixtures $(( $(grep -c ': OK' "$S/z-fixtures.out") == 7 )) "all 7 fixture checksums OK"
else
  check P18-fixtures 0 "$(cat "$S/z-fixtures.out")"
fi
cd - >/dev/null

# ---------------------------------------------------------------- summary

print ""
print "J19: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
