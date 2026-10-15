# Cloppy independent audit — 2026-10-15

- Commit audited: `2e3ada19fffb82403586d9a1441e80856ece9e42` (`job/audit-2`).
- Auditor: GPT-6 Astra, second independent audit. No product or test code changed.
- Scope: `Sources/*.swift`, build/install scripts, test scripts/helpers, specification and job history, first audit, and read-only inspection of sibling `screenshot-cleanup/cleanup.sh` and `tests/cleanup-test.sh`.
- Method: static review plus short, isolated experiments. Runtime results below belong to this audit; historical suite results in JOBS.md were not independently rerun.

## Summary

1. Two High findings remain: test installer isolation can reach the production app, and nested monitored folders crash the app.
2. Six further Medium findings cover source tagging, deadlines, FIFO input, pause, card lifetime, and synchronous drag-pasteboard reads.
3. Six findings have runtime evidence (installer evidence is print-only); two are reasoned from specific code paths.
4. The previous audit's symlink-through-tool and output-overwrite problems have substantive fixes; neither ordinary symlink input nor repeated output names broke the targeted checks.
5. The PDF checker detected a deliberately removed black figure, but accepted a complex single-page check after exceeding its configured deadline.
6. The clipboard writers implement the intended types and ordering by inspection; no general-pasteboard contents were read during this audit.
7. Test coverage misses interactions between features: nested watches, pause plus rescan, and hover plus running cards.
8. No live installation, settings, cache, log, user documents, focus, pointer, or real clipboard was changed. The live PID was unchanged across the UI probes.

## Commands executed and limits

Read commands included `cat`, `nl -ba`, `sed`, `rg`, `wc`, `git status --short --branch`, and `git rev-parse HEAD`. The brief was read first, followed by AGENTS.md, PLAN.md, JOBS.md, README.md and the first audit. Source files and helpers were reviewed; shell-suite review focused on lifecycle/safety setup and relevant assertions, rather than executing all suites.

Executed:

```sh
./build.sh
zsh -n build.sh install.sh tests/*.sh
./install.sh --print
./install.sh --print --label com.lez.cloppy.audit2 \
  --prefix '/Users/lez/Library/Application Support/Cloppy' \
  --watch /tmp/cloppy-audit2/nested/parent
./install.sh --print --label com.lez.cloppy.audit2 \
  --prefix /tmp/cloppy-audit2/install --watch /tmp/cloppy-audit2/nested/parent -- \
  --watch /Users/lez/Documents/ScreenShots \
  --cache-dir /tmp/cloppy-audit2/cache --cache-dir /Users/lez/Library/Caches/Cloppy
python3 /tmp/cloppy-audit2/probe.py nested
python3 /tmp/cloppy-audit2/probe.py fifo
python3 /tmp/cloppy-audit2/pdf-fixtures.py
python3 /tmp/cloppy-audit2/cli-probes.py
python3 /tmp/cloppy-audit2/ui-probes.py
```

The scratch Python files contain only fixture generation, scratch-instance launch/observation and termination of their own child PIDs. They are retained under `/tmp/cloppy-audit2/`, not added to the repository. PNGs were copied from `/tmp/cloppy-fixtures/png/`; PDFs were generated in scratch. The UI helper was copied from `/tmp/cloppy-J12/postdebug` after inspecting `tests/postdebug.swift`. Before broadcasting debug commands, the UI harness checked that no other `--debug-commands` Cloppy was running. It waited for each child's `debug commands enabled` line. Only `menu pause`, `menu`, `hover 0 on`, `hover 0 off` and `dump` were sent.

All app launches used `--debug-no-drag-monitor`, private cache/output/log paths, named result and drag pasteboards, and either one-shot/command-line settings or a scratch `--settings-file`. App-mode probes also used `--debug-no-activate`; UI probes used `--debug-dry-open --no-clipboard`. No Settings window or sharing action was opened.

