# LitDoc

LitDoc is a macOS menu-bar app that makes smaller copies of PNG images and PDFs. It can watch folders for new PNGs, or you can drag files onto its drop zone. Your original files stay in place.

## Features

- Automatically optimise new PNGs in your chosen folders.
- Drop PNGs and PDFs onto the zone that appears when you drag a supported item. LitDoc also accepts supported image and PDF content dragged from apps such as Safari and Preview.
- Put results on the clipboard automatically, including multiple files from a single drop. You can turn this off in Settings.
- Open, share, drag, or reveal a result from its card. You can also restore the original to the clipboard.
- Check compressed PDFs for pages that may have lost content, with a warning on the result card when a page needs attention. Review warned pages before relying on the copy.
- Pause automatic optimisation from the menu bar or Settings. Files arriving during a pause are not processed after you resume.

PNG optimisation uses pngquant and oxipng; PDF compression uses Ghostscript. Results depend on the input, and PNG optimisation can change image colours. LitDoc does not monitor clipboard contents for new images.

## Requirements

- macOS on Apple silicon or Intel. Building from source also requires the Xcode Command Line Tools (`swiftc`).
- For source builds and downloads without bundled tools, [Homebrew](https://brew.sh/) with `pngquant`, `oxipng`, and `ghostscript`.

For example, if you already have Homebrew:

```sh
brew install pngquant oxipng ghostscript
```

The app is built locally and ad-hoc signed. You may need to allow macOS access to the folders you choose, including Documents for the default folders.

LitDoc checks for bundled tools first and finds tools installed at either standard Homebrew location automatically. If you use a custom installation path, launch LitDoc with `--tools-dir` followed by the path to the directory containing the tools.

## Install

Clone this repository, then run:

```sh
cd LitDoc
./install.sh --print  # review the paths and migration steps
./install.sh          # build, install, and start LitDoc
```

The installer places LitDoc in `~/Library/Application Support/LitDoc/` and installs a LaunchAgent so it starts at login. If you previously installed Cloppy, the installer also migrates its app, settings, pause state and, when possible, its output folder. Review `--print` before installing.

### First launch of a downloaded copy

Downloaded LitDoc builds are distributed without Apple notarization. If macOS blocks the first launch, try opening LitDoc once, then go to **System Settings → Privacy & Security** and click **Open Anyway** for LitDoc. Only do this for a copy you trust. See [Apple's instructions for opening an app safely](https://support.apple.com/en-us/102445).

If you copied the app to `/Applications` from a DMG and prefer Terminal, you can remove quarantine from that app bundle before opening it again.

```sh
xattr -dr com.apple.quarantine /Applications/LitDoc.app
```

## Use LitDoc

Open **Settings** from the leaf icon in the menu bar. If the icon is hidden, open LitDoc again from Finder or Spotlight to show Settings.

By default, LitDoc watches `~/Documents/ScreenShots` and saves PNG and PDF results in `~/Documents/LitDocBk`. Change the monitored folders, output folders, and clipboard preference in Settings. Watching is limited to the top level of each folder; an empty monitored-folder list leaves the drop zone available. An output folder cannot also be a monitored folder.

Drag a PNG or PDF to reveal the drop zone, then drop it there. A result card shows the outcome and offers actions for the copy. If a PDF cannot be made smaller, LitDoc may report it as already optimal. Encrypted PDFs and symbolic links are refused.

Original file contents are preserved. LitDoc adds an extended attribute to processed originals to prevent repeat processing. Optimised copies are marked too. PNG copies retain their resolution metadata, but other metadata may be removed.

## Update or uninstall

Run `./install.sh` again from an updated checkout to rebuild and update the installed app. To uninstall:

```sh
./install.sh --uninstall
```

Uninstall removes the app, LaunchAgent and cache, while keeping your settings, log, and output files.

## Troubleshooting

- **No result:** Check that the source folder is enabled in Settings and LitDoc is not paused. If your build needs Homebrew, check that the required tools are installed. Automatic folder processing accepts PNGs from 50 KB to 50 MB.
- **Folder access denied:** Allow LitDoc access to the relevant folders in macOS privacy settings.
- **PDF warning:** Open the output and compare the named pages with the original. The check is a warning aid, not a guarantee that every change is detected.
- **Need details:** Select **Open log** from the menu bar. The log is at `~/Library/Logs/litdoc.log`.

## Development

Run `./build.sh` to build `build/LitDoc.app`. The source is in `Sources/`, and the shell-based test suites are in `tests/`. See `PLAN.md` and `notes/` for implementation and test details.

Run the **Intel release smoke test** in GitHub Actions with the release tag once the workflow is on the default branch. It checks the SHA-256 manifest and runs PNG and PDF compression from the Intel and Universal DMGs on an Intel runner. Select **Require bundled tools** for a bundle that includes the tools. For a draft, if the workflow token cannot access the assets, set the `LITDOC_RELEASE_READ_TOKEN` Actions secret to a repo-scoped token that can read the draft.

To run the same test on a Mac with Homebrew and the compression tools installed:

```sh
LITDOC_TEST_TOOLS_DIR="$(brew --prefix)/bin" bash tests/release-smoke.sh /path/to/LitDoc.dmg
```

## License

LitDoc's own code is licensed under the [GNU Affero General Public License, version 3 or later](LICENSE). The tools included in bundled downloads keep their own licenses. See [Third-party notices](THIRD_PARTY_NOTICES.md) for the tool versions, notices, and source archive.
