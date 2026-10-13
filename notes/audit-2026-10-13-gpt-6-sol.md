# Independent Cloppy code audit — 2026-10-13

- **Commit audited:** `bffdbae` (`main` at the start of `job/audit-1`)
- **Model:** GPT-6 Sol
- **Scope read:** `AGENTS.md`, `PLAN.md` (§1, §2, §4, §5.1, §5.2, §5.4, §6, §7, §8 and test plan), `JOBS.md`, `README.md`, every `Sources/*.swift`, `build.sh`, `install.sh`, `tests/J02.sh`, `tests/J03.sh`, `tests/J07.sh` and Swift test helpers; read-only review of `/Users/lez/Customization/screenshot-cleanup/cleanup.sh` and `tests/cleanup-test.sh`. J05 drop zone, J06 PDF and deferred clipboard watching are excluded.
- **Commands run:** `git status --short --branch`; `./build.sh` (first in the sandbox, then with escalated filesystem access); `mkdir -p /tmp/cloppy-audit/input /tmp/cloppy-audit/output /tmp/cloppy-audit/cache`; `cp /tmp/cloppy-fixtures/png/*.png /tmp/cloppy-audit/input/`; `./install.sh --print --label com.lez.cloppy.test`; `./install.sh --print --prefix /tmp/cloppy-audit/test-install`; `/opt/homebrew/bin/pngquant --speed 4 --quality 0-100 --skip-if-larger --force --output /tmp/cloppy-audit/q-test.png -- /tmp/cloppy-audit/input/target.png` (exit 98); the scratch `python3 -c` experiments recorded under A01 and A02. Code inspection used `cat`, `nl`, `sed`, `rg`, and `wc`; these only read files.
- **Runtime boundary:** All inputs and outputs were scratch copies under `/tmp/cloppy-audit/`. The watcher probe used `--pasteboard com.lez.cloppy.audit1`, `--debug-no-fsevents`, a scratch watch/cache/log/optimized directory, and terminated only its own PID. No real clipboard contents were read. No install, uninstall, launchctl, cleanup script, J07 test, or live Cloppy process was run or changed. `tests/J02.sh` and `tests/J03.sh` were inspected, not run.
- **Build environment note:** The sandboxed `./build.sh` failed on `/Users/lez/.cache/clang/ModuleCache/...: Operation not permitted` and a resulting SDK/compiler mismatch. The same command outside that sandbox completed with exit 0: `Built /Users/lez/Customization/cloppy-worktrees/audit-1/build/Cloppy.app`. This is not counted as a Cloppy defect. A sandboxed watcher probe aborted before its startup log; the escalated scratch probe ran normally.

## Summary

The normal screenshot path has useful safeguards: tools work in a cache, results are atomically written, the original is tagged after copy creation, and the debug notification observer is absent without `--debug-commands`.

The copy-mode pipeline does not keep its promise for an absolute symlink input: a scratch run changed the symlink target's PNG bytes. The folder watcher excluded that symlink in a separate scratch probe, so this is currently a one-shot CLI exposure.

The output name reservation is not atomic. In 24 concurrent one-shot runs, all reported success but only 22 output files existed; two different images claimed `same 16.png`.

The installer permits combinations of `--label` and `--prefix` that address the production app or agent while claiming to operate on a test instance. Its uninstall path is unsafe for those combinations.

A hung pngquant/oxipng has no deadline and blocks the serial optimiser queue. Additional code-only findings cover the watcher startup race, pause semantics, failed xattr cleanup, size-limit recheck, plist escaping, and cleanup's find-to-trash race.

## Findings

