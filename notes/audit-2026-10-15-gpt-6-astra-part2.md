# Cloppy independent audit, part 2 — 2026-10-15–16

- Commit audited: `ffba3f83a3837785860e9c8bcfe89b875ce57d0f` (`job/audit-3`, “Log J13 merge”). Both HEAD and main contained `0be22ea`, “Merge job/13-audit2-fixes: second audit's findings B01-B08 + injection order, originals read-only”. No inspection or modification of the J13 worktree was needed.
- Auditor: Codex, AUDIT-3 (requested model: GPT-6 Astra).
- Scope: verify B01–B08 and the injection-order correction; review the J13 diff and affected callers; run the permitted independent probes, real Ghostscript against copies of the four research PDFs, and real output-permission failures. No product/test/script fixes.
- Repository output: this note only. Scratch scripts, logs and generated files are retained under `/tmp/cloppy-audit3/`.
- Executed versus read: build, shell syntax checking, print-only installer probes and isolated scratch Cloppy probes were executed. Repository test suites were **read, not executed**, following the user's clarification described below. Historical suite counts are not fresh evidence.

## Summary

Most of J13 works in the independent probes: nested FSEvents no longer traps; descriptor tagging protects replacement files and symlink targets; FIFO inputs fail immediately; pause prevents rescan acceptance; running cards survive hover transitions; and the render child is actually interrupted at its deadline.

Five findings remain, with reproduced evidence:

1. **C01 / High:** test-install isolation still accepts aliases to live watch/cache/log/output paths and a direct live `--pdf-dir`. The original prefix and duplicate-option cases are fixed, but isolation as a whole is incomplete.
2. **C02 / Medium:** the new asynchronous destination fallback reads a mutable pasteboard without a change-count check and can optimise a different file that was never dropped.
3. **C03 / Medium:** the destination's no-snapshot hover fallback still blocks the main thread; the cached path is fast.
4. **C04 / Medium:** a PDF report containing both lost-ink and unchecked pages displays only the lost-ink pages, suppressing the incomplete-check warning.
5. **C05 / Low:** output-permission failures are reported as “No such file or directory” because cleanup overwrites the original errno.

All four research PDFs returned `check=ok`, with the expected adaptive DPI choices, unchanged page counts, retained Author/Title/Subject/Keywords where present, blank dates, and Ghostscript's accepted Producer stamp. The deliberately bad real-Ghostscript recipe still warned on pages 9 and 33. A read-only output directory left no visible or hidden result files and no work files in either pipeline.

## Execution scope and safety

Read first: `/tmp/cloppy-qc/briefs/AUDIT3.md`, AGENTS.md, PLAN.md, JOBS.md's end, DECISIONS.md, the previous audit including B01–B08, its gaps and Supervisor QC, and `/tmp/cloppy-qc/briefs/J13.md`. Initial `git status --short --branch` was clean. Source review concentrated on the diff from `2e3ada1` to HEAD and `Config`, `FolderWatcher`, `PNGOptimizer`, `PDFCompressor`, `RenderCheck`, `DropZone`, `ResultCards`, `Settings`, `MenuBar`, `main.swift`, and installer/test entry points.

The eight requested suites contain forbidden actions: general-pasteboard changeCount queries, `launchctl print`, and/or non-print fake-HOME installation operations. I offered either safely adapted scratch copies or skipping the affected suites. The user explicitly chose **“Skip suites that contain prohibited actions.”** Consequently all eight were skipped, and no adapted suite was run. J07 was excluded from the outset. The independent probes below do not call launchctl/install/uninstall or query the general pasteboard.

All directly launched Cloppy processes used `--debug-no-drag-monitor`, private cache/log/output paths, named result and drag pasteboards, and command-line settings or a scratch settings file. App-mode probes additionally used `--debug-no-activate`; interactive probes used the app's debug channel and disabled clipboard writes. Each broadcasting harness checked for any pre-existing `--debug-commands` Cloppy and waited for its child's `debug commands enabled` line. No real mouse/keyboard events, focus changes, app opens or shares were invoked. Termination targeted only the harness's own child processes. The internal `--render-check` child exits before log/filesystem/settings/AppKit-loop setup and never accesses a pasteboard.

The live process, observed through process listings rather than launchctl, remained:

