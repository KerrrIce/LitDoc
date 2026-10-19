#!/bin/zsh
# J17 — the rename to LitDoc (PLAN.md §0, brief ~/Customization/cloppy-qc/briefs/J17.md).
# Scratch folder /tmp/cloppy-J17 only; the named pasteboards com.lez.cloppy.test-J17 keep
# everything off the real clipboard (pasteboard names may stay Cloppy-spelled). Every app
# instance runs in command-line mode with its own scratch cache/log, --debug-no-drag-monitor
# and --debug-no-activate. The LIVE install is LitDoc (com.lez.litdoc, …) since the user
# ran the real install on 2026-10-19; the OLD Cloppy paths are retired and mostly gone
# (the log is kept, the app folder emptied): BOTH sets are recorded read-only at the
# start and verified untouched at the end (L9; absent before and absent after counts as
# untouched, and nothing here may create an old path). The migration in install.sh is
# tested ONLY under fake HOMEs with a launchctl shim first on PATH (the J10 pattern) —
# no real launchctl/launchd is ever invoked by this suite. Tests stop only the instances
# they started. Checks:
#   L1  identity: Info.plist (bundle id/name/display name/executable/version/icon file),
#       the LitDoc executable, the codesign identifier, the committed icon assets
#   L2  visible strings: "started LitDoc" line, menu dump ("Quit LitDoc", icon=leaf.fill),
#       the Settings window title ("LitDoc Settings", via the settings dump), a skip card's
#       "Already optimised by LitDoc"
#   L3  markers: outputs carry com.lez.litdoc.optimised (copy AND tagged original); a
#       watched file carrying ONLY the old com.lez.cloppy.optimised marker is skipped; a
#       dropped file with only the old marker → the skip card
#   L4  pasteboard: result items carry the NEW types (no old ones); a drag carrying the
#       OLD optimised type is treated as LitDoc's own (zone stays hidden, "own marker")
#   L5  migration under a fake HOME + launchctl shim: an old Cloppy layout (old plist, old
#       app dir, old settings.json pointing at CloppyBk, old pause.json, fake CloppyBk with
#       3 files, old log) → after install: new layout, settings paths rewritten to LitDocBk,
#       folder moved with its 3 files (old markers kept), old plist/app/cache gone, old log
#       untouched, shim log = bootout com.lez.cloppy … bootstrap com.lez.litdoc
#   L6  running it again changes nothing (idempotent)
#   L7  both CloppyBk and LitDocBk exist → both kept, a note printed, settings still moved
#   L8  --print lists the migration and changes nothing
#   L10 a forced build failure (a swiftc shim first on PATH — build.sh takes swiftc from
#       PATH) → exit non-zero, the fake old layout byte-for-byte untouched, NO bootout of
#       com.lez.cloppy (round 2: nothing old is touched before the build is known good)
#   L11 a plist that fails lint (invalid UTF-8 extra argument) → the same
#   L9  the real paths (old and new) are unchanged after the whole suite
# + hygiene: no real drag-monitor line, every started instance stopped, fixtures unchanged.

set -u

ROOT=${0:A:h:h}   # …/tests/J17.sh → repository root (build.sh, Sources/, install.sh, build/)
APP_BUNDLE="$ROOT/build/LitDoc.app"
APP_BIN="$APP_BUNDLE/Contents/MacOS/LitDoc"
FIX=/tmp/cloppy-fixtures/png
S=/tmp/cloppy-J17
PBNAME=com.lez.cloppy.test-J17
DRAGPB=com.lez.cloppy.drag-J17
LOG=$S/litdoc.log
REAL_OLD_LABEL=com.lez.cloppy
REAL_NEW_LABEL=com.lez.litdoc

PASS=0
FAIL=0
APP_PID=
typeset -a APP_PIDS   # every instance THIS test started
WATCH= OPT=

check() {  # check <id> <ok(0/1)> <detail with numbers>
  if (( $2 )); then
    print "PASS $1 — $3"
    PASS=$(( PASS + 1 ))
  else
    print "FAIL $1 — $3"
    FAIL=$(( FAIL + 1 ))
  fi
}

count_log() { grep -cF -- "$1" "$LOG" }   # 0 when absent (grep prints 0, exit 1 — fine)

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

agent_pid_of() {  # read-only: the pid launchd reports for a label ("" when not loaded)
  launchctl print "gui/$(id -u)/$1" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -1
}

# ---------------------------------------------------------------- L9 setup: the real paths

# The NEW LitDoc paths (live since the user ran the real install on 2026-10-19) and the
# OLD Cloppy ones (retired, mostly gone) are both recorded read-only here; L9 proves
# nothing in this suite touched them — an entry that was absent at the start must still
# be absent ("absent" compares equal) and no old path may be created. ~/Documents entries
# are listed WITHOUT reading file contents (stat only); the logs are checked by their
# HEADs — the live agent may append while this suite runs, and appends must be fine (only
# the existing content must not change).
real_listing() {  # real_listing <dir> — "name:size:sha-of-name-listing" or "absent"
  local dir=$1
  if [[ ! -d $dir ]]; then print -r -- "absent"; return; fi
  ls -la "$dir" 2>/dev/null | awk '{print $1, $5, $9}' | sort | shasum -a 256 | awk '{print $1}'
}
REAL_OLD_PID=$(agent_pid_of "$REAL_OLD_LABEL")
REAL_NEW_PID=$(agent_pid_of "$REAL_NEW_LABEL")
REAL_OLD_SETTINGS="$HOME/Library/Application Support/Cloppy/settings.json"
REAL_NEW_SETTINGS="$HOME/Library/Application Support/LitDoc/settings.json"
REAL_OLD_SETTINGS_SHA=; [[ -f $REAL_OLD_SETTINGS ]] && REAL_OLD_SETTINGS_SHA=$(sha "$REAL_OLD_SETTINGS")
REAL_OLD_BK=$(real_listing "$HOME/Documents/CloppyBk")
REAL_NEW_BK=$(real_listing "$HOME/Documents/LitDocBk")
REAL_OLD_CACHE=$(real_listing "$HOME/Library/Caches/Cloppy")
REAL_NEW_CACHE=$(real_listing "$HOME/Library/Caches/LitDoc")
REAL_OLD_APP=$(real_listing "$HOME/Library/Application Support/Cloppy")
REAL_NEW_APP=$(real_listing "$HOME/Library/Application Support/LitDoc")
REAL_OLD_LOG_SHA=; [[ -f $HOME/Library/Logs/cloppy.log ]] && REAL_OLD_LOG_SHA=$(head -c 512 "$HOME/Library/Logs/cloppy.log" | shasum -a 256 | awk '{print $1}')
REAL_NEW_LOG_SHA=; [[ -f $HOME/Library/Logs/litdoc.log ]] && REAL_NEW_LOG_SHA=$(head -c 512 "$HOME/Library/Logs/litdoc.log" | shasum -a 256 | awk '{print $1}')
if [[ -n $REAL_NEW_PID ]]; then
  print "info: real agent com.lez.litdoc pid=$REAL_NEW_PID (must be unchanged at the end)"