| ID | Severity | Area | File:line | One-sentence defect |
|---|---|---|---|---|
| A01 | High | Data safety | `Sources/PNGOptimizer.swift:151` | Copying a symlink into the work directory preserves the link, so oxipng can modify its absolute target. |
| A02 | High | Data safety | `Sources/PNGOptimizer.swift:258` | Checking a free output name separately from `.atomic` write lets concurrent runs overwrite one another. |
| A03 | High | Installer | `install.sh:149` | `--label` and `--prefix` can select different instances, letting a test uninstall delete the production app or boot out its agent. |
| A04 | High | Lifecycle | `Sources/PNGOptimizer.swift:341` | External tools have no timeout; one hang blocks all later serial optimisation jobs. |
| A05 | Medium | Concurrency | `Sources/FolderWatcher.swift:82` | Startup rescan touches watcher-owned sets and dictionaries on the main thread while FSEvents can touch them on its queue. |
| A06 | Medium | Data safety | `Sources/PNGOptimizer.swift:266` | A failed output xattr write returns failure without removing the new OptimizedPics copy. |
| A07 | Medium | Pause | `Sources/FolderWatcher.swift:124` | A delayed FSEvents arrival from a pause can be accepted after Resume, and a restart forgets pause windows. |
| A08 | Medium | Cleanup | `screenshot-cleanup/cleanup.sh:31` | The cleanup script trashes a path selected as old without checking whether it is still the same old file. |
| A09 | Medium | Resource limits | `Sources/FolderWatcher.swift:231` | The watcher checks the 50 MB limit only on acceptance, then can hand off a file that grew past it. |
| A10 | Medium | Installer | `install.sh:185` | Unescaped user-supplied paths and labels are interpolated into XML after the old agent has been booted out. |
| A11 | Low | Lifecycle | `install.sh:202` | A second agent using the same cache exits 75 under `KeepAlive` and is repeatedly restarted and logged. |
| A12 | Low | Memory | `Sources/FolderWatcher.swift:62` | Failure records for deleted files remain in the watcher for its entire lifetime. |
| A13 | Info | Specification | `Sources/ShareServices.swift:6` | LocalSend opens the file with its app instead of using the share extension required by PLAN §5.4. |

### A01 — An absolute symlink source can be rewritten

**What is wrong.** `FileManager.copyItem` copies a symbolic link as a link. The pipeline then runs oxipng on `in.png` when pngquant exits 98. For an absolute symlink, that work-path link resolves back to the source target. The one-shot CLI performs no regular-file check; the watcher does, and the separate watcher probe below skipped the symlink.

**Scenario.** `--optimise-copy /tmp/cloppy-audit/input/metadata-link.png` where the link points absolutely to a PNG with a removable `tEXt` chunk. pngquant returns 98, oxipng strips the chunk through the work symlink, and the supposed untouched input target changes.

**Evidence — REPRODUCED.** `Sources/PNGOptimizer.swift:151-154` says `copyItem(at: sourcePath, to: inURL)` and `setAttributes(... inURL.path)`; lines 164-175 choose `inURL` on exit 98 and invoke `oxipng ... current.path`. A scratch copy of an already optimised fixture was given a small valid `tEXt` chunk; `/opt/homebrew/bin/pngquant ... --skip-if-larger ...` returned 98. The one-shot output was:

```text
rc 0 stdout '/tmp/cloppy-audit/symlink-out/metadata-link.png' stderr ''
before (147862, '8b2892beddd9b167632bbd15c215b51cad8045bb00db1a3376708beba2bcc2d2', 1791895574065387358)
after  (147838, '9482e09e419d2475d7d6e2a50ed91efbc882f14d40a02682ca833922ba977f72', 1791895582622193760)
source_changed True
```

An earlier relative symlink failed with `pngquant exited 2: error: cannot open .../work/.../in.png for reading`; its target did not change. A separate running watcher probe with an absolute symlink, scratch folders and a named pasteboard reported `source_changed False`, `copy_exists False`, and only startup/watch/stop log lines. Thus this finding is scoped to the built `--optimise-copy` entry and the shared pipeline if future callers hand it a symlink.

**Suggested fix.** Reject symbolic links before copying, or open the source with no-follow semantics and copy bytes from that file descriptor into a newly created regular work file. Recheck the source identity before tagging or reporting success.

### A02 — Concurrent output naming loses a result

**What is wrong.** `firstFreeName` uses `fileExists` to choose a path; `Data.write(..., .atomic)` then replaces whatever occupies that path. The one-shot entry takes no single-instance lock, and independent app instances can share the same OptimizedPics directory.

**Scenario.** Two invocations optimise distinct PNGs both named `same.png` from different directories at once. Both see `same 16.png` as free. Both return success with that path; the later atomic rename replaces the earlier image. There is only one file to represent two requests.

