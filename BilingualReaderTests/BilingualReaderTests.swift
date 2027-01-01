import AVFoundation
import XCTest
@testable import BilingualReader

final class BilingualReaderTests: XCTestCase {
    private var sampleDirectory: URL {
        let bundleURL = Bundle.main.resourceURL!.appendingPathComponent("SampleBooks/the-conquest-of-happiness")
        return bundleURL
    }

    func testDecodeBundledBookJSON() throws {
        let url = sampleDirectory.appendingPathComponent("book.json")
        let data = try Data(contentsOf: url)
        let book = try JSONDecoder().decode(StructuredBook.self, from: data)

        XCTAssertEqual(book.id, "the-conquest-of-happiness")
        XCTAssertEqual(book.title.en, "The Conquest of Happiness")
        XCTAssertEqual(book.title.zh, "幸福之路")
        XCTAssertEqual(book.author.en, "Bertrand Russell")
        XCTAssertEqual(book.chapters.count, 18)
        XCTAssertEqual(book.parts.count, 3)
        XCTAssertEqual(book.footnotes.count, 4)

        let epigraphBlock = book.sortedChapters[0].blocks.first { $0.type == .verse }
        XCTAssertNotNil(epigraphBlock)
        XCTAssertEqual(epigraphBlock?.attribution?.en, "Walt Whitman")

        let fn = book.footnote(for: "ch02-1")
        XCTAssertNotNil(fn)
        XCTAssertTrue(fn?.en.contains("Ecclesiastes") == true)
    }

