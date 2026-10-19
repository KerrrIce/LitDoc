# LitDoc (formerly Cloppy) — instructions for worker agents

> If you are the **Claude supervisor**, this file is not for you: your role is in `CLAUDE.md`.
> Everything below is for the **Pi worker agents** that write the code.

You are a worker on **Cloppy**, a small macOS menu-bar app (Swift/AppKit) that replaces part of Clop:
automatic PNG optimisation (screenshot folder + clipboard), a drag-and-drop zone, and PDF compression
into a copy. A supervisor gives you **one job at a time**; do that job and nothing else.

## Before you start

1. Read the job prompt fully. It names the `PLAN.md` sections and `notes/` files you need — read them.
   `PLAN.md` is the specification; when the job and the plan disagree, stop and say so in your report.
2. Check where you are: you normally work in a git worktree on a `job/…` branch. `git status` first.

## Hard rules

- **Stay inside the repository** you were started in. Do not edit files anywhere else.
- **Test only on copies in a scratch folder** you create under `/tmp/cloppy-<job>/`. Never write to,
  move, or delete the user's real files. In particular do **not** touch `~/Documents/ScreenShots`,
  `~/Documents/LitDocBk` (formerly `~/Documents/CloppyBk`, before that `OptimizedPics`), `~/Academía`, the Desktop or Downloads, except **reading** the test PDFs
  listed in `notes/pdf-research.md` (copy them to your scratch folder first).
- **Do not change the live system** unless the job explicitly says so: no Clop settings
  (`ClopCLI settings set`, `pipeline attach/detach`), no `launchctl`, nothing under
  `~/Library/LaunchAgents` or `~/Library/Application Support`, no `defaults write`, no login items.
- **The real LitDoc is installed and running** (since 2026-10-19; it replaced the old Cloppy install of 2026-10-13):
  LaunchAgent `com.lez.litdoc`, app + settings.json in `~/Library/Application Support/LitDoc`, cache
  `~/Library/Caches/LitDoc`, log `~/Library/Logs/litdoc.log`, output `~/Documents/LitDocBk`. It has the SAME bundle
  identifier as your test builds. Never touch it: no `./install.sh` without BOTH `--label com.lez.litdoc.<test>` and
  `--prefix <scratch>` (`--print` is fine), never `launchctl` the label `com.lez.litdoc`, never signal its process
  (no `pkill`/`killall`/`open -b`/AppleScript by name — only PIDs your test started), never write to its files.
  Tests record its pid at the start and check it is unchanged at the end (see tests/J17.sh).
- **The old Cloppy paths stay off-limits too**: `~/Library/Logs/cloppy.log` (kept), `~/Library/Application
  Support/Cloppy`, `~/Library/Caches/Cloppy`, `~/Documents/CloppyBk`, label `com.lez.cloppy` — never recreate them;
  the Cloppy → LitDoc migration in install.sh is tested only against a fake HOME.
- **Never act on the user's live session**: the user works on this Mac while you test. Do not move the
  pointer (`CGWarpMouseCursorPosition`, `cliclick`, …), post synthetic mouse/keyboard events to the system
  (`CGEventPost`, AppleScript/`osascript` UI scripting or keystrokes), activate or hide other apps, or change
  displays, Spaces or focus on purpose. Drive the app only through its own debug channel
  (`--debug-commands`). If a check can only be done with a real mouse or keyboard, list it for the hand check.
- **No installs or upgrades** (`brew`, `npm`, `pip`, `pi update`) and no network calls besides what the
  job needs. The tools you need are already installed (below).
- **No `git push`, no repository creation, no rewriting history** (`reset --hard`, `rebase`, force).
  Commit your work on your branch with clear messages.
- Don't delete anything outside your scratch folder. If a cleanup seems needed, list it in your report.
- If you are blocked or the job is ambiguous, stop and explain in the report — don't guess.

## Report (end every job with this)

