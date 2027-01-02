import XCTest
@testable import BilingualReader

final class PersistenceAndBackupTests: XCTestCase {
    @MainActor
    func testProgressStorePersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("progress-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store1 = ProgressStore(directory: tempDir)
        let saved = ReadingProgress(
            bookId: "the-conquest-of-happiness",
            format: .json,
            chapterIndex: 3,
            chapterId: "03-competition",
            blockId: "ch03-b005",
            scrollFraction: 0.45,
            overallFraction: 0.21,
            lastReadAt: Date()
        )
        store1.save(saved)

        let store2 = ProgressStore(directory: tempDir)
        let restored = store2.progress(for: "the-conquest-of-happiness", format: .json)
        XCTAssertEqual(restored?.chapterIndex, 3)
        XCTAssertEqual(restored?.blockId, "ch03-b005")
        XCTAssertEqual(restored?.percentText, "21%")
        XCTAssertEqual(store2.lastOpenedSession?.bookId, "the-conquest-of-happiness")
        XCTAssertEqual(store2.lastOpenedSession?.format, .json)
    }

    @MainActor
    func testAnnotationStorePersistenceAndMarkdownExport() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("anno-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store1 = AnnotationStore(directory: tempDir)
        let added = store1.toggleBookmark(
            bookId: "the-conquest-of-happiness",
            format: .json,
            chapterIndex: 1,
            chapterId: "01-what-makes-people-unhappy",
            blockId: "ch01-b001",
            title: "第一章：什么使人不幸福？",
            snippet: "Animals are happy so long as they have health."
        )
        XCTAssertTrue(added)

        let hl = store1.addHighlight(
            bookId: "the-conquest-of-happiness",
            chapterIndex: 1,
            chapterId: "01-what-makes-people-unhappy",
            chapterTitle: "第一章：什么使人不幸福？",
            blockId: "ch01-b001",
            language: "en",
            range: NSRange(location: 0, length: 17),
            color: .yellow,
            quote: "Animals are happy",
            note: "开篇点题"
        )
        XCTAssertEqual(store1.highlights(for: "the-conquest-of-happiness", blockId: "ch01-b001", language: "en").count, 1)

        // Round-trip reload
        let store2 = AnnotationStore(directory: tempDir)
        XCTAssertEqual(store2.bookmarks(for: "the-conquest-of-happiness").count, 1)
        XCTAssertEqual(store2.highlights(for: "the-conquest-of-happiness").count, 1)
        XCTAssertEqual(store2.highlights(for: "the-conquest-of-happiness").first?.id, hl.id)

        let md = store2.exportMarkdown(bookTitle: "幸福之路", bookId: "the-conquest-of-happiness")
        XCTAssertTrue(md.contains("# 幸福之路"))
        XCTAssertTrue(md.contains("Animals are happy"))
        XCTAssertTrue(md.contains("开篇点题"))
        XCTAssertTrue(md.contains("## 书签（1）"))
    }

    @MainActor
    func testDebouncedProgressScheduleAndFlush() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("debounce-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ProgressStore(directory: tempDir, debounceNanoseconds: 5_000_000_000)
        for step in 1...5 {
            store.scheduleSave(
                ReadingProgress(
                    bookId: "book-1",
                    format: .epub,
                    chapterIndex: step,
                    chapterId: "ch-\(step)",
                    blockId: nil,
                    scrollFraction: Double(step) * 0.15,
                    overallFraction: Double(step) * 0.1,
                    lastReadAt: Date()
                )
            )
        }
        store.flush()

        let reloaded = ProgressStore(directory: tempDir)
        let restored = reloaded.progress(for: "book-1", format: .epub)
        XCTAssertEqual(restored?.chapterIndex, 5)
        XCTAssertEqual(restored?.scrollFraction ?? 0, 0.75, accuracy: 0.001)
    }

