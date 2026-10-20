// PDF compression (PLAN.md §5.3, job J06): a faithful port of Clop's method — the adaptive
// resolution choice (notes/clop-adaptive-dpi.swift, GPL-3.0, exactly) and Clop's FULL
// Ghostscript recipe (notes/clop-ghostscript-recipe.md) — run on a work copy under
// <cache>/work/<UUID>/, the result published like a PNG copy into the PDF output folder
// (Settings.pdfOutput, read when the file is processed). Everything runs on its OWN serial
// queue ("com.lez.litdoc.pdf"), so a long Ghostscript run never holds up screenshots or PNG
// drops (§5.3 step 7). The original is never modified and gets no marker; a symlink is
// refused (§5.1 safety rules: O_NOFOLLOW, regular file, exclusive work file). Encrypted
// PDFs are refused with PDFKit before gs runs. Ghostscript and the render check each get a
// deadline (--gs-timeout, default 10 min); a timed-out gs is terminated and reaped exactly
// as PNGOptimizer does, and only its file fails — the queue carries on.
// Known-bad reproduction for tests: --debug-pdf-recipe ebook15 replaces Clop's recipe with
// the research's documented figure-dropping variant (notes/pdf-research.md failure #2:
// /ebook + PDF 1.5 + LeaveColorUnchanged — plain /ebook with its default sRGB handling was
// re-measured 2026-10-14 and does NOT drop the paper's figures, worst page 0.9 %).
// Logging (§5.3, grep-able like the PNG lines):
//   "source <original>"                                       before the result line (drops)
//   "compressed <copy> <before> -> <after> bytes (-NN%) dpi=<n>" + every warning category
//   that applies, combined (J14, audit C04): "warning pages=9, 33", "warning unchecked
//   pages=2", "warning (render check timed out after N s)", "warning (gs reported an error)"
//   "already optimal <original> [pdf]"                        not smaller → NO copy
//   "error <original>: <message>"                             any failure

import Foundation
import PDFKit

final class PDFCompressor {
    // The running card's stages (§5.3 step 7: the card appears at once with the ring).
    enum Stage {
        case analysing   // PDFKit open, encryption check, adaptive DPI scan
        case runningGS
        case checking    // the render check
        case writing
    }

    enum Outcome {
        case compressed(before: Int, after: Int, dpi: Int, output: String, warning: String?)
        case alreadyOptimal(original: String, size: Int, dpi: Int)
        case alreadyOptimalCopy(before: Int, output: String, dpi: Int)   // J19 (§5.5,
                                    // DECISIONS #38b): a RECEIVED pdf that cannot be made
                                    // smaller is published UNCHANGED — a dragged page has no
                                    // original on disk, so the card/clipboard must point at
                                    // a real file in the output folder
        case failed(String)
    }

    // Clop's DPI machinery, verbatim from notes/clop-adaptive-dpi.swift.
    static let noDownsampleDPI = 300
    static let dpiStops: [Int] = [300, 250, 200, 150, 100, 72, 48]

    private let config: Config
    private let pdfOutput: () -> String   // the PDF output folder, read when a file is
                                          // processed, so a Settings change applies at once
                                          // (the app passes Settings.pdfOutput; the one-shot
                                          // passes the --pdf-dir/--optimized-dir fallback)
    private let queue = DispatchQueue(label: "com.lez.litdoc.pdf")   // serial, PNG-independent

    // Job J06: set by the app delegate — one event per result line, delivered on the main
    // thread (cards are main-thread only); nil (one-shot --compress-pdf) means no UI.
    var onResult: ((ResultEvent) -> Void)?
    // Stage transitions for the running card, also on the main thread; `pages` is the
    // document's page count once known (0 before) so the ring's estimate can scale by it.
    var onStage: ((String, Stage, Int) -> Void)?

    // J06 r2 (§5.6/§5.7): the "Copy results to the clipboard" switch, read when a result
    // is ready — the published copy then goes on the clipboard as a file item (§5.7).
    var clipboardEnabled: () -> Bool = { true }

    init(config: Config, pdfOutput: @escaping () -> String) {
        self.config = config
        self.pdfOutput = pdfOutput
    }

    private func emit(_ event: ResultEvent) {
        guard onResult != nil else { return }
        DispatchQueue.main.async { [weak self, event] in self?.onResult?(event) }
    }

    private func emitStage(_ path: String, _ stage: Stage, pages: Int) {
        guard onStage != nil else { return }
        DispatchQueue.main.async { [weak self, path, stage, pages] in
            self?.onStage?(path, stage, pages)
        }
    }

