# Decisions to review

The user (2026-10-15): "I'll do hand check later. You may make your decisions but record these questions and
your decisions in a markdown file." This file lists every question the supervisor (Claude) settled **without** an
explicit answer from the user, with the reason, so the user can review and overturn any of them. Decisions the
user made themselves are in `PLAN.md` §2 and `JOBS.md`; they are not repeated here. Newest last within each part.

Format: **Question** → **Decision** (job, date). *Why.* — how to change it if you disagree.

## Output files

1. **What is a compressed PDF's file name in CloppyBk?** → `<name>.pdf`, clash → `<name> 2.pdf`, like PNG copies
   (was `<name>-optimised.pdf` next to the original) (J06, 2026-10-14). *One naming rule for the whole folder; the
   folder itself says "optimised".* — Change: ask for the `-optimised` suffix back.
2. **A PDF that Ghostscript cannot make smaller?** → no copy, card "Already optimal", nothing on the clipboard
   (J06). *PNG copies are always written so CloppyBk holds every screenshot; duplicating a large unchanged PDF has
   no such purpose.* — Change: "write an unchanged PDF copy too".
3. **PDF metadata: Producer cannot be blanked** (Ghostscript ≥ 10.08 always stamps its name) → accepted; dates are
   blanked, Author/Title kept (J06). *Clop's own output carries the same stamp (your TNG.pdf shows it); blanking it
   would need a new tool (qpdf).* — Change: ask for a qpdf post-pass.
4. **Dropped originals** → never modified and get **no** marker xattr (unlike screenshots, which get the marker so
   they are never processed twice) (J05). *A dropped file can live anywhere; leaving it completely untouched is
   the safest default.* — Change: "mark dropped originals too".
