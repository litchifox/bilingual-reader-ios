import SwiftUI

private struct PendingNoteDraft: Identifiable {
    let id = UUID()
    let blockId: String
    let language: String
    let range: NSRange
    let quote: String
}

struct JSONReaderView: View {
    @State private var viewModel: JSONReaderViewModel
    @Bindable var settings: ReaderSettings
    @Bindable var annotationStore: AnnotationStore
    @Bindable var speechManager: SpeechPlaybackManager
    var libraryStore: LibraryStore? = nil

    @State private var scrolledBlockId: String?
    @State private var currentPageIndex: Int = 0
    @State private var pagedChapters: [JSONChapterPage] = []
    @State private var lastViewportSize: CGSize = .zero

    @State private var showTOC = false
    @State private var showSearch = false
    @State private var showSettings = false
    @State private var showSpeechSettings = false
    @State private var showAnnotations = false
    @State private var activeFootnote: BookFootnote?
    @State private var lookupTerm: DictionaryTerm?
    @State private var pendingNoteDraft: PendingNoteDraft?
    @State private var editingHighlight: TextHighlight?
    @State private var chromeVisible = true
    @State private var activeSelectionCount = 0

    init(
        bookId: String,
        fileURL: URL,
        settings: ReaderSettings,
        progressStore: ProgressStore,
        annotationStore: AnnotationStore,
        speechManager: SpeechPlaybackManager,
        libraryStore: LibraryStore? = nil
    ) {
        self._viewModel = State(
            initialValue: JSONReaderViewModel(bookId: bookId, fileURL: fileURL, progressStore: progressStore)
        )
        self.settings = settings
        self.annotationStore = annotationStore
        self.speechManager = speechManager
        self.libraryStore = libraryStore
    }

    private var bookAudioTracks: [BookAudioTrack] {
        libraryStore?.audioTracks(for: viewModel.bookId) ?? []
    }

    private var palette: ThemePalette { settings.palette }

    private var isCurrentLocationBookmarked: Bool {
        annotationStore.existingBookmark(
            bookId: viewModel.bookId,
            format: .json,
            chapterIndex: viewModel.currentChapterIndex,
            blockId: viewModel.currentBlockId
        ) != nil
    }