Build initially failed in the sandbox writing the Clang module cache (`Operation not permitted`); the permitted escalated `./build.sh` succeeded, exit 0, producing `build/Cloppy.app`. Shell syntax validation exited 0 with no output. Initial sandbox app/PDFKit aborts were rerun using permitted scratch-instance escalation and are **not** counted as product defects. An attempted standalone compilation of `Sources/RenderCheck.swift` with a scratch `main.swift` hit the module-cache restriction; it was not escalated or used as evidence. An initial fixture harness attempt hit Python's missing `os.listxattr`; the harness was corrected to use `/usr/bin/xattr`.

No repository test suite was executed. In particular, no J07, launchctl, installation/uninstallation, cleanup execution, real-pasteboard dump, or research-PDF access occurred. Long overnight runs were avoided. Real Ghostscript compression, encrypted research documents, real disk-full conditions, simultaneous publishers, human drag/share interactions, and prolonged memory/idle behavior were not revalidated. The generated-PDF experiments substitute a tiny scratch `gs` executable that copies a specified candidate, explicitly isolating the renderer from compression.

The UI harness's before/after process lists both contained:

```text
12394 /Users/lez/Library/Application Support/Cloppy/Cloppy.app/Contents/MacOS/Cloppy
unchanged True
```

An earlier sandbox `pgrep` could not obtain the process list, so this is a baseline for the UI probes, not a claimed pre-build baseline for the entire audit. All launched scratch children were reaped. Scratch files were retained.

## Findings

| ID | Severity | Area | Location | Defect |
|---|---|---|---|---|
| B01 | High | Installer safety | `install.sh:137`, `:186`, `:264`, `:355` | A paired test label/prefix can still select the live app, and appended duplicate options bypass isolation checks. |
| B02 | High | Watcher concurrency | `Sources/FolderWatcher.swift:193`, `:207` | Parent/child monitored folders route recursive events to another watcher's queue and trap. |
| B03 | Medium | Source safety | `Sources/PNGOptimizer.swift:255`, `:273` | Path-based source tagging after publication can mark a replacement file or follow a replacement symlink. |
| B04 | Medium | PDF deadline | `Sources/RenderCheck.swift:58`, `:85`, `:102` | The render deadline is checked only between pages, so a slow last page can return success after the limit. |
| B05 | Medium | Input validation | `Sources/PNGOptimizer.swift:161`; `Sources/PDFCompressor.swift:104` | Opening a FIFO blocks before the regular-file check and outside tool deadlines. |
| B06 | Medium | Pause | `Sources/FolderWatcher.swift:451` | Rescan can accept and optimize a previously unaccepted file while paused. |
| B07 | Medium | Card lifecycle | `Sources/ResultCards.swift:1424`, `:1443` | Leaving a running card starts its auto-hide timer and can suppress its eventual result card. |
| B08 | Medium | Drag responsiveness | `Sources/DropZone.swift:331`, `:354`, `:371` | Destination callbacks still synchronously read the drag pasteboard on the main thread. |

## B01 — Installer isolation does not exclude the production layout

**REPRODUCED, print-only; destructive consequences reasoned.** `check_target` at `install.sh:144` rejects only exact `/`, home, `~/Library`, and `~/Documents`. It does not reject the actual production prefix for a test label. The first nondefault print command above exited 0 and included:

```text
label:          com.lez.cloppy.audit2
app:            /Users/lez/Library/Application Support/Cloppy/Cloppy.app
plist:          /Users/lez/Library/Application Support/Cloppy/com.lez.cloppy.audit2.plist
```

A user/worker passing that prefix to a test uninstall would execute `rm -rf "$APP"` (`install.sh:264`) against the live app. A test install similarly removes/replaces it (`:355`) after booting out only the test label (`:351`). Pairing flags does not make their values independent of production. Neither mutation was executed.

There is also inconsistent option interpretation. `extra_arg_value` returns at its **first** match (`install.sh:188–191`):

```sh
if [[ ${EXTRA_ARGS[i]} == $flag ]]; then
  (( i + 1 <= ${#EXTRA_ARGS[@]} )) && print -r -- "${EXTRA_ARGS[i+1]}"
  return 0
fi
```

The app processes every occurrence and retains the **last** value (`Config.swift:170–173`: `watch = resolveWatchFolder(value)`, `cacheDir = expand(value)`). The second nondefault print command above also exited 0, printing these arguments in order:

