#!/bin/zsh
# Builds LitDoc (build.sh), installs the app plus a LaunchAgent, and starts it (PLAN.md §6,
# §0). On a REAL install it first performs the one-time Cloppy → LitDoc migration (see
# migrate_from_cloppy below): the old agent and app are removed, settings.json and
# pause.json move over (CloppyBk paths rewritten to LitDocBk), ~/Documents/CloppyBk is
# renamed to ~/Documents/LitDocBk (only if LitDocBk does not exist yet), the old cache is
# removed; the old log ~/Library/Logs/cloppy.log stays. Idempotent: running it again finds
# nothing left to migrate. --print shows the migration without doing anything.
# (J20) Before the new agent is bootstrapped, any LitDoc started BY HAND from the exact
# installed binary (Finder/Alfred/Spotlight — it runs under a launchd label like
# application.com.lez.litdoc.<n>.<n>, so the bootout never touches it) is stopped: printed,
# SIGTERMed, waited for up to 5 s; one still alive stops the install (exit 67). Exact
# executable path and own uid only — never a match by name. --print lists instead, and the
# migration does the same for a hand-started copy of the old Cloppy binary.
#
#   ./install.sh              real install: app in ~/Library/Application Support/LitDoc/,
#                             agent com.lez.litdoc in ~/Library/LaunchAgents, no --watch:
#                             the app reads its monitored/output folders from settings.json
#                             (the Settings window, Cmd-,); log ~/Library/Logs/litdoc.log
#   ./install.sh --uninstall  boot the agent out and remove ONLY what install.sh created
#                             (the app bundle, the plist, the test layout's launchd.out; the
#                             prefix only if empty then) plus the fixed cache path
#                             ~/Library/Caches/LitDoc; keeps the log, LitDocBk and
#                             settings.json ("kept settings: …")
#   ./install.sh --print      show the resolved paths, label, ProgramArguments AND the
#                             migration steps it would run; install nothing, build nothing,
#                             touch nothing
#
# Test overrides (used by tests/J07.sh and tests/J10.sh; audit A03/A10):
#   --label <label>   LaunchAgent label — ONLY together with --prefix (both or neither;
#                     exit 64 otherwise, before anything is touched). With --prefix the
#                     label must be com.lez.litdoc.<something>, never exactly com.lez.litdoc.
#   --prefix <dir>    test layout: app at <dir>/LitDoc.app AND plist at <dir>/<label>.plist
#                     (i.e. NOT in ~/Library/LaunchAgents); the agent's stdout/stderr go to
#                     <dir>/launchd.out. --watch must be given and must NOT resolve (through
#                     existing symlinks) to ~/Documents/ScreenShots; any --cache-dir/--log/
#                     --optimized-dir/--pdf-dir/--settings-file NOT given is appended under
#                     <dir>, and every effective destination — --watch, the explicit AND
#                     appended --cache-dir/--log/--optimized-dir/--pdf-dir/--settings-file —
#                     is refused when it equals or lies inside a live location (audit C01,
#                     see the block below). --print shows (and checks) exactly the same plan.
#                     A test layout NEVER runs the Cloppy migration (there is nothing to
#                     migrate under a scratch prefix).
#   --watch <dir>     watched folder — TEST LAYOUTS ONLY (with --label/--prefix; must
#                     exist); without them it is refused: folders are set in LitDoc's
#                     Settings window now (settings.json, job J11). Any --cache-dir/
#                     --log/--optimized-dir not given lands under the prefix; one pointing
#                     at (or inside) a real cache, log, LitDocBk or ScreenShots is refused
#   -- <args…>        extra app arguments appended after the fixed ones (a test layout's
#                     --debug-commands follows --watch <dir>). Each isolation-critical
#                     option (--cache-dir, --log, --optimized-dir, --pdf-dir,
#                     --settings-file) at most ONCE, and --watch never here (audit B01).
#
# A test layout's --prefix is resolved through existing symlinks (deepest existing
# ancestor) and refused when it names ~/Library/Application Support/Cloppy or
# ~/Library/Application Support/LitDoc, anything inside them, or ~/Library/LaunchAgents —
# in install, uninstall and --print mode alike, before any launchctl call or deletion; a
# --settings-file pointing at a real store is refused the same way (audit B01).
#
# (audit C01) The same physical resolution covers EVERY effective resource destination of
# a test layout — the --watch folder and the effective --cache-dir/--log/--optimized-dir/
# --pdf-dir/--settings-file, the explicit extras AND the ones install.sh appends — and
# refuses (exit 64, install/uninstall/print alike, before any launchctl call or deletion)
# any that equals or lies inside a LIVE location. Since the LitDoc rename (J17, PLAN §0)
# BOTH sets are live: the old Cloppy paths (~/Library/Application Support/Cloppy,
# ~/Library/Caches/Cloppy, ~/Library/Logs/cloppy.log, ~/Documents/CloppyBk) — the old
# install still exists until the migration has run — AND the new LitDoc ones
# (~/Library/Application Support/LitDoc, ~/Library/Caches/LitDoc, ~/Library/Logs/litdoc.log,
# ~/Documents/LitDocBk), plus ~/Documents/ScreenShots and ~/Library/LaunchAgents, plus the
# folders the REAL settings.json files list today (LitDoc's, and Cloppy's while it still
# exists — monitored folders, both outputs; read read-only): the app resolves path aliases
# and performs real IO at these destinations, so a test plan naming one of them (however
# spelled) could process real screenshots or write its results/logs/cache into the live
# install.
#
# Every value that lands in the plist is XML-escaped (audit A10), and the new plist is
# written to <plist>.tmp and `plutil -lint`ed BEFORE anything old is touched — a build
# failure or a plist that does not lint leaves the previous install (Cloppy's or
# LitDoc's) fully intact, and the Cloppy→LitDoc migration runs only after both (J17 r2).
set -euo pipefail