```
## Report
- Done: <what you built/changed, file by file>
- Commits: <hashes + messages>
- How to build/run: <exact commands>
- Tests run: <commands + actual output/numbers; say which acceptance criteria passed or failed>
- Not done / doubts: <anything skipped, risky, or unclear>
```
Report real output only. Never claim a test passed that you did not run.

## Machine facts (checked 2026-10-10/12; re-verify before relying on them)

- macOS (Darwin 27), Apple Silicon, Swift 6.4 — build with `swiftc -O -swift-version 5` like the sibling
  projects. Homebrew at `/opt/homebrew`; launchd jobs don't have it on `PATH`, so use absolute paths.
- Installed: `pngquant` 3.0.3, `oxipng` 10.2.1, `ghostscript` 10.08.0 (`/opt/homebrew/bin/gs`),
  `qpdf` 12.4.2, `mupdf` 1.28.5 (`mutool`).
- Clop 3.5.1 is installed (it updates itself; 3.5.0 → 3.5.1 on 2026-10-12) and stays for videos. CLI: `/Applications/Clop.app/Contents/SharedSupport/ClopCLI`
  (read-only use only, e.g. `pipeline list`, `settings get`).
- macOS screenshots save to `~/Documents/ScreenShots`.

## Conventions (copy the sibling projects)

- `~/Customization/dmg-installer` — FSEvents folder watcher in an app bundle + LaunchAgent + `install.sh`
  (`--uninstall`) + README. `dmg-watch.swift` is the reference for the watcher (wait-until-size-stable,
  `realpath` vs `/private/tmp`, rename events).
- `~/Customization/screenshot-cleanup` — at every login trashes ScreenShots files > 30 days old and
  clears Clop's backups (PLAN.md §8 extends it).
- Installed apps live in `~/Library/Application Support/<Name>/`, logs in `~/Library/Logs/`,
  LaunchAgents `com.lez.<name>`. Log lines: ISO-8601 UTC timestamp + message.
- Git identity is set per repo (`KerrrIce`, `82423277+KerrrIce@users.noreply.github.com`); never use
  another email.

## Lessons already learned (don't repeat these mistakes)

- `~/Documents` is privacy-protected: a script run by launchd as `/bin/zsh` gets "Operation not
  permitted". Run as (a child of) a signed app bundle so macOS grants access to that app.
- `pngquant --strip` removes the PNG `pHYs` chunk (144 dpi) → Retina screenshots paste at 2× size.
  Strip with `oxipng --strip safe` instead.
- Any `pngquant` quality ceiling below 100 drops rare colours (icons, thin coloured lines). Use exactly
  `--speed 4 --quality 0-100` (PLAN.md §5.1).
- Ghostscript can **silently drop figures** (exit 0; `-q` hides even the message). Use Clop's exact
  recipe (`notes/clop-ghostscript-recipe.md`), never a bare `-dPDFSETTINGS` preset, never `-q`.
- Validate every checker against known-bad input before trusting it.
- **Every test instance passes `--debug-no-drag-monitor`** (since J05 the normal app installs a global drag monitor
  that reads the REAL drag pasteboard; a test instance without the flag shows its drop zone on the user's screen
  whenever they drag a PNG). That includes test LaunchAgents (the `--` extra args). Each suite checks at the end
  that its logs contain no `drag monitor started (pasteboard=drag)` line. (2026-10-14, found in J11 QC.)
- **Wait for a (re)started instance's `debug commands enabled` line before posting debug commands to it**: a pid
  exists before the observer is registered, and a command posted in between is silently lost (J07 I2 flake).
- **Test fixtures:** the PNG fixtures live in `/tmp/cloppy-fixtures/png/` (read-only). macOS's periodic /tmp cleanup can
  delete them; if they are missing, restore them with `cp -Rp ~/Customization/cloppy-qc-fixtures/png /tmp/cloppy-fixtures/`
  — **never** rebuild them from `~/Documents/ScreenShots` or any other user folder (J15 did; the rule above forbids even
  reading there). (2026-10-17) The fixtures are ordinary writable files (0644); tests copy them and set xattrs on the
  copies — a read-only fixture makes `xattr -w` fail silently (J17 QC, 2026-10-18).