```text
--watch /tmp/cloppy-audit2/nested/parent
--watch /Users/lez/Documents/ScreenShots
--cache-dir /tmp/cloppy-audit2/cache
--cache-dir /Users/lez/Library/Caches/Cloppy
```

These are excerpts grouping each argument with its value; the installer prints one argument per line. A scratch-looking invocation therefore produces an app command aimed at the real watch/cache. The print operation did not access or mutate those locations. Lexical normalization (`install.sh:116–132`) also does not resolve existing symlink aliases; that variant was not tested.

**Suggested fix:** reject production app/prefix and other production resource destinations in test layouts; validate the final effective argument vector using the same duplicate policy as Config, or reject duplicates/overrides of isolation-critical options. Resolve existing ancestors before comparing paths. Apply the app-destination protection to uninstall too.

## B02 — Nested monitored folders crash on cross-queue delivery

**REPRODUCED.** Settings permits monitoring both `/tmp/cloppy-audit2/nested/parent` and its `child` (`Settings.swift:232–255`). Each watcher owns a queue and a recursive FSEvents stream. The callback ignores stream identity and looks up a watcher by an event's immediate parent:

```swift
// FolderWatcher.swift:193, :196
guard let watcher = FolderWatcher.watcher(forEventPath: paths[i]) else { continue }
if watcher.processEvent(path: paths[i], flags: Int(eventFlags[i])) {
// FolderWatcher.swift:207
dispatchPrecondition(condition: .onQueue(eventQueue))
```

When the parent's stream delivers an event under the child, registry lookup (`:51–54`) selects the child watcher while execution remains on the parent's queue. The assertion traps before even filtering a non-PNG event.

The scratch settings contained those two folders, scratch PNG/PDF outputs and `copyToClipboard:false`. After both watchers and the debug observer were ready, the harness created `child/event0.txt`. Actual output:

```text
ready True
poll_after_probe -5
final_returncode -5
```

Log excerpts:

```text
2026-10-15T02:17:10Z watching /private/tmp/cloppy-audit2/nested/parent
2026-10-15T02:17:10Z watching /private/tmp/cloppy-audit2/nested/parent/child
2026-10-15T02:17:10Z debug commands enabled (com.lez.cloppy.debug)
```

`-5` is SIGTRAP. No backtrace was collected; the queue assertion and stream routing explain the observed trap. The initial sandbox attempt instead aborted before normal startup and is excluded from this finding. Only one escalated crash reproduction was needed.

**Suggested fix:** bind callback context to its stream owner and process that owner's direct-child candidates on its queue. Alternatively reject nested watch configurations explicitly, though supporting them without cross-stream routing is preferable. Add a genuine FSEvents test; manually dispatching to the looked-up watcher's queue cannot detect this bug.

## B03 — The source marker can land on a different file

**REASONED; race not forced.** The safe source descriptor is closed at `PNGOptimizer.swift:189`. Folder mode then does:

```swift
// PNGOptimizer.swift:255, :262, :273
guard unchanged(sourcePath, since: sourceStamp) else { return retryChanged(sourcePath) }
let written = PNGOptimizer.writeCopy(source: sourcePath, dir: dir(of: mode),
                                     data: result, debugFail: config.debugFail)
var tagError = Xattr.set(PNGOptimizer.tag, path: sourcePath)
```

`Xattr.set` calls `setxattr(path, name, base, buffer.count, 0, 0)` (`:32`), following symlinks. Between the stamp check and tagging, publication writes the entire result and potentially searches colliding names. Another process can replace the source with a new screenshot, or a symlink to an unrelated writable file. The replacement receives `com.lez.cloppy.optimised` although the published copy belongs to the previous source. A new screenshot then gets skipped as already processed; a symlink target receives an unauthorized metadata change. This does not rewrite its image bytes.

The initial `O_NOFOLLOW` protects tool input, not this later pathname lookup. This is the remaining check/use gap mentioned but not resolved in the first audit's checked-OK discussion.

**Suggested fix:** retain descriptor identity through commit and tag the verified source via descriptor-based xattrs; reconcile pathname identity/version at publication so a replacement remains eligible for processing. Do not follow a final source symlink while marking.

## B04 — A single page bypasses the PDF render deadline