```text
12394 /Users/lez/Library/Application Support/Cloppy/Cloppy.app/Contents/MacOS/Cloppy
```

This was recorded before the first runtime batch and after each completed runtime group, including the final batch. The live settings/cache/log were not opened for inspection or changed. No production install plan was applied. Scratch symlinks used for print-only installer checks were never passed to a running Cloppy. The four allowed originals were read only to create initial and verification copies in scratch; original hashes and mtimes matched afterward. No writes occurred in `/tmp/cloppy-audit2/` or the J13 worktree.

The first probe batch used `caffeinate -i` as the brief requested. When the user said to cancel caffeinate, that batch and wrapper had already exited. All subsequent commands ran without caffeinate.

### Commands executed

```sh
./build.sh
zsh -n build.sh install.sh tests/*.sh
./install.sh --print
# Additional --print cases are fully recorded in the two installer JSON files below.
python3 /tmp/cloppy-audit3/pdf-fixtures.py
caffeinate -i python3 /tmp/cloppy-audit3/run-original-probes.py
python3 /tmp/cloppy-audit3/followup-probes.py > /tmp/cloppy-audit3/followup.output.txt 2>&1
python3 /tmp/cloppy-audit3/finish-runtime.py
```

`run-original-probes.py` sequentially invoked the copied/adapted `probe.py nested`, `probe.py fifo`, `cli-probes.py`, and `ui-probes.py`. `finish-runtime.py` sequentially invoked `stale-probe.py` and `pdf-followup.py`. Scripts contain the exact argument vectors, timeouts and fixture recipes. Re-running them requires fresh case directories; they are retained as audit evidence, not presented as reusable repository suites.

Build first failed in the sandbox at the Swift/Clang module cache (`Operation not permitted`); the cascading SDK diagnostic is not treated as a product failure. The permitted escalated `./build.sh` exited 0 with no compiler warnings:

```text
/Users/lez/Customization/cloppy-worktrees/audit-3/build/Cloppy.app: replacing existing signature
Built /Users/lez/Customization/cloppy-worktrees/audit-3/build/Cloppy.app
```

Shell syntax checking exited 0 with no output. Scratch runtime batches used the permitted escalation. No network, installs/upgrades, disk image or Git escalation was used.

Harness corrections, kept visible in the evidence:

- The first UI probe mistakenly sent `menu pause` a second time to resume. That command is idempotent, not a toggle. Its `resumed_result False` is a harness mistake. The separate `pause-resume` probe sent `menu resume` and confirmed processing after resume.
- The first stale-drop probe waited for `zone hidden (drop)` while the synthetic zone had never been shown, so it stopped with an assertion after measuring the cold-hover delay. Its child was stopped in `finally`. The corrected probe used the completed dump as the synchronization point, changed the named pasteboard during the pending background read, and finished successfully.
- The copied deadline probe uses a 1-second budget, matching the previous audit's successful slow-page reproduction; its old script's 0.1-second budget could expire during tool startup.

## B01–B08 and test-injection status

“Fixed” here refers to the specified defect and observed probes, not to a full-suite certification.