    var body: some View {
        ZStack {
            palette.bgColor.ignoresSafeArea()

            if viewModel.isLoading {
                ProgressView("正在加载书籍...")
                    .foregroundStyle(palette.fgColor)
            } else if let error = viewModel.errorMessage {
                ContentUnavailableView(
                    "加载失败",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else if let book = viewModel.book, let chapter = viewModel.currentChapter {
                Group {
                    if settings.pageTurnStyle == .paged {
                        pagedReaderContent(book: book, chapter: chapter)
                    } else {
                        scrollReaderContent(book: book, chapter: chapter)
                    }
                }
                .onChange(of: viewModel.currentChapterIndex) { _, _ in
                    if speechManager.isActive {
                        startPreferredAudioOrSpeech(fromBlockId: nil)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 0) {
                        if speechManager.isActive {
                            SpeechPlayerBar(
                                speechManager: speechManager,
                                palette: palette,
                                bookAudioTracks: bookAudioTracks,
                                downloadingTrackId: libraryStore?.downloadingAudioTrackId,
                                isTrackCached: { track in
                                    libraryStore?.localAudioURL(for: track) != nil
                                },
                                onPlayHostedTrack: { track in
                                    playHostedAudioTrack(track)
                                },
                                onCacheHostedTrack: { track in
                                    Task { _ = try? await libraryStore?.cacheAudioTrack(bookId: viewModel.bookId, trackId: track.id) }
                                },
                                onSwitchToSystemTTS: {
                                    startSpeech(fromBlockId: viewModel.currentBlockId)
                                }
                            )
                        }
                        if chromeVisible {
                            bottomUnifiedBar(book: book, chapter: chapter)
                        }
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        .statusBarHidden(!chromeVisible)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("模式", selection: $settings.readingMode) {
                    ForEach(ReadingMode.allCases) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 156)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    toggleSpeechFromCurrentPosition()
                } label: {
                    Image(systemName: speechManager.isActive ? (speechManager.isPlaying ? "speaker.wave.2.fill" : "speaker.slash") : "headphones")
                        .foregroundStyle(speechManager.isActive ? palette.accentColor : .primary)
                }
                .accessibilityLabel("语音朗读")

                Button {
                    toggleCurrentBookmark()
                } label: {
                    Image(systemName: isCurrentLocationBookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(isCurrentLocationBookmarked ? palette.accentColor : .primary)
                }
                .accessibilityLabel("收藏书签")

                Menu {
                    Button {
                        showSearch = true
                    } label: {
                        Label("全书搜索", systemImage: "magnifyingglass")
                    }
                    Button {
                        showTOC = true
                    } label: {
                        Label("章节目录", systemImage: "list.bullet")
                    }
                    Button {
                        showAnnotations = true
                    } label: {
                        Label("书签、划线与笔记", systemImage: "highlighter")
                    }
                    Button {
                        settings.pageTurnStyle = settings.pageTurnStyle == .scroll ? .paged : .scroll
                    } label: {
                        Label(
                            settings.pageTurnStyle == .scroll ? "切换为左右翻页（Kindle）" : "切换为上下滚动",
                            systemImage: settings.pageTurnStyle == .scroll ? "book.pages" : "scroll"
                        )
                    }
                    Divider()
                    Button {
                        showSpeechSettings = true
                    } label: {
                        Label("语音质量与托管音频", systemImage: "waveform")
                    }
                    Button {
                        showSettings = true
                    } label: {
                        Label("排版与阅读设置", systemImage: "textformat.size")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多选项")
            }
        }
        .preferredColorScheme(settings.theme.colorScheme)
        .task {
            await viewModel.loadBook()
        }
        .onDisappear {
            viewModel.flushProgress()
            speechManager.onChapterFinished = nil
        }
        .sheet(isPresented: $showTOC) {
            if let book = viewModel.book {
                TOCSheetView(
                    book: book,
                    currentChapterIndex: viewModel.currentChapterIndex,
                    readingMode: settings.readingMode
                ) { idx in
                    viewModel.selectChapter(at: idx)
                }
            }
        }
        .sheet(isPresented: $showSearch) {
            if let book = viewModel.book {
                BookSearchSheet(book: book) { hit in
                    viewModel.selectChapter(at: hit.chapterIndex, scrollTo: hit.blockId)
                }
            }
        }
        .sheet(isPresented: $showAnnotations) {
            if let book = viewModel.book {
                AnnotationsSheetView(
                    bookId: viewModel.bookId,
                    bookTitle: book.title.zh.isEmpty ? book.title.en : book.title.zh,
                    format: .json,
                    annotationStore: annotationStore,
                    onJumpToBookmark: { bm in
                        viewModel.selectChapter(at: bm.chapterIndex, scrollTo: bm.blockId)
                    },
                    onJumpToHighlight: { hl in
                        viewModel.selectChapter(
                            at: hl.chapterIndex,
                            scrollTo: hl.blockId,
                            charOffset: hl.utf16Start,
                            charOffsetLanguage: hl.language
                        )
                    }
                )
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings)
        }
        .sheet(isPresented: $showSpeechSettings) {
            SpeechSettingsSheet(
                speechManager: speechManager,
                bookAudioTracks: bookAudioTracks,
                downloadingTrackId: libraryStore?.downloadingAudioTrackId,
                isTrackCached: { track in
                    libraryStore?.localAudioURL(for: track) != nil
                },
                onPlayHostedTrack: { track in
                    playHostedAudioTrack(track)
                },
                onCacheHostedTrack: { track in
                    Task { _ = try? await libraryStore?.cacheAudioTrack(bookId: viewModel.bookId, trackId: track.id) }
                },
                onSwitchToSystemTTS: {
                    startSpeech(fromBlockId: viewModel.currentBlockId)
                }
            )
        }
        .sheet(item: $activeFootnote) { fn in
            FootnoteSheetView(footnote: fn, settings: settings) { word in
                activeFootnote = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    lookupTerm = DictionaryTerm(term: word)
                }
            }
        }
        .sheet(item: $lookupTerm) { item in
            DictionaryLookupSheet(term: item.term)
        }
        .sheet(item: $pendingNoteDraft) { draft in
            NoteEditorSheet(quote: draft.quote) { color, note in
                saveHighlight(
                    blockId: draft.blockId,
                    language: draft.language,
                    range: draft.range,
                    quote: draft.quote,
                    color: color,
                    note: note
                )
            }
        }
        .sheet(item: $editingHighlight) { hl in
            NoteEditorSheet(highlight: hl) { newColor, newNote in
                annotationStore.updateHighlight(id: hl.id, color: newColor, note: newNote)
            } onDelete: {
                annotationStore.deleteHighlight(id: hl.id)
            }
        }
    }

    // MARK: - Scroll Mode

    @ViewBuilder
    private func scrollReaderContent(book: StructuredBook, chapter: BookChapter) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if viewModel.currentChapterIndex == 0 {
                        bookHeroHeader(book: book)
                    }

                    chapterHeader(book: book, chapter: chapter)
                        .id("chapter-top-\(chapter.id)")

                    ForEach(chapter.blocks) { block in
                        blockRow(block: block)
                            .id(block.id)
                    }

                    chapterFooterNav(chapter: chapter)
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 84)
            }
            .scrollPosition(id: $scrolledBlockId, anchor: .top)
            .onChange(of: scrolledBlockId) { _, topId in
                guard let topId else { return }
                if topId == "chapter-top-\(chapter.id)", let firstId = chapter.blocks.first?.id {
                    viewModel.recordVisibleBlock(firstId)
                    return
                }
                guard chapter.blocks.contains(where: { $0.id == topId }) else { return }
                viewModel.recordVisibleBlock(topId)
            }
            .onChange(of: viewModel.pendingScrollBlockId) { _, targetId in
                guard let targetId,
                      chapter.blocks.contains(where: { $0.id == targetId }) else { return }
                let anchor = scrollAnchor(
                    forBlockId: targetId,
                    charOffset: viewModel.pendingCharOffset,
                    charOffsetLanguage: viewModel.pendingCharOffsetLanguage,
                    charOffsetFraction: viewModel.pendingCharOffsetFraction,
                    in: chapter
                )
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(targetId, anchor: anchor)
                    }
                    viewModel.pendingScrollBlockId = nil
                    viewModel.pendingCharOffset = nil
                    viewModel.pendingCharOffsetLanguage = nil
                    viewModel.pendingCharOffsetFraction = nil
                }
            }
            .onChange(of: settings.readingMode) { _, _ in
                if let anchorId = viewModel.currentBlockId,
                   anchorId != chapter.blocks.first?.id {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        proxy.scrollTo(anchorId, anchor: .top)
                    }
                }
            }
            .onChange(of: speechManager.currentBlockId) { _, spokenBlockId in
                guard speechManager.isActive, let spokenBlockId else { return }
                viewModel.recordVisibleBlock(spokenBlockId)
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(spokenBlockId, anchor: .center)
                }
            }
            .onAppear {
                scrolledBlockId = nil
                if let targetId = viewModel.pendingScrollBlockId,
                   chapter.blocks.contains(where: { $0.id == targetId }) {
                    let anchor = scrollAnchor(
                        forBlockId: targetId,
                        charOffset: viewModel.pendingCharOffset,
                        charOffsetLanguage: viewModel.pendingCharOffsetLanguage,
                        charOffsetFraction: viewModel.pendingCharOffsetFraction,
                        in: chapter
                    )
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                        proxy.scrollTo(targetId, anchor: anchor)
                        viewModel.pendingScrollBlockId = nil
                        viewModel.pendingCharOffset = nil
                        viewModel.pendingCharOffsetLanguage = nil
                        viewModel.pendingCharOffsetFraction = nil
                    }
                }
            }
        }
        // Recreate ScrollView cleanly on every chapter switch so UIScrollView contentOffset & scrollbar reset to y = 0
        .id("\(chapter.id)-\(viewModel.scrollResetVersion)")
    }

    // MARK: - Kindle-Style Paged Mode

    @ViewBuilder
    private func pagedReaderContent(book: StructuredBook, chapter: BookChapter) -> some View {
        GeometryReader { geo in
            ZStack {
                TabView(selection: $currentPageIndex) {
                    ForEach(pagedChapters) { page in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 0) {
                                if page.includesHeader {
                                    if viewModel.currentChapterIndex == 0 {
                                        bookHeroHeader(book: book)
                                    }
                                    chapterHeader(book: book, chapter: chapter)
                                }

                                ForEach(page.items) { pageItem in
                                    blockRow(
                                        block: pageItem.block,
                                        enUTF16Offset: pageItem.enUTF16Offset,
                                        zhUTF16Offset: pageItem.zhUTF16Offset
                                    )
                                }

                                if page.index == pagedChapters.count - 1 {
                                    chapterFooterNav(chapter: chapter)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                            .padding(.bottom, 24)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height - 8, alignment: .topLeading)
                            .background {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture { location in
                                        guard activeSelectionCount == 0 else { return }
                                        handlePagedAreaTap(x: location.x, width: geo.size.width)
                                    }
                            }
                        }
                        .tag(page.index)
                        .id("\(chapter.id)-page-\(page.index)")
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .onAppear {
                repaginate(
                    chapter: chapter,
                    size: geo.size,
                    anchorBlockId: viewModel.pendingScrollBlockId ?? viewModel.currentBlockId,
                    anchorCharOffset: viewModel.pendingCharOffset ?? viewModel.currentCharOffset,
                    anchorCharLanguage: viewModel.pendingCharOffsetLanguage ?? viewModel.currentCharOffsetLanguage,
                    anchorCharFraction: viewModel.pendingCharOffsetFraction ?? viewModel.currentCharOffsetFraction
                )
                viewModel.pendingScrollBlockId = nil
                viewModel.pendingCharOffset = nil
                viewModel.pendingCharOffsetLanguage = nil
                viewModel.pendingCharOffsetFraction = nil
            }
            .onChange(of: geo.size) { _, newSize in
                guard abs(newSize.width - lastViewportSize.width) > 4 || abs(newSize.height - lastViewportSize.height) > 20 else { return }
                repaginate(
                    chapter: chapter,
                    size: newSize,
                    anchorBlockId: viewModel.currentBlockId,
                    anchorCharOffset: viewModel.currentCharOffset,
                    anchorCharLanguage: viewModel.currentCharOffsetLanguage,
                    anchorCharFraction: viewModel.currentCharOffsetFraction
                )
            }
            .onChange(of: chapter.id) { _, _ in
                repaginate(
                    chapter: chapter,
                    size: geo.size,
                    anchorBlockId: viewModel.pendingScrollBlockId ?? viewModel.currentBlockId,
                    anchorCharOffset: viewModel.pendingCharOffset ?? viewModel.currentCharOffset,
                    anchorCharLanguage: viewModel.pendingCharOffsetLanguage ?? viewModel.currentCharOffsetLanguage,
                    anchorCharFraction: viewModel.pendingCharOffsetFraction ?? viewModel.currentCharOffsetFraction
                )
                viewModel.pendingScrollBlockId = nil
                viewModel.pendingCharOffset = nil
                viewModel.pendingCharOffsetLanguage = nil
                viewModel.pendingCharOffsetFraction = nil
            }
            .onChange(of: paginationSignature) { _, _ in
                repaginate(
                    chapter: chapter,
                    size: geo.size,
                    anchorBlockId: viewModel.currentBlockId,
                    anchorCharOffset: viewModel.currentCharOffset,
                    anchorCharLanguage: viewModel.currentCharOffsetLanguage,
                    anchorCharFraction: viewModel.currentCharOffsetFraction
                )
            }
            .onChange(of: currentPageIndex) { _, newPage in
                guard newPage >= 0 && newPage < pagedChapters.count,
                      let firstItem = pagedChapters[newPage].items.first else { return }
                let lang = settings.readingMode == .zh ? "zh" : "en"
                let offset = settings.readingMode == .zh ? firstItem.zhUTF16Offset : firstItem.enUTF16Offset
                viewModel.recordVisibleBlock(firstItem.block.id, charOffset: offset, language: lang)
            }
            .onChange(of: viewModel.pendingScrollBlockId) { _, targetId in
                guard let targetId else { return }
                let idx = JSONPaginationEngine.pageIndex(
                    in: pagedChapters,
                    containing: targetId,
                    charOffset: viewModel.pendingCharOffset,
                    charOffsetLanguage: viewModel.pendingCharOffsetLanguage,
                    charOffsetFraction: viewModel.pendingCharOffsetFraction,
                    isChineseOffset: settings.readingMode == .zh
                )
                withAnimation(.easeInOut(duration: 0.22)) {
                    currentPageIndex = idx
                }
                viewModel.pendingScrollBlockId = nil
                viewModel.pendingCharOffset = nil
                viewModel.pendingCharOffsetLanguage = nil
                viewModel.pendingCharOffsetFraction = nil
            }
            .onChange(of: speechManager.currentBlockId) { _, spokenBlockId in
                guard speechManager.isActive, let spokenBlockId else { return }
                viewModel.recordVisibleBlock(spokenBlockId)
                let idx = JSONPaginationEngine.pageIndex(in: pagedChapters, containing: spokenBlockId)
                if idx != currentPageIndex {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        currentPageIndex = idx
                    }
                }
            }
        }
    }

    private var paginationSignature: String {
        "\(settings.readingMode.rawValue)|\(settings.fontFamily.rawValue)|\(settings.baseFontSize)|\(settings.enToZhScale)|\(settings.lineSpacingMultiplier)"
    }

    private func repaginate(
        chapter: BookChapter,
        size: CGSize,
        anchorBlockId: String?,
        anchorCharOffset: Int? = nil,
        anchorCharLanguage: String? = nil,
        anchorCharFraction: Double? = nil
    ) {
        guard size.width > 100 && size.height > 100 else { return }
        lastViewportSize = size
        let spec = JSONPaginationEngine.LayoutSpec(
            viewportWidth: size.width,
            viewportHeight: size.height,
            readingMode: settings.readingMode,
            fontFamily: settings.fontFamily,
            englishFontSize: settings.englishFontSize,
            chineseFontSize: settings.chineseFontSize,
            lineSpacingMultiplier: settings.lineSpacingMultiplier,
            paragraphSpacing: CGFloat(settings.paragraphSpacing),
            isFirstChapter: viewModel.currentChapterIndex == 0
        )
        let pages = JSONPaginationEngine.cachedPaginate(bookId: viewModel.bookId, chapter: chapter, spec: spec)
        pagedChapters = pages
        if viewModel.pendingLandOnLastPage {
            viewModel.pendingLandOnLastPage = false
            currentPageIndex = max(0, pages.count - 1)
        } else {
            let targetPage = JSONPaginationEngine.pageIndex(
                in: pages,
                containing: anchorBlockId,
                charOffset: anchorCharOffset,
                charOffsetLanguage: anchorCharLanguage,
                charOffsetFraction: anchorCharFraction,
                isChineseOffset: settings.readingMode == .zh
            )
            currentPageIndex = max(0, min(targetPage, pages.count - 1))
        }
    }

    private func scrollAnchor(
        forBlockId blockId: String,
        charOffset: Int?,
        charOffsetLanguage: String?,
        charOffsetFraction: Double?,
        in chapter: BookChapter
    ) -> UnitPoint {
        let ratio: Double
        if let frac = charOffsetFraction, frac > 0 {
            ratio = frac
        } else if let charOffset, charOffset > 0,
                  let block = chapter.blocks.first(where: { $0.id == blockId }) {
            let refText = (charOffsetLanguage ?? (settings.readingMode == .zh ? "zh" : "en")) == "zh" ? block.zh : block.en
            let refLen = max(1, (refText as NSString).length)
            ratio = Double(charOffset) / Double(refLen)
        } else {
            return .top
        }
        if ratio >= 0.65 { return .bottom }
        if ratio >= 0.28 { return .center }
        return .top
    }

    private func handlePagedAreaTap(x: CGFloat, width: CGFloat) {
        switch KindleTapZone.classify(x: x, width: width) {
        case .previousPage:
            turnToPreviousPage()
        case .nextPage:
            turnToNextPage()
        case .center:
            withAnimation(.easeInOut(duration: 0.2)) {
                chromeVisible.toggle()
            }
        }
    }

    private func turnToPreviousPage() {
        if currentPageIndex > 0 {
            withAnimation(.easeInOut(duration: 0.2)) {
                currentPageIndex -= 1
            }
        } else if viewModel.hasPreviousChapter {
            viewModel.goToPreviousChapter(landOnLastPage: true)
        }
    }

    private func turnToNextPage() {
        if currentPageIndex + 1 < pagedChapters.count {
            withAnimation(.easeInOut(duration: 0.2)) {
                currentPageIndex += 1
            }
        } else if viewModel.hasNextChapter {
            viewModel.goToNextChapter()
        }
    }

    // MARK: - Shared Row & Bars

    private func blockRow(block: BookBlock, enUTF16Offset: Int = 0, zhUTF16Offset: Int = 0) -> some View {
        let rawEnHighlights = annotationStore.highlights(for: viewModel.bookId, blockId: block.id, language: "en", format: .json)
        let rawZhHighlights = annotationStore.highlights(for: viewModel.bookId, blockId: block.id, language: "zh", format: .json)
        let sliceEnHighlights = translateHighlights(rawEnHighlights, offset: enUTF16Offset, sliceLen: (block.en as NSString).length)
        let sliceZhHighlights = translateHighlights(rawZhHighlights, offset: zhUTF16Offset, sliceLen: (block.zh as NSString).length)

        return BlockRowView(
            block: block,
            settings: settings,
            activeSpeechLanguage: speechManager.isActive && speechManager.currentBlockId == block.id
                ? speechManager.currentLanguage
                : nil,
            enHighlights: sliceEnHighlights,
            zhHighlights: sliceZhHighlights,
            onWordTap: { word in
                lookupTerm = DictionaryTerm(term: word)
            },
            onFootnoteTap: { fnId in
                if let fn = viewModel.footnote(for: fnId) {
                    activeFootnote = fn
                }
            },
            onBackgroundTap: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    chromeVisible.toggle()
                }
            },
            onSideTap: settings.pageTurnStyle == .paged ? { delta in
                if delta < 0 {
                    turnToPreviousPage()
                } else if delta > 0 {
                    turnToNextPage()
                }
            } : nil,
            onSpeakFromHere: {
                startSpeech(fromBlockId: block.id)
            },
            onCreateHighlight: { lang, range, quote, color in
                let offset = lang == "en" ? enUTF16Offset : zhUTF16Offset
                let adjustedRange = NSRange(location: range.location + offset, length: range.length)
                saveHighlight(
                    blockId: block.id,
                    language: lang,
                    range: adjustedRange,
                    quote: quote,
                    color: color,
                    note: ""
                )
            },
            onCreateNote: { lang, range, quote in
                let offset = lang == "en" ? enUTF16Offset : zhUTF16Offset
                let adjustedRange = NSRange(location: range.location + offset, length: range.length)
                pendingNoteDraft = PendingNoteDraft(
                    blockId: block.id,
                    language: lang,
                    range: adjustedRange,
                    quote: quote
                )
            },
            onTapHighlight: { hl in
                editingHighlight = hl
            },
            onSelectionStateChanged: { isSelecting in
                activeSelectionCount = max(0, activeSelectionCount + (isSelecting ? 1 : -1))
            }
        )
    }

    private func translateHighlights(_ items: [TextHighlight], offset: Int, sliceLen: Int) -> [TextHighlight] {
        guard offset > 0 else { return items }
        return items.compactMap { hl in
            let localStart = hl.utf16Start - offset
            let localEnd = localStart + hl.utf16Length
            guard localEnd > 0 && localStart < sliceLen else { return nil }
            let clampedStart = max(0, localStart)
            let clampedLen = min(sliceLen, localEnd) - clampedStart
            guard clampedLen > 0 else { return nil }
            return TextHighlight(
                id: hl.id,
                bookId: hl.bookId,
                chapterIndex: hl.chapterIndex,
                chapterId: hl.chapterId,
                chapterTitle: hl.chapterTitle,
                blockId: hl.blockId,
                language: hl.language,
                utf16Start: clampedStart,
                utf16Length: clampedLen,
                color: hl.color,
                quote: hl.quote,
                note: hl.note,
                createdAt: hl.createdAt,
                updatedAt: hl.updatedAt
            )
        }
    }

    private func bottomUnifiedBar(book: StructuredBook, chapter: BookChapter) -> some View {
        let isPaged = settings.pageTurnStyle == .paged
        let pageInfo = isPaged && !pagedChapters.isEmpty
            ? "第 \(currentPageIndex + 1)/\(pagedChapters.count) 页 · "
            : ""
        return UnifiedReaderBottomBar(
            title: settings.readingMode == .en ? chapter.title.en : chapter.title.zh,
            subtitle: "\(pageInfo)\(viewModel.currentChapterIndex + 1)/\(book.chapters.count) 章 · \(Int(round(viewModel.overallProgressFraction * 100)))%\(settings.tapWordLookupEnabled ? " · 点词查词" : "")",
            palette: palette,
            hasPrevious: isPaged ? (currentPageIndex > 0 || viewModel.hasPreviousChapter) : viewModel.hasPreviousChapter,
            hasNext: isPaged ? (currentPageIndex + 1 < pagedChapters.count || viewModel.hasNextChapter) : viewModel.hasNextChapter,
            onPrevious: {
                if isPaged { turnToPreviousPage() } else { viewModel.goToPreviousChapter() }
            },
            onNext: {
                if isPaged { turnToNextPage() } else { viewModel.goToNextChapter() }
            },
            onTitleTap: { showTOC = true }
        )
    }

    private func toggleCurrentBookmark() {
        guard let chapter = viewModel.currentChapter else { return }
        let blockId = viewModel.currentBlockId ?? chapter.blocks.first?.id
        let block = chapter.blocks.first { $0.id == blockId } ?? chapter.blocks.first
        let snippet = settings.readingMode == .en ? (block?.en ?? "") : (block?.zh ?? block?.en ?? "")
        let title = settings.readingMode == .en ? chapter.title.en : chapter.title.zh

        annotationStore.toggleBookmark(
            bookId: viewModel.bookId,
            format: .json,
            chapterIndex: viewModel.currentChapterIndex,
            chapterId: chapter.id,
            blockId: blockId,
            title: title,
            snippet: SpeechTextCleaner.cleanForSpeech(snippet)
        )
    }

    private func saveHighlight(
        blockId: String,
        language: String,
        range: NSRange,
        quote: String,
        color: HighlightColor,
        note: String
    ) {
        guard let chapter = viewModel.currentChapter else { return }
        let chTitle = settings.readingMode == .en ? chapter.title.en : chapter.title.zh
        annotationStore.addHighlight(
            bookId: viewModel.bookId,
            format: .json,
            chapterIndex: viewModel.currentChapterIndex,
            chapterId: chapter.id,
            chapterTitle: chTitle,
            blockId: blockId,
            language: language,
            range: range,
            color: color,
            quote: quote,
            note: note
        )
    }

    private func toggleSpeechFromCurrentPosition() {
        if speechManager.isActive {
            speechManager.togglePlayPause()
        } else {
            startPreferredAudioOrSpeech(fromBlockId: viewModel.currentBlockId, syncReadingMode: true)
        }
    }

    private func startPreferredAudioOrSpeech(fromBlockId blockId: String?, syncReadingMode: Bool = false) {
        let mode = syncReadingMode ? SpeechLanguageMode(from: settings.readingMode) : speechManager.languageMode
        if speechManager.preferHostedAudio,
           let chapter = viewModel.currentChapter,
           let track = libraryStore?.matchingAudioTrack(
               bookId: viewModel.bookId,
               chapterId: chapter.id,
               chapterIndex: viewModel.currentChapterIndex,
               preferredMode: mode
           ) {
            playHostedAudioTrack(track)
            return
        }
        startSpeech(fromBlockId: blockId, syncReadingMode: syncReadingMode)
    }

    private func playHostedAudioTrack(_ track: BookAudioTrack) {
        guard let book = viewModel.book,
              let resolved = libraryStore?.resolveAudioPlaybackSource(for: track) else {
            startSpeech(fromBlockId: viewModel.currentBlockId)
            return
        }
        let chapterTitle = viewModel.currentChapter.map {
            settings.readingMode == .en ? $0.title.en : $0.title.zh
        } ?? track.title

        speechManager.onChapterFinished = { [weak viewModel] in
            guard let viewModel, viewModel.hasNextChapter else {
                speechManager.stop()
                return
            }
            viewModel.goToNextChapter()
        }

        speechManager.startHostedAudio(
            bookTitle: book.title.zh.isEmpty ? book.title.en : book.title.zh,
            chapterTitle: chapterTitle,
            author: book.author.zh.isEmpty ? book.author.en : book.author.zh,
            track: track,
            url: resolved.url,
            headers: resolved.headers,
            isLocal: resolved.isLocal
        )
    }

    private func startSpeech(fromBlockId blockId: String?, syncReadingMode: Bool = false) {
        guard let book = viewModel.book, let chapter = viewModel.currentChapter else { return }
        let speakables = chapter.blocks
            .filter { $0.type != .divider }
            .map { SpeakableBlock(id: $0.id, en: $0.en, zh: $0.zh) }

        speechManager.onChapterFinished = { [weak viewModel] in
            guard let viewModel, viewModel.hasNextChapter else {
                speechManager.stop()
                return
            }
            viewModel.goToNextChapter()
        }

        speechManager.start(
            bookTitle: book.title.zh.isEmpty ? book.title.en : book.title.zh,
            chapterTitle: settings.readingMode == .en ? chapter.title.en : chapter.title.zh,
            author: book.author.zh.isEmpty ? book.author.en : book.author.zh,
            blocks: speakables,
            startingAtBlockId: blockId,
            preferredMode: syncReadingMode ? SpeechLanguageMode(from: settings.readingMode) : nil
        )
    }

    private func bookHeroHeader(book: StructuredBook) -> some View {
        VStack(spacing: 8) {
            if settings.readingMode != .zh {
                Text(book.title.en)
                    .font(.system(size: settings.englishFontSize * 1.45, weight: .bold, design: .serif))
                    .foregroundStyle(palette.fgColor)
                    .multilineTextAlignment(.center)
            }
            if settings.readingMode != .en {
                Text(book.title.zh)
                    .font(.system(size: settings.chineseFontSize * 1.35, weight: .bold))
                    .foregroundStyle(palette.fgColor)
                    .multilineTextAlignment(.center)
            }
            Text("\(book.author.zh) · \(book.author.en)")
                .font(.subheadline)
                .foregroundStyle(palette.mutedColor)
                .padding(.top, 2)
            if let edition = book.edition, !edition.isEmpty {
                Text(edition)
                    .font(.caption)
                    .foregroundStyle(palette.mutedColor)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) {
            Divider().overlay(palette.borderColor)
        }
        .padding(.bottom, 18)
    }

    private func chapterHeader(book: StructuredBook, chapter: BookChapter) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let part = book.part(for: chapter.partId) {
                Text(settings.readingMode == .en ? part.en : (settings.readingMode == .zh ? part.zh : "\(part.en) · \(part.zh)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accentColor)
                    .textCase(.uppercase)
            }
            if settings.readingMode != .zh {
                Text(chapter.title.en)
                    .font(.system(size: settings.englishFontSize * 1.32, weight: .bold, design: .serif))
                    .foregroundStyle(palette.fgColor)
            }
            if settings.readingMode != .en {
                Text(chapter.title.zh)
                    .font(.system(size: settings.chineseFontSize * 1.18, weight: .semibold))
                    .foregroundStyle(settings.readingMode == .bilingual ? palette.mutedColor : palette.fgColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) {
            Divider().overlay(palette.borderColor)
        }
        .padding(.bottom, 20)
    }

    private func chapterFooterNav(chapter: BookChapter) -> some View {
        HStack(spacing: 12) {
            Button {
                viewModel.goToPreviousChapter()
            } label: {
                Label("上一章", systemImage: "chevron.left")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(palette.secondaryBgColor, in: RoundedRectangle(cornerRadius: 10))
            }
            .disabled(!viewModel.hasPreviousChapter)
            .opacity(viewModel.hasPreviousChapter ? 1 : 0.4)

            Button {
                viewModel.goToNextChapter()
            } label: {
                HStack(spacing: 4) {
                    Text("下一章")
                    Image(systemName: "chevron.right")
                }
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(palette.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(palette.accentColor)
            }
            .disabled(!viewModel.hasNextChapter)
            .opacity(viewModel.hasNextChapter ? 1 : 0.4)
        }
        .padding(.top, 20)
    }
}
