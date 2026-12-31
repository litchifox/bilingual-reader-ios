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

    @State private var selectedFilter: ShelfFilter = .all
    @State private var searchText: String = ""
    @State private var showFileImporter = false
    @State private var showRepoSettings = false
    @State private var showStatsSheet = false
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

    private func continueReadingSection(book: LibraryBook, format: BookFormat, progress: ReadingProgress?) -> some View {
        Section {
            Button {
                openBook(book, format: format)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "book.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 9))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("继续阅读")
                                .font(.caption2.bold())
                                .foregroundStyle(Color.accentColor)
                            Text("· \(format.label)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(book.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let progress {
                            Text("已读 \(progress.percentText) · 上次阅读 \(progress.lastReadAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)
        }
    }

    private var statsAndSyncSection: some View {
        Section {
            // Compact Reading Stats Bar
            Button {
                showStatsSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(.orange)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("今日已读 \(ReadingStatsStore.formatDuration(statsStore.todaySeconds)) · 连续 \(statsStore.currentStreakDays()) 天")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("累计 \(ReadingStatsStore.formatDuration(statsStore.totalSeconds)) · 点击查看 7 天趋势")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)

            // GitHub Sync Row
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath.icloud")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(libraryStore.repoConfig.displaySlug)
                        .font(.subheadline.weight(.semibold))
                    if let status = libraryStore.syncStatusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let last = libraryStore.lastSyncedAt {
                        Text("上次同步：\(last.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("下拉或点刷新，同步最新翻译书目")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button {
                    Task { await libraryStore.syncFromGitHub(forceRefresh: true) }
                } label: {
                    Text(libraryStore.isSyncing ? "同步中" : "刷新")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(libraryStore.isSyncing)
            }
            .padding(.vertical, 2)
        }
    }

    private var filterChipsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip(title: "全部", icon: nil, filter: .all)
                    filterChip(title: "收藏", icon: "star.fill", filter: .favorites)
                    ForEach(libraryStore.allCategories, id: \.self) { cat in
                        filterChip(title: cat, icon: "tag", filter: .category(cat))
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Color.clear)
    }

    private func filterChip(title: String, icon: String?, filter: ShelfFilter) -> some View {
        let isSelected = selectedFilter == filter
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedFilter = filter
            }
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption2)
                        .foregroundStyle(isSelected ? .white : (filter == .favorites ? .orange : .secondary))
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: Capsule())
            .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private func openBook(_ book: LibraryBook, format: BookFormat, forceUpdate: Bool = false) {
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

private struct BookCardRow: View {
    let book: LibraryBook
    let coverURL: URL?
    let isOfflineReady: Bool
    let isFormatOffline: (BookFormat) -> Bool
    let progress: ReadingProgress?
    let annotationCount: Int
    let readingSeconds: Int
    let downloadingBookKey: String?
    let onOpenPrimary: () -> Void
    let onOpenFormat: (BookFormat) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onOpenPrimary) {
                HStack(alignment: .top, spacing: 14) {
                    bookCoverThumb

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(book.displayTitle)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(2)

                            if book.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }

                            if !book.category.isEmpty {
                                Text(book.category)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }

                            if book.hasHostedAudio {
                                HStack(spacing: 2) {
                                    Image(systemName: "headphones")
                                    Text("\(book.audioTracks.count)")
                                }
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.purple.opacity(0.14), in: Capsule())
                                .foregroundStyle(.purple)
                            }

                            if book.hasAnyUpdate {
                                Text("更新")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }

                        if !book.displaySubtitle.isEmpty {
                            Text(book.displaySubtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if !book.authorDisplay.isEmpty && book.displaySubtitle != book.authorDisplay {
                            Text(book.authorDisplay)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            HStack(spacing: 3) {
                                Image(systemName: isOfflineReady ? "checkmark.circle.fill" : sourceIcon)
                                    .foregroundStyle(isOfflineReady ? .green : .secondary)
                                Text(isOfflineReady ? "离线可用" : book.source.label)
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                            if let chCount = book.chapterCount {
                                Text("· \(chCount) \(book.primaryFormat == .pdf ? "页" : "章")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            if annotationCount > 0 {
                                Text("· \(annotationCount) 笔记")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            if readingSeconds >= 60 {
                                Text("· \(ReadingStatsStore.formatDuration(readingSeconds))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            if let progress {
                                Text("· \(progress.percentText)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.top, 2)

                        if let progress, progress.overallFraction > 0 {
                            ProgressView(value: progress.overallFraction)
                                .tint(Color.accentColor)
                                .padding(.top, 2)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)

            // Format quick-switch chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(book.availableFormats) { format in
                        let key = "\(book.id)::\(format.rawValue)"
                        let isDownloading = downloadingBookKey == key
                        let isCached = isFormatOffline(format)
                        let isPrimary = format == book.primaryFormat

                        Button {
                            onOpenFormat(format)
                        } label: {
                            HStack(spacing: 4) {
                                if isDownloading {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Image(systemName: isCached ? format.iconName : "icloud.and.arrow.down")
                                        .font(.caption2)
                                }
                                Text(format == .json ? "JSON" : format.label)
                                    .font(.caption.weight(isPrimary ? .semibold : .regular))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                isPrimary ? Color.accentColor.opacity(0.14) : Color(.secondarySystemFill),
                                in: Capsule()
                            )
                            .foregroundStyle(isPrimary ? Color.accentColor : .primary)
                        }
                        .buttonStyle(.plain)
                        .disabled(downloadingBookKey != nil)
                    }
                }
            }
        }
    }

    private var sourceIcon: String {
        switch book.source {
        case .bundled: return "sparkles"
        case .github: return "cloud"
        case .imported: return "folder"
        }
    }

    @ViewBuilder
    private var bookCoverThumb: some View {
        if let coverURL, let uiImage = UIImage(contentsOfFile: coverURL.path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: 54, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
        } else {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        LinearGradient(
                            colors: coverColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 54, height: 74)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.15))
                            .frame(width: 4)
                            .padding(.leading, 4)
                    }
                    .shadow(color: .black.opacity(0.14), radius: 3, y: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(book.primaryFormat.shortBadge)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Text(String(book.displayTitle.prefix(4)))
                        .font(.system(size: 10, weight: .bold, design: .serif))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                .padding(.leading, 10)
                .padding(.trailing, 5)
                .padding(.vertical, 6)
                .frame(width: 54, height: 74, alignment: .topLeading)
            }
        }
    }

    private var coverColors: [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.16, green: 0.34, blue: 0.56), Color(red: 0.10, green: 0.21, blue: 0.38)], // Navy
            [Color(red: 0.18, green: 0.43, blue: 0.40), Color(red: 0.10, green: 0.26, blue: 0.26)], // Forest Teal
            [Color(red: 0.52, green: 0.24, blue: 0.24), Color(red: 0.33, green: 0.14, blue: 0.16)], // Burgundy
            [Color(red: 0.48, green: 0.34, blue: 0.20), Color(red: 0.30, green: 0.20, blue: 0.12)], // Leather Amber
            [Color(red: 0.30, green: 0.26, blue: 0.50), Color(red: 0.18, green: 0.16, blue: 0.34)]  // Slate Indigo
        ]
        let hash = abs(book.slug.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        return palettes[hash % palettes.count]
    }
}

