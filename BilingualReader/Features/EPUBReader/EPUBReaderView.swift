import SwiftUI

struct EPUBReaderView: View {
    @State private var viewModel: EPUBReaderViewModel
    @Bindable var settings: ReaderSettings
    @Bindable var annotationStore: AnnotationStore

    @State private var showTOC = false
    @State private var showAnnotations = false
    @State private var showSettings = false
    @State private var chromeVisible = true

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
                    }
                )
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
            if chromeVisible, let pkg = viewModel.package {
                UnifiedReaderBottomBar(
                    title: viewModel.currentTOCTitle,
                    subtitle: "EPUB 3 · \(viewModel.currentSpineIndex + 1)/\(pkg.spine.count) · \(Int(round(viewModel.overallFraction * 100)))%",
                    palette: palette,
                    hasPrevious: viewModel.hasPrevious,
                    hasNext: viewModel.hasNext,
                    onPrevious: { viewModel.goToPrevious() },
                    onNext: { viewModel.goToNext() },
                    onTitleTap: { showTOC = true }
                )
            }
        }
        .preferredColorScheme(settings.theme.colorScheme)
        .task {
            await viewModel.loadEPUB()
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
                }
            )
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