    func testInlineMarkupParserTokensAndLinks() {
        let input = "What did Solomon[^ch02-1] know about *ennui* and **happiness**?"
        let tokens = InlineMarkupParser.tokenize(input)

        XCTAssertEqual(
            tokens,
            [
                .text("What did Solomon"),
                .footnoteRef(id: "ch02-1", label: "1"),
                .text(" know about "),
                .italic("ennui"),
                .text(" and "),
                .bold("happiness"),
                .text("?")
            ]
        )

        let style = InlineMarkupParser.StyleConfig(
            baseFont: .systemFont(ofSize: 16),
            italicFont: .italicSystemFont(ofSize: 16),
            boldFont: .boldSystemFont(ofSize: 16),
            boldItalicFont: .boldSystemFont(ofSize: 16),
            textColor: .label,
            accentColor: .systemBlue,
            lineSpacing: 4,
            alignment: .natural
        )
        let attributed = InlineMarkupParser.buildAttributedString(from: input, style: style)
        var foundLink: URL?
        attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if let url = value as? URL {
                foundLink = url
            }
        }
        XCTAssertEqual(foundLink?.scheme, InlineMarkupParser.footnoteURLScheme)
        XCTAssertEqual(foundLink?.host, "ch02-1")
    }

    func testBundledEPUB3ExtractionAndParsing() throws {
        let epubURL = sampleDirectory.appendingPathComponent("The-Conquest-of-Happiness-Bilingual.epub")
        let tempCache = FileManager.default.temporaryDirectory.appendingPathComponent("epub-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempCache) }

        let pkg = try EPUBParser.parse(epubURL: epubURL, cacheBaseDirectory: tempCache)
        XCTAssertTrue(pkg.title.contains("The Conquest of Happiness"))
        XCTAssertTrue(pkg.author.contains("Bertrand Russell"))
        XCTAssertGreaterThanOrEqual(pkg.spine.count, 10)
        XCTAssertGreaterThanOrEqual(pkg.toc.count, 10)

        for item in pkg.spine {
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.fileURL.path), "Missing spine file \(item.href)")
        }
    }

    func testBundledMarkdownParsing() throws {
        let mdURL = sampleDirectory.appendingPathComponent("The-Conquest-of-Happiness-Bilingual.md")
        let raw = try String(contentsOf: mdURL, encoding: .utf8)
        let doc = BilingualMarkdownParser.parse(raw)

        XCTAssertEqual(doc.title, "The Conquest of Happiness / 幸福之路")
        XCTAssertGreaterThanOrEqual(doc.headings.count, 18)

        let quoteCount = doc.nodes.filter {
            if case .blockquote = $0.kind { return true }
            return false
        }.count
        let paraCount = doc.nodes.filter {
            if case .paragraph = $0.kind { return true }
            return false
        }.count

        XCTAssertGreaterThan(quoteCount, 150)
        XCTAssertGreaterThan(paraCount, 150)
    }

    func testGitHubTreeBookDiscovery() {
        let entries: [GitHubTreeResponse.Entry] = [
            .init(path: "README.md", type: "blob", sha: "000"),
            .init(path: "the-conquest-of-happiness/README.md", type: "blob", sha: "100"),
            .init(path: "the-conquest-of-happiness/TRANSLATION_BIBLE.md", type: "blob", sha: "101"),
            .init(path: "the-conquest-of-happiness/The-Conquest-of-Happiness-Bilingual.md", type: "blob", sha: "102"),
            .init(path: "the-conquest-of-happiness/The-Conquest-of-Happiness-Bilingual.adoc", type: "blob", sha: "107"),
            .init(path: "the-conquest-of-happiness/book.adoc", type: "blob", sha: "108"),
            .init(path: "the-conquest-of-happiness/dist/book.json", type: "blob", sha: "103"),
            .init(path: "the-conquest-of-happiness/dist/The-Conquest-of-Happiness-Bilingual.html", type: "blob", sha: "104"),
            .init(path: "the-conquest-of-happiness/dist/The-Conquest-of-Happiness-Bilingual.epub", type: "blob", sha: "105"),
            .init(path: "the-conquest-of-happiness/source/2015.222834.The-Conquest.pdf", type: "blob", sha: "106"),
            .init(path: "meditations/dist/book.json", type: "blob", sha: "201"),
            .init(path: "meditations/Meditations-Bilingual.md", type: "blob", sha: "202")
        ]

        let discovered = GitHubLibraryService.extractBooks(from: entries)
        XCTAssertEqual(discovered.count, 2)
        XCTAssertEqual(discovered[0].slug, "meditations")
        XCTAssertEqual(discovered[0].files[.json]?.sha, "201")
        XCTAssertEqual(discovered[0].files[.markdown]?.path, "meditations/Meditations-Bilingual.md")

        XCTAssertEqual(discovered[1].slug, "the-conquest-of-happiness")
        XCTAssertEqual(discovered[1].files.count, 6)
        XCTAssertEqual(discovered[1].files[.epub]?.sha, "105")
        XCTAssertEqual(discovered[1].files[.pdf]?.sha, "106")
        XCTAssertEqual(discovered[1].files[.asciidoc]?.sha, "107")
    }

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

    func testSpeechTextCleanerAndQueueBuilding() {
        let cleaned = SpeechTextCleaner.cleanForSpeech("What did Solomon[^ch02-1] know about *ennui* and **happiness**?\nLine two.")
        XCTAssertEqual(cleaned, "What did Solomon know about ennui and happiness? Line two.")

        let blocks = [
            SpeakableBlock(id: "b1", en: "Hello *world*[^fn-1].", zh: "你好世界[^fn-1]。"),
            SpeakableBlock(id: "b2", en: "Second paragraph.", zh: "第二段。")
        ]

        let bilingualQueue = SpeechTextCleaner.buildQueue(blocks: blocks, mode: .bilingual)
        XCTAssertEqual(bilingualQueue.count, 4)
        XCTAssertEqual(bilingualQueue[0].language, .en)
        XCTAssertEqual(bilingualQueue[0].text, "Hello world.")
        XCTAssertEqual(bilingualQueue[1].language, .zh)
        XCTAssertEqual(bilingualQueue[1].text, "你好世界。")
        XCTAssertEqual(bilingualQueue[2].blockId, "b2")

        let enOnly = SpeechTextCleaner.buildQueue(blocks: blocks, mode: .en, startingAtBlockIndex: 1)
        XCTAssertEqual(enOnly.count, 1)
        XCTAssertEqual(enOnly[0].blockId, "b2")

        let zhOnly = SpeechTextCleaner.buildQueue(blocks: blocks, mode: .zh)
        XCTAssertEqual(zhOnly.count, 2)
        XCTAssertTrue(zhOnly.allSatisfy { $0.language == .zh })

        let slowRate = SpeechTextCleaner.avSpeechRate(forSpeedMultiplier: 0.75)
        let normalRate = SpeechTextCleaner.avSpeechRate(forSpeedMultiplier: 1.0)
        let fastRate = SpeechTextCleaner.avSpeechRate(forSpeedMultiplier: 1.5)
        XCTAssertLessThan(slowRate, normalRate)
        XCTAssertLessThan(normalRate, fastRate)
    }

    func testFullTextSearchOnBundledJSON() throws {
        let url = sampleDirectory.appendingPathComponent("book.json")
        let data = try Data(contentsOf: url)
        let book = try JSONDecoder().decode(StructuredBook.self, from: data)

        let enHits = BookSearchEngine.search(in: book, query: "Byron")
        XCTAssertGreaterThan(enHits.count, 0)
        XCTAssertTrue(enHits.contains { $0.language == "en" })

        let zhHits = BookSearchEngine.search(in: book, query: "拜伦")
        XCTAssertGreaterThan(zhHits.count, 0)
        XCTAssertTrue(zhHits.contains { $0.language == "zh" })
    }

    func testJSONPaginationPreservesAllBlocks() throws {
        let url = sampleDirectory.appendingPathComponent("book.json")
        let data = try Data(contentsOf: url)
        let book = try JSONDecoder().decode(StructuredBook.self, from: data)
        let ch1 = book.sortedChapters[1]

        let spec = JSONPaginationEngine.LayoutSpec(
            viewportWidth: 393,
            viewportHeight: 680,
            readingMode: .bilingual,
            fontFamily: .literaryMixed,
            englishFontSize: 16.8,
            chineseFontSize: 17.5,
            lineSpacingMultiplier: 1.68,
            paragraphSpacing: 20,
            isFirstChapter: false
        )

        let pages = JSONPaginationEngine.paginate(chapter: ch1, spec: spec)
        XCTAssertGreaterThan(pages.count, 1)

        // Every block in chapter 1 must appear at least once (long paragraphs may split into sequential slices)
        var seenOrder: [String] = []
        for item in pages.flatMap(\.items) {
            if seenOrder.last != item.block.id {
                seenOrder.append(item.block.id)
            }
        }
        XCTAssertEqual(seenOrder, ch1.blocks.map(\.id))

        // Verify Russell's ultra-long paragraphs actually split cleanly into multiple slices
        let longBlockSlices = pages.flatMap(\.items).filter { $0.block.id == "ch01-b005" }
        XCTAssertGreaterThan(longBlockSlices.count, 1)
        XCTAssertEqual(longBlockSlices.first?.enUTF16Offset, 0)
        XCTAssertGreaterThan(longBlockSlices.last?.enUTF16Offset ?? 0, 0)

        if let lastId = ch1.blocks.last?.id {
            let lastPageIdx = JSONPaginationEngine.pageIndex(in: pages, containing: lastId)
            XCTAssertTrue(pages[lastPageIdx].items.contains { $0.block.id == lastId })
            XCTAssertEqual(pages.last?.items.last?.block.id, lastId)
        }
    }

    func testBilingualAsciiDocParser() {
        let sample = """
        = The Conquest of Happiness / 幸福之路
        Bertrand Russell / 伯特兰·罗素
        :doctype: book
        :lang: zh-CN

        [preface]
        == Epigraph / 卷首题词

        [verse, Walt Whitman]
        ____
        __I think I could turn and live with animals,__
        __I stand and look at them long and long.__
        ____

        我想我可以转过身去， +
        久久不愿离去。

        == Chapter II: Byronic Unhappiness / 第二章：拜伦式的不幸

        ____
        What did Solomonfootnote:ch02-1[__Ecclesiastes__ was not written by Solomon.] know about __ennui__?
        ____

        所罗门footnote:ch02-1[]对倦怠知道什么？
        """

        let doc = BilingualAsciiDocParser.parse(sample)
        XCTAssertEqual(doc.title, "The Conquest of Happiness / 幸福之路")
        XCTAssertEqual(doc.author, "Bertrand Russell / 伯特兰·罗素")
        XCTAssertGreaterThanOrEqual(doc.headings.count, 3)
        XCTAssertEqual(doc.footnotes["ch02-1"], "*Ecclesiastes* was not written by Solomon.")

        let hasVerse = doc.nodes.contains {
            if case .verse(_, let attr) = $0.kind { return attr == "Walt Whitman" }
            return false
        }
        XCTAssertTrue(hasVerse)

        let hasNormalizedQuote = doc.nodes.contains {
            if case .quote(let text) = $0.kind {
                return text.contains("[^ch02-1]") && text.contains("*ennui*")
            }
            return false
        }
        XCTAssertTrue(hasNormalizedQuote)
    }

    func testTechnicalAsciiDocRegressionNoInfiniteLoopAndFullSyntax() {
        // Real-world Spring AI technical AsciiDoc constructs that previously triggered an infinite loop:
        // `====` admonition delimiters, multiline `[cols=...`, `=nospace`, `[[anchor]]`, tables, code blocks, ordered lists.
        let technicalAdoc = """
        = 工具调用循环

        [[the-tool-calling-loop]]
        == 工具调用循环

        对 `ChatClient` 请求调用 `.call()`，详见 xref:advisors/recursive.adoc[递归 Advisor]。

        image::tools/flow.png[工具调用执行流程, width=800]

        1. Advisor 发送请求。
        2. 模型返回工具调用。
           a. 交给 `ToolCallingManager` 执行。
           b. 追加工具结果。

        [source,java]
        ----
        chatClient.prompt("hello")
            .tools(new FileTools())
            .call();
        ----

        [cols="1,2",
         options="header"]
        |====
        | 钩子方法 | 触发时机
        | `doBeforeCall` | 每次迭代前
        | `doAfterCall` | 每次迭代后
        |====

        .社区项目：Spring AI Agent Utils
        [TIP]
        ====
        xref:agents/utils.adoc[Spring AI Agent Utils] 提供 `InterruptAdvisor`。
        ====

        =nospace-edge-case
        [unclosed-bracket-line
        """

        let doc = BilingualAsciiDocParser.parse(technicalAdoc)
        XCTAssertEqual(doc.title, "工具调用循环")
        XCTAssertGreaterThanOrEqual(doc.headings.count, 2)

        let hasCode = doc.nodes.contains {
            if case .codeBlock(let lang, _, let code) = $0.kind {
                return lang == "java" && code.contains("FileTools")
            }
            return false
        }
        XCTAssertTrue(hasCode)

        let hasTable = doc.nodes.contains {
            if case .table(let headers, let rows, _) = $0.kind {
                return headers == ["钩子方法", "触发时机"] && rows.count == 2
            }
            return false
        }
        XCTAssertTrue(hasTable)

        let hasAdmonition = doc.nodes.contains {
            if case .admonition(let kind, let title, let text) = $0.kind {
                return kind == "TIP" && title == "社区项目：Spring AI Agent Utils" && text.contains("Spring AI Agent Utils")
            }
            return false
        }
        XCTAssertTrue(hasAdmonition)

        let hasOrdered = doc.nodes.contains {
            if case .orderedListItem(let marker, _, let indent) = $0.kind {
                return marker == "a." && indent >= 1
            }
            return false
        }
        XCTAssertTrue(hasOrdered)

        let hasImage = doc.nodes.contains {
            if case .image(let path, let alt) = $0.kind {
                return path == "tools/flow.png" && alt == "工具调用执行流程"
            }
            return false
        }
        XCTAssertTrue(hasImage)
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

    func testIntraParagraphCharOffsetPaginationResume() throws {
        let url = sampleDirectory.appendingPathComponent("book.json")
        let data = try Data(contentsOf: url)
        let book = try JSONDecoder().decode(StructuredBook.self, from: data)
        let ch1 = book.sortedChapters[1]

        let spec = JSONPaginationEngine.LayoutSpec(
            viewportWidth: 393,
            viewportHeight: 680,
            readingMode: .bilingual,
            fontFamily: .literaryMixed,
            englishFontSize: 16.8,
            chineseFontSize: 17.5,
            lineSpacingMultiplier: 1.68,
            paragraphSpacing: 20,
            isFirstChapter: false
        )

        JSONPaginationEngine.clearCache()
        let pages = JSONPaginationEngine.cachedPaginate(bookId: "the-conquest-of-happiness", chapter: ch1, spec: spec)
        let slices = pages.flatMap(\.items).filter { $0.block.id == "ch01-b005" }
        XCTAssertGreaterThanOrEqual(slices.count, 2)

        let firstPage = JSONPaginationEngine.pageIndex(in: pages, containing: "ch01-b005", charOffset: 0)
        let secondSliceOffset = slices[1].enUTF16Offset
        let resumedPage = JSONPaginationEngine.pageIndex(in: pages, containing: "ch01-b005", charOffset: secondSliceOffset + 5)
        XCTAssertGreaterThan(resumedPage, firstPage)

        // Cross-language positioning: English mid-paragraph offset should map proportionally in Chinese mode
        let totalEnLen = (ch1.blocks.first(where: { $0.id == "ch01-b005" })!.en as NSString).length
        let midEnOffset = totalEnLen / 2
        let midFraction = Double(midEnOffset) / Double(totalEnLen)
        let crossLangPage = JSONPaginationEngine.pageIndex(
            in: pages,
            containing: "ch01-b005",
            charOffset: midEnOffset,
            charOffsetLanguage: "en",
            charOffsetFraction: midFraction,
            isChineseOffset: true
        )
        let lastSlicePage = JSONPaginationEngine.pageIndex(
            in: pages,
            containing: "ch01-b005",
            charOffset: totalEnLen,
            charOffsetLanguage: "en",
            charOffsetFraction: 1.0,
            isChineseOffset: true
        )
        XCTAssertGreaterThanOrEqual(crossLangPage, firstPage)
        XCTAssertLessThanOrEqual(crossLangPage, lastSlicePage)
    }

    func testPaginationCacheDoesNotCollideAcrossBooks() {
        JSONPaginationEngine.clearCache()
        let spec = JSONPaginationEngine.LayoutSpec(
            viewportWidth: 393,
            viewportHeight: 680,
            readingMode: .bilingual,
            fontFamily: .literaryMixed,
            englishFontSize: 16.8,
            chineseFontSize: 17.5,
            lineSpacingMultiplier: 1.68,
            paragraphSpacing: 20,
            isFirstChapter: true
        )

        let bookAChapter = BookChapter(
            id: "00-frontmatter",
            order: 0,
            partId: "frontmatter",
            title: BilingualText(en: "Preface A", zh: "前言 A"),
            blocks: [BookBlock(id: "b1", type: .paragraph, en: "Book Alpha unique text.", zh: "甲书正文。")]
        )
        let bookBChapter = BookChapter(
            id: "00-frontmatter",
            order: 0,
            partId: "frontmatter",
            title: BilingualText(en: "Preface B", zh: "前言 B"),
            blocks: [BookBlock(id: "b1", type: .paragraph, en: "Book Beta completely different content.", zh: "乙书正文。")]
        )

        let pagesA = JSONPaginationEngine.cachedPaginate(bookId: "book-alpha", chapter: bookAChapter, spec: spec)
        let pagesB = JSONPaginationEngine.cachedPaginate(bookId: "book-beta", chapter: bookBChapter, spec: spec)

        XCTAssertEqual(pagesA.first?.items.first?.block.en, "Book Alpha unique text.")
        XCTAssertEqual(pagesB.first?.items.first?.block.en, "Book Beta completely different content.")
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

    func testLargeBookPerformanceAndPaginationCache() throws {
        // Synthesize a 50-chapter, 1500-block (~450k-word scale) bilingual book to benchmark search & pagination
        let sampleEn = "Human beings ought to be happy in the modern world, yet anxiety and distraction often erode zest. "
        let longEn = String(repeating: sampleEn, count: 14)
        let sampleZh = "在现代世界里，人理应感到幸福，但焦虑与分心往往侵蚀了生活的兴致。"
        let longZh = String(repeating: sampleZh, count: 14)

        var chapters: [BookChapter] = []
        chapters.reserveCapacity(50)
        for ch in 0..<50 {
            var blocks: [BookBlock] = []
            blocks.reserveCapacity(30)
            for b in 0..<30 {
                let marker = (ch == 42 && b == 15) ? "NeedleQuantumPhrase " : ""
                blocks.append(
                    BookBlock(
                        id: "c\(ch)-b\(b)",
                        type: .paragraph,
                        en: marker + longEn,
                        zh: longZh
                    )
                )
            }
            chapters.append(
                BookChapter(
                    id: "ch-\(ch)",
                    order: ch,
                    partId: nil,
                    title: BilingualText(en: "Chapter \(ch + 1)", zh: "第 \(ch + 1) 章"),
                    blocks: blocks
                )
            )
        }

        let syntheticJSON: [String: Any] = [
            "schemaVersion": "1.0",
            "id": "large-bench-book",
            "title": ["en": "Large Benchmark Book", "zh": "大书压测样本"],
            "author": ["en": "Benchmark", "zh": "压测"],
            "parts": [],
            "chapters": try JSONSerialization.jsonObject(with: try JSONEncoder().encode(chapters)),
            "footnotes": [:]
        ]
        let rawData = try JSONSerialization.data(withJSONObject: syntheticJSON)
        let decodeStart = Date()
        let decoded = try JSONDecoder().decode(StructuredBook.self, from: rawData)
        let decodeElapsed = Date().timeIntervalSince(decodeStart)
        XCTAssertEqual(decoded.chapters.count, 50)
        XCTAssertLessThan(decodeElapsed, 2.0)

        let searchStart = Date()
        let hits = BookSearchEngine.search(in: decoded, query: "NeedleQuantumPhrase")
        let searchElapsed = Date().timeIntervalSince(searchStart)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.chapterIndex, 42)
        XCTAssertLessThan(searchElapsed, 2.0)

        // Verify pagination cache speedup on a 30-block dense chapter
        let spec = JSONPaginationEngine.LayoutSpec(
            viewportWidth: 393,
            viewportHeight: 680,
            readingMode: .bilingual,
            fontFamily: .literaryMixed,
            englishFontSize: 16.8,
            chineseFontSize: 17.5,
            lineSpacingMultiplier: 1.68,
            paragraphSpacing: 20,
            isFirstChapter: false
        )
        JSONPaginationEngine.clearCache()
        let coldStart = Date()
        let pagesCold = JSONPaginationEngine.cachedPaginate(bookId: decoded.id, chapter: decoded.chapters[0], spec: spec)
        let coldTime = Date().timeIntervalSince(coldStart)

        let warmStart = Date()
        let pagesWarm = JSONPaginationEngine.cachedPaginate(bookId: decoded.id, chapter: decoded.chapters[0], spec: spec)
        let warmTime = Date().timeIntervalSince(warmStart)

        XCTAssertEqual(pagesCold.count, pagesWarm.count)
        XCTAssertGreaterThan(pagesCold.count, 30)
        XCTAssertLessThan(coldTime, 3.0)
        XCTAssertLessThan(warmTime, 0.05)
    }

    @MainActor
    func testInteractiveTextViewGestureGatingAllowsLongTextSelection() {
        let longText = NSAttributedString(
            string: "Animals are happy so long as they have health and enough to eat. Human beings, one feels, ought to be, but in the modern world they are not."
        )
        let view = InteractiveTextView(
            attributedText: longText,
            highlightColor: .systemYellow,
            tapLookupEnabled: true,
            onWordTap: { _ in },
            onFootnoteTap: { _ in }
        )
        let coordinator = view.makeCoordinator()
        let textView = WordLookupTextView(usingTextLayoutManager: false)
        textView.attributedText = longText
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(InteractiveTextView.Coordinator.handleTap(_:)))
        textView.addGestureRecognizer(tap)
        coordinator.textView = textView
        coordinator.textViewObjectId = ObjectIdentifier(textView)
        coordinator.tapGestureRecognizer = tap
        coordinator.lastAppliedAttributedText = longText

        // 1. With no selection, single tap can begin and must require failure of double-tap and long-press
        let doubleTap = UITapGestureRecognizer()
        doubleTap.numberOfTapsRequired = 2
        textView.addGestureRecognizer(doubleTap)
        let longPress = UILongPressGestureRecognizer()
        longPress.minimumPressDuration = 0.5
        textView.addGestureRecognizer(longPress)
        let pan = UIPanGestureRecognizer()
        textView.addGestureRecognizer(pan)

        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(tap))
        XCTAssertTrue(coordinator.gestureRecognizer(tap, shouldRequireFailureOf: doubleTap))
        XCTAssertTrue(coordinator.gestureRecognizer(tap, shouldRequireFailureOf: longPress))
        XCTAssertFalse(coordinator.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: longPress))
        XCTAssertFalse(coordinator.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: pan))

        // 2. When long text is selected, custom single-tap must stay completely inactive
        textView.selectedRange = NSRange(location: 0, length: 64)
        coordinator.textViewDidChangeSelection(textView)
        XCTAssertTrue(coordinator.isSelectingText)
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(tap))
        XCTAssertFalse(coordinator.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: doubleTap))

        // 3. Clearing selection starts a brief cooldown so dismissal tap does not trigger dictionary lookup
        textView.selectedRange = NSRange(location: 0, length: 0)
        coordinator.textViewDidChangeSelection(textView)
        XCTAssertFalse(coordinator.isSelectingText)
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(tap))
    }

    @MainActor
    func testSelectionScrollLockDisablesPagingAndRestoresRefCounted() {
        let pagingScrollView = UIScrollView()
        pagingScrollView.isPagingEnabled = true
        pagingScrollView.isScrollEnabled = true

        let verticalScrollView = UIScrollView()
        verticalScrollView.isPagingEnabled = false
        verticalScrollView.delaysContentTouches = true

        let textViewA = WordLookupTextView(usingTextLayoutManager: false)
        let textViewB = WordLookupTextView(usingTextLayoutManager: false)
        pagingScrollView.addSubview(verticalScrollView)
        verticalScrollView.addSubview(textViewA)
        verticalScrollView.addSubview(textViewB)

        // Acquire from A: paging scroll disabled, vertical scroll delaysContentTouches disabled
        SelectionScrollLock.shared.acquire(for: textViewA)
        XCTAssertFalse(pagingScrollView.isScrollEnabled)
        XCTAssertFalse(verticalScrollView.delaysContentTouches)

        // Overlapping acquire from B must keep lock active after A releases
        SelectionScrollLock.shared.acquire(for: textViewB)
        SelectionScrollLock.shared.release(for: ObjectIdentifier(textViewA))
        XCTAssertFalse(pagingScrollView.isScrollEnabled)
        XCTAssertFalse(verticalScrollView.delaysContentTouches)

        // Once B releases too, original states are restored
        SelectionScrollLock.shared.release(for: ObjectIdentifier(textViewB))
        XCTAssertTrue(pagingScrollView.isScrollEnabled)
        XCTAssertTrue(verticalScrollView.delaysContentTouches)
    }

    @MainActor
    func testDefaultPageTurnStyleIsPagedAndKindleTapZoneClassification() {
        let suite = UserDefaults(suiteName: "test.default.paged.\(UUID().uuidString)")!
        let freshSettings = ReaderSettings(defaults: suite)
        XCTAssertEqual(freshSettings.pageTurnStyle, .paged)

        let width: CGFloat = 393
        XCTAssertEqual(KindleTapZone.classify(x: 10, width: width), .previousPage)
        XCTAssertEqual(KindleTapZone.classify(x: width * 0.23, width: width), .previousPage)
        XCTAssertEqual(KindleTapZone.classify(x: width * 0.50, width: width), .center)
        XCTAssertEqual(KindleTapZone.classify(x: width * 0.77, width: width), .nextPage)
        XCTAssertEqual(KindleTapZone.classify(x: width - 8, width: width), .nextPage)
    }

    func testVoiceQualityRankingPrefersPremiumOverEnhancedAndDefault() {
        let candidates = [
            VoiceRankingCandidate(identifier: "en-US-compact", language: "en-US", name: "Samantha", qualityRawValue: AVSpeechSynthesisVoiceQuality.default.rawValue),
            VoiceRankingCandidate(identifier: "en-GB-enhanced", language: "en-GB", name: "Daniel", qualityRawValue: AVSpeechSynthesisVoiceQuality.enhanced.rawValue),
            VoiceRankingCandidate(identifier: "en-AU-premium", language: "en-AU", name: "Matilda", qualityRawValue: AVSpeechSynthesisVoiceQuality.premium.rawValue)
        ]

        let best = SpeechPlaybackManager.pickBestVoiceIdentifier(from: candidates, preferredLocales: ["en-US", "en-GB", "en-AU"])
        XCTAssertEqual(best, "en-AU-premium")

        // When quality ties, preferred locale wins
        let tied = [
            VoiceRankingCandidate(identifier: "en-GB-enh", language: "en-GB", name: "Daniel", qualityRawValue: AVSpeechSynthesisVoiceQuality.enhanced.rawValue),
            VoiceRankingCandidate(identifier: "en-US-enh", language: "en-US", name: "Ava", qualityRawValue: AVSpeechSynthesisVoiceQuality.enhanced.rawValue)
        ]
        XCTAssertEqual(
            SpeechPlaybackManager.pickBestVoiceIdentifier(from: tied, preferredLocales: ["en-US", "en-GB"]),
            "en-US-enh"
        )
    }

    func testGitHubAudioDiscoveryAndChapterMatching() throws {
        let treeEntries: [GitHubTreeResponse.Entry] = [
            .init(path: "the-conquest-of-happiness/dist/book.json", type: "blob", sha: "sha-json"),
            .init(path: "the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.mp3", type: "blob", sha: "sha-a1"),
            .init(path: "the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.en.m4a", type: "blob", sha: "sha-a1-en"),
            .init(path: "the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.zh.m4a", type: "blob", sha: "sha-a1-zh"),
            .init(path: "the-conquest-of-happiness/dist/audio/manifest.json", type: "blob", sha: "sha-manifest"),
            .init(path: "meditations/audio/book.mp3", type: "blob", sha: "sha-full"),
            .init(path: "meditations/dist/book.json", type: "blob", sha: "sha-med")
        ]

        let books = GitHubLibraryService.extractBooks(from: treeEntries)
        let russell = try XCTUnwrap(books.first(where: { $0.slug == "the-conquest-of-happiness" }))
        XCTAssertEqual(russell.audioTracks.count, 3)
        XCTAssertEqual(russell.audioManifestPath, "the-conquest-of-happiness/dist/audio/manifest.json")

        let enTrack = LibraryStore.selectBestAudioTrack(
            from: russell.audioTracks,
            chapterId: "01-what-makes-people-unhappy",
            chapterIndex: 1,
            preferredMode: .en
        )
        XCTAssertEqual(enTrack?.language, "en")
        XCTAssertEqual(enTrack?.remoteSHA, "sha-a1-en")

        let zhTrack = LibraryStore.selectBestAudioTrack(
            from: russell.audioTracks,
            chapterId: "01-what-makes-people-unhappy",
            chapterIndex: 1,
            preferredMode: .zh
        )
        XCTAssertEqual(zhTrack?.language, "zh")

        let biTrack = LibraryStore.selectBestAudioTrack(
            from: russell.audioTracks,
            chapterId: "01-what-makes-people-unhappy",
            chapterIndex: 1,
            preferredMode: .bilingual
        )
        XCTAssertEqual(biTrack?.language, "bilingual")

        // Whole-book audio fallback
        let med = try XCTUnwrap(books.first(where: { $0.slug == "meditations" }))
        let fullTrack = LibraryStore.selectBestAudioTrack(
            from: med.audioTracks,
            chapterId: "03-book-three",
            chapterIndex: 3,
            preferredMode: .bilingual
        )
        XCTAssertEqual(fullTrack?.remoteRepoPath, "meditations/audio/book.mp3")

        // Raw URL & Auth headers
        let cfg = GitHubRepoConfig(owner: "litchifox", repo: "bilingual-books", branch: "main", token: "ghp_secret")
        let rawURL = GitHubLibraryService.rawFileURL(repoPath: "the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.mp3", config: cfg)
        XCTAssertEqual(rawURL?.absoluteString, "https://raw.githubusercontent.com/litchifox/bilingual-books/main/the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.mp3")
        XCTAssertEqual(GitHubLibraryService.authHeaders(config: cfg)["Authorization"], "Bearer ghp_secret")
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

    func testPaginationCacheInvalidatesOnSameLengthContentRevision() {
        JSONPaginationEngine.clearCache()
        let spec = JSONPaginationEngine.LayoutSpec(
            viewportWidth: 393,
            viewportHeight: 680,
            readingMode: .bilingual,
            fontFamily: .literaryMixed,
            englishFontSize: 16.8,
            chineseFontSize: 17.5,
            lineSpacingMultiplier: 1.68,
            paragraphSpacing: 20,
            isFirstChapter: false
        )

        let v1 = BookChapter(
            id: "01-ch",
            order: 1,
            partId: nil,
            title: BilingualText(en: "Chapter 1", zh: "第一章"),
            blocks: [BookBlock(id: "b1", type: .paragraph, en: "Alpha beta gamma.", zh: "旧版等长译文。")]
        )
        // Exact same UTF-16 length in both en (17 chars) and zh (7 chars), different text
        let v2 = BookChapter(
            id: "01-ch",
            order: 1,
            partId: nil,
            title: BilingualText(en: "Chapter 1", zh: "第一章"),
            blocks: [BookBlock(id: "b1", type: .paragraph, en: "Delta zeta omega.", zh: "新版修订译文。")]
        )
        XCTAssertEqual(v1.blocks[0].en.utf16.count, v2.blocks[0].en.utf16.count)
        XCTAssertEqual(v1.blocks[0].zh.utf16.count, v2.blocks[0].zh.utf16.count)

        let pagesV1 = JSONPaginationEngine.cachedPaginate(bookId: "same-book", chapter: v1, spec: spec)
        let pagesV2 = JSONPaginationEngine.cachedPaginate(bookId: "same-book", chapter: v2, spec: spec)

        XCTAssertEqual(pagesV1.first?.items.first?.block.en, "Alpha beta gamma.")
        XCTAssertEqual(pagesV2.first?.items.first?.block.en, "Delta zeta omega.")
        XCTAssertEqual(pagesV2.first?.items.first?.block.zh, "新版修订译文。")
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

    func testTextHighlightSlicingAndBilingualTextHelpers() {
        let hl = TextHighlight(
            bookId: "b1",
            format: .json,
            chapterIndex: 0,
            chapterId: "ch1",
            chapterTitle: "Ch 1",
            blockId: "p1",
            language: "en",
            utf16Start: 10,
            utf16Length: 15, // [10, 25)
            color: .green,
            quote: "selected phrase",
            note: "note"
        )

        // Slice completely before highlight -> nil
        XCTAssertNil(hl.sliced(offset: 0, sliceLength: 10))
        // Slice completely after highlight -> nil
        XCTAssertNil(hl.sliced(offset: 25, sliceLength: 20))
        // Slice overlapping start and end -> clamped to local range
        let mid = hl.sliced(offset: 15, sliceLength: 8) // covers [15, 23) -> local [0, 8)
        XCTAssertEqual(mid?.utf16Start, 0)
        XCTAssertEqual(mid?.utf16Length, 8)
        XCTAssertEqual(mid?.note, "note")
        XCTAssertEqual(mid?.format, .json)

        // Sequence helper passes through unchanged when offset == 0
        XCTAssertEqual([hl].sliced(offset: 0, sliceLength: 50), [hl])

        // BilingualText helpers
        let both = BilingualText(en: "Chapter 1", zh: "第一章")
        XCTAssertEqual(both.preferredChinese, "第一章")
        XCTAssertEqual(both.text(for: .en), "Chapter 1")
        XCTAssertEqual(both.text(for: .zh), "第一章")
        XCTAssertEqual(both.text(for: .bilingual), "第一章")

        let enOnly = BilingualText(en: "Only English", zh: "")
        XCTAssertEqual(enOnly.preferredChinese, "Only English")
    }
}