    // Drop-zone entry: enqueues on the PDF queue. The completion fires once the file is
    // fully done — any outcome, including errors. batch (J15, §5.7): a member of a
    // multi-file drop never writes the clipboard itself — the drop's DropBatch makes ONE
    // write with all results when the last member finishes; the member's published copy
    // (if any) is reported through the completion. received (J19): the file came from a
    // promise/raw-data drop, not from disk — "Already optimal" then PUBLISHES the unchanged
    // bytes as a copy instead of pointing the card at a file that is about to be deleted.
    func compress(path: String, forDrop: Bool, batch: Bool = false, received: Bool = false,
                  completion: @escaping (Outcome) -> Void) {
        queue.async {
            completion(self.run(sourcePath: path, forDrop: forDrop, batch: batch, received: received))
        }
    }

    // One-shot entry (--compress-pdf): synchronous, no UI.
    func compressSync(path: String) -> Outcome {
        queue.sync { run(sourcePath: path, forDrop: false, batch: false, received: false) }
    }

    // MARK: - the pipeline (§5.3)

    private func run(sourcePath: String, forDrop: Bool, batch: Bool, received: Bool) -> Outcome {
        // A missing or non-executable gs is an error for this file only (PLAN.md §4).
        let gs = URL(fileURLWithPath: config.toolsDir).appendingPathComponent("gs")
        guard FileManager.default.isExecutableFile(atPath: gs.path) else {
            return fail(sourcePath, "tool not found or not executable: \(gs.path)")
        }

        // (§5.1 safety rules) The source must be a REGULAR FILE, opened WITHOUT following
        // symlinks; its bytes are copied into a brand-new exclusive work file, so gs can
        // never reach the original, which is never modified and gets no marker.
        // J13 (audit B05): O_NONBLOCK — a FIFO named .pdf must fail at the fstat below
        // instead of hanging in the open (the flag is cleared again before reading).
        let fd = open(sourcePath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            let reason = errno == ELOOP
                ? "not a regular file (symbolic link)"
                : "cannot read file (\(String(cString: strerror(errno))))"
            return fail(sourcePath, reason)
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            return fail(sourcePath, "cannot read file (\(String(cString: strerror(errno))))")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            let kind = PNGOptimizer.fileKindName(st.st_mode)
            return fail(sourcePath, "not a regular file (\(kind))")
        }
        PNGOptimizer.clearNonBlocking(fd: fd)
        guard let sourceData = PNGOptimizer.readAll(fd: fd), !sourceData.isEmpty else {
            return fail(sourcePath, "cannot read file")
        }
        let before = sourceData.count

        // 1. Work copy under <cache>/work/<UUID>/ — gs only ever touches files in there.
        let fm = FileManager.default
        let workDir = URL(fileURLWithPath: config.cacheDir)
            .appendingPathComponent("work/\(UUID().uuidString)")
        defer { try? fm.removeItem(at: workDir) }
        do {
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
            let inURL = workDir.appendingPathComponent("in.pdf")
            if let reason = PNGOptimizer.writeNewFile(at: inURL.path, data: sourceData, mode: 0o600) {
                return fail(sourcePath, "cannot write work file \(inURL.path): \(reason)")
            }

            // 2. PDFKit BEFORE gs (§5.3 step 1): refuse encrypted PDFs outright; a document
            //    PDFKit cannot open at all is refused too (the render check relies on it).
            emitStage(sourcePath, .analysing, pages: 0)
            guard let document = PDFDocument(url: inURL) else {
                return fail(sourcePath, "cannot read PDF (not a readable PDF)")
            }
            if document.isEncrypted {
                return fail(sourcePath, "encrypted PDF — not compressed")
            }
            let pages = document.pageCount

            // 3. Clop's adaptive resolution choice (notes/clop-adaptive-dpi.swift, exactly).
            //    300 → the lossless pass: no downsampling, JPEGs passed through untouched.
            let dpi = PDFCompressor.chooseDPI(at: inURL.path)
            emitStage(sourcePath, .runningGS, pages: pages)

            // 4. Ghostscript, Clop's full recipe (never -q, stderr captured and bounded).
            let outURL = workDir.appendingPathComponent("out.pdf")
            let gsRun = runGS(gs, input: inURL.path, output: outURL.path, dpi: dpi)
            if gsRun.timedOut {
                return fail(sourcePath, "gs timed out after \(PNGOptimizer.secondsText(config.gsTimeout)) s")
            }
            guard gsRun.code == 0 else {
                return fail(sourcePath, "gs exited \(gsRun.code)\(detail(gsRun.stderr))")
            }
            guard fm.fileExists(atPath: outURL.path),
                  let gsSize = (try? fm.attributesOfItem(atPath: outURL.path))?[.size] as? Int,
                  gsSize > 0 else {
                return fail(sourcePath, "gs wrote no output")
            }
            // Metadata (§5.2 "Like Clop"): the recipe's DOCINFO pdfmark blanks
            // CreationDate/ModDate and keeps Author/Title/Subject/Keywords (verified on
            // the test PDFs). gs ≥10.08 additionally hard-stamps its own /Producer into the
            // Info dict at close — nothing reachable through PostScript prevents it
            // (re-measured 2026-10-14; even Clop's own current output — today's TNG.pdf,
            // written by Clop's bundled gs 10.09 — carries that stamp), so the copy's
            // Producer reads "GPL Ghostscript <version>", exactly like Clop's real output.
            guard let result = fm.contents(atPath: outURL.path), !result.isEmpty else {
                return fail(sourcePath, "cannot read compressed work file")
            }

            // 5. Not smaller → NO copy, "Already optimal", the card's file is the original
            //    (§5.3 step 4). The render check never runs in that case. J19: a RECEIVED
            //    pdf (a dragged Preview page — no original on disk) is published UNCHANGED
            //    instead, so the card and the clipboard name a real file in the output
            //    folder (DECISIONS #38b); a dropped file keeps today's behaviour.
            guard result.count < before else {
                if received {
                    emitStage(sourcePath, .writing, pages: pages)
                    return finishUnchanged(sourcePath: sourcePath, batch: batch, dpi: dpi,
                                           before: before, result: sourceData)
                }
                Log.write("already optimal \(sourcePath) [pdf]")
                emit(ResultEvent(kind: .pdf, path: sourcePath, status: "Already optimal",
                                 source: forDrop ? sourcePath : nil, original: nil, warning: nil))
                return .alreadyOptimal(original: sourcePath, size: before, dpi: dpi)
            }

            // 6. The render check (§5.3 step 5) — J13 (audit B04): every page, 10 % ink
            //    threshold, in a KILLABLE CHILD (LitDoc --render-check …) bounded by
            //    --gs-timeout: opening, drawing and scanning are all covered, and a page
            //    stuck mid-draw is actually interrupted. A timeout no longer fails the
            //    file: the copy is published WITH a "not checked" warning (losing a good
            //    compression would be worse); pages that cannot be rendered are reported
            //    as unchecked (warned), never silently counted clean.
            emitStage(sourcePath, .checking, pages: pages)
            var warningPages: [Int] = []
            var uncheckedPages: [Int] = []
            var renderTimedOut = false
            var gsError = false
            switch runRenderCheck(original: inURL.path, candidate: outURL.path) {
            case .timedOut:
                renderTimedOut = true
                Log.write("render check timed out after "
                          + "\(PNGOptimizer.secondsText(config.gsTimeout)) s; publishing unchecked")
            case .unreadableCandidate:
                return fail(sourcePath, "gs output is not a readable PDF")
            case .report(let report):
                warningPages = report.flaggedPages
                uncheckedPages = report.uncheckedPages
            }
            if warningPages.isEmpty, PDFCompressor.stderrReportsError(gsRun.stderr) {
                // gs exit 0 but its stderr says something went wrong (the known-bad runs
                // print "recoverable image error"): warn without page numbers — check it all.
                gsError = true
                Log.write("gs reported an error (exit 0): \(oneLine(gsRun.stderr))")
            }

            // 7. Publish the copy exactly like a PNG copy (§5.3 step 7): hidden temp in the
            //    destination, marker xattr on it, exclusive rename, nothing on failure.
            emitStage(sourcePath, .writing, pages: pages)
            return finish(sourcePath: sourcePath, forDrop: forDrop, batch: batch, dpi: dpi, before: before,
                          result: result, outputDir: pdfOutput(),
                          warningPages: warningPages, uncheckedPages: uncheckedPages,
                          renderTimedOut: renderTimedOut, gsError: gsError)
        } catch {
            return fail(sourcePath, "\(error)")
        }
    }

