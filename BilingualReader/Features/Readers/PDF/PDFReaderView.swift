import PDFKit
import SwiftUI
import UIKit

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
                            savePDFHighlight(sel, color: color, note: "")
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
            PDFOutlineSheet(entries: outlineEntries) { pageIndex in
                jumpToPage(pageIndex)
            }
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
                    savePDFHighlight(sel, color: color, note: note)
                    pendingNoteSelection = nil
                }
            }
        }
        .sheet(isPresented: $showSearch) {
            PDFSearchSheet(
                searchQuery: $searchQuery,
                searchHits: searchHits,
                onSearch: runPDFSearch,
                onSelectHit: { hit in
                    activeSearchSelection = hit.selection
                    currentPageIndex = hit.pageIndex
                    searchJumpTrigger += 1
                    if let doc = document {
                        saveProgress(pageIndex: hit.pageIndex, total: doc.pageCount)
                    }
                }
            )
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

    private func savePDFHighlight(_ sel: PDFSelectionPayload, color: HighlightColor, note: String) {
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
        currentPDFSelection = nil
        clearSelectionTrigger += 1
    }

    private func saveProgress(pageIndex: Int, total: Int) {
        let frac = total > 0 ? Double(pageIndex + 1) / Double(total) : 0
        progressStore.scheduleLinearProgress(
            bookId: bookId,
            format: .pdf,
            chapterIndex: pageIndex,
            chapterId: "page-\(pageIndex)",
            blockId: "page-\(pageIndex)",
            fraction: frac
        )
    }
}
