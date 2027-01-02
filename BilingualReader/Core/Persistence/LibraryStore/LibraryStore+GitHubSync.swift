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
            let result = try await syncService.fetchCatalog(config: repoConfig, etag: savedETag)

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
                let resolvedAudioTracks = await syncService.resolveRemoteAudioTracks(for: descriptor, config: repoConfig)
                if let existingIdx = books.firstIndex(where: { $0.slug == descriptor.slug }) {
                    let merge = LibrarySyncService.mergeDescriptor(
                        descriptor,
                        resolvedAudioTracks: resolvedAudioTracks,
                        into: books[existingIdx]
                    )
                    books[existingIdx] = merge.updatedBook

                    if let jsonFile = merge.jsonRefreshTarget {
                        _ = try? await downloadAndCacheAsset(
                            bookId: merge.updatedBook.id,
                            slug: merge.updatedBook.slug,
                            format: .json,
                            remotePath: jsonFile.path,
                            remoteSHA: jsonFile.sha
                        )
                        updatedCount += 1
                    } else if merge.metadataChanged {
                        updatedCount += 1
                    }
                } else {
                    let newBook = LibrarySyncService.makeNewRemoteBook(
                        from: descriptor,
                        resolvedAudioTracks: resolvedAudioTracks
                    )
                    books.insert(newBook, at: 0)
                    addedCount += 1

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
        let (relativePath, destination) = try await syncService.downloadAndStoreAsset(
            slug: slug,
            remotePath: remotePath,
            config: repoConfig
        )

        if let idx = books.firstIndex(where: { $0.id == bookId }) {
            var book = books[idx]
            var ref = book.assets[format] ?? BookAssetRef(format: format)
            ref.localRelativePath = relativePath
            ref.remoteRepoPath = remotePath
            ref.remoteSHA = remoteSHA
            ref.cachedSHA = remoteSHA ?? "downloaded"
            book.assets[format] = ref
            book.updatedAt = Date()

            BookMetadataExtractor.applyMetadata(from: destination, format: format, libraryDir: libraryDir, to: &book)
            books[idx] = book
            persistCatalog()
        }

        return destination
    }
}
