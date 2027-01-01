import Foundation
import UIKit

struct JSONPageItem: Identifiable, Equatable {
    let id: String
    let block: BookBlock
    let isContinuation: Bool
    let enUTF16Offset: Int
    let zhUTF16Offset: Int
}

struct JSONChapterPage: Identifiable, Equatable {
    let index: Int
    let includesHeader: Bool
    let items: [JSONPageItem]

    var id: Int { index }

    var blocks: [BookBlock] {
        items.map(\.block)
    }

    var firstBlockId: String? {
        items.first?.block.id
    }
}

enum JSONPaginationEngine {
    struct LayoutSpec: Hashable, Sendable {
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

    private struct CacheKey: Hashable {
        let bookId: String
        let chapterId: String
        let blockCount: Int
        let contentSignature: Int
        let widthBucket: Int
        let heightBucket: Int
        let readingMode: ReadingMode
        let fontFamily: ReaderFontFamily
        let enSizeTenths: Int
        let zhSizeTenths: Int
        let lineSpacingHundredths: Int
        let paragraphSpacingInt: Int
        let isFirstChapter: Bool
    }

    private static let cacheLock = NSLock()
    private static var cache: [CacheKey: [JSONChapterPage]] = [:]
    private static var cacheOrder: [CacheKey] = []
    private static let maxCacheEntries = 24

    static func cachedPaginate(bookId: String, chapter: BookChapter, spec: LayoutSpec) -> [JSONChapterPage] {
        var hasher = Hasher()
        hasher.combine(chapter.title.en)
        hasher.combine(chapter.title.zh)
        for block in chapter.blocks {
            hasher.combine(block.id)
            hasher.combine(block.type)
            hasher.combine(block.en)
            hasher.combine(block.zh)
            hasher.combine(block.attribution?.en)
            hasher.combine(block.attribution?.zh)
            hasher.combine(block.footnotes)
        }
        let contentSig = hasher.finalize()

        let key = CacheKey(
            bookId: bookId,
            chapterId: chapter.id,
            blockCount: chapter.blocks.count,
            contentSignature: contentSig,
            widthBucket: Int(round(spec.viewportWidth / 4)),
            heightBucket: Int(round(spec.viewportHeight / 4)),
            readingMode: spec.readingMode,
            fontFamily: spec.fontFamily,
            enSizeTenths: Int(round(spec.englishFontSize * 10)),
            zhSizeTenths: Int(round(spec.chineseFontSize * 10)),
            lineSpacingHundredths: Int(round(spec.lineSpacingMultiplier * 100)),
            paragraphSpacingInt: Int(round(spec.paragraphSpacing)),
            isFirstChapter: spec.isFirstChapter
        )

        cacheLock.lock()
        if let hit = cache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        let computed = paginate(chapter: chapter, spec: spec)

        cacheLock.lock()
        cache[key] = computed
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        if cacheOrder.count > maxCacheEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        cacheLock.unlock()

        return computed
    }

    static func clearCache() {
        cacheLock.lock()
        cache.removeAll()
        cacheOrder.removeAll()
        cacheLock.unlock()
    }

    static func paginate(chapter: BookChapter, spec: LayoutSpec) -> [JSONChapterPage] {
        guard !chapter.blocks.isEmpty else {
            return [JSONChapterPage(index: 0, includesHeader: true, items: [])]
        }

        let horizontalPadding: CGFloat = 40 // 20pt leading + 20pt trailing
        let contentWidth = max(200, spec.viewportWidth - horizontalPadding)
        let usableHeight = max(260, spec.viewportHeight - 36)
        let headerHeight: CGFloat = spec.isFirstChapter ? 235 : 108

        // Pre-split oversized paragraph blocks cleanly at sentence boundaries so each page fits naturally
        var expandedItems: [(item: JSONPageItem, height: CGFloat)] = []
        for block in chapter.blocks {
            let fullHeight = estimateHeight(for: block, width: contentWidth, spec: spec)
            if block.type == .paragraph && fullHeight > usableHeight * 0.94 {
                let slices = splitLongParagraph(block: block, fullHeight: fullHeight, maxPageHeight: usableHeight * 0.88)
                for slice in slices {
                    let sliceH = estimateHeight(for: slice.block, width: contentWidth, spec: spec)
                    expandedItems.append((slice, sliceH))
                }
            } else {
                let item = JSONPageItem(
                    id: block.id,
                    block: block,
                    isContinuation: false,
                    enUTF16Offset: 0,
                    zhUTF16Offset: 0
                )
                expandedItems.append((item, fullHeight))
            }
        }

        var pages: [JSONChapterPage] = []
        var currentItems: [JSONPageItem] = []
        var currentHeight: CGFloat = headerHeight
        var includesHeader = true

        for (item, itemHeight) in expandedItems {
            if !currentItems.isEmpty && (currentHeight + itemHeight > usableHeight) {
                pages.append(
                    JSONChapterPage(
                        index: pages.count,
                        includesHeader: includesHeader,
                        items: currentItems
                    )
                )
                currentItems = [item]
                currentHeight = itemHeight
                includesHeader = false
            } else {
                currentItems.append(item)
                currentHeight += itemHeight
            }
        }

        if !currentItems.isEmpty {
            pages.append(
                JSONChapterPage(
                    index: pages.count,
                    includesHeader: includesHeader,
                    items: currentItems
                )
            )
        }

        return pages.isEmpty ? [JSONChapterPage(index: 0, includesHeader: true, items: [])] : pages
    }