    // Steps 7–8 shared by every outcome: publish, log, card event. J13 (audit B04): a
    // render-check timeout publishes WITH a warning, and unchecked pages are named.
    private func finish(sourcePath: String, forDrop: Bool, batch: Bool, dpi: Int, before: Int, result: Data,
                        outputDir: String, warningPages: [Int], uncheckedPages: [Int],
                        renderTimedOut: Bool, gsError: Bool) -> Outcome {
        let written = PNGOptimizer.writeCopy(source: sourcePath, dir: outputDir, data: result,
                                             ext: "pdf")
        guard let target = written.target else {
            return fail(sourcePath, written.error ?? "cannot write copy")
        }
        if forDrop { Log.write("source \(sourcePath)") }
        var line = "compressed \(target) \(before) -> \(result.count) bytes "
            + "(\(PDFCompressor.percent(before, result.count))) dpi=\(dpi)"
        let pageList = { (pages: [Int]) in pages.map(String.init).joined(separator: ", ") }
        // J14 (audit C04): the categories are COMBINED, never chosen between — a document
        // can lose ink on some pages and have others that were never checked (and gs can
        // report an error on top); one `else if` used to hide everything but the first.
        // The log line keeps its single-category spellings ("warning pages=1",
        // "warning unchecked pages=2", …) and composes them after ONE "warning" keyword;
        // the card/one-shot warning carries the same lists in prose, joined with "; ".
        var lineParts: [String] = []
        var warningParts: [String] = []
        if !warningPages.isEmpty {
            lineParts.append("pages=\(pageList(warningPages))")
            warningParts.append("Check pages \(pageList(warningPages))")
        }
        if !uncheckedPages.isEmpty {
            lineParts.append("unchecked pages=\(pageList(uncheckedPages))")
            warningParts.append("not checked: pages \(pageList(uncheckedPages))")
        }
        if renderTimedOut {
            lineParts.append("(render check timed out after "
                + "\(PNGOptimizer.secondsText(config.gsTimeout)) s)")
            warningParts.append("not checked — render check timed out after "
                + "\(PNGOptimizer.secondsText(config.gsTimeout)) s")
        }
        if gsError {
            lineParts.append("(gs reported an error)")
            warningParts.append("Check the whole document (gs reported an error)")
        }
        var warning: String?
        if !lineParts.isEmpty {
            line += " warning " + lineParts.joined(separator: " ")
            warning = warningParts.joined(separator: "; ")
        }
        Log.write(line)
        let status = PDFCompressor.statusLine(before: before, after: result.count)
            + "\n\(PDFCompressor.percentText(before, result.count)) · \(dpi) dpi"
        emit(ResultEvent(kind: .pdf, path: target, status: status,
                         source: forDrop ? sourcePath : nil, original: nil, warning: warning))
        // §5.7 (user 2026-10-14: "Yes, like PNGs"): the published copy goes on the
        // clipboard as a FILE item (URL + path + marker, no PDF data) — only after the
        // publish (the marker was set on the temp before the exclusive rename), only for
        // drops (the one-shot has no pasteboard side effects) and only with the switch on.
        // J15 (§5.7): a multi-file drop's member NEVER writes here — its DropBatch writes
        // every result of the batch together once the last member has finished.
        if forDrop, !batch, clipboardEnabled() {
            let name = config.pasteboardName
            DispatchQueue.main.async {
                if !PNGOptimizer.Pasteboard.writeFileItem(path: target, name: name) {
                    Log.write("error \(target): pasteboard write failed")
                }
            }
        }
        return .compressed(before: before, after: result.count, dpi: dpi, output: target,
                           warning: warning)
    }

