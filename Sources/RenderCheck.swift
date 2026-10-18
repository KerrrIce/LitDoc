// The PDF render check (PLAN.md §5.3 step 5, job J06): a port of the validated
// notes/pdf-render-check.swift (research 2026-10-10: known-bad outputs lost 22–86 % of a
// page's ink, every good output ≤ 2.5 % — suggested threshold 10 %). Every page of the
// original is rendered against the same page of the compressed candidate at 0.6× of the
// page's media box (~43 dpi) in greyscale; "ink" = pixels darker than 200 that turned
// lighter than 245 (blank) in the candidate. A page that lost more than 10 % of its ink is
// flagged by number; the pages the candidate no longer has at all count as fully lost.
// Ghostscript can silently drop figures with exit 0 (AGENTS.md lesson, notes/pdf-research.md
// failures #1/#2) — this check is what catches it, so it was validated against the known-bad
// /ebook+LeaveColorUnchanged output (paper pages 9 and 33) before being trusted.
// J13 (audit B04): the whole check — opening, drawing, scanning — now runs in a KILLABLE
// CHILD PROCESS (LitDoc --render-check <original> <candidate>, below), started and reaped
// by PDFCompressor through the same run/timeout/SIGTERM→SIGKILL discipline as Ghostscript.
// A page whose deadline passes mid-draw is therefore actually interrupted, and a timed-out
// check publishes the copy WITH a "not checked" warning instead of failing the file; pages
// that cannot be rendered at all are reported as unchecked (warned), never silently clean.
// Also here: the card thumbnail for PDFs — the first page drawn into a small fill-cropped
// bitmap via CGPDFDocument (thread-safe C API), off the main thread.

import CoreGraphics
import Foundation
import PDFKit

enum RenderCheck {
    // The validated metric's constants (notes/pdf-render-check.swift).
    static let renderScale: CGFloat = 0.6     // × media-box points → ~43 dpi
    static let inkDark: UInt8 = 200           // original pixel darker than this = ink
    static let blankLight: UInt8 = 245        // candidate pixel lighter than this = blank
    static let lostInkWarnPercent = 10.0      // PLAN §5.3: warn above 10 % per page

    struct Report {
        let originalPages: Int
        let candidatePages: Int
        let flaggedPages: [Int]     // 1-based page numbers over the threshold (or gone)
        let uncheckedPages: [Int]   // 1-based pages that could not be rendered/drawn (B04)
        let worstPage: Int          // 1-based; 0 when there is no ink on any page
        let worstPercent: Double
    }

    enum Outcome {
        case done(Report)
        case unreadableCandidate   // PDFKit cannot open one of the two documents
    }

    // compare(original:candidate:) — renders every page of both documents. No deadline in
    // here any more: the CHILD that runs this is killed from outside when --gs-timeout
    // passes (a between-pages check could not interrupt a stuck PDFPage.draw — audit B04).
    static func compare(original: String, candidate: String) -> Outcome {
        guard let originalDoc = PDFDocument(url: URL(fileURLWithPath: original)) else {
            // The original was readable when the work copy was made (PDFCompressor checked);
            // reaching here means the work copy vanished mid-run — an error, not a warning.
            return .unreadableCandidate
        }
        guard let candidateDoc = PDFDocument(url: URL(fileURLWithPath: candidate)),
              candidateDoc.pageCount > 0 else {
            return .unreadableCandidate
        }
        var flagged: [Int] = []
        var unchecked: [Int] = []
        var worstPage = 0
        var worstPercent = 0.0
        let compared = min(originalDoc.pageCount, candidateDoc.pageCount)
        for index in 0..<compared {
            guard let originalPage = originalDoc.page(at: index),
                  let candidatePage = candidateDoc.page(at: index) else {
                unchecked.append(index + 1)   // not renderable → never silently clean (B04)
                continue
            }
            let box = originalPage.bounds(for: .mediaBox)
            guard box.width > 0, box.height > 0 else {
                unchecked.append(index + 1)
                continue
            }
            let width = max(1, Int(box.width * RenderCheck.renderScale))
            let height = max(1, Int(box.height * RenderCheck.renderScale))
            guard let before = RenderCheck.grayBitmap(originalPage, width: width, height: height),
                  let after = RenderCheck.grayBitmap(candidatePage, width: width, height: height)
            else {
                unchecked.append(index + 1)   // the bitmap could not be made/drawn
                continue
            }
            var ink = 0
            var lost = 0
            for i in 0..<before.count where before[i] < RenderCheck.inkDark {
                ink += 1
                if after[i] > RenderCheck.blankLight { lost += 1 }
            }
            let percent = ink == 0 ? 0 : Double(lost) * 100 / Double(ink)
            if percent > worstPercent {
                worstPercent = percent
                worstPage = index + 1
            }
            if percent > RenderCheck.lostInkWarnPercent { flagged.append(index + 1) }
        }
        // Pages the candidate no longer has are fully lost — they belong in the warning.
        if candidateDoc.pageCount < originalDoc.pageCount {
            flagged.append(contentsOf: (candidateDoc.pageCount + 1)...originalDoc.pageCount)
        }
        return .done(Report(originalPages: originalDoc.pageCount,
                            candidatePages: candidateDoc.pageCount,
                            flaggedPages: flagged,
                            uncheckedPages: unchecked,
                            worstPage: worstPage,
                            worstPercent: worstPercent))
    }

