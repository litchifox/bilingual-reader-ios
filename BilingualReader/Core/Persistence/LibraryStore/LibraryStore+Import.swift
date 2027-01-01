import Foundation

extension LibraryStore {
    // MARK: - Local File Import (.json / .md / .html / .epub)

    @discardableResult
    func importLocalFile(from sourceURL: URL) throws -> LibraryBook {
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
           let existingIdx = books.firstIndex(where: { $0.contentFingerprint == fingerprint }) {
            let existingBook = books[existingIdx]
            let existingAsset = existingBook.assets[format]

            if let existingLocalURL = localFileURL(for: existingBook, format: format) {
                // Existing cached copy is intact: remove the newly copied duplicate file/folder to avoid disk bloat
                try? FileManager.default.removeItem(at: destination.deletingLastPathComponent())
                _ = existingLocalURL
            } else {
                // Old copy was missing or this is a new format ref: clean up stale path if any and keep the new copy
                if let staleRel = existingAsset?.localRelativePath, staleRel != relativePath {
                    let staleURL = libraryDir.appendingPathComponent(staleRel)
                    try? FileManager.default.removeItem(at: staleURL)
                    let staleParent = staleURL.deletingLastPathComponent()
                    if staleParent.deletingLastPathComponent().lastPathComponent == "Imported" {
                        try? FileManager.default.removeItem(at: staleParent)
                    }
                }
                books[existingIdx].assets[format] = BookAssetRef(
                    format: format,
                    localRelativePath: relativePath,
                    remoteRepoPath: existingAsset?.remoteRepoPath,
                    remoteSHA: existingAsset?.remoteSHA,
                    cachedSHA: "local"
                )
            }
            books[existingIdx].updatedAt = Date()
            persistCatalog()
            return books[existingIdx]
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

        applyMetadata(from: destination, format: format, to: &newBook)
        books.insert(newBook, at: 0)
        persistCatalog()
        return newBook
    }

    func removeBook(_ book: LibraryBook) {
        guard book.source != .bundled else { return }
        for ref in book.assets.values {
            if let rel = ref.localRelativePath {
                let url = libraryDir.appendingPathComponent(rel)
                try? FileManager.default.removeItem(at: url)
            }
        }
        books.removeAll { $0.id == book.id }
        persistCatalog()
    }

}