**REPRODUCED.** `RenderCheck.compare` checks `if Date() > deadline` only at the start of each page (`RenderCheck.swift:58`). `PDFPage.draw` is synchronous (`:102`), the pixel scan has no deadline check (`:70`), and the final page returns `.done` without checking elapsed time (`:85`). Document opening also precedes the checks (`:44–50`). A difficult page can keep the PDF queue occupied indefinitely; a merely slow final page is reported as successfully checked despite exceeding the bound in PLAN §5.3.

The generated single-page PDF has 400,000 repeated rectangle-fill operations in a compressed content stream. The scratch `gs` copies the candidate immediately. Command executed with permitted scratch-instance escalation:

```sh
/usr/bin/time -p build/Cloppy.app/Contents/MacOS/Cloppy \
  --compress-pdf /tmp/cloppy-audit2/cli/pdf-deadline/source.pdf \
  --optimized-dir /tmp/cloppy-audit2/cli/pdf-deadline/out \
  --cache-dir /tmp/cloppy-audit2/cli/pdf-deadline/cache \
  --log /tmp/cloppy-audit2/cli/pdf-deadline/app.log \
  --pasteboard com.lez.cloppy.audit2.deadline \
  --drag-pasteboard com.lez.cloppy.audit2.drag.deadline \
  --debug-no-drag-monitor --tools-dir /tmp/cloppy-audit2/cli/pdf-deadline/tools \
  --gs-timeout 1
```

Actual output, exit 0:

```text
/tmp/cloppy-audit2/cli/pdf-deadline/out/source.pdf dpi=300 check=ok
real 10.82
user 10.98
sys 0.15
```

Elapsed time is whole-process time, not a separately instrumented draw duration. The fast substitute tool and the missing intra-page/final deadline check isolate the failure sufficiently. An earlier 0.1-second attempt expired in tool startup and is not evidence for this finding.

Before relying on the checker, a black-rectangle original and a blank candidate were compared: exit 0, `check=warning Check pages 1`, elapsed 0.639 seconds. The identical-rectangle control returned `check=ok`, elapsed 0.418 seconds. Both originals retained their recorded SHA-256, size, nanosecond mtime and xattrs. These controls validate the specific missing-ink path, not general PDF fidelity or the real Ghostscript recipe.

**Suggested fix:** perform PDF parsing/rendering in a killable worker process with an enforced deadline, including document opening and individual draws. Check final elapsed time too; merely adding checks between pages cannot interrupt a stuck draw. Bound raster dimensions/memory. Separately, the `continue` branches on missing pages/failed bitmaps (`:59–67`) should produce an explicit incomplete-check outcome rather than silently counting unchecked pages as clean; this was inspected, not reproduced.

## B05 — FIFO input hangs before it can be rejected

**REPRODUCED for PNG; same PDF path reasoned.** Both pipelines do a blocking open before validating the descriptor:

```swift
// PNGOptimizer.swift:161; PDFCompressor.swift:104
let fd = open(sourcePath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
```

Only afterward do they call `fstat` and reject nonregular files. Opening a FIFO with no writer blocks at `open`. Tool deadlines have not started. `DropZone.isDroppablePath` accepts an existing nondirectory with a PNG/PDF suffix (`DropZone.swift:393–400`), so this is reachable through a file-URL drop as well as the one-shot CLI. A mixed drag can include a normal file and such a FIFO; that worker queue then stops processing later jobs. A regular-file precheck alone would still leave a replacement race.

The harness used `os.mkfifo('/tmp/cloppy-audit2/fifo/input.png')` and `--optimise-copy ... --tool-timeout 1`, with isolated paths/pasteboards. After three seconds:

```text
poll_after_probe None
final_returncode -15
stdio
log
```

`None` means still running; `-15` was the harness terminating its own stuck child. There was no application diagnostic. No FIFO writer was started. The PDF variant was not run.

**Suggested fix:** acquire with nonblocking semantics where applicable, validate the opened descriptor, then read only regular files. Cover acquisition/read time as well as external-tool time in the job's failure policy.

## B06 — Rescan starts work during Pause

