import Foundation

struct BookSearchHit: Identifiable, Hashable, Sendable {
    let id: String
    let chapterIndex: Int
    let chapterTitle: String
    let blockId: String
    let language: String // "en" or "zh"
    let snippet: String
    let matchRangeInSnippet: Range<String.Index>?

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: BookSearchHit, rhs: BookSearchHit) -> Bool {
        lhs.id == rhs.id
    }
}

enum BookSearchEngine {
    static func search(in book: StructuredBook, query rawQuery: String, limit: Int = 200) -> [BookSearchHit] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        var hits: [BookSearchHit] = []
        let sorted = book.sortedChapters

        for (chIndex, chapter) in sorted.enumerated() {
            let chTitle = chapter.title.zh.isEmpty ? chapter.title.en : chapter.title.zh
            for block in chapter.blocks {
                if hits.count >= limit { return hits }

                let cleanEn = SpeechTextCleaner.cleanForSpeech(block.en)
                if let range = cleanEn.range(of: query, options: .caseInsensitive) {
                    let (snippet, matchRange) = extractSnippet(from: cleanEn, around: range, radius: 54)
                    hits.append(
                        BookSearchHit(
                            id: "\(block.id)-en-\(hits.count)",
                            chapterIndex: chIndex,
                            chapterTitle: chTitle,
                            blockId: block.id,
                            language: "en",
                            snippet: snippet,
                            matchRangeInSnippet: matchRange
                        )
                    )
                }

                if hits.count >= limit { return hits }

                let cleanZh = SpeechTextCleaner.cleanForSpeech(block.zh)
                if let range = cleanZh.range(of: query, options: .caseInsensitive) {
                    let (snippet, matchRange) = extractSnippet(from: cleanZh, around: range, radius: 34)
                    hits.append(
                        BookSearchHit(
                            id: "\(block.id)-zh-\(hits.count)",
                            chapterIndex: chIndex,
                            chapterTitle: chTitle,
                            blockId: block.id,
                            language: "zh",
                            snippet: snippet,
                            matchRangeInSnippet: matchRange
                        )
                    )
                }
            }
        }
        return hits
    }

    private static func extractSnippet(
        from text: String,
        around range: Range<String.Index>,
        radius: Int
    ) -> (String, Range<String.Index>?) {
        let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex

        let prefix = start > text.startIndex ? "…" : ""
        let suffix = end < text.endIndex ? "…" : ""
        let core = String(text[start..<end])
        let full = prefix + core + suffix

        let matchText = String(text[range])
        let foundInSnippet = full.range(of: matchText, options: .caseInsensitive)
        return (full, foundInSnippet)
    }
}
