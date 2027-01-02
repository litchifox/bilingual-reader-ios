import Foundation
import PDFKit
import UIKit

/// Stateless service responsible for extracting title, author, structure stats, and cover thumbnails from book files.
enum BookMetadataExtractor {
    static func applyMetadata(
        from fileURL: URL,
        format: BookFormat,
        libraryDir: URL,
        to book: inout LibraryBook
    ) {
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
                applyBilingualField(pkg.title, en: &book.titleEn, zh: &book.titleZh, fallbackToZh: false)
                applyBilingualField(pkg.author, en: &book.authorEn, zh: &book.authorZh, fallbackToZh: false)
                book.chapterCount = pkg.spine.count
                if book.coverRelativePath == nil, let epubCover = pkg.coverImageURL {
                    book.coverRelativePath = cacheCoverImage(from: epubCover, bookId: book.id, libraryDir: libraryDir)
                }
            }

        case .markdown:
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                let doc = BilingualMarkdownParser.parse(text)
                applyBilingualField(doc.title, en: &book.titleEn, zh: &book.titleZh, fallbackToZh: true)
            }

        case .asciidoc:
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                let doc = BilingualAsciiDocParser.parse(text)
                applyBilingualField(doc.title, en: &book.titleEn, zh: &book.titleZh, fallbackToZh: true)
                applyBilingualField(doc.author, en: &book.authorEn, zh: &book.authorZh, fallbackToZh: false)
            }

        case .html:
            if let html = try? String(contentsOf: fileURL, encoding: .utf8),
               let start = html.range(of: "<title>", options: .caseInsensitive),
               let end = html.range(of: "</title>", options: .caseInsensitive, range: start.upperBound..<html.endIndex) {
                let rawTitle = String(html[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                applyBilingualField(rawTitle, en: &book.titleEn, zh: &book.titleZh, fallbackToZh: false)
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
                        book.coverRelativePath = saveCoverData(jpeg, ext: "jpg", bookId: book.id, libraryDir: libraryDir)
                    }
                }
            }
        }
    }

    static func cacheCoverImage(from sourceURL: URL, bookId: String, libraryDir: URL) -> String? {
        guard let data = try? Data(contentsOf: sourceURL) else { return nil }
        let ext = sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension.lowercased()
        return saveCoverData(data, ext: ext, bookId: bookId, libraryDir: libraryDir)
    }

    static func saveCoverData(_ data: Data, ext: String, bookId: String, libraryDir: URL) -> String? {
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

    private static func applyBilingualField(
        _ raw: String,
        en: inout String,
        zh: inout String,
        fallbackToZh: Bool
    ) {
        guard !raw.isEmpty else { return }
        let parts = raw.components(separatedBy: " / ")
        if parts.count == 2 {
            en = parts[0].trimmingCharacters(in: .whitespaces)
            zh = parts[1].trimmingCharacters(in: .whitespaces)
        } else if fallbackToZh {
            zh = raw
        } else {
            en = raw
        }
    }
}
