# PNG optimisation research (2026-10-11)

## What Clop does with a PNG (`Clop/Images.swift` → `optimisePNG`, `Shared.swift`)

- **No resolution target.** Pixel size never changes during normal optimisation; downscaling only
  happens when the user clicks a downscale action on the result card. The 144 dpi `pHYs` marker is kept
  (Clop only drops resolution tags after a Retina downscale).
- One tool: `pngquant --force --speed <s> --quality 0-<max> [colours] --output tmp in.png`, where the
  numbers come from the compression setting (`imageCompression`, the user's is `custom:30`):
  - `max = clamp(round(100 − (factor − 30) × 75/70), 25, 100)` → factor 30 gives **`--quality 0-100`**;
  - `--speed` 4 below factor 40, 3 for 40–59, 2 for 60–84, 1 above;
  - palette 256 colours below factor 80 (224 → 64 between 80 and 100).
  Min quality 0 means pngquant never refuses.
- Then exiftool copies back allowed metadata (`stripMetadata = true` removes identifying tags) and the
  original creation/modification dates are restored (`preserveDates = true`). No oxipng.

## Comparison on a real, never-optimised screenshot

`~/Documents/ScreenShots/Screenshot 2026-10-07 at 7.55.04 PM.png`, 3138×662, 486,642 bytes, 144 dpi.
All results kept the pixel size and 144 dpi.

| Settings | Size | Saved | Small colourful details |
|---|---|---|---|
| Clop: `pngquant --speed 4 --quality 0-100` | 141,771 | −71 % | identical to the original |
| Clop + `oxipng -o 2 --strip safe` | 133,724 | −73 % | identical |
| `--quality 0-95` + oxipng | 109,465 | −78 % | notepad icon's red lines turn grey |
| `--quality 0-90` + oxipng | 95,628 | −80 % | same, avatar loses colour |
| `--quality 0-85` + oxipng | 93,792 | −81 % | same |
| Earlier plan (rejected): `--speed 3 --quality 50-80` + oxipng | 92,956 | −81 % | red lines grey, avatar washed out, grainy speckle on the dark sidebar |

Reason: below a ceiling of 100, pngquant spends its 256 colours on the large areas and drops rare
colours (small icons, thin coloured lines). Visual crops were compared at 1:1.

**Decision (2026-10-11): use Clop's setting** (`--speed 4 --quality 0-100`) followed by `oxipng -o 2 --strip safe`.
