import CoreGraphics
import Foundation
import PDFKit

struct PDFOutlineEntry: Identifiable {
    let id = UUID()
    let title: String
    let pageIndex: Int
    let depth: Int
}

struct PDFSearchHit: Identifiable {
    let id = UUID()
    let pageIndex: Int
    let snippet: String
    let selection: PDFSelection
}

struct PDFSelectionPayload: Equatable {
    let pageIndex: Int
    let quote: String
    let rects: [[Double]]
    let pageRects: [PDFPageHighlightRects]

    var pageRangeLabel: String {
        guard let first = pageRects.first?.pageIndex,
              let last = pageRects.last?.pageIndex,
              last > first else {
            return "第 \(pageIndex + 1) 页"
        }
        return "第 \(first + 1)–\(last + 1) 页"
    }
}
