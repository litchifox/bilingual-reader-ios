import SwiftUI

struct EPUBReaderView: View {
    @State private var viewModel: EPUBReaderViewModel
    @Bindable var settings: ReaderSettings
    @Bindable var annotationStore: AnnotationStore

    @State private var showTOC = false
    @State private var showAnnotations = false
    @State private var showSettings = false
    @State private var chromeVisible = true
    @State private var epubPageCurrent: Int = 0
    @State private var epubPageTotal: Int = 1
    @State private var pageCommandToken: Int = 0
    @State private var pageCommandDelta: Int = 0
    @State private var activeWebSelection: WebTextSelection?
    @State private var clearSelectionToken: Int = 0
    @State private var pendingNoteSelection: WebTextSelection?
    @State private var showPendingNoteSheet = false
    @State private var editingHighlight: TextHighlight?
    @State private var pendingScrollToHighlightId: UUID?

    init(
        bookId: String,
        fileURL: URL,
        settings: ReaderSettings,
        progressStore: ProgressStore,
        annotationStore: AnnotationStore
    ) {
        self._viewModel = State(
            initialValue: EPUBReaderViewModel(bookId: bookId, fileURL: fileURL, progressStore: progressStore)
        )
        self.settings = settings
        self.annotationStore = annotationStore
    }

    private var palette: ThemePalette { settings.palette }

    private var isCurrentSectionBookmarked: Bool {
        annotationStore.existingBookmark(
            bookId: viewModel.bookId,
            format: .epub,
            chapterIndex: viewModel.currentSpineIndex,
            blockId: viewModel.currentSpineItem?.id
        ) != nil
    }

