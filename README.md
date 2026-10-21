# LitDoc

LitDoc is a small menu-bar app that optimises PNG screenshots — files appearing in the
monitored folders (default: `~/Documents/ScreenShots`), PNGs dropped on its drop zone —
and compresses PDFs dropped on the same zone into copies.
[Clop](https://lowtechguys.com/clop/) stays installed for videos; LitDoc (called Cloppy
until 2026-10-18) took over its ScreenShots automation (the cut-over has run).

## What it does today

1. Watches `~/Documents/ScreenShots`. Every new PNG (50 KB–50 MB, not hidden, not already
   handled) is optimised with Clop's exact recipe:
   `pngquant --speed 4 --quality 0-100` then `oxipng -o 2 --strip safe`
   (≈ −73 % on a real screenshot, no visible loss, the 144 dpi `pHYs` marker kept).
2. The **original stays untouched** in the monitored folder (it only gains a
   `com.lez.litdoc.optimised` marker so it is never processed twice). The optimised
   **copy lands in the PNG output folder** (default `~/Documents/LitDocBk`) and goes on
   the clipboard.
3. A result card (bottom-right, 8 s, pauses on hover) shows the saving on a dark caption
   band — the white text stays readable even over a pure-white page, and PDF cards put the
   sizes on one line ("23.3 → 17.3 MB") and "−26 % · 300 dpi" on the next. Click opens the
   copy, dragging the card drags the file out; buttons: ⓧ close, **Restore original** (puts
   the untouched original from the watched folder on the clipboard, marked
   `com.lez.litdoc.restored`), **Show in Finder**, **Share** (AirDrop, Mail, Blip;
   LocalSend opens the app directly — its share extension does not deliver here).
4. **PDFs on the drop zone**: while a PNG or PDF is dragged anywhere, a "Drag to
   optimize" zone appears bottom-right. A dropped PDF is compressed into a **copy** in the
   PDF output folder (default `~/Documents/LitDocBk`) with Clop's Ghostscript recipe and
   Clop's own adaptive resolution choice (a LaTeX paper keeps 300 dpi — a lossless pass,
   ≈ −26 %; image-heavy PDFs downsample, ≈ −50 … −74 %). The original stays untouched.
   The copy goes on the **clipboard as a file item** (file URL + path + LitDoc's marker
   type — no PDF data), like a file copied in Finder. Every page of the copy is
   render-checked against the original (Ghostscript can silently drop figures) — a page
   that lost > 10 % of its ink gets an orange "Check pages …" warning on the card naming
   it. Encrypted PDFs and symlinks are refused with an error card; a file that already
   carries LitDoc's marker (one of its own results) is skipped with a short "Already
   optimised by LitDoc" card. PDFs run on their own queue, so a long Ghostscript run
   never holds up screenshots (10-minute limit per run).
