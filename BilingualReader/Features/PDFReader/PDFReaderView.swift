import PDFKit
import SwiftUI
import UIKit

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

struct PDFReaderView: View {
    let bookId: String
    let title: String
    let fileURL: URL
    @Bindable var settings: ReaderSettings
    let progressStore: ProgressStore
    @Bindable var annotationStore: AnnotationStore

    @State private var document: PDFDocument?
    @State private var outlineEntries: [PDFOutlineEntry] = []
    @State private var currentPageIndex: Int = 0
    @State private var pageJumpTrigger: Int = 0
    @State private var chromeVisible: Bool = true

    private var isPagedHorizontal: Bool {
        settings.pageTurnStyle == .paged
    }

    @State private var showTOC = false
    @State private var showAnnotations = false
    @State private var showSearch = false
    @State private var showSettings = false

    @State private var searchQuery = ""
    @State private var searchHits: [PDFSearchHit] = []
    @State private var activeSearchSelection: PDFSelection?
    @State private var searchJumpTrigger: Int = 0
    @State private var highlightJumpTarget: (pageIndex: Int, rect: CGRect)?
    @State private var highlightJumpTrigger: Int = 0
    @State private var currentPDFSelection: PDFSelectionPayload?
    @State private var clearSelectionTrigger: Int = 0
    @State private var pendingNoteSelection: PDFSelectionPayload?
    @State private var showPendingNoteSheet = false

    private var palette: ThemePalette { settings.palette }

    private var totalPages: Int {
        max(1, document?.pageCount ?? 1)
    }

    private var isCurrentPageBookmarked: Bool {
        annotationStore.existingBookmark(
            bookId: bookId,
            format: .pdf,
            chapterIndex: currentPageIndex,
            blockId: "page-\(currentPageIndex)"
        ) != nil
    }

