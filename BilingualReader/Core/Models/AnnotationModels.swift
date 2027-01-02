import Foundation

enum HighlightColor: String, CaseIterable, Codable, Identifiable, Sendable {
    case yellow
    case green
    case blue
    case pink

    var id: String { rawValue }

    var label: String {
        switch self {
        case .yellow: return "鹅黄"
        case .green: return "薄荷"
        case .blue: return "晴蓝"
        case .pink: return "樱粉"
        }
    }
}

struct BookBookmark: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let bookId: String
    let format: BookFormat
    let chapterIndex: Int
    let chapterId: String?
    let blockId: String?
    var title: String
    var snippet: String
    let createdAt: Date

    init(
        id: UUID = UUID(),
        bookId: String,
        format: BookFormat,
        chapterIndex: Int,
        chapterId: String?,
        blockId: String?,
        title: String,
        snippet: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.format = format
        self.chapterIndex = chapterIndex
        self.chapterId = chapterId
        self.blockId = blockId
        self.title = title
        self.snippet = snippet
        self.createdAt = createdAt
    }
}

struct PDFPageHighlightRects: Codable, Hashable, Sendable {
    let pageIndex: Int
    let rects: [[Double]]
}

struct TextHighlight: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let bookId: String
    let format: BookFormat
    let chapterIndex: Int
    let chapterId: String?
    let chapterTitle: String
    let blockId: String
    let language: String // "en", "zh", "epub", "pdf"
    let utf16Start: Int
    let utf16Length: Int
    var color: HighlightColor
    let quote: String
    var note: String
    let pdfRects: [[Double]]?
    let pdfPageRects: [PDFPageHighlightRects]?
    let createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, bookId, format, chapterIndex, chapterId, chapterTitle, blockId
        case language, utf16Start, utf16Length, color, quote, note, pdfRects, pdfPageRects, createdAt, updatedAt
    }

    init(
        id: UUID = UUID(),
        bookId: String,
        format: BookFormat = .json,
        chapterIndex: Int,
        chapterId: String?,
        chapterTitle: String,
        blockId: String,
        language: String,
        utf16Start: Int,
        utf16Length: Int,
        color: HighlightColor,
        quote: String,
        note: String = "",
        pdfRects: [[Double]]? = nil,
        pdfPageRects: [PDFPageHighlightRects]? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.format = format
        self.chapterIndex = chapterIndex
        self.chapterId = chapterId
        self.chapterTitle = chapterTitle
        self.blockId = blockId
        self.language = language
        self.utf16Start = utf16Start
        self.utf16Length = utf16Length
        self.color = color
        self.quote = quote
        self.note = note
        self.pdfRects = pdfRects ?? pdfPageRects?.first?.rects
        self.pdfPageRects = pdfPageRects
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        bookId = try c.decode(String.self, forKey: .bookId)
        language = try c.decode(String.self, forKey: .language)
        chapterIndex = try c.decode(Int.self, forKey: .chapterIndex)
        chapterId = try c.decodeIfPresent(String.self, forKey: .chapterId)
        chapterTitle = try c.decode(String.self, forKey: .chapterTitle)
        blockId = try c.decode(String.self, forKey: .blockId)
        pdfRects = try c.decodeIfPresent([[Double]].self, forKey: .pdfRects)
        pdfPageRects = try c.decodeIfPresent([PDFPageHighlightRects].self, forKey: .pdfPageRects)
        if let decodedFormat = try c.decodeIfPresent(BookFormat.self, forKey: .format) {
            format = decodedFormat
        } else {
            format = Self.inferLegacyFormat(
                language: language,
                chapterId: chapterId,
                blockId: blockId,
                pdfRects: pdfRects ?? pdfPageRects?.first?.rects
            )
        }
        utf16Start = try c.decode(Int.self, forKey: .utf16Start)
        utf16Length = try c.decode(Int.self, forKey: .utf16Length)
        color = try c.decode(HighlightColor.self, forKey: .color)
        quote = try c.decode(String.self, forKey: .quote)
        note = try c.decode(String.self, forKey: .note)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    /// Returns per-page highlight rects (supporting both multi-page highlights and legacy single-page `pdfRects`).
    var resolvedPDFPageRects: [PDFPageHighlightRects] {
        if let pdfPageRects, !pdfPageRects.isEmpty {
            return pdfPageRects
        }
        if let pdfRects, !pdfRects.isEmpty {
            return [PDFPageHighlightRects(pageIndex: chapterIndex, rects: pdfRects)]
        }
        return []
    }

    static func inferLegacyFormat(
        language: String,
        chapterId: String?,
        blockId: String,
        pdfRects: [[Double]]?
    ) -> BookFormat {
        if language == "epub" { return .epub }
        if language == "pdf" || pdfRects != nil || blockId.hasPrefix("page-") { return .pdf }
        if chapterId == nil {
            let adocPrefixes = ["p-", "q-", "v-", "li-", "ol-", "adm-", "h1-", "h2-", "h3-", "h4-", "h5-", "h6-"]
            if adocPrefixes.contains(where: { prefix in
                blockId.hasPrefix(prefix) && blockId.dropFirst(prefix.count).allSatisfy(\.isNumber) && blockId.count > prefix.count
            }) {
                return .asciidoc
            }
        }
        return .json
    }

    var nsRange: NSRange {
        NSRange(location: utf16Start, length: utf16Length)
    }

    /// Translates this highlight into a paged block slice starting at `offset` with UTF-16 `sliceLength`.
    /// Returns `nil` if the highlight does not overlap the slice.
    func sliced(offset: Int, sliceLength: Int) -> TextHighlight? {
        guard offset >= 0, sliceLength > 0, utf16Length > 0 else { return nil }
        let localStart = utf16Start - offset
        let localEnd = localStart + utf16Length
        guard localEnd > 0 && localStart < sliceLength else { return nil }
        let clampedStart = max(0, localStart)
        let clampedLen = min(sliceLength, localEnd) - clampedStart
        guard clampedLen > 0 else { return nil }
        return TextHighlight(
            id: id,
            bookId: bookId,
            format: format,
            chapterIndex: chapterIndex,
            chapterId: chapterId,
            chapterTitle: chapterTitle,
            blockId: blockId,
            language: language,
            utf16Start: clampedStart,
            utf16Length: clampedLen,
            color: color,
            quote: quote,
            note: note,
            pdfRects: pdfRects,
            pdfPageRects: pdfPageRects,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

extension Sequence where Element == TextHighlight {
    func sliced(offset: Int, sliceLength: Int) -> [TextHighlight] {
        compactMap { $0.sliced(offset: offset, sliceLength: sliceLength) }
    }
}