    func testKeychainStoreRoundTrip() {
        let testService = "com.litchifox.bilingualreader.tests.keychain"
        let account = "token-\(UUID().uuidString)"
        defer { KeychainStore.delete(account: account, service: testService) }

        XCTAssertNil(KeychainStore.read(account: account, service: testService))
        XCTAssertTrue(KeychainStore.save("ghp_test_secret_123", account: account, service: testService))
        XCTAssertEqual(KeychainStore.read(account: account, service: testService), "ghp_test_secret_123")

        XCTAssertTrue(KeychainStore.save("ghp_updated_456", account: account, service: testService))
        XCTAssertEqual(KeychainStore.read(account: account, service: testService), "ghp_updated_456")

        XCTAssertTrue(KeychainStore.delete(account: account, service: testService))
        XCTAssertNil(KeychainStore.read(account: account, service: testService))
    }

    @MainActor
    func testEPUBAndPDFHighlightsPersistenceAndExport() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("epub-pdf-hl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AnnotationStore(directory: tempDir)
        store.addHighlight(
            bookId: "b1",
            format: .epub,
            chapterIndex: 2,
            chapterId: "ch003",
            chapterTitle: "Chapter III",
            blockId: "ch003",
            language: "epub",
            range: NSRange(location: 42, length: 18),
            color: .green,
            quote: "Happiness is zest.",
            note: "EPUB note"
        )
        store.addHighlight(
            bookId: "b1",
            format: .pdf,
            chapterIndex: 5,
            chapterId: "page-5",
            chapterTitle: "第 6 页",
            blockId: "page-5",
            language: "pdf",
            range: NSRange(location: 0, length: 12),
            color: .pink,
            quote: "PDF quote...",
            note: "PDF note",
            pdfRects: [[10.0, 20.0, 120.0, 16.0]]
        )
        store.addHighlight(
            bookId: "b1",
            format: .json,
            chapterIndex: 0,
            chapterId: "ch0",
            chapterTitle: "Preface",
            blockId: "ch0-b1",
            language: "en",
            range: NSRange(location: 0, length: 10),
            color: .yellow,
            quote: "JSON quote",
            note: ""
        )

        let reloaded = AnnotationStore(directory: tempDir)
        XCTAssertEqual(reloaded.highlights(for: "b1", format: .json).count, 1)
        XCTAssertEqual(reloaded.highlights(for: "b1", format: .epub).count, 1)
        XCTAssertEqual(reloaded.highlights(for: "b1", format: .pdf).count, 1)
        XCTAssertEqual(reloaded.highlights(for: "b1", format: .asciidoc).count, 0)
        XCTAssertEqual(reloaded.highlights(for: "b1", chapterIndex: 2, language: "epub", format: .epub).count, 1)
        let pdfHLs = reloaded.highlights(for: "b1", chapterIndex: 5, language: "pdf", format: .pdf)
        XCTAssertEqual(pdfHLs.count, 1)
        XCTAssertEqual(pdfHLs.first?.pdfRects?.first, [10.0, 20.0, 120.0, 16.0])

        let md = reloaded.exportMarkdown(bookTitle: "测试书", bookId: "b1")
        XCTAssertTrue(md.contains("[EPUB · 薄荷]"))
        XCTAssertTrue(md.contains("[PDF · 樱粉]"))
    }

    @MainActor
    func testReadingStatsStoreStreakAndPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("stats-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: today)!

        let store1 = ReadingStatsStore(directory: tempDir)
        store1.record(seconds: 600, bookId: "book-a", on: twoDaysAgo)
        store1.record(seconds: 900, bookId: "book-a", on: yesterday)
        store1.record(seconds: 300, bookId: "book-b", on: today)

        XCTAssertEqual(store1.currentStreakDays(asOf: today), 3)
        XCTAssertEqual(store1.last7Days(asOf: today).count, 7)
        XCTAssertEqual(store1.seconds(for: "book-a"), 1500)

        let store2 = ReadingStatsStore(directory: tempDir)
        XCTAssertEqual(store2.totalSeconds, 1800)
        XCTAssertEqual(store2.currentStreakDays(asOf: today), 3)
        XCTAssertEqual(ReadingStatsStore.formatDuration(3900), "1 小时 5 分")
    }