    // J19 (§5.5, DECISIONS #38b): a RECEIVED pdf that cannot be made smaller is published
    // UNCHANGED — exactly like a PNG's "Already optimal" copy: hidden temp in the output
    // folder, marker xattr, exclusive rename; the card's file and the clipboard item are
    // that copy. The received work file is deleted by the drop zone afterwards, so
    // pointing anywhere else would name a file that stops existing.
    private func finishUnchanged(sourcePath: String, batch: Bool, dpi: Int, before: Int,
                                 result: Data) -> Outcome {
        let written = PNGOptimizer.writeCopy(source: sourcePath, dir: pdfOutput(), data: result,
                                             ext: "pdf")
        guard let target = written.target else {
            return fail(sourcePath, written.error ?? "cannot write copy")
        }
        Log.write("source \(sourcePath)")
        Log.write("already optimal \(target) [pdf]")
        emit(ResultEvent(kind: .pdf, path: target, status: "Already optimal",
                         source: sourcePath, original: nil, warning: nil))
        // §5.7: the published copy goes on the clipboard as a FILE item, only for single
        // drops (a batch member's DropBatch writes it with all results) and only with the
        // switch on.
        if !batch, clipboardEnabled() {
            let name = config.pasteboardName
            DispatchQueue.main.async {
                if !PNGOptimizer.Pasteboard.writeFileItem(path: target, name: name) {
                    Log.write("error \(target): pasteboard write failed")
                }
            }
        }
        return .alreadyOptimalCopy(before: before, output: target, dpi: dpi)
    }

    private func fail(_ path: String, _ message: String) -> Outcome {
        Log.write("error \(path): \(message)")
        emit(ResultEvent(kind: .error, path: path, status: message, source: nil, original: nil,
                         warning: nil))
        return .failed(message)
    }

    // MARK: - Clop's adaptive DPI (notes/clop-adaptive-dpi.swift, ported verbatim)

    private struct ImageDimensions {
        let widthPx: Int
        let heightPx: Int
        let pageWidthIn: Double
        let pageHeightIn: Double

        var dpi: Double {
            let wide = Double(widthPx) / pageWidthIn
            let high = Double(heightPx) / pageHeightIn
            return (wide + high) / 2
        }
    }