**REPRODUCED.** The FSEvents route checks current pause state (`FolderWatcher.swift:231`), but `rescan` does not. Its only pause filter is `!pause.covers(added)` (`:469`). That excludes files added during pause, but allows a pre-pause file missed by FSEvents to be first accepted while paused.

The command-line scratch watcher used `--debug-no-fsevents --rescan-interval 5`. The harness copied one fixture, waited 1.1 seconds, then sent `menu pause` before the first periodic rescan. Actual log:

```text
2026-10-15T02:23:23Z paused
2026-10-15T02:23:26Z found by rescan /private/tmp/cloppy-audit2/ui/pause/watch/source.png
2026-10-15T02:23:27Z source /private/tmp/cloppy-audit2/ui/pause/watch/source.png
2026-10-15T02:23:27Z optimised /tmp/cloppy-audit2/ui/pause/out/source.png 486642 -> 133724 bytes (-73%) [folder]
2026-10-15T02:23:27Z menu icon=pause.circle paused=yes
```

Harness output: `case pause app_running True output_exists True`. This was not an in-flight job finishing: its first acceptance was three seconds after Pause. The 5-second interval and disabled FSEvents make the timing deterministic; the default 60-second rescue scan has the same missing guard.

**Suggested fix:** gate new rescan acceptance on current pause state while preserving the historical pause-window filter for resumed operation. Keep bookkeeping/pruning independent if desired.

## B07 — Hover exit hides a running card

**REPRODUCED through the app's debug channel; eventual result suppression reasoned.** Initial running-card presentation correctly avoids a hide timer. However, `setHovered` calls `hideScheduleChanged` (`ResultCards.swift:1409`), which schedules a timer whenever hover/menu/share is not paused (`:1424–1428`). Neither scheduling nor the timer callback tests `model.isRunning`:

```swift
// ResultCards.swift:1442–1444
let work = DispatchWorkItem { [weak self] in
    guard let self, !self.hidePaused else { return }
    self.owner.remove(self)
}
```

The scratch watcher used `--debug-slow-tools 7` (delay at each PNG tool), `--debug-no-fsevents --rescan-interval 1`. After acceptance, the harness sent hover on/off and waited 8.7 seconds:

```text
2026-10-15T02:23:28Z found by rescan /private/tmp/cloppy-audit2/ui/hover/watch/source.png
2026-10-15T02:23:29Z debug hover 0 on
2026-10-15T02:23:29Z debug hover 0 off
2026-10-15T02:23:37Z debug dump
2026-10-15T02:23:37Z cards 0
```

Harness output: `case hover app_running True output_exists False`. The job had not produced its result when the card vanished. The harness then stopped its child; it did not wait for final publication. By code inspection, `remove` inserts a running path into `closedRunningPaths` (`:209`), and `show` consumes the final event without a card (`:138–140`). An accidental auto-hide therefore behaves like an explicit close and can hide the result permanently.

**Suggested fix:** forbid auto-hide while running in both scheduling and execution, and start the full eight seconds only at finalization. Add hover transitions to the long-running-card test.

## B08 — Destination pasteboard reads still block the main thread

**REASONED; no real drag/pasteboard experiment.** The background drag monitor reads URLs on its worker queue, but the destination reads them again synchronously from AppKit callbacks:

```swift
// DropZone.swift:331–332, in draggingEntered
accepts = !DropZone.droppableURLs(from: sender.draggingPasteboard,
                                   logOthers: false).isEmpty
// :354, in performDragOperation
let urls = DropZone.droppableURLs(from: sender.draggingPasteboard, logOthers: true)
// :371
let files = (pasteboard.readObjects(forClasses: [NSURL.self],
    options: [.urlReadingFileURLsOnly: true]) as? [NSURL]) ?? []
```

The source comment (`:319–323`) correctly acknowledges these are main-thread reads. A slow/lazy pasteboard provider or stalled pasteboard server can freeze menus, cards and Pause when the drag enters or drops. Cached `draggingUpdated` decisions reduce frequency but do not bound either remaining read; per-file filesystem checks can also stall there. The background-only slow-read test cannot expose this path.

**Suggested fix:** reuse a validated asynchronous drag snapshot, tied to the actual drag sequence/change count; keep hover callbacks cheap and defer destination URL resolution/work after accepting supported types. Preserve stale-drag rejection when moving the read.

