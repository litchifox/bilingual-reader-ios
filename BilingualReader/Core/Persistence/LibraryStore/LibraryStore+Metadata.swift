import Foundation
import PDFKit
import UIKit

extension LibraryStore {
    // MARK: - Metadata Extraction

    func applyMetadata(from fileURL: URL, format: BookFormat, to book: inout LibraryBook) {
        switch format {
        case .json:
            if let data = try? Data(contentsOf: fileURL),
               let parsed = try? JSONDecoder().decode(StructuredBook.self, from: data) {
                book.titleEn = parsed.title.en
                book.titleZh = parsed.title.zh
                book.authorEn = parsed.author.en
                book.authorZh = parsed.author.zh
                book.edition = parsed.edition
                book.chapterCount = parsed.stats?.chapterCount ?? parsed.chapters.count
                book.enWords = parsed.stats?.enWords
                book.zhChars = parsed.stats?.zhChars
            }
        case .epub:
            if let pkg = try? EPUBParser.parse(epubURL: fileURL) {
                let titleParts = pkg.title.components(separatedBy: " / ")
                if titleParts.count == 2 {
                    book.titleEn = titleParts[0].trimmingCharacters(in: .whitespaces)
                    book.titleZh = titleParts[1].trimmingCharacters(in: .whitespaces)
                } else if !pkg.title.isEmpty {
                    book.titleEn = pkg.title
                }
                if !pkg.author.isEmpty {
                    let authorParts = pkg.author.components(separatedBy: " / ")
                    if authorParts.count == 2 {
                        book.authorEn = authorParts[0].trimmingCharacters(in: .whitespaces)
                        book.authorZh = authorParts[1].trimmingCharacters(in: .whitespaces)
                    } else {
                        book.authorEn = pkg.author
                    }
                }
                book.chapterCount = pkg.spine.count
                if book.coverRelativePath == nil, let epubCover = pkg.coverImageURL {
                    book.coverRelativePath = cacheCoverImage(from: epubCover, bookId: book.id)
                }
            }
        case .markdown:
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                let doc = BilingualMarkdownParser.parse(text)
                if !doc.title.isEmpty {
                    let parts = doc.title.components(separatedBy: " / ")
                    if parts.count == 2 {
                        book.titleEn = parts[0].trimmingCharacters(in: .whitespaces)
                        book.titleZh = parts[1].trimmingCharacters(in: .whitespaces)
                    } else {
                        book.titleZh = doc.title
                    }
                }
            }
        case .asciidoc:
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                let doc = BilingualAsciiDocParser.parse(text)
                if !doc.title.isEmpty {
                    let parts = doc.title.components(separatedBy: " / ")
                    if parts.count == 2 {
                        book.titleEn = parts[0].trimmingCharacters(in: .whitespaces)
                        book.titleZh = parts[1].trimmingCharacters(in: .whitespaces)
                    } else {
                        book.titleZh = doc.title
                    }
                }
                if !doc.author.isEmpty {
                    let parts = doc.author.components(separatedBy: " / ")
                    if parts.count == 2 {
                        book.authorEn = parts[0].trimmingCharacters(in: .whitespaces)
                        book.authorZh = parts[1].trimmingCharacters(in: .whitespaces)
                    } else {
                        book.authorEn = doc.author
                    }
                }
            }
        case .html:
            if let html = try? String(contentsOf: fileURL, encoding: .utf8),
               let start = html.range(of: "<title>", options: .caseInsensitive),
               let end = html.range(of: "</title>", options: .caseInsensitive, range: start.upperBound..<html.endIndex) {
                let rawTitle = String(html[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let parts = rawTitle.components(separatedBy: " / ")
                if parts.count == 2 {
                    book.titleEn = parts[0].trimmingCharacters(in: .whitespaces)
                    book.titleZh = parts[1].trimmingCharacters(in: .whitespaces)
                } else if !rawTitle.isEmpty {
                    book.titleEn = rawTitle
                }
            }
        case .pdf:
            if let doc = PDFDocument(url: fileURL) {
                if let attrs = doc.documentAttributes {
                    if let title = attrs[PDFDocumentAttribute.titleAttribute] as? String,
                       !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        book.titleEn = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if let author = attrs[PDFDocumentAttribute.authorAttribute] as? String,
                       !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        book.authorEn = author.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                book.chapterCount = doc.pageCount
                if book.coverRelativePath == nil,
                   let firstPage = doc.page(at: 0) {
                    let thumb = firstPage.thumbnail(of: CGSize(width: 240, height: 340), for: .mediaBox)
                    if let jpeg = thumb.jpegData(compressionQuality: 0.82) {
                        book.coverRelativePath = saveCoverData(jpeg, ext: "jpg", bookId: book.id)
                    }
                }
            }
        }
    }

    func cacheCoverImage(from sourceURL: URL, bookId: String) -> String? {
        guard let data = try? Data(contentsOf: sourceURL) else { return nil }
        let ext = sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension.lowercased()
        return saveCoverData(data, ext: ext, bookId: bookId)
    }

    func saveCoverData(_ data: Data, ext: String, bookId: String) -> String? {
        let rel = "Covers/\(bookId).\(ext)"
        let dest = libraryDir.appendingPathComponent(rel)
        do {
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: dest, options: [.atomic])
            return rel
        } catch {
            return nil
        }
    }

}
