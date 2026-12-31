import Foundation

struct ReadingProgress: Codable, Equatable, Sendable {
    let bookId: String
    var format: BookFormat
    var chapterIndex: Int
    var chapterId: String?
    var blockId: String?
    var scrollFraction: Double
    var overallFraction: Double
    var lastReadAt: Date

    var percentText: String {
        let pct = Int(round(max(0, min(1, overallFraction)) * 100))
        return "\(pct)%"
    }
}
