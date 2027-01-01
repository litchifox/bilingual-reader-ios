import PDFKit
import SwiftUI
import UIKit

struct PDFKitViewRepresentable: UIViewRepresentable {
    let document: PDFDocument
    let targetPageIndex: Int
    let pageJumpTrigger: Int
    let isPagedHorizontal: Bool
    let theme: ReaderTheme
    let activeSearchSelection: PDFSelection?
    let searchJumpTrigger: Int
    let highlightJumpTarget: (pageIndex: Int, rect: CGRect)?
    let highlightJumpTrigger: Int
    let highlights: [TextHighlight]
    let clearSelectionTrigger: Int
    let onPageChanged: (Int) -> Void
    let onCenterTap: () -> Void
    let onSideTap: (Int) -> Void
    let onSelectionChanged: (PDFSelectionPayload?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayDirection = isPagedHorizontal ? .horizontal : .vertical
        pdfView.displayMode = isPagedHorizontal ? .singlePage : .singlePageContinuous
        pdfView.usePageViewController(isPagedHorizontal, withViewOptions: nil)
        pdfView.backgroundColor = theme.palette.background
        pdfView.document = document

        if let page = document.page(at: max(0, min(targetPageIndex, document.pageCount - 1))) {
            pdfView.go(to: page)
        }

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        pdfView.addGestureRecognizer(tap)
        context.coordinator.tapGestureRecognizer = tap

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.pageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.selectionChanged(_:)),
            name: .PDFViewSelectionChanged,
            object: pdfView
        )

        context.coordinator.pdfView = pdfView
        context.coordinator.lastJumpTrigger = pageJumpTrigger
        context.coordinator.lastSearchJumpTrigger = searchJumpTrigger
        context.coordinator.lastHighlightJumpTrigger = highlightJumpTrigger
        context.coordinator.lastPagedHorizontal = isPagedHorizontal
        context.coordinator.lastClearSelectionTrigger = clearSelectionTrigger
        context.coordinator.syncHighlights(highlights, theme: theme, on: document)
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        pdfView.backgroundColor = theme.palette.background

        if coordinator.lastClearSelectionTrigger != clearSelectionTrigger {
            coordinator.lastClearSelectionTrigger = clearSelectionTrigger
            pdfView.clearSelection()
        }

        coordinator.syncHighlights(highlights, theme: theme, on: document)

        if coordinator.lastPagedHorizontal != isPagedHorizontal {
            coordinator.lastPagedHorizontal = isPagedHorizontal
            let currentPage = pdfView.currentPage
            pdfView.displayDirection = isPagedHorizontal ? .horizontal : .vertical
            pdfView.displayMode = isPagedHorizontal ? .singlePage : .singlePageContinuous
            pdfView.usePageViewController(isPagedHorizontal, withViewOptions: nil)
            if let currentPage {
                pdfView.go(to: currentPage)
            }
        }

        if coordinator.lastJumpTrigger != pageJumpTrigger {
            coordinator.lastJumpTrigger = pageJumpTrigger
            let clamped = max(0, min(targetPageIndex, document.pageCount - 1))
            if let page = document.page(at: clamped) {
                pdfView.go(to: page)
            }
        }

        if coordinator.lastSearchJumpTrigger != searchJumpTrigger {
            coordinator.lastSearchJumpTrigger = searchJumpTrigger
            if let selection = activeSearchSelection {
                pdfView.setCurrentSelection(selection, animate: true)
                pdfView.go(to: selection)
            }
        }

        if coordinator.lastHighlightJumpTrigger != highlightJumpTrigger {
            coordinator.lastHighlightJumpTrigger = highlightJumpTrigger
            if let target = highlightJumpTarget,
               let page = document.page(at: max(0, min(target.pageIndex, document.pageCount - 1))) {
                pdfView.go(to: target.rect, on: page)
            }
        }
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PDFKitViewRepresentable
        weak var pdfView: PDFView?
        weak var tapGestureRecognizer: UITapGestureRecognizer?
        var lastJumpTrigger: Int = 0
        var lastSearchJumpTrigger: Int = 0
        var lastHighlightJumpTrigger: Int = 0
        var lastPagedHorizontal: Bool = false
        var lastClearSelectionTrigger: Int = 0
        private var lastSyncedSignature: String = ""
        private var hadSelection: Bool = false
        var lastSelectionClearedAt: Date = .distantPast

        init(parent: PDFKitViewRepresentable) {
            self.parent = parent
        }

        private var hasActiveSelection: Bool {
            guard let sel = pdfView?.currentSelection,
                  let text = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return false
            }
            return !text.isEmpty
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === tapGestureRecognizer else { return true }
            if hasActiveSelection || Date().timeIntervalSince(lastSelectionClearedAt) < 0.35 {
                return false
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === tapGestureRecognizer else { return true }
            if hasActiveSelection || Date().timeIntervalSince(lastSelectionClearedAt) < 0.35 {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard gestureRecognizer === tapGestureRecognizer else { return false }
            if let otherTap = otherGestureRecognizer as? UITapGestureRecognizer,
               otherTap.numberOfTapsRequired > 1 {
                return true
            }
            if let longPress = otherGestureRecognizer as? UILongPressGestureRecognizer,
               longPress.minimumPressDuration >= 0.15 {
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard gestureRecognizer === tapGestureRecognizer else { return false }
            if hasActiveSelection {
                return false
            }
            if otherGestureRecognizer is UILongPressGestureRecognizer || otherGestureRecognizer is UIPanGestureRecognizer {
                return false
            }
            return true
        }

        @objc func pageChanged(_ notification: Notification) {
            guard let pdfView,
                  let page = pdfView.currentPage,
                  let doc = pdfView.document else { return }
            let idx = doc.index(for: page)
            guard idx != NSNotFound else { return }
            DispatchQueue.main.async { [weak self] in
                self?.parent.onPageChanged(idx)
            }
        }

        @objc func selectionChanged(_ notification: Notification) {
            guard let pdfView,
                  let doc = pdfView.document,
                  let sel = pdfView.currentSelection,
                  let rawText = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawText.isEmpty,
                  !sel.pages.isEmpty else {
                if hadSelection {
                    hadSelection = false
                    lastSelectionClearedAt = Date()
                }
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onSelectionChanged(nil)
                }
                return
            }
            hadSelection = true

            let sortedPages: [(index: Int, page: PDFPage)] = sel.pages
                .compactMap { page in
                    let idx = doc.index(for: page)
                    return idx == NSNotFound ? nil : (idx, page)
                }
                .sorted { $0.index < $1.index }

            guard let firstEntry = sortedPages.first else {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onSelectionChanged(nil)
                }
                return
            }

            let lineSelections = sel.selectionsByLine()
            var pageRectGroups: [PDFPageHighlightRects] = []
            for entry in sortedPages {
                var pageRects: [[Double]] = []
                for lineSel in lineSelections where lineSel.pages.contains(entry.page) {
                    let b = lineSel.bounds(for: entry.page)
                    if b.width > 0 && b.height > 0 {
                        pageRects.append([Double(b.origin.x), Double(b.origin.y), Double(b.size.width), Double(b.size.height)])
                    }
                }
                if pageRects.isEmpty {
                    let b = sel.bounds(for: entry.page)
                    if b.width > 0 && b.height > 0 {
                        pageRects.append([Double(b.origin.x), Double(b.origin.y), Double(b.size.width), Double(b.size.height)])
                    }
                }
                if !pageRects.isEmpty {
                    pageRectGroups.append(PDFPageHighlightRects(pageIndex: entry.index, rects: pageRects))
                }
            }

            guard let primaryGroup = pageRectGroups.first else { return }
            let payload = PDFSelectionPayload(
                pageIndex: firstEntry.index,
                quote: rawText,
                rects: primaryGroup.rects,
                pageRects: pageRectGroups
            )
            DispatchQueue.main.async { [weak self] in
                self?.parent.onSelectionChanged(payload)
            }
        }

        func syncHighlights(_ highlights: [TextHighlight], theme: ReaderTheme, on document: PDFDocument) {
            let signature = highlights.map { "\($0.id.uuidString):\($0.color.rawValue)" }.joined(separator: "|") + "::\(theme.rawValue)"
            guard signature != lastSyncedSignature else { return }
            lastSyncedSignature = signature

            // Clear previously managed highlight annotations
            for pageIdx in 0..<document.pageCount {
                guard let page = document.page(at: pageIdx) else { continue }
                for ann in page.annotations where ann.userName == "BilingualReaderHL" {
                    page.removeAnnotation(ann)
                }
            }

            // Re-apply persisted PDF highlights across all covered pages (supports multi-page highlights)
            for hl in highlights where hl.language == "pdf" {
                for pageGroup in hl.resolvedPDFPageRects {
                    guard let page = document.page(at: pageGroup.pageIndex) else { continue }
                    for rect in pageGroup.rects where rect.count == 4 {
                        let bounds = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
                        let ann = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
                        ann.color = hl.color.uiBackgroundColor(for: theme).withAlphaComponent(0.45)
                        ann.userName = "BilingualReaderHL"
                        ann.contents = hl.note.isEmpty ? hl.quote : hl.note
                        page.addAnnotation(ann)
                    }
                }
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let pdfView else { return }
            if hasActiveSelection || Date().timeIntervalSince(lastSelectionClearedAt) < 0.35 {
                return
            }
            let loc = recognizer.location(in: pdfView)
            let width = pdfView.bounds.width
            guard width > 0 else { return }
            if parent.isPagedHorizontal {
                switch KindleTapZone.classify(x: loc.x, width: width) {
                case .previousPage:
                    parent.onSideTap(-1)
                case .nextPage:
                    parent.onSideTap(1)
                case .center:
                    parent.onCenterTap()
                }
            } else if loc.x > width * 0.25 && loc.x < width * 0.75 {
                parent.onCenterTap()
            }
        }
    }
}
