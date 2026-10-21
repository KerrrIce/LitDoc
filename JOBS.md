# Cloppy — job log

Maintained by the Claude supervisor (see `CLAUDE.md`). One entry per job, newest at the bottom.
Job list and acceptance criteria: `PLAN.md` §10 and §9.

| Job | Branch | Worker (agent id) | Started | Status | QC verdict / notes |
|---|---|---|---|---|---|
| J00 smoke test | `job/00-smoke` | 5d6f7df2 | 2026-10-12 | merged | pass, 1 round |
| J01 skeleton | `job/01-skeleton` | 7da7e797 | 2026-10-12 | merged | pass, 2 rounds (log not O_APPEND) |
| J02 PNG optimiser + watcher | `job/02-png` | 011ba217 | 2026-10-12 | merged | pass, 2 rounds (8 robustness fixes) |
| J03 result cards | `job/03-cards` | 87ea65dd | 2026-10-12 | merged | pass, 2 rounds (card memory leak) |
| J03b card Share + ⌘C + Clop-like layout | `job/03b-card-actions` | c4dd0eb2 | 2026-10-12 | merged | pass, 4 rounds — user hand check pending |
| J03c share/QL placement, triple-click, Open button | `job/03c-share-anchor` | 021cbc39 | 2026-10-12 | merged | pass, 2 rounds — user hand check pending |
| J03d hand-off, tiny anchor, drag fix, immediate cards | `job/03d-share-handoff` | fcf97408 | 2026-10-12 | merged | pass, 2 rounds — user hand check pending |
| J03e close button + share-target fix + click opens | `job/03e-close-localsend` | 0159fe56 | 2026-10-13 | merged | pass, 2 rounds — user hand check pending |
| J02b screenshots → copy in OptimizedPics (+ LocalSend Open With) | `job/02b-copy-mode` | a6cc0015 | 2026-10-13 | merged | pass, 2 rounds — user hand check pending |
| J04 clipboard watcher | `job/04-clipboard` | 8823c9fd | 2026-10-13 | **deferred, stopped** | user: screenshots only for now |
| J07 menu bar + install.sh + README | `job/07-menubar-install` | eb638cd5 | 2026-10-13 | merged | pass, 2 rounds (unsafe rm -rf prefix; README cut-over) |
| J09 cleanup: OptimizedPics + Cloppy caches | `job/09-optimizedpics` (screenshot-cleanup repo) | 6174a8a8 | 2026-10-13 | merged + installed | pass, 2 rounds (README claim) |

<!-- Entry template, add below for each job:

## JNN — <name>
- Brief: <one line, or link to the prompt>
- Worker: pi/zai/glm-5.3 (max), agent <id>, worktree <path>
- Rounds: <n> (follow-ups: <what was wrong>)
- QC: build <ok/fail>; tests <commands + numbers>; side effects <none / list>; visual <ok / user checked>
- Merged: <commit> on <date>
-->

## Phase 0 — supervisor (2026-10-12)
- `git init -b main`, repo identity KerrrIce, `.gitignore` (`.DS_Store`, `build/`), docs committed as `f0d66f9`.
- Baselines for side-effect checks in `/tmp/cloppy-qc/` (Clop pipelines + defaults, `launchctl`, listings of
  the protected folders); check script `/tmp/cloppy-qc/side-effects.sh`.
- `pi --list-models glm`: newest is still `glm-5.3` (no 5.4).
- Paseo `create_workspace` worktree mode fails for this repo (daemon cached it as non-git before `git init`);
  workaround: manual `git worktree add` under `~/Customization/cloppy-worktrees/` + local workspace (see `CLAUDE.md`).

## J00 — smoke test
- Brief: write `pi`/`swiftc`/`pngquant`/`oxipng`/`gs` versions + an `AGENTS.md` quote into `SMOKE.md`, commit.
- Worker: pi/zai/glm-5.3 (max), agent 5d6f7df2, worktree `~/Customization/cloppy-worktrees/job-00-smoke`
- Rounds: 1. Took ~1 min. Pi starts fine through Paseo now (no `spawn pi ENOENT`), reads `AGENTS.md`, commits
  with the repo identity.
- QC: diff = `SMOKE.md` only; versions re-run by supervisor and identical (pi 0.87.1, Swift 6.4, pngquant 3.0.3,
  oxipng 10.2.1, gs 10.08.0); side effects none (`side-effects.sh` all OK).
- Merged: `028f45d` on 2026-10-12

## J01 — project skeleton
- Brief: `build.sh` (swiftc → ad-hoc signed `build/Cloppy.app`, LSUIElement), `Config` (launch args `--watch`,
  `--optimized-dir`, `--cache-dir`, `--log`, `--show-in-screenshots`, `--print-config`, `--help`), `Log`, clean
  SIGTERM/SIGINT shutdown.
- Worker: pi/zai/glm-5.3 (max), agent 7da7e797, worktree `~/Customization/cloppy-worktrees/job-01-skeleton`
- Rounds: 2. Follow-up: the log was opened without O_APPEND, so another writer's line was overwritten
  (reproduced: an external `echo >>` line lost its first half). Fixed with `open(O_WRONLY|O_APPEND|O_CREAT|O_CLOEXEC)`.
- QC (supervisor script `/tmp/cloppy-qc/J01/qc.sh`, run twice): build rc 0, no compiler warnings; Info.plist keys ok;
  `Identifier=com.lez.cloppy`, `Signature=adhoc`, `codesign --verify --strict` 0; `--print-config` prints defaults
  under /Users/lez and creates nothing; tilde/relative paths expanded, `--watch` realpath'd to /private/tmp;
  SIGTERM → exit 0 + `stopped (signal 15)`; SIGINT → `stopped (signal 2)`; `open -n -g` → `type="UIElement"`;
  errors: missing watch folder 66, unknown arg 64 (usage on stderr), missing value 64, `--help` 0; append test
  keeps the external line intact; nothing left running; side effects none.
- Merged: `19f1926` on 2026-10-12

## J02 — PNG optimiser + folder watcher (headless)
- Brief: `PNGOptimizer` (§5.1; in-place + copy modes), `FolderWatcher` (§4) on a scratch folder, results to the
  pasteboard (`--pasteboard <name>` for tests), `--tools-dir`, `--rescan-interval`, `--debug-no-fsevents`,
  one-shot `--optimise-copy`; tests in `tests/J02.sh`. Fixtures: read-only copies in `/tmp/cloppy-fixtures/png/`.
- Worker: pi/zai/glm-5.3 (max), agent 011ba217, worktree `~/Customization/cloppy-worktrees/job-02-png`
- Rounds: 2. Follow-up (8 points): IEND-gated hand-off (a half-written file gave a spurious error), failure
  memory (missing tools → an error every rescan for 10 min), changed-during-optimisation guard, restore the
  backup if the in-place write fails, single-line log, stream restart outside the FSEvents callback +
  WatchRoot + release, tool stdout → /dev/null, no "ignored: already optimised" echo of our own writes.
- QC: build ok, no warnings. `tests/J02.sh` run by supervisor: 49/49 (round 1), 54/54 (round 2).
  Reference screenshot 486,642 → 133,724 B (−73 %), sha256 `0c550f9e…` = supervisor's own run of the exact
  commands; 3138×662, 144 dpi, inode + birth time + 7 xattrs kept. 1:1 crops (traffic lights, blue icons,
  avatar, purple badge, dark panel): no visible difference; whole image mean abs diff 0.11/255.
  Extra supervisor tests: PNG with junk after IEND → optimised after the 10 s fallback (133,724 B); watched
  folder renamed away and back → 2 stream restarts, next PNG optimised. Read-only PNG → "cannot set xattr"
  error, file untouched (correct; message to include errno → folded into J03).
  Side effects none; fixtures unchanged; general pasteboard changeCount unchanged during the test run (332; later
  336 — not Cloppy: every run with pasteboard code used a test pasteboard; likely the user copying / Clop).
- Merged: `d228986` on 2026-10-12

## J03 — result cards
- Brief: `ResultCards` (§5.4) for folder-PNG results and errors: non-activating NSPanels + SwiftUI, bottom-right
  stack (16 pt margins, 340 pt wide, 8 pt gaps, newest at bottom, max 5), 8 s auto-hide paused on hover,
  Restore original / Show in Finder / Copy / Close, thumbnail drag-out, `sharingType = .none` unless
  `--show-in-screenshots`; debug channel `--debug-commands` (distributed notification `com.lez.cloppy.debug`:
  dump / snapshot / action / hover / drag) because screenshots don't work from the Paseo session. Also errno
  text in xattr errors.
- Worker: pi/zai/glm-5.3 (max), agent 87ea65dd, worktree `~/Customization/cloppy-worktrees/job-03-cards`
- Rounds: 2. Follow-up: closed cards were never freed (Card ↔ hosting view ↔ CardView retain cycle, full-size
  decoded thumbnail each). Supervisor measurement (`/tmp/cloppy-qc/J03/leak.sh`, 30 results): footprint
  8.3 → 67.5 MB (5 cards) → 284.7 MB (30 results, all hidden). After the fix (weak model→card link, ImageIO
  thumbnails at 64 pt × scale): 8.5 → 19.5 → 20.5 MB.
- QC: build ok, no warnings; `tests/J03.sh` 57/57 (round 1), 61/61 (round 2, incl. C16 memory and J02 54/54).
  Snapshots checked visually: optimised (`146 KB → 40 KB (−73 %)`), Restored original (Restore greyed),
  Already optimal (Restore greyed), error (`cannot set xattr …: Permission denied`, Close only) — layout clean,
  thumbnails sharp. Side effects none; general pasteboard changeCount unchanged (336).
- Not checkable here (no Screen Recording, no synthetic mouse): real hover pause, button clicks, thumbnail
  drag-out, Show in Finder, on-screen look → user check at the Phase 2 gate (`/tmp/cloppy-qc/demo-cards.sh`).