| Item | Status | Independent evidence |
|---|---|---|
| B01 — installer isolation | **Partly fixed** | Production prefix, existing symlink prefix, duplicate cache flag, extra watch flag and production settings file all rejected in print-only mode, exit 64. Default and legitimate scratch plans exit 0. Resource-path aliases and direct production PDF output still pass: C01. |
| B02 — nested monitored folders | **Fixed** | Original non-PNG-child crash probe stayed alive and exited cleanly when stopped. Real FSEvents with parent + child PNGs produced exactly two copies and one source line for each; child `.txt` did not crash. Callback now uses its stream's owner/context (`FolderWatcher.swift:198–213`). |
| B03 — source tagging | **Fixed for replacement/symlink race** | `replace-before-tag` removed the first result and retried; replacement then optimised once. `symlink-before-tag` left its bait unmarked and output empty. The fd is opened read-only and retained through `fsetxattr`; path identity checked at `PNGOptimizer.swift:314–318`. A 0444 source failed tagging without a copy or marker. Same-inode concurrent content modification remains a boundary, not exercised. |
| B04 — render deadline / unchecked pages | **Partly fixed** | 400,000-rectangle single-page check returned in **1.348 s** with `not checked — render check timed out after 1 s`, exit 0, published copy. Black-to-blank warned; identical control clean. Mixed lost/unchecked pages are detected in the child but not all exposed by the parent: C04. |
| B05 — FIFO acquisition | **Fixed** | PNG FIFO: exit 1 in **0.008 s**; PDF FIFO: exit 1 in **0.007 s**; both `not a regular file (FIFO)`. Mixed FIFO/FIFO/PNG drop produced only `good.png` and the app remained healthy. Nonblocking open + descriptor regular-file validation present in both pipelines. |
| B06 — pause/rescan | **Fixed** | With FSEvents disabled and 5 s rescans, a file copied before Pause stayed unprocessed across two rescans; `menu resume` then produced the result. Current pause guard and historic-window filter both remain. |
| B07 — running-card auto-hide | **Fixed** | With two 7 s tool delays and hover on/off, dump after 8.7 s showed `state=running hidesIn=running`; completion showed `state=done hidesIn=8.0`; 8.5 s later `cards 0`. Scheduling and callback both guard running state. |
| B08 — destination reads | **Partly fixed** | Snapshot path: pending-read dump **0.004 s**, hover **0.006 s**, drop **0.029 s**, `destReads=0`. Cold hover still blocks **2.012/2.022 s** with a 2 s slow-destination hook (C03); deferred fallback can consume a newer drag (C02). |
| Test injection — tag-original | **Fixed** | Writable source plus `--debug-fail tag-original` produced the intended error, no source marker and no output. Injection now precedes the real `fsetxattr` (`PNGOptimizer.swift:325–331`). |

### Probe output excerpts

These are actual output/log lines; full logs remain in scratch.

```text
# Copied probe.py nested
ready True
poll_after_probe None
final_returncode 0

# Real FSEvents parent + child PNG follow-up
nested_png_completed True
nested_outputs ['child.png', 'parent.png']
nested-png exit 0

# Source tag probes
replace observed True
replace marker true bait_marker  outputs ['source.png']
symlink observed True
symlink marker  bait_marker  outputs []
injection observed True
injection marker  bait_marker  outputs []
readonly observed True
readonly marker  bait_marker  outputs []

# Corrected pause probe
pause_over_two_rescans_outputs []
resume_result True
pause-resume exit 0

# FIFO follow-up
fifo png rc 1 seconds 0.008 stderr Cloppy: not a regular file (FIFO)
fifo pdf rc 1 seconds 0.007 stderr Cloppy: not a regular file (FIFO)
fifo_drop_good_processed True outputs ['good.png']
fifo-drop exit 0
```

Replacement ordering, from the log:

```text
2026-10-15T13:36:43Z debug: source replaced by a new file right before tagging: /private/tmp/cloppy-audit3/followup/replace/watch/source.png
2026-10-15T13:36:43Z changed during optimisation, retrying /private/tmp/cloppy-audit3/followup/replace/watch/source.png
2026-10-15T13:36:44Z optimised /tmp/cloppy-audit3/followup/replace/out/source.png 486642 -> 133724 bytes (-73%) [folder]
2026-10-15T13:36:47Z error /private/tmp/cloppy-audit3/followup/injection/watch/source.png: cannot set xattr com.lez.cloppy.optimised: debug-fail tag-original
2026-10-15T13:36:49Z error /private/tmp/cloppy-audit3/followup/readonly/watch/source.png: cannot set xattr com.lez.cloppy.optimised: Permission denied
```

The previous CLI probes, including their positive and negative renderer controls:

```text
PNG 0 rc 0 stdout /tmp/cloppy-audit3/cli/png/out/截图 café é PM.png stderr
output_bytes 133724 marker true
PNG 1 rc 0 stdout /tmp/cloppy-audit3/cli/png/out/截图 café é PM 2.png stderr
output_bytes 133724 marker true
symlink rc 1 stderr Cloppy: not a regular file (symbolic link) source_unchanged True
pdf-bad budget 5 elapsed 0.472 rc 0 stdout /tmp/cloppy-audit3/cli/pdf-bad/out/source.pdf dpi=300 check=warning Check pages 1 stderr  source_unchanged True
pdf-good budget 5 elapsed 0.388 rc 0 stdout /tmp/cloppy-audit3/cli/pdf-good/out/source.pdf dpi=300 check=ok stderr  source_unchanged True
pdf-deadline budget 1 elapsed 1.348 rc 0 stdout /tmp/cloppy-audit3/cli/pdf-deadline/out/source.pdf dpi=300 check=warning not checked — render check timed out after 1 s stderr  source_unchanged True
```

