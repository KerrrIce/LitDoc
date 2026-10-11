// Clop's adaptive PDF DPI choice, copied from Clop/PDF.swift (+ Shared.swift constants), GPL-3.0,
// commit af3cdb95. Runnable: swiftc -O -o dpi clop-adaptive-dpi.swift && ./dpi file.pdf ...
import CoreGraphics
import Foundation
typealias FilePath = URL
extension URL { var url: URL { self } }
let PDF_DPI_NO_DOWNSAMPLE = 300
let PDF_DPI_STOPS: [Int] = [300, 250, 200, 150, 100, 72, 48]
private struct PDFImageDimensions {
    let widthPx: Int
    let heightPx: Int
    let pageWidthIn: Double
    let pageHeightIn: Double

    var dpi: Double {
        let wDPI = Double(widthPx) / pageWidthIn
        let hDPI = Double(heightPx) / pageHeightIn
        return (wDPI + hDPI) / 2
    }
}

private final class PDFImageDimensionsCollector {
    var images: [PDFImageDimensions] = []
    var pageWidthIn: Double = 0
    var pageHeightIn: Double = 0
}

private func collectPDFImageDimensions(at path: FilePath) -> [PDFImageDimensions] {
    guard let doc = CGPDFDocument(path.url as CFURL), doc.numberOfPages > 0 else { return [] }

    let collector = PDFImageDimensionsCollector()
    for pageNum in 1 ... doc.numberOfPages {
        guard let page = doc.page(at: pageNum) else { continue }
        let mediaBox = page.getBoxRect(.mediaBox)
        guard mediaBox.width > 0, mediaBox.height > 0 else { continue }
        collector.pageWidthIn = Double(mediaBox.width) / 72.0
        collector.pageHeightIn = Double(mediaBox.height) / 72.0

        guard let pageDict = page.dictionary else { continue }
        var resourcesDict: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(pageDict, "Resources", &resourcesDict),
              let resourcesDict
        else { continue }

        var xobjectDict: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resourcesDict, "XObject", &xobjectDict),
              let xobjectDict
        else { continue }

        CGPDFDictionaryApplyBlock(xobjectDict, { _, object, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream),
                  let stream,
                  let streamDict = CGPDFStreamGetDictionary(stream)
            else { return true }

            var subtypeName: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(streamDict, "Subtype", &subtypeName),
                  let subtypeName,
                  String(cString: subtypeName) == "Image"
            else { return true }

            var widthInt: CGPDFInteger = 0
            var heightInt: CGPDFInteger = 0
            guard CGPDFDictionaryGetInteger(streamDict, "Width", &widthInt),
                  CGPDFDictionaryGetInteger(streamDict, "Height", &heightInt)
            else { return true }

            collector.images.append(PDFImageDimensions(
                widthPx: Int(widthInt),
                heightPx: Int(heightInt),
                pageWidthIn: collector.pageWidthIn,
                pageHeightIn: collector.pageHeightIn
            ))
            return true
        }, nil)
    }

    return collector.images
}

/// Lower Tukey fence that drops abnormally low DPI values that come from small
/// partial-page images mis-counted as low-DPI by the full-page heuristic.
private func dropLowDPIOutliers(_ values: [Double]) -> [Double] {
    guard values.count >= 4 else { return values }
    let sorted = values.sorted()
    func percentile(_ p: Double) -> Double {
        let idx = max(0, min(Double(sorted.count - 1), Double(sorted.count - 1) * p))
        let lo = Int(idx.rounded(.down))
        let hi = Int(idx.rounded(.up))
        let frac = idx - Double(lo)
        return sorted[lo] * (1 - frac) + sorted[hi] * frac
    }
    let q1 = percentile(0.25)
    let q3 = percentile(0.75)
    let lo = q1 - 1.5 * (q3 - q1)
    return values.filter { $0 >= lo }
}

private let MIN_IMAGES_AT_DPI_STOP = 3

struct PDFDPIAnalysis {
    let chosen: Int
    let maxSourceDPI: Int?
}

/// Scan a PDF for image XObjects and return the highest filtered DPI, or nil
/// when the PDF has no countable images. Used to populate the source DPI label
/// when the user has chosen a fixed aggressive DPI (no adaptive choice needed).
func scanPDFMaxImageDPI(at path: FilePath) -> Int? {
    let images = collectPDFImageDimensions(at: path)
    guard !images.isEmpty else { return nil }
    let dpis = dropLowDPIOutliers(images.map(\.dpi))
    guard !dpis.isEmpty else { return nil }
    return Int((dpis.max() ?? 0).rounded())
}

/// Pick the highest stop ≤ `cap` where the cumulative count of images at-or-above
/// that stop exceeds `MIN_IMAGES_AT_DPI_STOP`. Returns `cap` when the PDF has no
/// images or no stop qualifies; preserves the existing user setting in those cases.
/// Also reports the max image DPI in the source (after low-outlier filtering).
func analyseAggressivePDFDPI(at path: FilePath, cap: Int) -> PDFDPIAnalysis {
    let images = collectPDFImageDimensions(at: path)
    guard !images.isEmpty else { return PDFDPIAnalysis(chosen: cap, maxSourceDPI: nil) }

    let dpis = dropLowDPIOutliers(images.map(\.dpi))
    guard !dpis.isEmpty else { return PDFDPIAnalysis(chosen: cap, maxSourceDPI: nil) }

    let maxSourceDPI = Int((dpis.max() ?? 0).rounded())
    let stops = PDF_DPI_STOPS.filter { $0 <= cap }
    var freq: [Int: Int] = [:]
    for dpi in dpis {
        guard let bucket = stops.first(where: { Double($0) <= dpi }) else { continue }
        freq[bucket, default: 0] += 1
    }

    var imagesAtOrAboveStop = 0
    for stop in stops {
        imagesAtOrAboveStop += freq[stop] ?? 0
        if imagesAtOrAboveStop > MIN_IMAGES_AT_DPI_STOP {
            return PDFDPIAnalysis(chosen: stop, maxSourceDPI: maxSourceDPI)
        }
    }
    return PDFDPIAnalysis(chosen: cap, maxSourceDPI: maxSourceDPI)
}

for p in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: p)
    let images = collectPDFImageDimensions(at: url)
    let kept = dropLowDPIOutliers(images.map(\.dpi))
    let a = analyseAggressivePDFDPI(at: url, cap: PDF_DPI_NO_DOWNSAMPLE)
    let buckets = Dictionary(grouping: kept, by: { d in PDF_DPI_STOPS.first(where: { Double($0) <= d }) ?? 0 }).mapValues(\.count)
    let hist = PDF_DPI_STOPS.map { "\($0):\(buckets[$0] ?? 0)" }.joined(separator: " ")
    print("\(url.lastPathComponent): images \(images.count) (kept \(kept.count)), max \(a.maxSourceDPI ?? 0) dpi, per stop [\(hist)] -> chosen \(a.chosen) dpi\(a.chosen >= 300 ? " (no downsampling, lossless pass)" : "")")
}
