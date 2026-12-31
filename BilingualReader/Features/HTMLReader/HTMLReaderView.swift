import SwiftUI

struct HTMLReaderView: View {
    let bookId: String
    let title: String
    let fileURL: URL
    @Bindable var settings: ReaderSettings
    let progressStore: ProgressStore

    @State private var tocEntries: [HTMLTOCEntry] = []
    @State private var showTOC = false
    @State private var showSettings = false
    @State private var pendingAnchorId: String?
    @State private var scrollFraction: Double = 0
    @State private var initialScrollFraction: Double = 0

    var body: some View {
        ZStack {
            settings.palette.bgColor.ignoresSafeArea()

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
                }
            )
            .ignoresSafeArea(edges: .bottom)
        }
        .navigationBarTitleDisplayMode(.inline)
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
                if !tocEntries.isEmpty {
                    Button {
                        showTOC = true
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                }
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "textformat.size")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Label("预编译 HTML", systemImage: "safari")
                    .font(.caption2)
                    .foregroundStyle(settings.palette.mutedColor)
                Spacer()
                Text("\(Int(round(scrollFraction * 100)))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(settings.palette.mutedColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial)
        }
        .preferredColorScheme(settings.theme.colorScheme)
        .onAppear {
            if let saved = progressStore.progress(for: bookId, format: .html) {
                initialScrollFraction = saved.scrollFraction
                scrollFraction = saved.scrollFraction
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings, showBilingualScale: false, showTapLookupToggle: false)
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
        progressStore.save(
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
