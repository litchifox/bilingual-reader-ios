import Foundation
import UIKit

struct JSONChapterPage: Identifiable, Equatable {
    let index: Int
    let includesHeader: Bool
    let blocks: [BookBlock]

    var id: Int { index }

    var firstBlockId: String? {
        blocks.first?.id
    }
}

enum JSONPaginationEngine {
    struct LayoutSpec {
        let viewportWidth: CGFloat
        let viewportHeight: CGFloat
        let readingMode: ReadingMode
        let fontFamily: ReaderFontFamily
        let englishFontSize: CGFloat
        let chineseFontSize: CGFloat
        let lineSpacingMultiplier: Double
        let paragraphSpacing: CGFloat
        let isFirstChapter: Bool
    }

    static func paginate(chapter: BookChapter, spec: LayoutSpec) -> [JSONChapterPage] {
        guard !chapter.blocks.isEmpty else {
            return [JSONChapterPage(index: 0, includesHeader: true, blocks: [])]
        }

        let horizontalPadding: CGFloat = 40 // 20pt leading + 20pt trailing
        let contentWidth = max(200, spec.viewportWidth - horizontalPadding)
        let usableHeight = max(260, spec.viewportHeight - 28)

        let headerHeight: CGFloat = spec.isFirstChapter ? 235 : 108

        var pages: [JSONChapterPage] = []
        var currentBlocks: [BookBlock] = []
        var currentHeight: CGFloat = headerHeight
        var includesHeader = true

        for block in chapter.blocks {
            let blockHeight = estimateHeight(for: block, width: contentWidth, spec: spec)

            if !currentBlocks.isEmpty && (currentHeight + blockHeight > usableHeight) {
                pages.append(
                    JSONChapterPage(
                        index: pages.count,
                        includesHeader: includesHeader,
                        blocks: currentBlocks
                    )
                )
                currentBlocks = [block]
                currentHeight = blockHeight
                includesHeader = false
            } else {
                currentBlocks.append(block)
                currentHeight += blockHeight
            }
        }

        if !currentBlocks.isEmpty {
            pages.append(
                JSONChapterPage(
                    index: pages.count,
                    includesHeader: includesHeader,
                    blocks: currentBlocks
                )
            )
        }

        return pages.isEmpty ? [JSONChapterPage(index: 0, includesHeader: true, blocks: [])] : pages
    }

    static func pageIndex(in pages: [JSONChapterPage], containing blockId: String?) -> Int {
        guard let blockId else { return 0 }
        return pages.firstIndex { page in
            page.blocks.contains { $0.id == blockId }
        } ?? 0
    }

    private static func estimateHeight(for block: BookBlock, width: CGFloat, spec: LayoutSpec) -> CGFloat {
        if block.type == .divider { return 24 }

        var total: CGFloat = 0

        if spec.readingMode != .zh && !block.en.isEmpty {
            let enWidth = spec.readingMode == .bilingual ? max(160, width - 26) : width
            let sizeMul: CGFloat = block.type == .heading ? 1.18 : (block.type == .verse ? 0.96 : 1.0)
            let fontSize = spec.englishFontSize * sizeMul
            let lineSpacing = max(2, fontSize * CGFloat(spec.lineSpacingMultiplier - 1.0) * 0.72)
            let font = spec.fontFamily.englishFont(
                size: fontSize,
                italic: block.type == .verse,
                bold: block.type == .heading
            )
            let textH = measureTextHeight(
                SpeechTextCleaner.cleanForSpeech(block.en),
                font: font,
                lineSpacing: lineSpacing,
                width: enWidth
            )
            let cardPadding: CGFloat = (spec.readingMode == .bilingual || block.type == .verse) ? 24 : 4
            let attribH: CGFloat = (block.attribution?.en.isEmpty == false) ? 22 : 0
            total += textH + cardPadding + attribH
        }

        if spec.readingMode != .en && !block.zh.isEmpty {
            let zhWidth = block.type == .verse ? max(160, width - 12) : width
            let sizeMul: CGFloat = block.type == .heading ? 1.12 : (block.type == .verse ? 0.98 : 1.0)
            let fontSize = spec.chineseFontSize * sizeMul
            let lineSpacing = max(3, fontSize * CGFloat(spec.lineSpacingMultiplier - 1.0) * 0.78)
            let font = spec.fontFamily.chineseFont(size: fontSize, bold: block.type == .heading)
            let textH = measureTextHeight(
                SpeechTextCleaner.cleanForSpeech(block.zh),
                font: font,
                lineSpacing: lineSpacing,
                width: zhWidth
            )
            let attribH: CGFloat = (block.attribution?.zh.isEmpty == false) ? 22 : 0
            if total > 0 { total += 10 }
            total += textH + attribH
        }

        if !block.footnotes.isEmpty {
            total += 28
        }

        total += (block.type == .heading ? 16 : spec.paragraphSpacing)
        return ceil(total)
    }

    private static func measureTextHeight(_ text: String, font: UIFont, lineSpacing: CGFloat, width: CGFloat) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.lineBreakMode = .byWordWrapping
        let attr = NSAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: style]
        )
        let rect = attr.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return ceil(rect.height)
    }
}
