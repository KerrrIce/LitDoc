# PDF compression research (2026-10-10)

Why PDFs are handled manually, into a copy, with Clop's Ghostscript recipe.

## Test set (private fixtures, always tested on copies)

The PDFs are supplied locally and are not included in the repository. Put copies
in `/tmp/cloppy-fixtures/pdf`, or set `LITDOC_PDF_FIXTURES` to a scratch directory
containing them. The historical compression expectations in J06 depend on the
same inputs. J15 and J19 only use `tng.pdf`.

| Key | Fixture filename | Pages | Size |
|---|---|---|---|
| paper | `paper.pdf` | 41 | 23.30 MB |
| tng | `tng.pdf` | 17 | 13.12 MB |
| thesis | `thesis.pdf` | 128 | 7.65 MB |
| manual | `manual.pdf` | 33 | 3.93 MB |

## Failures found

1. `gs -dPDFSETTINGS=/ebook` (default sRGB colour conversion): **tng lost figures on 6 pages** (22–80 % of
   each page's ink; p13 both figures gone), reported as −98 %. gs printed
   "Cannot use DeviceIndependentColor for a Blending colour space" warnings.
2. `/ebook` + `-sColorConversionStrategy=LeaveColorUnchanged` at PDF 1.5 or 1.6: **paper lost Fig. 5 (p9)
   and the 24-galaxy isophote figure (p33)**. Exit 0; with `-q` no output at all; without `-q` a summary
   "recoverable image error". Same with Clop's bundled gs 10.09 → not a version issue.
3. Fixes that worked: PDF 1.7 output, **or** `-sColorConversionStrategy=RGB` (even at 1.5). Clop's recipe
   uses `/RGB` → `clop-ghostscript-recipe.md`.

## Engines compared (every page render-checked; ink lost = share of the original's dark pixels that turned white)

| Engine | paper | tng | thesis | manual | Max ink lost |
|---|---|---|---|---|---|
| gs `/ebook`, PDF 1.7, LeaveColorUnchanged | −84 % | −91 % | −51 % | −30 % | 2.5 % |
| **Clop recipe, 150 dpi** | **−91 %** | **−92 %** | **−52 %** | **−50 %** | 2.5 % |
| MuPDF `mutool clean` image rewrite (150 dpi, jpeg:75) | −89 % | −91 % | −28 % | −39 % | 1.4 % |
| qpdf lossless (`--recompress-flate --compression-level=9 --object-streams=generate`) | −14 % | −1 % | −1 % | −3 % | 0 % |
| Apple PDFKit `.saveImagesAsJPEGOption` + `.optimizeImagesForScreenOption` | +1 % | 0 % | +2 % | **+103 %** | 0 % |

Page counts and link annotations (343 / 481 / 643 / 52) were preserved by all. Visual check of tng
Fig. 12 at 200 dpi: gs, Clop recipe and MuPDF all near-identical to the original; small labels slightly softer.

MuPDF command used:
```
mutool clean -gggz -i -f -Z \
  --color-image-subsample-method=bicubic --color-image-subsample-dpi=150 --color-image-recompress-method=jpeg:75 \
  --gray-image-subsample-method=bicubic --gray-image-subsample-dpi=150 --gray-image-recompress-method=jpeg:75 in.pdf out.pdf
```
MuPDF only rewrites image objects (page content untouched) → structurally the safest; weaker on the thesis.
It keeps metadata; `qpdf --remove-info --remove-metadata in out` strips it afterwards (verified).

## How other software does it

- **Clop**: Ghostscript, ~60 hand-set options patched after reported silent drops; checks only exit
  status + page count > 0; replaces in place with a backup. Keeps Author/Title.
- **Stirling-PDF**: replaces image objects via PDFBox (scale 0.98–0.28, JPEG quality 0.92–0.35 by level),
  Ghostscript at level ≥ 6, then qpdf; keeps the original only if the result is larger.
- **OCRmyPDF optimiser**: object-level image optimisation (JBIG2 for mono, pngquant, lower JPEG quality at -O2/-O3).
- No tool examined compares rendered pages. → This project adds that check.

## Render check (`pdf-render-check.swift`)

`check <original.pdf> <candidate.pdf>`: renders every page of both with PDFKit at 0.6× (~43 dpi), grey,
counts original pixels < 200 ("ink") that became > 245 in the candidate. Prints pages, links, worst page,
and pages over 20 %. Validated: broken outputs 22–86 % per page; all good outputs ≤ 2.5 % (the same
metric rendered with Ghostscript instead was noisier: good pages up to 12 %). Suggested threshold: 10 %.
A finer tile-based variant produced false alarms on light-grey UI screenshots — don't use as is.

## Sources

- Clop PDF code: https://github.com/FuzzyIdeas/Clop/blob/af3cdb95faf330f16508ab6cd0b334053478a827/Clop/PDF.swift
- OCRmyPDF optimizer: https://ocrmypdf.readthedocs.io/en/latest/optimizer.html
- mutool clean: https://mupdf.readthedocs.io/en/latest/tools/mutool-clean.html
- Stirling-PDF compression: https://forums.basehub.com/Stirling-Tools/Stirling-PDF/1
