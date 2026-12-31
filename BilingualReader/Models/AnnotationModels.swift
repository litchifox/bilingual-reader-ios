import SwiftUI
import UIKit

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

    var swatchColor: Color {
        switch self {
        case .yellow: return Color(red: 0.96, green: 0.78, blue: 0.18)
        case .green: return Color(red: 0.25, green: 0.74, blue: 0.45)
        case .blue: return Color(red: 0.22, green: 0.56, blue: 0.94)
        case .pink: return Color(red: 0.91, green: 0.40, blue: 0.56)
        }
    }

    func uiBackgroundColor(for theme: ReaderTheme) -> UIColor {
        let alpha: CGFloat = theme == .dark ? 0.34 : 0.30
        switch self {
        case .yellow: return UIColor(red: 0.98, green: 0.80, blue: 0.18, alpha: alpha)
        case .green: return UIColor(red: 0.24, green: 0.76, blue: 0.46, alpha: alpha)
        case .blue: return UIColor(red: 0.22, green: 0.58, blue: 0.96, alpha: alpha)
        case .pink: return UIColor(red: 0.94, green: 0.40, blue: 0.58, alpha: alpha)
        }
    }

    func cssBackgroundColor(for theme: ReaderTheme) -> String {
        let alpha = theme == .dark ? "0.36" : "0.32"
        switch self {
        case .yellow: return "rgba(250, 204, 46, \(alpha))"
        case .green: return "rgba(61, 194, 117, \(alpha))"
        case .blue: return "rgba(56, 148, 245, \(alpha))"
        case .pink: return "rgba(240, 102, 148, \(alpha))"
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

struct TextHighlight: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let bookId: String
    let chapterIndex: Int
    let chapterId: String?
    let chapterTitle: String
    let blockId: String
    let language: String // "en" or "zh"
    let utf16Start: Int
    let utf16Length: Int
    var color: HighlightColor
    let quote: String
    var note: String
    let pdfRects: [[Double]]?
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        bookId: String,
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
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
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
        self.pdfRects = pdfRects
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var nsRange: NSRange {
        NSRange(location: utf16Start, length: utf16Length)
    }
}
