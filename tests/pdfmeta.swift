// Dumps PDFKit's documentAttributes for one or more PDFs (tests/J06.sh, P1):
//   <path>\tpages=<n>\tencrypted=<0|1>\tauthor=…\ttitle=…\tsubject=…\tproducer=…\tcreation=…\tmod=…
// A missing key prints "-", an empty string "<empty>", a value "the value", a date "set".
// The suite compares original vs copy: Author/Title must be kept, CreationDate/ModDate
// blank. gs ≥10.08 hard-stamps Producer at close (see PDFCompressor.swift) — the suite
// accepts the "GPL Ghostscript …" stamp and reports it.

import Foundation
import PDFKit

for path in CommandLine.arguments.dropFirst() {
    guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else {
        print("\(path)\tunreadable")
        continue
    }
    let attributes = document.documentAttributes ?? [:]
    func value(_ key: PDFDocumentAttribute) -> String {
        guard let raw = attributes[key.rawValue as AnyHashable] else { return "-" }
        if let text = raw as? String { return text.isEmpty ? "<empty>" : text }
        if raw is Date { return "set" }
        return "\(raw)"
    }
    let fields: [(String, PDFDocumentAttribute)] = [
        ("author", .authorAttribute), ("title", .titleAttribute), ("subject", .subjectAttribute),
        ("producer", .producerAttribute), ("creation", .creationDateAttribute),
        ("mod", .modificationDateAttribute),
    ]
    let text = fields.map { "\($0.0)=\(value($0.1))" }.joined(separator: "\t")
    print("\(path)\tpages=\(document.pageCount)\tencrypted=\(document.isEncrypted ? 1 : 0)\t\(text)")
}