**Evidence — REPRODUCED.** `Sources/PNGOptimizer.swift:258-263` chooses then writes; lines 273-280 use `fileExists` without reservation. In a scratch run of 24 simultaneous one-shot processes, six fixture PNGs were copied into separate input directories under the same `same.png` name. Actual output:

```text
runs 24 success 24 distinct_paths 22 files 22
duplicates [('/tmp/cloppy-audit/race-different/same 16.png', [(13, 159754), (15, 614249)]), ('/tmp/cloppy-audit/race-different/same 11.png', [(16, 237177), (22, 237177)])]
errors []
```

The first duplicate joined source files of different sizes, so one requested result cannot be retrieved by its reported name. A separate 24-process run against the same input also had only 20 distinct output paths and files, with all 24 exits equal to 0.

**Suggested fix.** Reserve the final name with an exclusive create or equivalent no-replace operation, write a private temporary file, then commit only if the destination is still absent; retry the next suffix on collision. Keep a per-output-directory lock across processes if the filesystem API cannot provide atomic no-replace.

### A03 — Installer overrides can target the live instance

**What is wrong.** The script checks that a label begins `com.lez.cloppy`, but it does not require `--label` and `--prefix` to be supplied together or bind them to the same instance. Uninstall boots out `$LABEL` then deletes `$PREFIX/Cloppy.app`; with no prefix override, `$PREFIX` is production. With a prefix override but no label override, `$LABEL` is production.

**Scenario.** `./install.sh --uninstall --label com.lez.cloppy.test` would boot out the test label, then remove the production app and production cache. Conversely, `./install.sh --uninstall --prefix /tmp/cloppy-audit/test-install` would boot out production while deleting only a test app. Both are accepted option forms.

**Evidence — REASONED from code, with read-only `--print` checks.** `install.sh:149-160` says `launchctl bootout "$GUI/$LABEL"` followed by `rm -rf "$APP"` and, without a test prefix, `rm -rf "$HOME/Library/Caches/Cloppy"`. `./install.sh --print --label com.lez.cloppy.test` printed `app: /Users/lez/Library/Application Support/Cloppy/Cloppy.app` and `plist: /Users/lez/Library/LaunchAgents/com.lez.cloppy.test.plist`. `./install.sh --print --prefix /tmp/cloppy-audit/test-install` printed `label: com.lez.cloppy` and the test app/plist under `/tmp/cloppy-audit/test-install`. No uninstall was run.

**Suggested fix.** Require paired test overrides, and validate a single coherent target before any `launchctl` call. For uninstall, use a fixed production tuple or a fully isolated test tuple; refuse crossed combinations.

### A04 — A hung tool blocks the optimiser indefinitely

**What is wrong.** The optimiser has one serial queue. `runProcess` drains stderr to EOF and then waits for exit, with no deadline, cancellation or output bound.

**Scenario.** A pngquant or oxipng process hangs on a malformed PNG or filesystem I/O. Its stderr pipe never closes, `readDataToEndOfFile()` never returns, the queue never starts later screenshots, and their running cards and pending watcher paths remain indefinitely. A tool continuously writing stderr can also grow the captured `Data` without a cap.

**Evidence — REASONED from code.** `Sources/PNGOptimizer.swift:63` declares `DispatchQueue(label: "com.lez.cloppy.optimiser")`; lines 103-107 enqueue every file; lines 341-344 say `stderrPipe.fileHandleForReading.readDataToEndOfFile()` then `process.waitUntilExit()` with no timer or termination path. No hang was induced against the user's session.

**Suggested fix.** Give each tool a bounded runtime and stderr budget; terminate and reap a timed-out child, then fail that file so the queue advances. Keep the bounded diagnostic in the error card/log.

### A05 — Startup rescan races with FSEvents

**What is wrong.** `FolderWatcher` says its serial `eventQueue` owns `pending`, `failures`, and restart state, yet `start()` invokes `rescan()` on the main thread immediately after starting the FSEvents stream. The FSEvents callback runs on `eventQueue` and can read/write those same Swift collections at the same time.

