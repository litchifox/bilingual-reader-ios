import Foundation

struct BookMetadataBackup: Codable, Equatable, Sendable {
    let bookId: String
    let slug: String
    let isFavorite: Bool
    let category: String
}

struct ReaderBackupPayload: Codable, Equatable, Sendable {
    let schemaVersion: String
    let exportedAt: Date
    let settings: ReaderSettingsSnapshot
    let repoOwner: String
    let repoName: String
    let repoBranch: String
    let bookMetadata: [BookMetadataBackup]
    let progress: [String: ReadingProgress]
    let lastOpenedSession: LastOpenedSession?
    let annotations: AnnotationArchive
    let stats: ReadingStatsArchive
}

struct BackupRestoreSummary: Equatable, Sendable {
    let progressCount: Int
    let bookmarkCount: Int
    let highlightCount: Int
    let statDaysCount: Int
    let bookMetaCount: Int

    var summaryText: String {
        "恢复完成：\(progressCount) 条进度、\(bookmarkCount) 条书签、\(highlightCount) 条划线笔记、\(statDaysCount) 天阅读统计"
    }
}

@MainActor
enum BackupService {
    static func createPayload(
        libraryStore: LibraryStore,
        settings: ReaderSettings,
        progressStore: ProgressStore,
        annotationStore: AnnotationStore,
        statsStore: ReadingStatsStore
    ) -> ReaderBackupPayload {
        let progSnap = progressStore.exportSnapshot()
        let meta = libraryStore.books.map {
            BookMetadataBackup(bookId: $0.id, slug: $0.slug, isFavorite: $0.isFavorite, category: $0.category)
        }
        return ReaderBackupPayload(
            schemaVersion: "1.0",
            exportedAt: Date(),
            settings: settings.exportSnapshot(),
            repoOwner: libraryStore.repoConfig.owner,
            repoName: libraryStore.repoConfig.repo,
            repoBranch: libraryStore.repoConfig.branch,
            bookMetadata: meta,
            progress: progSnap.items,
            lastOpenedSession: progSnap.lastSession,
            annotations: annotationStore.exportArchive(),
            stats: statsStore.exportArchive()
        )
    }

    static func encodeBackupData(
        libraryStore: LibraryStore,
        settings: ReaderSettings,
        progressStore: ProgressStore,
        annotationStore: AnnotationStore,
        statsStore: ReadingStatsStore
    ) throws -> Data {
        let payload = createPayload(
            libraryStore: libraryStore,
            settings: settings,
            progressStore: progressStore,
            annotationStore: annotationStore,
            statsStore: statsStore
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    static func writeTemporaryBackupFile(
        libraryStore: LibraryStore,
        settings: ReaderSettings,
        progressStore: ProgressStore,
        annotationStore: AnnotationStore,
        statsStore: ReadingStatsStore
    ) throws -> URL {
        let data = try encodeBackupData(
            libraryStore: libraryStore,
            settings: settings,
            progressStore: progressStore,
            annotationStore: annotationStore,
            statsStore: statsStore
        )
        let day = ReadingStatsStore.dayKey(for: Date())
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BilingualReader-Backup-\(day).json")
        try data.write(to: fileURL, options: [.atomic])
        return fileURL
    }

    @discardableResult
    static func restore(
        from data: Data,
        libraryStore: LibraryStore,
        settings: ReaderSettings,
        progressStore: ProgressStore,
        annotationStore: AnnotationStore,
        statsStore: ReadingStatsStore,
        replace: Bool = false
    ) throws -> BackupRestoreSummary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(ReaderBackupPayload.self, from: data)

        settings.applySnapshot(payload.settings)
        if !payload.repoOwner.isEmpty && !payload.repoName.isEmpty && !payload.repoBranch.isEmpty {
            let existingToken = libraryStore.repoConfig.token
            libraryStore.repoConfig = GitHubRepoConfig(
                owner: payload.repoOwner,
                repo: payload.repoName,
                branch: payload.repoBranch,
                token: existingToken
            )
        }
        libraryStore.applyMetadataBackup(payload.bookMetadata)
        progressStore.applyBackup(
            items: payload.progress,
            lastSession: payload.lastOpenedSession,
            replace: replace
        )
        annotationStore.applyBackup(payload.annotations, replace: replace)
        statsStore.applyBackup(payload.stats, replace: replace)

        return BackupRestoreSummary(
            progressCount: payload.progress.count,
            bookmarkCount: payload.annotations.bookmarks.count,
            highlightCount: payload.annotations.highlights.count,
            statDaysCount: payload.stats.dailySeconds.count,
            bookMetaCount: payload.bookMetadata.count
        )
    }
}