    var body: some View {
        ZStack {
            palette.bgColor.ignoresSafeArea()

            if let doc = document {
                PDFKitViewRepresentable(
                    document: doc,
                    targetPageIndex: currentPageIndex,
                    pageJumpTrigger: pageJumpTrigger,
                    isPagedHorizontal: isPagedHorizontal,
                    theme: settings.theme,
                    activeSearchSelection: activeSearchSelection,
                    searchJumpTrigger: searchJumpTrigger,
                    highlightJumpTarget: highlightJumpTarget,
                    highlightJumpTrigger: highlightJumpTrigger,
                    highlights: annotationStore.highlights(for: bookId, format: .pdf),
                    clearSelectionTrigger: clearSelectionTrigger,
                    onPageChanged: { idx in
                        if currentPageIndex != idx {
                            currentPageIndex = idx
                            saveProgress(pageIndex: idx, total: doc.pageCount)
                        }
                    },
                    onCenterTap: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            chromeVisible.toggle()
                        }
                    },
                    onSideTap: { delta in
                        jumpToPage(currentPageIndex + delta)
                    },
                    onSelectionChanged: { payload in
                        currentPDFSelection = payload
                    }
                )
                .modifier(PDFThemeFilterModifier(theme: settings.theme))
                .ignoresSafeArea(edges: .bottom)
            } else {
                ContentUnavailableView(
                    "无法加载 PDF",
                    systemImage: "doc.text.viewfinder",
                    description: Text("请确认本地 PDF 文件完整有效。")
                )
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        .statusBarHidden(!chromeVisible)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    toggleCurrentPageBookmark()
                } label: {
                    Image(systemName: isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(isCurrentPageBookmarked ? palette.accentColor : .primary)
                }
                .accessibilityLabel("书签")

                Button {
                    settings.pageTurnStyle = isPagedHorizontal ? .scroll : .paged
                } label: {
                    Image(systemName: isPagedHorizontal ? "book.pages" : "scroll")
                }
                .accessibilityLabel(isPagedHorizontal ? "当前：左右翻页" : "当前：连续滚动")

                Button {
                    showSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("搜索 PDF")

                if !outlineEntries.isEmpty {
                    Button {
                        showTOC = true
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                }

                Button {
                    showAnnotations = true
                } label: {
                    Image(systemName: "books.vertical")
                }
                .accessibilityLabel("书签列表")

                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "textformat.size")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let sel = currentPDFSelection {
                    SelectionHighlightActionBar(
                        quote: sel.quote,
                        palette: palette,
                        onHighlight: { color in
                            annotationStore.addHighlight(
                                bookId: bookId,
                                format: .pdf,
                                chapterIndex: sel.pageIndex,
                                chapterId: "page-\(sel.pageIndex)",
                                chapterTitle: "\(title) · \(sel.pageRangeLabel)",
                                blockId: "page-\(sel.pageIndex)",
                                language: "pdf",
                                range: NSRange(location: 0, length: (sel.quote as NSString).length),
                                color: color,
                                quote: sel.quote,
                                note: "",
                                pdfRects: sel.rects,
                                pdfPageRects: sel.pageRects
                            )
                            currentPDFSelection = nil
                            clearSelectionTrigger += 1
                        },
                        onWriteNote: {
                            pendingNoteSelection = sel
                            showPendingNoteSheet = true
                        },
                        onDismiss: {
                            currentPDFSelection = nil
                            clearSelectionTrigger += 1
                        }
                    )
                }

                if chromeVisible, document != nil {
                    if totalPages > 1 {
                        Slider(
                            value: Binding(
                                get: { Double(currentPageIndex) },
                                set: { newVal in
                                    jumpToPage(Int(round(newVal)))
                                }
                            ),
                            in: 0...Double(totalPages - 1),
                            step: 1
                        )
                        .padding(.horizontal, 18)
                        .padding(.top, 6)
                        .background(.ultraThinMaterial)
                    }

                    UnifiedReaderBottomBar(
                        title: "第 \(currentPageIndex + 1) / \(totalPages) 页",
                        subtitle: "PDF · \(isPagedHorizontal ? "左右翻页" : "连续滚动") · \(Int(round(Double(currentPageIndex + 1) / Double(totalPages) * 100)))%",
                        palette: palette,
                        hasPrevious: currentPageIndex > 0,
                        hasNext: currentPageIndex + 1 < totalPages,
                        onPrevious: { jumpToPage(currentPageIndex - 1) },
                        onNext: { jumpToPage(currentPageIndex + 1) },
                        onTitleTap: {
                            if !outlineEntries.isEmpty { showTOC = true }
                        }
                    )
                }
            }
        }
        .preferredColorScheme(settings.theme.colorScheme)
        .onAppear {
            loadDocumentIfNeeded()
        }
        .onDisappear {
            progressStore.flush()
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings, showBilingualScale: false, showTapLookupToggle: false)
        }
        .sheet(isPresented: $showTOC) {
            NavigationStack {
                List(outlineEntries) { entry in
                    Button {
                        jumpToPage(entry.pageIndex)
                        showTOC = false
                    } label: {
                        HStack {
                            Text(entry.title)
                                .font(entry.depth == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                .padding(.leading, CGFloat(min(entry.depth, 3) * 14))
                            Spacer()
                            Text("P.\(entry.pageIndex + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .navigationTitle("PDF 目录")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") { showTOC = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showAnnotations) {
            AnnotationsSheetView(
                bookId: bookId,
                bookTitle: title,
                format: .pdf,
                annotationStore: annotationStore,
                onJumpToBookmark: { bm in
                    jumpToPage(bm.chapterIndex)
                },
                onJumpToHighlight: { hl in
                    let firstGroup = hl.resolvedPDFPageRects.first
                    let targetPage = firstGroup?.pageIndex ?? hl.chapterIndex
                    jumpToPage(targetPage)
                    if let firstRect = firstGroup?.rects.first, firstRect.count == 4 {
                        let rect = CGRect(x: firstRect[0], y: firstRect[1], width: firstRect[2], height: firstRect[3])
                        highlightJumpTarget = (targetPage, rect)
                        highlightJumpTrigger += 1
                    }
                }
            )
        }
        .sheet(isPresented: $showPendingNoteSheet) {
            if let sel = pendingNoteSelection {
                NoteEditorSheet(quote: sel.quote) { color, note in
                    annotationStore.addHighlight(
                        bookId: bookId,
                        format: .pdf,
                        chapterIndex: sel.pageIndex,
                        chapterId: "page-\(sel.pageIndex)",
                        chapterTitle: "\(title) · \(sel.pageRangeLabel)",
                        blockId: "page-\(sel.pageIndex)",
                        language: "pdf",
                        range: NSRange(location: 0, length: (sel.quote as NSString).length),
                        color: color,
                        quote: sel.quote,
                        note: note,
                        pdfRects: sel.rects,
                        pdfPageRects: sel.pageRects
                    )
                    pendingNoteSelection = nil
                    currentPDFSelection = nil
                    clearSelectionTrigger += 1
                }
            }
        }
        .sheet(isPresented: $showSearch) {
            NavigationStack {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索 PDF 文本...", text: $searchQuery)
                            .submitLabel(.search)
                            .onSubmit { runPDFSearch() }
                        if !searchQuery.isEmpty {
                            Button("搜索") { runPDFSearch() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }
                    .padding(12)

                    Divider()

                    if searchHits.isEmpty {
                        ContentUnavailableView(
                            searchQuery.isEmpty ? "输入关键词搜索" : "未找到匹配内容",
                            systemImage: "magnifyingglass",
                            description: Text("注意：纯扫描图片 PDF 需包含 OCR 文本层才可全文检索。")
                        )
                    } else {
                        List(searchHits) { hit in
                            Button {
                                activeSearchSelection = hit.selection
                                currentPageIndex = hit.pageIndex
                                searchJumpTrigger += 1
                                if let doc = document {
                                    saveProgress(pageIndex: hit.pageIndex, total: doc.pageCount)
                                }
                                showSearch = false
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("第 \(hit.pageIndex + 1) 页")
                                        .font(.caption.bold())
                                        .foregroundStyle(Color.accentColor)
                                    Text(hit.snippet)
                                        .font(.subheadline)
                                        .lineLimit(2)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .navigationTitle("PDF 全文搜索")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") { showSearch = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func loadDocumentIfNeeded() {
        guard document == nil else { return }
        guard let doc = PDFDocument(url: fileURL) else { return }
        document = doc
        outlineEntries = extractOutline(from: doc)

        if let saved = progressStore.progress(for: bookId, format: .pdf) {
            currentPageIndex = max(0, min(saved.chapterIndex, max(0, doc.pageCount - 1)))
            pageJumpTrigger += 1
        }
        progressStore.recordOpened(bookId: bookId, format: .pdf)
    }

    private func jumpToPage(_ index: Int) {
        guard let doc = document else { return }
        let clamped = max(0, min(index, max(0, doc.pageCount - 1)))
        currentPageIndex = clamped
        pageJumpTrigger += 1
        saveProgress(pageIndex: clamped, total: doc.pageCount)
    }

    private func toggleCurrentPageBookmark() {
        let snippet = document?.page(at: currentPageIndex)?.string?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(80) ?? ""
        annotationStore.toggleBookmark(
            bookId: bookId,
            format: .pdf,
            chapterIndex: currentPageIndex,
            chapterId: nil,
            blockId: "page-\(currentPageIndex)",
            title: "\(title) · 第 \(currentPageIndex + 1) 页",
            snippet: String(snippet)
        )
    }

    private func runPDFSearch() {
        guard let doc = document else { return }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchHits = []
            return
        }
        let selections = doc.findString(query, withOptions: [.caseInsensitive])
        searchHits = selections.prefix(100).compactMap { sel in
            guard let page = sel.pages.first else { return nil }
            let idx = doc.index(for: page)
            let extended = sel.copy() as? PDFSelection
            extended?.extend(atStart: 24)
            extended?.extend(atEnd: 40)
            let snippet = (extended?.string ?? sel.string ?? query)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return PDFSearchHit(pageIndex: idx, snippet: snippet, selection: sel)
        }
    }

    private func extractOutline(from doc: PDFDocument) -> [PDFOutlineEntry] {
        guard let root = doc.outlineRoot else { return [] }
        var result: [PDFOutlineEntry] = []

        func walk(_ node: PDFOutline, depth: Int) {
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                if let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !label.isEmpty,
                   let page = child.destination?.page {
                    let idx = doc.index(for: page)
                    if idx != NSNotFound {
                        result.append(PDFOutlineEntry(title: label, pageIndex: idx, depth: depth))
                    }
                }
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return result
    }

    private func saveProgress(pageIndex: Int, total: Int) {
        let frac = total > 0 ? Double(pageIndex + 1) / Double(total) : 0
        progressStore.scheduleSave(
            ReadingProgress(
                bookId: bookId,
                format: .pdf,
                chapterIndex: pageIndex,
                chapterId: "page-\(pageIndex)",
                blockId: "page-\(pageIndex)",
                scrollFraction: frac,
                overallFraction: frac,
                lastReadAt: Date()
            )
        )
    }
}

private struct PDFThemeFilterModifier: ViewModifier {
    let theme: ReaderTheme

    func body(content: Content) -> some View {
        switch theme {
        case .light:
            content
        case .sepia:
            content
                .overlay(Color(red: 0.94, green: 0.87, blue: 0.72).opacity(0.24).allowsHitTesting(false))
        case .dark:
            content
                .colorInvert()
                .opacity(0.90)
        }
    }
}
