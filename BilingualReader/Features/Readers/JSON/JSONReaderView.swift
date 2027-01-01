import SwiftUI

struct JSONReaderView: View {
    @State var viewModel: JSONReaderViewModel
    @Bindable var settings: ReaderSettings
    @Bindable var annotationStore: AnnotationStore
    @Bindable var speechManager: SpeechPlaybackManager
    var libraryStore: LibraryStore? = nil

    @State var scrolledBlockId: String?
    @State var currentPageIndex: Int = 0
    @State var pagedChapters: [JSONChapterPage] = []
    @State var lastViewportSize: CGSize = .zero

    @State private var showTOC = false
    @State private var showSearch = false
    @State private var showSettings = false
    @State private var showSpeechSettings = false
    @State private var showAnnotations = false
    @State private var activeFootnote: BookFootnote?
    @State private var lookupTerm: DictionaryTerm?
    @State private var pendingNoteDraft: PendingNoteDraft?
    @State private var editingHighlight: TextHighlight?
    @State var chromeVisible = true
    @State var activeSelectionCount = 0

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

    var palette: ThemePalette { settings.palette }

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
                SpeechToolbarButton(
                    speechManager: speechManager,
                    accentColor: palette.accentColor,
                    action: toggleSpeechFromCurrentPosition
                )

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
                    bookTitle: book.title.preferredChinese,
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

    // MARK: - Shared Row & Bars

    func blockRow(block: BookBlock, enUTF16Offset: Int = 0, zhUTF16Offset: Int = 0) -> some View {
        let rawEnHighlights = annotationStore.highlights(for: viewModel.bookId, blockId: block.id, language: "en", format: .json)
        let rawZhHighlights = annotationStore.highlights(for: viewModel.bookId, blockId: block.id, language: "zh", format: .json)
        let sliceEnHighlights = rawEnHighlights.sliced(offset: enUTF16Offset, sliceLength: (block.en as NSString).length)
        let sliceZhHighlights = rawZhHighlights.sliced(offset: zhUTF16Offset, sliceLength: (block.zh as NSString).length)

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

    private func bottomUnifiedBar(book: StructuredBook, chapter: BookChapter) -> some View {
        let isPaged = settings.pageTurnStyle == .paged
        let pageInfo = isPaged && !pagedChapters.isEmpty
            ? "第 \(currentPageIndex + 1)/\(pagedChapters.count) 页 · "
            : ""
        return UnifiedReaderBottomBar(
            title: chapter.title.text(for: settings.readingMode),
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
        let title = chapter.title.text(for: settings.readingMode)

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
        let chTitle = chapter.title.text(for: settings.readingMode)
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

}