5. **The 50 MB ceiling** (Clop's watcher limit) is checked again just before optimising, for **every** PNG —
   so a dropped PNG over 50 MB is refused with an error card (J10, audit A09). PDFs have no size limit. *Protects
   memory and time; screenshots never come near it.* — Change: "no limit for dropped PNGs".

## Drop zone

6. **Drags that start from a Cloppy card** (drag-out) → never show the zone (J05). *Otherwise you could drop a
   result straight back in.*
7. **Pause and the drop zone** → Pause does not block drops (J05). *Pause is for automatic work; a drop is a
   deliberate action.* — Change: "Pause blocks drops too".
8. **Where and when the zone shows/hides** → on the pointer's screen, above the card stack, card width × 120 pt;
   hides on mouse-up elsewhere, after a drop, and after 2 s without drag movement and no button held (J05).

## Settings window

9. **A folder added to "Monitored folders"** → only PNGs arriving after it was added are handled, nothing already
   inside; the same after removing and re-adding a folder (J11). *Adding Downloads must not suddenly optimise
   everything already in it.*
10. **A monitored folder that disappears** → logged once, shown as "missing", picked up again when it reappears;
    Cloppy keeps running (J11).
11. **Uninstall** keeps `settings.json` (J11). *A reinstall then keeps your folders.* — Change: "uninstall removes
    it too".
12. **"Copy results to the clipboard"** → one checkbox for screenshots, dropped PNGs and PDFs together (not
    separate ones) (J06 r2). *You asked for "the switch"; one is simpler.* — Change: ask for separate switches.

## Clipboard

13. **What does a PDF result put on the clipboard?** → a file item like Finder's copy: file URL + absolute path +
    Cloppy's marker type, **no PDF data** (J06 r2). *Pasting gives the file; some apps would otherwise paste the
    first page as a picture.* — Change: "include the PDF data".
14. ~~**Mixed PNG + PDF drop** → the clipboard ends with whichever result finished last (J06 r2).~~ **Superseded
    by your decision (2026-10-17): all results of a multi-file drop go on the clipboard together** (PLAN §5.7, J15).

## Cards

15. **Text legibility** → a dark band behind every card's bottom text; PDF cards show sizes on line 1 and
    "−NN % · DPI" on line 2, a page warning on line 3 (J06 r2). *White text was unreadable on white pages and light
    screenshots.*

## Robustness (from the first audit)

16. **Tool time limits** → pngquant/oxipng 120 s each, Ghostscript and the render check 10 min each; a run that
    exceeds it is stopped and that file gets an error card (J10, J06).
17. **Pause across a restart** → the paused state and the last 10 minutes of pause windows survive a restart or
    crash; if Cloppy was paused, it starts paused (J12, audit A07). *Otherwise a crash-restart would silently resume
    and could optimise screenshots taken during the pause.* — Change: "always start un-paused".
18. **Audit A11** (restart loop if a second Cloppy holds the lock) → no code change: since J10 the installer cannot
    create a second agent that shares the real cache (J12). *The remaining case needs a hand-started second copy.*
19. **Leftover temp files** in the output folder are removed at startup only when older than 10 minutes (J10).

## Process

20. **Clop's drop zone** → left on, as the user said ("Leave clop as-is", 2026-10-15) — recorded here because the
    original plan (§7) said to switch it off. If you open Clop for videos, its zone can appear next to Cloppy's.
21. **The 3 am audit** → `codex/gpt-6-astra` with its default thinking level "high", default sandbox; it audits the
    final `main` in its own worktree and writes `notes/audit-2026-10-15-gpt-6-astra.md`; it never touches the
    installed app. Brief: `/tmp/cloppy-qc/briefs/AUDIT2.md`.

## Later decisions (2026-10-15 / 16)

22. **The Mac sleeps after 1 minute idle while you are away, which stalls tests and makes timed checks fail**
    (a J12 run took 43 min instead of 6; its two failures were waits that expired during sleep) → my own test runs,
    and the audit, run under `caffeinate -i`, which keeps the Mac awake only while that command runs (no setting is
    changed; the Mac was on AC power). — Change: tell me not to keep the Mac awake.
23. **Merging J12 round 2 without a complete re-run of every suite** → merged on: my full round-1 runs (all 8 suites
    pass), my round-2 run of J12 (60/60, incl. the new Q5 check) and J11 (35/35 before the time limit), the worker's
    round-2 J02 76/0 and J03 121/0. The round-2 change is one condition (a FSEvents "removed" bit counts only when
    the file is really gone) plus a debug-command option. *Overnight the idle Mac stretched one suite from 6 to
    47 minutes even under `caffeinate -i`, so the full set could not finish within the 1-hour limit.* The 3 am
    audit runs the suites again where it needs evidence.
24. **Fix the second audit's findings without asking?** → yes: all eight (B01–B08) plus a test-injection bug, in one
    job J13 (2026-10-15). *They are confirmed defects in what was built (two High: a test install could target the
    live app; nested monitored folders crash), and you authorised finishing the work.* Within it:
    - **A PDF whose page-by-page check runs out of time** → the compressed copy is still saved, with the warning
      "not checked — render check timed out" (B04). *Losing a good compression because the check was slow is
      worse than a clear warning.* — Change: "no copy when the check can't finish".
    - **Nested monitored folders** (a folder and one inside it) → supported, each watcher handles only its own
      direct files (B02). — Change: "refuse nested folders in Settings".
25. **PLAN §5.7 wording** → corrected: a screenshot original does carry Cloppy's marker xattr; a clipboard tool
    must recognise a restored item by the pasteboard type `com.lez.cloppy.restored`, not by the file. *Spotted
    by the audit; the code was already right.*
26. **Dropped symlinks and special files (FIFOs, devices)** → now ignored by the drop zone itself (it accepts
    only regular .png/.pdf files), instead of producing an error card as before (J13, audit B05). *A pipe named
    .png could otherwise hang the queue; a symlink was always refused anyway.* — Change: "show an error card".
27. **Opening your originals** → always read-only, even when tagging a screenshot original (the marker is set
    through the read-only handle). The worker's first version opened originals for writing; sent back (J13 r2).
28. **Fix the third audit pass's findings (C01–C05) without asking?** → yes, in job J14 (2026-10-16), under your
    standing authorisation. Plus one small item of my own: the normal app stops logging "drag ignored (no PNG or
    PDF in drag)" for every unrelated drag (it filled the live log with noise); tests still see it.
    - **Test-install isolation (C01)** → a test install now refuses any location that is, or is a link to, a live
      Cloppy path — including the folders in your real settings.json (read only to compare). — Change: none needed.
    - **Hovering a drag whose files are not yet known (C03)** → the zone highlights provisionally when the drag
      carries files, and non-PNG/PDF files are then ignored at drop time. *Keeps the app responsive; worst case a
      drag of other files highlights the zone and nothing happens on drop.* — Change: "never highlight until the
      files are confirmed".

