import SwiftUI
import UniformTypeIdentifiers

struct GitHubRepoSettingsSheet: View {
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
