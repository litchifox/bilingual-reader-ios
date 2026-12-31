import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Bindable var libraryStore: LibraryStore
    @Bindable var settings: ReaderSettings
    @Bindable var progressStore: ProgressStore

    let onOpenTarget: (ReaderLaunchTarget) -> Void

    @State private var showFileImporter = false
    @State private var showRepoSettings = false
    @State private var alertMessage: String?

    private static let importContentTypes: [UTType] = {
        var types: [UTType] = [.json, .html, .plainText]
        if let epub = UTType(filenameExtension: "epub") { types.append(epub) }
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        return types
    }()

    var body: some View {
        List {
            syncBannerSection

            Section {
                ForEach(libraryStore.books) { book in
                    BookCardRow(
                        book: book,
                        progress: progressStore.latestProgress(for: book.id),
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
                        if book.assets.values.contains(where: { $0.remoteRepoPath != nil }) {
                            Button {
                                Task { await libraryStore.downloadAllFormats(for: book) }
                            } label: {
                                Label("离线缓存全部格式", systemImage: "icloud.and.arrow.down")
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
            } header: {
                HStack {
                    Text("我的双语书架（\(libraryStore.books.count)）")
                    Spacer()
                    Text("点击封面默认以 JSON 原生阅读")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("双语阅读")
        .refreshable {
            await libraryStore.syncFromGitHub(forceRefresh: true)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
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
                .accessibilityLabel("GitHub 书库配置")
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
            GitHubRepoSettingsSheet(libraryStore: libraryStore)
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

    private var syncBannerSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath.icloud")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34)

                VStack(alignment: .leading, spacing: 3) {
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
                        Text("下拉或点击右上角刷新，自动同步最新翻译书目")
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
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(libraryStore.isSyncing)
            }
            .padding(.vertical, 4)
        }
    }

    private func openBook(_ book: LibraryBook, format: BookFormat) {
        Task {
            do {
                let target = try await libraryStore.prepareLaunchTarget(for: book, format: format)
                onOpenTarget(target)
            } catch {
                alertMessage = error.localizedDescription
            }
        }
    }
}

private struct BookCardRow: View {
    let book: LibraryBook
    let progress: ReadingProgress?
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

                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Image(systemName: sourceIcon)
                                Text(book.source.label)
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                            if let chCount = book.chapterCount {
                                Text("· \(chCount) 章")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            if let progress {
                                Text("· 已读 \(progress.percentText)")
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
                        let isCached = book.source == .bundled || (book.assets[format]?.isDownloaded ?? false)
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

    private var bookCoverThumb: some View {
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
                .shadow(color: .black.opacity(0.12), radius: 3, y: 2)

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
            .padding(6)
            .frame(width: 54, height: 74, alignment: .topLeading)
        }
    }

    private var coverColors: [Color] {
        switch book.source {
        case .bundled: return [Color(red: 0.16, green: 0.34, blue: 0.56), Color(red: 0.10, green: 0.21, blue: 0.38)]
        case .github: return [Color(red: 0.20, green: 0.44, blue: 0.42), Color(red: 0.11, green: 0.27, blue: 0.28)]
        case .imported: return [Color(red: 0.48, green: 0.32, blue: 0.22), Color(red: 0.32, green: 0.20, blue: 0.14)]
        }
    }
}

private struct GitHubRepoSettingsSheet: View {
    @Bindable var libraryStore: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var owner: String = ""
    @State private var repo: String = ""
    @State private var branch: String = ""
    @State private var token: String = ""

    var body: some View {
        NavigationStack {
            Form {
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
                    Text("自动扫描仓库中每个 <book-slug>/dist/book.json、*.html、*.epub 与 *-Bilingual.md 文件；推送新书后点刷新即可同步阅读。")
                }

                Section {
                    SecureField("可选：GitHub Token（私有仓库或提额）", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("访问令牌（可选）")
                } footer: {
                    Text("公开仓库无需填写；如需同步私有仓库或避免 60 次/小时匿名限流，可填写只读 Fine-grained Token。")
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
            .navigationTitle("GitHub 书库设置")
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
            }
        }
    }
}