## Suite results

No suite pass/fail totals are claimed. All entries below are **not run**, per the user's clarification. Independent probe observations above do not count as running J13 or any other suite.

| Requested command | Result | Pass / fail counts | Prohibited action found in suite |
|---|---|---|---|
| `zsh tests/J02.sh` | Skipped | N/A | `--general-changecount`, lines 155, 530 |
| `zsh tests/J03.sh` | Skipped | N/A | `--general-changecount`, lines 297, 1275 |
| `zsh tests/J05.sh` | Skipped | N/A | `launchctl print`, line 124; general changeCount, 322, 807 |
| `zsh tests/J06.sh` | Skipped | N/A | `launchctl print`, line 123; general changeCount, 309, 906 |
| `zsh tests/J10.sh` | Skipped | N/A | `launchctl print`, line 118; non-print installer cases |
| `zsh tests/J11.sh` | Skipped | N/A | `launchctl print`, line 115; fake-HOME uninstall, line 698 |
| `zsh tests/J12.sh` | Skipped | N/A | `launchctl print`, line 75 |
| `zsh tests/J13.sh` | Skipped | N/A | `launchctl print`, line 93; non-print installer cases |

J07 was not run, as explicitly excluded by the brief. `zsh -n` checked syntax only and executed none of the suite bodies.

## Research PDF results

Engine: `/opt/homebrew/bin/gs` **10.08.0**, through the audited `--compress-pdf` one-shot pipeline, with scratch input/output/cache/log and named pasteboard arguments. Input copies came from precisely the four paths in `notes/pdf-research.md`. No fake gs was used for this table.

| PDF | Pages before/after | Input bytes | Output bytes | Savings | DPI | Render result | Whole command time |
|---|---:|---:|---:|---:|---:|---|---:|
| paper | 41 / 41 | 23,295,961 | 17,254,773 | 25.93% | 300 | `check=ok` | 12.383 s |
| tng | 17 / 17 | 4,223,333 | 1,079,584 | 74.44% | 150 | `check=ok` | 0.700 s |
| thesis | 128 / 128 | 7,647,603 | 3,721,257 | 51.34% | 150 | `check=ok` | 2.657 s |
| manual | 33 / 33 | 3,930,785 | 1,371,747 | 65.10% | 100 | `check=ok` | 0.939 s |

Every command exited 0 with empty stderr. Each output had `com.lez.cloppy.optimised=true`. `qpdf --check` (12.4.2) returned 0 for all four and reported no syntax or stream encoding errors; this does not prove visual/content fidelity. Scratch inputs and verification copies of all originals had unchanged SHA-256, and original mtimes matched.

Metadata was inspected with the existing `pdfmeta` helper copied to scratch after reviewing its source, plus `mutool show <scratch-file> trailer/Info`:

| PDF | Author / Title / Subject / Keywords | Dates in output | Producer in output |
|---|---|---|---|
| paper | All absent before and after; Creator retained | `/CreationDate ()`, `/ModDate ()` | `GPL Ghostscript 10.08.0` |
| tng | All four retained, including UTF-16 Author/Title/Subject/Keywords | Both empty | Same accepted gs stamp |
| thesis | Chinese Author/Title/Subject retained; Keywords absent before/after | Both empty | Same accepted gs stamp |
| manual | Author `manager` retained; Title/Subject/Keywords absent before/after | Both empty | Same accepted gs stamp |

The older 13.12 MB TNG research baseline is no longer the input on disk. Its current input Producer is `GPL Ghostscript GIT PRERELEASE 10.09.0`, consistent with the already-recompressed file recorded in JOBS.md. The 74.44% saving above is measured against today's 4,223,333-byte copy, not the older baseline.

Actual normal-output lines:

```text
/tmp/cloppy-audit3/research/paper/out/paper.pdf dpi=300 check=ok
/tmp/cloppy-audit3/research/tng/out/tng.pdf dpi=150 check=ok
/tmp/cloppy-audit3/research/thesis/out/thesis.pdf dpi=150 check=ok
/tmp/cloppy-audit3/research/manual/out/manual.pdf dpi=100 check=ok
```