    // For every page, the images placed DIRECTLY on it (page-level XObjects with
    // Subtype /Image; images nested inside form XObjects are not seen), each given a DPI as
    // if it covered the whole page.
    private static func collectImageDimensions(at path: String) -> [ImageDimensions] {
        guard let document = CGPDFDocument(URL(fileURLWithPath: path) as CFURL),
              document.numberOfPages > 0 else { return [] }
        var images: [ImageDimensions] = []
        var pageWidthIn = 0.0
        var pageHeightIn = 0.0
        for pageNumber in 1...document.numberOfPages {
            guard let page = document.page(at: pageNumber) else { continue }
            let mediaBox = page.getBoxRect(.mediaBox)
            guard mediaBox.width > 0, mediaBox.height > 0 else { continue }
            pageWidthIn = Double(mediaBox.width) / 72.0
            pageHeightIn = Double(mediaBox.height) / 72.0
            guard let pageDict = page.dictionary else { continue }
            var resourcesDict: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(pageDict, "Resources", &resourcesDict),
                  let resourcesDict else { continue }
            var xobjectDict: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(resourcesDict, "XObject", &xobjectDict),
                  let xobjectDict else { continue }
            CGPDFDictionaryApplyBlock(xobjectDict, { _, object, _ in
                var stream: CGPDFStreamRef?
                guard CGPDFObjectGetValue(object, .stream, &stream),
                      let stream,
                      let streamDict = CGPDFStreamGetDictionary(stream) else { return true }
                var subtypeName: UnsafePointer<CChar>?
                guard CGPDFDictionaryGetName(streamDict, "Subtype", &subtypeName),
                      let subtypeName,
                      String(cString: subtypeName) == "Image" else { return true }
                var widthInt: CGPDFInteger = 0
                var heightInt: CGPDFInteger = 0
                guard CGPDFDictionaryGetInteger(streamDict, "Width", &widthInt),
                      CGPDFDictionaryGetInteger(streamDict, "Height", &heightInt) else { return true }
                images.append(ImageDimensions(widthPx: Int(widthInt), heightPx: Int(heightInt),
                                              pageWidthIn: pageWidthIn, pageHeightIn: pageHeightIn))
                return true
            }, nil)
        }
        return images
    }

    /// Lower Tukey fence: drops abnormally low DPI values that come from small partial-page
    /// images mis-counted as low-DPI by the full-page heuristic (only with ≥ 4 images).
    private static func dropLowDPIOutliers(_ values: [Double]) -> [Double] {
        guard values.count >= 4 else { return values }
        let sorted = values.sorted()
        func percentile(_ p: Double) -> Double {
            let index = max(0, min(Double(sorted.count - 1), Double(sorted.count - 1) * p))
            let low = Int(index.rounded(.down))
            let high = Int(index.rounded(.up))
            let fraction = index - Double(low)
            return sorted[low] * (1 - fraction) + sorted[high] * fraction
        }
        let q1 = percentile(0.25)
        let q3 = percentile(0.75)
        let fence = q1 - 1.5 * (q3 - q1)
        return values.filter { $0 >= fence }
    }

    private static let minImagesAtStop = 3

    /// The highest stop (300…48) where the cumulative count of images at or above it
    /// exceeds 3; 300 (the lossless pass) when the PDF has no countable images or no stop
    /// qualifies — Clop's `pdfDPI = 0` adaptive choice, cap 300.
    static func chooseDPI(at path: String) -> Int {
        let images = PDFCompressor.collectImageDimensions(at: path)
        guard !images.isEmpty else { return PDFCompressor.noDownsampleDPI }
        let dpis = PDFCompressor.dropLowDPIOutliers(images.map(\.dpi))
        guard !dpis.isEmpty else { return PDFCompressor.noDownsampleDPI }
        let stops = PDFCompressor.dpiStops
        var frequency: [Int: Int] = [:]
        for dpi in dpis {
            guard let bucket = stops.first(where: { Double($0) <= dpi }) else { continue }
            frequency[bucket, default: 0] += 1
        }
        var imagesAtOrAboveStop = 0
        for stop in stops {
            imagesAtOrAboveStop += frequency[stop] ?? 0
            if imagesAtOrAboveStop > PDFCompressor.minImagesAtStop {
                return stop
            }
        }
        return PDFCompressor.noDownsampleDPI
    }

    // MARK: - Clop's Ghostscript recipe (notes/clop-ghostscript-recipe.md)

