import SwiftUI

struct AsciiDocReaderView: View {
    let bookId: String
    let title: String
    let fileURL: URL
    @Bindable var settings: ReaderSettings
    let progressStore: ProgressStore
    @Bindable var annotationStore: AnnotationStore
    @Bindable var speechManager: SpeechPlaybackManager
    var libraryStore: LibraryStore? = nil

    @State private var rawText: String = ""
    @State private var document: ParsedAsciiDocDocument?
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var viewStyle: DocumentViewStyle = .rendered
    @State private var showTOC = false
    @State private var showAnnotations = false
    @State private var showSettings = false
    @State private var pendingScrollId: String?
    @State private var scrolledNodeId: String?
    @State private var currentVisibleId: String?
    @State private var lookupTerm: DictionaryTerm?
    @State private var activeFootnote: BookFootnote?
    @State private var chromeVisible = true
    @State private var pendingNoteDraft: PendingNoteDraft?
    @State private var editingHighlight: TextHighlight?

    private var palette: ThemePalette { settings.palette }

    var body: some View {
        ZStack {
            palette.bgColor.ignoresSafeArea()

            if isLoading {
                ProgressView("正在解析 AsciiDoc...")
            } else if let error = errorMessage {
                ContentUnavailableView(
                    "无法加载 AsciiDoc",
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
                    SourceCodeView(
                        rawText: rawText,
                        searchPlaceholder: "在 AsciiDoc 源码中搜索...",
                        baseFontSize: settings.baseFontSize,
                        palette: palette,
                        lineColor: sourceLineColor
                    )
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        .statusBarHidden(!chromeVisible)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("视图", selection: $viewStyle) {
                    ForEach(DocumentViewStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 136)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if viewStyle == .rendered {
                    SpeechToolbarButton(
                        speechManager: speechManager,
                        accentColor: palette.accentColor,
                        action: toggleSpeech
                    )

                    Button {
                        toggleCurrentBookmark()
                    } label: {
                        let bookmarked = annotationStore.existingBookmark(
                            bookId: bookId,
                            format: .asciidoc,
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
                            Label("AsciiDoc 目录", systemImage: "list.bullet")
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
            await loadAsciiDoc()
        }
        .onDisappear {
            progressStore.flush()
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings, showPageTurnToggle: false)
        }
        .sheet(isPresented: $showAnnotations) {
            AnnotationsSheetView(
                bookId: bookId,
                bookTitle: title,
                format: .asciidoc,
                annotationStore: annotationStore,
                onJumpToBookmark: { bm in
                    pendingScrollId = bm.blockId
                },
                onJumpToHighlight: { hl in
                    pendingScrollId = hl.blockId
                }
            )
        }
        .sheet(item: $pendingNoteDraft) { draft in
            NoteEditorSheet(quote: draft.quote) { color, note in
                saveAsciiDocHighlight(
                    nodeId: draft.blockId,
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
        .sheet(isPresented: $showTOC) {
            if let doc = document {
                HeadingTOCSheet(title: "AsciiDoc 目录", headings: doc.headings) { id in
                    pendingScrollId = id
                }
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
    private func renderedView(doc: ParsedAsciiDocDocument) -> some View {
        let filteredNodes = doc.nodes.filter { shouldDisplay(node: $0) }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !doc.author.isEmpty {
                        Text(doc.author)
                            .font(.subheadline)
                            .foregroundStyle(palette.mutedColor)
                    }
                    ForEach(filteredNodes) { node in
                        let isSpeakingNode = speechManager.isActive && speechManager.currentBlockId == node.id
                        let nodeHighlights = annotationStore.highlights(for: bookId, blockId: node.id, format: .asciidoc)
                        VStack(alignment: .leading, spacing: 6) {
                            AsciiDocNodeView(
                                node: node,
                                bookId: bookId,
                                settings: settings,
                                palette: palette,
                                annotationStore: annotationStore,
                                onWordTap: { word in lookupTerm = DictionaryTerm(term: word) },
                                onFootnoteTap: { fnId in openFootnote(fnId, in: doc) },
                                onBackgroundTap: {
                                    withAnimation(.easeInOut(duration: 0.2)) { chromeVisible.toggle() }
                                },
                                onCreateHighlight: { nodeId, lang, range, quote, color in
                                    saveAsciiDocHighlight(nodeId: nodeId, language: lang, range: range, quote: quote, color: color, note: "")
                                },
                                onCreateNote: { nodeId, lang, range, quote in
                                    pendingNoteDraft = PendingNoteDraft(blockId: nodeId, language: lang, range: range, quote: quote)
                                }
                            )
                            if !nodeHighlights.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(nodeHighlights) { hl in
                                            HighlightNoteChip(highlight: hl, palette: palette) {
                                                editingHighlight = hl
                                            }
                                        }
                                    }
                                }
                            }
                        }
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
                if let saved = progressStore.progress(for: bookId, format: .asciidoc),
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
                    DocumentSpeechPlayerBar(
                        bookId: bookId,
                        bookTitle: title,
                        author: document?.author ?? "",
                        speechManager: speechManager,
                        palette: palette,
                        libraryStore: libraryStore,
                        onSwitchToSystemTTS: startAsciiDocSpeech
                    )
                }
                if chromeVisible {
                    DocumentLanguageBottomBar(
                        readingMode: $settings.readingMode,
                        badgeText: "ADOC · \(doc.headings.count) 节",
                        palette: palette,
                        onTOCTap: { showTOC = true }
                    )
                }
            }
        }
    }

    private func sourceLineColor(_ line: String) -> Color {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("=") { return palette.accentColor }
        if trimmed == "____" || trimmed.hasPrefix("[") || trimmed.hasPrefix(":") { return palette.mutedColor }
        return palette.fgColor
    }

    private func shouldDisplay(node: AsciiDocNode) -> Bool {
        switch settings.readingMode {
        case .bilingual:
            return true
        case .en:
            switch node.kind {
            case .quote, .verse, .heading, .horizontalRule, .codeBlock, .table, .image: return true
            case .paragraph, .listItem, .orderedListItem, .admonition: return false
            }
        case .zh:
            switch node.kind {
            case .paragraph, .heading, .horizontalRule, .listItem, .orderedListItem, .codeBlock, .table, .admonition, .image: return true
            case .quote, .verse: return false
            }
        }
    }

    private func saveAsciiDocHighlight(
        nodeId: String,
        language: String,
        range: NSRange,
        quote: String,
        color: HighlightColor,
        note: String
    ) {
        annotationStore.addHighlight(
            bookId: bookId,
            format: .asciidoc,
            chapterIndex: 0,
            chapterId: nil,
            chapterTitle: document?.title.isEmpty == false ? document!.title : title,
            blockId: nodeId,
            language: language,
            range: range,
            color: color,
            quote: quote,
            note: note
        )
    }

    private func openFootnote(_ fnId: String, in doc: ParsedAsciiDocDocument) {
        if let body = doc.footnotes[fnId] {
            activeFootnote = BookFootnote(id: fnId, chapterId: nil, en: body, zh: "")
        }
    }

    private func toggleCurrentBookmark() {
        let nodeId = currentVisibleId ?? document?.nodes.first?.id
        annotationStore.toggleBookmark(
            bookId: bookId,
            format: .asciidoc,
            chapterIndex: 0,
            chapterId: nil,
            blockId: nodeId,
            title: title,
            snippet: "AsciiDoc 位置 \(nodeId ?? "")"
        )
    }

    private func toggleSpeech() {
        if speechManager.isActive {
            speechManager.togglePlayPause()
            return
        }
        startAsciiDocSpeech()
    }

    private func startAsciiDocSpeech() {
        guard let doc = document else { return }
        let speakables: [SpeakableBlock] = doc.nodes.compactMap { node in
            switch node.kind {
            case .heading(_, let text):
                return SpeakableBlock(id: node.id, en: "", zh: text)
            case .quote(let text), .verse(let text, _):
                return SpeakableBlock(id: node.id, en: text, zh: "")
            case .paragraph(let text), .listItem(let text, _), .orderedListItem(_, let text, _), .admonition(_, _, let text):
                return SpeakableBlock(id: node.id, en: "", zh: text)
            case .horizontalRule, .codeBlock, .table, .image:
                return nil
            }
        }
        speechManager.onChapterFinished = nil
        speechManager.start(
            bookTitle: title,
            chapterTitle: doc.title.isEmpty ? title : doc.title,
            author: doc.author,
            blocks: speakables,
            startingAtBlockId: currentVisibleId,
            preferredMode: SpeechLanguageMode(from: settings.readingMode)
        )
    }

    private func loadAsciiDoc() async {
        isLoading = true
        errorMessage = nil
        do {
            let url = fileURL
            let (raw, parsed) = try await Task.detached(priority: .userInitiated) {
                let text = try String(contentsOf: url, encoding: .utf8)
                let doc = BilingualAsciiDocParser.parse(text)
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

    private func saveProgress(nodeId: String, totalNodes: Int, nodes: [AsciiDocNode]) {
        guard totalNodes > 0,
              let idx = nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        progressStore.scheduleLinearProgress(
            bookId: bookId,
            format: .asciidoc,
            blockId: nodeId,
            fraction: Double(idx + 1) / Double(totalNodes)
        )
    }
}