Known-bad real-Ghostscript control, `--debug-pdf-recipe ebook15`, exit 0, 6.550 s:

```text
/tmp/cloppy-audit3/research/known-bad/out/paper.pdf dpi=300 check=warning Check pages 9, 33
```

Full metadata, command times, qpdf output, xattrs, hashes and Info dictionaries: `/tmp/cloppy-audit3/research/{inputs,results}.json` and `known-bad/result.json`. The app's grayscale ink metric was exercised, but I did not visually compare every page, verify all text/link/annotation semantics, or claim that `check=ok` establishes losslessness.

## New findings

| ID | Severity | Location at audited commit | Evidence | Finding |
|---|---|---|---|---|
| C01 | High | `install.sh:276–309` | Reproduced, print-only | Remaining live-resource isolation bypasses |
| C02 | Medium | `Sources/DropZone.swift:404–415` | Reproduced | Deferred fallback processes a later pasteboard payload |
| C03 | Medium | `Sources/DropZone.swift:359–369`, `:447–451` | Reproduced with delay hook | Uncached hover still blocks the main thread |
| C04 | Medium | `Sources/PDFCompressor.swift:247–260` | Reproduced | Mixed warnings hide unchecked pages |
| C05 | Low | `Sources/PNGOptimizer.swift:396–398`, `:440–446` | Reproduced | Cleanup destroys useful write-error errno |

### C01 — Test isolation still accepts live resource destinations

**REPRODUCED in `--print` only. No unsafe plan was executed.** J13 correctly physically resolves the test prefix and settings-file path, rejects the production prefix/descendants, and rejects duplicate isolation flags. However watch/cache/log/PNG-output checks still use the lexical `resolved_path` function (`install.sh:276–293`). `--pdf-dir` is counted for duplicates but its value is never checked against production. The app resolves path aliases and performs actual IO at those destinations.

A scratch symlink to the live cache, log, watch folder or PNG output passes the check. An explicitly supplied live PDF output path passes directly. Actual results:

```text
--cache-dir alias rc 0
--log alias rc 0
--optimized-dir alias rc 0
--watch alias rc 0
direct --pdf-dir rc 0
```

Each command used a paired scratch label/prefix. For example:

```sh
./install.sh --print --label com.lez.cloppy.audit3 \
  --prefix /tmp/cloppy-audit3/install --watch /tmp/cloppy-audit3/watch -- \
  --cache-dir /tmp/cloppy-audit3/alias-cache-dir
# alias-cache-dir -> /Users/lez/Library/Caches/Cloppy

./install.sh --print --label com.lez.cloppy.audit3 \
  --prefix /tmp/cloppy-audit3/install --watch /tmp/cloppy-audit3/watch -- \
  --pdf-dir /Users/lez/Documents/CloppyBk
```

Full accepted argument vectors/output: `/tmp/cloppy-audit3/installer-bypasses.json`. Existing literal production prefix, duplicate cache, extra watch, settings and symlink-prefix refusals are in `installer-results.json`.

**Failure path / impact:** if one of these accepted test plans were installed, its watcher could process real screenshots, its logs/results could be written to live paths, or its cache could collide with the real instance. A cache lock does not make all such effects safe: filesystem/log setup precedes lock acquisition in `main.swift`. This violates the isolation promise in PLAN §6; it is a residual form of B01/A03, not proof that the production-prefix fix failed.

**Suggested fix:** use physical resolution consistently for all effective resource destinations, explicitly cover PDF output, and reject live resource directories and their sensitive descendants. Validate automatically appended destinations as well as explicit extras. Add print-only alias cases for every critical path.

### C02 — A delayed drop read consumes a different drag's file

**REPRODUCED.** In the no-snapshot branch, `performDragOperation` saves an `NSPasteboard` object and reads it later on `dropQueue`:

```swift
let pasteboard = sender.draggingPasteboard
 dropQueue.async { [weak self] in
    guard let self else { return }
    let urls = self.destinationRead(from: pasteboard, logOthers: true)
    self.processDroppedFiles(urls)
}
```

There is no saved changeCount or comparison before/after that read. Unlike the background monitor's guarded snapshot, this object still refers to a mutable pasteboard. The comment at lines 406–407 calls this stale-drag rejection, but processing whatever it contains later is the opposite.

