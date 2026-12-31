import SwiftUI

struct JSONReaderView: View {
    @State private var viewModel: JSONReaderViewModel
    @Bindable var settings: ReaderSettings
    @Bindable var speechManager: SpeechPlaybackManager

    @State private var showTOC = false
    @State private var showSettings = false
    @State private var activeFootnote: BookFootnote?
    @State private var lookupTerm: DictionaryTerm?
    @State private var chromeVisible = true

    init(
        bookId: String,
        fileURL: URL,
        settings: ReaderSettings,
        progressStore: ProgressStore,
        speechManager: SpeechPlaybackManager
    ) {
        self._viewModel = State(
            initialValue: JSONReaderViewModel(bookId: bookId, fileURL: fileURL, progressStore: progressStore)
        )
        self.settings = settings
        self.speechManager = speechManager
    }

    private var palette: ThemePalette { settings.palette }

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
                readerContent(book: book, chapter: chapter)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("模式", selection: $settings.readingMode) {
                    ForEach(ReadingMode.allCases) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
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
                    showTOC = true
                } label: {
                    Image(systemName: "list.bullet")
                }
                .accessibilityLabel("目录")

                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "textformat.size")
                }
                .accessibilityLabel("阅读设置")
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
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings)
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
    }

    @ViewBuilder
    private func readerContent(book: StructuredBook, chapter: BookChapter) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // Top book hero on frontmatter / first chapter
                    if viewModel.currentChapterIndex == 0 {
                        bookHeroHeader(book: book)
                    }

                    // Chapter header
                    chapterHeader(book: book, chapter: chapter)
                        .id("chapter-top-\(chapter.id)")

                    // Content blocks
                    ForEach(chapter.blocks) { block in
                        BlockRowView(
                            block: block,
                            settings: settings,
                            activeSpeechLanguage: speechManager.isActive && speechManager.currentBlockId == block.id
                                ? speechManager.currentLanguage
                                : nil,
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
                            onSpeakFromHere: {
                                startSpeech(fromBlockId: block.id)
                            }
                        )
                        .id(block.id)
                        .onAppear {
                            viewModel.recordVisibleBlock(block.id)
                        }
                    }

                    // Chapter footer navigation
                    chapterFooterNav(chapter: chapter)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 76)
            }
            .onChange(of: viewModel.pendingScrollBlockId) { _, targetId in
                guard let targetId else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(targetId, anchor: .top)
                    }
                    viewModel.pendingScrollBlockId = nil
                }
            }
            .onChange(of: settings.readingMode) { _, _ in
                if let anchorId = viewModel.currentBlockId {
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
            .onChange(of: viewModel.currentChapterIndex) { _, _ in
                if speechManager.isActive {
                    startSpeech(fromBlockId: nil)
                }
            }
            .onAppear {
                if let targetId = viewModel.pendingScrollBlockId {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        proxy.scrollTo(targetId, anchor: .top)
                        viewModel.pendingScrollBlockId = nil
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if speechManager.isActive {
                    SpeechPlayerBar(speechManager: speechManager, palette: palette)
                }
                if chromeVisible {
                    bottomStatusBar(book: book, chapter: chapter)
                }
            }
        }
    }

    private func toggleSpeechFromCurrentPosition() {
        if speechManager.isActive {
            speechManager.togglePlayPause()
        } else {
            startSpeech(fromBlockId: viewModel.currentBlockId, syncReadingMode: true)
        }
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

    private func bottomStatusBar(book: StructuredBook, chapter: BookChapter) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(palette.borderColor)
            HStack(spacing: 12) {
                Button {
                    viewModel.goToPreviousChapter()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 28, height: 28)
                }
                .disabled(!viewModel.hasPreviousChapter)

                VStack(spacing: 2) {
                    Text(settings.readingMode == .en ? chapter.title.en : chapter.title.zh)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(palette.fgColor)
                    HStack(spacing: 8) {
                        Text("\(viewModel.currentChapterIndex + 1)/\(book.chapters.count) 章")
                        Text("·")
                        Text("\(Int(round(viewModel.overallProgressFraction * 100)))%")
                        if settings.tapWordLookupEnabled {
                            Text("· 点词查词")
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.mutedColor)
                }
                .frame(maxWidth: .infinity)
                .onTapGesture {
                    showTOC = true
                }

                Button {
                    viewModel.goToNextChapter()
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 28, height: 28)
                }
                .disabled(!viewModel.hasNextChapter)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }
}