private struct BookCategorySheet: View {
    let bookTitle: String
    @State private var category: String
    let existingCategories: [String]
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private let presets = ["哲学", "文学", "历史", "心理学", "技术文档", "经济"]

    init(bookTitle: String, currentCategory: String, existingCategories: [String], onSave: @escaping (String) -> Void) {
        self.bookTitle = bookTitle
        self._category = State(initialValue: currentCategory)
        self.existingCategories = existingCategories
        self.onSave = onSave
    }

    private var quickOptions: [String] {
        Array(Set(presets + existingCategories)).sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("自定义分类") {
                    TextField("输入分类名称（留空则清除分类）", text: $category)
                }

                Section("快捷分类") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickOptions, id: \.self) { opt in
                                Button {
                                    category = opt
                                } label: {
                                    Text(opt)
                                        .font(.caption.weight(category == opt ? .semibold : .regular))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            category == opt ? Color.accentColor : Color(.secondarySystemFill),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(category == opt ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("分类 · \(bookTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(category)
                        dismiss()
                    }
                    .bold()
                }
            }
        }
        .presentationDetents([.fraction(0.42), .medium])
    }
}

private struct GitHubRepoSettingsSheet: View {
    @Bindable var libraryStore: LibraryStore
    @Bindable var settings: ReaderSettings
    @Bindable var progressStore: ProgressStore
    @Bindable var annotationStore: AnnotationStore
    @Bindable var statsStore: ReadingStatsStore
    @Environment(\.dismiss) private var dismiss