## First-audit findings A01–A13

Statuses refer to each original failure, with remaining limits stated explicitly. “Fixed” by inspection is not a claim that its full regression suite was run here.

| ID | Status | Evidence at audited commit |
|---|---|---|
| A01 — symlink tools modify target | fixed | `PNGOptimizer.swift:161–207` opens with `O_NOFOLLOW`, checks regular type and writes fresh work bytes. The scratch symlink was refused and the target hash/size/mtime/xattrs were unchanged. Later source-marker lookup is a separate remaining race, B03. |
| A02 — publication replaces existing output | fixed | `PNGOptimizer.swift:359–363` uses exclusive rename/link and retries names on collision. Two sequential Unicode-name runs produced distinct tagged copies; simultaneous publishers were not rerun. |
| A03 — mismatched test/live install | partly | Pairing validation exists, but pairing does not exclude the production prefix or effective-option overrides: B01. |
| A04 — hanging tools/stderr | fixed | PNG `runProcess` (`:540–588`) and PDF's runner implement process deadlines, termination and drained/bounded stderr. Original direct-tool hang has a fix; render/acquisition paths are not covered (B04/B05). Hang/flood regression suites were not rerun. |
| A05 — startup rescan races event queue | partly | Startup rescan is now enqueued (`FolderWatcher.swift:149–154`), fixing the original direct main-thread mutation. Multi-watcher callback ownership remains wrong, B02. |
| A06 — failed copy xattr leaves output | fixed | Hidden temp is tagged before publication; failure paths remove it (`PNGOptimizer.swift:344–356`); original-tag failure removes the copy (`:275–277`). Actual unsupported-xattr volumes/disk failures were not exercised. See fault-injection caveat below. |
| A07 — delayed pause events/restart | fixed | Event handling checks recorded added-date windows (`FolderWatcher.swift:239`); `MenuBar.swift:84–105` restores persisted pause state/windows. The original delayed-event path is addressed; current-pause rescan acceptance is a distinct remaining bug, B06. |
| A08 — cleanup replacement after scan | partly | Sibling `cleanup.sh:35–36`, `:49–50` re-runs age/type/hidden predicates immediately before trash. A replacement between that recheck and `$TRASH` is still possible. JOBS.md explicitly records the residual window; no cleanup was run. |
| A09 — grows past 50 MB before optimization | fixed | Descriptor `fstat` size check at `PNGOptimizer.swift:178` addresses growth after watcher acceptance but before reading. `readAll` itself is not capped, so continued concurrent growth during reading is a remaining resource-limit boundary, not tested here. |
| A10 — malformed plist XML | fixed | `install.sh:299–306` escapes XML; `:344` lints before `:351` bootout. Syntax/default print passed; live loading was not attempted. |
| A11 — lock contention restart/log loop | partly | Installer isolation mitigation is incomplete (B01); `SingleInstance.swift:24–29` still exits 75 on contention and the plist keeps `SuccessfulExit=false`. No restart loop was intentionally started. |
| A12 — unbounded watcher failure map | fixed | Removed-event pruning (`FolderWatcher.swift:216–219`), capacity enforcement (`:426–431`) and periodic pruning (`:459`) are present. Long-session memory was not measured. |
| A13 — LocalSend/spec mismatch | fixed | No outstanding defect: the first audit's supervisor correctly rejected it. PLAN §5.4 already specifies Open With, consistent with `ResultCards.swift:1121` onward. No code fix was required. |

## Specification conformance