    // gs is built as: BASE + resolution(dpi) + lossy(downsample) + out + qFactor(≤100)
    // + PRE + [input] + POST. Never a bare -dPDFSETTINGS preset on its own, never -q.
    private func gsArguments(input: String, output: String, dpi: Int) -> [String] {
        if config.debugPdfRecipe == "ebook15" {
            // Tests only (--debug-pdf-recipe ebook15): the research's known-bad variant —
            // /ebook at PDF 1.5 with the colour left unchanged drops the paper's figures
            // (pages 9 and 33) with exit 0, so the warning path runs end to end.
            return ["-dPDFSETTINGS=/ebook", "-dCompatibilityLevel=1.5",
                    "-sColorConversionStrategy=LeaveColorUnchanged",
                    "-sDEVICE=pdfwrite", "-o", output, input]
        }
        var arguments = PDFCompressor.gsBaseArgs
        arguments += PDFCompressor.resolutionArgs(dpi)
        arguments += PDFCompressor.lossyArgs(downsample: dpi < PDFCompressor.noDownsampleDPI)
        arguments += PDFCompressor.outArgs(output)
        if dpi <= 100 { arguments += PDFCompressor.qFactorArgs(dpi) }
        arguments += PDFCompressor.gsPreArgs
        arguments.append(input)
        arguments += PDFCompressor.gsPostArgs
        return arguments
    }

    // /RGB (DeviceRGB), NOT /sRGB ("Ghostscript's ICC/sRGB conversion silently drops
    // isolated transparency-group form XObjects" — the option that kept the paper's Fig. 5);
    // repeated in outArgs AFTER -dPDFSETTINGS=/screen, which re-forces sRGB.
    // TransferFunctionInfo=/Preserve, not /Apply ("/Apply erased masked images").
    private static let gsBaseArgs: [String] = [
        "-dALLOWPSTRANSPARENCY", "-dAutoRotatePages=/None", "-dBATCH",
        "-dCannotEmbedFontPolicy=/Warning", "-dColorConversionStrategy=/RGB",
        "-dCompatibilityLevel=1.6", "-dCompressFonts=true", "-dCompressPages=true",
        "-dCompressStreams=true", "-dConvertCMYKImagesToRGB=true",
        "-dConvertImagesToIndexed=false", "-dCreateJobTicket=false",
        "-dDetectDuplicateImages=true", "-dDoThumbnails=false", "-dEmbedAllFonts=true",
        "-dEncodeColorImages=true", "-dEncodeGrayImages=true", "-dEncodeMonoImages=true",
        "-dFastWebView=false", "-dGrayDetection=true", "-dHaveTransparency=true",
        "-dLZWEncodePages=true", "-dMaxBitmap=0", "-dMonoImageFilter=/CCITTFaxEncode",
        "-dNOPAUSE", "-dNOPROMPT", "-dOptimize=true", "-dParseDSCComments=false",
        "-dParseDSCCommentsForDocInfo=false", "-dPDFNOCIDFALLBACK", "-dPDFSETTINGS=/screen",
        "-dPreserveAnnots=true", "-dPreserveCopyPage=false", "-dPreserveDeviceN=true",
        "-dPreserveEPSInfo=false", "-dPreserveHalftoneInfo=false", "-dPreserveOPIComments=false",
        "-dPreserveOverprintSettings=true", "-dPreserveSeparation=true", "-dPrinted=false",
        "-dProcessColorModel=/DeviceRGB", "-dSAFER", "-dSubsetFonts=true",
        "-dTransferFunctionInfo=/Preserve", "-dUCRandBGInfo=/Remove",
    ]

    private static func resolutionArgs(_ dpi: Int) -> [String] {
        let mono = max(dpi, 300)
        return [
            "-dColorImageDownsampleThreshold=1.0", "-dColorImageDownsampleType=/Bicubic",
            "-dColorImageResolution=\(dpi)",
            "-dGrayImageDownsampleThreshold=1.0", "-dGrayImageDownsampleType=/Bicubic",
            "-dGrayImageResolution=\(dpi)",
            "-dMonoImageDownsampleThreshold=1.0", "-dMonoImageDownsampleType=/Bicubic",
            "-dMonoImageResolution=\(mono)",
        ]
    }

    // downsample: true — Clop's lossy pass. false — the 300-dpi LOSSLESS pass: no
    // downsampling, JPEG/JPX images passed through untouched, AutoFilter on; only
    // structure, fonts and streams get smaller (notes/clop-adaptive-dpi.swift §5).
    private static func lossyArgs(downsample: Bool) -> [String] {
        downsample
            ? [
                "-dAutoFilterColorImages=false", "-dAutoFilterGrayImages=false",
                "-dAutoFilterMonoImages=true", "-dColorImageFilter=/DCTEncode",
                "-dDownsampleColorImages=true", "-dDownsampleGrayImages=true",
                "-dDownsampleMonoImages=true", "-dGrayImageFilter=/DCTEncode",
                "-dPassThroughJPEGImages=false", "-dPassThroughJPXImages=false",
                "-dShowAcroForm=false",
            ]
            : [
                "-dAutoFilterColorImages=true", "-dAutoFilterGrayImages=true",
                "-dAutoFilterMonoImages=true",
                "-dDownsampleColorImages=false", "-dDownsampleGrayImages=false",
                "-dDownsampleMonoImages=false",
                "-dPassThroughJPEGImages=true", "-dPassThroughJPXImages=true",
                "-dShowAcroForm=false",
            ]
    }