29. **A screenshot that finishes while a multi-file drop is still being processed** → it goes on the clipboard at
    once as usual; when the drop's last file finishes, the drop's results replace it (J15). *Whatever finished
    last is on the clipboard — the same rule as everywhere else; the screenshot is still in CloppyBk and on its
    card.* — Change: "don't let a drop overwrite a newer screenshot on the clipboard".

30. **Opening Cloppy again (J16, your "Yes, add both")** → opening the running Cloppy from Spotlight/Finder, or
    starting a second copy by hand, opens its Settings window; the window gets a "Pause automatic optimisation"
    switch at the top. Only launches you make by hand trigger it — never the LaunchAgent or a restart, so a
    restart loop can never pop windows up. The build copies move to `build.noindex/` so Spotlight ignores them.
    — Change: "put Pause somewhere else" / "keep the build folder name".

31. **Test pictures** → the PNG fixtures (copies of a few of your screenshots, made at the start of the project) are
    now also kept in `~/Customization/cloppy-qc-fixtures/` (read-only), because macOS's /tmp cleanup deleted them
    and a worker then re-copied them from your ScreenShots folder (reading only, nothing changed — I checked).
    Workers now restore from that folder instead. — Change: tell me where you'd rather keep them, or to delete them
    when the project is done.

32. **Menu-bar icon while paused (LitDoc)** → the leaf (`leaf.fill`) when running, the ⏸ circle (`pause.circle`) when
    paused, as now. *A hollow leaf would be too subtle to tell apart at menu-bar size.* — Change: say which paused
    look you prefer.
33. **The project folder `~/Customization/cloppy`** (and a future GitHub repo name) → unchanged for now; only the
    app is LitDoc. *Renaming the folder would break my Paseo workspace mid-project; we can rename it at the end.*
34. **Your old log `~/Library/Logs/cloppy.log`** → kept as it is; LitDoc writes `~/Library/Logs/litdoc.log`.
35. **How the switch-over happens** → `./install.sh` does it once, when you run it: removes the old Cloppy app and
    LaunchAgent, moves settings.json and the pause state into LitDoc's folders (rewriting CloppyBk paths to
    LitDocBk), renames `~/Documents/CloppyBk` to `~/Documents/LitDocBk` — **only if LitDocBk doesn't exist yet**
    (otherwise both stay and it tells you) — and removes the old cache. Files in the folder keep their old marker,
    which LitDoc still recognises. Running it twice is harmless.

