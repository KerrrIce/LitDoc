#!/bin/zsh
# Builds Cloppy (build.sh), installs the app plus a LaunchAgent, and starts it (PLAN.md §6).
#
#   ./install.sh              real install: app in ~/Library/Application Support/Cloppy/,
#                             agent com.lez.cloppy in ~/Library/LaunchAgents, watching
#                             ~/Documents/ScreenShots; log ~/Library/Logs/cloppy.log
#   ./install.sh --uninstall  boot the agent out and remove ONLY what install.sh created
#                             (the app bundle, the plist, the test layout's launchd.out; the
#                             prefix only if empty then) plus the fixed cache path
#                             ~/Library/Caches/Cloppy; keeps the log and OptimizedPics
#   ./install.sh --print      show the resolved paths, label and ProgramArguments; install
#                             nothing, build nothing, touch nothing
#
# Test overrides (used by tests/J07.sh; with --prefix nothing is written outside the prefix
# and the folders given after `--`):
#   --label <label>   LaunchAgent label (default com.lez.cloppy)
#   --prefix <dir>    app at <dir>/Cloppy.app AND plist at <dir>/<label>.plist, i.e. NOT in
#                     ~/Library/LaunchAgents; the agent's stdout/stderr go to <dir>/launchd.out
#   --watch <dir>     watched folder (default ~/Documents/ScreenShots); must exist
#   -- <args…>        extra app arguments appended after --watch (e.g. --optimized-dir …,
#                     --cache-dir …, --log …, --debug-commands)
set -euo pipefail

SRC_DIR=${0:A:h}
BUILD_APP="$SRC_DIR/build/Cloppy.app"
LABEL=com.lez.cloppy
PREFIX="$HOME/Library/Application Support/Cloppy"
LAUNCHAGENTS="$HOME/Library/LaunchAgents"
WATCH="$HOME/Documents/ScreenShots"
LOG="$HOME/Library/Logs/cloppy.log"
MODE=install          # install | uninstall | print
TEST_LAYOUT=0         # 1 = --prefix given: app, plist and agent output live under $PREFIX
typeset -a EXTRA_ARGS

usage() {
  cat <<'EOF'
usage: ./install.sh [--print] [--uninstall] [--label <label>] [--prefix <dir>]
                     [--watch <dir>] [-- <extra app arguments…>]

  --print            show the resolved paths/label/ProgramArguments; install nothing
  --uninstall        boot out the agent; remove the plist, the app and the cache
  --label <label>    LaunchAgent label (default com.lez.cloppy)
  --prefix <dir>     test layout: app at <dir>/Cloppy.app, plist at <dir>/<label>.plist
                     (never ~/Library/LaunchAgents); agent output at <dir>/launchd.out
  --watch <dir>      watched folder (default ~/Documents/ScreenShots); must exist
  -- <args…>         extra app arguments appended after --watch
EOF
}

