# Clop's Ghostscript recipe (the PDF engine to use for now)

Source: `Clop/PDF.swift` in https://github.com/FuzzyIdeas/Clop at commit
`af3cdb95faf330f16508ab6cd0b334053478a827` (GPL-3.0). Fine for this private, personal repo; if the repo is
ever made public, credit Clop and check GPL obligations before reusing more than option values.

Clop builds the command as:

```
GS_BASE_ARGS + resolutionArgs(dpi) + lossyArgs(downsample: true) + outArgs + qFactorArgs
  + GS_PRE_ARGS + [input] + GS_POST_ARGS
```

Tested here (2026-10-10) with **Homebrew gs 10.08.0** and **Clop's bundled gs 10.09.0** at a fixed
150 dpi: no lost content on any of the four test PDFs (see `pdf-research.md`).

## GS_BASE_ARGS

```
-dALLOWPSTRANSPARENCY -dAutoRotatePages=/None -dBATCH -dCannotEmbedFontPolicy=/Warning
-dColorConversionStrategy=/RGB -dCompatibilityLevel=1.6 -dCompressFonts=true -dCompressPages=true
-dCompressStreams=true -dConvertCMYKImagesToRGB=true -dConvertImagesToIndexed=false
-dCreateJobTicket=false -dDetectDuplicateImages=true -dDoThumbnails=false -dEmbedAllFonts=true
-dEncodeColorImages=true -dEncodeGrayImages=true -dEncodeMonoImages=true -dFastWebView=false
-dGrayDetection=true -dHaveTransparency=true -dLZWEncodePages=true -dMaxBitmap=0
-dMonoImageFilter=/CCITTFaxEncode -dNOPAUSE -dNOPROMPT -dOptimize=true -dParseDSCComments=false
-dParseDSCCommentsForDocInfo=false -dPDFNOCIDFALLBACK -dPDFSETTINGS=/screen -dPreserveAnnots=true
-dPreserveCopyPage=false -dPreserveDeviceN=true -dPreserveEPSInfo=false -dPreserveHalftoneInfo=false
-dPreserveOPIComments=false -dPreserveOverprintSettings=true -dPreserveSeparation=true -dPrinted=false
-dProcessColorModel=/DeviceRGB -dSAFER -dSubsetFonts=true -dTransferFunctionInfo=/Preserve
-dUCRandBGInfo=/Remove
```

Clop's code comments on two of these:
- `/RGB` (DeviceRGB), **not** `/sRGB`: "Ghostscript's ICC/sRGB conversion silently drops isolated
  transparency-group form XObjects". It must come **after** `-dPDFSETTINGS=/screen` (which re-forces
  sRGB), hence it is repeated in `outArgs`. This is the option that kept the user's paper's Fig. 5.
- `TransferFunctionInfo=/Preserve`, **not** `/Apply`: `/Apply` erased masked images (Canva QR codes).

## resolutionArgs(dpi) — Clop clamps dpi; tests used 150

```
-dColorImageDownsampleThreshold=1.0 -dColorImageDownsampleType=/Bicubic -dColorImageResolution=<dpi>
-dGrayImageDownsampleThreshold=1.0 -dGrayImageDownsampleType=/Bicubic -dGrayImageResolution=<dpi>
-dMonoImageDownsampleThreshold=1.0 -dMonoImageDownsampleType=/Bicubic -dMonoImageResolution=<max(dpi,300)>
```

## lossyArgs(downsample: true)

```
-dAutoFilterColorImages=false -dAutoFilterGrayImages=false -dAutoFilterMonoImages=true
-dColorImageFilter=/DCTEncode -dDownsampleColorImages=true -dDownsampleGrayImages=true
-dDownsampleMonoImages=true -dGrayImageFilter=/DCTEncode -dPassThroughJPEGImages=false
-dPassThroughJPXImages=false -dShowAcroForm=false
```

## outArgs

```
-dColorConversionStrategy=/RGB -sDEVICE=pdfwrite -sFONTPATH=<Clop's font path> -o <output>
```
(`-sFONTPATH` was omitted in tests.)

## qFactorArgs — only when dpi <= 100 (not used at 150)

