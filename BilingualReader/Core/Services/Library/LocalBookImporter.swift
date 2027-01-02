import CryptoKit
import Foundation

/// Handles local file import, SHA-256 fingerprinting, deduplication cleanup, and disk removal.
struct LocalBookImporter: Sendable {
    enum ImportOutcome {
        case updatedExisting(index: Int, book: LibraryBook)
        case insertedNew(LibraryBook)
    }

    let libraryDir: URL

    static func computeFileFingerprint(url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        let digest = SHA256.hash(data: data)
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    func importFile(
        from sourceURL: URL,
        existingBooks: [LibraryBook],
        resolveLocalURL: (LibraryBook, BookFormat) -> URL?
    ) throws -> ImportOutcome {
        guard let format = BookFormat.infer(from: sourceURL) else {
            throw NSError(
                domain: "LibraryStore",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "不支持的文件类型，请导入 .json / .md / .adoc / .html / .epub / .pdf"]
            )
        }

        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let importId = UUID().uuidString.prefix(8)
        let fileName = sourceURL.lastPathComponent
        let relativePath = "Imported/\(importId)/\(fileName)"
        let destination = libraryDir.appendingPathComponent(relativePath)

        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destination)

        let fingerprint = Self.computeFileFingerprint(url: destination)

        // Reuse existing local book entry if the exact same file fingerprint was already imported
        if let fingerprint,
           let existingIdx = existingBooks.firstIndex(where: { $0.contentFingerprint == fingerprint }) {
            var existingBook = existingBooks[existingIdx]
            let existingAsset = existingBook.assets[format]

            if resolveLocalURL(existingBook, format) != nil {
                // Existing cached copy is intact: remove newly copied duplicate folder to avoid disk bloat
                try? FileManager.default.removeItem(at: destination.deletingLastPathComponent())
            } else {
                // Old copy was missing or this is a new format ref: clean up stale path if any and keep new copy
                if let staleRel = existingAsset?.localRelativePath, staleRel != relativePath {
                    let staleURL = libraryDir.appendingPathComponent(staleRel)
                    try? FileManager.default.removeItem(at: staleURL)
                    let staleParent = staleURL.deletingLastPathComponent()
                    if staleParent.deletingLastPathComponent().lastPathComponent == "Imported" {
                        try? FileManager.default.removeItem(at: staleParent)
                    }
                }
                existingBook.assets[format] = BookAssetRef(
                    format: format,
                    localRelativePath: relativePath,
                    remoteRepoPath: existingAsset?.remoteRepoPath,
                    remoteSHA: existingAsset?.remoteSHA,
                    cachedSHA: "local"
                )
            }
            existingBook.updatedAt = Date()
            return .updatedExisting(index: existingIdx, book: existingBook)
        }

        let stableSlug = fingerprint.map { "local-\($0.prefix(12))" } ?? "local-\(importId)"
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        var newBook = LibraryBook(
            id: stableSlug,
            slug: stableSlug,
            titleEn: baseName,
            titleZh: "",
            authorEn: "",
            authorZh: "",
            edition: nil,
            source: .imported,
            assets: [
                format: BookAssetRef(
                    format: format,
                    localRelativePath: relativePath,
                    remoteRepoPath: nil,
                    remoteSHA: nil,
                    cachedSHA: "local"
                )
            ],
            chapterCount: nil,
            enWords: nil,
            zhChars: nil,
            updatedAt: Date(),
            contentFingerprint: fingerprint
        )

        BookMetadataExtractor.applyMetadata(from: destination, format: format, libraryDir: libraryDir, to: &newBook)
        return .insertedNew(newBook)
    }

    func removeBookFiles(for book: LibraryBook) {
        for ref in book.assets.values {
            if let rel = ref.localRelativePath {
                let url = libraryDir.appendingPathComponent(rel)
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