    // MARK: - the child mode (LitDoc --render-check <original> <candidate>, audit B04)

    // One machine-readable line on stdout, parsed by PDFCompressor in the parent:
    //   rendercheck flagged=<pages|-> unchecked=<pages|-> worstpage=<n> worstpct=<x.x> pages=<o>/<c>
    //   rendercheck unreadable=<original|candidate>
    // "<pages>" is a comma-separated 1-based list, "-" when empty.
    static func childLine(original: String, candidate: String) -> String {
        func list(_ pages: [Int]) -> String {
            pages.isEmpty ? "-" : pages.map(String.init).joined(separator: ",")
        }
        switch RenderCheck.compare(original: original, candidate: candidate) {
        case .done(let report):
            return "rendercheck flagged=\(list(report.flaggedPages))"
                + " unchecked=\(list(report.uncheckedPages))"
                + String(format: " worstpage=%d worstpct=%.1f", report.worstPage, report.worstPercent)
                + " pages=\(report.originalPages)/\(report.candidatePages)"
        case .unreadableCandidate:
            // The candidate is the gs output; an unreadable ORIGINAL means the work copy
            // vanished — the parent treats both as "gs output is not a readable PDF".
            return "rendercheck unreadable=candidate"
        }
    }

    // The parent's parse of the child line: nil when the line is not one of ours.
    static func parseChildLine(_ line: String) -> Outcome? {
        let fields = line.split(separator: " ").map(String.init)
        guard fields.first == "rendercheck" else { return nil }
        func pages(_ key: String) -> [Int] {
            for field in fields {
                guard field.hasPrefix(key + "=") else { continue }
                let value = String(field.dropFirst(key.count + 1))
                return value == "-" ? [] : value.split(separator: ",").compactMap { Int($0) }
            }
            return []
        }
        func number(_ key: String) -> Double {
            for field in fields {
                guard field.hasPrefix(key + "=") else { continue }
                return Double(field.dropFirst(key.count + 1)) ?? 0
            }
            return 0
        }
        if fields.contains(where: { $0.hasPrefix("unreadable=") }) {
            return .unreadableCandidate
        }
        var originalPages = 0
        var candidatePages = 0
        for field in fields where field.hasPrefix("pages=") {
            let parts = field.dropFirst("pages=".count).split(separator: "/")
            originalPages = Int(parts.first ?? "") ?? 0
            candidatePages = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        }
        return .done(Report(originalPages: originalPages, candidatePages: candidatePages,
                            flaggedPages: pages("flagged"), uncheckedPages: pages("unchecked"),
                            worstPage: Int(number("worstpage")), worstPercent: number("worstpct")))
    }

    // One page, greyscale, no alpha — the exact bitmap the validated checker drew.
    private static func grayBitmap(_ page: PDFPage, width: Int, height: Int) -> [UInt8]? {
        let space = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: space,
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let box = page.bounds(for: .mediaBox)
        context.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
        page.draw(with: .mediaBox, to: context)
        guard let base = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return Array(UnsafeBufferPointer(start: base, count: width * height))
    }
}

// MARK: - the PDF card picture (PLAN.md §5.4 "PDF cards use the first page as the picture")

enum PDFThumbnail {
    // The first page of <path>, fill-cropped into a width×height pixel RGB bitmap (white
    // background — a PDF page may be transparent), returned as an NSImage whose point size
    // is pixels / scale so SwiftUI draws it 1:1 on a Retina screen. CGPDFDocument, not
    // PDFKit: the C API is thread-safe, and this runs off the main thread (the card shows a
    // dark placeholder until the image lands).
    static func firstPage(path: String, width: Int, height: Int, scale: CGFloat) -> NSImage? {
        guard width > 0, height > 0,
              let document = CGPDFDocument(URL(fileURLWithPath: path) as CFURL),
              let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Scaled to FILL (the card's picture is a scaledToFill background): the larger of
        // the two axis ratios, then centred — so the picture crops instead of letterboxing.
        let fill = max(CGFloat(width) / box.width, CGFloat(height) / box.height)
        context.translateBy(x: (CGFloat(width) - box.width * fill) / 2,
                            y: (CGFloat(height) - box.height * fill) / 2)
        context.scaleBy(x: fill, y: fill)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        return NSImage(cgImage: image,
                       size: NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale))
    }
}