- Merged: `7d13559` on 2026-10-12

## Phase 2 gate — user feedback (2026-10-12)
- "Already optimal" cards: keep Restore greyed out. Error cards: keep the technical message.
- New: a **Share** button with AirDrop, Mail, Blip, LocalSend (all four are share extensions on this Mac:
  `com.apple.share.AirDrop.send`, `com.apple.share.Mail.compose`, `net.blip.macos.share`,
  `org.localsend.localsendApp.ShareExtension`).
- New: click a card + ⌘C copies its image/PDF → the Copy button is dropped. PLAN.md §2/§5.4 updated (`f6c51bb`).
- The manual demo check (hover, clicks, drag-out, Show in Finder) is still to be reported by the user → repeat it
  with the J03b build.
- Second request (2026-10-12): **Clop-like** card — picture as background, buttons float on it on hover; click =
  collapse the overlay (clean picture) + select; Space = Quick Look; double-click = open in Preview; drag right =
  close (no Close button; a drag starting in another direction is still the file drag-out). PLAN.md §5.4 rewritten
  (`553e47d`), based on Clop's `FloatingResult.swift` (196×148 pt card), downloaded to `/tmp/cloppy-qc/clop-src/`.
- J03b round 1 (Share menu + click/⌘C, old layout): worker 77/77; scope ok (Sources/, tests/ only); system share
  services for a PNG: AirDrop, Mail, Messages, Notes, Blip, LocalSend (ids `com.apple.share.AirDrop.send`,
  `com.apple.share.Mail.compose`, `net.blip.macos.share`, `org.localsend.localsendApp.ShareExtension`). Not
  merged yet: round 2 (the Clop-like redesign) sent to the same agent; full QC after round 2.
- J03b round 2 (Clop-like redesign): worker 90/90 (6 earlier runs disturbed by the user's live clipboard/mouse use);
  supervisor re-run 90/90 (C16 36.4 MB with 5 cards, growth 0.7 MB over 20 results). Snapshot review
  (`/tmp/cloppy-qc/J03b-sheet.png`): layout right, but the hover veil is only an NSVisualEffectView (not drawn by
  cacheDisplay → no dimming in snapshots; white icons on light pictures barely legible) and the rest gradient is
  weak. Quick Look / Blip / LocalSend activate Cloppy and never return focus. → round 3: black tint under the
  material, stronger bottom gradient, return focus to the previous app; new C27 (hover darker than rest).
- Side-effect check 2026-10-12 15:20: 8 new screenshots in ~/Documents/ScreenShots — the user's own (none has
  Cloppy's tag; some carry Clop's tag, large ones without it = Clop's 5-file limit). Clop self-updated 3.5.0 →
  3.5.1 (AGENTS.md updated). Baselines refreshed; side-effects.sh ignores Clop's launch counters.
- J03b round 3: worker 91/91 (C27 hover luma 0.2014 vs rest 0.4185). Snapshots now dimmed on hover, legible.
  Supervisor run: 89/91 — C25 failed because the whole stack jumped screens (x 1498 → −212) when the user moved
  the pointer to the other display: layoutStack() re-reads the pointer's screen on every re-layout, so in real use
  the stack hops screens whenever a card auto-hides. → round 4: choose the stack's screen only when a new card
  arrives; keep it for removals/swipes/refits; fall back if that screen disconnects.
- J03b round 4 (sticky stack screen, by display ID; re-anchor on disconnect): worker 91/91; supervisor 91/91
  (C25 frames stable, C27 0.2123 vs 0.4310, C16 35.5 MB / growth 1.0 MB, J02 54/54). Side effects none.
- Merged: `60d9633` on 2026-10-12. Still to be checked by the user by hand: real hover on light pictures, drag right
  (close) vs. drag out (file), Space Quick Look + focus return, double-click Preview, each share target (AirDrop,
  Mail, Blip, LocalSend), a physical ⌘C, two-screen behaviour.

## User hand check of J03b (2026-10-12) — first findings
- **Bug**: Share → AirDrop: the AirDrop window was centred on the card in the bottom-right corner and hung ~100 pt off
  the right/bottom edges (CGWindowList: Cloppy windows 1376,852 440×340 vs card 1498,948 on a ~1710 pt screen);
  buttons unreachable, could not send or close. Supervisor stopped the demo app (SIGTERM) → window gone.
- Demo log: 5 "open … with Preview" within 3 s → triple clicks count as extra double-clicks.
- → J03c: transparent share anchor window centred on the stack's screen; Preview only on clickCount == 2.
- User asked whether the real screenshot folder is watched: not yet (J08, gated). The demo
  (`/tmp/cloppy-qc/demo-cards.sh`) now also copies each NEW screenshot into its scratch folder (originals untouched).
- Blip's and LocalSend's share sheets appear on another display (user has 3 displays) → J03c round 2 (anchor
  window key + centred on the stack's screen). User also asked for an **Open** button (default app) → J03c round 2.
- Not yet reported: hover, ⌘C, Space, drag right/out, Mail, Restore.
- J03c round 1: transparent click-through `ShareAnchor` panel (480×360, centred on the stack screen, use count,
  10-min safety timeout) returned as source window/frame for all four services; Preview only on clickCount == 2.
  Worker 95/95 (C28 anchor centred inside visible frame; C29 one Preview line for 2 and 3 clicks). → round 2:
  sheets/Quick Look on the stack's display (user: Blip, LocalSend and a window opened on the built-in display
  after clicking on the external one), Open button (default app).
- J03c round 2: anchor panel can become key (made key after activation for Blip/LocalSend), Quick Look centred on
  the stack screen, Open button (default app). Worker 100/100. **Process issue**: for a multi-display check the
  worker warped the user's live pointer (CGWarpMouseCursorPosition, in a /tmp scratch script, not committed) and
  restored it at exit even after the user had moved it → new hard rule in AGENTS.md (`5eddc38`): never move the
  pointer / post synthetic input / change focus on the live session.
- Supervisor QC: snapshot sheet `/tmp/cloppy-qc/J03c-sheet.png` (4-button row fits, Restore greyed where nothing to
  restore); `tests/J03.sh` 99/100 — only C14-general-untouched (general changeCount 393 → 395 during the 20-min run:
  the user copying / Clop; tests write only to the test pasteboard). Side effects none from Cloppy (new
  screenshots untagged; Blip received a phone JPEG; Clop settings window moved) — baselines refreshed.
- Merged: `e02d501` on 2026-10-12.

## User hand check of J03c (2026-10-12)
- ⌘⇧3 gave 3 files (one per display: 3420×2224 built-in, 2880×5120 portrait, 5120×2880 5K) — macOS behaviour, not
  Cloppy. User: **leave as is** (PLAN.md §2).
- Mail: works. AirDrop: centred on the right display but with a big "shadow area" underneath → investigating
  (screenshot / window list requested from the user).
- Blip: "Loading items…" sheet centred on the right display, then Blip's own window on the built-in display; log
  `share Blip failed: The operation was cancelled.` ~1 s later. LocalSend: "refuses to open"; log `shared` in the
  same second, then `focus returned to <previous app>`. LocalSend's extension has no UI (principal class
  ShareController) → hands off to the LocalSend app; Cloppy doesn't yield activation and then re-activates the
  previous app. → J03d: yield activation to `net.blip.macos` / `org.localsend.localsendApp`, no focus return for
  those two. Placing Blip's/LocalSend's own windows is up to those apps (no Accessibility API).
- AirDrop "shadow area" (user screenshot): grey translucent rectangle 960×722 px = 480×361 pt = the ShareAnchor's
  frame, picker centred on it, visible in a normal screenshot → the system dims the share's source window. → tiny
  (2×2 pt) centred anchor (queued as J03d round 2). User: Blip/LocalSend windows — let the apps decide (drop the
  anchor-key trick). User also asked for cards to appear immediately with a filling progress ring (PLAN.md §5.4,
  `df3b310`) → J03d round 2. Timing on copies: 3420×2224 10.8 MB → pngquant 0.94 s + oxipng 1.04 s; 3138×662 →
  0.19 s + 0.26 s.
- User: drag right to close "does not work at all, gets stuck at the edge". Cause: mouseDragged uses
  locationInWindow while the window moves with the pointer → dx never accumulates. C25 used the `swipe` debug path,
  which bypasses the event handler — the test didn't cover the real path. → J03d round 2 item C: screen
  coordinates + C37 through synthetic in-process NSEvents against the moving panel (must fail on the old code).
- Lesson: debug commands that skip the real event path can hide event-handling bugs; require at least one check per
  gesture that goes through sendEvent with realistic coordinates.
- J03d round 1: yield activation to Blip/LocalSend, no focus return for them, `share-plan` debug command (C32);
  worker 104/104. **Process issue**: tests/J02.sh:93 and tests/J03.sh:158 run `pkill -x Cloppy` → killed the
  user's running demo during their hand check (and would kill the installed app after J08). → round 2 item D:
  tests kill only the PIDs they started. Round 2 also: tiny anchor (A), no anchor-key for Blip/LocalSend (B),
  drag-right fix + real-event test C37 (C), cards appear immediately with progress ring (1–5, C33–C36).
- J03d round 2: worker 125/125 (three earlier runs found real bugs, fixed). C37 evidence: with the old drag math a
  30 pt drag moved the card 15 pt and 120 pt never closed it; now springs back / closes / file-drag as specified.
  Supervisor run 125/125: card 0.10 s after the mv (C34), running ring 0.45 → 0.57, one card per file, closing while
  running still optimises + copies, anchor 2×2 centred, C16 57.1 MB with 5 cards / −2.8 MB growth, J02 54/54.
  Running-card snapshots OK (`/tmp/cloppy-qc/J03d-running.png`). Tests contain no pkill/killall any more.
  Side effects: none from Cloppy (new screenshots untagged; Finder .DS_Store files). Baselines refreshed.
- Merged: `89ff92d` on 2026-10-12.