    @State private var owner: String = ""
    @State private var repo: String = ""
    @State private var branch: String = ""
    @State private var token: String = ""
    @State private var backupFileURL: URL?
    @State private var showRestoreImporter = false
    @State private var backupStatusMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("阅读体验") {
                    Toggle("冷启动自动续读上次打开的书籍", isOn: $settings.autoResumeOnLaunch)
                }

                Section {
                    if let url = backupFileURL {
                        ShareLink(item: url, subject: Text("双语阅读离线备份")) {
                            Label("导出离线备份（JSON）", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button {
                            prepareBackupFile()
                        } label: {
                            Label("生成离线备份文件", systemImage: "externaldrive.badge.plus")
                        }
                    }

                    Button {
                        showRestoreImporter = true
                    } label: {
                        Label("从备份文件恢复（智能合并）", systemImage: "arrow.down.doc")
                    }

                    if let status = backupStatusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("离线备份与恢复")
                } footer: {
                    Text("备份包含阅读进度、书签、划线笔记、阅读统计、排版设置与书架收藏/分类（不含 GitHub Token）。可存至「文件」/ iCloud Drive 跨设备恢复。")
                }

                Section {
                    HStack {
                        Text("Owner")
                            .frame(width: 70, alignment: .leading)
                        TextField("litchifox", text: $owner)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    HStack {
                        Text("Repo")
                            .frame(width: 70, alignment: .leading)
                        TextField("bilingual-books", text: $repo)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    HStack {
                        Text("Branch")
                            .frame(width: 70, alignment: .leading)
                        TextField("main", text: $branch)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("GitHub 书库仓库")
                } footer: {
                    Text("自动扫描仓库中每个 <book-slug>/dist/book.json、*.html、*.epub、*-Bilingual.md、*-Bilingual.adoc 与 source/*.pdf（PDF 按需下载，不占用同步流量）。")
                }

                Section {
                    SecureField("可选：GitHub Token（安全存储于系统 Keychain）", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("访问令牌（可选）")
                } footer: {
                    Text("公开仓库无需填写；令牌安全保存在系统 Keychain 中，不以明文写入 UserDefaults。")
                }

                Section {
                    Button("恢复默认仓库 (litchifox/bilingual-books)") {
                        owner = "litchifox"
                        repo = "bilingual-books"
                        branch = "main"
                        token = ""
                    }
                }
            }
            .navigationTitle("书库与续读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存并同步") {
                        libraryStore.repoConfig = GitHubRepoConfig(
                            owner: owner.trimmingCharacters(in: .whitespacesAndNewlines),
                            repo: repo.trimmingCharacters(in: .whitespacesAndNewlines),
                            branch: branch.trimmingCharacters(in: .whitespacesAndNewlines),
                            token: token.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        dismiss()
                        Task { await libraryStore.syncFromGitHub(forceRefresh: true) }
                    }
                    .bold()
                    .disabled(owner.isEmpty || repo.isEmpty || branch.isEmpty)
                }
            }
            .onAppear {
                owner = libraryStore.repoConfig.owner
                repo = libraryStore.repoConfig.repo
                branch = libraryStore.repoConfig.branch
                token = libraryStore.repoConfig.token
                prepareBackupFile()
            }
            .fileImporter(
                isPresented: $showRestoreImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        let summary = try BackupService.restore(
                            from: data,
                            libraryStore: libraryStore,
                            settings: settings,
                            progressStore: progressStore,
                            annotationStore: annotationStore,
                            statsStore: statsStore,
                            replace: false
                        )
                        backupStatusMessage = summary.summaryText
                        prepareBackupFile()
                    } catch {
                        backupStatusMessage = "恢复失败：\(error.localizedDescription)"
                    }
                case .failure(let error):
                    backupStatusMessage = "选择备份失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func prepareBackupFile() {
        backupFileURL = try? BackupService.writeTemporaryBackupFile(
            libraryStore: libraryStore,
            settings: settings,
            progressStore: progressStore,
            annotationStore: annotationStore,
            statsStore: statsStore
        )
    }
}