5. **Several files dropped at once → all results on the clipboard together** (like ⌘C on
   several files in Finder). Each file gets its own card as usual; nothing is written per
   file — when the last file of the drop has finished (whatever its outcome), ONE
   clipboard write puts every successful result there together, in drop order (each item
   exactly as a single result's). Failed, skipped and "Already optimal" PDFs are left
   out; a single-file drop is still written the moment it is done. One log line per
   batch: `clipboard: <n> results of a <m>-file drop`.
6. **Drags that carry no file** (a Preview page thumbnail, a Safari image, raw PNG/PDF
   data): the zone appears for these too. Only the promised content type decides (a
   Safari JPEG does not count even though it also carries a PNG rendition); during the
   drag LitDoc reads nothing but the type list and the promised name/type — never the
   web address or the image bytes. On drop the promised file is received into a cache
   work folder (validated: inside it, a regular file, real PNG/PDF signature, size
   limit), or the drag's own PNG/PDF data is used when the promise fails or never
   arrives within 60 s, and the result is handled exactly like a dropped file of that
   type. A received PDF that cannot be made smaller is still published unchanged into
   the output folder (a dragged page has no original on disk). Nothing stays in the
   cache; a failed delivery gets an error card.
7. The menu-bar icon (a leaf 🍃, `leaf.fill`) has **Settings…** (⌘,), **Pause automatic
   optimisation** (while paused nothing new is touched, and screenshots that arrive
   during the pause stay untouched after Resume too — even when their FSEvents event is
   delivered only after the Resume, and across a restart: the pause state lives in
   `~/Library/Caches/LitDoc/pause.json` and a paused LitDoc comes back paused after a
   relaunch; while paused the icon is `pause.circle`), **Open log** and **Quit LitDoc**
   (stays quit; a crash is restarted by launchd).

Clipboard watching is still deferred (PLAN.md §5.2). One LitDoc runs per cache folder — a
second instance exits with code 75. **Reaching LitDoc without its icon** (it can be hidden
behind the notch or by a menu-bar manager): opening the running LitDoc again — Spotlight,
a double-click of the installed app, the Dock — brings up the Settings window, and a
second copy started by hand asks the running one to open it and quits. Only launches you
make yourself do this; the LaunchAgent and test launches never open a window.

## Coming from Cloppy

The app was called **Cloppy** (`com.lez.cloppy`) until 2026-10-18; the rename to **LitDoc**
(`com.lez.litdoc`) is done by `./install.sh` itself, once, when you run it:

- the old LaunchAgent `com.lez.cloppy` is booted out and removed, together with
  `~/Library/Application Support/Cloppy/Cloppy.app`;
- `settings.json` moves to `~/Library/Application Support/LitDoc/settings.json`, with
  every folder that pointed at `~/Documents/CloppyBk` rewritten to the same place under
  `~/Documents/LitDocBk` (JSON-aware; only those paths change);
- the pause state moves from `~/Library/Caches/Cloppy/pause.json` to
  `~/Library/Caches/LitDoc/pause.json`, and the old cache folder is removed;
- `~/Documents/CloppyBk` is **renamed** to `~/Documents/LitDocBk` — but only while
  LitDocBk does not exist yet; if both exist they are both kept and a note is printed;
- `~/Library/Logs/cloppy.log` stays as it is (LitDoc writes `~/Library/Logs/litdoc.log`).

The files inside the renamed folder keep their old `com.lez.cloppy.optimised` marker —
LitDoc recognises both spellings and never re-processes them. Running `./install.sh` again
finds nothing left to migrate. Two things on your side:

- the **Alfred clipboard panel** must switch its marker names to `com.lez.litdoc.optimised`
  / `com.lez.litdoc.restored` (LitDoc only ever writes the new names to the clipboard);
- if the panel (or anything else) searches the output folder, re-scope it from
  `~/Documents/CloppyBk` to `~/Documents/LitDocBk`.

## Settings

**Settings… (⌘,)** in the menu bar opens a small window (LitDoc comes to the front while
it is open; still no Dock icon):

- **Pause automatic optimisation** — a switch at the very top, the same Pause as the menu
  item (the icon follows, both ways; the state persists in `pause.json` like the menu's).
  The window also opens on its own when the running LitDoc is "opened again"
  (Spotlight/Finder/Dock) or a second copy is started by hand — so Pause is reachable even
  when the menu-bar icon is not.
- **Monitored folders** — every folder whose new PNGs are optimised (top level only,
  PNG-only filters). Default: `~/Documents/ScreenShots`; an empty list is allowed (then
  only the drop zone works). A folder **added** at runtime handles only PNGs that arrive
  after it was added; a **removed** folder stops being watched immediately; a **missing**
  folder is shown as missing and logged once, and picked up again once it exists.
- **PNG output** — where screenshot copies and dropped PNGs go. Default
  `~/Documents/LitDocBk`. A change applies from the next file on; existing copies stay
  where they are.
- **PDF output** — where compressed PDF copies go (dropped PDFs). Default
  `~/Documents/LitDocBk`.
- **Copy results to the clipboard** — one checkbox, **on by default**. Off: every result
  (screenshot copies, dropped PNGs, compressed PDFs) still lands in its folder with its
  card, but nothing is put on the clipboard. "Restore original" is an explicit action
  and still writes. (For the user's Alfred clipboard panel: every result file carries the
  `com.lez.litdoc.optimised` xattr `true`, and the clipboard item names the exact file —
   file URL + absolute path + the marker type; PNG items also carry PNG data, PDF items
   are file items like Finder's copy; "Restore original" items carry
   `com.lez.litdoc.restored` instead.)

Every change is saved at once (no OK/Apply). An output folder can never be a monitored
folder — refused with a short inline message. Everything lives in
`~/Library/Application Support/LitDoc/settings.json` (pretty-printed JSON, written
atomically; a corrupt file is renamed `settings.json.corrupt-<timestamp>` and rebuilt from
the defaults). For tests and old LaunchAgents, `--watch`/`--optimized-dir` still override
everything (the window then shows the folders read-only, "set by the command line") and
`--settings-file <path>` points the store elsewhere.

## How it works

| Piece | What it does |
|---|---|
| `Sources/FolderWatcher.swift` | FSEvents per monitored folder (size-stable wait, like `dmg-watch`), a safety rescan every 60 s for files whose event was missed, restart on FSEvents trouble. Pause-aware (events and rescans apply the same pause-window test). A failed file is remembered by size+mtime until it changes; records for deleted files are pruned on every rescan, and the memory is capped at 1000 records (oldest first). |
| `Sources/Settings.swift` + `SettingsWindow.swift` | The settings store (settings.json) and the Settings window; the WatchManager keeps one watcher per monitored folder in sync with the store. |
| `Sources/PNGOptimizer.swift` | Serial pngquant → oxipng pipeline; the tools only ever touch copies under `~/Library/Caches/LitDoc/work/`. Writes the copy to the PNG output folder, tags the original, updates the clipboard. |
| `Sources/PDFCompressor.swift` + `RenderCheck.swift` | PDFs (drop zone only): Clop's adaptive DPI + full Ghostscript recipe on its own serial queue, encrypted/symlink refusal, 10-minute deadline; the render check compares every page of the copy against the original and flags pages that lost > 10 % of their ink. |
| `Sources/ResultCards.swift` + `ShareServices.swift` | The result cards and their Share targets. |
| `Sources/MenuBar.swift` | Status item (the leaf), pause bookkeeping (persisted in `<cache>/pause.json`: the paused state plus the pause windows of the last 10 minutes survive a restart), Open log, Quit. |
| `Sources/SingleInstance.swift` | `flock` on `<cache>/litdoc.lock`; a second instance on the same cache exits 75 — a by-hand one first asks the running instance (distributed notification `com.lez.litdoc.open-settings`) to open its Settings window. |
| `build.sh` → `LitDoc.app` | Swift/AppKit, `LSUIElement` (no Dock icon), ad-hoc signed (`com.lez.litdoc`), version 0.2.0, with the app icon (`Resources/AppIcon.icns`, re-rendered by `design/litdoc-icon.swift`). Built into `build.noindex/` (Spotlight ignores `*.noindex` folders, so searching "LitDoc" finds only the installed app); `build` is a symlink to it, so every `build/LitDoc.app` path keeps working. |
| LaunchAgent `com.lez.litdoc` | Runs the app at login; `KeepAlive {SuccessfulExit: false}` restarts crashes but not Quit. |
| `tests/J02.sh` … `tests/J20.sh` | The PNG/folder tests, the card tests, the drop-zone tests, the PDF tests, the menu-bar/install tests, the audit-fix tests, the settings tests, the pause/failure-memory tests, the drop-queue/dest-read tests, the audit-C tests, the multi-file-drop clipboard tests, the reopen/Pause-switch/build.noindex tests, the LitDoc-rename/migration tests, the promised-drop tests and the promise-failure/installer-stop tests (all against scratch folders under `/tmp`). |

`~/Customization/screenshot-cleanup` trashes ScreenShots and LitDocBk files older than
30 days at every login and empties LitDoc's caches.

## Install / update / uninstall

```sh
./install.sh              # build, install the app + LaunchAgent, start it
                          # (a real install first performs the one-time Cloppy→LitDoc
                          #  migration — see "Coming from Cloppy"; every step printed).
                          #  A LitDoc started by hand from the installed binary is
                          #  stopped first (exact path, own uid, SIGTERM + ≤ 5 s wait) —
                          #  it would hold the single-instance lock and the new agent
                          #  could not start
./install.sh --print      # show the resolved paths, arguments AND the migration steps,
                          # list the hand-started copies it would stop, install nothing
./install.sh --uninstall  # unload the agent; remove the app, the plist and the cache
```

It installs `~/Library/Application Support/LitDoc/LitDoc.app` and
`~/Library/LaunchAgents/com.lez.litdoc.plist` (arguments: the app binary alone — the
monitored and output folders come from `settings.json`, see "Settings"; log
`~/Library/Logs/litdoc.log`). `--watch` without `--label`/`--prefix` is refused: folders
are set in LitDoc's Settings window now. Re-run `./install.sh` after any change under
`Sources/`. Uninstall keeps the log, `~/Documents/LitDocBk` and the settings file
(`settings.json`); it removes `~/Library/Caches/LitDoc`. The app is always installed from
a fresh build (`build.sh` runs first, into `build.noindex/` — see above).

**First run:** macOS asks for access to the **Documents** folder (the monitored folders
and LitDocBk live there). Allow it — without it the app cannot read ScreenShots.

### Test installs (what the tests use)

```sh
./install.sh --label com.lez.litdoc.test --prefix /tmp/litdoc/inst --watch /tmp/litdoc/watch
./install.sh --uninstall --label com.lez.litdoc.test --prefix /tmp/litdoc/inst
```

With `--prefix` everything (app, plist, agent output) lives under that folder; nothing is
written to `~/Library`, and the Cloppy migration never runs (a test layout has nothing to
migrate). `--label` and `--prefix` are only accepted **together** (both or
neither — never one alone), the label must then be `com.lez.litdoc.<something>` (never
exactly `com.lez.litdoc`), `--watch` must be given (test layouts keep the command-line mode,
so the test agent never reads or writes the real settings file) and must not be
`~/Documents/ScreenShots`, and any `--cache-dir`/`--log`/`--optimized-dir` not given as
extra arguments is appended under the prefix — a test install never shares anything with
the live one. Every **effective resource destination** — the `--watch` folder and the
effective `--cache-dir`/`--log`/`--optimized-dir`/`--pdf-dir`/`--settings-file`, the
explicit extras **and** the appended ones — is resolved **through existing symlinks**
(realpath of the deepest existing ancestor) and refused, with exit 64 in install,
uninstall and `--print` mode alike (before anything is touched), when it equals or lies
inside a live location — **both** sets while the rename rolls out (J17):
`~/Library/Application Support/Cloppy` and `~/Library/Application Support/LitDoc`
(settings.json included), `~/Library/LaunchAgents`, `~/Library/Caches/Cloppy` and
`~/Library/Caches/LitDoc`, `~/Library/Logs/cloppy.log` and `~/Library/Logs/litdoc.log`,
`~/Documents/ScreenShots`, `~/Documents/CloppyBk` and `~/Documents/LitDocBk` — plus the
folders the real `settings.json` files list today (monitored folders, both outputs; read
read-only). Each isolation-critical option may appear at most **once** in the `--` extras
(`--watch` never — only via install.sh's own flag). All plist values are XML-escaped, and
the new plist is written and `plutil -lint`ed **before** the old job is booted out.

## Logs

`~/Library/Logs/litdoc.log` — one line per event, ISO-8601 UTC, e.g.

```
2026-10-18T08:01:02Z started LitDoc 0.2.0 pid=1234 watch=/Users/lez/Documents/ScreenShots …
2026-10-18T08:01:14Z source /Users/lez/Documents/ScreenShots/Screenshot ….png
2026-10-18T08:01:15Z optimised /Users/lez/Documents/LitDocBk/Screenshot ….png 486642 -> 133724 bytes (-73%) [folder]
2026-10-18T09:00:00Z source /Users/lez/Documents/paper.pdf
2026-10-18T09:00:12Z compressed /Users/lez/Documents/LitDocBk/paper.pdf 23295961 -> 17254773 bytes (-26%) dpi=300
2026-10-18T09:01:00Z skipped /Users/lez/Documents/LitDocBk/paper.pdf: already optimised by LitDoc
2026-10-18T08:03:00Z paused
2026-10-18T08:04:00Z resumed
2026-10-18T08:04:30Z pause state restored (running, 1 windows)
2026-10-18T08:05:00Z stopped (quit)
```

`launchctl print gui/$(id -u)/com.lez.litdoc` shows the agent's state and last exit code.

## Debug flags

`--print-config` (resolved settings, then exit), `--optimise-copy <file>` (one-shot copy
into `--optimized-dir`), `--compress-pdf <file>` (one-shot PDF compression into
`--pdf-dir`/`--optimized-dir`, printing the copy's path, DPI and render-check result),
`--gs-timeout <seconds>` (Ghostscript and render-check deadline, default 600),
`--debug-pdf-recipe ebook15` (tests: the known figure-dropping recipe variant, exercising
the warning path), `--settings-file <path>` (point the settings store elsewhere —
tests always pass one under `/tmp`), `--debug-default-root <dir>` (build the store's
defaults under `<dir>` instead of the home folder), `--debug-no-activate` (show windows
without activating LitDoc), `--pdf-dir <folder>` (command-line PDF output),
`--no-clipboard` (command-line mode: the clipboard switch starts off),
`--pasteboard <name>` (never touch the real clipboard),
`--rescan-interval <s>`, `--debug-commands` (drive the cards and the menu bar via
distributed notifications — `dump`, `action`, `click`, … and `menu`, `menu pause|resume`,
`menu open-log`, `menu quit`, `fsevent <path> [created|removed|renamed[,…]]` (feed one
FSEvents event — a single flag or a coalesced set — through the real callback code);
posted with `tests/postdebug.swift`),
`--debug-dry-open`, `--debug-no-fsevents`, `--debug-slow-tools <s>`,
`--debug-failure-cap <n>` (tests: lower the failure-memory cap of 1000 records),
`--show-in-screenshots`. `LitDoc --help` lists them all.

## Cut-over from Clop

**Done (J08, 2026-10-13/14).** This install is screenshots-first: LitDoc took over the
ScreenShots folder only. Clop keeps running for videos (Desktop automation + CLI).

1. Test against a scratch folder (done: J02/J03/J07 … J17 pass).
2. Turn off Clop's ScreenShots automation — the ONLY change to Clop:
   ```sh
   C=/Applications/Clop.app/Contents/SharedSupport/ClopCLI
   $C pipeline detach --source ~/Documents/ScreenShots --type image --all
   ```
   Verified with `$C pipeline list` (no ScreenShots image automation left) and
   `defaults read com.lowtechguys.Clop videoDirs` (still `~/Desktop`).
3. Install for real (`./install.sh`) and approve the Documents prompt.
4. Videos by hand afterwards: `$C optimise video <file>` (Clop must be running; counts
   toward Clop's free limit of 5 per session).

**Rollback** — re-attach Clop's ScreenShots automation and remove LitDoc:

```sh
$C pipeline attach 'optimise -> copyToClipboard(format: imageData)' --source '~/Documents/ScreenShots' --type image --skip-optimisation
./install.sh --uninstall
```