| Requirement | Audit result |
|---|---|
| §5.1 PNG recipe and source safety | Exact `--speed 4 --quality 0-100` and oxipng safe stripping remain. Source bytes are isolated from tools; B03 affects source metadata identity and B05 regular-file acquisition. No new visual-quality benchmark was run. |
| §5.2 folder copies, unique names, rescans | Ordinary copies/markers and sequential Unicode clashes passed. No in-place optimization was found. Pause fails via B06. Clipboard watching is explicitly deferred and is not reported missing. |
| §5.3 PDF | Separate queue, work copies, recipe/adaptive-DPI implementation and warning plumbing are present. Known-bad missing-ink control warned. The promised render time limit fails (B04). Real research PDFs, encryption and real Ghostscript output remain unverified in this audit. |
| §5.4 cards | Completion/hover timing fails for running cards (B07). Restore, sharing and drag-out code were inspected, but real OS interactions were not exercised. |
| §5.5 drop zone | Background monitor and cached update decisions exist; destination reads still block main (B08), and suffix/nondirectory acceptance can pass FIFOs (B05). |
| §5.6 settings and multiple folders | Settings persistence, missing-folder recovery and exact output/watch conflict checks exist. Parent/child monitored folders are allowed but crash (B02). |
| §5.7 clipboard | Static writers match PNG/file URL/absolute path/`true` marker and PDF file-only contract; publication precedes automatic copy. Restore uses `com.lez.cloppy.restored`; switch closures govern automatic writes. General pasteboard contents were never read. |
| §6 installation/debug surface | Default print emits the app binary alone and the normal settings-file layout. Settings are outside the removable app bundle. Test layout safeguards remain insufficient (B01). Debug observer creation is guarded by `config.debugCommands`; the settings DTO exposes no debug flags. |
| §8 cleanup | Top-level regular, nonhidden, birth-time age predicates and pre-trash recheck match the intended policy. Cache deletion remains scoped to designated cache children. No destructive cleanup was executed; residual check/use window remains A08. |

**Specification ambiguity, not a new defect:** PLAN §5.2 explicitly tags watched screenshot originals. §5.7's Restore sentence says “the original has no marker.” Both cannot literally hold for watched screenshots. Restore correctly changes the pasteboard marker type without removing the file's processed marker. Clarify the sentence so the Alfred integration does not assume every restored file is untagged. The audit leaves both code and specification unchanged.

## Test gaps and confidence limits

- Add a parent/child watcher test using actual FSEvents. Debug `fsevent` delivery to the selected queue does not emulate a parent stream's recursive delivery (B02).
- Installer rejection tests need the actual production-prefix value in **print-only** mode and duplicate/appended options. Never validate these cases by installing or uninstalling against live paths (B01).
- Race tests should replace a watched source after its stamp check and before source tagging, including a symlink to another scratch file (B03). Ordinary initial-symlink tests address a different race.
- PDF tests need a slow single page, slow last page, failed rasterization and oversized page dimensions. A slow fake Ghostscript tests the tool deadline, not `PDFPage.draw` (B04). Known-bad ink-loss control passed here; it does not prove preservation of all text, color, links or annotations.
- Test a FIFO with no writer under both one-shot pipelines and a mixed file-URL drop (B05). Impose an external harness timeout and kill only the owned scratch PID.
- Existing pause-window tests need a file created **before** pause but first accepted **during** pause (B06). Running-card tests need hover enter/exit while both tools are deliberately slow (B07).
- Slow-pasteboard coverage should reach `draggingEntered` and `performDragOperation`, not just the background monitor or cached `draggingUpdated` (B08). Real slow-provider behavior remains a hand/integration check.
- Fault-injection inconsistency: `PNGOptimizer.swift:273` performs the real source `setxattr` **before** `:274` substitutes a `debug-fail tag-original` error. On a writable scratch source, that simulation leaves its marker even though publication rolls back. `tests/J10.sh:326` explicitly expects the source untagged. By inspection the current implementation and that assertion conflict; J10 was not run, and the recorded historical suite success is not treated as fresh evidence. Inject before the side effect to test the intended failure.
- Syntax success is not suite success. Real disk-full/read-only/xattr failures, concurrent publication, cleanup races, research PDFs, live launchd behavior, real drag/share/focus behavior, and sustained idle/memory behavior remain unchecked at runtime.

## Checked and found OK within the stated scope