else
  print "info: real agent com.lez.litdoc not running (its state must be unchanged at the end)"
fi
if [[ -n $REAL_OLD_PID ]]; then
  print "info: real old agent com.lez.cloppy pid=$REAL_OLD_PID (must be unchanged at the end)"
else
  print "info: real old agent com.lez.cloppy not loaded (must stay not loaded)"
fi

# ---------------------------------------------------------------- setup

rm -rf "$S"
mkdir -p "$S"
: > "$LOG"
: > "$S/app-stdout.log"
: > "$S/app-stderr.log"

# A previous run aborted mid-flight can leave an instance answering the same debug channel
# on the same scratch paths (it would race this run's instance over the watched folder);
# its unique --pasteboard name identifies it. Stop it — it is ours.
STRAGGLERS=$(pgrep -f 'pasteboard com\.lez\.cloppy\.test-J17' 2>/dev/null)
if [[ -n $STRAGGLERS ]]; then
  print "info: stopping leftover instance(s) from an aborted run: $(print -r -- $STRAGGLERS | tr '\n' ' ')"
  for spid in ${(f)"$(print -r -- $STRAGGLERS)"}; do kill -TERM $spid 2>/dev/null; done
  sleep 1
fi

if [[ ! -x $APP_BIN ]]; then
  (cd "$ROOT" && ./build.sh >/dev/null 2>&1)
fi
for helper in postdebug pbdump pbwrite; do
  swiftc -O -swift-version 5 -o "$S/$helper" "$ROOT/tests/$helper.swift" 2> "$S/$helper-build.err" \
    || { print "FAIL setup — $helper build failed"; cat "$S/$helper-build.err"; exit 1 }
done