QFactor 1.3 (≤48 dpi), 1.0 (≤72), 0.76 (≤100) via `-c "<< /ColorImageDict … /GrayImageDict … >> setdistillerparams" -f`.

## GS_PRE_ARGS

```
-c "<< /ColorImageDict << /QFactor 0.68 /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >> >> setdistillerparams
    << /ColorACSImageDict << /QFactor 0.68 /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >> >> setdistillerparams
    << /GrayImageDict << /QFactor 0.68 /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >> >> setdistillerparams
    << /GrayACSImageDict << /QFactor 0.68 /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >> >> setdistillerparams
    << /AlwaysEmbed [ ] >> setdistillerparams
    << /NeverEmbed [/Courier /Courier-Bold /Courier-Oblique /Courier-BoldOblique /Helvetica /Helvetica-Bold
       /Helvetica-Oblique /Helvetica-BoldOblique /Times-Roman /Times-Bold /Times-Italic /Times-BoldItalic
       /Symbol /ZapfDingbats /Arial] >> setdistillerparams" -f
-c "/originalpdfmark { //pdfmark } bind def /pdfmark { { { counttomark pop } stopped { /pdfmark errordict
    /unmatchedmark get exec stop } if dup type /nametype ne { /pdfmark errordict /typecheck get exec stop } if
    dup /DOCINFO eq { (Skipping DOCINFO pdfmark\n) print cleartomark exit } if originalpdfmark exit } loop } def" -f
```
(Each `-c` string is a single line in the real command.)

## GS_POST_ARGS

```
-c "/pdfmark { originalpdfmark } bind def" -f
-c "[ /Producer () /ModDate () /CreationDate () /DOCINFO pdfmark" -f
```

So Clop blanks Producer and dates but **keeps Author, Title, Subject, Keywords** (verified on TNG.pdf).

## Other Clop PDF behaviour (for reference)

- PDFs over 150 pages are split into page chunks run in parallel, then merged.
- Encrypted PDFs are refused. Success = exit status 0 and the result opens with > 0 pages. No content check.
- Clop's "same folder" name template for PDFs is `%f-optimised` (current setting).

## Adaptive DPI (Clop's default; the user's `pdfDPI = 0`)

Code: `notes/clop-adaptive-dpi.swift` (extracted, runnable). Stops: 300, 250, 200, 150, 100, 72, 48.

1. For every page, look at the images placed **directly** on the page (page-level `XObject`s with
   `Subtype /Image`; images nested inside form XObjects are not seen).
2. Give each image a DPI as if it covered the whole page: `pixels wide / page width in inches`
   (averaged with the height). A sharp small figure therefore counts as a low DPI.
3. Drop unusually low values (below Q1 − 1.5 × IQR, only when there are ≥ 4 images).
4. Put each image in the highest stop ≤ its DPI; walk the stops from 300 down and pick the **first stop
   where more than 3 images sit at or above it**. No images, or no stop qualifies → 300.
5. 300 means **no downsampling**: Clop then runs a lossless pass (JPEGs passed through untouched) —
   only structure, fonts and streams get smaller.
6. ≤ 100 dpi also lowers JPEG quality (QFactor 0.76 at 100, 1.0 at 72, 1.3 at 48).
7. "Aggressive" re-optimisation (a button on Clop's result card) uses one stop lower.

On the user's files (2026-10-10, Clop recipe, render check passed for all):

| PDF | Images seen | Chosen | Clop adaptive | Fixed 150 dpi |
|---|---|---|---|---|
| paper (LaTeX/xdvipdfmx) | 0 (figures sit inside form XObjects) | 300 → lossless | 23.30 → 17.37 MB (−25 %) | 2.21 MB (−91 %) |
| tng | 29 (1 at 300+, 18 at 150, 6 at 100) | 150 | same as fixed 150 (−92 %) | 1.08 MB (−92 %) |
| thesis | 87 (4 at 150, 39 at 100, …) | 150 | same as fixed 150 (−52 %) | 3.66 MB (−52 %) |
| manual | 95 (max 118 dpi) | 100 | 3.93 → 1.37 MB (−65 %) | 2.07 MB (−47 %) |