    private static func outArgs(_ output: String) -> [String] {
        ["-dColorConversionStrategy=/RGB", "-sDEVICE=pdfwrite", "-o", output]
    }

    // Only at dpi ≤ 100: 1.3 (≤48), 1.0 (≤72), 0.76 (≤100) — lower JPEG quality on top.
    private static func qFactorArgs(_ dpi: Int) -> [String] {
        let factor = dpi <= 48 ? "1.3" : (dpi <= 72 ? "1.0" : "0.76")
        let dict = "<< /QFactor \(factor) /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >>"
        return ["-c", "<< /ColorImageDict \(dict) >> setdistillerparams"
                    + " << /GrayImageDict \(dict) >> setdistillerparams", "-f"]
    }

    // Clop's QFactor-0.68 default distiller params, its font embedding lists, and the
    // pdfmark override that swallows every DOCINFO pdfmark while the file is processed
    // ("Skipping DOCINFO pdfmark") so gs's own Producer/dates never land (each -c string
    // is one single line in the real command).
    private static let gsPreArgs: [String] = [
        "-c",
        "<< /ColorImageDict << /QFactor 0.68 /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >> >> setdistillerparams "
            + "<< /ColorACSImageDict << /QFactor 0.68 /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >> >> setdistillerparams "
            + "<< /GrayImageDict << /QFactor 0.68 /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >> >> setdistillerparams "
            + "<< /GrayACSImageDict << /QFactor 0.68 /Blend 1 /HSamples [2 1 1 2] /VSamples [2 1 1 2] >> >> setdistillerparams "
            + "<< /AlwaysEmbed [ ] >> setdistillerparams "
            + "<< /NeverEmbed [/Courier /Courier-Bold /Courier-Oblique /Courier-BoldOblique /Helvetica /Helvetica-Bold /Helvetica-Oblique /Helvetica-BoldOblique /Times-Roman /Times-Bold /Times-Italic /Times-BoldItalic /Symbol /ZapfDingbats /Arial] >> setdistillerparams",
        "-f",
        "-c",
        "/originalpdfmark { //pdfmark } bind def /pdfmark { { { counttomark pop } stopped "
            + "{ /pdfmark errordict /unmatchedmark get exec stop } if "
            + "dup type /nametype ne { /pdfmark errordict /typecheck get exec stop } if "
            + "dup /DOCINFO eq { (Skipping DOCINFO pdfmark\\n) print cleartomark exit } if "
            + "originalpdfmark exit } loop } def",
        "-f",
    ]

    // The real pdfmark back, then blank Producer/ModDate/CreationDate — Author, Title,
    // Subject and Keywords are never touched, so they are kept.
    private static let gsPostArgs: [String] = [
        "-c", "/pdfmark { originalpdfmark } bind def", "-f",
        "-c", "[ /Producer () /ModDate () /CreationDate () /DOCINFO pdfmark", "-f",
    ]

    // MARK: - running gs and the render check (the SAME bounded-runner discipline:
    // deadline, SIGTERM → SIGKILL after 2 s, reaped, drained/bounded output)

    private struct GSRun {
        let code: Int32
        let stderr: String
        let timedOut: Bool
    }

    private static let stderrLimit = 16 * 1024

    // One bounded child: `tool arguments…`, killed after `timeout` seconds. stderr is
    // captured up to stderrLimit and drained past it (a chatty child must neither block
    // on a full pipe nor grow the error card); stdout is captured the same way for the
    // render-check child (its machine-readable line) and drained for gs (which prints
    // its page progress on stderr only anyway).
    private struct BoundedRun {
        let code: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
        let elapsed: TimeInterval
    }