36. **After your LitDoc install: the test suites' safety guards** (2026-10-19) → nine suites still watched the old
    `com.lez.cloppy` agent, which no longer exists, so they would not notice a test disturbing the real LitDoc. Fixed
    without asking, in a test-only job (J18): the guards watch `com.lez.litdoc`, the front-app checks reject LitDoc
    test windows, and the alias checks cover the new live folders. No app or installer change.
    Also left as it is: `~/Library/Application Support/Cloppy` (it only holds Finder's hidden .DS_Store, so the
    installer's "remove if empty" step kept it) and `~/Library/Logs/cloppy.log` (#34) — both harmless; delete them
    whenever you like.

37. **Shortcuts (symlinks) to the deleted old Cloppy folders** (2026-10-19, found in J18) → the installer refuses a
    test install aimed at a live folder, also through a symlink — but only while the symlink's target exists. Links to
    the old Cloppy cache, CloppyBk and the old settings.json now point at nothing, so they pass. Left as it is: those
    folders are no longer used by anything, every LitDoc live folder exists (so links to it are refused), and only a
    deliberately crafted test setup could hit it. J14 prints the four cases as info lines so a change shows up.

38. **Drags from Preview, Safari and other apps (J19, your "go" on 2026-10-20)** → these apps drag a *promise* to
    create the file (recorded: Preview pages promise a PDF, Safari images a PNG), not a file. Decided:
    (a) the type the app declares decides — a Safari JPEG that also carries a PNG version does not show the zone;
    (b) a dragged PDF page that cannot be made smaller is saved unchanged in LitDocBk (a Finder drop keeps its original
    on disk; a dragged page has none), so the card and the clipboard always point at a real file;
    (c) the received file lives only in LitDoc's work folder and is deleted once the result is saved;
    (d) an app that never delivers → an error card after 60 s; if a promise fails but the drag carried the PNG/PDF data
    itself, that data is used instead; (e) during a drag LitDoc reads only type names and the promised file
    name/type — never the web address or page text Safari also attaches. Cards: Show in Finder, Share (no Restore).

## Hand checks waiting for the user

From J06 (not yet installed — needs `./install.sh`):
- [ ] Drop a PDF (e.g. from `~/Academía`) → card with sizes + DPI, copy in CloppyBk, ⌘V in Finder pastes the file.
- [ ] Mixed PNG + PDF drop → two cards; clipboard holds the last result.
- [ ] Re-drop a CloppyBk file → "Already optimised by Cloppy", nothing new written.
- [ ] Settings → untick "Copy results to the clipboard" → drop something → copy + card, clipboard untouched; tick back.
- [ ] Your Alfred clipboard panel lists PNG and PDF results; a "Restore original" shows as restored, not optimised.
- [ ] Cards readable over white pages / light screenshots.
From J11 (installed):
- [ ] Settings window: + / − on monitored folders (how do the − button and row selection look?), "Choose…" for outputs,
      the refusal when an output is a monitored folder.
From J12 (after the next install):
- [ ] Pause, quit Cloppy from its menu, log out/in (or wait for a restart) → it comes back paused.
From J13 + J14 (with the same Cloppy install):
- [ ] Drag a .txt (or any non-PNG/PDF file) over the zone → it may light up for a moment, then goes dark; letting go
      elsewhere hides the zone at once; dropping it there does nothing.
- [ ] Your log (Menu → Open log) no longer gets a "drag ignored" line for every unrelated drag.
From J09c (needs the cleanup's `./install.sh` in `~/Customization/screenshot-cleanup`):
- [ ] Nothing to see — the next login's cleanup log should look as before.
From J16 (after the next Cloppy install):
- [ ] Alfred Preferences → Features → Default Results → Search Scope → + `~/Library/Application Support/Cloppy`
      (hidden folder: ⌘⇧. in the picker). Then type "Cloppy" in Alfred → one entry → Enter → the Settings window
      opens, with "Pause automatic optimisation" at the top.
- [ ] Toggle Pause there → the menu-bar icon (if you can see it) turns into ⏸ and back.
From J17 + J09d (LitDoc — run both install scripts):
- [x] Both installs ran (2026-10-19; checked by the supervisor: the old Cloppy is gone, LitDoc runs, LitDocBk holds the
      29 files, settings point at LitDocBk, the cleanup uses LitDocBk).
- [ ] LitDoc's leaf in the menu bar; Settings shows the same folders; macOS asked for Documents access → Allow
      (take a screenshot: a card should appear).
- [ ] Your Alfred clipboard panel: switch it to `com.lez.litdoc.optimised` / `com.lez.litdoc.restored`.
- [ ] Alfred finds "LitDoc" (add `~/Library/Application Support/LitDoc` to Alfred's search scope, replacing the
      Cloppy entry), with the green icon.
From J19 (after the next `./install.sh`):
- [x] Preview page and Safari PNG drops work (user, 2026-10-21, after J20: "It works well"). The log shows both apps
      still CANCEL the file promise (NSCocoaErrorDomain 3072); the dragged data is used instead, so the files are named
      "Dragged PDF/image <date> at <time>" rather than the original name.
- [ ] Safari: a JPEG image → no zone.
- [ ] Finder drops still work as before.
