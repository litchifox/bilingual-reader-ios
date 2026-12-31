import SwiftUI

struct AsciiDocReaderView: View {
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
    @State private var document: ParsedAsciiDocDocument?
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
    @State private var pendingNoteDraft: (nodeId: String, language: String, range: NSRange, quote: String)?
    @State private var showPendingNoteSheet = false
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
                        toggleSpeech()
                    } label: {
                        Image(systemName: speechManager.isActive ? (speechManager.isPlaying ? "speaker.wave.2.fill" : "speaker.slash") : "headphones")
                            .foregroundStyle(speechManager.isActive ? palette.accentColor : .primary)
                    }
                    .accessibilityLabel("语音朗读")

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
        .sheet(isPresented: $showPendingNoteSheet) {
            if let draft = pendingNoteDraft {
                NoteEditorSheet(quote: draft.quote) { color, note in
                    saveAsciiDocHighlight(
                        nodeId: draft.nodeId,
                        language: draft.language,
                        range: draft.range,
                        quote: draft.quote,
                        color: color,
                        note: note
                    )
                    pendingNoteDraft = nil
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
                    .navigationTitle("AsciiDoc 目录")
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
                            asciiDocNodeView(node: node, doc: doc)
                            if !nodeHighlights.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(nodeHighlights) { hl in
                                            Button {
                                                editingHighlight = hl
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Circle().fill(hl.color.swatchColor).frame(width: 7, height: 7)
                                                    Text(hl.note.isEmpty ? "划线" : "笔记：\(hl.note)")
                                                        .lineLimit(1)
                                                }
                                                .font(.caption)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(hl.color.swatchColor.opacity(0.16), in: Capsule())
                                                .foregroundStyle(palette.fgColor)
                                            }
                                            .buttonStyle(.plain)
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
                                author: document?.author ?? "",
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
                            startAsciiDocSpeech()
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
                            Text("ADOC · \(doc.headings.count) 节")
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

    @ViewBuilder
    private func asciiDocNodeView(node: AsciiDocNode, doc: ParsedAsciiDocDocument) -> some View {
        switch node.kind {
        case .heading(let level, let text):
            let multiplier: CGFloat = level == 1 ? 1.42 : (level == 2 ? 1.24 : 1.12)
            Text(text)
                .font(.system(size: settings.chineseFontSize * multiplier, weight: .bold))
                .foregroundStyle(palette.fgColor)
                .padding(.top, level <= 2 ? 14 : 8)

        case .horizontalRule:
            Divider().overlay(palette.borderColor).padding(.vertical, 6)

        case .quote(let text):
            englishBox(nodeId: node.id, text: text, defaultItalic: false, attribution: nil, doc: doc)

        case .verse(let text, let attribution):
            englishBox(nodeId: node.id, text: text, defaultItalic: true, attribution: attribution, doc: doc)

        case .listItem(let text, let indent):
            HStack(alignment: .top, spacing: 8) {
                Text(indent == 0 ? "•" : "◦")
                    .font(.body.bold())
                    .foregroundStyle(palette.accentColor)
                renderedInlineChinese(nodeId: node.id, text: text, doc: doc, sizeScale: 0.95)
            }
            .padding(.leading, CGFloat(min(indent, 3) * 16))

        case .orderedListItem(let marker, let text, let indent):
            HStack(alignment: .top, spacing: 8) {
                Text(marker)
                    .font(.system(size: settings.chineseFontSize * 0.92, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.accentColor)
                    .frame(minWidth: 22, alignment: .trailing)
                renderedInlineChinese(nodeId: node.id, text: text, doc: doc, sizeScale: 0.95)
            }
            .padding(.leading, CGFloat(min(indent, 3) * 16))

        case .codeBlock(let language, let title, let code):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title ?? (language?.uppercased() ?? "CODE"))
                        .font(.caption.weight(.semibold).monospaced())
                        .foregroundStyle(palette.mutedColor)
                        .lineLimit(1)
                    Spacer()
                    if let language, title != nil {
                        Text(language.uppercased())
                            .font(.caption2.monospaced())
                            .foregroundStyle(palette.mutedColor)
                    }
                    Button {
                        UIPasteboard.general.string = code
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(palette.accentColor)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.borderColor.opacity(0.45))

                ScrollView(.horizontal, showsIndicators: true) {
                    Text(code)
                        .font(.system(size: max(12, settings.baseFontSize - 3.5), design: .monospaced))
                        .foregroundStyle(palette.fgColor)
                        .textSelection(.enabled)
                        .padding(12)
                }
            }
            .background(palette.codeBgColor)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.borderColor, lineWidth: 1))

        case .table(let headers, let rows, let title):
            VStack(alignment: .leading, spacing: 6) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.caption.bold())
                        .foregroundStyle(palette.mutedColor)
                }
                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        if !headers.isEmpty {
                            HStack(alignment: .top, spacing: 0) {
                                ForEach(Array(headers.enumerated()), id: \.offset) { _, cell in
                                    Text(cell)
                                        .font(.system(size: max(13, settings.chineseFontSize * 0.85), weight: .semibold))
                                        .foregroundStyle(palette.fgColor)
                                        .frame(width: 170, alignment: .leading)
                                        .padding(8)
                                }
                            }
                            .background(palette.secondaryBgColor)
                            Divider().overlay(palette.borderColor)
                        }
                        ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                            HStack(alignment: .top, spacing: 0) {
                                ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                    Text(cell)
                                        .font(.system(size: max(13, settings.chineseFontSize * 0.84)))
                                        .foregroundStyle(palette.fgColor)
                                        .frame(width: 170, alignment: .leading)
                                        .padding(8)
                                }
                            }
                            .background(rowIdx.isMultiple(of: 2) ? Color.clear : palette.secondaryBgColor.opacity(0.45))
                            if rowIdx + 1 < rows.count {
                                Divider().overlay(palette.borderColor.opacity(0.6))
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.borderColor, lineWidth: 1))
            }

        case .admonition(let kind, let title, let text):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: admonitionIcon(for: kind))
                        .font(.caption.bold())
                        .foregroundStyle(admonitionColor(for: kind))
                    Text(title?.isEmpty == false ? "\(kind) · \(title!)" : kind)
                        .font(.caption.bold())
                        .foregroundStyle(admonitionColor(for: kind))
                }
                renderedInlineChinese(nodeId: node.id, text: text, doc: doc, sizeScale: 0.94)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(admonitionColor(for: kind).opacity(0.09))
            .overlay(alignment: .leading) {
                Rectangle().fill(admonitionColor(for: kind)).frame(width: 3.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

        case .image(let path, let alt):
            HStack(spacing: 10) {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(palette.mutedColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(alt.isEmpty ? "插图" : alt)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.fgColor)
                    Text(path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(palette.mutedColor)
                        .lineLimit(1)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.secondaryBgColor, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.borderColor, lineWidth: 1))

        case .paragraph(let text):
            renderedInlineChinese(nodeId: node.id, text: text, doc: doc, sizeScale: 1.0)
        }
    }

    private func renderedInlineChinese(nodeId: String, text: String, doc: ParsedAsciiDocDocument, sizeScale: CGFloat) -> some View {
        let fontSize = settings.chineseFontSize * sizeScale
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
        return InteractiveTextView(
            attributedText: attr,
            highlightColor: palette.highlight,
            tapLookupEnabled: settings.tapWordLookupEnabled,
            theme: settings.theme,
            highlights: annotationStore.highlights(for: bookId, blockId: nodeId, language: "zh", format: .asciidoc),
            onWordTap: { word in lookupTerm = DictionaryTerm(term: word) },
            onFootnoteTap: { fnId in openFootnote(fnId, in: doc) },
            onBackgroundTap: {
                withAnimation(.easeInOut(duration: 0.2)) { chromeVisible.toggle() }
            },
            onCreateHighlight: { range, quote, color in
                saveAsciiDocHighlight(nodeId: nodeId, language: "zh", range: range, quote: quote, color: color, note: "")
            },
            onCreateNote: { range, quote in
                pendingNoteDraft = (nodeId, "zh", range, quote)
                showPendingNoteSheet = true
            }
        )
    }

    private func admonitionIcon(for kind: String) -> String {
        switch kind.uppercased() {
        case "TIP": return "lightbulb.fill"
        case "WARNING", "CAUTION": return "exclamationmark.triangle.fill"
        case "IMPORTANT": return "exclamationmark.circle.fill"
        default: return "info.circle.fill"
        }
    }

    private func admonitionColor(for kind: String) -> Color {
        switch kind.uppercased() {
        case "TIP": return .green
        case "WARNING", "CAUTION": return .orange
        case "IMPORTANT": return .red
        default: return palette.accentColor
        }
    }

    private func englishBox(nodeId: String, text: String, defaultItalic: Bool, attribution: String?, doc: ParsedAsciiDocDocument) -> some View {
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
        let attr = InlineMarkupParser.buildAttributedString(from: text, style: style, defaultItalic: defaultItalic)

        return VStack(alignment: .leading, spacing: 6) {
            InteractiveTextView(
                attributedText: attr,
                highlightColor: palette.highlight,
                tapLookupEnabled: settings.tapWordLookupEnabled,
                theme: settings.theme,
                highlights: annotationStore.highlights(for: bookId, blockId: nodeId, language: "en", format: .asciidoc),
                onWordTap: { word in lookupTerm = DictionaryTerm(term: word) },
                onFootnoteTap: { fnId in openFootnote(fnId, in: doc) },
                onBackgroundTap: {
                    withAnimation(.easeInOut(duration: 0.2)) { chromeVisible.toggle() }
                },
                onCreateHighlight: { range, quote, color in
                    saveAsciiDocHighlight(nodeId: nodeId, language: "en", range: range, quote: quote, color: color, note: "")
                },
                onCreateNote: { range, quote in
                    pendingNoteDraft = (nodeId, "en", range, quote)
                    showPendingNoteSheet = true
                }
            )
            if let attribution, !attribution.isEmpty {
                Text("— \(attribution)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.mutedColor)
            }
        }
        .padding(.vertical, settings.readingMode == .bilingual || defaultItalic ? 10 : 0)
        .padding(.horizontal, settings.readingMode == .bilingual || defaultItalic ? 13 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(settings.readingMode == .bilingual || defaultItalic ? palette.secondaryBgColor : .clear)
        .overlay(alignment: .leading) {
            if settings.readingMode == .bilingual || defaultItalic {
                Rectangle().fill(palette.quoteBarColor).frame(width: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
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
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("在 AsciiDoc 源码中搜索...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                if !searchQuery.isEmpty {
                    Text("\(filteredLines.count) 行")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                Button {
                    UIPasteboard.general.string = rawText
                    copiedSource = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedSource = false }
                } label: {
                    Image(systemName: copiedSource ? "checkmark" : "doc.on.doc").font(.subheadline)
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
        let frac = Double(idx + 1) / Double(totalNodes)
        progressStore.scheduleSave(
            ReadingProgress(
                bookId: bookId,
                format: .asciidoc,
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
