import XCTest
@testable import BilingualReader

final class PaginationAndSearchTests: XCTestCase {
    func testFullTextSearchOnBundledJSON() throws {
        let url = TestFixtures.sampleDirectory.appendingPathComponent("book.json")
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
        let url = TestFixtures.sampleDirectory.appendingPathComponent("book.json")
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

    func testIntraParagraphCharOffsetPaginationResume() throws {
        let url = TestFixtures.sampleDirectory.appendingPathComponent("book.json")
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
}
