import SwiftUI

struct EPUBReaderView: View {
    @State private var viewModel: EPUBReaderViewModel
    @Bindable var settings: ReaderSettings

    @State private var showTOC = false
    @State private var showSettings = false

    init(bookId: String, fileURL: URL, settings: ReaderSettings, progressStore: ProgressStore) {
        self._viewModel = State(
            initialValue: EPUBReaderViewModel(bookId: bookId, fileURL: fileURL, progressStore: progressStore)
        )
        self.settings = settings
    }

    var body: some View {
        ZStack {
            settings.palette.bgColor.ignoresSafeArea()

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
                    }
                )
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .navigationTitle(viewModel.package?.title ?? "EPUB 阅读器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showTOC = true
                } label: {
                    Image(systemName: "list.bullet")
                }
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "textformat.size")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let pkg = viewModel.package {
                HStack(spacing: 12) {
                    Button {
                        viewModel.goToPrevious()
                    } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: 28, height: 28)
                    }
                    .disabled(!viewModel.hasPrevious)

                    VStack(spacing: 2) {
                        Text(viewModel.currentTOCTitle)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Text("EPUB 3 · \(viewModel.currentSpineIndex + 1)/\(pkg.spine.count) · \(Int(round(viewModel.overallFraction * 100)))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .onTapGesture { showTOC = true }

                    Button {
                        viewModel.goToNext()
                    } label: {
                        Image(systemName: "chevron.right")
                            .frame(width: 28, height: 28)
                    }
                    .disabled(!viewModel.hasNext)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
            }
        }
        .preferredColorScheme(settings.theme.colorScheme)
        .task {
            await viewModel.loadEPUB()
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings, showBilingualScale: false, showTapLookupToggle: false)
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
