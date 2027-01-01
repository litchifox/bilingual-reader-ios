import Foundation

enum BackupError: LocalizedError, Equatable {
    case invalidBackupFormat
    case unsupportedSchemaVersion(String)
    case emptyBackup

    var errorDescription: String? {
        switch self {
        case .invalidBackupFormat:
            return "所选文件不是有效的双语阅读备份文件（JSON 结构不匹配）。"
        case .unsupportedSchemaVersion(let version):
            return "不支持的备份文件版本（v\(version)），请更新 App 后再导入。"
        case .emptyBackup:
            return "备份文件不包含可恢复的进度、书签、笔记或统计数据。"
        }
    }
}

struct BookMetadataBackup: Codable, Equatable, Sendable {
    let bookId: String
    let slug: String
    let isFavorite: Bool
    let category: String
    let contentFingerprint: String?
    let titleEn: String?
    let titleZh: String?
    let authorEn: String?
    let authorZh: String?

    init(
        bookId: String,
        slug: String,
        isFavorite: Bool,
        category: String,
        contentFingerprint: String? = nil,
        titleEn: String? = nil,
        titleZh: String? = nil,
        authorEn: String? = nil,
        authorZh: String? = nil
    ) {
        self.bookId = bookId
        self.slug = slug
        self.isFavorite = isFavorite
        self.category = category
        self.contentFingerprint = contentFingerprint
        self.titleEn = titleEn
        self.titleZh = titleZh
        self.authorEn = authorEn
        self.authorZh = authorZh
    }
}

struct ReaderBackupPayload: Codable, Equatable, Sendable {
    static let currentSchemaVersion = "1.1"
    static let supportedMajorVersion = 1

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
    let remappedBooksCount: Int