**Scenario.** A screenshot arrives during a startup rescan of a busy folder. The callback and rescan both test/insert the same path in `pending`, potentially queueing two optimisations (and producing two named copies) or hitting undefined concurrent collection access.

**Evidence — REASONED from code.** `Sources/FolderWatcher.swift:41-45` declares `eventQueue` and `pending`; lines 86-89 say `startStream()` then `rescan()` directly; lines 100-120 process event paths and `pending` on the FSEvents queue; lines 305-316 say `!pending.contains(path), !failedUnchanged(path)` during rescan. No deterministic thread interleaving was attempted.

**Suggested fix.** Start the stream and perform the initial rescan on `eventQueue`, then keep every access to watcher-owned state on that queue. Add an assertion for queue ownership during development.

### A06 — Failed output tagging leaves a stray copy

**What is wrong.** `writeCopy` writes and then tags the new file. On output xattr failure it returns an error without removing the file. The caller sees no target and therefore cannot clean it up; the original is left untagged, so a retry chooses a suffixed name and may leave multiple stray copies.

**Scenario.** An output volume allows file creation but rejects this xattr (for example a filesystem without the attribute namespace). The OptimizedPics file exists despite a failed operation and no result card/clipboard update.

**Evidence — REASONED from code.** `Sources/PNGOptimizer.swift:261-269` says `try data.write(..., options: .atomic)` then `if let reason = Xattr.set(...) { return (nil, "cannot set xattr ...") }` with no removal; lines 199-202 exit on `target == nil`. The `tests/J02.sh` T7d failure is an unwritable-directory case, before this branch, and does not cover it.

**Suggested fix.** Remove the just-written file on tagging failure and report cleanup failure separately if removal also fails. Prefer tagging the private temporary file before publishing it.

### A07 — Pause exclusion is lost on delayed delivery or restart

**What is wrong.** Event acceptance checks only whether Cloppy is paused at callback time, not whether the file was added during a pause window. The window list is in memory only. Rescan consults the windows, but a restart forgets them.

**Scenario.** Pause, add a screenshot, Resume before its FSEvents event is delivered: the delayed event passes `!pause.isPaused` and is processed. Alternatively, add a screenshot while paused and restart Cloppy within the 10-minute rescan window: startup rescan treats it as an untagged recent file. Both violate the requested “screenshots added during the pause stay untouched after Resume” rule.

**Evidence — REASONED from code.** `Sources/FolderWatcher.swift:124-128` says `if pause.isPaused { ... return false }; acceptPending(path)`; lines 311-315 use `!pause.covers(added)` only in rescan. `Sources/MenuBar.swift:17-18` stores `openStart` and `windows` as instance fields only. `tests/J07.sh` exercises pause in one process but not delayed delivery or restart after a paused arrival.

**Suggested fix.** Apply the same added-date pause-window test to FSEvents paths. Persist the minimal pause cutoff/window information across restart, or define and test an explicit restart rule if persistence is unwanted.

### A08 — Cleanup can trash a younger replacement

**What is wrong.** The cleanup script collects old path names from `find`, then later passes each path to `/usr/bin/trash` without rechecking identity or birth time.

**Scenario.** While cleanup runs at login, an old `ScreenShots/a.png` is found; before the loop reaches it, another process renames that old file away and writes a new `a.png`. Cleanup trashes the new file even though it is younger than 30 days. The same applies to OptimizedPics. This is a race, not an assertion that it occurs in ordinary runs.

**Evidence — REASONED from code; script not run.** `/Users/lez/Customization/screenshot-cleanup/cleanup.sh:31-35` executes `find ... -Btime +30d -print0` into `out`, then invokes `$TRASH "$f"` for each stored path. `tests/cleanup-test.sh` uses a static fake tree and does not replace a selected path between those steps.

**Suggested fix.** Recheck file type, age, and identity immediately before trashing and avoid acting if they changed. For a strong guarantee against a concurrent rename/replacement, use an operation tied to an opened file identity rather than a path string.

### A09 — A growing file can bypass the maximum-size filter

**What is wrong.** The 50,000,000-byte limit is checked in `isCandidate` before waiting, not again when the file becomes stable or before `handOff`. The pipeline then loads the complete work PNG into `Data`.