## User hand check of J03d + decisions (2026-10-13)
- LocalSend still doesn't respond. Demo log: `share LocalSend shared`, never `handed off to …` → finishShare's
  objc_getAssociatedObject on the delegate's NSSharingService returns nil (macOS hands back another object), so the
  hand-off branch never runs (C32 tested only the decision, not the delegate path). → J03e item 2.
- Drag right to close still "stuck at the edge": the pointer itself stops at the screen's right edge (no display to
  the right of the built-in; card 16 pt from the edge). User: replace it with a red ⓧ close button top-left. → J03e.
- Markup: Cloppy's Quick Look shows no Markup button (user). The Markup editor is the action extension
  `com.apple.MarkupUI.Markup` (ui-services, editor role) — only reachable through private NSExtension API. User chose:
  **click opens** (default app), remove the Open button; via AskUserQuestion: **drop ⌘C and Space** (and selection,
  double-click, click-to-collapse).
- User: **screenshots → optimised copy in ~/Documents/OptimizedPics, original in ScreenShots untouched** (Restore =
  copy the original). PLAN.md §1/§2/§5.2/§5.4 rewritten (`642c766`).
- User: extend screenshot-cleanup to OptimizedPics now (OK given after the exact effect was explained: 0 files
  trashed today, 32 Clop backups deleted as at every login, possible new Documents prompt, rollback) → J09
  dispatched in a worktree of the screenshot-cleanup repo; the supervisor installs after QC.

## J09 — screenshot-cleanup: OptimizedPics + Cloppy caches (done early, user OK 2026-10-13)
- Brief: cleanup.sh also trashes OptimizedPics files born > 30 days ago (same rule as ScreenShots) and empties
  ~/Library/Caches/Cloppy/{backups,clipboard}; paths/trash command overridable for tests; README; no install by worker.
- Worker: pi/zai/glm-5.3 (max), agent 6174a8a8, worktree of the screenshot-cleanup repo.
- Rounds: 2 (README claimed the copies "can always be regenerated … loses nothing" — false, originals age out too).
- QC: `tests/cleanup-test.sh` 17/17 (re-run by supervisor); real-path DRY_RUN: would delete 32 Clop backups, nothing
  old enough to trash, Cloppy caches missing (skipped).
- Merged `612f356` in ~/Customization/screenshot-cleanup (not pushed). **Installed by the supervisor** (`./install.sh`,
  2026-10-13 05:07Z): RunAtLoad run exit 0; log `deleted 32 Clop backup(s)` + 2 `skipped … missing`; ScreenShots 53 → 53
  entries, OptimizedPics 0 → 0, Clop backups 32 → 0; no Documents prompt needed (folders read fine). Rollback:
  `git revert 612f356` + `./install.sh`, or `./install.sh --uninstall`.