REF=$(echo "$FIX"/Screenshot\ 2026-10-07\ at\ 7.55.04*PM.png)
REF2="$FIX/Screenshot 2026-10-08 at 15.16.30.png"
typeset -a FIXTURES
for f in "$FIX"/*.png(N); do
  (( $(stat -f %z "$f") > 50000 )) && FIXTURES+=("$f")
done
check S1 $(( ${#FIXTURES[@]} == 6 )) "${#FIXTURES[@]} fixtures over 50 KB found (need 6)"
FIX_SHA_BEFORE=$(cat "$FIX"/../png-sha256.txt | shasum -a 256 | awk '{print $1}')

# ---------------------------------------------------------------- L1 identity

(cd "$ROOT" && ./build.sh > "$S/build.out" 2> "$S/build.err")
BUILD_RC=$?
check L1-build $(( BUILD_RC == 0 )) "./build.sh exit $BUILD_RC ($(head -1 "$S/build.err" 2>/dev/null))"

PLIST="$APP_BUNDLE/Contents/Info.plist"
B_ID=$(plutil -extract CFBundleIdentifier raw "$PLIST" 2>/dev/null)
B_NAME=$(plutil -extract CFBundleName raw "$PLIST" 2>/dev/null)
B_DISPLAY=$(plutil -extract CFBundleDisplayName raw "$PLIST" 2>/dev/null)
B_EXEC=$(plutil -extract CFBundleExecutable raw "$PLIST" 2>/dev/null)
B_VERSION=$(plutil -extract CFBundleShortVersionString raw "$PLIST" 2>/dev/null)
B_ICON_KEY=$(plutil -extract CFBundleIconFile raw "$PLIST" 2>/dev/null)
B_ICON_FILE=0; [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]] && B_ICON_FILE=1
B_EXE=0; [[ -x $APP_BIN ]] && B_EXE=1
B_SIGN=$(codesign -dvv "$APP_BUNDLE" 2>&1 | sed -nE 's/^Identifier=(.*)$/\1/p' | head -1)
B_ICON_REPO=0; [[ -f "$ROOT/Resources/AppIcon.icns" ]] && B_ICON_REPO=1
B_GEN_REPO=0; [[ -f "$ROOT/design/litdoc-icon.swift" ]] && B_GEN_REPO=1

streq() { [[ $1 == "$2" ]] && print 1 || print 0 }   # string compare -> 0/1 (math-safe)

check L1-plist-id $(streq "$B_ID" com.lez.litdoc) "CFBundleIdentifier=$B_ID (need com.lez.litdoc)"
check L1-plist-name $(( $(streq "$B_NAME" LitDoc) && $(streq "$B_DISPLAY" LitDoc) && $(streq "$B_EXEC" LitDoc) )) \
  "CFBundleName=$B_NAME CFBundleDisplayName=$B_DISPLAY CFBundleExecutable=$B_EXEC (all need LitDoc)"
check L1-version $(streq "$B_VERSION" 0.2.0) "CFBundleShortVersionString=$B_VERSION (need 0.2.0)"
check L1-icon $(( $(streq "$B_ICON_KEY" AppIcon) && B_ICON_FILE == 1 )) \
  "CFBundleIconFile=$B_ICON_KEY; Contents/Resources/AppIcon.icns present=$B_ICON_FILE"
check L1-executable $B_EXE "executable $APP_BIN present=$B_EXE"
check L1-codesign $(streq "$B_SIGN" com.lez.litdoc) "codesign Identifier=$B_SIGN (need com.lez.litdoc)"
check L1-repo-assets $(( B_ICON_REPO && B_GEN_REPO )) \
  "repo assets: Resources/AppIcon.icns=$B_ICON_REPO, design/litdoc-icon.swift=$B_GEN_REPO"

HELP=$("$APP_BIN" --help 2>&1)
check L1-help $(( $(grep -c 'usage: LitDoc' <<< "$HELP") == 1 && $(grep -ci cloppy <<< "$HELP") == 0 )) \
  "--help says LitDoc ($(grep -m1 '^usage:' <<< "$HELP")), no Cloppy in it"

# ---------------------------------------------------------------- one running instance (L2–L4)

WATCH=$S/watch; OPT=$S/opt
mkdir -p "$WATCH" "$OPT"
start_instance() {  # start_instance [extra args…]
  STARTED_BEFORE=$(grep -c 'started LitDoc' "$LOG")
  "$APP_BIN" --watch "$WATCH" --optimized-dir "$OPT" --cache-dir "$S/cache" --log "$LOG" \
    --pasteboard "$PBNAME" --drag-pasteboard "$DRAGPB" --rescan-interval 5 \
    --debug-commands --debug-no-drag-monitor --debug-no-activate \
    "$@" >> "$S/app-stdout.log" 2>> "$S/app-stderr.log" &
  APP_PID=$!
  APP_PIDS+=($APP_PID)
}
stop_instance() {
  if [[ -n $APP_PID ]] && kill -0 $APP_PID 2>/dev/null; then
    kill -TERM $APP_PID
    wait $APP_PID
  fi
  APP_PID=
}

if [[ -x $APP_BIN ]]; then
  start_instance
  wait_for "debug commands enabled" 15
  wait_for "started LitDoc" 5
  check L2-started-line $(( $(grep -c 'started LitDoc' "$LOG") > STARTED_BEFORE )) \
    "the startup log line says LitDoc ($(grep -m1 -o 'started [A-Za-z]*' "$LOG"))"
else
  check L2-started-line 0 "no LitDoc executable — instance not started"
fi

# L2: menu titles + icon via the debug channel
if [[ -n $APP_PID ]] && kill -0 $APP_PID 2>/dev/null; then
  "$S/postdebug" menu >/dev/null 2>&1
  sleep 0.6
  MENU_ICON=$(grep -o 'menu icon=[^ ]*' "$LOG" | tail -1)
  check L2-menu-icon $(streq "$MENU_ICON" "menu icon=leaf.fill") "menu dump icon: '$MENU_ICON' (need leaf.fill)"
  check L2-quit-title $(( $(grep -c 'title="Quit LitDoc"' "$LOG") >= 1 )) \
    "menu item titled \"Quit LitDoc\" ($(grep -o 'title="Quit[^"]*"' "$LOG" | tail -1))"

  # L2: the Settings window title (J17 adds title=… to the settings dump line)
  "$S/postdebug" "menu settings" >/dev/null 2>&1
  wait_for "settings window opened" 5
  "$S/postdebug" settings >/dev/null 2>&1
  sleep 0.6
  SETTINGS_LINE=$(grep 'Z settings mode=' "$LOG" | tail -1)
  L2_TITLE_OK=0
  [[ -n $SETTINGS_LINE ]] && grep -q 'window=1' <<< "$SETTINGS_LINE" \
    && grep -q 'title="LitDoc Settings"' <<< "$SETTINGS_LINE" && L2_TITLE_OK=1
  L2_TITLE_SHOWN="(no settings line)"
  [[ -n $SETTINGS_LINE ]] && L2_TITLE_SHOWN=$(grep -o 'title="[^"]*"' <<< "$SETTINGS_LINE")
  check L2-settings-title $L2_TITLE_OK \
    "settings dump: window=1 + title=\"LitDoc Settings\" ($L2_TITLE_SHOWN)"
  "$S/postdebug" "settings close" >/dev/null 2>&1

  # L2: a skip card's text — a dropped file that already carries the NEW marker
  cp "${FIXTURES[1]}" "$S/skipnew.png"; chmod u+w "$S/skipnew.png"
  xattr -w com.lez.litdoc.optimised true "$S/skipnew.png"
  "$S/postdebug" "drop-sim $S/skipnew.png" >/dev/null 2>&1
  sleep 1.5
  "$S/postdebug" dump >/dev/null 2>&1
  sleep 0.6
  L2_CARD_LINE=$(grep 'Z card .*kind=skipped.*status="Already optimised by LitDoc"' "$LOG" | tail -1)
  L2_CARD_OK=0
  [[ -n $L2_CARD_LINE ]] && L2_CARD_OK=1
  check L2-skip-card $L2_CARD_OK \
    "skip card says \"Already optimised by LitDoc\" ($(grep -o 'status="Already optimised[^"]*"' "$LOG" | tail -1))"
  check L2-skip-log $(( $(count_log "skipped $S/skipnew.png: already optimised by LitDoc") == 1 )) \
    "log line: $(grep -o "skipped $S/skipnew.png[^|]*" "$LOG" | tail -1)"
else
  check L2-menu-icon 0 "instance not running"
  check L2-quit-title 0 "instance not running"
  check L2-settings-title 0 "instance not running"
  check L2-skip-card 0 "instance not running"
  check L2-skip-log 0 "instance not running"
fi

# ---------------------------------------------------------------- L3 markers

if [[ -n $APP_PID ]] && kill -0 $APP_PID 2>/dev/null; then
  # a watched file → the COPY and the ORIGINAL carry the NEW marker
  cp "${FIXTURES[2]}" "$WATCH/shot.png"; chmod u+w "$WATCH/shot.png"
  wait_for "optimised $OPT/shot.png" 15
  L3_COPY_NEW=0; [[ $(xattr -p com.lez.litdoc.optimised "$OPT/shot.png" 2>/dev/null) == true ]] && L3_COPY_NEW=1
  L3_ORIG_NEW=0; [[ $(xattr -p com.lez.litdoc.optimised "$WATCH/shot.png" 2>/dev/null) == true ]] && L3_ORIG_NEW=1
  L3_COPY_OLD=0; xattr -p com.lez.cloppy.optimised "$OPT/shot.png" >/dev/null 2>&1 && L3_COPY_OLD=1
  check L3-new-marker-on-copy $(( L3_COPY_NEW && ! L3_COPY_OLD )) \
    "the copy carries com.lez.litdoc.optimised=true (new: $L3_COPY_NEW, old also present: $L3_COPY_OLD)"
  check L3-new-marker-on-original $L3_ORIG_NEW "the watched original is tagged com.lez.litdoc.optimised=$L3_ORIG_NEW"

  # a watched file carrying ONLY the old marker: never processed (two rescans pass over
  # it). Tagged OUTSIDE the folder and moved in atomically — cp+xattr in place would race
  # the watcher's candidate check (the event can beat the xattr).
  cp "${FIXTURES[3]}" "$S/oldmark-staged.png"; chmod u+w "$S/oldmark-staged.png"
  xattr -w com.lez.cloppy.optimised true "$S/oldmark-staged.png"
  mv "$S/oldmark-staged.png" "$WATCH/oldmark.png"
  sleep 12   # rescan-interval 5: at least two rescans see it
  L3_NO_OPT=$(( $(count_log "optimised $OPT/oldmark.png") == 0 ))
  L3_NO_COPY=0; [[ ! -e "$OPT/oldmark.png" ]] && L3_NO_COPY=1
  L3_NO_CARD=$(( $(grep -c 'file=oldmark.png' "$LOG") == 0 ))
  # positive control: the watcher is alive — the next clean file IS optimised
  cp "${FIXTURES[4]}" "$WATCH/after.png"; chmod u+w "$WATCH/after.png"
  wait_for "optimised $OPT/after.png" 15
  L3_ALIVE=$?
  check L3-old-marker-skipped $(( L3_NO_OPT && L3_NO_COPY && L3_NO_CARD )) \
    "old-marker file skipped by the watcher: no log line=$L3_NO_OPT, no copy=$L3_NO_COPY, no card=$L3_NO_CARD"
  check L3-watcher-alive $(( L3_ALIVE == 0 )) "a clean file after it is optimised (watcher alive)"

  # a dropped file with only the old marker → the skip card
  cp "${FIXTURES[5]}" "$S/skipold.png"; chmod u+w "$S/skipold.png"
  xattr -w com.lez.cloppy.optimised true "$S/skipold.png"   # outside the watched folder: no race
  "$S/postdebug" "drop-sim $S/skipold.png" >/dev/null 2>&1
  sleep 1.5
  "$S/postdebug" dump >/dev/null 2>&1
  sleep 0.6
  L3_DROP_CARD=$(( $(grep -c 'kind=skipped.*file=skipold.png.*status="Already optimised by LitDoc"' "$LOG") >= 1 ))
  L3_DROP_COPY=0; [[ ! -e "$OPT/skipold.png" ]] && L3_DROP_COPY=1
  check L3-old-marker-drop $(( L3_DROP_CARD && L3_DROP_COPY )) \
    "dropped old-marker file: skip card=$L3_DROP_CARD, no copy written=$L3_DROP_COPY"
else
  for id in L3-new-marker-on-copy L3-new-marker-on-original L3-old-marker-skipped L3-watcher-alive L3-old-marker-drop; do
    check "$id" 0 "instance not running"
  done
fi

# ---------------------------------------------------------------- L4 pasteboard types

if [[ -n $APP_PID ]] && kill -0 $APP_PID 2>/dev/null; then
  PBOUT=$("$S/pbdump" "$PBNAME")
  L4_NEW_TYPE=0; grep -q 'item0-types=.*com.lez.litdoc.optimised' <<< "$PBOUT" && L4_NEW_TYPE=1
  L4_NEW_VALUE=0; grep -q 'item0-marker=true' <<< "$PBOUT" && L4_NEW_VALUE=1
  L4_NO_OLD=0; ! grep -q 'com.lez.cloppy.optimised' <<< "$PBOUT" && L4_NO_OLD=1
  check L4-new-pasteboard-type $(( L4_NEW_TYPE && L4_NEW_VALUE && L4_NO_OLD )) \
    "clipboard item carries com.lez.litdoc.optimised=true and no old type (new: $L4_NEW_TYPE/$L4_NEW_VALUE, old absent: $L4_NO_OLD)"

  # a drag carrying the OLD optimised type is LitDoc's own — the zone never shows
  "$S/pbwrite" --clear "$DRAGPB"
  "$S/pbwrite" "$DRAGPB" "file=$S/skipold.png,oldmarker"
  "$S/postdebug" drag-moved >/dev/null 2>&1
  sleep 0.8
  "$S/postdebug" dump >/dev/null 2>&1
  sleep 0.6
  L4_ZONE=$(grep -o 'zone visible=[01]' "$LOG" | tail -1)
  L4_OWN=$(( $(count_log "drag ignored (own marker)") >= 1 ))
  check L4-old-type-own-drag $(( $(streq "$L4_ZONE" "zone visible=0") && L4_OWN )) \
    "drag with the OLD type: zone='$L4_ZONE', 'drag ignored (own marker)' lines=$(count_log 'drag ignored (own marker)')"
  # … and the NEW type likewise
  "$S/pbwrite" --clear "$DRAGPB"
  "$S/pbwrite" "$DRAGPB" "file=$S/skipold.png,marker"
  "$S/postdebug" drag-moved >/dev/null 2>&1
  sleep 0.8
  "$S/postdebug" dump >/dev/null 2>&1
  sleep 0.6
  L4_ZONE2=$(grep -o 'zone visible=[01]' "$LOG" | tail -1)
  check L4-new-type-own-drag $(( $(streq "$L4_ZONE2" "zone visible=0") && $(count_log "drag ignored (own marker)") >= 2 )) \
    "drag with the NEW type: zone='$L4_ZONE2', 'own marker' lines=$(count_log 'drag ignored (own marker)')"
  stop_instance
else
  for id in L4-new-pasteboard-type L4-old-type-own-drag L4-new-type-own-drag; do
    check "$id" 0 "instance not running"
  done
fi

# ---------------------------------------------------------------- L5–L8: the migration

# One launchctl shim first on PATH — it only records its arguments (and whether the final
# plist is in place at call time). No real launchctl/launchd is ever invoked; every install
# below runs under its OWN fake HOME.
SHIMDIR=$S/shim
mkdir -p "$SHIMDIR"
cat > "$SHIMDIR/launchctl" <<'SHIM'
#!/bin/zsh
# J17 launchctl shim — records the call plus whether the final plist exists yet; does nothing
print -r -- "launchctl $* plist=$([[ -e $J17_TEST_PLIST ]] && print yes || print no)" >> "$J17_SHIM_LOG"
exit 0
SHIM
chmod +x "$SHIMDIR/launchctl"

run_install() {  # run_install <fake home> <final plist path> <install.sh args…>
  local home=$1 plist=$2; shift 2
  ( cd "$ROOT" && PATH="$SHIMDIR:$PATH" HOME="$home" \
      J17_SHIM_LOG="$SHIMLOG" J17_TEST_PLIST="$plist" ./install.sh "$@" )
}

# make_old_layout <fake home> — a full OLD Cloppy layout: old plist, old app dir, old
# settings.json pointing at <home>/Documents/CloppyBk (one output INSIDE the folder), old
# pause.json (paused), fake CloppyBk with 3 files (one carrying the old marker), old log.
make_old_layout() {
  local home=$1
  mkdir -p "$home/Library/LaunchAgents" "$home/Library/Logs" "$home/Library/Caches/Cloppy" \
           "$home/Library/Application Support/Cloppy/Cloppy.app/Contents/MacOS" \
           "$home/Documents/ScreenShots" "$home/Documents/CloppyBk/sub"
  cat > "$home/Library/LaunchAgents/com.lez.cloppy.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Label</key><string>com.lez.cloppy</string></dict></plist>
EOF
  print 'old app binary' > "$home/Library/Application Support/Cloppy/Cloppy.app/Contents/MacOS/Cloppy"
  cat > "$home/Library/Application Support/Cloppy/settings.json" <<EOF
{
  "copyToClipboard" : true,
  "monitoredFolders" : [
    "$home/Documents/ScreenShots"
  ],
  "pdfOutputFolder" : "$home/Documents/CloppyBk/sub",
  "pngOutputFolder" : "$home/Documents/CloppyBk",
  "version" : 1
}
EOF
  cat > "$home/Library/Caches/Cloppy/pause.json" <<'EOF'
{"openStart" : "2026-10-18T09:00:00Z","paused" : true,"windows" : []}
EOF
  printf 'one' > "$home/Documents/CloppyBk/a.png"
  printf 'two' > "$home/Documents/CloppyBk/b.pdf"
  printf 'three' > "$home/Documents/CloppyBk/sub/c.png"
  xattr -w com.lez.cloppy.optimised true "$home/Documents/CloppyBk/b.pdf"
  printf '2026-10-13T08:01:02Z started Cloppy 0.1.0 pid=1\n' > "$home/Library/Logs/cloppy.log"
}

json_field() {  # json_field <file> <python expr over d> — prints the value or EMPTY on error
  python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))" "$1" "$2" 2>/dev/null
}

# ---- L5: the one-time migration
FH1=$S/fake1
make_old_layout "$FH1"
OLD_LOG_SHA1=$(head -c 512 "$FH1/Library/Logs/cloppy.log" | shasum -a 256 | awk '{print $1}')
SHIMLOG=$S/shim-l5.log
: > "$SHIMLOG"
L5_OUT=$(run_install "$FH1" "$FH1/Library/LaunchAgents/com.lez.litdoc.plist" 2>&1)
L5_RC=$?
print -r -- "$L5_OUT" > "$S/l5-install.out"

L5_LAYOUT=1
[[ -d "$FH1/Library/Application Support/LitDoc/LitDoc.app" ]] || L5_LAYOUT=0   # new app installed
[[ -f "$FH1/Library/LaunchAgents/com.lez.litdoc.plist" ]] || L5_LAYOUT=0      # new plist
[[ ! -e "$FH1/Library/LaunchAgents/com.lez.cloppy.plist" ]] || L5_LAYOUT=0    # old plist gone
[[ ! -e "$FH1/Library/Application Support/Cloppy" ]] || L5_LAYOUT=0           # old app dir gone
[[ ! -e "$FH1/Library/Caches/Cloppy" ]] || L5_LAYOUT=0                        # old cache gone
[[ -f "$FH1/Library/Caches/LitDoc/pause.json" ]] || L5_LAYOUT=0               # pause moved
[[ -d "$FH1/Documents/LitDocBk" && ! -e "$FH1/Documents/CloppyBk" ]] || L5_LAYOUT=0  # folder renamed
check L5-layout $(( L5_RC == 0 && L5_LAYOUT )) \
  "install rc=$L5_RC: new app+plist+cache present, old plist/app/cache/CloppyBk gone ($L5_LAYOUT)"

L5_FILES=0
[[ $(cat "$FH1/Documents/LitDocBk/a.png" 2>/dev/null) == one \
   && $(cat "$FH1/Documents/LitDocBk/b.pdf" 2>/dev/null) == two \
   && $(cat "$FH1/Documents/LitDocBk/sub/c.png" 2>/dev/null) == three ]] && L5_FILES=1
L5_MARKER=0; [[ $(xattr -p com.lez.cloppy.optimised "$FH1/Documents/LitDocBk/b.pdf" 2>/dev/null) == true ]] && L5_MARKER=1
check L5-folder-moved $(( L5_FILES && L5_MARKER )) \
  "CloppyBk moved with its 3 files (contents intact: $L5_FILES), the old marker kept: $L5_MARKER"

L5_PNG=$(json_field "$FH1/Library/Application Support/LitDoc/settings.json" 'd["pngOutputFolder"]')
L5_PDF=$(json_field "$FH1/Library/Application Support/LitDoc/settings.json" 'd["pdfOutputFolder"]')
L5_MON=$(json_field "$FH1/Library/Application Support/LitDoc/settings.json" 'd["monitoredFolders"][0]')
L5_CLIP=$(json_field "$FH1/Library/Application Support/LitDoc/settings.json" 'd["copyToClipboard"]')
check L5-settings-rewritten \
  $(( $(streq "$L5_PNG" "$FH1/Documents/LitDocBk") && $(streq "$L5_PDF" "$FH1/Documents/LitDocBk/sub") \
      && $(streq "$L5_MON" "$FH1/Documents/ScreenShots") && $(streq "$L5_CLIP" True) )) \
  "settings.json moved with CloppyBk→LitDocBk paths (png='$L5_PNG' pdf='$L5_PDF' watch='$L5_MON' clipboard=$L5_CLIP)"

L5_PAUSE=$(json_field "$FH1/Library/Caches/LitDoc/pause.json" 'd["paused"]')
check L5-pause-moved $(streq "$L5_PAUSE" True) "pause.json moved (paused=$L5_PAUSE)"

L5_LOG_THERE=0; [[ -f "$FH1/Library/Logs/cloppy.log" ]] && L5_LOG_THERE=1
L5_LOG_HEAD=$(head -c 512 "$FH1/Library/Logs/cloppy.log" | shasum -a 256 | awk '{print $1}')
check L5-old-log-kept $(( L5_LOG_THERE && $(streq "$L5_LOG_HEAD" "$OLD_LOG_SHA1") )) \
  "the old log stays, byte-identical"

L5_BOOT_OLD=$(grep 'bootout gui/'"$(id -u)"'/com.lez.cloppy' "$SHIMLOG" | head -1)
L5_BOOTSTRAP=$(grep 'bootstrap' "$SHIMLOG" | tail -1)
L5_BOOT_OK=0; [[ -n "$L5_BOOT_OLD" ]] && L5_BOOT_OK=1
L5_BOOTSTRAP_OK=0; [[ "$L5_BOOTSTRAP" == *"plist=yes"* ]] && L5_BOOTSTRAP_OK=1
check L5-shim-sequence $(( L5_BOOT_OK && L5_BOOTSTRAP_OK )) \
  "shim: '$L5_BOOT_OLD' then '$L5_BOOTSTRAP'"

# ---- L6: idempotent — running it again changes nothing
LITBK_SHA2=$(find "$FH1/Documents/LitDocBk" -type f 2>/dev/null | sort | xargs shasum -a 256 2>/dev/null | shasum -a 256 | awk '{print $1}')
L6_SETTINGS_SHA=$(sha "$FH1/Library/Application Support/LitDoc/settings.json")
L6_PAUSE_SHA=$(sha "$FH1/Library/Caches/LitDoc/pause.json")
: > "$SHIMLOG"
L6_OUT=$(run_install "$FH1" "$FH1/Library/LaunchAgents/com.lez.litdoc.plist" 2>&1)
L6_RC=$?
print -r -- "$L6_OUT" > "$S/l6-install.out"
L6_OK=1
[[ $(find "$FH1/Documents/LitDocBk" -type f 2>/dev/null | sort | xargs shasum -a 256 2>/dev/null | shasum -a 256 | awk '{print $1}') == "$LITBK_SHA2" ]] || L6_OK=0
[[ $(sha "$FH1/Library/Application Support/LitDoc/settings.json") == $L6_SETTINGS_SHA ]] || L6_OK=0
[[ $(sha "$FH1/Library/Caches/LitDoc/pause.json") == $L6_PAUSE_SHA ]] || L6_OK=0
[[ ! -e "$FH1/Documents/CloppyBk" ]] || L6_OK=0
[[ ! -e "$FH1/Library/Application Support/Cloppy" ]] || L6_OK=0
L6_NO_OLD_BOOT=$(( $(grep -c 'bootout gui/'"$(id -u)"'/com.lez.cloppy' "$SHIMLOG") == 0 ))
check L6-idempotent $(( L6_RC == 0 && L6_OK && L6_NO_OLD_BOOT )) \
  "second install rc=$L6_RC: LitDocBk/settings/pause byte-identical ($L6_OK), no old-label bootout ($L6_NO_OLD_BOOT)"

# ---- L7: both CloppyBk and LitDocBk exist → both kept, a note printed
FH2=$S/fake2
make_old_layout "$FH2"
mkdir -p "$FH2/Documents/LitDocBk"
printf 'kept' > "$FH2/Documents/LitDocBk/kept.pdf"
: > "$SHIMLOG"
L7_OUT=$(run_install "$FH2" "$FH2/Library/LaunchAgents/com.lez.litdoc.plist" 2>&1)
L7_RC=$?
print -r -- "$L7_OUT" > "$S/l7-install.out"
L7_BOTH=0
[[ -f "$FH2/Documents/CloppyBk/a.png" && -f "$FH2/Documents/LitDocBk/kept.pdf" ]] && L7_BOTH=1
L7_NOTE=0; grep -qi 'both.*CloppyBk.*LitDocBk\|CloppyBk.*both.*LitDocBk\|left both' <<< "$L7_OUT" && L7_NOTE=1
L7_SETTINGS_MOVED=0
[[ $(json_field "$FH2/Library/Application Support/LitDoc/settings.json" 'd["pngOutputFolder"]') == "$FH2/Documents/LitDocBk" ]] && L7_SETTINGS_MOVED=1
check L7-both-kept $(( L7_RC == 0 && L7_BOTH && L7_NOTE && L7_SETTINGS_MOVED )) \
  "both folders kept ($L7_BOTH) with a note printed ($L7_NOTE); settings still moved ($L7_SETTINGS_MOVED)"

# ---- L8: --print lists the migration and changes nothing
FH3=$S/fake3
make_old_layout "$FH3"
OLD_LOG_SHA3=$(head -c 512 "$FH3/Library/Logs/cloppy.log" | shasum -a 256 | awk '{print $1}')
: > "$SHIMLOG"
L8_OUT=$(run_install "$FH3" "$FH3/Library/LaunchAgents/com.lez.litdoc.plist" --print 2>&1)
L8_RC=$?
print -r -- "$L8_OUT" > "$S/l8-print.out"
L8_LISTS=$(( $(grep -ci 'migrat' <<< "$L8_OUT") >= 1 ))
L8_SHIM_EMPTY=0; [[ ! -s $SHIMLOG ]] && L8_SHIM_EMPTY=1
L8_UNTOUCHED=1
[[ -f "$FH3/Library/LaunchAgents/com.lez.cloppy.plist" ]] || L8_UNTOUCHED=0
[[ -d "$FH3/Library/Application Support/Cloppy/Cloppy.app" ]] || L8_UNTOUCHED=0
[[ -d "$FH3/Documents/CloppyBk" ]] || L8_UNTOUCHED=0
[[ -f "$FH3/Library/Application Support/Cloppy/settings.json" ]] || L8_UNTOUCHED=0
[[ -f "$FH3/Library/Caches/Cloppy/pause.json" ]] || L8_UNTOUCHED=0
[[ ! -e "$FH3/Library/Application Support/LitDoc" ]] || L8_UNTOUCHED=0
[[ $(head -c 512 "$FH3/Library/Logs/cloppy.log" | shasum -a 256 | awk '{print $1}') == $OLD_LOG_SHA3 ]] || L8_UNTOUCHED=0
check L8-print $(( L8_RC == 0 && L8_LISTS && L8_SHIM_EMPTY && L8_UNTOUCHED )) \
  "--print rc=$L8_RC: mentions the migration ($L8_LISTS line groups), launchctl untouched ($L8_SHIM_EMPTY), the old layout is unchanged ($L8_UNTOUCHED)"

# ---- L10/L11: a failing build or a plist that does not lint leaves the OLD Cloppy fully
# untouched (round 2). The build is forced to fail with a swiftc shim first on PATH
# (install.sh runs build.sh, whose swiftc comes from PATH — the same shim pattern as the
# launchctl one); the lint failure comes from an invalid-UTF-8 extra argument (J10 N15B's
# mechanism). In both cases the migration must not have run at all: the old layout hashes
# identically and the shim log has NO bootout of com.lez.cloppy.

snapshot_old_layout() {  # snapshot_old_layout <fake home> — one hash over every old-layout file (+ the marker)
  local home=$1 f
  {
    find "$home/Library/LaunchAgents" "$home/Library/Application Support/Cloppy" \
         "$home/Library/Caches/Cloppy" "$home/Documents/CloppyBk" "$home/Library/Logs" \
         -type f 2>/dev/null | sort | while IFS= read -r f; do
      print -r -- "$f $(shasum -a 256 -- "$f" | awk '{print $1}')"
    done
    xattr -p com.lez.cloppy.optimised "$home/Documents/CloppyBk/b.pdf" 2>/dev/null
  } | shasum -a 256 | awk '{print $1}'
}

FAILBUILD=$S/shim-failbuild
mkdir -p "$FAILBUILD"
cat > "$FAILBUILD/swiftc" <<'EOF'
#!/bin/zsh
# J17 L10: force the build step to fail (build.sh takes swiftc from PATH)
print -r -- "swiftc: simulated toolchain failure (J17 L10)" >&2
exit 1
EOF
chmod +x "$FAILBUILD/swiftc"

# L10: the build fails → nothing old may have been touched, no old-label bootout
FH4=$S/fake4
make_old_layout "$FH4"
L10_BEFORE=$(snapshot_old_layout "$FH4")
: > "$SHIMLOG"
L10_OUT=$( cd "$ROOT" && PATH="$FAILBUILD:$SHIMDIR:$PATH" HOME="$FH4" \
           J17_SHIM_LOG="$SHIMLOG" J17_TEST_PLIST="$FH4/Library/LaunchAgents/com.lez.litdoc.plist" \
           ./install.sh 2>&1 )
L10_RC=$?
print -r -- "$L10_OUT" > "$S/l10-install.out"
L10_UNTOUCHED=0; [[ $(snapshot_old_layout "$FH4") == "$L10_BEFORE" ]] && L10_UNTOUCHED=1
L10_NO_BOOTOUT=$(( $(grep -c 'bootout gui/'"$(id -u)"'/com.lez.cloppy' "$SHIMLOG") == 0 ))
check L10-build-fail-untouched $(( L10_RC != 0 && L10_UNTOUCHED && L10_NO_BOOTOUT )) \
  "build failure: exit $L10_RC, old layout untouched=$L10_UNTOUCHED, old-label bootouts=$(grep -c 'bootout gui/'"$(id -u)"'/com.lez.cloppy' "$SHIMLOG") (need 0)"

# L11: the plist does not lint (invalid UTF-8) → the same (the real build runs first, which
# also restores the app bundle L10's failed build left unbuilt)
FH5=$S/fake5
make_old_layout "$FH5"
L11_BEFORE=$(snapshot_old_layout "$FH5")
: > "$SHIMLOG"
L11_OUT=$(run_install "$FH5" "$FH5/Library/LaunchAgents/com.lez.litdoc.plist" -- $'--pasteboard a\xffb' 2>&1)
L11_RC=$?
print -r -- "$L11_OUT" > "$S/l11-install.out"
L11_UNTOUCHED=0; [[ $(snapshot_old_layout "$FH5") == "$L11_BEFORE" ]] && L11_UNTOUCHED=1
L11_NO_BOOTOUT=$(( $(grep -c 'bootout gui/'"$(id -u)"'/com.lez.cloppy' "$SHIMLOG") == 0 ))
check L11-lint-fail-untouched $(( L11_RC != 0 && L11_UNTOUCHED && L11_NO_BOOTOUT )) \
  "unlintable plist: exit $L11_RC, old layout untouched=$L11_UNTOUCHED, old-label bootouts=$(grep -c 'bootout gui/'"$(id -u)"'/com.lez.cloppy' "$SHIMLOG") (need 0)"

# ---------------------------------------------------------------- L9: the real paths + hygiene

L9_OLD_AFTER=$(agent_pid_of "$REAL_OLD_LABEL")
check L9-real-old-agent \
  $(( $(streq "$L9_OLD_AFTER" "$REAL_OLD_PID") )) \
  "the retired old agent com.lez.cloppy: ${REAL_OLD_PID:-not loaded} → ${L9_OLD_AFTER:-not loaded} (must stay not loaded)"
L9_NEW_AFTER=$(agent_pid_of "$REAL_NEW_LABEL")
check L9-real-new-agent \
  $(( $(streq "$L9_NEW_AFTER" "$REAL_NEW_PID") )) \
  "the real agent com.lez.litdoc: ${REAL_NEW_PID:-not running} → ${L9_NEW_AFTER:-not running} (state must be unchanged)"
L9_SETTINGS_OK=1
if [[ -n $REAL_OLD_SETTINGS_SHA ]]; then
  [[ $(sha "$REAL_OLD_SETTINGS") == $REAL_OLD_SETTINGS_SHA ]] || L9_SETTINGS_OK=0
fi
[[ -z $REAL_OLD_SETTINGS_SHA && -f $REAL_OLD_SETTINGS ]] && L9_SETTINGS_OK=0   # appeared from nothing
check L9-real-old-settings $L9_SETTINGS_OK \
  "the real old settings.json unchanged (sha ${REAL_OLD_SETTINGS_SHA:0:12}…)"
check L9-real-old-bk $(( $(streq "$(real_listing "$HOME/Documents/CloppyBk")" "$REAL_OLD_BK") )) \
  "~/Documents/CloppyBk listing unchanged"
check L9-real-new-bk $(( $(streq "$(real_listing "$HOME/Documents/LitDocBk")" "$REAL_NEW_BK") )) \
  "~/Documents/LitDocBk unchanged (${REAL_NEW_BK})"
check L9-real-old-cache $(( $(streq "$(real_listing "$HOME/Library/Caches/Cloppy")" "$REAL_OLD_CACHE") )) \
  "~/Library/Caches/Cloppy unchanged"
check L9-real-new-cache $(( $(streq "$(real_listing "$HOME/Library/Caches/LitDoc")" "$REAL_NEW_CACHE") )) \
  "~/Library/Caches/LitDoc unchanged (${REAL_NEW_CACHE})"
check L9-real-old-app $(( $(streq "$(real_listing "$HOME/Library/Application Support/Cloppy")" "$REAL_OLD_APP") )) \
  "~/Library/Application Support/Cloppy unchanged"
check L9-real-new-app $(( $(streq "$(real_listing "$HOME/Library/Application Support/LitDoc")" "$REAL_NEW_APP") )) \
  "~/Library/Application Support/LitDoc unchanged (${REAL_NEW_APP})"
L9_LOG_OK=1
if [[ -n $REAL_OLD_LOG_SHA ]]; then
  [[ $(head -c 512 "$HOME/Library/Logs/cloppy.log" | shasum -a 256 | awk '{print $1}') == $REAL_OLD_LOG_SHA ]] \
    || L9_LOG_OK=0
fi
check L9-real-old-log $L9_LOG_OK "the real old log's first 512 bytes unchanged (head ${REAL_OLD_LOG_SHA:0:12}…)"
L9_NEW_LOG_OK=1
if [[ -n $REAL_NEW_LOG_SHA ]]; then
  [[ $(head -c 512 "$HOME/Library/Logs/litdoc.log" | shasum -a 256 | awk '{print $1}') == $REAL_NEW_LOG_SHA ]] \
    || L9_NEW_LOG_OK=0
fi
[[ -z $REAL_NEW_LOG_SHA && -f $HOME/Library/Logs/litdoc.log ]] && L9_NEW_LOG_OK=0   # appeared from nothing
check L9-real-new-log $L9_NEW_LOG_OK "~/Library/Logs/litdoc.log unchanged (${REAL_NEW_LOG_SHA:-absent})"

LEFT=0; LEFT_DETAIL=""
for pid in "${APP_PIDS[@]}"; do
  if kill -0 $pid 2>/dev/null; then
    LEFT=$(( LEFT + 1 ))
    LEFT_DETAIL="$LEFT_DETAIL $pid"
  fi
done
check Z-nothing-running $(( LEFT == 0 )) "every instance this test started has exited (still running:${LEFT_DETAIL:- none})"
check Z-no-drag-monitor $(( $(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") == 0 )) \
  "$(grep -cF 'drag monitor started (pasteboard=drag)' "$LOG") real drag-monitor line(s) — every instance runs --debug-no-drag-monitor"
FIX_SHA_AFTER=$(cat "$FIX"/../png-sha256.txt | shasum -a 256 | awk '{print $1}')
check Z-fixtures $(streq "$FIX_SHA_BEFORE" "$FIX_SHA_AFTER") "the fixture checksum list is unchanged"

# ---------------------------------------------------------------- summary

print ""
print "J17: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
exit 0