    private func runBounded(_ tool: URL, _ arguments: [String], timeout: Double) -> BoundedRun {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let stderrPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = stdoutPipe
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return BoundedRun(code: -1, stdout: "", stderr: " \(error)", timedOut: false, elapsed: 0)
        }
        // Drain both pipes WHILE the child runs; only the first stderrLimit bytes are kept.
        final class Capture { var data = Data() }
        let errCapture = Capture()
        let outCapture = Capture()
        let drained = DispatchSemaphore(value: 0)
        let drainedOut = DispatchSemaphore(value: 0)
        let errHandle = stderrPipe.fileHandleForReading
        let outHandle = stdoutPipe.fileHandleForReading
        DispatchQueue(label: "com.lez.litdoc.child.stderr").async {
            while true {
                let chunk = errHandle.availableData
                if chunk.isEmpty { break }   // EOF (the child exited or died)
                if errCapture.data.count < PDFCompressor.stderrLimit {
                    errCapture.data.append(chunk.prefix(PDFCompressor.stderrLimit - errCapture.data.count))
                }
            }
            drained.signal()
        }
        DispatchQueue(label: "com.lez.litdoc.child.stdout").async {
            while true {
                let chunk = outHandle.availableData
                if chunk.isEmpty { break }
                if outCapture.data.count < PDFCompressor.stderrLimit {
                    outCapture.data.append(chunk.prefix(PDFCompressor.stderrLimit - outCapture.data.count))
                }
            }
            drainedOut.signal()
        }
        let startedAt = Date()
        var timedOut = false
        if done.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()   // SIGTERM first …
            if done.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)   // … SIGKILL after 2 more seconds
                done.wait()   // SIGKILL cannot be ignored; reaped as soon as it lands
            }
        }
        let elapsed = Date().timeIntervalSince(startedAt)
        drained.wait()   // the pipes hit EOF once the child was gone
        drainedOut.wait()
        // The final elapsed-time check (audit B04): a child that raced its deadline but
        // only signalled completion just after still counts as timed out.
        if !timedOut, elapsed > timeout { timedOut = true }
        return BoundedRun(code: process.terminationStatus,
                          stdout: String(data: outCapture.data, encoding: .utf8) ?? "",
                          stderr: String(data: errCapture.data, encoding: .utf8) ?? "",
                          timedOut: timedOut,
                          elapsed: elapsed)
    }

    private func runGS(_ tool: URL, input: String, output: String, dpi: Int) -> GSRun {
        let run = runBounded(tool, gsArguments(input: input, output: output, dpi: dpi),
                             timeout: config.gsTimeout)
        return GSRun(code: run.code, stderr: run.stderr, timedOut: run.timedOut)
    }

    // The render check as a killable child (audit B04): LitDoc --render-check <in> <out>,
    // its single stdout line parsed back into a Report. Unreadable work files and a child
    // that produced no usable line both count as unreadable; a killed child means the
    // deadline passed mid-check.
    private enum CheckRun {
        case report(RenderCheck.Report)
        case unreadableCandidate
        case timedOut
    }

    private func runRenderCheck(original: String, candidate: String) -> CheckRun {
        // Bundle.main.executableURL is this very binary (absolute); CommandLine.arguments[0]
        // is the fallback when someone runs the executable bare.
        let selfBinary = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let run = runBounded(selfBinary, ["--render-check", original, candidate],
                             timeout: config.gsTimeout)
        if run.timedOut { return .timedOut }
        guard run.code == 0,
              let line = run.stdout.split(separator: "\n").first(where: { $0.hasPrefix("rendercheck") }),
              let outcome = RenderCheck.parseChildLine(String(line)) else {
            return .unreadableCandidate
        }
        switch outcome {
        case .done(let report): return .report(report)
        case .unreadableCandidate: return .unreadableCandidate
        }
    }

    // An exit-0 run whose stderr still mentions an error ("recoverable image error" is how
    // the known-bad runs announce dropped figures) gets the card warning. Validated on the
    // four test PDFs: Clop's recipe prints no such line on any of them; the /ebook
    // known-bad run prints the summary.
    static func stderrReportsError(_ stderr: String) -> Bool {
        stderr.lowercased().contains("error")
    }

    private func oneLine(_ message: String) -> String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n").filter { !$0.isEmpty }.last ?? ""
    }

    private func detail(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : ": \(trimmed)"
    }

    // MARK: - helpers

    // "23.3 → 17.3 MB" on line 1 — the CARD's status is two lines (J06 r2: on a 196 pt
    // card the one-line "23.3 MB → 17.3 MB (−26 %) · 300 dpi" wrapped mid-phrase), with
    // "−26 % · 300 dpi" on line 2; ByteCountFormatter .file style (the unit named once,
    // from the second value), true minus sign (§5.4).
    static func statusLine(before: Int, after: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        func parts(_ count: Int) -> (value: String, unit: String) {
            let pieces = formatter.string(fromByteCount: Int64(count)).split(separator: " ")
            return (String(pieces.first ?? ""), pieces.count > 1 ? String(pieces[1]) : "")
        }
        let afterParts = parts(after)
        return "\(parts(before).value) → \(afterParts.value) \(afterParts.unit)"
    }

    // "−26 %" with the true minus sign, matching the PNG cards.
    static func percentText(_ before: Int, _ after: Int) -> String {
        let percent = before > 0 ? Int((Double(before - after) / Double(before) * 100).rounded()) : 0
        return "−\(percent) %"
    }

    static func percent(_ before: Int, _ after: Int) -> String {
        guard before > 0 else { return "-0%" }
        return "-\(Int((Double(before - after) / Double(before) * 100).rounded()))%"
    }
}