Probe: start a scratch instance with `--debug-slow-dest-read 2`, named drag pasteboard, no monitor and no clipboard writes. Send `drop-sim <scratch>/intended.png`. After the main-thread entry callback returns (measured via `dump`), the second, asynchronous read is pending. The separate named-pasteboard helper replaces its contents with `<scratch>/not-dropped.png`; no drop command is sent for that second file. Actual output:

```text
cold_destination_dump_seconds 2.022
stale_read_completed True outputs ['not-dropped.png']
2026-10-15T16:05:10Z source /tmp/cloppy-audit3/followup/drag-stale-2/not-dropped.png
2026-10-15T16:05:10Z optimised /tmp/cloppy-audit3/followup/drag-stale-2/out/not-dropped.png 486642 -> 133724 bytes (-73%) [copy]
```

`intended.png` produced no result. This uses actual destination callbacks and a controlled delay, not synthetic OS input. A genuine slow-provider/new-drag interaction was not performed on the user's session.

**Impact:** wrong file is copied/compressed and, when enabled in normal operation, may replace the user's clipboard. It can also read a newly dragged file that the user did not drop onto Cloppy. This is a regression introduced by moving the fallback read asynchronously without preserving drag identity.

**Suggested fix:** capture immutable validated URLs for the accepted drag, or capture its changeCount and verify it before and after the asynchronous read, discarding changed payloads. Keep acceptance/sequence identity tied to the same snapshot. Add a test that changes the named pasteboard while the fallback read is pending.

### C03 — No-snapshot hover still performs synchronous work on main

**REPRODUCED with the app's delay hook.** `draggingEntered` uses a cached snapshot when available, but its fallback still calls `destinationRead` synchronously at `DropZone.swift:368`. That function sleeps for the test hook and calls `droppableURLs`, which reads URLs and `lstat`s them. These are AppKit destination callbacks on the main thread.

With `--debug-slow-dest-read 2` and no completed monitor snapshot, `dump` response took **2.012 s** in the initial probe and **2.022 s** in the corrected stale-drag probe. With a completed snapshot, hover/drop dumps took **0.006 / 0.029 s**, and `destReads` stayed zero.

**Impact / qualification:** the common, completed-snapshot route is fixed as J13 intended. The residual route occurs if a new pasteboard generation reaches a still-visible zone before its background snapshot is available (or in the debug no-monitor path). A slow provider or filesystem check there still freezes menus/cards/Pause. The real timing/focus interaction remains a hand check; the synchronous code path and controlled main-thread stall are reproduced.

**Suggested fix:** make the fallback acceptance asynchronous or temporarily decline until an appropriate snapshot is ready; never resolve URLs or validate filesystem paths in a main-thread hover callback. Cover both snapshot-present and snapshot-missing cases in responsiveness tests.

### C04 — Lost-ink warning suppresses unchecked-page warning

**REPRODUCED.** J13 carries both `flaggedPages` and `uncheckedPages` from the renderer, but `finish` formats them through mutually exclusive branches:

```swift
} else if !warningPages.isEmpty {
    warning = "Check pages \(pageList(warningPages))"
} else if gsError {
    warning = "Check the whole document (gs reported an error)"
} else if !uncheckedPages.isEmpty {
    warning = "not checked (could not render pages \(pageList(uncheckedPages)))"
}
```

The two-page fixture has a black rectangle removed from page 1 and a zero-size MediaBox on page 2. A scratch fake gs copies the candidate, isolating the render/report pipeline. Direct child output, exit 0:

```text
rendercheck flagged=1 unchecked=2 worstpage=1 worstpct=100.0 pages=2/2
```

The compression pipeline, exit 0, 0.393 s:

```text
/tmp/cloppy-audit3/pdf-mixed/out/source.pdf dpi=300 check=warning Check pages 1
```

The published result and log omit the fact that page 2 was never checked. This is not a false `check=ok`, but a misleadingly incomplete list of pages requiring attention, contrary to PLAN §5.3's requirement that unrenderable pages be named. The child process itself correctly detected both conditions.

**Suggested fix:** combine warning categories rather than choose one; preserve separate lost-content and unchecked-page lists in the result/card/log. Add a mixed-condition test, beyond J13's separate all-ink-loss and all-unchecked cases.