SRC_DIR=${0:A:h}
BUILD_APP="$SRC_DIR/build/LitDoc.app"
LABEL=com.lez.litdoc
PREFIX="$HOME/Library/Application Support/LitDoc"
LAUNCHAGENTS="$HOME/Library/LaunchAgents"
WATCH="$HOME/Documents/ScreenShots"
LOG="$HOME/Library/Logs/litdoc.log"
MODE=install          # install | uninstall | print
TEST_LAYOUT=0         # 1 = --label+--prefix given: app, plist and agent output live under $PREFIX
GAVE_LABEL=0
GAVE_PREFIX=0
GAVE_WATCH=0
typeset -a EXTRA_ARGS

# The OLD Cloppy install (still real until the user runs this script; PLAN §0/J17).
OLD_LABEL=com.lez.cloppy
OLD_PREFIX="$HOME/Library/Application Support/Cloppy"
OLD_APP="$OLD_PREFIX/Cloppy.app"
OLD_PLIST="$LAUNCHAGENTS/$OLD_LABEL.plist"
OLD_SETTINGS="$OLD_PREFIX/settings.json"
OLD_CACHE="$HOME/Library/Caches/Cloppy"
OLD_OUT="$HOME/Documents/CloppyBk"
NEW_SETTINGS="$PREFIX/settings.json"
NEW_CACHE="$HOME/Library/Caches/LitDoc"
NEW_OUT="$HOME/Documents/LitDocBk"

usage() {
  cat <<'EOF'
usage: ./install.sh [--print] [--uninstall] [--label <label> --prefix <dir>]
                     [--watch <dir>] [-- <extra app arguments…>]

  --print            show the resolved paths/label/ProgramArguments and the Cloppy→LitDoc
                     migration steps; install nothing
  --uninstall        boot out the agent; remove the plist, the app and the cache
  --label <label>    LaunchAgent label — only WITH --prefix, and then it must be
                     com.lez.litdoc.<something> (never exactly com.lez.litdoc)
  --prefix <dir>     test layout: app at <dir>/LitDoc.app, plist at <dir>/<label>.plist
                     (never ~/Library/LaunchAgents); agent output at <dir>/launchd.out
  --watch <dir>      watched folder — test layouts only (with --label/--prefix);
                     the real layout passes no --watch: LitDoc's folders live in
                     settings.json (the Settings window, Cmd-,)
  -- <args…>         extra app arguments appended after the fixed ones
EOF
}

