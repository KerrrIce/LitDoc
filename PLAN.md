# LitDoc (formerly Cloppy) — build plan

## 0. Renamed to LitDoc (2026-10-18)

User: "I like the 4th, Light doc. Actually I'd like to change the app's name to LitDoc, with your Light doc icon.
Also, the leaf on the icon is suitable for a menubar icon." Asked: rename **everything**, markers switch to
`com.lez.litdoc.*`, output folder renamed to **LitDocBk**. Job J17 (app) and J09d (screenshot-cleanup). Older text
in this plan, the job log and the audits says Cloppy / CloppyBk / com.lez.cloppy — read them through this table:

| Thing | Before | Now |
|---|---|---|
| App name / bundle | Cloppy, `Cloppy.app` | **LitDoc**, `LitDoc.app` |
| Bundle id, LaunchAgent label | `com.lez.cloppy` | `com.lez.litdoc` |
| App + settings | `~/Library/Application Support/Cloppy/` | `~/Library/Application Support/LitDoc/` |
| Cache (pause.json, work) | `~/Library/Caches/Cloppy/` | `~/Library/Caches/LitDoc/` |
| Log | `~/Library/Logs/cloppy.log` (kept, not deleted) | `~/Library/Logs/litdoc.log` |
| Output folder | `~/Documents/CloppyBk` | `~/Documents/LitDocBk` |
| File marker (xattr) | `com.lez.cloppy.optimised` | `com.lez.litdoc.optimised` — the old one is still **recognised** on existing files (never re-processed, re-drops skipped) |
| Clipboard types | `com.lez.cloppy.optimised` / `.restored` | `com.lez.litdoc.optimised` / `.restored` (the user updates the Alfred panel) |
| Debug / IPC notifications | `com.lez.cloppy.debug`, `….open-settings` | `com.lez.litdoc.debug`, `….open-settings` |
| App icon | none | "Light doc" (green squircle, white page with a photo, white leaf): `Resources/AppIcon.icns`, made by the supervisor (`~/Customization/cloppy-qc/icons/litdoc-icon.swift`) |
| Menu-bar icon | SF Symbol `photo` / `pause.circle` | `leaf.fill` / `pause.circle` (template) |
| Repo folder, Paseo project | `~/Customization/cloppy` | unchanged for now (renaming would break the supervisor's Paseo workspace) |

Migration happens in `./install.sh` (the user runs it): the old agent and app are removed, settings.json and
pause.json move over (paths inside settings that point at CloppyBk are rewritten to LitDocBk), CloppyBk is renamed
to LitDocBk (only if LitDocBk does not exist yet), the old cache is removed, the old log stays.


Written 2026-10-10, updated 2026-10-11 with the user's answers and 2026-10-12 with the supervisor/worker
setup (§10). Nothing is built yet. All questions are settled; start only after the user says **"go"**.

## 1. Goal

Replace Clop's image/PDF work for the user's own needs, without Clop's 5-files-per-session limit:

1. **PNG, automatic** — same behaviour as the current Clop setup (`notes/clop-current-config.md`):
   - new PNGs in `~/Documents/ScreenShots` → an optimised **copy** in `~/Documents/CloppyBk` (the original
     stays in ScreenShots, unchanged — user, 2026-10-13) → the copy is put on the clipboard → result card;
   - ~~PNGs copied to the clipboard~~ — **deferred (user, 2026-10-13: "for now only monitor screenshots")**; the
     clipboard design is kept in §5.2 for later.
2. **Drop zone** — while the user drags a PNG or PDF file anywhere on screen, a **"Drag to optimize"**
   area appears in the card corner:
   - a dropped **PNG** → optimised copy saved in **`~/Documents/CloppyBk`** (original untouched) and
     put on the clipboard;
   - a dropped **PDF** → compressed copy in **`~/Documents/CloppyBk`** too (2026-10-14; was: next to the
     original) using Clop's Ghostscript recipe and Clop's own resolution choice. This is the only way PDFs are
     handled.

**Output folder** (2026-10-14, user: "I will rename the OptimizedPics to CloppyBk. The optimized .pdf files also
go to there."): every result Cloppy writes — screenshot copies, dropped PNGs, compressed PDFs — goes to
`~/Documents/CloppyBk` (the user renames the existing `~/Documents/OptimizedPics`). Older notes and job logs say
OptimizedPics; it is the same folder.

Clop stays installed for videos only: its `~/Desktop` video automation is left untouched, and the user
optimises other videos by hand with Clop's CLI. Clop's own drop zone and clipboard optimiser are switched off.

## 2. Decisions made by the user

| Topic | Decision |
|---|---|
| Name | **Cloppy** (`com.lez.cloppy`) → **LitDoc** (`com.lez.litdoc`) since 2026-10-18 (§0) |
| Image formats | **PNG only.** No JPEG/HEIC/TIFF/WebP support. |
| PNG quality | **Clop's setting**: `pngquant --speed 4 --quality 0-100` (256 colours), then `oxipng -o 2 --strip safe`. ≈ −73 % on a real screenshot with no visible loss (`notes/png-research.md`). Lower ceilings were rejected: they drop rare colours. |
| PNG metadata | Strip EXIF/text, **keep `pHYs`** (144 dpi Retina marker) — never `pngquant --strip`. |
| PNG resolution | **Never changed** (same as Clop: no DPI target for PNGs, pixels kept). |
| Folder watch | `~/Documents/ScreenShots`; **(2026-10-13) the original stays untouched there, the optimised copy goes to `~/Documents/CloppyBk`** and onto the clipboard (was: replace in place). |
| Clipboard | Copied PNGs are optimised and the clipboard is **replaced** with the optimised version. **Latest only** — no accumulation (Clop's `copyConsecutiveClipboardImages` is not carried over). **(2026-10-13) The optimised image is also saved in CloppyBk.** **Deferred 2026-10-13: Cloppy watches screenshots only for now.** |
| Result card | Floating card, **bottom-right**, auto-hides after **8 s**, stays while hovered. |
| Card actions | (2026-10-13) **Clop-like** card: picture as background, buttons float on it on hover — red ⓧ close (top-left), Restore original, Show in Finder, Share (AirDrop, Mail, Blip, LocalSend); **click = open** in the default app; drag = file drag-out. Removed: ⌘C, Space/Quick Look, double-click, selection, Open button, drag-right-to-close. "Already optimal" keeps a greyed-out Restore; error cards keep the technical message. |
| Full-screen screenshots | (2026-10-12) ⌘⇧3 saves one file per display (macOS behaviour; no setting limits it to the pointer's display). **Left as is**: Cloppy optimises every file macOS saves; for one display use ⌘⇧5 → Capture Entire Screen → click the display, or ⌘⇧4. |
| Drop zone | Appears while a **PNG or PDF** file is being dragged, showing "Drag to optimize". |
| Dropped PNG | Optimised **copy** in **`/Users/lez/Documents/CloppyBk`**; original untouched; result on the clipboard; name clash → `<name> 2.png`. |
| CloppyBk cleanup | **Yes**: the login cleanup trashes files there older than 30 days, same rule as ScreenShots (§8) — **PDFs included** (user, 2026-10-14: "Everything after 30 days"). |
| PDF trigger | **Drag-and-drop onto the drop zone only.** No PDF automation, no menu item, no Finder action. |
| PDF engine | **Clop's Ghostscript settings** (`notes/clop-ghostscript-recipe.md`). |
| PDF resolution | **Clop's adaptive choice, exactly** (same notes file → "Adaptive DPI"; on LaTeX papers this means no downsampling, e.g. the paper only −25 %). |
| PDF output | (2026-10-14) Copy in **`~/Documents/CloppyBk`** named **`<name>.pdf`** (clash → `<name> 2.pdf`, the same rule as PNG copies); the original stays untouched where it is. (Was: `<name>-optimised.pdf` next to the original.) |
| PDF metadata | **Like Clop**: blank Producer, CreationDate, ModDate; keep Author/Title/Subject/Keywords. (2026-10-14, J06: Ghostscript ≥ 10.08 always stamps its own Producer — Clop's own output carries the same stamp, e.g. TNG.pdf rewritten by Clop's gs 10.09 — so Producer = the gs stamp; dates blank, Author/Title kept.) |
| Clop | Stays installed for **videos only**: its `~/Desktop` video automation is left alone; other videos via its CLI (`clop optimise video <file>`). Its **drop zone is switched off completely** and its clipboard optimiser too; Cloppy takes over the ScreenShots folder, the clipboard and drag-and-drop (§7). |

## 3. Open questions

All settled on 2026-10-11. New questions that come up while building go here.

- (2026-10-13) Clipboard watching is deferred. At the cut-over (§7): should **Clop's own clipboard optimiser
  stay on** (it keeps optimising copied images, within its 5-files-per-session limit) or be switched off too?
  Ask before J08. **Answered 2026-10-13: switch it off (done in J08).**

## 4. Architecture

One signed app bundle, Swift + AppKit (SwiftUI inside the panels), no Dock icon (`LSUIElement`), small
menu-bar icon, started at login by a LaunchAgent. Same build/install pattern as
`~/Customization/dmg-installer`.

| Component | Responsibility |
|---|---|
| `FolderWatcher` | FSEvents on the watched folder (pattern from `dmg-watch.swift`): `.png` created/renamed directly in the folder, not hidden, 50 KB–50 MB (Clop's filters), not tagged; waits until the size is stable. Plus a **safety rescan every 60 s** for untagged PNGs added in the last 10 min (Clop's watcher once died silently) and a stream restart on FSEvents error flags. |
| `ClipboardWatcher` | Polls `NSPasteboard.general.changeCount` every 0.5 s (macOS has no clipboard notification). Applies Clop's filters (one item; skip concealed/transient/remote/design-app types; skip our own marker). Takes `public.png` data, or a file URL to an existing `.png`. |
| `DragMonitor` + `DropZone` | Global `.leftMouseDragged` monitor → reads `NSPasteboard(name: .drag)` off the main thread when its `changeCount` changes (Clop's approach, §5.5) → shows/hides the drop zone. |
| `PNGOptimizer` | Serial queue. `pngquant` (Clop's setting) → `oxipng`, keep only when smaller, xattr tag. Output modes (in place is no longer used since 2026-10-13): in place (folder), clipboard cache, CloppyBk copy. |
| `PDFCompressor` | Clop's adaptive DPI (`notes/clop-adaptive-dpi.swift`) + Clop's Ghostscript recipe, render check, writes the `-optimised` copy. |
| `RenderCheck` | Port of `notes/pdf-render-check.swift` (validated; warn above 10 % ink lost per page). |
| `ResultCards` | Floating cards (§5.4). |
| `MenuBar` | Status icon with: Pause automatic optimisation, Open log, Quit. (2026-10-14: plus Settings…, §5.6.) (2026-10-15, audit A07: the paused state and the pause windows of the last 10 minutes survive a restart — stored in the cache folder — and a screenshot whose "date added" falls inside a pause window is skipped even when its FSEvents event arrives after Resume.) Pause (2026-10-13): while paused no new screenshot is touched, and screenshots added during the pause stay untouched after Resume (rescans skip them); the icon shows the paused state. |
| Single instance | (2026-10-13) One Cloppy per cache folder: a lock in the cache dir; a second instance on the same cache refuses to start (exit 75, logged). The demo and tests use their own cache dirs. |
| `Log` | One line per event to `~/Library/Logs/cloppy.log`, ISO-8601 UTC like the sibling projects. |

LitDoc resolves each compression tool (`pngquant`, `oxipng`, and `gs`) to an absolute path.
`--tools-dir` is an exclusive override. Otherwise LitDoc checks the app's
`Contents/Resources/Tools/<architecture>/bin` first, then the standard Homebrew paths
(`/opt/homebrew/bin` on Apple silicon, `/usr/local/bin` on Intel, with the other path as a fallback).
A missing tool shows an error card. Release bundles that include tools must carry the appropriate
binaries, dependent libraries, and resources for every advertised architecture and macOS version.

## 5. Behaviour spec

### 5.1 PNG optimisation (shared by all PNG sources)

1. The app reads the source and copies it to a work file in `~/Library/Caches/Cloppy/work/`. External
   tools only ever touch the work folder (keeps the Documents permission on the app itself).
2. `pngquant --speed 4 --quality 0-100 --skip-if-larger --force --output q.png -- in.png` (Clop's
   setting for compression factor 30; with a floor of 0 it never refuses on quality).
   Exit 0 → use `q.png`; exit 98 (not smaller) → fall back to the original; any other error → error card.
3. `oxipng -o 2 --strip safe --quiet q.png`.
4. Result kept only if smaller; otherwise the card says "Already optimal".
5. The clipboard is replaced with one item: PNG data + file URL + path string + marker type
   `com.lez.cloppy.optimised` (mirrors Clop's `copyImageFilePath = true`).
6. Show a card.

**Safety rules** (2026-10-13, from the independent audit `notes/audit-2026-10-13-gpt-6-sol.md`; user approved
the fix job): the source must be a regular file — a symlink (or anything else) is refused with an error and
nothing is written; the work file is always a new regular file that Cloppy creates from the source's bytes, so
no tool can ever reach the original. Every tool run has a time limit (default 120 s); a tool that exceeds it is
terminated, the file fails with an error card, and the queue carries on. The size limit (50 MB) is checked
again just before optimising. A copy in CloppyBk is published only complete and already tagged, and
**never replaces an existing file** — the free name is claimed atomically, also against another process
writing the same name at the same moment; when anything fails, nothing is left in CloppyBk.

### 5.2 Where the result goes, per source

- **Watched folder** (changed 2026-10-13, user: "the optimized pictures should appear in OptimizedPics") —
  the original in ScreenShots is **not modified** (bytes, dates and its xattrs stay); Cloppy only adds its
  marker xattr `com.lez.cloppy.optimised` to it, so it is never processed twice. The optimised result is
  written as a copy to `~/Documents/CloppyBk/<name>.png` (same naming/clash rule as dropped PNGs; folder
  created if missing; the copy is tagged too) and that copy goes on the clipboard. Not smaller → the copy is
  written unchanged ("Already optimal"), so CloppyBk always holds every screenshot. No backups are needed:
  the original itself is the backup. (Superseded: in-place overwrite with a backup in the cache.)
- **Clipboard** — **deferred (2026-10-13, user: "for now only monitor screenshots"); design kept for later**
  (updated 2026-10-13: the user wants optimised clipboard images **also saved in CloppyBk**) —
  latest only: each new copy replaces the previous one. The optimised version is written to
  `~/Documents/CloppyBk` (image data, e.g. ⌘⌃⇧4 to clipboard or "Copy Image": `Clipboard <yyyy-MM-dd> at
  <HH.mm.ss>.png`; a PNG copied in Finder: its own name; clash → `<name> 2.png`) and that file replaces the clipboard
  as soon as it is ready (typically under a second; pasting before that gives the original). The result replaces the
  clipboard **only if the clipboard still holds what Cloppy read** (changeCount unchanged) — a newer copy by the user
  is never overwritten; the card and the CloppyBk file still appear. Finder-copied `.png`: the original file is
  never touched (a work copy is optimised). The original clipboard image is kept in
  `~/Library/Caches/Cloppy/clipboard/` for "Restore original" (puts it back on the clipboard; emptied at login).
  TIFF/JPEG-only clipboard content is ignored. Filters as Clop (exactly one item; concealed/transient/auto-generated,
  remote, design-app types skipped; Cloppy's own marker type skipped); no minimum size, maximum 50 MB.
- **Dropped on the drop zone** — write `~/Documents/CloppyBk/<name>.png` (folder created if missing;
  clash → `<name> 2.png`, `<name> 3.png`, …); original untouched; tag the new file. If the result is not
  smaller, the copy is still written (unchanged) so the folder always holds what was dropped.
  CloppyBk is never watched.

### 5.3 PDF (dropped on the drop zone)

1. Refuse encrypted PDFs (error card).
2. Resolution: Clop's adaptive choice (`notes/clop-adaptive-dpi.swift`). 300 → Clop's lossless pass.
3. Run Ghostscript with Clop's full recipe — including its `pdfmark` handling, so Producer/dates are
   blanked and Author/Title kept — on a work copy, **without `-q`**, capturing stderr.
4. If the result is not smaller → no copy, card "Already optimal".
5. Render check against the original. Write the copy to `~/Documents/CloppyBk/<name>.pdf` (2026-10-14) either way,
   but if any page lost > 10 % of its ink or Ghostscript reported an error, the card shows a **warning
   naming the pages** to look at.
6. Card (2026-10-14, matching today's cards): sizes and saving, the chosen DPI, and the render-check warning
   naming pages if any; buttons Close (ⓧ), Show in Finder, Share; a click opens the copy. The copy goes on the
   clipboard as a file (§5.7; user 2026-10-14: "Yes, like PNGs"). Not smaller → "Already optimal", no copy, the card's file is the original.
7. Details settled for J06 (2026-10-14, user: "Start J06 now"): the copy is published like PNG copies (hidden
   temp in the PDF output folder, marker xattr on it, exclusive rename, nothing left on failure); the original
   is never modified and gets no marker; a symlink is refused (§5.1 Safety rules). PDFs run on their **own
   serial queue**, so a long Ghostscript run never holds up screenshots. Ghostscript gets a time limit of
   10 minutes (`--gs-timeout`), the render check too — it runs in its own killable process (J13); if it runs out of
   time the copy is still published, with the warning "not checked — render check timed out" (DECISIONS #24), and
   pages that cannot be rendered are listed as not checked, never counted clean. The card appears at once with the progress ring, its
   estimate based on the page count. The drop zone appears for PDF drags as well (PNG and PDF icons).

### 5.4 Result cards

- Non-activating panel, bottom-right, stacked (newest at the bottom, max 5), hidden from screenshots
  (`sharingType = .none`, matches Clop's `allowClopToAppearInScreenshots = false`), all Spaces.
- **Clop-like layout** (user, 2026-10-12; Clop's own card is 196×148 pt — `Clop/FloatingResult.swift`
  `thumbnailView`): fixed-size card, the **picture is the background** (scaled to fill, rounded corners, thin
  light border, shadow). At rest: a dark gradient at the bottom with the size line ("1.22 MB → 410 KB (−66 %)").
  On hover: the picture dims/blurs and the **buttons float on it** (icon buttons with tooltips) plus the file
  name; geometry never changes. PDF cards use the first page as the picture.
- **Mouse** (changed 2026-10-13 — Markup isn't offered in Cloppy's Quick Look, so the user chose: click opens):
  - **click** on the card (not on a button) → opens the card's file with its **default app** (Preview today);
  - no selection, no ⌘C, no Space/Quick Look, no double-click action, no "click to see the clean picture"
    (all removed 2026-10-13; results are put on the clipboard automatically anyway);
  - **Close button**: a red ⓧ (white x in a red circle) at the card's **top-left corner**, shown on hover, on every
    card (also running and error cards) — replaces drag-right-to-close, which the screen edge made unusable;
  - dragging the card (any direction) drags the file out to other apps (Finder, Mail, …).
- Buttons (changed 2026-10-12 after the user tried the Phase 2 cards):
  - folder PNG (card file = the copy in CloppyBk): **Restore original** (puts the untouched original from
    ScreenShots on the clipboard; greyed out when there is nothing to restore, e.g. "Already optimal"),
    Show in Finder (the copy), Share (the copy);
  - clipboard PNG: **Restore original** (puts the original back on the clipboard), Show in Finder, Share;
  - dropped PNG: Show in Finder, Share (the original was never changed);
  - PDF: Show in Finder, Share; warning/error text when relevant (click opens it);
  - no Open button any more (2026-10-13: click opens);
  - error: no action buttons (only the ⓧ); the card shows the technical error message (kept as is).
- **Share** opens a menu with exactly **AirDrop, Mail, Blip, LocalSend**, in that order (the system share
  services / share extensions; one that isn't available is left out). It shares the card's file. The card
  doesn't auto-hide while the menu is open or a share is in progress. Every share
  UI appears **centred on the screen the card stack is on**, fully visible (never anchored on the corner card,
  never on another display). Every window Cloppy itself shows opens on the display of the card the user clicked
  (Preview's and Finder's windows are placed by those apps).
  **LocalSend** (2026-10-13): its share extension never delivers the file on this Mac (Cloppy yields and even
  activates the app; nothing happens), but `open -a LocalSend <file>` works instantly (the app declares it opens
  any file) → the menu item hands the file to LocalSend.app directly (NSWorkspace open with that app), no share
  extension. Blip shows its own "Loading items…" box (also via its Service) — Blip's UI, left as is. Blip's and
  LocalSend's own windows: **that app places them (user: let the app decide, 2026-10-12)**; Cloppy must let that app come to the front (cooperative activation)
  and must not pull focus back afterwards. The share anchor is a tiny point at the screen's centre: macOS dims the
  share's source window while a picker is up, and a full-size anchor showed up as a grey rectangle behind AirDrop.
- **Card appears immediately** (user, 2026-10-12): as soon as a new screenshot is accepted (the first event for
  it, before waiting for the size to settle), its card appears with the picture and a **progress ring that fills
  up** while Cloppy waits for the file and runs pngquant/oxipng ("Optimising…"). The tools report no progress,
  so the ring is an estimate by stage (waiting → pngquant → oxipng → writing), scaled by the image's pixel count
  (measured 2026-10-12: 3420×2224 ≈ 1 s pngquant + 1 s oxipng; 3138×662 ≈ 0.2 s + 0.3 s); it never goes
  backwards and reaches 100 % exactly when the result is ready, then the card shows the result. While running:
  no action buttons, only the ⓧ; closing the card doesn't stop the optimisation (no new card appears).
  A complete PNG (ends with IEND) is handed to the optimiser at once instead of after a second size check.
- Auto-hide after 8 s **after the result is shown** (never while running); hovering pauses it.
- Debug flag `--show-in-screenshots` (launch argument) turns off the screenshot hiding for cards and the
  drop zone, so the supervisor can capture them for QC. Off in the installed LaunchAgent.

### 5.5 Drop zone

- Detection (Clop's method, `Clop/ClopApp.swift` → `dragMonitor`): a global `NSEvent` monitor for
  `.leftMouseDragged`; when `NSPasteboard(name: .drag).changeCount` changes, read the dragged file URLs
  **on a background queue** (Clop notes pasteboard reads can block for 30 s+ when the pasteboard server is
  slow) and only show the zone if at least one item is a `.png` or `.pdf` file. A global `.leftMouseUp`
  monitor hides it again unless a drop is in progress.
- Look: a rounded panel in the bottom-right card corner (above any cards) reading **"Drag to optimize"**
  with PNG/PDF icons; highlights while hovered. Non-activating, hidden from screenshots, all Spaces.
- On drop: each PNG → §5.1 + §5.2 (CloppyBk), each PDF → §5.3, anything else ignored (folders too,
  in v1). Several files at once are queued; each gets its own card; the clipboard gets **all results of that drop together** (user, 2026-10-17: "All results together"; §5.7).
- Details settled for J05 (2026-10-14, user: "Yes, start J05"):
  - **J05 handles PNGs only**; J06 adds PDFs (the zone then also appears for PDF drags). Until J06 a drag with
    only PDFs shows no zone.
  - A dropped original stays **completely** untouched — no marker xattr either (unlike screenshots); only the
    copy in CloppyBk is tagged. Its card appears at once with the progress ring (§5.4), buttons Show in
    Finder and Share.
  - Drags **from Cloppy's own cards** (drag-out) never show the zone: the card's drag item carries Cloppy's
    pasteboard marker type `com.lez.cloppy.optimised`, and the zone ignores drags that contain it.
  - **Pause** does not affect the drop zone (it is a manual action, not automatic optimisation).
  - Place and size: on the screen the pointer is on when the drag is detected, bottom-right, card width
    (196 pt) × about 120 pt; above the top card when the card stack is on that screen.
  - Hides on mouse-up anywhere unless a drop is in progress, after a drop, and as a safety net when no drag
    event arrived for 2 s and no mouse button is pressed.
  - (2026-10-14, user: "Skip it") A dropped file that already carries Cloppy's marker xattr (one of its own
    results, e.g. from CloppyBk) is **skipped**: nothing is written, a short card says "Already optimised by
    Cloppy" (Close, Show in Finder), one log line. Applies to PNGs and PDFs.
- **Drags that carry no file — file promises and raw data (2026-10-19, J19; user: "I want the drop zone to appear as
  long as i drag a pdf or png").** Preview (a page thumbnail) and Safari (an image) put no `public.file-url` on the drag
  pasteboard. Recorded by the supervisor (types only, `~/Customization/cloppy-qc/dragtypes-2026-10-19b.txt`):
  - Preview page: 1 item — `com.apple.NSFilePromiseItemMetaData`, `com.apple.pasteboard.promised-file-name`,
    `…promised-suggested-file-name`, `…promised-file-content-type` = `com.adobe.pdf`, `…NSFilePromiseID`, two `dyn.…`
    types, `…promised-file-url`, `com.adobe.pdf`, `public.tiff`.
  - Safari PNG image: 1 item — the same promise types with content type `public.png`, plus `public.utf8-plain-text`,
    `public.url`, `public.url-name`, three `dyn.…` types, `public.png`, `public.tiff`, `com.apple.webarchive`,
    `com.apple.WebKit.custom-pasteboard-data`.
  Rules:
  - **Which drags show the zone**: an item with a real file URL is judged as today (file URLs win when both exist).
    Otherwise an item counts when its **promise declares a content type** that conforms to `public.png` or
    `com.adobe.pdf` (the declared type decides: a Safari JPEG with a PNG rendition next to it does not count); an item
    with **no promise** counts when it carries `public.png` or `com.adobe.pdf` data. Own drags (marker type) never
    count. Type names and the promised file name/content type are the only things read during the drag — never
    `public.url`, plain text, web archives or any other content (the address of a web image is private browsing data).
  - **On drop**: a promise is received (`NSFilePromiseReceiver`) into a fresh folder under `<cache>/work/received-…/`;
    when it fails or times out (60 s), or the item has no promise, the item's own `public.png` / `com.adobe.pdf` data is
    written there instead, named after the promised file name, else `Dragged image <yyyy-MM-dd> at <HH.mm.ss>.png` /
    `Dragged PDF <…>.pdf`. The received file must pass the usual source checks (regular file, no symlink, real PNG/PDF
    signature, size limit) and is then handled exactly like a dropped file of that type: optimised/compressed copy
    in the output folder, card, clipboard (multi-item drops: all results together, §5.7). A received PDF that cannot
    be made smaller is **published unchanged** into the output folder (unlike a dropped file, whose original stays where
    it is) — so the card and the clipboard always point at a file in LitDocBk. The received file is deleted after
    publishing; nothing stays in the cache. A promise that never arrives → error card after 60 s, the batch is not held.
  - Cards for these drops: like dropped files (Show in Finder, Share; no Restore — the source app still has the
    original).

### 5.6 Settings window (2026-10-14)

User: "I want a minimalistic gui where i can configure where the optimized files go, what folder(s) to monitor.
Different file types can go to different folders." Asked further: monitored folders pick up **PNGs only** (PDFs
stay drop-zone only); the login cleanup keeps cleaning **only ~/Documents/CloppyBk** (other output folders are
never cleaned).

- Menu-bar item **Settings…** (⌘,) opens one small window (SwiftUI in a normal titled, closable window; Cloppy
  comes to the front while it is open; still no Dock icon). Minimal, three parts:
  - **Monitored folders** — a list with + (folder picker) and − (remove the selected one). Default:
    `~/Documents/ScreenShots`. An empty list is allowed (then only the drop zone works).
  - **PNG output** — a folder with "Choose…". Default `~/Documents/CloppyBk`. Screenshot copies and dropped PNGs.
  - **PDF output** — a folder with "Choose…". Default `~/Documents/CloppyBk`. Used once J06 exists.
  - **Copy results to the clipboard** — one checkbox (2026-10-14, user: "add the switch to the setting window but
    keep the current setting as default"), **on by default**. Off: screenshot copies and dropped-PNG copies are
    still written and get their cards, but nothing is put on the clipboard; "Restore original" still puts the
    original there when clicked (an explicit action). Stored in settings.json (`copyToClipboard`; a file
    without the key means on). It covers PNG and PDF results alike.
- Rules: an output folder can never be a monitored folder (refused with a short inline message; the setting
  stays as it was). A monitored folder that is missing (at start or later) is shown as missing in the window and
  logged once; Cloppy keeps running, and picks the folder up again once it exists. Output folders are created
  when first needed, as now.
- Changes apply at once: a newly added monitored folder handles only PNGs that arrive **after** it was added
  (nothing already in it is touched); a removed one is no longer watched; a new output folder is used from the
  next file on (existing copies are not moved).
- Stored in `~/Library/Application Support/Cloppy/settings.json` (human-readable; created with the defaults on
  first start). The LaunchAgent no longer passes `--watch`; `--watch`/`--optimized-dir` remain as command-line
  overrides for tests (the window then shows the folders read-only, "set by the command line"), and tests use
  `--settings-file <path>` so they never read or write the real file.
- Monitoring a folder outside Documents (e.g. Desktop, Downloads) makes macOS ask once for that folder.
- (2026-10-17, user: "Yes, add both") **Reaching Cloppy without the menu-bar icon** (it can be hidden behind the notch or by a
  menu-bar manager): opening Cloppy again — from Spotlight or by double-clicking the installed app — brings up the
  Settings window, which now also has a **"Pause automatic optimisation"** switch at the top (the same pause as the
  menu item; the icon follows). A second copy started by hand while Cloppy runs asks the running one to open
  Settings and quits; nothing else changes (LaunchAgent and test launches never open the window). The build
  copies (`build.noindex/` instead of `build/`) stay out of Spotlight, so searching "Cloppy" finds only the
  installed app.

### 5.7 Clipboard contract (2026-10-14, for the user's Alfred clipboard panel "cbp")

The user's Alfred workflow shows Cloppy's results in its clipboard panel. It reads only the clipboard and the
file marker — Cloppy never talks to it and works the same whether cbp runs or not. Cloppy guarantees:

- Every file it produces — PNG copies (screenshots, drops) and compressed PDF copies — carries the xattr
  `com.lez.cloppy.optimised` with the value `true`.
- A result goes on the clipboard only after its file is completely written AND marked (the marker is set on
  the hidden temp file before the exclusive rename publishes it; the clipboard write follows the publish).
- The clipboard item names the exact file: `public.file-url` (file URL) and `public.utf8-plain-text` (its
  absolute path), plus the pasteboard type `com.lez.cloppy.optimised` (value `true`).
- Normal paste keeps working: PNG results also carry `public.png` data; PDF results are a file item like the
  one Finder makes when copying a file (file URL + path; no PDF data).
- "Restore original" puts the untouched original on the clipboard with the type `com.lez.cloppy.restored`
  instead of `com.lez.cloppy.optimised` — it is not an optimised file. (A screenshot original does carry the
  marker xattr — that is how Cloppy knows it processed it — so cbp must go by the pasteboard type, not by the
  file's xattr, for a restored item. Corrected 2026-10-15 after AUDIT-2. Cloppy still recognises its own
  write, which the deferred clipboard watcher needs.)
- **Several files dropped at once** (2026-10-17, user: "All results together"): no clipboard write per file; when
  every file of that drop has finished, ONE clipboard write with one item per successful result, in drop order —
  each item exactly as above (PNG: image data + file URL + path + marker type; PDF: file URL + path + marker
  type). Failed, skipped ("Already optimised by Cloppy") and "Already optimal" PDFs (no copy) are left out; none
  left → no write; exactly one left → the usual single item. A single-file drop is written as soon as it is done,
  as before. Like ⌘C on several files in Finder: Finder, Mail and chat apps paste all of them; cbp sees one
  clipboard entry naming several files, each with the marker.
- The "Copy results to the clipboard" switch (§5.6) governs every automatic write; off → no clipboard write,
  files and markers unchanged.

## 6. Paths and identifiers

| Thing | Value |
|---|---|
| Source | `~/Customization/cloppy` — `Sources/*.swift`, `build.sh`, `install.sh`, README, PLAN, notes |
| App | `~/Library/Application Support/Cloppy/Cloppy.app` (same convention as the sibling projects) |
| LaunchAgent | `~/Library/LaunchAgents/com.lez.cloppy.plist`, `RunAtLoad`, `KeepAlive {SuccessfulExit: false}` so "Quit" stays quit but crashes restart |
| Installer safety | (2026-10-13, audit A03/A10) test overrides `--label` and `--prefix` only together (a test install never shares the real app, plist, cache or log); every value XML-escaped; the new plist is written and validated before the old job is booted out |
| Watched folder | `~/Documents/ScreenShots` |
| Output folder | `~/Documents/CloppyBk` (2026-10-14; was `~/Documents/OptimizedPics`): screenshot copies, dropped PNGs, compressed PDFs |
| Caches | `~/Library/Caches/Cloppy/{backups,clipboard,work}` |
| Log | `~/Library/Logs/cloppy.log` |
| Markers | xattr `com.lez.cloppy.optimised` on files; pasteboard type `com.lez.cloppy.optimised` |
| Repo | private `KerrrIce/cloppy` (create only when the user asks) |

## 7. Cut-over from Clop (only after Cloppy passes its tests)

Clop keeps running for videos (Desktop automation + CLI). Cloppy takes over everything else it did; they
must not both handle the ScreenShots folder or the clipboard, or both pop up a drop zone. Order:

1. Build and test against a scratch folder (watched folder is a launch argument, like `dmg-watch`).
2. Turn off Clop's overlapping features (leave `videoDirs` / video settings untouched):
   ```
   C=/Applications/Clop.app/Contents/SharedSupport/ClopCLI
   $C pipeline detach --source ~/Documents/ScreenShots --type image --all
   $C pipeline detach --source clipboard --type image --all
   $C settings set enableClipboardOptimiser false   # only if the user says so (§3: clipboard is deferred)
   $C settings set enableDragAndDrop false
   ```
   **Done 2026-10-13 (J08):** the ScreenShots detach and `enableClipboardOptimiser = false` (user: "Switch it off").
   **Clop's drop zone stays on — user, 2026-10-15: "Leave clop as-is."** (Clop is not running; if it is
   opened for videos, its own zone can appear next to Cloppy's.)
   Verify with `$C pipeline list`, `defaults read com.lowtechguys.Clop imageDirs` (empty) and `videoDirs`
   (still `~/Desktop`), and by dragging a PNG and a video (Clop's zone never appears).
3. Install Cloppy pointing at `~/Documents/ScreenShots`; approve the Documents-folder prompt.
4. Videos by hand afterwards: `$C optimise video <file>` (Clop must be running; counts toward Clop's free
   limit of 5 per session). Optional: link the CLI onto the PATH as `clop` if the user wants a shorter command.
5. Rollback (if needed): `$C pipeline attach 'optimise -> copyToClipboard(format: imageData)' --source '~/Documents/ScreenShots' --type image --skip-optimisation`,
   `settings set enableClipboardOptimiser true`, `settings set enableDragAndDrop true`, unload `com.lez.cloppy`.

## 8. Changes to `~/Customization/screenshot-cleanup`

- Clear `~/Library/Caches/Cloppy/backups` and `~/Library/Caches/Cloppy/clipboard` at login (keep clearing
  Clop's backups too — Clop still makes them for videos). A missing folder is not an error. **Done early, on the
  user's request (2026-10-13), as job J09.**
- (Done in J09 for OptimizedPics; 2026-10-14: the path becomes `~/Documents/CloppyBk`, PDFs included.) Trash files in `~/Documents/CloppyBk` created more than 30 days ago, with the same rule as
  ScreenShots (top level only, hidden files skipped, `/usr/bin/trash`). A missing folder is not an error.
- Its "Screenshot Cleanup.app" already has Documents access; check the run log after the change.
- Update its README, re-run its `install.sh`, commit (push when asked).

## 9. Test plan

Always on copies; confirm originals are byte-identical afterwards (sha256) where they must not change.

**PNG quality** — on the screenshot used in `notes/png-research.md`, expect ≈ 134 KB (−73 %); compare
1:1 crops against the original (small coloured icons, thin coloured lines, dark gradients): no visible
difference.

**PNG, folder** — real screenshot (⌘⇧4); a burst of 5; a non-PNG and a hidden file (ignored); < 50 KB
(ignored); file keeps `pHYs` 144 dpi, pixel size, creation date and `kMDItemIsScreenCapture`; no
re-processing of our own write; clipboard holds the optimised PNG; Restore works; app restart via
launchd; the safety rescan catches a simulated missed event.

**PNG, clipboard** — ⌘⌃⇧4 to clipboard; "Copy Image" in a browser; PNG copied in Finder (original
unchanged); two copies in a row (only the latest on the clipboard); a password from a password manager
(ignored); text (ignored); Cloppy's own output (no loop); Restore puts the original back.

**Drop zone** — appears only while dragging a PNG or PDF (not a .txt, not text selections, not a folder);
disappears on release outside; "Drag to optimize" visible; a dropped PNG lands in CloppyBk with the
original unchanged; name clash → `<name> 2.png`; several files at once; no UI freeze while dragging;
not visible in screenshots; Clop's zone never appears.

**Cleanup** — a file in CloppyBk back-dated 40 days is trashed at the next cleanup run; a recent one
stays; Cloppy's backups/clipboard caches are emptied.

**PDF** — the 4 test PDFs in `notes/pdf-research.md` with Clop's adaptive DPI: expected paper ≈ −25 %
(300, lossless pass), tng ≈ −92 % (150), thesis ≈ −52 % (150), manual ≈ −65 % (100); copies saved as
`CloppyBk/<name>.pdf`, render check passes, originals unchanged, Author/Title kept; a known-bad output
(Ghostscript `/ebook` at PDF 1.5 on the paper) must trigger the warning; encrypted PDF; name clash;
a PDF inside `~/Documents` (permission prompt).

**Cards** — position, stacking, hover pause, 8 s hide, drag-out, not visible in screenshots.

## 10. Build phases and jobs

The code is written by Pi worker agents (`pi/zai/glm-5.3`, thinking max) dispatched through Paseo; Claude
supervises, checks and merges (see `CLAUDE.md`, worker rules in `AGENTS.md`, log in `JOBS.md`). Each job
runs in its own worktree branch `job/NN-…`, and its acceptance criteria come from §9.

**Phase 0 — supervisor only** (folder already moved to `~/Customization/cloppy` on 2026-10-11):
`git init -b main`, per-repo identity (see `AGENTS.md`), `.gitignore` (`.DS_Store`, build output), commit
the docs, then the smoke-test job **J00** (`CLAUDE.md` → Dispatch recipe step 0).

| Job | Phase | Content | Acceptance (§9) | Gate |
|---|---|---|---|---|
| J01 | 1 | Project skeleton: `Sources/`, `build.sh` (swiftc → unsigned/ad-hoc signed `.app` in `build/`), `Log` | builds clean; app launches and logs | — |
| J02 | 1 | `PNGOptimizer` (§5.1, three output modes) + `FolderWatcher` (§4) on a scratch folder given as argument; headless | PNG quality + PNG folder tests that don't need UI (sizes, `pHYs`, pixel size, creation date, xattrs, no re-processing, burst of 5, ignored files, safety rescan) | — |
| J03 | 2 | `ResultCards` (§5.4) incl. a debug flag `--show-in-screenshots` so QC can capture them | card position/stacking/hover/8 s/drag-out; Restore for folder PNGs | **show user** |
| J04 | 3 | `ClipboardWatcher` (§5.2) | PNG clipboard tests | **deferred 2026-10-13** (user: screenshots only for now; started and stopped before any code) |
| J05 | 4 | `DragMonitor` + `DropZone` (§5.5) + CloppyBk output — PNGs only; PDFs come with J06 | drop zone tests | **merged 2026-10-14** (`f1453bf`); live install with J11 (user OK) |
| J06 | 4 | `PDFCompressor` (Clop adaptive DPI + recipe) + `RenderCheck` (§5.3) | PDF tests incl. the known-bad warning | **merged 2026-10-15** (`c30d3e8`; + re-drop skip, clipboard switch, §5.7 contract, readable cards); **show user** |
| J07 | 5 | `MenuBar` + `install.sh` (`--uninstall`) + LaunchAgent plist + README | install/uninstall into a **test** label and scratch folder first (plist and app under /tmp; `launchctl bootstrap` of the test label only) | — (user chose "install screenshots first", 2026-10-13) |
| J08 | 5 | Live install (§6 paths) + Clop cut-over (§7) | §7 verification steps | **done 2026-10-13/14 (user OK)**; reinstalled with J10 2026-10-14 |
| J09 | 5 | `~/Customization/screenshot-cleanup` changes (§8), in that repo | cleanup tests | **done early 2026-10-13 (user OK); installed** |
| J09b | 5 | `~/Customization/screenshot-cleanup`: OptimizedPics → `~/Documents/CloppyBk` (2026-10-14; PDFs included, same 30-day rule) | cleanup tests | reinstall: **user OK first** |
| J10 | 5 | Audit fixes (AUDIT-1: A01–A06, A09, A10; §5.1 Safety rules, §6 installer row) before J05 | failing-first tests per finding; J02/J03/J07 all pass | **merged 2026-10-14**; reinstalling the live app: **user OK first** |
| J11 | 5 | Settings window (§5.6): monitored folders, PNG/PDF output folders, settings.json, LaunchAgent without --watch; default output ~/Documents/CloppyBk | settings tests; all suites pass | **merged 2026-10-14** (`c7867fc`); live install: **user OK first** |
| J12 | 5 | Audit leftovers: A07 (pause: event path + survives restart), A12 (failure memory pruned); A08 in screenshot-cleanup as J09c; A11 mitigated by J10 (install.sh pairing/isolation) | failing-first tests; all suites pass | **merged 2026-10-15** (`02ce8bb`); live install: user |
| J13 | 5 | Second audit (AUDIT-2, gpt-6-astra) findings B01–B08 + test-injection order; originals read-only | failing-first tests; all suites pass | **merged 2026-10-15** (`0be22ea`); live install: user |
| J14 | 5 | Third audit pass (AUDIT-3) findings C01–C05 + quiet ignored-drag log | failing-first tests; all suites pass | **merged 2026-10-16** (`53a5921`); live install: user |
| J15 | 5 | Multi-file drop → all results on the clipboard together (§5.5, §5.7; user 2026-10-17) | failing-first tests; all suites pass | **merged 2026-10-17**; live install: user |
| J16 | 5 | Reopen → Settings window with a Pause switch; build copies out of Spotlight (§5.6; user 2026-10-17) | failing-first tests; all suites pass | **merged 2026-10-17**; live install: user |
| J17 | 5 | Rename to LitDoc (§0): identity, paths, markers, debug names, icon, menu-bar leaf, install.sh migration | failing-first tests; all suites pass | **merged 2026-10-18**; live install + migration: **the user runs install.sh** |
| J18 | 5 | Test suites guard the live LitDoc agent (after the user's install) | all suites pass | **merged 2026-10-19** (test-only) |
| J19 | 5 | Drop zone for drags without a file: file promises (Preview pages, Safari images) and raw PNG/PDF data (§5.5) | failing-first tests with the recorded type lists; promise end-to-end via a helper if possible; all suites pass | **merged 2026-10-20**; live: the user runs install.sh; hand check: Preview page + Safari PNG |
| J20 | 5 | J19 real-drag fix: promise errors win + data fallback + diagnostics; zone hides after the receive starts; install.sh stops a hand-started LitDoc (exact path, own uid) | failing-first; all suites pass | **merged 2026-10-21**; hand check: Preview page + Safari PNG drop |
| J09d | 5 | screenshot-cleanup: LitDocBk + Caches/LitDoc (§0, §8) | cleanup tests | **merged 2026-10-18**; reinstall: user (after LitDoc) |

Jobs may be split further if a worker struggles; record that in `JOBS.md`. Pushing / creating the GitHub
repo only when the user asks.

## 11. Risks

- **Clipboard privacy prompts**: recent macOS versions can ask before an app reads the clipboard
  programmatically. Verify early in phase 3; may need "Allow" in Privacy & Security.
- **Global drag monitoring**: mouse-event monitors normally need no permission (keyboard ones do) —
  verify on this macOS version in phase 4.
- **Permission prompts**: Documents (watched folder, CloppyBk — PDF copies go there too since 2026-10-14, so no
  prompt per source folder is expected; reading a dropped file is covered by the drop itself).
- **Ghostscript** can still drop content on unseen PDFs → mitigated by writing a copy and the render-check warning.
- **PNG-only clipboard**: apps that only offer TIFF (some Safari copies) won't be optimised — by decision.
- **Licensing**: Clop's recipe and DPI algorithm come from GPL-3.0 code; fine privately — revisit before
  making the repo public.
- **Workers**: Pi runs commands without approval prompts, and GLM-5.3 can't see images → strict rules in
  `AGENTS.md`, one worktree per job, side-effect checks and all visual checks by the supervisor.
- **Paseo + Pi untested here**: no Pi agent has run through Paseo yet → smoke test J00 before real work.