    var body: some View {
        ZStack {
            palette.bgColor.ignoresSafeArea()

            if viewModel.isLoading {
                ProgressView("正在解析 EPUB 3...")
            } else if let error = viewModel.errorMessage {
                ContentUnavailableView(
                    "无法打开 EPUB",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else if let pkg = viewModel.package, let item = viewModel.currentSpineItem {
                ReaderWebView(
                    payload: .epubChapter(
                        chapterURL: item.fileURL,
                        rootURL: pkg.rootURL,
                        fragment: viewModel.currentFragment
                    ),
                    readingMode: settings.readingMode,
                    theme: settings.theme,
                    fontFamily: settings.fontFamily,
                    fontSize: settings.baseFontSize,
                    lineSpacing: settings.lineSpacingMultiplier,
                    isPaged: settings.pageTurnStyle == .paged,
                    pageCommandToken: pageCommandToken,
                    pageCommandDelta: pageCommandDelta,
                    webHighlights: annotationStore.highlights(
                        for: viewModel.bookId,
                        chapterIndex: viewModel.currentSpineIndex,
                        language: "epub",
                        format: .epub
                    ),
                    clearSelectionToken: clearSelectionToken,
                    pendingHighlightId: pendingScrollToHighlightId,
                    onHighlightScrollHandled: {
                        pendingScrollToHighlightId = nil
                    },
                    initialScrollFraction: viewModel.initialScrollFraction,
                    pendingAnchorId: nil,
                    onAnchorHandled: {},
                    onScrollProgress: { frac in
                        viewModel.updateScrollFraction(frac)
                    },
                    onInternalFileLink: { targetURL, fragment in
                        viewModel.handleInternalLink(fileURL: targetURL, fragment: fragment)
                    },
                    onCenterTap: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            chromeVisible.toggle()
                        }
                    },
                    onPageInfo: { cur, total in
                        epubPageCurrent = cur
                        epubPageTotal = max(1, total)
                    },
                    onPageBoundaryCrossed: { delta in
                        if delta < 0 {
                            viewModel.goToPrevious(landOnLastPage: true)
                        } else if delta > 0 {
                            viewModel.goToNext()
                        }
                    },
                    onSelectionChanged: { sel in
                        activeWebSelection = sel
                    },
                    onHighlightTapped: { uuid in
                        if let hl = annotationStore.highlights(for: viewModel.bookId).first(where: { $0.id == uuid }) {
                            editingHighlight = hl
                        }
                    }
                )
                .onChange(of: viewModel.currentSpineIndex) { _, _ in
                    epubPageCurrent = 0
                    activeWebSelection = nil
                }
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .navigationTitle(viewModel.package?.title ?? "EPUB 阅读器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        .statusBarHidden(!chromeVisible)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    annotationStore.toggleBookmark(
                        bookId: viewModel.bookId,
                        format: .epub,
                        chapterIndex: viewModel.currentSpineIndex,
                        chapterId: viewModel.currentSpineItem?.id,
                        blockId: viewModel.currentSpineItem?.id,
                        title: viewModel.currentTOCTitle,
                        snippet: "EPUB 3 第 \(viewModel.currentSpineIndex + 1) 节"
                    )
                } label: {
                    Image(systemName: isCurrentSectionBookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(isCurrentSectionBookmarked ? palette.accentColor : .primary)
                }
                .accessibilityLabel("收藏书签")

                Menu {
                    Button {
                        showTOC = true
                    } label: {
                        Label("EPUB 目录", systemImage: "list.bullet")
                    }
                    Button {
                        showAnnotations = true
                    } label: {
                        Label("书签与笔记", systemImage: "bookmark")
                    }
                    Button {
                        settings.pageTurnStyle = settings.pageTurnStyle == .scroll ? .paged : .scroll
                    } label: {
                        Label(
                            settings.pageTurnStyle == .scroll ? "切换为左右翻页（Kindle）" : "切换为上下滚动",
                            systemImage: settings.pageTurnStyle == .scroll ? "book.pages" : "scroll"
                        )
                    }
                    Button {
                        showSettings = true
                    } label: {
                        Label("排版与阅读设置", systemImage: "textformat.size")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let sel = activeWebSelection {
                    SelectionHighlightActionBar(
                        quote: sel.text,
                        palette: palette,
                        onHighlight: { color in
                            annotationStore.addHighlight(
                                bookId: viewModel.bookId,
                                format: .epub,
                                chapterIndex: viewModel.currentSpineIndex,
                                chapterId: viewModel.currentSpineItem?.id,
                                chapterTitle: viewModel.currentTOCTitle,
                                blockId: viewModel.currentSpineItem?.id ?? "spine-\(viewModel.currentSpineIndex)",
                                language: "epub",
                                range: NSRange(location: sel.startOffset, length: sel.length),
                                color: color,
                                quote: sel.text,
                                note: ""
                            )
                            activeWebSelection = nil
                            clearSelectionToken += 1
                        },
                        onWriteNote: {
                            pendingNoteSelection = sel
                            showPendingNoteSheet = true
                        },
                        onDismiss: {
                            activeWebSelection = nil
                            clearSelectionToken += 1
                        }
                    )
                }
                if chromeVisible, let pkg = viewModel.package {
                    let isPaged = settings.pageTurnStyle == .paged
                    let pagePrefix = isPaged ? "第 \(epubPageCurrent + 1)/\(epubPageTotal) 页 · " : ""
                    UnifiedReaderBottomBar(
                        title: viewModel.currentTOCTitle,
                        subtitle: "EPUB 3 · \(pagePrefix)\(viewModel.currentSpineIndex + 1)/\(pkg.spine.count) · \(Int(round(viewModel.overallFraction * 100)))%",
                        palette: palette,
                        hasPrevious: isPaged ? (epubPageCurrent > 0 || viewModel.hasPrevious) : viewModel.hasPrevious,
                        hasNext: isPaged ? (epubPageCurrent + 1 < epubPageTotal || viewModel.hasNext) : viewModel.hasNext,
                        onPrevious: {
                            if isPaged {
                                pageCommandDelta = -1
                                pageCommandToken += 1
                            } else {
                                viewModel.goToPrevious()
                            }
                        },
                        onNext: {
                            if isPaged {
                                pageCommandDelta = 1
                                pageCommandToken += 1
                            } else {
                                viewModel.goToNext()
                            }
                        },
                        onTitleTap: { showTOC = true }
                    )
                }
            }
        }
        .preferredColorScheme(settings.theme.colorScheme)
        .task {
            await viewModel.loadEPUB()
        }
        .onDisappear {
            viewModel.flushProgress()
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings, showBilingualScale: false, showTapLookupToggle: false)
        }
        .sheet(isPresented: $showAnnotations) {
            AnnotationsSheetView(
                bookId: viewModel.bookId,
                bookTitle: viewModel.package?.title ?? "EPUB",
                format: .epub,
                annotationStore: annotationStore,
                onJumpToBookmark: { bm in
                    viewModel.goToSpine(index: bm.chapterIndex)
                },
                onJumpToHighlight: { hl in
                    pendingScrollToHighlightId = hl.id
                    if hl.chapterIndex != viewModel.currentSpineIndex {
                        viewModel.goToSpine(index: hl.chapterIndex)
                    }
                }
            )
        }
        .sheet(isPresented: $showPendingNoteSheet) {
            if let sel = pendingNoteSelection {
                NoteEditorSheet(quote: sel.text) { color, note in
                    annotationStore.addHighlight(
                        bookId: viewModel.bookId,
                        format: .epub,
                        chapterIndex: viewModel.currentSpineIndex,
                        chapterId: viewModel.currentSpineItem?.id,
                        chapterTitle: viewModel.currentTOCTitle,
                        blockId: viewModel.currentSpineItem?.id ?? "spine-\(viewModel.currentSpineIndex)",
                        language: "epub",
                        range: NSRange(location: sel.startOffset, length: sel.length),
                        color: color,
                        quote: sel.text,
                        note: note
                    )
                    pendingNoteSelection = nil
                    activeWebSelection = nil
                    clearSelectionToken += 1
                }
            }
        }
        .sheet(item: $editingHighlight) { hl in
            NoteEditorSheet(highlight: hl) { newColor, newNote in
                annotationStore.updateHighlight(id: hl.id, color: newColor, note: newNote)
            } onDelete: {
                annotationStore.deleteHighlight(id: hl.id)
            }
        }
        .sheet(isPresented: $showTOC) {
            if let pkg = viewModel.package {
                NavigationStack {
                    List(pkg.toc) { entry in
                        Button {
                            if let idx = entry.spineIndex {
                                viewModel.goToSpine(index: idx, fragment: entry.fragment)
                            }
                            showTOC = false
                        } label: {
                            HStack {
                                Text(entry.title)
                                    .font(entry.depth == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                    .foregroundStyle(
                                        entry.spineIndex == viewModel.currentSpineIndex ? Color.accentColor : .primary
                                    )
                                    .padding(.leading, CGFloat(min(entry.depth, 3) * 14))
                                Spacer()
                                if entry.spineIndex == viewModel.currentSpineIndex {
                                    Image(systemName: "bookmark.fill")
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .navigationTitle("EPUB 目录")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("关闭") { showTOC = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }
}
