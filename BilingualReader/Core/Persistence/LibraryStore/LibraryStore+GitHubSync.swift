import Foundation

extension LibraryStore {
    // MARK: - GitHub Sync

    func syncFromGitHub(forceRefresh: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        syncStatusMessage = "正在连接 \(repoConfig.displaySlug)..."
        defer { isSyncing = false }

        do {
            let savedETag = forceRefresh ? nil : defaults.string(forKey: Self.etagKey)
            let result = try await githubService.fetchCatalog(config: repoConfig, etag: savedETag)

            if result.notModified {
                lastSyncedAt = Date()
                syncStatusMessage = "书库已是最新（\(repoConfig.displaySlug)）"
                return
            }

            if let newETag = result.etag {
                defaults.set(newETag, forKey: Self.etagKey)
            }

            var addedCount = 0
            var updatedCount = 0

            for descriptor in result.books {
                let resolvedAudioTracks = await resolveRemoteAudioTracks(for: descriptor)
                if let existingIdx = books.firstIndex(where: { $0.slug == descriptor.slug }) {
                    var book = books[existingIdx]
                    var changed = false

                    for (format, remoteFile) in descriptor.files {
                        var ref = book.assets[format] ?? BookAssetRef(format: format)
                        if ref.remoteRepoPath != remoteFile.path || ref.remoteSHA != remoteFile.sha {
                            ref.remoteRepoPath = remoteFile.path
                            ref.remoteSHA = remoteFile.sha
                            book.assets[format] = ref
                            changed = true
                        }
                    }

                    let mergedTracks = mergeAudioTracks(existing: book.audioTracks, remote: resolvedAudioTracks)
                    if mergedTracks != book.audioTracks
                        || book.audioManifestPath != descriptor.audioManifestPath
                        || book.audioManifestSHA != descriptor.audioManifestSHA {
                        book.audioTracks = mergedTracks
                        book.audioManifestPath = descriptor.audioManifestPath
                        book.audioManifestSHA = descriptor.audioManifestSHA
                        changed = true
                    }

                    books[existingIdx] = book

                    // Auto-refresh book.json if remote SHA differs and this is a GitHub book (or already cached)
                    if let jsonFile = descriptor.files[.json],
                       let currentRef = book.assets[.json],
                       currentRef.cachedSHA != jsonFile.sha,
                       (book.source == .github || currentRef.cachedSHA != nil) {
                        _ = try? await downloadAndCacheAsset(
                            bookId: book.id,
                            slug: book.slug,
                            format: .json,
                            remotePath: jsonFile.path,
                            remoteSHA: jsonFile.sha
                        )
                        updatedCount += 1
                    } else if changed {
                        updatedCount += 1
                    }
                } else {
                    // Brand-new book discovered on GitHub!
                    var assets: [BookFormat: BookAssetRef] = [:]
                    for (format, remoteFile) in descriptor.files {
                        assets[format] = BookAssetRef(
                            format: format,
                            localRelativePath: nil,
                            remoteRepoPath: remoteFile.path,
                            remoteSHA: remoteFile.sha,
                            cachedSHA: nil
                        )
                    }

                    let prettySlug = descriptor.slug
                        .replacingOccurrences(of: "-", with: " ")
                        .capitalized

                    let newBook = LibraryBook(
                        id: "gh-\(descriptor.slug)",
                        slug: descriptor.slug,
                        titleEn: prettySlug,
                        titleZh: "",
                        authorEn: "",
                        authorZh: "",
                        edition: nil,
                        source: .github,
                        assets: assets,
                        chapterCount: nil,
                        enWords: nil,
                        zhChars: nil,
                        updatedAt: Date(),
                        audioTracks: resolvedAudioTracks,
                        audioManifestPath: descriptor.audioManifestPath,
                        audioManifestSHA: descriptor.audioManifestSHA
                    )
                    books.insert(newBook, at: 0)
                    addedCount += 1

                    // Automatically download primary format (book.json preferred; never auto-download large PDFs)
                    let primary = newBook.primaryFormat
                    if primary != .pdf, let remoteFile = descriptor.files[primary] {
                        _ = try? await downloadAndCacheAsset(
                            bookId: newBook.id,
                            slug: newBook.slug,
                            format: primary,
                            remotePath: remoteFile.path,
                            remoteSHA: remoteFile.sha
                        )
                    }
                }
            }

            persistCatalog()
            lastSyncedAt = Date()
            if addedCount > 0 || updatedCount > 0 {
                syncStatusMessage = "同步完成：新增 \(addedCount) 本，更新 \(updatedCount) 本"
            } else {
                syncStatusMessage = "已同步 \(result.books.count) 本书目（\(repoConfig.displaySlug)）"
            }
        } catch {
            errorMessage = error.localizedDescription
            syncStatusMessage = nil
        }
    }

    func downloadAllFormats(for book: LibraryBook, includePDF: Bool = false) async {
        for (format, ref) in book.assets {
            if format == .pdf && !includePDF { continue }
            guard let remotePath = ref.remoteRepoPath else { continue }
            if ref.isDownloaded && !ref.hasUpdate { continue }
            _ = try? await downloadAndCacheAsset(
                bookId: book.id,
                slug: book.slug,
                format: format,
                remotePath: remotePath,
                remoteSHA: ref.remoteSHA
            )
        }
    }

    func downloadAndCacheAsset(
        bookId: String,
        slug: String,
        format: BookFormat,
        remotePath: String,
        remoteSHA: String?
    ) async throws -> URL {
        let data = try await githubService.downloadFile(repoPath: remotePath, config: repoConfig)
        let fileName = URL(fileURLWithPath: remotePath).lastPathComponent
        let relativePath = "GitHub/\(slug)/\(fileName)"
        let destination = libraryDir.appendingPathComponent(relativePath)

        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: [.atomic])

        if let idx = books.firstIndex(where: { $0.id == bookId }) {
            var book = books[idx]
            var ref = book.assets[format] ?? BookAssetRef(format: format)
            ref.localRelativePath = relativePath
            ref.remoteRepoPath = remotePath
            ref.remoteSHA = remoteSHA
            ref.cachedSHA = remoteSHA ?? "downloaded"
            book.assets[format] = ref
            book.updatedAt = Date()

            applyMetadata(from: destination, format: format, to: &book)
            books[idx] = book
            persistCatalog()
        }

        return destination
    }

}