    var summaryText: String {
        let remapNote = remappedBooksCount > 0 ? "（自动关联 \(remappedBooksCount) 本本地书籍）" : ""
        return "恢复完成：\(progressCount) 条进度、\(bookmarkCount) 条书签、\(highlightCount) 条划线笔记、\(statDaysCount) 天阅读统计\(remapNote)"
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
        let meta = libraryStore.books.map { book in
            BookMetadataBackup(
                bookId: book.id,
                slug: book.slug,
                isFavorite: book.isFavorite,
                category: book.category,
                contentFingerprint: book.contentFingerprint,
                titleEn: book.titleEn,
                titleZh: book.titleZh,
                authorEn: book.authorEn,
                authorZh: book.authorZh
            )
        }
        return ReaderBackupPayload(
            schemaVersion: ReaderBackupPayload.currentSchemaVersion,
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

    /// Validates backup schema version & structure strictly before mutating any local store.
    static func validateAndDecode(_ data: Data) throws -> ReaderBackupPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let payload: ReaderBackupPayload
        do {
            payload = try decoder.decode(ReaderBackupPayload.self, from: data)
        } catch {
            throw BackupError.invalidBackupFormat
        }

        guard isSupportedSchemaVersion(payload.schemaVersion) else {
            throw BackupError.unsupportedSchemaVersion(payload.schemaVersion)
        }

        let hasAnyData = !payload.progress.isEmpty
            || !payload.annotations.bookmarks.isEmpty
            || !payload.annotations.highlights.isEmpty
            || !payload.stats.dailySeconds.isEmpty
            || !payload.bookMetadata.isEmpty
            || payload.lastOpenedSession != nil
        guard hasAnyData else {
            throw BackupError.emptyBackup
        }

        return payload
    }

    static func isSupportedSchemaVersion(_ version: String) -> Bool {
        let parts = version.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard let majorStr = parts.first,
              let major = Int(majorStr),
              major == ReaderBackupPayload.supportedMajorVersion else {
            return false
        }
        return true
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
        // 1. Validate completely before applying any changes
        let payload = try validateAndDecode(data)

        // 2. Build oldBookId -> currentBookId mapping (handles re-imported local files via contentFingerprint!)
        let idMap = libraryStore.resolveBookIdMapping(for: payload.bookMetadata)
        let remappedCount = idMap.filter { $0.key != $0.value }.count

        func mapBookId(_ oldId: String) -> String {
            idMap[oldId] ?? oldId
        }

        // 3. Remap progress dictionary, last session, annotations, and book stats
        var remappedProgress: [String: ReadingProgress] = [:]
        for (_, prog) in payload.progress {
            let newId = mapBookId(prog.bookId)
            let updatedProg = ReadingProgress(
                bookId: newId,
                format: prog.format,
                chapterIndex: prog.chapterIndex,
                chapterId: prog.chapterId,
                blockId: prog.blockId,
                charOffset: prog.charOffset,
                charOffsetLanguage: prog.charOffsetLanguage,
                charOffsetFraction: prog.charOffsetFraction,
                scrollFraction: prog.scrollFraction,
                overallFraction: prog.overallFraction,
                lastReadAt: prog.lastReadAt
            )
            let newKey = progressStore.key(bookId: newId, format: prog.format)
            if let existing = remappedProgress[newKey] {
                if updatedProg.lastReadAt > existing.lastReadAt {
                    remappedProgress[newKey] = updatedProg
                }
            } else {
                remappedProgress[newKey] = updatedProg
            }
        }

        let remappedSession: LastOpenedSession? = payload.lastOpenedSession.map { session in
            LastOpenedSession(
                bookId: mapBookId(session.bookId),
                format: session.format,
                openedAt: session.openedAt
            )
        }

        let remappedBookmarks: [BookBookmark] = payload.annotations.bookmarks.map { bm in
            BookBookmark(
                id: bm.id,
                bookId: mapBookId(bm.bookId),
                format: bm.format,
                chapterIndex: bm.chapterIndex,
                chapterId: bm.chapterId,
                blockId: bm.blockId,
                title: bm.title,
                snippet: bm.snippet,
                createdAt: bm.createdAt
            )
        }

        let remappedHighlights: [TextHighlight] = payload.annotations.highlights.map { hl in
            TextHighlight(
                id: hl.id,
                bookId: mapBookId(hl.bookId),
                format: hl.format,
                chapterIndex: hl.chapterIndex,
                chapterId: hl.chapterId,
                chapterTitle: hl.chapterTitle,
                blockId: hl.blockId,
                language: hl.language,
                utf16Start: hl.utf16Start,
                utf16Length: hl.utf16Length,
                color: hl.color,
                quote: hl.quote,
                note: hl.note,
                pdfRects: hl.pdfRects,
                pdfPageRects: hl.pdfPageRects,
                createdAt: hl.createdAt,
                updatedAt: hl.updatedAt
            )
        }

        var remappedBookSeconds: [String: Int] = [:]
        for (oldBookId, secs) in payload.stats.bookSeconds {
            let newId = mapBookId(oldBookId)
            remappedBookSeconds[newId] = max(remappedBookSeconds[newId, default: 0], secs)
        }
        let remappedStats = ReadingStatsArchive(
            dailySeconds: payload.stats.dailySeconds,
            bookSeconds: remappedBookSeconds
        )

        // 4. Atomically apply validated & remapped data to all stores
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
        libraryStore.applyMetadataBackup(payload.bookMetadata, idMapping: idMap)
        progressStore.applyBackup(
            items: remappedProgress,
            lastSession: remappedSession,
            replace: replace
        )
        annotationStore.applyBackup(
            AnnotationArchive(bookmarks: remappedBookmarks, highlights: remappedHighlights),
            replace: replace
        )
        statsStore.applyBackup(remappedStats, replace: replace)

        return BackupRestoreSummary(
            progressCount: remappedProgress.count,
            bookmarkCount: remappedBookmarks.count,
            highlightCount: remappedHighlights.count,
            statDaysCount: remappedStats.dailySeconds.count,
            bookMetaCount: payload.bookMetadata.count,
            remappedBooksCount: remappedCount
        )
    }
}
