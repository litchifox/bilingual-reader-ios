import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    enum ShelfFilter: Hashable {
        case all
        case favorites
        case category(String)
    }

    @Bindable var libraryStore: LibraryStore
    @Bindable var settings: ReaderSettings
    @Bindable var progressStore: ProgressStore
    @Bindable var annotationStore: AnnotationStore
    @Bindable var statsStore: ReadingStatsStore

    let onOpenTarget: (ReaderLaunchTarget) -> Void

    @State var selectedFilter: ShelfFilter = .all
    @State private var searchText: String = ""
    @State private var showFileImporter = false
    @State private var showRepoSettings = false
    @State var showStatsSheet = false
    @State private var editingCategoryBook: LibraryBook?
    @State private var alertMessage: String?

    private static let importContentTypes: [UTType] = {
        var types: [UTType] = [.json, .html, .plainText, .pdf]
        if let epub = UTType(filenameExtension: "epub") { types.append(epub) }
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let adoc = UTType(filenameExtension: "adoc") { types.append(adoc) }
        return types
    }()

    private var continueReadingItem: (book: LibraryBook, format: BookFormat, progress: ReadingProgress?)? {
        guard let session = progressStore.lastOpenedSession,
              let book = libraryStore.books.first(where: { $0.id == session.bookId }),
              libraryStore.resolveOfflineTarget(bookId: session.bookId, format: session.format) != nil else {
            return nil
        }
        let prog = progressStore.progress(for: session.bookId, format: session.format)
            ?? progressStore.latestProgress(for: session.bookId)
        return (book, session.format, prog)
    }

    private var filteredBooks: [LibraryBook] {
        let base: [LibraryBook]
        switch selectedFilter {
        case .all:
            base = libraryStore.books
        case .favorites:
            base = libraryStore.books.filter(\.isFavorite)
        case .category(let cat):
            base = libraryStore.books.filter { $0.category == cat }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return base.sorted { lhs, rhs in
                if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite && !rhs.isFavorite }
                return lhs.updatedAt > rhs.updatedAt
            }
        }
        return base.filter { book in
            book.displayTitle.localizedCaseInsensitiveContains(query)
                || book.titleEn.localizedCaseInsensitiveContains(query)
                || book.authorDisplay.localizedCaseInsensitiveContains(query)
                || book.category.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            if let item = continueReadingItem, searchText.isEmpty {
                continueReadingSection(book: item.book, format: item.format, progress: item.progress)
            }

            if searchText.isEmpty {
                statsAndSyncSection
            }

            filterChipsSection

            Section {
                if filteredBooks.isEmpty {
                    ContentUnavailableView(
                        selectedFilter == .favorites ? "暂无收藏书籍" : "未找到匹配书目",
                        systemImage: selectedFilter == .favorites ? "star" : "books.vertical",
                        description: Text(selectedFilter == .favorites ? "长按任意书目卡片即可收藏到此处。" : "尝试切换分类筛选或导入新书。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(filteredBooks) { book in
                        BookCardRow(
                            book: book,
                            coverURL: libraryStore.coverImageURL(for: book),
                            isOfflineReady: libraryStore.hasAnyOfflineFormat(for: book),
                            isFormatOffline: { format in
                                libraryStore.isAvailableOffline(book: book, format: format)
                            },
                            progress: progressStore.latestProgress(for: book.id),
                            annotationCount: annotationStore.highlights(for: book.id).count + annotationStore.bookmarks(for: book.id).count,
                            readingSeconds: statsStore.seconds(for: book.id),
                            downloadingBookKey: libraryStore.downloadingBookKey,
                            onOpenPrimary: {
                                openBook(book, format: book.primaryFormat)
                            },
                            onOpenFormat: { format in
                                openBook(book, format: format)
                            }
                        )
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                        .contextMenu {
                            Button {
                                libraryStore.toggleFavorite(bookId: book.id)
                            } label: {
                                Label(book.isFavorite ? "取消收藏" : "收藏到置顶", systemImage: book.isFavorite ? "star.slash" : "star")
                            }
                            Button {
                                editingCategoryBook = book
                            } label: {
                                Label(book.category.isEmpty ? "设置分类标签" : "修改分类（\(book.category)）", systemImage: "tag")
                            }
                            if book.assets.values.contains(where: { $0.remoteRepoPath != nil }) {
                                Button {
                                    Task { await libraryStore.downloadAllFormats(for: book, includePDF: false) }
                                } label: {
                                    Label("离线缓存阅读格式（JSON/HTML/EPUB/MD）", systemImage: "icloud.and.arrow.down")
                                }
                            }
                            if book.hasHostedAudio {
                                Button {
                                    Task { await libraryStore.cacheAllAudioTracks(for: book) }
                                } label: {
                                    Label("离线缓存托管音频（\(book.audioTracks.count) 轨）", systemImage: "headphones")
                                }
                            }
                            if book.hasAnyUpdate {
                                Button {
                                    openBook(book, format: book.primaryFormat, forceUpdate: true)
                                } label: {
                                    Label("拉取远端最新版本并打开", systemImage: "arrow.triangle.2.circlepath")
                                }
                            }
                            Button {
                                progressStore.removeAll(for: book.id)
                            } label: {
                                Label("重置阅读进度", systemImage: "arrow.counterclockwise")
                            }
                            if book.source != .bundled {
                                Button(role: .destructive) {
                                    libraryStore.removeBook(book)
                                } label: {
                                    Label("从书架移除", systemImage: "trash")
                                }
                            }
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                libraryStore.toggleFavorite(bookId: book.id)
                            } label: {
                                Label(book.isFavorite ? "取消收藏" : "收藏", systemImage: book.isFavorite ? "star.slash.fill" : "star.fill")
                            }
                            .tint(.orange)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if book.source != .bundled {
                                Button(role: .destructive) {
                                    libraryStore.removeBook(book)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("我的双语书架（\(filteredBooks.count)）")
                    Spacer()
                    Text("已缓存书目始终支持离线阅读")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("双语阅读")
        .searchable(text: $searchText, prompt: "搜索书名、作者或分类")
        .refreshable {
            await libraryStore.syncFromGitHub(forceRefresh: true)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showStatsSheet = true
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                }
                .accessibilityLabel("阅读统计")

                Button {
                    Task { await libraryStore.syncFromGitHub(forceRefresh: true) }
                } label: {
                    if libraryStore.isSyncing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(libraryStore.isSyncing)
                .accessibilityLabel("刷新 GitHub 书库")

                Button {
                    showFileImporter = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("导入本地文件")

                Button {
                    showRepoSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("设置与 GitHub 书库")
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: Self.importContentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                var importedCount = 0
                for url in urls {
                    do {
                        _ = try libraryStore.importLocalFile(from: url)
                        importedCount += 1
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
                if importedCount > 0 {
                    libraryStore.syncStatusMessage = "已成功导入 \(importedCount) 份文件"
                }
            case .failure(let error):
                alertMessage = "导入失败：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showRepoSettings) {
            GitHubRepoSettingsSheet(
                libraryStore: libraryStore,
                settings: settings,
                progressStore: progressStore,
                annotationStore: annotationStore,
                statsStore: statsStore
            )
        }
        .sheet(isPresented: $showStatsSheet) {
            ReadingStatsSheet(
                statsStore: statsStore,
                libraryStore: libraryStore,
                progressStore: progressStore
            )
        }
        .sheet(item: $editingCategoryBook) { book in
            BookCategorySheet(
                bookTitle: book.displayTitle,
                currentCategory: book.category,
                existingCategories: libraryStore.allCategories
            ) { newCategory in
                libraryStore.setCategory(newCategory, for: book.id)
            }
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil || libraryStore.errorMessage != nil },
            set: { if !$0 { alertMessage = nil; libraryStore.errorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? libraryStore.errorMessage ?? "")
        }
    }

    func openBook(_ book: LibraryBook, format: BookFormat, forceUpdate: Bool = false) {
        Task {
            do {
                let target = try await libraryStore.prepareLaunchTarget(
                    for: book,
                    format: format,
                    forceRemoteUpdate: forceUpdate
                )
                onOpenTarget(target)
            } catch {
                alertMessage = error.localizedDescription
            }
        }
    }
}