- J03e round 1: ⓧ close button (AppKit sibling view over the hosting view — inside NSHostingView it didn't draw),
  drag-to-close removed (drag = file drag-out in any direction), share target remembered on the card (fallback match
  by extension id/title), `yielded to` log, debug `close-click` (real event path) and `share-finish` (fresh service
  instance; C39 fails on the old code: `share LocalSend shared` / `share Blip failed: …cancelled`). Worker 134/134.
  Snapshots (`/tmp/cloppy-qc/J03e-hover.png`): ⓧ visible top-left on error, done and running cards. → round 2:
  click opens (default app), remove Open/⌘C/Space/selection/double-click/collapse; `--debug-dry-open`.
- J03e round 2: click on a done card opens with the default app (`--debug-dry-open` for tests); removed Open button,
  selection/key panel, ⌘C, Space/Quick Look (+ FocusReturn), double-click, click-to-collapse. Worker 116/116;
  supervisor 116/116 (C40 click/real-click open, running/error click nothing; C38 ⓧ; C39 hand-off; C16 43.8 MB /
  +2.5 MB; J02 54/54). Snapshot `/tmp/cloppy-qc/J03e-hover2.png`: ⓧ + 3 centred buttons. Side effects none.
- Merged: `e8fd397` on 2026-10-13.
- LocalSend after J03e: log shows `yielded to …`, `shared`, `handed off to …`, `activated org.localsend.localsendApp`,
  yet nothing appears → LocalSend's share extension doesn't deliver on this Mac. LocalSend.app declares document
  types `public.data`/`public.content` (extensions `*`); user ran `open -a LocalSend <png>` → "opened LocalSend
  instantly" → LocalSend item will open the file with LocalSend.app instead of the extension (queued after J02b).
- Blip's "Loading items…" box = macOS's share-extension host sheet (not Blip's app, not Cloppy). Blip also declares
  a Service "Blip…" (NSSendTypes public.content/url) → asked the user to try Finder → Services → Blip… .
- User: Finder → Services → Blip… also shows "Loading items…" → the box is Blip's own UI, not the share sheet.
  Blip stays on its share extension; nothing to change.
- User confirmed `open -a LocalSend <png>` lists the screenshot in LocalSend, ready to send → brief
  `/tmp/cloppy-qc/briefs/J02b-round2-localsend.md` queued for the J02b agent after round 1.
- J02b round 1: folder mode = `.folderCopy` (original tagged, copy in --optimized-dir + on the pasteboard, no backups,
  Restore = original to the clipboard), same-folder guard (exit 64). Worker J02 66/66, J03 117/117 (re-runs flapped only
  on the general-pasteboard canaries while the user's demo/Safari copied). Review finding: the original is tagged
  BEFORE the copy is written → a failed copy write (disk full / no OptimizedPics access) leaves the screenshot marked
  done without a copy, never retried. → round 2: write copy, then tag original (delete copy if tagging fails); T7d;
  plus LocalSend via Open With (brief J02b-round2-localsend).
- J02b round 2: copy written first, original tagged after (copy removed if tagging fails; T7d unwritable opt/ →
  original untagged, retried after chmod + touch); LocalSend via NSWorkspace open with LocalSend.app (`share-pick` dry,
  C41). Worker J02 75/75, J03 120/120. Supervisor: own check `/tmp/cloppy-qc/J02b/orig.sh` — original sha/size/birth/
  mtime/xattrs unchanged + marker, copy 133,724 B in opt/; `tests/J03.sh` 120/120 (incl. J02 75/75, C5 Restore =
  original on the pasteboard, C15 nothing in opt/, C41, C16 45.4 MB / +5.3 MB). Side effects none (Blip/LocalSend
  download folders = the user's own transfers; real OptimizedPics still empty).
- Merged: `97ae808` on 2026-10-13.

## J04 — clipboard watcher (started 2026-10-13)
- User (AskUserQuestion): optimised clipboard images are **also saved in OptimizedPics**; start J04 now (tests use a
  named test pasteboard only; the real clipboard is read only when the user runs the demo — warn first).
- PLAN.md §5.2 Clipboard rewritten (`c154a6d`): result → OptimizedPics file + clipboard, only if the clipboard still
  holds what Cloppy read (changeCount unchanged); original kept in the cache for Restore.
- User, minutes later: "The workflow does not monitor clipboard. For now only monitor screenshot." → agent cancelled
  while still reading the code (no commits, no changes, no test processes); worktree, branch and Paseo project
  removed. PLAN.md: clipboard deferred (§1, §2, §5.2, §10); new open question §3 for the cut-over: keep Clop's
  clipboard optimiser on or switch it off?

## J07 — menu bar, installer, README (started 2026-10-13)
- User chose "install screenshots first": J07 now, then J08 (real install + Clop cut-over for ScreenShots only —
  needs the user's OK; Clop's drop zone stays on until Cloppy has one; Clop's clipboard optimiser = open question §3).
- Brief adds: pause semantics (files added during a pause stay untouched), single-instance lock per cache dir (exit 75),
  install.sh test overrides (`--label/--prefix/--watch/--`, plist under /tmp, `launchctl bootstrap` of the test label
  only), `--print` for the real defaults, tests J07 (M1–M4, L1, I1–I3).
- J07 round 1: worker 53/53 (incl. J02 75/75, J03 120/120); nothing installed for real. Review: install.sh
  `--uninstall` did `rm -rf "$PREFIX"` (a wrong --prefix could delete far more) → round 2: remove only installed files,
  rmdir if empty, refuse /, $HOME, ~/Library, ~/Documents, non-com.lez.cloppy labels, test I4 with a fake HOME.
  README cut-over listed drop-zone/clipboard switches → round 2: screenshots-first cut-over = only detach the
  ScreenShots automation.
- 2026-10-13: **Clop is not running** (`ClopCLI settings get` → "Clop is not running"); its ScreenShots automation
  (`optimise -> copyToClipboard(format: imageData)`) is still attached, so the user's screenshots are currently not
  optimised by anyone, and Clop would optimise originals in place again when restarted → J08 must detach it.
- J07 round 2: uninstall removes only Cloppy.app/plist/launchd.out + rmdir if empty; guard refuses /, $HOME, ~/Library,
  ~/Documents, foreign labels (I4 under a fake HOME); README cut-over = detach ScreenShots only. Worker 60/60.
  Supervisor: `./install.sh --print` shows the real plan (app ~/Library/Application Support/Cloppy/Cloppy.app, plist
  ~/Library/LaunchAgents/com.lez.cloppy.plist, args = binary + --watch /Users/lez/Documents/ScreenShots, log
  ~/Library/Logs/cloppy.log); `tests/J07.sh` 60/60 (M2 pause semantics, L1 lock exit 75, I2 launchd test label:
  running, kill -9 → restarted, quit → stays quit, uninstall clean; I4; J02 75/75; J03 120/120; I3 nothing left).
- Merged: `3473388` on 2026-10-13.


## J08 — real install + Clop cut-over for ScreenShots (in progress, 2026-10-13)
- User approved: "Yes, install now"; Clop clipboard optimiser: "Switch it off" (answers PLAN §3).
- Clop before/after saved in `/tmp/cloppy-qc/J08/` (before-pipelines.txt, before-defaults.txt, after-clop-defaults.txt).
- `ClopCLI pipeline detach --source /Users/lez/Documents/ScreenShots --type image --all` → removed 1 pipeline.
  `ClopCLI settings set enableClipboardOptimiser false` failed (Clop not running, exit 64) → key verified in Clop's
  binary, then `defaults write com.lowtechguys.Clop enableClipboardOptimiser -bool false`. Diff = exactly that plus the
  ScreenShots removals; videoDirs still `~/Desktop`.
- `./install.sh` from `bffdbae`: launchctl state running, pid 62668. Log shows only `started …` — waiting for the
  user's Allow on the Documents prompt, then a test screenshot.
- Rollback: `./install.sh --uninstall`; `ClopCLI pipeline attach 'optimise -> copyToClipboard(format: imageData)'
  --source '~/Documents/ScreenShots' --type image --skip-optimisation`; `defaults write com.lowtechguys.Clop
  enableClipboardOptimiser -bool true`.

## AUDIT-1 — independent code audit (2026-10-13)
- User: "Dispatch gpt-6-sol xhigh for an independent code audit, write into a markdown file." Paseo `codex/gpt-6-sol`,
  thinking xhigh, mode auto (Codex sandbox), worktree `job/audit-1` at `bffdbae`. Brief `/tmp/cloppy-qc/briefs/AUDIT1.md`:
  read-only on code, no live install/Clop/launchctl/real folders/general pasteboard, scratch `/tmp/cloppy-audit/`.
- Approved two sandbox escalations: `./build.sh` (module cache), one scratch watcher instance (symlinks checked: all
  inside /tmp/cloppy-audit; named pasteboard; own PID only). Codex could not `git commit` (worktree gitdir outside its
  sandbox) → supervisor committed.
- Result: `notes/audit-2026-10-13-gpt-6-sol.md`, 13 findings. Supervisor QC (section at its end): A01 reproduced
  independently (symlink target stripped via `--optimise-copy`, 133,748 → 133,724 B; the live watcher skips symlinks;
  matters for J05), A02–A12 confirmed in code with lower live severity for most, A13 rejected (PLAN §5.4 already
  documents LocalSend via Open With). No fixes dispatched yet.
- Merged: `b4af399` on 2026-10-13.

## J10 — audit fixes (started 2026-10-13)
- User: "permission granted. You can send the fix job now." (approved: A01, A03, A04, A05, A02, A06; supervisor added
  the small A09 and A10 in the same code, plus silencing the "stack screen disconnected" log line when no card is shown).
- PLAN updated first (`6a7e8a5`): §5.1 Safety rules, §6 Installer safety row, §10 J10 row.
- Brief `/tmp/cloppy-qc/briefs/J10.md`; worker `pi/zai/glm-5.3` (max), worktree `job/10-audit-fixes`. Failing-first
  tests N1–N16 in a new tests/J10.sh; the real agent's pid must be unchanged before/after the tests.
- Not in scope: A07, A08, A11, A12 (Low), A13 (rejected).
- J08 note: the user allowed the Documents access; the live log shows `watching /Users/lez/Documents/ScreenShots`
  at 13:46:06Z. Still waiting for a test screenshot.
- J10 round 1 (6 commits `3b18208`…`41d8c67`): worker J10 77/0, J02 75/0, J03 120/0, J07 61/0; failing-first output in
  `/tmp/cloppy-J10-unfixed-final.txt` (e.g. N1 target 133,748→133,724; N4 21–23 distinct/24; N9 50,990,172-char error).
  Supervisor: build zero warnings; own runs J10 77/0, J02 75/0, J03 120/0, J07 61/0 (`/tmp/cloppy-qc/J10/`); real agent
  pid 62668 unchanged, only `com.lez.cloppy` loaded; A01 repro (`audit-verify/a01-j10.sh`) → `not a regular file
  (symbolic link)`, target unchanged, nothing written. Diff review: the startup sweep of `.cloppy-*.tmp` ignores age
  and runs before the single-instance lock (a 2nd instance or a concurrent one-shot can delete an in-flight temp);
  `--print` in test layout omits the appended args → round 2. J07 I1/I3 were stale after J08 (asserted nothing
  installed) → now assert the live install is left untouched (accepted).
- J10 round 2 (`fa54771`, `0c11525`, `01d11b2`): temp sweep only for temps > 10 min old and, in app mode, only after
  the single-instance lock; `--print` in test layout shows/checks the appended args. Failing-first: N7, N7b, N7c, N17
  (`/tmp/cloppy-J10-r2-unfixed*.txt`). Supervisor: build zero warnings; own runs J10 84/0, J02 75/0, J03 120/0,
  J07 61/0; real agent pid 62668 unchanged; only `com.lez.cloppy` loaded; OptimizedPics untouched.
- Merged: `f1fab79` on 2026-10-14. The live app still runs the pre-J10 binary (reinstall = user's OK).
  CLAUDE.md status/QC step 3 and AGENTS.md (live-install hard rule) updated.

## J08 — closed (2026-10-14) + live reinstall with J10
- The user clicked Allow on the Documents prompt (2026-10-13; `watching …` at 13:46:06Z). User: "Do it now." for the
  J10 reinstall. Claude Code's auto-mode classifier blocked the supervisor's `./install.sh` ("Production Deploy"), so
  the user ran it. Old app + plist saved to `/tmp/cloppy-qc/J10/rollback/` before.
- Live check after the reinstall from `0f354a7`: launchd running, pid 25017, runs 1. The user's test screenshot
  `Screenshot 2026-10-14 at 09.27.48.png`: `optimised …/OptimizedPics/… 1159364 -> 320234 bytes (-72%) [folder]`
  2 s after it appeared. Original: size 1,159,364 = the logged "before", mtime = birth (09:27:49, never written
  since), xattrs = macOS screenshot metadata + `com.lez.cloppy.optimised`. Copy: 2584×1264, 144 dpi like the
  original, tagged, no `.cloppy-*.tmp` left. Whole image: 26.4 % pixels changed, mean abs diff 0.11, max 38 (normal
  pngquant level). No error lines. Clipboard not inspected (rule: never read the general pasteboard) → the user's paste.
- Side-effect checker re-baselined for the live install (`/tmp/cloppy-qc/side-effects.sh`; old baselines in
  `baseline-pre-J08/`).

## J05 — drop zone, PNGs only (started 2026-10-14)
- User: "Yes, start J05." PLAN §5.5 details settled first (`ec72bfa`): PNG only (PDF with J06), dropped originals get
  no marker, card drag-outs carry the marker type so they never show the zone, Pause doesn't affect drops,
  placement above the card stack on the pointer's screen, hide rules incl. a 2 s safety net.
- Brief `/tmp/cloppy-qc/briefs/J05.md`; worker `pi/zai/glm-5.3` (max), worktree `job/05-drop-zone`. Tests D1–D13 in a
  new tests/J05.sh: named drag pasteboard (`--drag-pasteboard`), no global monitor in tests
  (`--debug-no-drag-monitor`), drops through a fake NSDraggingInfo into the zone's real performDragOperation.
  Real drags = hand check by the user (and whether macOS asks for a permission).
- Pi model check 2026-10-14: still no GLM-5.4 (newest glm-5.3).

## Output folder → ~/Documents/CloppyBk (2026-10-14)
- User: "I will rename the OptimizedPics to CloppyBk. The optimized .pdf files also go to there." Asked about the
  login cleanup there: "Everything after 30 days" (PDFs included). PLAN §1/§2/§5.3/§6/§8/§10/§11, CLAUDE.md and
  AGENTS.md updated (`72956e1`). PDF copies: `CloppyBk/<name>.pdf`, clash → `<name> 2.pdf` (was
  `<name>-optimised.pdf` next to the original) — supervisor's default, same rule as PNG copies.
- Cloppy code (Config default, help text, install.sh REAL_OPT, README, comments): to go into J05 round 2, so one
  reinstall carries both. Until then the live app still writes to ~/Documents/OptimizedPics.
- J09b dispatched in parallel (disjoint repo): screenshot-cleanup default path → CloppyBk, tests for PDFs and the
  old folder no longer touched. Brief `/tmp/cloppy-qc/briefs/J09b.md`, worktree
  `~/Customization/cloppy-worktrees/job-09b-cloppybk` (screenshot-cleanup repo). Reinstall = user's OK.
- J09b done: `5bb419f` (cleanup.sh default → `~/Documents/CloppyBk`, `CLEANUP_CLOPPYBK` with `CLEANUP_OPTIMIZED` as alias;
  README; tests T1–T7 incl. old PDF trashed, recent PDF kept, fake-HOME proof that OptimizedPics is no longer
  touched). Supervisor: diff reviewed (rule unchanged, path only); own run 24/24 PASS; T5 real-defaults dry run
  read-only. Merged in screenshot-cleanup: `867b327`. Not reinstalled yet (user runs its install.sh).
- The user has already renamed the folder: `~/Documents/CloppyBk` exists (holds the 09.27.48 copy),
  OptimizedPics is gone. The live Cloppy still defaults to OptimizedPics → bridge until J11: the user reinstalls
  with `./install.sh -- --optimized-dir /Users/lez/Documents/CloppyBk` (`--print` checked).

## Settings window — J11 planned (2026-10-14)
- User: "I want a minimalistic gui where i can configure where the optimized files go, what folder(s) to monitor.
  Different file types can go to different folders." Answers: monitored folders = PNGs only; cleanup = only
  CloppyBk. PLAN §5.6 + J11 row (`b218c66`). J11 waits for J05 (same files). The CloppyBk default moves into J11
  (not J05 round 2 as first planned).
- J05 round 1 (`9f9cd40`, `9e4d6fa`): worker J05 79/0, J02 75/0, J03 120/0, J07 61/0, J10 84/0; real agent pid
  25017 unchanged. Supervisor: build zero warnings; own runs J05 79/0, J10 84/0, J02 75/0, J03 120/0, J07 60/2
  (the 2 = one check, C13 "front app unchanged" inside J07's J03 re-run: the user switched apps during the 7-min
  run; standalone J03 passed). Snapshots (`/tmp/cloppy-qc/J05/snap-worker/`) look right: dark dashed zone with
  icon + "Drag to optimize", blue when highlighted, directly above two cards, card width. Test hygiene: a
  `pgrep -f` for the suite's own unique `--drag-pasteboard com.lez.cloppy.test-J05-drag` (can't match other
  instances; accepted). Review → round 2: the safety-net timer ran 4×/s for the app's whole life; draggingUpdated
  re-read the drag pasteboard on main ~60 Hz while hovering.
- Side-effect checker now lists ~/Documents/CloppyBk (re-baselined 04:25Z); ~/Academía/paper mtime change = user.
- J05 round 2 (`91b10cd`): safety-net timer only while the zone is visible (dump `safetyTimer=`), one acceptance
  read per drag keyed by draggingSequenceNumber (dump `destReads=`, debug `drop-update <n>`); D14/D15 failing first.
  Supervisor: build zero warnings; own runs J05 84/0, J10 84/0, J02 75/0, J03 120/0; J07 60/3 = its internal J03
  re-run: C14 general changeCount 471→472 (no live-Cloppy activity in that window → the user copied something) and
  C16 memory growth 10.8 MB vs limit 10 (standalone runs 1.1 and 3.4 MB → noise; watch it). Side effects clean.
- Merged: `f1453bf` on 2026-10-14. Not installed live yet (planned together with J11, user's OK + hand check of
  real drags and any permission prompt).

## J11 — settings window (started 2026-10-14)
- Brief `/tmp/cloppy-qc/briefs/J11.md`; worker `pi/zai/glm-5.3` (max), worktree `job/11-settings` from `3f0f64e`.
  settings.json store (+ `--settings-file`, `--debug-default-root`), command-line mode for all existing tests,
  several monitored folders (added = only new arrivals; missing = logged once, picked up again; output ≠ monitored),
  Settings… window (+/−, Choose…, inline refusals, saved at once), install.sh real layout without `--watch`,
  `--debug-no-activate` so tests never take focus. Tests S1–S12 in tests/J11.sh.
- J11 round 1 (`1ed4ec1`, `bef73e9`, `f21b74b`): worker J11 79/0, J02 75/0, J03 120/0, J05 84/0, J10 84/0, J07 63/0.
  Supervisor: build zero warnings; own runs J11 79/0, J05 84/0, J02 75/0, J03 120/0, J10 83/1 (N8 "pid none",
  second time this flake appears), J07 61/3 (I2-quit-stays-quit: `menu quit` posted before the restarted agent
  registered its observer; C4 card-hide timing inside its J03 re-run). Snapshots (`/tmp/cloppy-qc/J11/snap-worker/`)
  clean: three sections, orange "missing", inline refusal. Real settings.json never created.
  Review: re-added folders keep a stale add time; OptimizedPics leftovers (Config default, install.sh REAL_OPT,
  README). **Found: since J05 every test instance in J02/J03/J07/J10 ran the REAL global drag monitor**
  (`drag monitor started (pasteboard=drag)` in their logs) → would show a test drop zone on the user's screen
  during a drag. AGENTS.md lessons added (`a008043`). → round 2 with all of it + the three flakes.
- Side effects during the runs: ~/Academía (Thesis, graduation) and .DS_Store = the user. New
  `~/Library/LaunchAgents/sh.brew.autoraise.plist` (born 16:11:55, during the supervisor's own test run, no worker
  running; AutoRaise in the Cellar since 14:37; no Pi session mentions brew/autoraise) = the user's own install.
- J11 round 2 (`91355c3`, `e23bed0` on merge `673e5fc`): fresh add time on re-add (S13 failing first), CloppyBk
  defaults (Config, install.sh REAL_OPT, README), `--debug-no-drag-monitor` in every test launch incl. the I2/I4b test
  agents + a no-real-monitor hygiene check per suite, flake fixes (J07 I2 waits for the restarted agent's observer;
  J10 N8 waits ≤ 20 s for the pid file; J03 C3/C4 measured on the app's clock), plus a DropZone backstop: a lost
  fade-out completion once left the zone visible forever → a guarded orderOut 0.15 s after the fade.
  Supervisor: own runs J11 84/0, J05 85/0, J10 85/0, J02 76/0, J03 121/0, J07 65/0; all hygiene checks PASS.
  Review: a folder monitored at launch, removed and re-added, still keeps the 10-min lookback (`initialFolders` never
  shrinks) → round 3 (S14).
- J11 round 3 (`0f32e53`): a folder leaving the list also leaves `initialFolders` (S14 failing first). Supervisor:
  build zero warnings; own run J11 88/0 (S13, S14 PASS).
- Merged: `c7867fc` on 2026-10-14. `./install.sh --print` (real): ProgramArguments = binary only, settings file
  `~/Library/Application Support/Cloppy/settings.json`. Live reinstall (J05 + J10 + J11) awaits the user.

## Live hand check of J05 + J11 (2026-10-14)
- The user reinstalled Cloppy (pid 12394) and screenshot-cleanup themselves. settings.json created with the defaults
  (ScreenShots → CloppyBk ×2). 14 PNGs dropped from Desktop and ScreenShots → CloppyBk, −65 … −78 %; the zone
  showed/hid correctly. User: "macos didn't ask for permission. It works quite well for now." Cleanup's run at
  12:51Z clean (CloppyBk version installed).
- Noticed: re-dropping a CloppyBk file made a useless duplicate (`…12.38.37 2.png`, Already optimal). User: skip
  such drops (marker xattr) → rule in PLAN §5.5, built in J06.
- User question: is Screenshot Cleanup the only cleaner? Verified: yes — `com.lez.screenshot-cleanup` (RunAtLoad
  only, once per login); no other LaunchAgent/crontab references ScreenShots/CloppyBk; monthly maintenance doesn't
  touch them; Cloppy never trashes user files.

## J06 — PDFs on the drop zone (started 2026-10-14)
- User: "The drop zone only accept png, no .pdf." → asked; "Start J06 now" + re-drop "Skip it". PLAN §5.3 steps 6–7,
  §5.5 skip rule, §9 naming updated first.
- Brief `/tmp/cloppy-qc/briefs/J06.md`; worker `pi/zai/glm-5.3` (max), worktree `job/06-pdf` from `497aadd`.
  Port of Clop's adaptive DPI + full gs recipe, RenderCheck (10 %/page), publishing like PNG copies to the PDF
  output folder, own PDF queue, gs time limit 10 min, PDF card with DPI and page warning, zone accepts PDFs,
  re-drop skip (marker xattr). Tests P1–P11 on copies of the four research PDFs.
- Note: `~/Academía/TNG.pdf` is now 4,223,333 bytes (13.12 MB in the research) → its −92 % expectation dropped.
  sha256 of the four originals saved to `/tmp/cloppy-qc/J06/academia-before.sha` for the side-effect check.
- User (2026-10-14), after asking whether Cloppy puts results on the clipboard by itself: "Yes, add the switch to
  the setting window but keep the current setting as default." → PLAN §5.6 checkbox "Copy results to the
  clipboard" (on by default). To be built in J06 round 2 (same files; one reinstall).
- User (2026-10-14) pasted requirements for their Alfred workflow's clipboard panel ("cbp"): marker
  `com.lez.cloppy.optimised = true` on PNG and PDF results, file complete + marked before copying, the clipboard
  names the exact file, normal paste preserved, no dependency on cbp. Checked: PNG side already satisfied (xattr
  value "true"; tag on temp → publish → pasteboard; item = public.png + file-url + path string + marker type).
  Gaps: PDFs were specified off the clipboard; Restore original wrote the optimised marker type for an unmarked
  original. Asked: PDFs on the clipboard → "Yes, like PNGs". PLAN §5.7 clipboard contract written; Restore gets
  `com.lez.cloppy.restored`. Both go into J06 round 2 with the switch (`/tmp/cloppy-qc/briefs/J06-r2-clipboard-switch.md`).
- User: the cbp requirements were written against an older Cloppy; PDF-on-clipboard is covered by J06 round 2.
  Confirmed: "Restore original should stop labelling the untouched original as an optimised file" (round-2 item 6).
- J06 round 1 (`2ba2c9b`, `d7c173a`, `72bc2f1`): worker J06 85/0 and all suites pass (J02 76, J03 121, J05 85, J07 65,
  J10 85, J11 88); DPI exactly as the research: paper 300 (−26 %), tng 150 (−74 %, file now 4.2 MB), thesis 150
  (−51 %), manual 100 (−65 %); known-bad warns pages 9, 33; ~/Academía sha OK (supervisor re-checked). TNG.pdf was
  rewritten by Clop's gs 10.09 (kMDItemEncodingApplications) — explains its size. Producer can't be blanked (gs
  stamps it; Clop's output has the same) → PLAN §2 PDF metadata note. ebook15 debug recipe uses the research's
  failure-#2 variant (LeaveColorUnchanged) — plain /ebook@1.5 lost nothing.
  Supervisor snapshot review: card text is barely legible on light pictures (PDF pages, light screenshots): white
  status text over a weak gradient; the PDF status wraps ("· 300 dpi" on its own line); the orange warning nearly
  invisible on white. → round 2 together with the clipboard switch + §5.7 contract + Restore marker.
- J06 round 2 (`0f86b7f` merge of main, `4cd00d3`, `5d6d757`, `7080598`): clipboard switch (settings `copyToClipboard`,
  missing key = on; `--no-clipboard`), PDF copies on the clipboard as a file item (file URL + path + marker, no PDF
  data), Restore uses `com.lez.cloppy.restored`, contract tests C1–C5 (incl. a marked-before-copied proof via the
  debug log), K1–K6, card legibility (dark caption band 58 pt, two-line PDF status, warning line) with eye-free
  contrast tests L1–L4 (band luminance 0.13–0.16 over white, limit 0.35). Failing first: J06 83/20, J11 S1+K2–K6.
  Supervisor: build zero warnings; own runs J06 103/0, J11 104/0, J05 85/0, J10 85/0, J02 76/0, J03 121/0, J07 65/0;
  ~/Academía sha OK (graduation/.DS_Store change at 20:57 = the user's Finder); real agent 12394 untouched.
  Snapshots (`/tmp/cloppy-qc/J06/snap-r2/`, montage `/tmp/cloppy-qc/J06/montage-white.png`): all card texts
  readable over white pages and light screenshots; Settings window shows the checkbox.
- Merged: `c30d3e8` on 2026-10-15. Live reinstall = the user (J06 + clipboard switch + contract + readable cards).

## Finishing up (2026-10-15)
- User: "You are authorized to keep finishing what's left and merge the code. After you finish, set a timer at 3am
  UTC+8 for a gpt astra high agent to do an independent audit (assuming all jobs would be finished before this
  time. If not, dispatch gpt immediately after you finish)."
- Clop's drop zone: about to switch it off (key `enableDragAndDrop` verified in Clop's binary; not set in its
  defaults = default on; full defaults saved to `/tmp/cloppy-qc/J13/before-clop-defaults.txt`) — user: "Leave clop
  as-is." → nothing changed in Clop. PLAN §7 and §3 updated.
- J12 (Cloppy: A07 pause event path + pause survives restart via `<cache>/pause.json`; A12 failure memory pruned +
  cap) and J09c (screenshot-cleanup: A08 re-check before trashing) dispatched in parallel (disjoint repos);
  briefs `/tmp/cloppy-qc/briefs/J12.md`, `J09c.md`. A11 recorded as mitigated by J10 (install.sh pairing/isolation:
  no second agent can share the real cache any more).
- J09c done: `c593f1b` — `still_old` re-runs the scan's find predicates on the single path right before `$TRASH`;
  mismatch → `skipped <path>: changed since the scan` (not an error). T8 (fake trash replaces the next old file on
  its first call) failed first (replacement trashed), passes after. Supervisor: diff reviewed; own run 30/30.
  Merged in screenshot-cleanup: see its log. Not reinstalled (user runs its install.sh). A residual window between
  the re-check and the trash call remains (path-based trash) — accepted.
- J12 round 1 (`2f2164c`, `a28f933`, `ad55a3d`, `35c45ec`): A07 event-path pause test + `<cache>/pause.json`
  (paused state + windows of the last 10 min; restored before the watchers start), A12 prune on rescan + on
  removed/renamed-out events + cap 1000 (`--debug-failure-cap`), `fsevent <path>` debug command; J07 M2b resumes
  before its stop (its I2 agent shares the cache and would now correctly start paused). Failing first: 41/13.
  Supervisor: build zero warnings; own runs J12 54/0, J06 103/0, J11 104/0, J05 85/0, J10 85/0, J02 76/0, J03
  121/0, J07 66/0; real settings.json sha unchanged; real cache has no pause.json (installed build predates it).
  Review: the removed-event branch returns on any Removed bit even if the file exists (FSEvents coalesces flags) →
  a new screenshot could wait for the 60 s rescan → round 2 (Q5). Accepted: pause.json dates at 1 s precision.
- 04:19 UTC+8 at QC time, past the 3 am mark → per the user, AUDIT-2 is dispatched right after J12 merges.
- J12 round 2 (`85dd6f1`, `ba93128`): removal only when the path no longer exists; `fsevent <path> [created|removed|
  renamed,…]`; Q5 failing first (59/1 isolating the bug). Supervisor re-run (started 06:55): the Mac slept (`pmset`
  sleep 1, maintenance sleep/DarkWake; J12 took 43 min) → J12 58/2 = two waits whose deadline expired during sleep
  ("never reached 3 (last: 3)"); the run then hit the 1 h limit inside J11. Re-run under `caffeinate -i` (on AC).
- J12 merged: `02ce8bb` on 2026-10-15 (see DECISIONS.md #23 for the partial re-verification). Live install = user.

## AUDIT-2 — second independent audit (dispatched 2026-10-15 08:50 UTC+8)
- Past the 3 am mark when all jobs were merged → dispatched immediately (user's rule). `codex/gpt-6-astra`, thinking
  high, mode auto; worktree `job/audit-2` at `2e3ada1`; brief `/tmp/cloppy-qc/briefs/AUDIT2.md`; output
  `notes/audit-2026-10-15-gpt-6-astra.md`. `caffeinate -i -t 7000` running meanwhile (AC power).
- AUDIT-2 finished: `notes/audit-2026-10-15-gpt-6-astra.md`, 8 findings (B01 High installer can target the live app;
  B02 High nested monitored folders → SIGTRAP; B03–B08 Medium: source tag by path, render deadline (1 s → 10.8 s ok),
  FIFO blocks, rescan while paused, running card auto-hides on hover-out, main-thread destination reads) + a
  fault-injection order bug + §5.7 wording. First-audit matrix: A01/A02/A04/A06/A07/A09/A10/A12/A13 fixed;
  A03/A05/A08/A11 partly. Supervisor approved 4 escalations after reading each probe (all under /tmp/cloppy-audit2,
  named pasteboards, own PIDs; live pid 12394 unchanged). Verified B01 (print), B02/B06/B07/test-order (code);
  QC table appended; committed for the auditor (sandbox). Merged `28d2c5a`. PLAN §5.7 wording corrected.
- J13 (fix all of it) dispatched — DECISIONS.md #24.

## AUDIT-3 — scheduled (2026-10-15 10:47 UTC+8)
- User: "Gpt usage is almost drained. set a timer at 3pm utc+8 for it to continue audit." → Paseo schedule `90738c15`
  (CLI, since the MCP create/update can't set thinking): `codex/gpt-6-astra`, thinking high, mode auto, cron
  `0 15 15 10 *` Asia/Shanghai = 07:00 UTC, max 1 run, expires in 48 h, cwd = worktree `audit-3` (branch job/audit-3,
  from `62fe3bf`; the supervisor fast-forwards it to main after J13 merges). Brief `/tmp/cloppy-qc/briefs/AUDIT3.md`:
  verify J13's fixes of B01–B08 (or audit the J13 branch read-only if not merged yet), run the suites (not J07),
  real Ghostscript on copies of the research PDFs, new findings → `notes/audit-2026-10-15-gpt-6-astra-part2.md`.
  (A first MCP-created schedule `30cfc1a0` had picked thinking xhigh by itself → deleted.)
- J13 round 1 (`52c34bc` … `8cf8caf`, 11 commits): B01 prefix resolved through symlinks, production folder/LaunchAgents
  refused in install/uninstall/print, duplicate isolation-critical extras refused; B02 stream context bound to its
  watcher, own direct children only; B03 descriptor kept, fsetxattr, dev+ino re-check, mismatch → no tag, copy removed,
  retry; B04 render check in a killable child (`--render-check`), timeout → copy published with "not checked"
  warning, unrenderable pages reported; B05 O_NONBLOCK open + fstat + regular-only drops; B06 rescan respects the
  current pause; B07 running cards never auto-hide; B08 drag snapshot reused, fallback read off main; injection order
  fixed (J10 N6 now on a writable source). Failing first 41/30. Worker: all nine suites pass (771 checks).
  Supervisor review: B03 opens the ORIGINAL with O_RDWR (O_RDONLY fallback) — unnecessary (verified in scratch:
  fsetxattr works on an O_RDONLY fd; 0444 → EACCES as before) → round 2: read-only open everywhere.
- J13 round 2 (`1049630`): source opened O_RDONLY only in every mode (fsetxattr through the read-only fd), R3c
  (0444 original → same "Permission denied" text; writable original tagged) and R9 (static: no O_RDWR/O_WRONLY open
  without O_CREAT in PNGOptimizer/PDFCompressor; failing first against round 1).
  Supervisor: build zero warnings; own runs under caffeinate: J13 79/0, J12 60/0, J06 103/0, J11 104/0, J05 85/0,
  J10 85/0, J02 76/0, J03 121/0, J07 66/0 (779 checks); real settings.json sha, agent pid 12394, ~/Academía sha
  unchanged. PLAN §5.3 render-check timeout rule; DECISIONS #26–27.

## AUDIT-3 result (2026-10-16)
- The scheduled run (`90738c15`) ran 07:00Z–16:12Z on `ffba3f8`; suites skipped after a clarification given to it in
  Paseo (they read the general changeCount and run `launchctl print`; supervisor had run all nine: 779/0). Findings:
  C01 High (test-install isolation accepts symlink aliases to live cache/log/watch/output and a direct live --pdf-dir),
  C02 Medium (async drop fallback reads a later pasteboard payload — wrong file processed), C03 Medium (no-snapshot
  hover still reads on main), C04 Medium (mixed lost-ink + unchecked pages: only lost-ink shown), C05 Low (errno
  overwritten → "No such file or directory" on a permission error). Confirmed: B01–B08 fixed except B01's residue
  (C01) and B08's fallback (C02/C03); real Ghostscript on all four research PDFs check=ok with expected DPI; the
  known-bad recipe still warns pages 9, 33; read-only output leaves nothing behind.
- Supervisor: side effects none (pid, settings sha, cache, log, folders); verified C01 (print, rc 0 ×2), C02 and C05
  in code; QC appended; committed for the auditor; merged `65cdf36`; schedule deleted; worktree/project removed.
- J14 (C01–C05 + quiet ignored-drag log) dispatched — DECISIONS #28.
- J14 round 1 (`8965d4e` … `fb5a174`): C01 every effective test destination resolved physically and refused if it is
  or lies in a live location (incl. the folders in the real settings.json, read via `python3 -I`); C02 async drop
  fallback discards a changed pasteboard; C03 hover without snapshot answers from types only + background
  correction; C04 combined warnings; C05 errno preserved; ignored-drag lines only with --debug-commands. Failing first
  24/18. Worker: all ten suites 821/0. Supervisor runs: J14 42/0, J13 79/0, J12 60/0, J06 103/0, J11 104/0, J10 85/0,
  J02 76/0, J03 121/0, J07 66/0, **J05 84/1 D11-still-hides** → real bug: the background correction resets the
  highlight but not `dropInProgress`, so after hovering a non-droppable file a mouse-up leaves the zone up until the
  2 s safety net → round 2.
- J14 round 2 (`ceaccce`): the background correction sets `dropInProgress` from the validated result too; J05 D11 made
  deterministic (polls for the correction, asserts visible=1 before the mouse-up); J14 C3b (hook-free: .txt hover →
  correction → drag-up → hidden ≤ 0.5 s). Failing first: J05 84/1, J14 46/1. Supervisor: build zero warnings; own runs
  J05 85/0, J14 47/0, J13 79/0 (the other seven passed on round 1 and do not reach this branch).
- Merged: see the merge commit "Merge job/14-audit3-fixes" (2026-10-16). Live install = the user.

## J15 — multi-file drop: all results on the clipboard together (started 2026-10-17)
- User asked whether DECISIONS #14 means a mixed multi-file drop leaves only one result on the clipboard → yes
  (each result replaced the previous one; the last to finish won). Offered "all results together"; user: "All
  results together (Recommended)". PLAN §5.5/§5.7 updated; DECISIONS #14 superseded, #29 added (a screenshot that
  finishes during a pending drop is replaced when the drop completes). PLAN §10 rows J13–J15 added.

## J16 — reopen → Settings with Pause; build copies out of Spotlight (planned 2026-10-17)
- User couldn't find Pause (menu-bar icon probably hidden by the notch / a menu-bar manager; the live app pid 27930,
  latest build, started 2026-10-16 23:04). Asked which of two Cloppy.app build copies to open → neither (the
  installed one is in Application Support; a second launch exits 75 silently). Offered reopen → Settings with a
  Pause switch, and build copies out of Spotlight; user: "Yes, add both." PLAN §5.6 + J16 row; DECISIONS #30;
  brief `/tmp/cloppy-qc/briefs/J16.md`. Dispatch after J15 merges (shared startup code).
- User uses Alfred to search/launch. Alfred's prefs (read-only): no custom search scope → its default app scope, which
  most likely excludes ~/Library/Application Support → advice: add the Cloppy folder to the scope (hand check in
  DECISIONS). build.noindex also hides the build copies from Alfred (Spotlight-backed). No change to J16's brief.
- J15 round 1 (`e163e72`, `ec9166e`, `5244c10`): DropBatch (one write per multi-file drop, items in drop order, failed/
  skipped/no-copy left out, switch read at write time, log `clipboard: <n> results of a <m>-file drop`),
  `Mode.batchCopy`, shared pasteboard item builders; tests J15 M1–M7 (44); J05 D7, J06 P1/P8/P9 updated to the new
  rule; J07's live-agent check follows the install (the user had quit Cloppy). Worker: all eleven suites pass.
  **Rule broken:** /tmp/cloppy-fixtures had been wiped and the worker re-copied the fixtures from
  ~/Documents/ScreenShots (read only; supervisor verified the originals' ctime/mtime unchanged). → fixture backup
  `~/Customization/cloppy-qc-fixtures/png`, AGENTS rule, DECISIONS #31.
- The user paused and then quit Cloppy at 12:00 (log: `paused`, `stopped (quit)`) — they found the menu.
- /tmp cleanup also deleted the supervisor's `/tmp/cloppy-qc` (tools, baselines, J08 Clop snapshots, J10 rollback
  app). QC workspace moved to `~/Customization/cloppy-qc/` (side-effects.sh re-created, new baseline 05:34Z incl.
  Academía and settings.json hashes; run-suites.sh). CLAUDE.md lesson added.
- J15 QC: build zero warnings; own runs (caffeinate): J15 44/0, J14 46/0, J13 78/0, J12 59/0, J06 105/0, J11 103/0,
  J05 85/0, J10 84/0, J02 76/0, J03 121/0, J07 65/2 (= its J03 re-run's C14: general changeCount 55→57, the user
  copying — live Cloppy not running). Side effects: only ~/Downloads/Blip (user). Merged 2026-10-17.

## J16 — merged (2026-10-17)
- Worker (`5b61304`, `4ba7f88`): reopen handler + by-hand second launch (`com.lez.cloppy.open-settings`, only without
  args and not under launchd; `--debug-as-user-launch` for tests) → Settings; Pause toggle at the top of Settings
  (same PauseState, `settings pause on|off`, dump `paused=`); build.sh → `build.noindex/` + `build` symlink; tests
  J16 R1–R5, S, B, Z (45); all suites' stderr filters widened to `sandbox_extension_*`. Failing first 25/19. Worker:
  all twelve suites pass. Real settings.json changed at 11:56 by the USER (clipboard switch off/on per the log) —
  not by a worker; sha 2197be0e… since.
- Supervisor: snapshots OK (Pause checkbox at the top, on/off; usable in command-line mode); build.sh's rm only hits
  the `build` link / old in-repo build dir. Own runs (caffeinate): J15 44/0, J14 46/0, J13 78/0, J12 59/0, J06 105/0,
  J11 103/0, J05 85/0, J10 84/0, J02 76/0, J03 121/0, J07 66/0, J16 44/1 (R4-front-unchanged: the front app changed
  but R4-front-not-cloppy passed → the user switched apps) → re-run J16 45/0. Side effects: only ~/Downloads/Blip.
- Merged (see "Merge job/16-reopen-settings"). The user's Cloppy is quit (their own Quit at 12:00); one
  `./install.sh` brings J06–J16.

## App icon options + Alfred still showing the build copy (2026-10-18)
- User: "design icon options for the app. I will choose one from. Also, the build copy in …/cloppy/build/Cloppy.app
  is still searchable by alfred." The user reinstalled at 12:02 (pid 70312): `build` is now a symlink to
  `build.noindex`, and `mdfind 'kMDItemFSName == "Cloppy.app"'` lists only the installed app. LaunchServices still
  registered the build copy and 28 deleted worktree/test paths → `lsregister -u` on the build copy (no files
  touched); `-gc` left the dead entries (harmless). Remaining source = Alfred's application cache → user: Alfred
  Preferences → Advanced → Clear Application Cache. If it persists, move the build output out of Alfred's reach.
- Icon mock-ups (supervisor, visual work; not app code): `~/Customization/cloppy-qc/icons/` — render.swift (AppKit +
  SF Symbols), option-1…6.png (1024 px), sheet.png (256/64/32/16 on light and dark). 1 Squeeze, 2 Shrink,
  3 C monogram (recommended: most legible at 16 px), 4 Light doc, 5 Compress, 6 Drop. Waiting for the user's choice;
  then refine it and have a worker add AppIcon.icns (iconutil) to build.sh/Info.plist.

## Rename to LitDoc — J17 + J09d (dispatched 2026-10-18)
- User: "I like the 4th, Light doc. Actually I'd like to change the app's name to LitDoc, with your Light doc icon.
  Also, the leaf on the icon is suitable for a menubar icon." Asked: rename **everything** (com.lez.litdoc, new
  folders, LaunchAgent, log), markers → `com.lez.litdoc.*` (old recognised), output folder → LitDocBk.
- Supervisor: PLAN §0 rename table + J17/J09d rows; DECISIONS #32–#35 (paused icon stays pause.circle, repo folder
  unchanged, old log kept, install.sh migration rules); AGENTS: both old and new live paths untouchable; CLAUDE title.
  Icon assets: `~/Customization/cloppy-qc/icons/AppIcon.icns` (iconset rendered natively 16…1024 by litdoc-icon.swift;
  the leaf is SF `leaf.fill` — `feather` doesn't exist on this macOS).
- J17 (app rename + icon + migration, worktree job/17-litdoc) and J09d (cleanup defaults → LitDocBk / Caches/LitDoc,
  worktree job/09d-litdoc in screenshot-cleanup) dispatched in parallel (disjoint repos).
- J09d done: `e69a13b` (defaults → ~/Documents/LitDocBk and ~/Library/Caches/LitDoc; CLEANUP_LITDOCBK /
  CLEANUP_LITDOC_CACHE with the old names as aliases; T6 old-name folders untouched, T7 aliases). Failing first run
  against main's script under a fake HOME (main would otherwise fall back to real paths). Supervisor: diff = paths
  only; own run 36/0. Merged in screenshot-cleanup. Install AFTER LitDoc's install (which moves the folder).
- Side-effect baseline re-taken (the user's reinstall 2026-10-18 12:02, pid 70312).
- J17 round 1 report (`30023ad` … `bc9cb4c`): rename done; worker's final run 966/0 over 13 suites; real old install
  unchanged. Supervisor: built LitDoc.app checked (Info.plist identity com.lez.litdoc / LitDoc / 0.2.0 /
  CFBundleIconFile AppIcon, icon rendered via NSWorkspace = the green "Light doc"). Review: the migration ran BEFORE
  the build and plist lint → a failed build would leave the user with no app → round 2 (build + lint first, then
  migrate; L10/L11 tests).
- 2026-10-18: user "pause the job" → `cancel_agent` on the J17 worker during round 2 (it had reported J17 49/0 with
  the reorder; the installer suites not yet run). State: install.sh + tests/J17.sh changed, UNCOMMITTED in the J17
  worktree; no leftover test processes or test agents (only the live Cloppy, pid 70312). Resume = send_agent_prompt to
  agent aaca5313 to commit round 2 and run J07/J10/J16 + J17, then supervisor QC + merge.
- User: "continue" → J17 worker resumed (commit round 2 with L10/L11 failing-first, run J17, J07, J10, J16).
- J17 round 2 (`7764fa4`, `a4163e7`): real install = build → temp plist → lint → migration → LitDoc bootstrap; L10
  (swiftc shim fails the build) and L11 (unlintable plist) leave the fake old layout byte-identical with no bootout of
  com.lez.cloppy; failing first 47/2. Worker: J17 49/0, J07 65/0, J10 85/0, J16 45/0. The Mac rebooted between
  sessions (agent pid 70312 → 815; /tmp wiped → fixtures restored from ~/Customization/cloppy-qc-fixtures).
  Supervisor: order confirmed in install.sh (lint l.635 → migration l.650 → bootstrap l.666); own full run started.
  Follow-up noted: after the user's migration, J13/J14's alias checks point at old Cloppy live paths that no longer
  exist → small test-only job later.
- J17 QC: build zero warnings; own runs (caffeinate): J17 49/0, J16 45/0, J14 47/0, J13 79/0, J12 60/0, J06 106/0,
  J11 104/0, J05 86/0, J10 85/0, J02 76/0, J03 121/0, J07 65/0; J15 42/3 (M6: the marked member was not skipped) →
  cause: the supervisor's fixture backup was made read-only (chmod a-w), the restored /tmp fixtures inherited 0444,
  so the test's `xattr -w` on its copy failed silently → fixtures back to 0644/0755 (backup and /tmp), AGENTS note;
  J15 re-run 45/0. Built app: Info.plist identity + icon checked. No LitDoc live paths exist yet; old install pid
  815 unchanged; settings/Academía hashes unchanged.
- Merged (see "Merge job/17-litdoc", 2026-10-18). The live switch-over = the user's `./install.sh`.
- Follow-up after the user's install: J13/J14 alias checks reference the old Cloppy live paths → small test-only job.

## 2026-10-19 — the user's LitDoc install; J18 (test guards follow the live install)

- The user ran both installs (LitDoc 06:34Z, screenshot-cleanup 06:35Z). Supervisor check (read-only): old agent
  stopped (cloppy.log "stopped (signal 15)" 06:34:58Z), no com.lez.cloppy in launchctl, no old plist/app/cache, no
  ~/Documents/CloppyBk; com.lez.litdoc running pid 76566 ("started LitDoc 0.2.0", watching ScreenShots, pause state
  running); settings.json paths rewritten to LitDocBk; LitDocBk holds the 29 moved files; cloppy.log kept. Leftover:
  ~/Library/Application Support/Cloppy holds only a .DS_Store (Finder's), so the "rmdir if empty" step left it.
  The installed cleanup.sh defaults to LitDocBk / Caches/LitDoc.
- side-effects.sh now checks the LitDoc paths (old version kept as side-effects.cloppy-era.sh); re-baselined 06:37:57Z.
- AGENTS.md: the live install is LitDoc (same bundle id as test builds); old Cloppy paths stay off-limits.
- Found while scoping the follow-up: not only J13/J14 — nine suites (J05, J06, J10–J16) guard `REAL_LABEL=com.lez.cloppy`,
  so since the install they watch no live agent; J03 C13 and J16 R1/R4 front-app checks only reject com.lez.cloppy.
- J18 dispatched (brief ~/Customization/cloppy-qc/briefs/J18.md) — DECISIONS #36.
- J18 worker report: all 13 suites pass (J02 76/0 … J17 49/0); the 4 dangling old-path aliases (old cache, CloppyBk
  opt/pdf, old settings.json) are no longer refused by install.sh (targets gone) → info lines; install.sh unchanged.
  Supervisor diff review: OK (guards → com.lez.litdoc + old label must stay unloaded; straggler pgrep patterns fixed;
  front-app checks reject both ids; J14/J13 new-path alias cases).
- Supervisor run (caffeinate) PAUSED by the user during J07: done so far J14 48/0, J13 80/0, J05 87/0, J03 123/0,
  J16 46/0, J17 49/0, J06 107/0, J10 86/0, J11 105/0, J12 61/0, J15 46/0; J07 (stopped in its J03 regression) and
  J02 still to run. After the stop: no test processes or test agents left, live pid 76566 unchanged, side effects
  OK (only Finder's Downloads/.DS_Store, 16:49 — user activity). To resume: run-suites.sh … J07 J02, then merge.
- Resumed: J07 65/0 (444 s), J02 76/0; build zero warnings. All 13 suites pass on the supervisor's runs. Side effects OK
  (Downloads/.DS_Store as before — user activity); live pid 76566 unchanged; no test processes or agents left.
- Merged (eb60d5b). Workspace archived, worktree + branch removed, Paseo project prj_7e94dde4bd7b4e43 deleted.

## 2026-10-20 — J19 (drop zone for file promises and raw PNG/PDF data)

- User (2026-10-19): Preview page / Safari PNG drags showed no zone; "I want the drop zone to appear as long as i drag a
  pdf or png". Supervisor probe (types only, ~/Customization/cloppy-qc/tools/dragtypes): both drag a file promise
  (Preview: content type com.adobe.pdf + PDF data; Safari: public.png + PNG data, public.url, webarchive) and no file
  URL. Plan in PLAN §5.5 ("Drags that carry no file"), decisions in DECISIONS #38. User: "Go" (2026-10-20).
- J19 dispatched (brief ~/Customization/cloppy-qc/briefs/J19.md).
- J19 worker report: all suites pass (J19 67/0, failing first on main 31/33). Finding: NSFilePromiseReceiver
  .receivePromisedFiles raises NSInternalInconsistencyException outside a real drag session → tests prove everything
  after the receipt (helper writes into the logged received-… folder; same validation); the real Preview/Safari
  receive is the user's hand check. J13: its old-app-folder alias case is skipped now that the user removed
  ~/Library/Application Support/Cloppy (checked: not removed by a worker — the J19 session only listed it).
- Supervisor QC: diff reviewed (privacy: only type lists + promised name/type read during a drag; receipt confined to
  <cache>/work/received-…, lstat/realpath/signature checks; unchanged-PDF publish; startup sweep of stale folders);
  build zero warnings; own runs (caffeinate): J19 67/0, J05 87/0, J06 107/0, J13 80/0, J14 48/0, J15 46/0, J03 123/0,
  J16 46/0, J17 49/0, J10 86/0, J11 105/0, J12 61/0, J07 65/0, J02 76/0. Side effects OK (Finder .DS_Store in
  Academía and the user's Blip downloads — user activity, before the run). Live LitDoc (hand-started pid 38822 since
  2026-10-19 19:26; the launchd job is idle — the user quit and reopened it) untouched.
- Merged (dfc1eba). Workspace archived, worktree + branch removed, Paseo project prj_d775e526421f3b1c deleted.

## 2026-10-21 — J19 hand check failed → J20

- User installed J19 (12:22) but kept testing the OLD hand-started LitDoc (pid 38822 since 2026-10-19 19:26; the new
  agent exited 75 every 10 s, 64 times). After Quit: zone appears for Preview/Safari drags, but the drop shows
  "Could not receive the file". Log: "promise received" with an EMPTY path → "the received file is gone".
  Cause found in review: PromiseReaderBox keeps the reader URL even when errorOrNil is set and receiveItem checks
  the URL first → a failed promise looks like a success; the error is never logged and the data fallback never runs.
  The promised name read during the drag was "". Why the promise itself fails is still unknown.
- J20 dispatched (brief ~/Customization/cloppy-qc/briefs/J20.md): error wins + logged + data fallback; diagnose the
  real failure (panel hidden before the receive? destination URL?) with enough logging for the next hand try;
  install.sh stops a hand-started LitDoc (exact installed path, SIGTERM) before bootstrapping.
- J20 round 1 (c673518, cb4961e, fcfacec): reader error wins (URL dropped), `promise failed: <domain> <code>` logged,
  data fallback, empty name = no name, zone hidden only after the receives start, destination isDirectory URL,
  receivers matched by declared type, per-promise diagnostics; install.sh stops hand-started copies (exact path) before
  bootstrap. Failing first J20 33/12. QC: running_pids_of read the uid but never compared it → sent back.
- J20 round 2 (4458daf): uid compared (test-only override LITDOC_J20_UID_OVERRIDE honoured only in a test layout);
  I1b failing first. Supervisor runs (caffeinate): J20 46/0, J19 67/0, J05 87/0, J06 107/0, J13 80/0, J14 48/0,
  J15 46/0, J16 46/0, J17 49/0, J10 86/0, J11 105/0, J12 61/0, J07 65/0, J02 76/0; J03 121/2 (general-pasteboard
  changeCount moved — the user copied during the run) → re-run 123/0. Build zero warnings. Side effects: only the
  user's own downloads (Blip, Browser/IOPEXPORT_BIB.bib) and Finder .DS_Store; live pid 67496 unchanged.
- Merged (f084314); worktree, branch, Paseo project prj_c857bcb5b8c4672a removed. Live: the user runs install.sh.
- Hand check after the J20 install (user 2026-10-21: "It works well"). Log: Safari PNG and Preview page — the receiver
  is read (fileTypes public.png / com.adobe.pdf, fileNames empty), the reader reports NSCocoaErrorDomain 3072 "The
  operation was cancelled" within a second, the data fallback publishes the result ("Dragged image … .png" 7.06 MB →
  1.49 MB; "Dragged PDF … .pdf" 2.38 MB → 405 KB, gs warning as with the same PDF dropped from Finder on 2026-10-19).
  Open (optional): why both sources cancel the promise — only cost is the generic file names.

## 2026-10-21 — GitHub

- User: "Make it a git repo before pushing to github" (it already was, since 2026-10-12). Checked before pushing: all
  260 commits by the noreply identity, no secrets, no large blobs, builds ignored. Asked: Private / LitDoc / supervisor
  pushes. Created https://github.com/KerrrIce/LitDoc (PRIVATE), remote `origin`, pushed `main` only (old job/*
  branches stay local).
