import Foundation

extension LibraryStore {
    // MARK: - Bundled Sample Bootstrap

    func ensureBundledSamplePresent() {
        let slug = "the-conquest-of-happiness"
        let baseRel = "SampleBooks/\(slug)"

        var bundledAssets: [BookFormat: BookAssetRef] = [:]
        let candidates: [(BookFormat, String, String)] = [
            (.json, "\(baseRel)/book.json", "\(slug)/dist/book.json"),
            (.html, "\(baseRel)/The-Conquest-of-Happiness-Bilingual.html", "\(slug)/dist/The-Conquest-of-Happiness-Bilingual.html"),
            (.epub, "\(baseRel)/The-Conquest-of-Happiness-Bilingual.epub", "\(slug)/dist/The-Conquest-of-Happiness-Bilingual.epub"),
            (.markdown, "\(baseRel)/The-Conquest-of-Happiness-Bilingual.md", "\(slug)/The-Conquest-of-Happiness-Bilingual.md")
        ]

        if let resURL = Bundle.main.resourceURL {
            for (format, rel, remotePath) in candidates {
                let full = resURL.appendingPathComponent(rel)
                if FileManager.default.fileExists(atPath: full.path) {
                    bundledAssets[format] = BookAssetRef(
                        format: format,
                        localRelativePath: rel,
                        remoteRepoPath: remotePath,
                        remoteSHA: nil,
                        cachedSHA: nil
                    )
                }
            }
        }

        guard !bundledAssets.isEmpty else { return }

        if let existingIdx = books.firstIndex(where: { $0.slug == slug }) {
            var existing = books[existingIdx]
            for (fmt, ref) in bundledAssets where existing.assets[fmt] == nil {
                existing.assets[fmt] = ref
            }
            books[existingIdx] = existing
            return
        }

        var sample = LibraryBook(
            id: slug,
            slug: slug,
            titleEn: "The Conquest of Happiness",
            titleZh: "幸福之路",
            authorEn: "Bertrand Russell",
            authorZh: "伯特兰·罗素",
            edition: "London: George Allen & Unwin Ltd, 1930 / 1932",
            source: .bundled,
            assets: bundledAssets,
            chapterCount: 18,
            enWords: 57409,
            zhChars: 87959,
            updatedAt: Date(),
            isFavorite: false,
            category: "哲学"
        )
        if let resURL = Bundle.main.resourceURL,
           let jsonRel = bundledAssets[.json]?.localRelativePath {
            BookMetadataExtractor.applyMetadata(
                from: resURL.appendingPathComponent(jsonRel),
                format: .json,
                libraryDir: libraryDir,
                to: &sample
            )
        }
        books.append(sample)
        persistCatalog()
    }

}