**Scenario.** A file appears at 100 KB with no IEND and is accepted. It grows to 100 MB, stops, and gains IEND. The wait path hands it to the optimiser despite the advertised 50 MB ceiling, increasing disk, CPU, and memory use; a burst can queue more such work.

**Evidence — REASONED from code.** `Sources/FolderWatcher.swift:203-205` says `guard size <= FolderWatcher.maxBytes`; lines 240-245 call `self.handOff(path)` after the wait with no second limit; lines 258-264 enqueue it. `Sources/PNGOptimizer.swift:177-186` says `fm.contents(atPath: current.path)` and reads the whole work file into memory. T3 only tests a file that is already over 50 MB when first seen.

**Suggested fix.** Reapply regular-file and size checks at handoff, and use a bounded read or early file-size rejection in `PNGOptimizer` as a second limit.

### A10 — Raw XML interpolation can leave the agent down

**What is wrong.** Installer options are placed directly inside `<string>` elements without XML escaping. The script boots out the old job before generating and validating the new plist.

**Scenario.** A valid watched folder named `R&D`, or an extra argument containing `&`, produces malformed XML. An update boots out the running agent, installs a new app, writes an invalid plist and then `launchctl bootstrap` fails; the old service is no longer running.

**Evidence — REASONED from code.** `install.sh:149` says `launchctl bootout "$GUI/$LABEL"`; lines 185-200 put `<string>$WATCH</string>`, `<string>$arg</string>` and `<string>$LABEL</string>` in XML without encoding; line 220 checks `plutil` only after `launchctl bootstrap` at line 213. No real install was run.

**Suggested fix.** Encode plist strings through a plist-aware generator or XML-escape them; validate the complete plist before booting out the old job, then replace the service with rollback on bootstrap failure.

### A11 — Lock refusal and KeepAlive create a restart loop

**What is wrong.** A second app on the same cache exits 75, and the LaunchAgent is configured to restart every unsuccessful exit. The script allows another `com.lez.cloppy*` label with the same default cache unless the caller supplies extra cache arguments.

**Scenario.** A manually launched Cloppy owns the production cache when the agent starts, or another label is installed using the default cache. The agent repeatedly starts, logs the lock refusal, exits 75 and is restarted until the first instance stops; log size and launch churn grow.

**Evidence — REASONED from code.** `Sources/SingleInstance.swift:24-29` says `guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { ... exit(75) }`; `install.sh:202-205` emits `<key>SuccessfulExit</key><false/>` under `KeepAlive`; `install.sh:111-123` permits a second label without an isolated cache. This behavior was not induced on the live agent.

**Suggested fix.** Treat a lock refusal as a non-restartable exit or gate agent restart with a condition that distinguishes contention from a crash. Require test labels to use separate cache and log paths.

### A12 — Failure records for deleted paths accumulate

**What is wrong.** The watcher remembers each failed path in `failures`. It removes a record on success, or if `failedUnchanged` is later called for that missing path. The rescan iterates only names still present, and deleted events are not candidates, so a failed screenshot that is later deleted is never revisited and its record stays indefinitely.

**Scenario.** OptimizedPics is unwritable for weeks. Each new screenshot produces one remembered failure; the user or login cleanup removes old screenshots. The long-running Cloppy still retains every removed path and timestamp in memory. This is bounded only by process lifetime and number of distinct failures.

**Evidence — REASONED from code.** `Sources/FolderWatcher.swift:62` declares `private var failures: [String: FailureRecord] = [:]`; lines 273-277 insert after failure; lines 289-295 remove a missing record only when `failedUnchanged(path)` is called; lines 305-316 call that method only for names returned by `contentsOfDirectory`. `processEvent` at lines 113-120 accepts only Created/Renamed events. The tests cover repeat suppression for one existing failed file, not deletion of many failed files.

**Suggested fix.** Remove records on file removal/rename events or periodically prune records for paths that no longer exist. A bounded cache would also prevent unlimited growth when errors are frequent.

### A13 — LocalSend behavior differs from the written plan

