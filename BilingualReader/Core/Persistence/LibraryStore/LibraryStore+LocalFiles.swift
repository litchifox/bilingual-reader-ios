import Foundation

extension LibraryStore {
    // MARK: - Resolving Local Files

    func localFileURL(for book: LibraryBook, format: BookFormat) -> URL? {
        guard let asset = book.assets[format],
              let relativePath = asset.localRelativePath else { return nil }

        if book.source == .bundled && asset.cachedSHA == nil {
            if let bundleRoot = Bundle.main.resourceURL {
                let candidate = bundleRoot.appendingPathComponent(relativePath)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }

        let sandboxURL = libraryDir.appendingPathComponent(relativePath)
        if FileManager.default.fileExists(atPath: sandboxURL.path) {
            return sandboxURL
        }
        return nil
    }

    func isAvailableOffline(book: LibraryBook, format: BookFormat) -> Bool {
        localFileURL(for: book, format: format) != nil
    }

    func hasAnyOfflineFormat(for book: LibraryBook) -> Bool {
        book.availableFormats.contains { localFileURL(for: book, format: $0) != nil }
    }

    /// Offline-first launch: if a valid local cached/bundled file exists, ALWAYS open it immediately
    /// (never fail opening when offline, even if a remote update is pending). If a remote update is
    /// pending, refresh it silently in the background for next open.
    func prepareLaunchTarget(for book: LibraryBook, format: BookFormat, forceRemoteUpdate: Bool = false) async throws -> ReaderLaunchTarget {
        if let localURL = localFileURL(for: book, format: format) {
            if forceRemoteUpdate,
               let asset = book.assets[format],
               let remotePath = asset.remoteRepoPath {
                do {
                    let updatedURL = try await downloadAndCacheAsset(
                        bookId: book.id,
                        slug: book.slug,
                        format: format,
                        remotePath: remotePath,
                        remoteSHA: asset.remoteSHA
                    )
                    let updatedBook = books.first(where: { $0.id == book.id }) ?? book
                    return ReaderLaunchTarget(book: updatedBook, format: format, fileURL: updatedURL)
                } catch {
                    // Offline fallback: always open the already-cached local copy!
                    return ReaderLaunchTarget(book: book, format: format, fileURL: localURL)
                }
            }

            // Trigger silent non-blocking background update if remote SHA changed
            if let asset = book.assets[format],
               asset.hasUpdate,
               let remotePath = asset.remoteRepoPath {
                Task { [weak self] in
                    _ = try? await self?.downloadAndCacheAsset(
                        bookId: book.id,
                        slug: book.slug,
                        format: format,
                        remotePath: remotePath,
                        remoteSHA: asset.remoteSHA
                    )
                }
            }

            return ReaderLaunchTarget(book: book, format: format, fileURL: localURL)
        }

        // Not yet downloaded locally: fetch on demand
        guard let asset = book.assets[format], let remotePath = asset.remoteRepoPath else {
            throw NSError(domain: "LibraryStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "找不到该格式的本地或远程文件"])
        }

        let key = "\(book.id)::\(format.rawValue)"
        downloadingBookKey = key
        defer { downloadingBookKey = nil }

        let savedURL = try await downloadAndCacheAsset(
            bookId: book.id,
            slug: book.slug,
            format: format,
            remotePath: remotePath,
            remoteSHA: asset.remoteSHA
        )
        let updatedBook = books.first(where: { $0.id == book.id }) ?? book
        return ReaderLaunchTarget(book: updatedBook, format: format, fileURL: savedURL)
    }

    func resolveOfflineTarget(bookId: String, format: BookFormat) -> ReaderLaunchTarget? {
        guard let book = books.first(where: { $0.id == bookId }) else { return nil }
        if let url = localFileURL(for: book, format: format) {
            return ReaderLaunchTarget(book: book, format: format, fileURL: url)
        }
        // Fallback to any offline format available for the same book
        for candidateFormat in book.availableFormats {
            if let url = localFileURL(for: book, format: candidateFormat) {
                return ReaderLaunchTarget(book: book, format: candidateFormat, fileURL: url)
            }
        }
        return nil
    }

}
