import SwiftUI

struct HTMLReaderView: View {
    let bookId: String
    let title: String
    let fileURL: URL
    @Bindable var settings: ReaderSettings
    let progressStore: ProgressStore
    @Bindable var annotationStore: AnnotationStore

    @State private var tocEntries: [HTMLTOCEntry] = []
    @State private var showTOC = false
    @State private var showAnnotations = false
    @State private var showSettings = false
    @State private var pendingAnchorId: String?
    @State private var scrollFraction: Double = 0
    @State private var initialScrollFraction: Double = 0
    @State private var chromeVisible: Bool = true

    private var palette: ThemePalette { settings.palette }

    var body: some View {
        ZStack {
            palette.bgColor.ignoresSafeArea()

            ReaderWebView(
                payload: .precompiledHTML(fileURL: fileURL),
                readingMode: settings.readingMode,
                theme: settings.theme,
                fontFamily: settings.fontFamily,
                fontSize: settings.baseFontSize,
                lineSpacing: settings.lineSpacingMultiplier,
                initialScrollFraction: initialScrollFraction,
                pendingAnchorId: pendingAnchorId,
                onAnchorHandled: { pendingAnchorId = nil },
                onScrollProgress: { fraction in
                    scrollFraction = fraction
                    saveProgress(fraction: fraction)
                },
                onTOCDiscovered: { items in
                    tocEntries = items
                },
                onCenterTap: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        chromeVisible.toggle()
                    }
                }
            )
            .ignoresSafeArea(edges: .bottom)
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
                    let pct = Int(round(scrollFraction * 100))
                    annotationStore.toggleBookmark(
                        bookId: bookId,
                        format: .html,
                        chapterIndex: pct,
                        chapterId: nil,
                        blockId: "pct-\(pct)",
                        title: "\(title) · \(pct)%",
                        snippet: "预编译 HTML 进度 \(pct)%"
                    )
                } label: {
                    Image(systemName: "bookmark")
                }
                .accessibilityLabel("添加书签")

                Menu {
                    if !tocEntries.isEmpty {
                        Button {
                            showTOC = true
                        } label: {
                            Label("HTML 目录", systemImage: "list.bullet")
                        }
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
            if chromeVisible {
                UnifiedReaderBottomBar(
                    title: title,
                    subtitle: "预编译 HTML · \(Int(round(scrollFraction * 100)))%",
                    palette: palette,
                    onTitleTap: {
                        if !tocEntries.isEmpty { showTOC = true }
                    }
                )
            }
        }
        .preferredColorScheme(settings.theme.colorScheme)
        .onAppear {
            if let saved = progressStore.progress(for: bookId, format: .html) {
                initialScrollFraction = saved.scrollFraction
                scrollFraction = saved.scrollFraction
            }
        }
        .onDisappear {
            progressStore.flush()
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings, showBilingualScale: false, showTapLookupToggle: false)
        }
        .sheet(isPresented: $showAnnotations) {
            AnnotationsSheetView(
                bookId: bookId,
                bookTitle: title,
                format: .html,
                annotationStore: annotationStore,
                onJumpToBookmark: { bm in
                    initialScrollFraction = Double(bm.chapterIndex) / 100.0
                    scrollFraction = initialScrollFraction
                }
            )
        }
        .sheet(isPresented: $showTOC) {
            NavigationStack {
                List(tocEntries) { entry in
                    Button {
                        pendingAnchorId = entry.id
                        showTOC = false
                    } label: {
                        Text(entry.title)
                            .font(entry.isPart ? .subheadline.bold() : .subheadline)
                            .padding(.leading, entry.isPart ? 0 : 12)
                    }
                    .buttonStyle(.plain)
                }
                .navigationTitle("HTML 目录")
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

    private func saveProgress(fraction: Double) {
        progressStore.scheduleSave(
            ReadingProgress(
                bookId: bookId,
                format: .html,
                chapterIndex: 0,
                chapterId: nil,
                blockId: nil,
                scrollFraction: fraction,
                overallFraction: fraction,
                lastReadAt: Date()
            )
        )
    }
}