### C05 — Cleanup changes output-write errors into “No such file or directory”

**REPRODUCED with actual directory permissions, no fault-injection hook.** Both PNG and PDF publish into an existing scratch output directory set to mode 0555. Each correctly failed without leaving any result/temp/work file and preserved source bytes. But both reported:

```text
Cloppy: cannot write into /tmp/cloppy-audit3/readonly-output-png/out: No such file or directory
Cloppy: cannot write into /tmp/cloppy-audit3/readonly-output-pdf/out: No such file or directory
```

The directory exists; its permissions prevent creating the temp. `writeNewFile` returns only a Boolean. `writeCopy` then attempts to remove the nonexistent temp before formatting `strerror(errno)`:

```swift
guard PNGOptimizer.writeNewFile(at: tmp, data: data, mode: 0o644) else {
    try? fm.removeItem(atPath: tmp)
    return (nil, "cannot write into \(dir): \(String(cString: strerror(errno)))")
}
```

The cleanup overwrites the useful original error. A write failure inside `writeNewFile` can likewise lose errno through close/unlink.

**Impact:** diagnostic accuracy only in these probes; publication/source safety held. Users may be sent looking for a missing directory rather than fixing permissions or free space.

**Suggested fix:** capture and return the original errno/error at the failing open/write call and use it after cleanup; keep cleanup best-effort. Assert the actual cause in output-failure tests.

## Filesystem failure experiment

A read-only output-folder simulation was sufficient for the brief's “disk-full or read-only” requirement, so no disk image/admin/mount operation was needed. Both scratch output directories were restored from 0555 to 0755 in `finally` blocks.

| Pipeline | Exit | Time | Output contents including hidden files | Work children left | Source SHA unchanged |
|---|---:|---:|---|---|---|
| PNG | 1 | 0.355 s | `[]` | `[]` | true |
| PDF, real gs on scratch TNG copy | 1 | 0.674 s | `[]` | `[]` | true |

Actual failure messages are quoted in C05. This checks permission failure at output creation; actual ENOSPC, partial writes, unsupported-xattr volumes and a mounted read-only filesystem were not exercised.

## Checked and found OK, and remaining limits

- Build and shell syntax checks succeeded. No source changes were required.
- B02/B03/B05/B06/B07 and injection-order fixes passed the independent probes described above, including real FSEvents and actual xattr permissions.
- Descriptor opens are read-only, no-follow, nonblocking and close-on-exec. Tools receive fresh regular work files. Replacement symlink bait was not tagged.
- Sequential Unicode filename collisions produced separate, tagged 133,724-byte copies from the 486,642-byte PNG fixture, without changing its source fingerprint. Concurrent publication stress was not rerun.
- Parent/child watches each processed their own direct PNG exactly once; the original child `.txt` trap probe stayed alive.
- Render deadline now interrupts a slow draw. Both synthetic and real known-bad controls warned, and all normal research copies passed the metric and qpdf check.
- A zero-page synthetic PDF was rejected cleanly in 0.011 s, exit 1, `Cloppy: cannot read PDF (not a readable PDF)`; no crash.
- Real read-only output failures roll back cleanly. Source read-only tagging also rolls back cleanly; the output diagnostic has C05.
- Final process listing contained only live PID 12394. Searching audit `*.log` files for `drag monitor started (pasteboard=drag)` found no matches.
- No repository test suite was run, by the user's explicit direction. Thus their detailed PNG metadata, encryption, settings, restoration, cleanup and installer checks are not independently certified by this audit.
- No live launchd/install/uninstall behavior, general clipboard access, real drag/share/focus behavior, all-page visual review, links/annotations/text semantics, encryption regression, sustained idle/memory behavior, oversized raster resource pressure, cleanup race, or actual disk-full case was tested. The read-only output check satisfies the requested safe filesystem-failure alternative.
- Source descriptor identity does not itself prove a file's contents cannot change in place; the final identity check is dev+ino, while the full content stamp check happens before publication. That narrow same-inode write window was not forced here.
- Child execution bounds render time but does not impose a bitmap memory cap. Pre-Ghostscript PDF analysis and in-process thumbnails are outside that child. These are remaining resource-boundary observations, not additional reproduced findings in this report.

## Evidence files

