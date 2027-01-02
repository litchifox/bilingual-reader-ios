import XCTest
@testable import BilingualReader

final class ParsingTests: XCTestCase {
    func testDecodeBundledBookJSON() throws {
        let url = TestFixtures.sampleDirectory.appendingPathComponent("book.json")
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
        let epubURL = TestFixtures.sampleDirectory.appendingPathComponent("The-Conquest-of-Happiness-Bilingual.epub")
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
        let mdURL = TestFixtures.sampleDirectory.appendingPathComponent("The-Conquest-of-Happiness-Bilingual.md")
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
}