**What is wrong.** PLAN §5.4 describes LocalSend as a share extension in the four-item Share menu. The implementation resolves LocalSend.app and opens the file with it instead. This workaround was explicitly recorded and user-checked in `JOBS.md`, so it is an **information-level specification mismatch**, not evidence that the current LocalSend flow is broken.

**Scenario.** Someone implementing or testing PLAN literally expects a LocalSend `NSSharingService` share sheet and delegate callbacks; the actual menu action invokes `NSWorkspace.open` with LocalSend.app.

**Evidence — REASONED from code and job record.** `Sources/ShareServices.swift:6-11` says `LocalSend is NO sharing service any more`; `Sources/ResultCards.swift:957-959` calls `NSWorkspace.shared.open([URL(fileURLWithPath: event.path)], withApplicationAt: appURL, ...)`. `JOBS.md:240-258` records that the extension did not deliver on this Mac and the user confirmed `open -a LocalSend <png>` worked. No live share was attempted in this audit.

**Suggested fix.** Update PLAN §5.4 to the accepted LocalSend behavior so later work does not undo it.

## Spec conformance

| PLAN item checked | Result |
|---|---|
| §1 and §2: watched PNG → copy in OptimizedPics; original bytes stay; clipboard gets copy | **Deviates at the shared copy entry for absolute symlinks (A01)**; ordinary regular-file path follows the design by code review. |
| §2 and §5.2: name clash → `<name> 2.png`, never replace an existing copy | **Deviates under concurrency (A02)**. |
| §2 and §4: Pause excludes arrivals during pause, including after Resume | **Deviates on delayed event/restart paths (A07)**. |
| §4: watcher 50 KB–50 MB; stable wait; 60 s rescan; FSEvents restart | **Deviates for growth beyond 50 MB (A09)**; wait, rescan and restart mechanisms are present. |
| §4: one serial optimiser; tool errors visible; log lines ISO-8601 UTC | **Mostly OK by code review**; a hung tool blocks progress (A04). |
| §4 and §6: one instance per cache; launchd restart on crash, Quit stays quit | **Deviates when a second process owns the lock (A11)**; exit-0 Quit itself matches the plist condition. |
| §5.1: exact pngquant arguments, oxipng `--strip safe`, keep pHYs, smaller-only result | **OK by code review and scratch one-shot outputs** for regular fixtures; symlink work copy breaks original safety (A01). |
| §5.2: write copy then tag original; copy tagged; failures leave no stray output | **Deviates on output xattr failure (A06)**; normal write/tag order is correct. |
| §5.4: bottom-right, max-five, 8 s hover hold, click-open, close/Restore/Show/Share, no removed gestures | **OK by code review** for the implemented cards; actual mouse drag/share placement remains a hand check. LocalSend mechanism differs from the plan (A13). |
| §6: paths, identifier, LaunchAgent location | **Defaults match**; installer override safety and XML handling deviate (A03, A10). |
| §7: screenshots-first Clop cut-over | **Documentation matches the current partial rollout**; this audit made no Clop/system changes. |
| §8: top-level, non-hidden files born over 30 days ago in both folders; optional Cloppy caches | **Static selection matches**; replacement race can trash a younger file (A08). |

## Test gaps

- `tests/J02.sh` T7b runs clashes sequentially; it cannot catch A02. A concurrent test needs different source images with the same basename and must require a unique returned path for every success.
- J02/J03 do not use a source symlink. A01 needs both absolute and relative symlinks, plus a check that the target's bytes, dates, permissions and xattrs remain unchanged. The watcher probe in this audit skipped a symlink; the one-shot path did not.
- J02 T7d fails before copy creation. It does not exercise the output-tagging failure branch in A06. T3 starts with an already oversized file and misses A09. It also checks `note.txt` rather than non-PNG bytes under a `.png` name.
- J07's pause check does not cover an event delivered after Resume or a restart following paused arrivals (A07). J07's installer safety check uses a fake HOME but does not cross `--label` and `--prefix` (A03) or include XML metacharacters (A10).
- J03's debug `drag` path deliberately skips `beginDraggingSession` for synthetic events (`Sources/ResultCards.swift:1391-1400`), so C25 verifies drag classification and card immobility, not a real file drag. C18/C32/C39/C41 are log/simulation checks; actual share UI, LocalSend transfer, default-app open, hover and screen placement still need the user hand check recorded in `JOBS.md`.
- `screenshot-cleanup/tests/cleanup-test.sh` uses a static tree. It proves ordinary age/hidden/subfolder selection but cannot catch A08. It does not test a target directory that is replaced or retargeted during cleanup.
- No test uses a tool that hangs or floods stderr (A04), forces an FSEvents event during startup rescan (A05), or measures failure-record growth after files are deleted (A12). These need isolated scratch processes and strict cleanup of only their PIDs.