while (( $# )); do
  case $1 in
    --uninstall) MODE=uninstall; shift ;;
    --print) MODE=print; shift ;;
    --label)
      [[ $# -ge 2 ]] || { echo "install.sh: --label needs a value" >&2; exit 64; }
      LABEL=$2; shift 2 ;;
    --prefix)
      [[ $# -ge 2 ]] || { echo "install.sh: --prefix needs a value" >&2; exit 64; }
      PREFIX=$2; TEST_LAYOUT=1; shift 2 ;;
    --watch)
      [[ $# -ge 2 ]] || { echo "install.sh: --watch needs a value" >&2; exit 64; }
      WATCH=$2; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    --) shift; EXTRA_ARGS=("$@"); break ;;
    *) echo "install.sh: unknown option: $1 (see --help)" >&2; exit 64 ;;
  esac
done

# leading "~" in override values
PREFIX=${PREFIX/#\~\//$HOME\/}
WATCH=${WATCH/#\~\//$HOME\/}
LOG=${LOG/#\~\//$HOME\/}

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

# Refuse dangerous targets outright: a typo in --prefix/--watch must never delete, install
# into or watch /, the home directory, ~/Library or ~/Documents — and only Cloppy's own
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
check_target --watch "$WATCH"
if [[ $LABEL != com.lez.cloppy* ]]; then
  echo "install.sh: refusing: --label must start with com.lez.cloppy (got: $LABEL)" >&2
  exit 64
fi

APP="$PREFIX/Cloppy.app"
BIN="$APP/Contents/MacOS/Cloppy"
if (( TEST_LAYOUT )); then
  PLIST="$PREFIX/$LABEL.plist"       # never ~/Library/LaunchAgents in a test install
  STDOUT_LOG="$PREFIX/launchd.out"   # and the agent's output stays inside the prefix too
else
  PLIST="$LAUNCHAGENTS/$LABEL.plist"
  STDOUT_LOG="$LOG"
fi
GUI="gui/$(id -u)"

if [[ $MODE == print ]]; then
  print "Cloppy install plan (--print installs nothing):"
  print "  label:          $LABEL"
  print "  app:            $APP"
  print "  plist:          $PLIST"
  print "  watch folder:   $WATCH"
  print "  agent stdout:   $STDOUT_LOG (the app's own log defaults to ~/Library/Logs/cloppy.log)"
  print "  program arguments:"
  print "    $BIN"
  print "    --watch"
  print "    $WATCH"
  for arg in "${EXTRA_ARGS[@]}"; do print "    $arg"; done
  exit 0
fi

if [[ $MODE == install && ! -d $WATCH ]]; then
  # A missing watched folder would make the app exit 66 in a launchd restart loop — refuse
  # before touching any running job.
  echo "install.sh: refusing to install: --watch folder does not exist: $WATCH" >&2
  exit 1
fi

launchctl bootout "$GUI/$LABEL" 2>/dev/null || true   # out with the old job, if any

if [[ $MODE == uninstall ]]; then
  # Remove ONLY what install.sh created (J07 QC #1): the app bundle, the plist, the test
  # layout's launchd.out — then the prefix only if it is empty now. A wrong --prefix can
  # cost at most a Cloppy.app-shaped bundle, never the folder's other contents.
  rm -rf "$APP"
  rm -f "$PLIST"
  (( TEST_LAYOUT )) && rm -f "$PREFIX/launchd.out"
  rmdir "$PREFIX" 2>/dev/null || true
  if (( ! TEST_LAYOUT )); then
    rm -rf "$HOME/Library/Caches/Cloppy"   # work/clipboard caches; a fixed path, never $PREFIX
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
  (( TEST_LAYOUT )) || print "  removed ~/Library/Caches/Cloppy"
  print "  kept: the log ($HOME/Library/Logs/cloppy.log) and ~/Documents/OptimizedPics"
  exit 0
fi

print "Building $BUILD_APP …"
"$SRC_DIR/build.sh" >/dev/null

print "Installing app: $APP"
mkdir -p "$PREFIX"
rm -rf "$APP"
ditto "$BUILD_APP" "$APP"

ARGS_XML="    <string>$BIN</string>
    <string>--watch</string>
    <string>$WATCH</string>"
for arg in "${EXTRA_ARGS[@]}"; do ARGS_XML+=$'\n'"    <string>$arg</string>"; done

mkdir -p "${STDOUT_LOG:h}"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
$ARGS_XML
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key><false/>
  </dict>
  <key>StandardOutPath</key><string>$STDOUT_LOG</string>
  <key>StandardErrorPath</key><string>$STDOUT_LOG</string>
</dict>
</plist>
EOF

print "Installing LaunchAgent: $PLIST"
launchctl bootstrap "$GUI" "$PLIST"
print "Installed and started:"
print "  label:          $LABEL (RunAtLoad; KeepAlive restarts crashes, Quit stays quit)"
print "  app:            $APP"
print "  plist:          $PLIST"
print "  watch folder:   $WATCH"
print "  agent stdout:   $STDOUT_LOG"
plutil -p "$PLIST" >/dev/null   # the plist we just wrote must parse
