import Foundation

/// Coordinates GitHub catalog resolution, audio manifest parsing, track merging, and remote asset downloads.
struct LibrarySyncService: Sendable {
    struct ExistingBookMergeResult {
        let updatedBook: LibraryBook
        let metadataChanged: Bool
        let jsonRefreshTarget: RemoteFileEntry?
    }

    let githubService: GitHubLibraryService
    let libraryDir: URL

    func fetchCatalog(config: GitHubRepoConfig, etag: String?) async throws -> GitHubCatalogResult {
        try await githubService.fetchCatalog(config: config, etag: etag)
    }

    func downloadAndStoreAsset(
        slug: String,
        remotePath: String,
        config: GitHubRepoConfig
    ) async throws -> (relativePath: String, destinationURL: URL) {
        let data = try await githubService.downloadFile(repoPath: remotePath, config: config)
        let fileName = URL(fileURLWithPath: remotePath).lastPathComponent
        let relativePath = "GitHub/\(slug)/\(fileName)"
        let destination = libraryDir.appendingPathComponent(relativePath)

        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: [.atomic])
        return (relativePath, destination)
    }

    func resolveRemoteAudioTracks(
        for descriptor: RemoteBookDescriptor,
        config: GitHubRepoConfig
    ) async -> [BookAudioTrack] {
        guard let manifestPath = descriptor.audioManifestPath,
              let data = try? await githubService.downloadFile(repoPath: manifestPath, config: config),
              let manifest = try? JSONDecoder().decode(AudioManifest.self, from: data),
              !manifest.tracks.isEmpty else {
            return descriptor.audioTracks
        }

        let manifestDir = URL(fileURLWithPath: manifestPath).deletingLastPathComponent().path
        var byPath: [String: BookAudioTrack] = [:]
        for track in descriptor.audioTracks {
            if let path = track.remoteRepoPath {
                byPath[path] = track
            }
        }

        var merged: [BookAudioTrack] = []
        for (idx, entry) in manifest.tracks.enumerated() {
            let resolvedRepoPath: String?
            if let file = entry.file, !file.isEmpty {
                resolvedRepoPath = file.contains("/") ? file : "\(manifestDir)/\(file)"
            } else {
                resolvedRepoPath = nil
            }
            let existing = resolvedRepoPath.flatMap { byPath[$0] }
            let trackId = entry.id ?? resolvedRepoPath ?? entry.url ?? "\(descriptor.slug)-audio-\(idx)"
            merged.append(
                BookAudioTrack(
                    id: trackId,
                    chapterId: entry.chapterId ?? existing?.chapterId,
                    chapterIndex: entry.chapterIndex ?? existing?.chapterIndex,
                    language: (entry.language ?? existing?.language ?? "bilingual").lowercased(),
                    title: entry.title ?? existing?.title ?? "音轨 \(idx + 1)",
                    remoteRepoPath: resolvedRepoPath ?? existing?.remoteRepoPath,
                    remoteURL: entry.url,
                    remoteSHA: existing?.remoteSHA ?? descriptor.audioManifestSHA,
                    localRelativePath: nil,
                    cachedSHA: nil,
                    durationSeconds: entry.durationSeconds
                )
            )
        }
        return merged
    }

    static func mergeAudioTracks(existing: [BookAudioTrack], remote: [BookAudioTrack]) -> [BookAudioTrack] {
        guard !remote.isEmpty else { return existing }
        let existingById = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        return remote.map { track in
            var updated = track
            if let prev = existingById[track.id] {
                // Keep offline cached file if remote SHA hasn't changed
                if prev.cachedSHA == track.remoteSHA || track.remoteSHA == nil {
                    updated.localRelativePath = prev.localRelativePath
                    updated.cachedSHA = prev.cachedSHA
                }
            }
            return updated
        }
    }

    static func mergeDescriptor(
        _ descriptor: RemoteBookDescriptor,
        resolvedAudioTracks: [BookAudioTrack],
        into existingBook: LibraryBook
    ) -> ExistingBookMergeResult {
        var book = existingBook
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

        let jsonRefresh: RemoteFileEntry?
        if let jsonFile = descriptor.files[.json],
           let currentRef = book.assets[.json],
           currentRef.cachedSHA != jsonFile.sha,
           (book.source == .github || currentRef.cachedSHA != nil) {
            jsonRefresh = jsonFile
        } else {
            jsonRefresh = nil
        }

        return ExistingBookMergeResult(
            updatedBook: book,
            metadataChanged: changed,
            jsonRefreshTarget: jsonRefresh
        )
    }

    static func makeNewRemoteBook(
        from descriptor: RemoteBookDescriptor,
        resolvedAudioTracks: [BookAudioTrack]
    ) -> LibraryBook {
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
        return LibraryBook(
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
    }
}