The only repository deliverable is this note. Supporting scratch evidence:

- `installer-results.json`, `installer-bypasses.json`: exact print-only argument vectors, exit codes and output.
- `probe-nested.output.txt`, `probe-fifo.output.txt`, `cli-probes.output.txt`, `ui-probes.output.txt`: copied prior probes and full output.
- `followup.output.txt`, `followup/*/app.log`: nested PNG, tagging, pause and cached-drag checks; includes the documented first stale-probe harness assertion.
- `stale-probe.py.output.txt`: corrected stale-drag reproduction and both FIFO variants/mixed drop.
- `pdf-followup.py.output.txt`: four real compressions, bad recipe control, mixed warnings, empty PDF, output-permission failures.
- `research/inputs.json`, `research/results.json`, `research/known-bad/result.json`: hashes, sizes, page/metadata inspections and qpdf output.
- `processes-before.txt`, `processes-after-probes.txt`, `processes-final.txt`: live PID baseline/end observations.

All are under `/tmp/cloppy-audit3/`. No supporting script or fixture was added to the repository.

## Delivery status

The requested commit attempt stopped at staging (exit 128):

```sh
git add notes/audit-2026-10-15-gpt-6-astra-part2.md && git diff --cached --check && \
  git commit -m "Audit part 2: independent code audit (gpt-6-astra)"
```

```text
fatal: Unable to create '/Users/lez/Customization/cloppy/.git/worktrees/audit-3/index.lock': Operation not permitted
```

No commit was created. Per the brief, no Git escalation was requested; the note remains untracked for the supervisor to commit. `git diff --no-index --check /dev/null notes/audit-2026-10-15-gpt-6-astra-part2.md` emitted no whitespace diagnostics (exit 1 denotes the new-file difference in no-index mode).

## Report

- Done: added only `notes/audit-2026-10-15-gpt-6-astra-part2.md`; audited `ffba3f83a3837785860e9c8bcfe89b875ce57d0f`, including merged J13. No fixes.
- Commits: none; staging blocked by sandbox `index.lock` permission.
- How to build/run: `./build.sh`; exact probe entry commands and per-probe argument vectors are documented above and retained in `/tmp/cloppy-audit3/`. No live launch/install required.
- Tests run: build exit 0, shell syntax exit 0; independent original and follow-up probes; four real research compressions exit 0 with `check=ok`; known-bad warning pages 9,33; PNG/PDF read-only output failures exit 1 with clean rollback. Eight requested suites skipped by explicit user instruction; no suite counts claimed.
- Not done / doubts: live-session/launchd checks, full suites, actual ENOSPC, broad visual/semantic PDF validation and resource stress. Five findings C01–C05 reproduced; details and limits above. Live PID 12394 unchanged.

## Supervisor QC (Claude, 2026-10-16)

The scheduled run (Paseo schedule 90738c15) started 2026-10-15 07:00Z and ended 16:12Z; it audited `ffba3f8` (main
incl. J13). Side effects checked afterwards: live agent pid 12394 unchanged, real settings.json sha unchanged, real
cache unchanged since 2026-10-14, the real log only has the live app's own lines, CloppyBk/ScreenShots/LaunchAgents
listings unchanged (`/tmp/cloppy-qc/side-effects.sh`). The `/tmp/cloppy-audit3/alias-*` symlinks to live paths
were used for `--print` only. Suites were not run by the auditor (they read the general pasteboard's changeCount
and run `launchctl print`); the supervisor ran all nine before merging J13: 779/0.

| ID | Verdict | Supervisor evidence |
|---|---|---|
| C01 | Confirmed | `--print … -- --cache-dir /tmp/cloppy-audit3/alias-cache-dir` → rc 0; `-- --pdf-dir ~/Documents/CloppyBk` → rc 0 |
| C02 | Confirmed (code) + auditor repro | `DropZone.swift:410–413`: the fallback reads the saved pasteboard later on dropQueue with no changeCount check |
| C03 | Accepted (auditor repro with delay hook) | the no-snapshot `draggingEntered` fallback still reads on main |
| C04 | Accepted (auditor repro) | mutually exclusive warning branches |
| C05 | Confirmed (code) | `PNGOptimizer.swift:396–398` removes the temp before formatting `strerror(errno)` |

All five go to job J14.
