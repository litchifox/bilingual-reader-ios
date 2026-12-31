import Foundation
import Observation

struct AnnotationArchive: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 2

    var schemaVersion: Int?
    var bookmarks: [BookBookmark]
    var highlights: [TextHighlight]

    init(schemaVersion: Int? = AnnotationArchive.currentSchemaVersion, bookmarks: [BookBookmark], highlights: [TextHighlight]) {
        self.schemaVersion = schemaVersion
        self.bookmarks = bookmarks
        self.highlights = highlights
    }
}

@MainActor
@Observable
final class AnnotationStore {
    private let fileURL: URL
    private(set) var bookmarks: [BookBookmark] = []
    private(set) var highlights: [TextHighlight] = []

    init(directory: URL? = nil) {
        let baseDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = baseDir.appendingPathComponent("reader-annotations.json")
        load()
    }

    // MARK: - Bookmarks

    func bookmarks(for bookId: String, format: BookFormat? = nil) -> [BookBookmark] {
        bookmarks
            .filter { $0.bookId == bookId && (format == nil || $0.format == format) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func existingBookmark(bookId: String, format: BookFormat, chapterIndex: Int, blockId: String?) -> BookBookmark? {
        bookmarks.first {
            $0.bookId == bookId
            && $0.format == format
            && $0.chapterIndex == chapterIndex
            && $0.blockId == blockId
        }
    }

    @discardableResult
    func toggleBookmark(
        bookId: String,
        format: BookFormat,
        chapterIndex: Int,
        chapterId: String?,
        blockId: String?,
        title: String,
        snippet: String
    ) -> Bool {
        if let existing = existingBookmark(bookId: bookId, format: format, chapterIndex: chapterIndex, blockId: blockId) {
            bookmarks.removeAll { $0.id == existing.id }
            persist()
            return false
        } else {
            let bm = BookBookmark(
                bookId: bookId,
                format: format,
                chapterIndex: chapterIndex,
                chapterId: chapterId,
                blockId: blockId,
                title: title,
                snippet: String(snippet.prefix(120))
            )
            bookmarks.insert(bm, at: 0)
            persist()
            return true
        }
    }

    func deleteBookmark(id: UUID) {
        bookmarks.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Highlights & Notes

    func highlights(for bookId: String, format: BookFormat? = nil) -> [TextHighlight] {
        highlights
            .filter { $0.bookId == bookId && (format == nil || $0.format == format) }
            .sorted {
                if $0.chapterIndex != $1.chapterIndex { return $0.chapterIndex < $1.chapterIndex }
                if $0.utf16Start != $1.utf16Start { return $0.utf16Start < $1.utf16Start }
                return $0.createdAt < $1.createdAt
            }
    }

    func highlights(for bookId: String, blockId: String, language: String, format: BookFormat? = nil) -> [TextHighlight] {
        highlights.filter {
            $0.bookId == bookId
            && $0.blockId == blockId
            && $0.language == language
            && (format == nil || $0.format == format)
        }
    }

    func highlights(for bookId: String, blockId: String, format: BookFormat? = nil) -> [TextHighlight] {
        highlights.filter {
            $0.bookId == bookId
            && $0.blockId == blockId
            && (format == nil || $0.format == format)
        }
    }

    func highlights(for bookId: String, chapterIndex: Int, language: String, format: BookFormat? = nil) -> [TextHighlight] {
        highlights.filter {
            $0.bookId == bookId
            && $0.chapterIndex == chapterIndex
            && $0.language == language
            && (format == nil || $0.format == format)
        }
    }

    @discardableResult
    func addHighlight(
        bookId: String,
        format: BookFormat = .json,
        chapterIndex: Int,
        chapterId: String?,
        chapterTitle: String,
        blockId: String,
        language: String,
        range: NSRange,
        color: HighlightColor,
        quote: String,
        note: String = "",
        pdfRects: [[Double]]? = nil,
        pdfPageRects: [PDFPageHighlightRects]? = nil
    ) -> TextHighlight {
        let item = TextHighlight(
            bookId: bookId,
            format: format,
            chapterIndex: chapterIndex,
            chapterId: chapterId,
            chapterTitle: chapterTitle,
            blockId: blockId,
            language: language,
            utf16Start: range.location,
            utf16Length: range.length,
            color: color,
            quote: quote.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            pdfRects: pdfRects,
            pdfPageRects: pdfPageRects
        )
        highlights.append(item)
        persist()
        return item
    }

    // MARK: - Backup & Restore

    func exportArchive() -> AnnotationArchive {
        AnnotationArchive(bookmarks: bookmarks, highlights: highlights)
    }

    func applyBackup(_ archive: AnnotationArchive, replace: Bool) {
        if replace {
            bookmarks = archive.bookmarks
            highlights = archive.highlights
        } else {
            var bmMap = Dictionary(uniqueKeysWithValues: bookmarks.map { ($0.id, $0) })
            for bm in archive.bookmarks where bmMap[bm.id] == nil {
                bmMap[bm.id] = bm
            }
            bookmarks = Array(bmMap.values).sorted { $0.createdAt > $1.createdAt }

            var hlMap = Dictionary(uniqueKeysWithValues: highlights.map { ($0.id, $0) })
            for hl in archive.highlights {
                if let existing = hlMap[hl.id] {
                    if hl.updatedAt > existing.updatedAt {
                        hlMap[hl.id] = hl
                    }
                } else {
                    hlMap[hl.id] = hl
                }
            }
            highlights = Array(hlMap.values).sorted { $0.createdAt < $1.createdAt }
        }
        persist()
    }

    func updateHighlight(id: UUID, color: HighlightColor, note: String) {
        guard let idx = highlights.firstIndex(where: { $0.id == id }) else { return }
        highlights[idx].color = color
        highlights[idx].note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        highlights[idx].updatedAt = Date()
        persist()
    }

    func deleteHighlight(id: UUID) {
        highlights.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Markdown Export

    func exportMarkdown(bookTitle: String, bookId: String) -> String {
        let bookMarks = bookmarks(for: bookId)
        let bookHighlights = highlights(for: bookId)

        var lines: [String] = []
        lines.append("# \(bookTitle) — 阅读笔记与书签")
        lines.append("")
        lines.append("> 导出时间：\(Date().formatted(date: .abbreviated, time: .shortened))")
        lines.append("")

        if !bookHighlights.isEmpty {
            lines.append("## 划线与笔记（\(bookHighlights.count)）")
            lines.append("")
            var lastChapter = ""
            for item in bookHighlights {
                if item.chapterTitle != lastChapter {
                    lines.append("### \(item.chapterTitle)")
                    lines.append("")
                    lastChapter = item.chapterTitle
                }
                let langTag: String = {
                    switch item.language {
                    case "en": return "EN"
                    case "zh": return "中"
                    case "epub": return "EPUB"
                    case "pdf": return "PDF"
                    default: return item.language.uppercased()
                    }
                }()
                lines.append("- **[\(langTag) · \(item.color.label)]** \(item.createdAt.formatted(date: .numeric, time: .shortened))")
                lines.append("  > \(item.quote.replacingOccurrences(of: "\n", with: "\n  > "))")
                if !item.note.isEmpty {
                    lines.append("")
                    lines.append("  笔记：\(item.note)")
                }
                lines.append("")
            }
        }

        if !bookMarks.isEmpty {
            lines.append("## 书签（\(bookMarks.count)）")
            lines.append("")
            for bm in bookMarks {
                lines.append("- **\(bm.title)**（\(bm.format.shortBadge) · \(bm.createdAt.formatted(date: .numeric, time: .shortened))）")
                if !bm.snippet.isEmpty {
                    lines.append("  > \(bm.snippet)")
                }
            }
            lines.append("")
        }

        if bookHighlights.isEmpty && bookMarks.isEmpty {
            lines.append("暂无划线、笔记或书签。")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(AnnotationArchive.self, from: data) else {
            bookmarks = []
            highlights = []
            return
        }
        bookmarks = decoded.bookmarks
        highlights = decoded.highlights

        // One-time schema migration: persist explicitly inferred `format` fields on disk for legacy v1 archives
        if (decoded.schemaVersion ?? 1) < AnnotationArchive.currentSchemaVersion {
            persist()
        }
    }

    private func persist() {
        let archive = AnnotationArchive(
            schemaVersion: AnnotationArchive.currentSchemaVersion,
            bookmarks: bookmarks,
            highlights: highlights
        )
        guard let data = try? JSONEncoder().encode(archive) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