    static func pageIndex(
        in pages: [JSONChapterPage],
        containing blockId: String?,
        charOffset: Int? = nil,
        charOffsetLanguage: String? = nil,
        charOffsetFraction: Double? = nil,
        isChineseOffset: Bool = false
    ) -> Int {
        guard let blockId else { return 0 }
        let matchingIndices = pages.indices.filter { idx in
            pages[idx].items.contains { $0.block.id == blockId }
        }
        guard !matchingIndices.isEmpty else { return 0 }
        guard matchingIndices.count > 1 else {
            return matchingIndices[0]
        }

        let targetLang = isChineseOffset ? "zh" : "en"
        let isCrossLanguage = (charOffsetLanguage != nil && charOffsetLanguage != targetLang)

        // Resolve effective offset in the target language's UTF-16 coordinate space
        let effectiveOffset: Int
        if isCrossLanguage {
            // Collect total length of this block in target language across all its slices
            let allSlices = matchingIndices.flatMap { pages[$0].items.filter { $0.block.id == blockId } }
            let targetTotalLen = allSlices.reduce(0) { acc, item in
                acc + ((isChineseOffset ? item.block.zh : item.block.en) as NSString).length
            }
            if let frac = charOffsetFraction, frac > 0, targetTotalLen > 0 {
                effectiveOffset = Int(round(max(0, min(1, frac)) * Double(targetTotalLen)))
            } else if let raw = charOffset, raw > 0, targetTotalLen > 0 {
                let sourceTotalLen = allSlices.reduce(0) { acc, item in
                    acc + ((isChineseOffset ? item.block.en : item.block.zh) as NSString).length
                }
                let ratio = sourceTotalLen > 0 ? max(0, min(1, Double(raw) / Double(sourceTotalLen))) : 0
                effectiveOffset = Int(round(ratio * Double(targetTotalLen)))
            } else {
                effectiveOffset = 0
            }
        } else if let raw = charOffset, raw > 0 {
            effectiveOffset = raw
        } else if let frac = charOffsetFraction, frac > 0 {
            let allSlices = matchingIndices.flatMap { pages[$0].items.filter { $0.block.id == blockId } }
            let targetTotalLen = allSlices.reduce(0) { acc, item in
                acc + ((isChineseOffset ? item.block.zh : item.block.en) as NSString).length
            }
            effectiveOffset = Int(round(max(0, min(1, frac)) * Double(targetTotalLen)))
        } else {
            return matchingIndices[0]
        }

        guard effectiveOffset > 0 else { return matchingIndices[0] }

        // Pick the last page whose slice starts at or before effectiveOffset
        var bestPage = matchingIndices[0]
        for pageIdx in matchingIndices {
            let slices = pages[pageIdx].items.filter { $0.block.id == blockId }
            for slice in slices {
                let sliceStart = isChineseOffset ? slice.zhUTF16Offset : slice.enUTF16Offset
                if sliceStart <= effectiveOffset {
                    bestPage = pageIdx
                }
            }
        }
        return bestPage
    }

    /// Splits a very long bilingual paragraph proportionally into N balanced slices at sentence boundaries.
    static func splitLongParagraph(block: BookBlock, fullHeight: CGFloat, maxPageHeight: CGFloat) -> [JSONPageItem] {
        let targetSlices = max(2, min(6, Int(ceil(fullHeight / max(180, maxPageHeight)))))
        let enParts = splitTextIntoBalancedChunks(block.en, targetCount: targetSlices, isChinese: false)
        let zhParts = splitTextIntoBalancedChunks(block.zh, targetCount: targetSlices, isChinese: true)

        let sliceCount = max(enParts.count, zhParts.count)
        guard sliceCount > 1 else {
            return [JSONPageItem(id: block.id, block: block, isContinuation: false, enUTF16Offset: 0, zhUTF16Offset: 0)]
        }

        var result: [JSONPageItem] = []
        for idx in 0..<sliceCount {
            let enSlice = idx < enParts.count ? enParts[idx] : (text: "", utf16Offset: (block.en as NSString).length)
            let zhSlice = idx < zhParts.count ? zhParts[idx] : (text: "", utf16Offset: (block.zh as NSString).length)
            guard !enSlice.text.isEmpty || !zhSlice.text.isEmpty else { continue }

            let subBlock = BookBlock(
                id: block.id,
                type: block.type,
                en: enSlice.text,
                zh: zhSlice.text,
                footnotes: idx == sliceCount - 1 ? block.footnotes : [],
                attribution: idx == sliceCount - 1 ? block.attribution : nil
            )
            result.append(
                JSONPageItem(
                    id: "\(block.id)#slice-\(idx)",
                    block: subBlock,
                    isContinuation: idx > 0,
                    enUTF16Offset: enSlice.utf16Offset,
                    zhUTF16Offset: zhSlice.utf16Offset
                )
            )
        }
        return result.isEmpty
            ? [JSONPageItem(id: block.id, block: block, isContinuation: false, enUTF16Offset: 0, zhUTF16Offset: 0)]
            : result
    }