- Escalated build succeeded; shell syntax check succeeded. No source changes were needed to produce the audit build.
- Repeated dropped-copy PNG commands on a name containing CJK, composed/decomposed accents and U+202F produced distinct files with `com.lez.cloppy.optimised=true`, each 133,724 bytes from a 486,642-byte fixture. The source hash/size/mtime/xattrs were unchanged. This was sequential collision coverage, not concurrent collision stress.
- A symlink PNG was rejected; its target stayed unchanged. Fresh work files prevent the previous absolute-symlink tool-write exploit.
- Hidden output temps are marked before exclusive publication; the same publisher is used for PDF copies. Existing destination names are not deliberately replaced. Failure cleanup is present, with actual filesystem failure modes not exhaustively simulated.
- PNG clipboard writer (`PNGOptimizer.swift:494–505`) constructs one item with PNG bytes, exact file URL, absolute path string and marker value `true`. PDF writer (`:512–521`) omits PDF data as specified. Both clear/write rather than reading existing general-pasteboard contents. Automatic writes consult the switch; explicit Restore uses the restored marker (`ResultCards.swift:955–970`).
- `AppDelegate.swift:93–97` constructs the distributed debug observer only with `--debug-commands`. Debug knobs are CLI-only, not decoded from settings. The default installer plan adds no debug flags. This does not mean CLI debug flags require the observer flag; it means the normal installed invocation does not enable them.
- The PDF negative control actually warned on removed ink before the checker was relied upon for the deadline experiment; the matching positive control was clean. Original PDF fingerprints remained unchanged in both.
- Scratch app logs identify named result/drag pasteboards and `noDragMonitor=true`; UI probes used debug methods rather than synthetic OS input. The live process remained PID 12394 across those probes.
- Cleanup's NUL-delimited enumeration and repeated age/type check improve safety for unusual names and scan-to-use replacement. Its remaining race is acknowledged, not claimed solved.

## Delivery status

The only repository addition is this note. `git add notes/audit-2026-10-15-gpt-6-astra.md && git diff --cached --check && git commit -m 'Audit: independent code audit (gpt-6-astra)'` stopped at staging, exit 128:

```text
fatal: Unable to create '/Users/lez/Customization/cloppy/.git/worktrees/audit-2/index.lock': Operation not permitted
```

No commit was created and no Git escalation was requested, as instructed. The note remains untracked for the supervisor to add/commit. A direct `git diff --no-index --check /dev/null notes/audit-2026-10-15-gpt-6-astra.md` checks the new file without staging. The scratch-log search for `drag monitor started (pasteboard=drag)` returned no matches.

## Supervisor QC (Claude, 2026-10-15)

Checked against the code at `2e3ada1` (the auditor's runtime evidence was produced on scratch instances whose
scripts I read before allowing them; all isolated under /tmp/cloppy-audit2, the live agent untouched).

| ID | Verdict | Supervisor evidence |
|---|---|---|
| B01 | Confirmed | `./install.sh --print --label com.lez.cloppy.x --prefix ~/Library/Application\ Support/Cloppy --watch <scratch>` → `app: …/Application Support/Cloppy/Cloppy.app` (the live app). Duplicate `--` options: `extra_arg_value` returns the first, Config keeps the last. |
| B02 | Confirmed (code) + auditor's SIGTRAP repro | `FolderWatcher.callback` ignores the stream's context and routes by path; a parent's recursive stream hands a child-folder event to the child watcher on the parent's queue → `dispatchPrecondition` traps. Only nested monitored folders are affected (the user monitors one folder). |
| B03 | Plausible (code) | Source tagging is path-based after publication; needs a replacement in a short window. |
| B04 | Confirmed (repro: 1 s limit, 10.8 s, `check=ok`) | Deadline checked only between pages. |
| B05 | Confirmed (repro) | Blocking `open()` before the regular-file check; reachable through a drop of a FIFO named .png/.pdf. |
| B06 | Confirmed (code + repro) | `rescan()` filters only `pause.covers(added)` (FolderWatcher.swift:469), never `pause.isPaused`. |
| B07 | Confirmed (code + repro) | `hideScheduleChanged` schedules the hide regardless of `model.isRunning`. |
| B08 | Plausible (code) | `draggingEntered`/`performDragOperation` read the drag pasteboard on main (once per drag after J05 r2). |
| test | Confirmed (code) | `--debug-fail tag-original` substitutes the error AFTER the real `setxattr` (PNGOptimizer.swift:273–274). |
| §5.7 wording | Accepted | "the original has no marker" is wrong for screenshots (they carry it); PLAN §5.7 to be corrected. |

All fixed in job J13 (dispatched 2026-10-15).
