import SwiftUI

struct MarkdownReaderView: View {
    enum ViewStyle: String, CaseIterable, Identifiable {
        case rendered = "阅读"
        case source = "源码"
        var id: String { rawValue }
    }

    let bookId: String
    let title: String
    let fileURL: URL
    @Bindable var settings: ReaderSettings
    let progressStore: ProgressStore
    @Bindable var annotationStore: AnnotationStore
    @Bindable var speechManager: SpeechPlaybackManager
    var libraryStore: LibraryStore? = nil

    @State private var rawText: String = ""
    @State private var document: ParsedMarkdownDocument?
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var viewStyle: ViewStyle = .rendered
    @State private var showTOC = false
    @State private var showAnnotations = false
    @State private var showSettings = false
    @State private var pendingScrollId: String?
    @State private var scrolledNodeId: String?
    @State private var currentVisibleId: String?
    @State private var lookupTerm: DictionaryTerm?
    @State private var activeFootnote: BookFootnote?
    @State private var searchQuery: String = ""
    @State private var copiedSource = false
    @State private var chromeVisible = true

    private var palette: ThemePalette { settings.palette }

    var body: some View {
        ZStack {
            palette.bgColor.ignoresSafeArea()

            if isLoading {
                ProgressView("正在解析 Markdown...")
            } else if let error = errorMessage {
                ContentUnavailableView(
                    "无法加载 Markdown",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else {
                switch viewStyle {
                case .rendered:
                    if let doc = document {
                        renderedView(doc: doc)
                    }
                case .source:
                    sourceCodeView
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        .statusBarHidden(!chromeVisible)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("视图", selection: $viewStyle) {
                    ForEach(ViewStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 136)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if viewStyle == .rendered {
                    Button {
                        toggleMarkdownSpeech()
                    } label: {
                        Image(systemName: speechManager.isActive ? (speechManager.isPlaying ? "speaker.wave.2.fill" : "speaker.slash") : "headphones")
                            .foregroundStyle(speechManager.isActive ? palette.accentColor : .primary)
                    }
                    .accessibilityLabel("语音朗读")

                    Button {
                        toggleCurrentMarkdownBookmark()
                    } label: {
                        let bookmarked = annotationStore.existingBookmark(
                            bookId: bookId,
                            format: .markdown,
                            chapterIndex: 0,
                            blockId: currentVisibleId
                        ) != nil
                        Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(bookmarked ? palette.accentColor : .primary)
                    }
                    .accessibilityLabel("收藏书签")
                }

                Menu {
                    if viewStyle == .rendered {
                        Button {
                            showTOC = true
                        } label: {
                            Label("Markdown 目录", systemImage: "list.bullet")
                        }
                        Button {
                            showAnnotations = true
                        } label: {
                            Label("书签与笔记", systemImage: "bookmark")
                        }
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
        .preferredColorScheme(settings.theme.colorScheme)
        .task {
            await loadMarkdown()
        }
        .onDisappear {
            progressStore.flush()
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings)
        }
        .sheet(isPresented: $showAnnotations) {
            AnnotationsSheetView(
                bookId: bookId,
                bookTitle: title,
                format: .markdown,
                annotationStore: annotationStore,
                onJumpToBookmark: { bm in
                    pendingScrollId = bm.blockId
                }
            )
        }
        .sheet(isPresented: $showTOC) {
            if let doc = document {
                NavigationStack {
                    List(doc.headings, id: \.id) { heading in
                        Button {
                            pendingScrollId = heading.id
                            showTOC = false
                        } label: {
                            Text(heading.title)
                                .font(heading.level <= 2 ? .subheadline.bold() : .subheadline)
                                .padding(.leading, CGFloat(max(0, heading.level - 1) * 12))
                        }
                        .buttonStyle(.plain)
                    }
                    .navigationTitle("Markdown 目录")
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
        .sheet(item: $lookupTerm) { item in
            DictionaryLookupSheet(term: item.term)
        }
        .sheet(item: $activeFootnote) { fn in
            FootnoteSheetView(footnote: fn, settings: settings) { word in
                activeFootnote = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    lookupTerm = DictionaryTerm(term: word)
                }
            }
        }
    }

    @ViewBuilder
    private func renderedView(doc: ParsedMarkdownDocument) -> some View {
        let filteredNodes = doc.nodes.filter { shouldDisplay(node: $0) }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(filteredNodes) { node in
                        let isSpeakingNode = speechManager.isActive && speechManager.currentBlockId == node.id
                        markdownNodeView(node: node, doc: doc)
                            .padding(isSpeakingNode ? 6 : 0)
                            .background(isSpeakingNode ? palette.accentColor.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(isSpeakingNode ? palette.accentColor.opacity(0.35) : .clear, lineWidth: 1)
                            )
                            .id(node.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .padding(.bottom, 64)
            }
            .scrollPosition(id: $scrolledNodeId, anchor: .top)
            .onChange(of: scrolledNodeId) { _, topId in
                guard let topId else { return }
                currentVisibleId = topId
                saveProgress(nodeId: topId, totalNodes: filteredNodes.count, nodes: filteredNodes)
            }
            .onChange(of: pendingScrollId) { _, target in
                guard let target else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation {
                        proxy.scrollTo(target, anchor: .top)
                    }
                    scrolledNodeId = target
                    pendingScrollId = nil
                }
            }
            .onChange(of: speechManager.currentBlockId) { _, spokenId in
                guard speechManager.isActive, let spokenId else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(spokenId, anchor: .center)
                }
            }
            .onAppear {
                if let saved = progressStore.progress(for: bookId, format: .markdown),
                   let savedId = saved.blockId {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        proxy.scrollTo(savedId, anchor: .top)
                        scrolledNodeId = savedId
                        currentVisibleId = savedId
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if speechManager.isActive {
                    SpeechPlayerBar(
                        speechManager: speechManager,
                        palette: palette,
                        bookAudioTracks: libraryStore?.audioTracks(for: bookId) ?? [],
                        downloadingTrackId: libraryStore?.downloadingAudioTrackId,
                        isTrackCached: { track in libraryStore?.localAudioURL(for: track) != nil },
                        onPlayHostedTrack: { track in
                            guard let resolved = libraryStore?.resolveAudioPlaybackSource(for: track) else { return }
                            speechManager.onChapterFinished = nil
                            speechManager.startHostedAudio(
                                bookTitle: title,
                                chapterTitle: track.title,
                                author: "",
                                track: track,
                                url: resolved.url,
                                headers: resolved.headers,
                                isLocal: resolved.isLocal
                            )
                        },
                        onCacheHostedTrack: { track in
                            Task { _ = try? await libraryStore?.cacheAudioTrack(bookId: bookId, trackId: track.id) }
                        },
                        onSwitchToSystemTTS: {
                            startMarkdownSpeech()
                        }
                    )
                }
                if chromeVisible {
                    HStack(spacing: 12) {
                        Picker("语言", selection: $settings.readingMode) {
                            ForEach(ReadingMode.allCases) { mode in
                                Text(mode.shortLabel).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 156)

                        Spacer()

                        Button {
                            showTOC = true
                        } label: {
                            Text("MD · \(doc.headings.count) 节")
                                .font(.caption2)
                                .foregroundStyle(palette.mutedColor)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                }
            }
        }
    }

    private func toggleCurrentMarkdownBookmark() {
        let nodeId = currentVisibleId ?? document?.nodes.first?.id
        annotationStore.toggleBookmark(
            bookId: bookId,
            format: .markdown,
            chapterIndex: 0,
            chapterId: nil,
            blockId: nodeId,
            title: title,
            snippet: "Markdown 位置 \(nodeId ?? "")"
        )
    }

    private func toggleMarkdownSpeech() {
        if speechManager.isActive {
            speechManager.togglePlayPause()
            return
        }
        startMarkdownSpeech()
    }

    private func startMarkdownSpeech() {
        guard let doc = document else { return }
        let speakables: [SpeakableBlock] = doc.nodes.compactMap { node in
            switch node.kind {
            case .heading(_, let text):
                return SpeakableBlock(id: node.id, en: "", zh: text)
            case .blockquote(let text):
                return SpeakableBlock(id: node.id, en: text, zh: "")
            case .paragraph(let text), .listItem(let text):
                return SpeakableBlock(id: node.id, en: "", zh: text)
            case .horizontalRule:
                return nil
            }
        }
        speechManager.onChapterFinished = nil
        speechManager.start(
            bookTitle: title,
            chapterTitle: doc.title.isEmpty ? title : doc.title,
            author: "",
            blocks: speakables,
            startingAtBlockId: currentVisibleId,
            preferredMode: SpeechLanguageMode(from: settings.readingMode)
        )
    }

    @ViewBuilder
    private func markdownNodeView(node: MarkdownNode, doc: ParsedMarkdownDocument) -> some View {
        switch node.kind {
        case .heading(let level, let text):
            let multiplier: CGFloat = level == 1 ? 1.45 : (level == 2 ? 1.28 : 1.12)
            Text(text)
                .font(.system(size: settings.chineseFontSize * multiplier, weight: .bold))
                .foregroundStyle(palette.fgColor)
                .padding(.top, level <= 2 ? 14 : 8)

        case .horizontalRule:
            Divider()
                .overlay(palette.borderColor)
                .padding(.vertical, 6)

        case .blockquote(let text):
            let fontSize = settings.englishFontSize
            let lineSpacing = max(2, fontSize * CGFloat(settings.lineSpacingMultiplier - 1.0) * 0.72)
            let style = InlineMarkupParser.StyleConfig(
                baseFont: settings.fontFamily.englishFont(size: fontSize),
                italicFont: settings.fontFamily.englishFont(size: fontSize, italic: true),
                boldFont: settings.fontFamily.englishFont(size: fontSize, bold: true),
                boldItalicFont: settings.fontFamily.englishFont(size: fontSize, italic: true, bold: true),
                textColor: settings.readingMode == .en ? palette.textPrimary : palette.textEnglish,
                accentColor: palette.accent,
                lineSpacing: lineSpacing,
                alignment: .natural
            )
            let attr = InlineMarkupParser.buildAttributedString(from: text, style: style)
            InteractiveTextView(
                attributedText: attr,
                highlightColor: palette.highlight,
                tapLookupEnabled: settings.tapWordLookupEnabled,
                onWordTap: { word in lookupTerm = DictionaryTerm(term: word) },
                onFootnoteTap: { fnId in openFootnote(fnId, in: doc) },
                onBackgroundTap: {
                    withAnimation(.easeInOut(duration: 0.2)) { chromeVisible.toggle() }
                }
            )
            .padding(.vertical, settings.readingMode == .bilingual ? 10 : 0)
            .padding(.horizontal, settings.readingMode == .bilingual ? 13 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(settings.readingMode == .bilingual ? palette.secondaryBgColor : .clear)
            .overlay(alignment: .leading) {
                if settings.readingMode == .bilingual {
                    Rectangle().fill(palette.quoteBarColor).frame(width: 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

        case .listItem(let text):
            HStack(alignment: .top, spacing: 8) {
                Text("•")
                    .font(.body.bold())
                    .foregroundStyle(palette.accentColor)
                Text(text)
                    .font(.system(size: settings.chineseFontSize * 0.94))
                    .foregroundStyle(palette.fgColor)
            }

        case .paragraph(let text):
            let fontSize = settings.chineseFontSize
            let lineSpacing = max(3, fontSize * CGFloat(settings.lineSpacingMultiplier - 1.0) * 0.78)
            let style = InlineMarkupParser.StyleConfig(
                baseFont: settings.fontFamily.chineseFont(size: fontSize),
                italicFont: settings.fontFamily.chineseFont(size: fontSize, italic: true),
                boldFont: settings.fontFamily.chineseFont(size: fontSize, bold: true),
                boldItalicFont: settings.fontFamily.chineseFont(size: fontSize, italic: true, bold: true),
                textColor: palette.textPrimary,
                accentColor: palette.accent,
                lineSpacing: lineSpacing,
                alignment: .natural
            )
            let attr = InlineMarkupParser.buildAttributedString(from: text, style: style)
            InteractiveTextView(
                attributedText: attr,
                highlightColor: palette.highlight,
                tapLookupEnabled: settings.tapWordLookupEnabled,
                onWordTap: { word in lookupTerm = DictionaryTerm(term: word) },
                onFootnoteTap: { fnId in openFootnote(fnId, in: doc) },
                onBackgroundTap: {
                    withAnimation(.easeInOut(duration: 0.2)) { chromeVisible.toggle() }
                }
            )
        }
    }

    private var sourceCodeView: some View {
        let lines = rawText.components(separatedBy: "\n")
        let filteredLines: [(number: Int, text: String)] = {
            let indexed = lines.enumerated().map { ($0.offset + 1, $0.element) }
            let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return indexed }
            return indexed.filter { $0.1.localizedCaseInsensitiveContains(query) }
        }()

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("在源码中搜索...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                if !searchQuery.isEmpty {
                    Text("\(filteredLines.count) 行")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    UIPasteboard.general.string = rawText
                    copiedSource = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedSource = false }
                } label: {
                    Image(systemName: copiedSource ? "checkmark" : "doc.on.doc")
                        .font(.subheadline)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(palette.secondaryBgColor)

            Divider().overlay(palette.borderColor)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(filteredLines, id: \.number) { line in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(line.number)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(palette.mutedColor)
                                .frame(width: 40, alignment: .trailing)
                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(size: max(12, settings.baseFontSize - 3.5), design: .monospaced))
                                .foregroundStyle(sourceLineColor(line.text))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .background(palette.codeBgColor)
        }
    }

    private func sourceLineColor(_ line: String) -> Color {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") { return palette.accentColor }
        if trimmed.hasPrefix(">") { return palette.enColor }
        if trimmed.hasPrefix("[^") || trimmed == "---" { return palette.mutedColor }
        return palette.fgColor
    }

    private func shouldDisplay(node: MarkdownNode) -> Bool {
        switch settings.readingMode {
        case .bilingual:
            return true
        case .en:
            switch node.kind {
            case .blockquote, .heading, .horizontalRule: return true
            case .paragraph, .listItem: return false
            }
        case .zh:
            switch node.kind {
            case .paragraph, .heading, .horizontalRule, .listItem: return true
            case .blockquote: return false
            }
        }
    }

    private func openFootnote(_ fnId: String, in doc: ParsedMarkdownDocument) {
        if let body = doc.footnotes[fnId] {
            activeFootnote = BookFootnote(id: fnId, chapterId: nil, en: body, zh: "")
        }
    }

    private func loadMarkdown() async {
        isLoading = true
        errorMessage = nil
        do {
            let url = fileURL
            let (raw, parsed) = try await Task.detached(priority: .userInitiated) {
                let text = try String(contentsOf: url, encoding: .utf8)
                let doc = BilingualMarkdownParser.parse(text)
                return (text, doc)
            }.value
            self.rawText = raw
            self.document = parsed
            self.isLoading = false
        } catch {
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }
    }

    private func saveProgress(nodeId: String, totalNodes: Int, nodes: [MarkdownNode]) {
        guard totalNodes > 0,
              let idx = nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        let frac = Double(idx + 1) / Double(totalNodes)
        progressStore.scheduleSave(
            ReadingProgress(
                bookId: bookId,
                format: .markdown,
                chapterIndex: 0,
                chapterId: nil,
                blockId: nodeId,
                scrollFraction: frac,
                overallFraction: frac,
                lastReadAt: Date()
            )
        )
    }
}