    private static func splitTextIntoBalancedChunks(
        _ text: String,
        targetCount: Int,
        isChinese: Bool
    ) -> [(text: String, utf16Offset: Int)] {
        guard !text.isEmpty, targetCount > 1 else {
            return text.isEmpty ? [] : [(text, 0)]
        }

        let sentences = splitSentencesWithOffsets(text, isChinese: isChinese)
        guard sentences.count > 1 else {
            return [(text, 0)]
        }

        let totalChars = text.count
        let targetChunkChars = max(1, totalChars / targetCount)

        var chunks: [(text: String, utf16Offset: Int)] = []
        var bucket: [(text: String, utf16Offset: Int)] = []
        var bucketChars = 0

        for (idx, sent) in sentences.enumerated() {
            bucket.append(sent)
            bucketChars += sent.text.count
            let remainingSentences = sentences.count - 1 - idx
            let remainingSlots = targetCount - chunks.count - 1

            if remainingSlots > 0 && (bucketChars >= targetChunkChars || remainingSentences == remainingSlots) {
                let merged = bucket.map(\.text).joined()
                let trimmed = merged.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    chunks.append((trimmed, bucket[0].utf16Offset))
                }
                bucket = []
                bucketChars = 0
            }
        }

        if !bucket.isEmpty {
            let merged = bucket.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !merged.isEmpty {
                chunks.append((merged, bucket[0].utf16Offset))
            }
        }
        return chunks
    }

    private static func splitSentencesWithOffsets(_ text: String, isChinese: Bool) -> [(text: String, utf16Offset: Int)] {
        var result: [(String, Int)] = []
        var start = text.startIndex
        var cursor = text.startIndex
        let terminators: Set<Character> = isChinese ? ["。", "！", "？", "；"] : [".", "!", "?", ";"]

        while cursor < text.endIndex {
            let ch = text[cursor]
            let next = text.index(after: cursor)
            var isBoundary = false
            if terminators.contains(ch) {
                if isChinese {
                    isBoundary = true
                } else if next == text.endIndex || text[next] == " " || text[next] == "\"" || text[next] == "\u{201D}" {
                    isBoundary = true
                }
            }
            if isBoundary {
                var end = next
                while end < text.endIndex && (text[end] == "\"" || text[end] == "\u{201D}" || text[end] == "”" || text[end] == " ") {
                    end = text.index(after: end)
                }
                let slice = String(text[start..<end])
                let offset = text.utf16.distance(from: text.utf16.startIndex, to: start.samePosition(in: text.utf16) ?? text.utf16.startIndex)
                result.append((slice, offset))
                start = end
                cursor = end
            } else {
                cursor = next
            }
        }

        if start < text.endIndex {
            let slice = String(text[start..<text.endIndex])
            let offset = text.utf16.distance(from: text.utf16.startIndex, to: start.samePosition(in: text.utf16) ?? text.utf16.startIndex)
            result.append((slice, offset))
        }
        return result
    }

    private static func estimateHeight(for block: BookBlock, width: CGFloat, spec: LayoutSpec) -> CGFloat {
        if block.type == .divider { return 24 }

        var total: CGFloat = 0

        if spec.readingMode != .zh && !block.en.isEmpty {
            let enWidth = spec.readingMode == .bilingual ? max(160, width - 26) : width
            let sizeMul: CGFloat = block.type == .heading ? 1.18 : (block.type == .verse ? 0.96 : 1.0)
            let fontSize = spec.englishFontSize * sizeMul
            let lineSpacing = ReaderTypography.englishLineSpacing(fontSize: fontSize, multiplier: spec.lineSpacingMultiplier)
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
            let lineSpacing = ReaderTypography.chineseLineSpacing(fontSize: fontSize, multiplier: spec.lineSpacingMultiplier)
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
