import Foundation

struct ReadingProgress: Codable, Equatable, Sendable {
    let bookId: String
    var format: BookFormat
    var chapterIndex: Int
    var chapterId: String?
    var blockId: String?
    var charOffset: Int?
    var charOffsetLanguage: String?
    var charOffsetFraction: Double?
    var scrollFraction: Double
    var overallFraction: Double
    var lastReadAt: Date

    init(
        bookId: String,
        format: BookFormat,
        chapterIndex: Int,
        chapterId: String?,
        blockId: String?,
        charOffset: Int? = nil,
        charOffsetLanguage: String? = nil,
        charOffsetFraction: Double? = nil,
        scrollFraction: Double,
        overallFraction: Double,
        lastReadAt: Date
    ) {
        self.bookId = bookId
        self.format = format
        self.chapterIndex = chapterIndex
        self.chapterId = chapterId
        self.blockId = blockId
        self.charOffset = charOffset
        self.charOffsetLanguage = charOffsetLanguage
        self.charOffsetFraction = charOffsetFraction
        self.scrollFraction = scrollFraction
        self.overallFraction = overallFraction
        self.lastReadAt = lastReadAt
    }

    var percentText: String {
        let pct = Int(round(max(0, min(1, overallFraction)) * 100))
        return "\(pct)%"
    }
}