    @MainActor
    func testCrossMidnightReadingStatsSplit() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("midnight-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 23, minute: 40, second: 0))!
        let end = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 0, minute: 20, second: 0))!

        let store = ReadingStatsStore(directory: tempDir)
        store.recordSession(from: start, to: end, bookId: "book-midnight", calendar: cal)

        XCTAssertEqual(store.dailySeconds["2026-12-30"], 1200)
        XCTAssertEqual(store.dailySeconds["2026-12-31"], 1200)
        XCTAssertEqual(store.seconds(for: "book-midnight"), 2400)
        XCTAssertEqual(store.currentStreakDays(asOf: end, calendar: cal), 2)
    }

    @MainActor
    func testLegacyV1HighlightsMigrationInfersAsciiDocAndPersistsV2() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-hl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Simulate legacy v1 reader-annotations.json without `format` or `schemaVersion`
        let now = Date().timeIntervalSinceReferenceDate
        let legacyJSON: [String: Any] = [
            "bookmarks": [],
            "highlights": [
                [
                    "id": UUID().uuidString,
                    "bookId": "book-1",
                    "chapterIndex": 0,
                    "chapterTitle": "Doc",
                    "blockId": "p-12",
                    "language": "zh",
                    "utf16Start": 0,
                    "utf16Length": 5,
                    "color": "yellow",
                    "quote": "AsciiDoc 段落",
                    "note": "",
                    "createdAt": now,
                    "updatedAt": now
                ],
                [
                    "id": UUID().uuidString,
                    "bookId": "book-1",
                    "chapterIndex": 1,
                    "chapterId": "01-ch1",
                    "chapterTitle": "Ch 1",
                    "blockId": "ch01-b001",
                    "language": "en",
                    "utf16Start": 0,
                    "utf16Length": 7,
                    "color": "blue",
                    "quote": "Animals",
                    "note": "",
                    "createdAt": now,
                    "updatedAt": now
                ],
                [
                    "id": UUID().uuidString,
                    "bookId": "book-1",
                    "chapterIndex": 3,
                    "chapterTitle": "Page 4",
                    "blockId": "page-3",
                    "language": "pdf",
                    "utf16Start": 0,
                    "utf16Length": 4,
                    "color": "pink",
                    "quote": "PDF",
                    "note": "",
                    "createdAt": now,
                    "updatedAt": now
                ]
            ]
        ]
        let fileURL = tempDir.appendingPathComponent("reader-annotations.json")
        let rawData = try JSONSerialization.data(withJSONObject: legacyJSON)
        try rawData.write(to: fileURL)

        let store = AnnotationStore(directory: tempDir)
        XCTAssertEqual(store.highlights(for: "book-1", format: .asciidoc).count, 1)
        XCTAssertEqual(store.highlights(for: "book-1", format: .json).count, 1)
        XCTAssertEqual(store.highlights(for: "book-1", format: .pdf).count, 1)

        // Verify v2 schemaVersion was persisted back to disk
        let persistedData = try Data(contentsOf: fileURL)
        let persisted = try JSONDecoder().decode(AnnotationArchive.self, from: persistedData)
        XCTAssertEqual(persisted.schemaVersion, AnnotationArchive.currentSchemaVersion)
    }

    @MainActor
    func testBackupVersionValidationAndLocalBookFingerprintRemapping() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bk-remap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = UserDefaults(suiteName: "test.bk.remap.\(UUID().uuidString)")!
        let lib = LibraryStore(documentsDirectory: dir, defaults: suite)
        let set = ReaderSettings(defaults: suite)
        let prog = ProgressStore(directory: dir)
        let ann = AnnotationStore(directory: dir)
        let stat = ReadingStatsStore(directory: dir)

        // 1. Reject invalid format
        XCTAssertThrowsError(try BackupService.validateAndDecode(Data("{\"foo\":1}".utf8))) { error in
            XCTAssertEqual(error as? BackupError, .invalidBackupFormat)
        }

        // 2. Reject unsupported future major version 2.0
        let futurePayload = ReaderBackupPayload(
            schemaVersion: "2.0",
            exportedAt: Date(),
            settings: ReaderSettingsSnapshot(),
            repoOwner: "litchifox",
            repoName: "bilingual-books",
            repoBranch: "main",
            bookMetadata: [],
            progress: [:],
            lastOpenedSession: nil,
            annotations: AnnotationArchive(bookmarks: [], highlights: []),
            stats: ReadingStatsArchive(dailySeconds: ["2026-12-31": 60], bookSeconds: [:])
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let futureData = try enc.encode(futurePayload)
        XCTAssertThrowsError(try BackupService.validateAndDecode(futureData)) { error in
            XCTAssertEqual(error as? BackupError, .unsupportedSchemaVersion("2.0"))
        }

        // 3. Re-associate a local imported file whose legacy backup had an old random local-xxxx bookId
        let sampleLocalMD = dir.appendingPathComponent("MyNotes.md")
        try "# My Local Book / 我的本地书\n\n> Hello world\n\n你好世界\n".write(to: sampleLocalMD, atomically: true, encoding: .utf8)
        let imported = try lib.importLocalFile(from: sampleLocalMD)
        XCTAssertNotNil(imported.contentFingerprint)

        let oldRandomId = "local-deadbeef"
        let backupWithOldId = ReaderBackupPayload(
            schemaVersion: "1.1",
            exportedAt: Date(),
            settings: ReaderSettingsSnapshot(),
            repoOwner: "litchifox",
            repoName: "bilingual-books",
            repoBranch: "main",
            bookMetadata: [
                BookMetadataBackup(
                    bookId: oldRandomId,
                    slug: oldRandomId,
                    isFavorite: true,
                    category: "个人笔记",
                    contentFingerprint: imported.contentFingerprint,
                    titleEn: imported.titleEn,
                    titleZh: imported.titleZh
                )
            ],
            progress: [
                "\(oldRandomId)::markdown": ReadingProgress(
                    bookId: oldRandomId,
                    format: .markdown,
                    chapterIndex: 0,
                    chapterId: nil,
                    blockId: "p-3",
                    scrollFraction: 0.6,
                    overallFraction: 0.6,
                    lastReadAt: Date()
                )
            ],
            lastOpenedSession: LastOpenedSession(bookId: oldRandomId, format: .markdown, openedAt: Date()),
            annotations: AnnotationArchive(
                bookmarks: [
                    BookBookmark(
                        bookId: oldRandomId,
                        format: .markdown,
                        chapterIndex: 0,
                        chapterId: nil,
                        blockId: "p-3",
                        title: "我的本地书",
                        snippet: "你好世界"
                    )
                ],
                highlights: []
            ),
            stats: ReadingStatsArchive(dailySeconds: ["2026-12-31": 420], bookSeconds: [oldRandomId: 420])
        )

        let backupData = try enc.encode(backupWithOldId)
        let summary = try BackupService.restore(
            from: backupData,
            libraryStore: lib,
            settings: set,
            progressStore: prog,
            annotationStore: ann,
            statsStore: stat,
            replace: false
        )

        XCTAssertEqual(summary.remappedBooksCount, 1)
        XCTAssertEqual(prog.progress(for: imported.id, format: .markdown)?.blockId, "p-3")
        XCTAssertEqual(prog.lastOpenedSession?.bookId, imported.id)
        XCTAssertEqual(ann.bookmarks(for: imported.id, format: .markdown).count, 1)
        XCTAssertEqual(stat.seconds(for: imported.id), 420)
        XCTAssertEqual(lib.books.first(where: { $0.id == imported.id })?.isFavorite, true)
        XCTAssertEqual(lib.books.first(where: { $0.id == imported.id })?.category, "个人笔记")
    }

    @MainActor
    func testOfflineBackupExportAndSmartMergeRestore() throws {
        let dir1 = FileManager.default.temporaryDirectory.appendingPathComponent("bk-src-\(UUID().uuidString)")
        let dir2 = FileManager.default.temporaryDirectory.appendingPathComponent("bk-dst-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir2, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dir1)
            try? FileManager.default.removeItem(at: dir2)
        }

        let suite1 = UserDefaults(suiteName: "test.bk.src.\(UUID().uuidString)")!
        let suite2 = UserDefaults(suiteName: "test.bk.dst.\(UUID().uuidString)")!

        let lib1 = LibraryStore(documentsDirectory: dir1, defaults: suite1)
        let set1 = ReaderSettings(defaults: suite1)
        let prog1 = ProgressStore(directory: dir1)
        let ann1 = AnnotationStore(directory: dir1)
        let stat1 = ReadingStatsStore(directory: dir1)

        set1.baseFontSize = 20.5
        set1.pageTurnStyle = .paged
        if let sampleId = lib1.books.first?.id {
            lib1.toggleFavorite(bookId: sampleId)
            lib1.setCategory("经典哲学", for: sampleId)
            prog1.save(
                ReadingProgress(
                    bookId: sampleId,
                    format: .json,
                    chapterIndex: 4,
                    chapterId: "04-boredom-and-excitement",
                    blockId: "ch04-b003",
                    charOffset: 240,
                    scrollFraction: 0.5,
                    overallFraction: 0.28,
                    lastReadAt: Date()
                )
            )
            ann1.addHighlight(
                bookId: sampleId,
                format: .json,
                chapterIndex: 4,
                chapterId: "04-boredom-and-excitement",
                chapterTitle: "第四章",
                blockId: "ch04-b003",
                language: "en",
                range: NSRange(location: 10, length: 22),
                color: .blue,
                quote: "Boredom is a vital problem",
                note: "重要观点"
            )
            stat1.record(seconds: 720, bookId: sampleId)
        }

        let backupData = try BackupService.encodeBackupData(
            libraryStore: lib1,
            settings: set1,
            progressStore: prog1,
            annotationStore: ann1,
            statsStore: stat1
        )
        // Verify Token is never leaked into exported backup JSON
        let backupJSONString = String(data: backupData, encoding: .utf8) ?? ""
        XCTAssertFalse(backupJSONString.contains("ghp_"))

        // Restore into a fresh destination environment
        let lib2 = LibraryStore(documentsDirectory: dir2, defaults: suite2)
        let set2 = ReaderSettings(defaults: suite2)
        let prog2 = ProgressStore(directory: dir2)
        let ann2 = AnnotationStore(directory: dir2)
        let stat2 = ReadingStatsStore(directory: dir2)

        let summary = try BackupService.restore(
            from: backupData,
            libraryStore: lib2,
            settings: set2,
            progressStore: prog2,
            annotationStore: ann2,
            statsStore: stat2,
            replace: false
        )

        XCTAssertEqual(set2.baseFontSize, 20.5)
        XCTAssertEqual(set2.pageTurnStyle, .paged)
        XCTAssertEqual(summary.highlightCount, 1)
        XCTAssertEqual(stat2.totalSeconds, 720)
        if let sampleId = lib2.books.first?.id {
            XCTAssertEqual(prog2.progress(for: sampleId, format: .json)?.charOffset, 240)
            XCTAssertEqual(lib2.books.first?.isFavorite, true)
        }
    }

    @MainActor
    func testBackupMappingRejectsSameTitleBooksWithConflictingFingerprintsOrAmbiguity() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bk-conflict-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = UserDefaults(suiteName: "test.bk.conflict.\(UUID().uuidString)")!
        let lib = LibraryStore(documentsDirectory: dir, defaults: suite)

        // Import two distinct local books that share the exact same title
        let file1 = dir.appendingPathComponent("EditionA.md")
        try "# Shared Title / 同名书\n\n> Edition A text\n\n版本甲内容\n".write(to: file1, atomically: true, encoding: .utf8)
        let bookA = try lib.importLocalFile(from: file1)

        let file2 = dir.appendingPathComponent("EditionB.md")
        try "# Shared Title / 同名书\n\n> Edition B text\n\n版本乙内容\n".write(to: file2, atomically: true, encoding: .utf8)
        let bookB = try lib.importLocalFile(from: file2)
        XCTAssertNotEqual(bookA.id, bookB.id)

        // 1. Ambiguous title-only backup must NOT blindly attach to either book
        let ambiguousEntry = BookMetadataBackup(
            bookId: "old-ambiguous",
            slug: "local-ambig",
            isFavorite: true,
            category: "测试",
            contentFingerprint: nil,
            titleEn: "Shared Title",
            titleZh: "同名书"
        )
        let ambigMap = lib.resolveBookIdMapping(for: [ambiguousEntry])
        XCTAssertEqual(ambigMap["old-ambiguous"], "old-ambiguous")

        // 2. Conflicting fingerprint with matching title must NOT attach even if unique
        let uniqueFile = dir.appendingPathComponent("Unique.md")
        try "# Unique Book / 唯一书名\n\n> Original\n\n原文\n".write(to: uniqueFile, atomically: true, encoding: .utf8)
        _ = try lib.importLocalFile(from: uniqueFile)

        let conflictingEntry = BookMetadataBackup(
            bookId: "old-different-edition",
            slug: "local-diff",
            isFavorite: false,
            category: "",
            contentFingerprint: "00000000000000000000000000000000",
            titleEn: "Unique Book",
            titleZh: "唯一书名"
        )
        let conflictMap = lib.resolveBookIdMapping(for: [conflictingEntry])
        XCTAssertEqual(conflictMap["old-different-edition"], "old-different-edition")
    }

    @MainActor
    func testDuplicateLocalImportLeavesNoOrphanedStorageFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dup-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = UserDefaults(suiteName: "test.dup.import.\(UUID().uuidString)")!
        let lib = LibraryStore(documentsDirectory: dir, defaults: suite)

        let srcFile = dir.appendingPathComponent("Repeat.md")
        try "# Repeat Book / 重复导入测试\n\n> Same content\n\n相同内容\n".write(to: srcFile, atomically: true, encoding: .utf8)

        let first = try lib.importLocalFile(from: srcFile)
        let firstPath = first.assets[.markdown]?.localRelativePath
        XCTAssertNotNil(firstPath)

        // Import the exact same file 3 more times
        for _ in 0..<3 {
            let again = try lib.importLocalFile(from: srcFile)
            XCTAssertEqual(again.id, first.id)
            XCTAssertEqual(again.assets[.markdown]?.localRelativePath, firstPath)
        }

        // Verify only 1 folder exists under Library/Imported (no orphaned duplicate copies!)
        let importedDir = dir.appendingPathComponent("Library/Imported", isDirectory: true)
        let folders = try FileManager.default.contentsOfDirectory(atPath: importedDir.path)
        XCTAssertEqual(folders.count, 1)
    }

    func testMultiPagePDFHighlightPersistenceAndLegacyFallback() throws {
        // 1. Multi-page highlight preserves rects on both page 2 and page 3 through JSON round-trip
        let multi = TextHighlight(
            bookId: "pdf-book",
            format: .pdf,
            chapterIndex: 2,
            chapterId: "page-2",
            chapterTitle: "Book · 第 3–4 页",
            blockId: "page-2",
            language: "pdf",
            utf16Start: 0,
            utf16Length: 40,
            color: .yellow,
            quote: "Cross page selection text",
            note: "跨页笔记",
            pdfPageRects: [
                PDFPageHighlightRects(pageIndex: 2, rects: [[10, 20, 200, 14]]),
                PDFPageHighlightRects(pageIndex: 3, rects: [[10, 700, 180, 14], [10, 680, 120, 14]])
            ]
        )

        let encoded = try JSONEncoder().encode(multi)
        let decoded = try JSONDecoder().decode(TextHighlight.self, from: encoded)
        XCTAssertEqual(decoded.resolvedPDFPageRects.count, 2)
        XCTAssertEqual(decoded.resolvedPDFPageRects[0].pageIndex, 2)
        XCTAssertEqual(decoded.resolvedPDFPageRects[1].pageIndex, 3)
        XCTAssertEqual(decoded.resolvedPDFPageRects[1].rects.count, 2)

        // 2. Legacy single-page highlight (without pdfPageRects) still resolves seamlessly
        let legacy = TextHighlight(
            bookId: "pdf-book",
            format: .pdf,
            chapterIndex: 5,
            chapterId: "page-5",
            chapterTitle: "Book · 第 6 页",
            blockId: "page-5",
            language: "pdf",
            utf16Start: 0,
            utf16Length: 10,
            color: .blue,
            quote: "Legacy PDF",
            pdfRects: [[12, 34, 100, 16]]
        )
        XCTAssertEqual(legacy.resolvedPDFPageRects.count, 1)
        XCTAssertEqual(legacy.resolvedPDFPageRects[0].pageIndex, 5)
        XCTAssertEqual(legacy.resolvedPDFPageRects[0].rects, [[12, 34, 100, 16]])
    }
}
