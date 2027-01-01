import Foundation

extension LibraryStore {
    // MARK: - Hosted Audio Discovery, Streaming & Offline Caching

    func audioTracks(for bookId: String) -> [BookAudioTrack] {
        books.first(where: { $0.id == bookId })?.audioTracks ?? []
    }

    func localAudioURL(for track: BookAudioTrack) -> URL? {
        guard let rel = track.localRelativePath else { return nil }
        let url = libraryDir.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Resolves either an offline cached file URL or an authenticated GitHub streaming URL for AVPlayer.
    func resolveAudioPlaybackSource(for track: BookAudioTrack) -> (url: URL, headers: [String: String], isLocal: Bool)? {
        if let local = localAudioURL(for: track) {
            return (local, [:], true)
        }
        if let rawURL = track.remoteURL, let url = URL(string: rawURL) {
            let headers = url.host?.contains("github") == true ? GitHubLibraryService.authHeaders(config: repoConfig) : [:]
            return (url, headers, false)
        }
        if let repoPath = track.remoteRepoPath,
           let url = GitHubLibraryService.rawFileURL(repoPath: repoPath, config: repoConfig) {
            return (url, GitHubLibraryService.authHeaders(config: repoConfig), false)
        }
        return nil
    }

    /// Finds the best matching hosted audio track for a book chapter & preferred speech language mode.
    func matchingAudioTrack(
        bookId: String,
        chapterId: String?,
        chapterIndex: Int,
        preferredMode: SpeechLanguageMode
    ) -> BookAudioTrack? {
        let tracks = audioTracks(for: bookId)
        return Self.selectBestAudioTrack(
            from: tracks,
            chapterId: chapterId,
            chapterIndex: chapterIndex,
            preferredMode: preferredMode
        )
    }

    nonisolated static func selectBestAudioTrack(
        from tracks: [BookAudioTrack],
        chapterId: String?,
        chapterIndex: Int,
        preferredMode: SpeechLanguageMode
    ) -> BookAudioTrack? {
        guard !tracks.isEmpty else { return nil }
        let preferredLang: String = {
            switch preferredMode {
            case .bilingual: return "bilingual"
            case .en: return "en"
            case .zh: return "zh"
            }
        }()

        // 1. Exact chapterId match
        if let chapterId, !chapterId.isEmpty {
            let byId = tracks.filter {
                $0.chapterId?.caseInsensitiveCompare(chapterId) == .orderedSame
            }
            if let exactLang = byId.first(where: { $0.language.lowercased() == preferredLang }) {
                return exactLang
            }
            if let fallback = byId.first {
                return fallback
            }
        }

        // 2. Chapter index match (0-based or 1-based prefix)
        let byIdx = tracks.filter { $0.chapterIndex == chapterIndex }
        if let exactLang = byIdx.first(where: { $0.language.lowercased() == preferredLang }) {
            return exactLang
        }
        if let fallback = byIdx.first {
            return fallback
        }

        // 3. Whole-book single track (chapterId == nil && chapterIndex == nil)
        let wholeBook = tracks.filter { $0.chapterId == nil && $0.chapterIndex == nil }
        if let exactLang = wholeBook.first(where: { $0.language.lowercased() == preferredLang }) {
            return exactLang
        }
        if let fallback = wholeBook.first {
            return fallback
        }

        return nil
    }

    @discardableResult
    func cacheAudioTrack(bookId: String, trackId: String) async throws -> URL {
        guard let bookIdx = books.firstIndex(where: { $0.id == bookId }),
              let trackIdx = books[bookIdx].audioTracks.firstIndex(where: { $0.id == trackId }) else {
            throw NSError(domain: "LibraryStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "未找到音频轨道"])
        }
        let book = books[bookIdx]
        let track = book.audioTracks[trackIdx]
        if let existing = localAudioURL(for: track), track.cachedSHA == track.remoteSHA || track.remoteSHA == nil {
            return existing
        }

        downloadingAudioTrackId = trackId
        defer { downloadingAudioTrackId = nil }

        let data: Data
        let fileName: String
        if let rawURL = track.remoteURL, let url = URL(string: rawURL) {
            let headers = url.host?.contains("github") == true ? GitHubLibraryService.authHeaders(config: repoConfig) : [:]
            data = try await githubService.downloadURL(url, headers: headers, displayName: track.title)
            fileName = url.lastPathComponent.isEmpty ? "\(track.id.hashValue).mp3" : url.lastPathComponent
        } else if let repoPath = track.remoteRepoPath {
            data = try await githubService.downloadFile(repoPath: repoPath, config: repoConfig)
            fileName = URL(fileURLWithPath: repoPath).lastPathComponent
        } else {
            throw GitHubSyncError.invalidURL
        }

        let relativePath = "Audio/\(book.slug)/\(fileName)"
        let destination = libraryDir.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: [.atomic])

        if let bIdx = books.firstIndex(where: { $0.id == bookId }),
           let tIdx = books[bIdx].audioTracks.firstIndex(where: { $0.id == trackId }) {
            books[bIdx].audioTracks[tIdx].localRelativePath = relativePath
            books[bIdx].audioTracks[tIdx].cachedSHA = track.remoteSHA ?? "downloaded"
            persistCatalog()
        }
        return destination
    }

    func cacheAllAudioTracks(for book: LibraryBook) async {
        for track in book.audioTracks {
            if localAudioURL(for: track) != nil { continue }
            _ = try? await cacheAudioTrack(bookId: book.id, trackId: track.id)
        }
    }

    func resolveRemoteAudioTracks(for descriptor: RemoteBookDescriptor) async -> [BookAudioTrack] {
        guard let manifestPath = descriptor.audioManifestPath,
              let data = try? await githubService.downloadFile(repoPath: manifestPath, config: repoConfig),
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

    func mergeAudioTracks(existing: [BookAudioTrack], remote: [BookAudioTrack]) -> [BookAudioTrack] {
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

}