while (( $# )); do
  case $1 in
    --uninstall) MODE=uninstall; shift ;;
    --print) MODE=print; shift ;;
    --label)
      [[ $# -ge 2 ]] || { echo "install.sh: --label needs a value" >&2; exit 64; }
      LABEL=$2; GAVE_LABEL=1; shift 2 ;;
    --prefix)
      [[ $# -ge 2 ]] || { echo "install.sh: --prefix needs a value" >&2; exit 64; }
      PREFIX=$2; GAVE_PREFIX=1; shift 2 ;;
    --watch)
      [[ $# -ge 2 ]] || { echo "install.sh: --watch needs a value" >&2; exit 64; }
      WATCH=$2; GAVE_WATCH=1; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    --) shift; EXTRA_ARGS=("$@"); break ;;
    *) echo "install.sh: unknown option: $1 (see --help)" >&2; exit 64 ;;
  esac
done

# leading "~" in override values
PREFIX=${PREFIX/#\~\//$HOME\/}
WATCH=${WATCH/#\~\//$HOME\/}
LOG=${LOG/#\~\//$HOME\/}

# (audit A03) --label and --prefix only together — checked FIRST, before any launchctl call
# or deletion: --label alone would boot out / overwrite the LIVE agent while keeping the live
# app and cache; --prefix alone would boot out the live agent while deleting a test app.
if (( GAVE_LABEL != GAVE_PREFIX )); then
  echo "install.sh: --label and --prefix must be given together (both or neither)" >&2
  exit 64
fi
(( GAVE_LABEL && GAVE_PREFIX )) && TEST_LAYOUT=1

# J11: the real layout no longer passes --watch — the monitored and output folders are
# configured in LitDoc's Settings window (settings.json). --watch stays a test-layout
# requirement (the test agent must never watch the user's real folders or read/write the
# real settings file).
if (( GAVE_WATCH )) && (( ! TEST_LAYOUT )); then
  echo "install.sh: --watch is only for test layouts (--label/--prefix); folders are set in LitDoc's Settings window now" >&2
  exit 64
fi

# Lexical canonicalization (~ expanded, "."/".." folded, trailing "/" gone) — deliberately
# NOT realpath, so both sides of the comparison below are spelled the same way even for
# paths that do not exist yet (the prefix) and across /tmp vs /private/tmp.
resolved_path() {
  local path=${1/#\~\//$HOME\/} p
  local -a parts stack
  parts=("${(s:/:)path}")
  for p in "${parts[@]}"; do
    [[ -z $p || $p == . ]] && continue
    if [[ $p == .. ]]; then
      (( ${#stack[@]} )) && stack[-1]=()
    else
      stack+=("$p")
    fi
  done
  print -r -- "/${(j:/:)stack}"
}

# (audit B01) Physical resolution like LitDoc's Config.resolving: realpath of the DEEPEST
# EXISTING ANCESTOR, with the not-yet-existing tail re-attached — so a --prefix that does
# not exist yet still compares equal to its future real spelling, and a symlink alias
# anywhere on the way (existing) is followed to what it actually names.
resolve_existing() {
  local candidate=${1/#\~\//$HOME\/} base
  local -a tail
  while true; do
    if base=$(realpath -q -- "$candidate"); then
      print -r -- "${base}${tail:+/${(j:/:)tail}}"
      return
    fi
    [[ $candidate == / ]] && { print -r -- "$candidate"; return; }
    tail=("${candidate:t}" "${tail[@]}")
    candidate=${candidate:h}
  done
}

# Refuse dangerous targets outright: a typo in --prefix/--watch must never delete, install
# into or watch /, the home directory, ~/Library or ~/Documents — and only LitDoc's own
# labels may be booted in or out.
check_target() {  # check_target <flag name> <value>
  local what=$1 value=$2 resolved danger
  if [[ -z $value ]]; then
    echo "install.sh: refusing: $what is empty" >&2
    exit 64
  fi
  resolved=$(resolved_path "$value")
  for danger in / "$HOME" "$HOME/Library" "$HOME/Documents"; do
    if [[ $resolved == $(resolved_path "$danger") ]]; then
      echo "install.sh: refusing: $what must not be $resolved" >&2
      exit 64
    fi
  done
}
check_target --prefix "$PREFIX"
(( GAVE_WATCH )) && check_target --watch "$WATCH"
if [[ $LABEL != com.lez.litdoc* ]]; then
  echo "install.sh: refusing: --label must start with com.lez.litdoc (got: $LABEL)" >&2
  exit 64
fi
# (audit A03) the live label must never select a test layout — a test agent on
# com.lez.litdoc would fight the real one over the same cache (and its plist would sit
# outside ~/Library/LaunchAgents, where nobody would find it again).
if (( TEST_LAYOUT )) && [[ $LABEL == com.lez.litdoc ]]; then
  echo "install.sh: refusing: with --prefix, --label must not be exactly com.lez.litdoc (the live label)" >&2
  echo "  use a test label like com.lez.litdoc.test" >&2
  exit 64
fi

# (audit B01) A TEST layout never touches the production destinations, however the prefix
# is spelled: resolve it through existing symlinks (resolve_existing — an alias of
# ~/Library/Application Support/LitDoc counts) and refuse it when it names a production
# app folder, anything inside it, or ~/Library/LaunchAgents. Both the OLD (Cloppy) and the
# NEW (LitDoc) app folders are production while the migration has not run (J17). This
# guards install, uninstall (rm -rf "$APP") AND --print alike, before any launchctl call
# or deletion.
if (( TEST_LAYOUT )); then
  RESOLVED_PREFIX=$(resolve_existing "$PREFIX")
  REAL_LITDOC_PREFIX="$HOME/Library/Application Support/LitDoc"
  for PROD_DANGER in "$OLD_PREFIX" "$REAL_LITDOC_PREFIX" "$LAUNCHAGENTS"; do
    RESOLVED_DANGER=$(resolve_existing "$PROD_DANGER")
    if [[ $RESOLVED_PREFIX == "$RESOLVED_DANGER" || $RESOLVED_PREFIX == "$RESOLVED_DANGER"/* ]]; then
      echo "install.sh: refusing: test --prefix must not be $PROD_DANGER or inside it" >&2
      echo "  (resolved to $RESOLVED_PREFIX; a test layout installs under its own scratch prefix)" >&2
      exit 64
    fi
  done
fi

APP="$PREFIX/LitDoc.app"
BIN="$APP/Contents/MacOS/LitDoc"
if (( TEST_LAYOUT )); then
  PLIST="$PREFIX/$LABEL.plist"       # never ~/Library/LaunchAgents in a test install
  STDOUT_LOG="$PREFIX/launchd.out"   # and the agent's output stays inside the prefix too
else
  PLIST="$LAUNCHAGENTS/$LABEL.plist"
  STDOUT_LOG="$LOG"
fi
GUI="gui/$(id -u)"

# (audit A03 + C01) A test layout never shares ANYTHING with the real install: its own
# watch folder (never ~/Documents/ScreenShots), and cache/log/optimized dirs under the
# prefix unless the caller isolates them elsewhere — never the real ones. C01 adds the
# folders the REAL settings.json files list (monitored + both outputs) to the live
# locations below; they are read READ-ONLY when the files exist. J17: BOTH stores count —
# LitDoc's own, and Cloppy's while the old install still exists.
REAL_WATCH="$HOME/Documents/ScreenShots"
REAL_LITDOC_PREFIX="$HOME/Library/Application Support/LitDoc"   # the REAL app folder — NOT
                                                                     # $PREFIX, which a test
                                                                     # --prefix overwrites
REAL_SETTINGS_FILES=("$NEW_SETTINGS" "$OLD_SETTINGS")

# The value given to <flag> in EXTRA_ARGS ("--flag value"), empty when absent.
extra_arg_value() {
  local flag=$1 i
  for (( i = 1; i <= ${#EXTRA_ARGS[@]}; i++ )); do
    if [[ ${EXTRA_ARGS[i]} == $flag ]]; then
      (( i + 1 <= ${#EXTRA_ARGS[@]} )) && print -r -- "${EXTRA_ARGS[i+1]}"
      return 0
    fi
  done
  return 0
}

# (audit B01) Isolation-critical options may appear AT MOST ONCE in the `--` extras, and
# --watch never there (only via install.sh's own flag): the app keeps the LAST value of a
# repeated option while extra_arg_value reports the first, so a duplicate could quietly
# aim a test layout at the real watch/cache/log/output/settings. Counted on the RAW extras
# (before the auto-append below adds its single scratch copies).
check_extra_duplicates() {
  local flag i count
  count=0
  for (( i = 1; i <= ${#EXTRA_ARGS[@]}; i++ )); do
    [[ ${EXTRA_ARGS[i]} == --watch ]] && count=$(( count + 1 ))
  done
  if (( count > 0 )); then
    echo "install.sh: refusing: --watch belongs to install.sh's own flag, never in the -- extras" >&2
    exit 64
  fi
  for flag in --cache-dir --log --optimized-dir --pdf-dir --settings-file; do
    count=0
    for (( i = 1; i <= ${#EXTRA_ARGS[@]}; i++ )); do
      [[ ${EXTRA_ARGS[i]} == $flag ]] && count=$(( count + 1 ))
    done
    if (( count > 1 )); then
      echo "install.sh: refusing: $flag appears $count times in the -- extras (at most once — duplicates could reach the real paths)" >&2
      exit 64
    fi
  done
}

# (install and print mode — an uninstall takes no --watch and removes exactly what a previous
# install created, whatever it was; --print shows and checks exactly the plan an install
# would run, appended arguments included)
if (( TEST_LAYOUT )) && [[ $MODE == install || $MODE == print ]]; then
  if (( ! GAVE_WATCH )); then
    echo "install.sh: refusing: a test layout (--prefix) needs its own --watch folder (never the default)" >&2
    exit 64
  fi
  # (audit B01) the extras carry each isolation-critical option at most once, and --watch
  # never there (only via install.sh's own flag).
  check_extra_duplicates
  ARG_CACHE=$(extra_arg_value --cache-dir)
  ARG_LOG=$(extra_arg_value --log)
  ARG_OPT=$(extra_arg_value --optimized-dir)
  # Anything not given moves under the prefix, so a test agent never writes into the real
  # cache/log/LitDocBk either (append-only: given values are kept as they are).
  [[ -z $ARG_CACHE ]] && EXTRA_ARGS+=(--cache-dir "$PREFIX/cache")
  [[ -z $ARG_LOG ]] && EXTRA_ARGS+=(--log "$PREFIX/litdoc.log")
  [[ -z $ARG_OPT ]] && EXTRA_ARGS+=(--optimized-dir "$PREFIX/opt")
fi

# (audit C01) Every EFFECTIVE resource destination of a test layout — the --watch folder
# and each isolation-critical option, explicit in the extras AND appended just above — is
# resolved PHYSICALLY (resolve_existing, the same helper the prefix uses, so symlink
# aliases count) and refused when it equals or lies inside a live location. Checked in
# install, uninstall and print mode alike, BEFORE any launchctl call or deletion; an
# uninstall also refuses the explicitly given values (they do not drive the deletion, but
# a plan that names a live path is refused all the same).
typeset -a LIVE_LOCATIONS LIVE_RESOLVED
LIVE_LOCATIONS=(
  "$REAL_WATCH"
  "$OLD_OUT"        # ~/Documents/CloppyBk   (the old install, still real until the migration)
  "$NEW_OUT"        # ~/Documents/LitDocBk   (the new one, live from the first new install)
  "$OLD_CACHE"      # ~/Library/Caches/Cloppy
  "$NEW_CACHE"      # ~/Library/Caches/LitDoc
  "$HOME/Library/Logs/cloppy.log"
  "$LOG"            # ~/Library/Logs/litdoc.log
  "$OLD_PREFIX"     # ~/Library/Application Support/Cloppy (settings.json included)
  "$REAL_LITDOC_PREFIX"   # ~/Library/Application Support/LitDoc (settings.json included)
  "$LAUNCHAGENTS"
)
for REAL_SETTINGS in "${REAL_SETTINGS_FILES[@]}"; do
  [[ -r $REAL_SETTINGS ]] || continue
  # The live store's folders, read READ-ONLY (a parse failure adds nothing); a missing
  # file simply leaves the fixed production paths above.
  while IFS= read -r LIVE_FROM_SETTINGS; do
    [[ -n $LIVE_FROM_SETTINGS ]] && LIVE_LOCATIONS+=("$LIVE_FROM_SETTINGS")
  done < <(python3 -I -c '
import json, sys
try:
    store = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
for key in ("monitoredFolders", "pngOutputFolder", "pdfOutputFolder"):
    value = store.get(key)
    if isinstance(value, list):
        for folder in value:
            if isinstance(folder, str):
                print(folder)
    elif isinstance(value, str):
        print(value)
' "$REAL_SETTINGS" 2>/dev/null)
done
for LIVE in "${LIVE_LOCATIONS[@]}"; do
  LIVE_RESOLVED+=("$(resolve_existing "$LIVE")")
done

refuse_live_destination() {  # refuse_live_destination <flag name> <value>
  local what=$1 value=$2 resolved i
  [[ -z $value ]] && return 0
  resolved=$(resolve_existing "$value")
  for (( i = 1; i <= ${#LIVE_RESOLVED[@]}; i++ )); do
    if [[ $resolved == "${LIVE_RESOLVED[i]}" || $resolved == "${LIVE_RESOLVED[i]}"/* ]]; then
      echo "install.sh: refusing: test $what must not be ${LIVE_LOCATIONS[i]} or inside it" >&2
      echo "  (resolved to $resolved; a test layout never shares a live path)" >&2
      exit 64
    fi
  done
}

if (( TEST_LAYOUT )); then
  (( GAVE_WATCH )) && refuse_live_destination --watch "$WATCH"
  for LIVE_FLAG in --cache-dir --log --optimized-dir --pdf-dir --settings-file; do
    refuse_live_destination "$LIVE_FLAG" "$(extra_arg_value $LIVE_FLAG)"
  done
fi

# ------------------------------------------------------------------ (J20) hand-started copies
# A LitDoc started BY HAND (Finder, Alfred, Spotlight) runs the INSTALLED binary under a
# launchd label like application.com.lez.litdoc.<n>.<n> — booting out com.lez.litdoc never
# touches it, and it holds the single-instance lock on the cache, so the freshly
# bootstrapped agent exits 75 every 10 s (KeepAlive restarting it) while the user keeps
# using the OLD code — exactly what happened on 2026-10-21. Before bootstrapping, every
# process whose EXECUTABLE PATH is exactly the installed binary AND whose uid is the
# invoking user's is printed, sent SIGTERM (LitDoc logs "stopped (signal 15)") and waited
# for up to 5 s; one still alive stops the install with a clear message. --print only
# lists what would be stopped. Test layouts do the same for THEIR prefix's binary only;
# the Cloppy → LitDoc migration below also stops (or, in --print, lists) a hand-started
# copy of the OLD Cloppy binary while it still exists.

# The uid "own" means here: the invoking user's — or, ONLY in a test layout, the value of
# $LITDOC_J20_UID_OVERRIDE, so tests can prove the uid filter without a second user (a
# process of any other uid is never listed or signalled). A real install ignores the
# override entirely and always compares against $(id -u).
if (( TEST_LAYOUT )) && [[ -n ${LITDOC_J20_UID_OVERRIDE:-} ]]; then
  OWN_UID=$LITDOC_J20_UID_OVERRIDE
else
  OWN_UID=$(id -u)
fi

# pids (own uid) whose executable path is EXACTLY <bin> — ps "comm" is the full path of
# the binary (spaces included); the match is string equality on BOTH the uid and the
# path, never a pattern. The uid to compare against is computed ONCE above (OWN_UID).
running_pids_of() {  # running_pids_of <absolute executable path>
  local bin=$1 line pid uid comm
  typeset -a found
  found=()
  while IFS= read -r line; do
    [[ -z $line ]] && continue
    read -r pid uid comm <<< "$line"
    [[ $uid == "$OWN_UID" && $comm == "$bin" ]] && found+=($pid)
  done < <(ps -axo pid=,uid=,comm= 2>/dev/null)
  if (( ${#found[@]} )); then printf '%s\n' "${found[@]}"; fi
  return 0
}

list_would_stop_at() {  # list_would_stop_at <executable path> <description> (--print only)
  local bin=$1 what=$2 pid
  for pid in ${(f)"$(running_pids_of "$bin")"}; do
    [[ -n $pid ]] || continue
    print "  would stop a hand-started $what: pid $pid ($bin)"
  done
}

stop_running_at() {  # stop_running_at <executable path> <description>
  local bin=$1 what=$2 pid alive waited=0
  local -a pids
  pids=(${(f)"$(running_pids_of "$bin")"})
  (( ${#pids[@]} )) || return 0
  for pid in "${pids[@]}"; do
    print "stopping a hand-started $what: pid $pid ($bin)"
  done
  for pid in "${pids[@]}"; do kill -TERM "$pid" 2>/dev/null || true; done
  while (( waited < 5 )); do
    alive=0
    for pid in "${pids[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then alive=$(( alive + 1 )); fi
    done
    (( alive == 0 )) && return 0
    sleep 1
    waited=$(( waited + 1 ))
  done
  echo "install.sh: a process running $bin is still alive after 5 s (SIGTERM ignored) —" >&2
  echo "  stop it yourself and re-run ./install.sh, or the new agent cannot start" >&2
  exit 67
}

# ------------------------------------------------------------------ the Cloppy → LitDoc migration
# One-time, REAL layout only, idempotent, every step printed (PLAN.md §0, DECISIONS #35).
# Runs in install mode and does the work; --print mode shows the same steps WITHOUT doing
# anything (and without a single launchctl call). A failing step stops the script (exit 66)
# with a clear message — nothing further is changed.
MIG_RUN=1            # 1 = do it (install); 0 = only print what would happen
[[ $MODE == print ]] && MIG_RUN=0

mig_say() {  # mig_say <step text> — one line per step, always
  if (( MIG_RUN )); then
    print -r -- "migrate: $1"
  else
    print -r -- "migrate (print only — nothing is done): would $1"
  fi
}
mig_die() {  # a failed step: stop before anything else changes
  echo "install.sh: migration failed: $1 — nothing further was changed; fix it and re-run ./install.sh" >&2
  exit 66
}

migrate_from_cloppy() {
  # ---- a0. (J20) a hand-started copy of the OLD app: exact executable path, own uid,
  # SIGTERM + wait — it survives the bootout below (its label is application.*), would
  # keep running off an app folder this migration deletes, and would hold the old cache's
  # single-instance lock while it is removed. --print only lists it.
  if [[ -d $OLD_APP ]]; then
    if (( MIG_RUN )); then
      stop_running_at "$OLD_APP/Contents/MacOS/Cloppy" "old Cloppy"
    else
      list_would_stop_at "$OLD_APP/Contents/MacOS/Cloppy" "old Cloppy"
    fi
  fi

  # ---- a. the old agent and app
  if (( MIG_RUN )); then
    if launchctl print "$GUI/$OLD_LABEL" >/dev/null 2>&1; then
      mig_say "boot out the old LaunchAgent $OLD_LABEL"
      launchctl bootout "$GUI/$OLD_LABEL" || mig_die "cannot boot out $OLD_LABEL"
    else
      print -r -- "migrate: old agent $OLD_LABEL not loaded"
    fi
  else
    print -r -- "migrate (print only — nothing is done): would boot out the old agent $OLD_LABEL if loaded"
  fi
  if [[ -e $OLD_PLIST ]]; then
    mig_say "remove the old plist $OLD_PLIST"
    (( MIG_RUN )) && { rm -f "$OLD_PLIST" || mig_die "cannot remove $OLD_PLIST"; }
  fi
  if [[ -d $OLD_APP ]]; then
    mig_say "remove the old app $OLD_APP"
    (( MIG_RUN )) && { rm -rf "$OLD_APP" || mig_die "cannot remove $OLD_APP"; }
  fi

  # ---- b. settings.json (JSON-aware: CloppyBk paths become LitDocBk paths)
  if [[ -f $OLD_SETTINGS && ! -f $NEW_SETTINGS ]]; then
    mig_say "move settings.json to $NEW_SETTINGS, rewriting $OLD_OUT paths to $NEW_OUT"
    if (( MIG_RUN )); then
      python3 -I -c '
import json, os, sys
src, dst, old_out, new_out = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
with open(src) as f:
    store = json.load(f)          # unreadable JSON stops the migration (mig_die below)
def rewrite(path):
    if path == old_out or path.startswith(old_out + "/"):
        return new_out + path[len(old_out):]
    return path
if isinstance(store.get("monitoredFolders"), list):
    store["monitoredFolders"] = [rewrite(x) if isinstance(x, str) else x
                                 for x in store["monitoredFolders"]]
for key in ("pngOutputFolder", "pdfOutputFolder"):
    if isinstance(store.get(key), str):
        store[key] = rewrite(store[key])
os.makedirs(os.path.dirname(dst), exist_ok=True)
with open(dst, "w") as f:
    json.dump(store, f, indent=2, sort_keys=True)
    f.write("\n")
' "$OLD_SETTINGS" "$NEW_SETTINGS" "$OLD_OUT" "$NEW_OUT" \
        || mig_die "cannot rewrite $OLD_SETTINGS (unreadable or unwritable)"
      rm -f "$OLD_SETTINGS" || mig_die "cannot remove the old $OLD_SETTINGS"
    fi
  elif [[ -f $OLD_SETTINGS && -f $NEW_SETTINGS ]]; then
    print -r -- "migrate: both settings files exist — keeping both ($OLD_SETTINGS left as it is)"
  else
    [[ -f $NEW_SETTINGS ]] && print -r -- "migrate: no old settings to move ($NEW_SETTINGS already in place)" \
                                    || print -r -- "migrate: no old settings to move (none existed)"
  fi
  if [[ -d $OLD_PREFIX ]] && (( MIG_RUN )); then
    # the folder itself goes only when nothing else is left in it
    if rmdir "$OLD_PREFIX" 2>/dev/null; then
      print -r -- "migrate: removed the empty $OLD_PREFIX"
    else
      print -r -- "migrate: kept $OLD_PREFIX (not empty — other files left as they are)"
    fi
  fi

  # ---- c. pause.json (the pause state survives the rename), then the old cache
  if [[ -f $OLD_CACHE/pause.json && ! -e $NEW_CACHE/pause.json ]]; then
    mig_say "move pause.json to $NEW_CACHE/pause.json"
    if (( MIG_RUN )); then
      mkdir -p "$NEW_CACHE" || mig_die "cannot create $NEW_CACHE"
      mv "$OLD_CACHE/pause.json" "$NEW_CACHE/pause.json" \
        || mig_die "cannot move pause.json to $NEW_CACHE"
    fi
  elif [[ -e $NEW_CACHE/pause.json ]]; then
    print -r -- "migrate: $NEW_CACHE/pause.json already exists — the old one goes with the old cache"
  fi
  if [[ -d $OLD_CACHE ]]; then
    mig_say "remove the old cache $OLD_CACHE"
    (( MIG_RUN )) && { rm -rf "$OLD_CACHE" || mig_die "cannot remove $OLD_CACHE"; }
  fi

  # ---- d. the output folder (files keep their old marker — still recognised, PLAN §0)
  if [[ -d $OLD_OUT && ! -e $NEW_OUT ]]; then
    mig_say "rename $OLD_OUT to $NEW_OUT (the files keep their old marker)"
    (( MIG_RUN )) && { mv "$OLD_OUT" "$NEW_OUT" || mig_die "cannot rename $OLD_OUT to $NEW_OUT"; }
  elif [[ -d $OLD_OUT && -e $NEW_OUT ]]; then
    print -r -- "migrate: $OLD_OUT and $NEW_OUT both exist — left both as they are (settings keep what step b wrote)"
  fi

  # ---- e. the old log stays (DECISIONS #34)
  if [[ -f $HOME/Library/Logs/cloppy.log ]]; then
    print -r -- "migrate: kept the old log $HOME/Library/Logs/cloppy.log (LitDoc writes $LOG)"
  fi
}

if [[ $MODE == print ]]; then
  print "LitDoc install plan (--print installs nothing):"
  print "  label:          $LABEL"
  print "  app:            $APP"
  print "  plist:          $PLIST"
  if (( TEST_LAYOUT )); then
    print "  watch folder:   $WATCH (test layout: --watch stays)"
  else
    print "  settings file:  $PREFIX/settings.json (LitDoc's Settings window, Cmd-,)"
  fi
  print "  agent stdout:   $STDOUT_LOG (the app's own log defaults to ~/Library/Logs/litdoc.log)"
  print "  program arguments:"
  print "    $BIN"
  if (( TEST_LAYOUT )); then
    print "    --watch"
    print "    $WATCH"
  fi
  for arg in "${EXTRA_ARGS[@]}"; do print "    $arg"; done
  if (( ! TEST_LAYOUT )); then
    print "  Cloppy → LitDoc migration (real layout only; nothing is done by --print):"
    migrate_from_cloppy
  fi
  print "  hand-started copies of the installed app are stopped before the agent starts"
  print "  (--print stops nothing; exact executable path, own uid, SIGTERM + ≤5 s wait):"
  if [[ -n $(running_pids_of "$BIN") ]]; then
    list_would_stop_at "$BIN" "LitDoc"
  else
    print "  none — $BIN is not running by hand"
  fi
  exit 0
fi

if (( TEST_LAYOUT )) && [[ $MODE == install && ! -d $WATCH ]]; then
  # A missing watched folder would make the app exit 66 in a launchd restart loop — refuse
  # before touching any running job (real layouts pass no --watch at all any more).
  echo "install.sh: refusing to install: --watch folder does not exist: $WATCH" >&2
  exit 1
fi

if [[ $MODE == uninstall ]]; then
  launchctl bootout "$GUI/$LABEL" 2>/dev/null || true   # out with the old job, if any
  # Remove ONLY what install.sh created (J07 QC #1): the app bundle, the plist, the test
  # layout's launchd.out — then the prefix only if it is empty now. A wrong --prefix can
  # cost at most a LitDoc.app-shaped bundle, never the folder's other contents.
  rm -rf "$APP"
  rm -f "$PLIST"
  (( TEST_LAYOUT )) && rm -f "$PREFIX/launchd.out"
  rmdir "$PREFIX" 2>/dev/null || true
  if (( ! TEST_LAYOUT )); then
    rm -rf "$HOME/Library/Caches/LitDoc"   # work/clipboard caches; a fixed path, never $PREFIX
  fi
  print "Uninstalled:"
  print "  booted out LaunchAgent $LABEL"
  print "  removed $APP"
  print "  removed $PLIST"
  (( TEST_LAYOUT )) && print "  removed $PREFIX/launchd.out"
  if [[ -d $PREFIX ]]; then
    print "  kept $PREFIX (not empty — other files left as they are)"
  else
    print "  removed $PREFIX (was empty)"
  fi
  (( TEST_LAYOUT )) || print "  removed ~/Library/Caches/LitDoc"
  print "  kept: the log ($HOME/Library/Logs/litdoc.log) and ~/Documents/LitDocBk"
  # J11: the settings (monitored/output folders) survive an uninstall — reinstalling
  # picks them up again. The file sits in $PREFIX, which the rmdir above spares whenever
  # it is not empty.
  print "  kept settings: $PREFIX/settings.json"
  exit 0
fi

# MODE == install. Order (audit A10 + J17 round 2): build → write the NEW plist to a
# temp file → lint it → only then migrate (real layout) → boot out the old job → install
# the app → move the plist into place → bootstrap. NOTHING old is touched until the new
# install is known good: a build that fails (exit non-zero) or a plist that does not lint
# (exit 65) leaves the old Cloppy fully intact — agent loaded, app, settings, cache and
# CloppyBk exactly as they were, no launchctl call at all. The migration still runs before
# the new agent starts (the old one must be gone before they could share the watched
# folder), and its own first failure stops the script with nothing further changed.

print "Building $BUILD_APP …"
"$SRC_DIR/build.sh" >/dev/null

# XML-escape a value that lands inside <string>…</string> (audit A10) — a path like
# 'R&D <1> "q"' would otherwise produce a malformed plist AFTER the old agent was gone.
xml_escape() {
  local s=$1
  s=${s//&/&amp;}
  s=${s//</&lt;}
  s=${s//>/&gt;}
  s=${s//\"/&quot;}
  s=${s//\'/&apos;}
  print -r -- "$s"
}

TMP_PLIST="$PLIST.tmp"
mkdir -p "${PLIST:h}" "${STDOUT_LOG:h}"

# J11: the real layout runs the binary alone — the app reads settings.json (Settings
# window). A test layout keeps --watch <dir> so the test agent never touches the real
# settings file, and appends the auto-isolated cache/log/optimized dirs below.
ARGS_XML="    <string>$(xml_escape "$BIN")</string>"
if (( TEST_LAYOUT )); then
  ARGS_XML+=$'\n'"    <string>--watch</string>"$'\n'"    <string>$(xml_escape "$WATCH")</string>"
fi
for arg in "${EXTRA_ARGS[@]}"; do
  ARGS_XML+=$'\n'"    <string>$(xml_escape "$arg")</string>"
done

cat > "$TMP_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$(xml_escape "$LABEL")</string>
  <key>ProgramArguments</key>
  <array>
$ARGS_XML
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key><false/>
  </dict>
  <key>StandardOutPath</key><string>$(xml_escape "$STDOUT_LOG")</string>
  <key>StandardErrorPath</key><string>$(xml_escape "$STDOUT_LOG")</string>
</dict>
</plist>
EOF

if ! plutil -lint "$TMP_PLIST" >/dev/null 2>&1; then
  echo "install.sh: the generated plist does not lint — nothing was changed, the old job keeps running:" >&2
  plutil -lint "$TMP_PLIST" >&2 || true
  rm -f "$TMP_PLIST"
  exit 65
fi

# (J17 round 2) Only NOW — with the build done and the new plist validated — is it safe to
# touch the old install: the migration boots out com.lez.cloppy and moves its files, and
# the old agent is gone before the new one starts below.
if (( ! TEST_LAYOUT )); then
  MIG_FOUND=0   # anything old left? (for the "nothing to migrate" note)
  [[ -e $OLD_PLIST || -d $OLD_APP || -f $OLD_SETTINGS || -d $OLD_CACHE || -d $OLD_OUT ]] && MIG_FOUND=1
  if (( MIG_FOUND )); then
    print "One-time Cloppy → LitDoc migration (every step printed; a failure stops the script):"
    migrate_from_cloppy
  else
    print "migrate: nothing to migrate from Cloppy (no old install found)"
  fi
fi

launchctl bootout "$GUI/$LABEL" 2>/dev/null || true   # only now is it safe to stop the old job

print "Installing app: $APP"
mkdir -p "$PREFIX"
rm -rf "$APP"
ditto "$BUILD_APP" "$APP"

mv -f "$TMP_PLIST" "$PLIST"

print "Installing LaunchAgent: $PLIST"
# (J20) A hand-started copy of the INSTALLED binary (Finder/Alfred/Spotlight — a label
# like application.com.lez.litdoc.<n>.<n>, untouched by the bootout above) holds the
# single-instance lock: stop it — exact executable path, own uid, printed, SIGTERM,
# ≤ 5 s wait — BEFORE the new agent starts, or the agent exits 75 every 10 s while the
# user keeps being served by the old code.
stop_running_at "$BIN" "LitDoc"
launchctl bootstrap "$GUI" "$PLIST"
print "Installed and started:"
print "  label:          $LABEL (RunAtLoad; KeepAlive restarts crashes, Quit stays quit)"
print "  app:            $APP"
print "  plist:          $PLIST"
if (( TEST_LAYOUT )); then
  print "  watch folder:   $WATCH"
else
  print "  settings file:  $PREFIX/settings.json (LitDoc's Settings window, Cmd-,)"
fi
print "  agent stdout:   $STDOUT_LOG"
plutil -p "$PLIST" >/dev/null   # the plist we just moved must parse