## Checked and found OK

- `DebugCommands` is constructed only under `if config.debugCommands` (`Sources/AppDelegate.swift:44-46`); the sole distributed-notification observer is in its initializer (`Sources/DebugCommands.swift:68-80`). `Config.parse` sets the flag only for the literal `--debug-commands` argument (`Sources/Config.swift:113-115`). No notification command can enable the channel in an already running normal app by the code reviewed.
- The configured watcher path is realpathed and must exist (`Sources/Config.swift:194-204`); the same-folder guard resolves an existing optimized directory or its deepest existing ancestor (`Sources/Config.swift:146-150`, `209-224`). The scratch watcher probe did not process an absolute symlink under the watched folder.
- The normal pipeline uses `--speed 4 --quality 0-100 --skip-if-larger` and oxipng `--strip safe`; it avoids `pngquant --strip` (`Sources/PNGOptimizer.swift:156-175`). Tool stdout goes to the null device, and stderr is drained before `waitUntilExit`, avoiding the ordinary full-pipe deadlock (`Sources/PNGOptimizer.swift:330-344`).
- The regular folder-copy path checks source inode, size and mtime before publication, writes the copy before setting the source marker, and removes that copy if source tagging fails (`Sources/PNGOptimizer.swift:188-211`). These protections do not close A01/A02/A06 or the small time-of-check gap after the stamp check.
- Output bytes are written with `.atomic`, so the normal path publishes a complete file or no final file on an interrupted write (`Sources/PNGOptimizer.swift:261-264`). This does not make the destination name exclusive (A02).
- Normal card ownership uses weak links from callbacks/views to cards, invalidates hide/progress timers on close, and drops panel content (`Sources/AppDelegate.swift:40-41`, `Sources/ResultCards.swift:755-760`, `1266-1280`). I found no concrete retain cycle in that path. The removed ⌘C, Quick Look, selection, double-click, Open button and drag-right-to-close behaviors are absent from the current action/event switch; historical comments remain in tests/JOBS.
- The cleanup script selects only direct regular, non-hidden files for aged trashing and direct regular files in the cache subfolders. It skips missing OptimizedPics/Cloppy cache directories. It does not follow symlink entries discovered *inside* a target directory (`cleanup.sh:31`, `50-59`, `70-85`). Its separate tests were read, not executed.
- `Log` opens with `O_APPEND|O_CLOEXEC` and flattens multiline messages; the LaunchAgent's shared stdout/stderr path will not overwrite app log lines by stale offsets (`Sources/Log.swift:17-26`, `32-46`). It has no rotation, so persistent lock/crash loops remain a growth risk (A11).

## Reproduction command detail

The following are the significant scratch commands, reproduced here to distinguish executed checks from code-only findings. All files named below are under `/tmp/cloppy-audit/` except the audited worktree binary and the read-only fixture sources.

```sh
./build.sh
mkdir -p /tmp/cloppy-audit/input /tmp/cloppy-audit/output /tmp/cloppy-audit/cache
cp /tmp/cloppy-fixtures/png/*.png /tmp/cloppy-audit/input/
./install.sh --print --label com.lez.cloppy.test
./install.sh --print --prefix /tmp/cloppy-audit/test-install
```

For A01, I copied one already optimised scratch output to `/tmp/cloppy-audit/input/symlink-metadata.png`, inserted the valid 24-byte PNG `tEXt` chunk `Comment\0test` immediately before IEND in that scratch copy, and created an **absolute** symlink `/tmp/cloppy-audit/input/metadata-link.png` to it. The exact app invocation in the `python3 -c` check was:

```sh
build/Cloppy.app/Contents/MacOS/Cloppy --optimise-copy /tmp/cloppy-audit/input/metadata-link.png --optimized-dir /tmp/cloppy-audit/symlink-out --cache-dir /tmp/cloppy-audit/cache --log /tmp/cloppy-audit/symlink.log
```

The Python wrapper recorded source size, SHA-256, and nanosecond mtime immediately before and after this command; its actual output is pasted under A01. For A02, the Python wrapper copied six distinct fixture PNGs cyclically to `/tmp/cloppy-audit/race-input/{0..23}/same.png`, started 24 processes with `subprocess.Popen` using this argument shape, and collected each exit code/stdout/stderr:

```sh
build/Cloppy.app/Contents/MacOS/Cloppy --optimise-copy /tmp/cloppy-audit/race-input/N/same.png --optimized-dir /tmp/cloppy-audit/race-different --cache-dir /tmp/cloppy-audit/cache --log /tmp/cloppy-audit/race-different.log
```

The watcher isolation check launched this exact argument vector through `subprocess.Popen`, waited four seconds, then sent SIGTERM to that returned PID only:

```sh
build/Cloppy.app/Contents/MacOS/Cloppy --watch /tmp/cloppy-audit/watch-symlink --optimized-dir /tmp/cloppy-audit/watch-opt --cache-dir /tmp/cloppy-audit/watch-cache --log /tmp/cloppy-audit/watch-symlink.log --pasteboard com.lez.cloppy.audit1 --debug-no-fsevents --rescan-interval 1
```

The escalated run exited 0 after SIGTERM and logged `started`, `fsevents disabled`, `watching`, and `stopped (signal 15)`, with no source change or output copy. No conclusions about real mouse input, live share extensions, TCC prompt persistence after reinstall, or Clop settings were drawn from these checks.

## Supervisor QC (Claude, 2026-10-13)

Every finding was checked against the code at `bffdbae`; A01 was re-reproduced independently
(`/tmp/cloppy-qc/audit-verify/a01.sh`: an already-optimal PNG plus a `tEXt` chunk, absolute symlink,
`--optimise-copy` → rc 0, "already optimal", and the link's TARGET went 133,748 → 133,724 bytes).
"Live" = the installed screenshot watcher.

| ID | Auditor | Verdict | Live exposed? | Supervisor severity |
|---|---|---|---|---|
| A01 | High | Confirmed (reproduced) | No: the watcher's `regularFileSize` does not follow links, so symlinks are skipped. The J05 drop zone will use the same copy pipeline | High; fix before J05 |
| A02 | High | Confirmed (code) | Hardly: one app has one serial optimiser, so it needs two processes writing one folder (or another app creating the same name in the gap) | Medium |
| A03 | High | Confirmed (code): `TEST_LAYOUT` comes only from `--prefix`, bootout uses `$LABEL`; also `./install.sh --label com.lez.cloppy.x` alone would overwrite the live app and add a 2nd agent on the same cache (→ A11). `tests/J07.sh` always passes both, so it is safe today | Footgun for workers | High |
| A04 | High | Confirmed (code): no deadline in `runProcess` | A hung tool would stall every later screenshot until restart | Medium |
| A05 | Medium | Confirmed: stream runs on `eventQueue`, the first `rescan()` on the main thread | Startup only | Medium |
| A06 | Medium | Confirmed (code) | Needs a volume that takes files but not xattrs; OptimizedPics is APFS | Low |
| A07 | Medium | Confirmed (code); the delayed-delivery window is the 0.5 s stream latency; restart behaviour was never specified | Rare | Low |
| A08 | Medium | Confirmed (code); needs a rename+replace of a >30-day-old file during the seconds cleanup runs | Rare | Low |
| A09 | Medium | Confirmed (code) | Rare | Low |
| A10 | Medium | Confirmed (code); only with `&`/`<` in paths or args | No (plain paths) | Low |
| A11 | Low | Confirmed (code); launchd throttles the restarts, each one logs a line | Only with a 2nd instance | Low |
| A12 | Low | Confirmed (code); tiny | — | Low |
| A13 | Info | **Rejected**: PLAN.md §5.4 lines 163–165 already describe LocalSend via Open With (updated 2026-10-13) | — | — |
