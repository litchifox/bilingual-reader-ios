import CryptoKit
import Foundation
import Observation
import PDFKit
import UIKit

@MainActor
@Observable
final class LibraryStore {
    private static let catalogFileName = "library-catalog.json"
    private static let repoConfigKey = "com.litchifox.bilingualreader.github.config.v1"
    private static let etagKey = "com.litchifox.bilingualreader.github.etag.v1"
    private static let keychainTokenAccount = "github.personal_access_token"

    private let documentsDir: URL
    private let libraryDir: URL
    private let defaults: UserDefaults
    private let githubService: GitHubLibraryService

    private(set) var books: [LibraryBook] = []
    private(set) var isSyncing = false
    private(set) var downloadingBookKey: String?
    private(set) var downloadingAudioTrackId: String?
    var syncStatusMessage: String?
    var lastSyncedAt: Date?
    var errorMessage: String?

    var repoConfig: GitHubRepoConfig {
        didSet {
            // Store token exclusively in Keychain; surface clear error if Keychain write fails
            let savedOK = KeychainStore.save(repoConfig.token, account: Self.keychainTokenAccount)
            if !savedOK && !repoConfig.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorMessage = "GitHub Token 保存到系统钥匙串失败，已仅在本次会话内存中生效，请稍后重试。"
            }
            var sanitized = repoConfig
            sanitized.token = ""
            if let data = try? JSONEncoder().encode(sanitized) {
                defaults.set(data, forKey: Self.repoConfigKey)
            }
            defaults.removeObject(forKey: Self.etagKey)
        }
    }

    init(
        documentsDirectory: URL? = nil,
        defaults: UserDefaults = .standard,
        githubService: GitHubLibraryService = GitHubLibraryService()
    ) {
        let docs = documentsDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.documentsDir = docs
        self.libraryDir = docs.appendingPathComponent("Library", isDirectory: true)
        self.defaults = defaults
        self.githubService = githubService

        var loadedConfig = GitHubRepoConfig()
        var fallbackMemoryToken: String?

        if let data = defaults.data(forKey: Self.repoConfigKey),
           let decoded = try? JSONDecoder().decode(GitHubRepoConfig.self, from: data) {
            loadedConfig = decoded
            // One-time migration: only scrub legacy UserDefaults plaintext token AFTER Keychain save succeeds
            let legacyToken = decoded.token.trimmingCharacters(in: .whitespacesAndNewlines)
            if !legacyToken.isEmpty {
                if KeychainStore.save(legacyToken, account: Self.keychainTokenAccount) {
                    var scrubbed = decoded
                    scrubbed.token = ""
                    if let cleanData = try? JSONEncoder().encode(scrubbed) {
                        defaults.set(cleanData, forKey: Self.repoConfigKey)
                    }
                } else {
                    // Keep legacy token intact for retry on next launch and retain in memory for current session
                    fallbackMemoryToken = legacyToken
                }
            }
        }
        loadedConfig.token = KeychainStore.read(account: Self.keychainTokenAccount) ?? fallbackMemoryToken ?? ""
        self.repoConfig = loadedConfig

        try? FileManager.default.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        loadCatalog()
        ensureBundledSamplePresent()
    }

    var allCategories: [String] {
        let raw = books
            .map { $0.category.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Array(Set(raw)).sorted()
    }

    func toggleFavorite(bookId: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].isFavorite.toggle()
        persistCatalog()
    }

    func setCategory(_ category: String, for bookId: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].category = category.trimmingCharacters(in: .whitespacesAndNewlines)
        persistCatalog()
    }

    func coverImageURL(for book: LibraryBook) -> URL? {
        guard let rel = book.coverRelativePath else { return nil }
        let url = libraryDir.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Builds a safe mapping from backup `oldBookId -> currentBookId` by matching ID, slug,
    /// or SHA-256 content fingerprint. Title fallback is strictly guarded: forbidden when
    /// fingerprints conflict, rejected if authors conflict, and only allowed on unique 1-to-1 matches.
    func resolveBookIdMapping(for entries: [BookMetadataBackup]) -> [String: String] {
        var mapping: [String: String] = [:]
        var claimedTargetIds: Set<String> = []
        var unresolved: [BookMetadataBackup] = []

        func fingerprintsConflict(_ entry: BookMetadataBackup, _ book: LibraryBook) -> Bool {
            guard let ef = entry.contentFingerprint, !ef.isEmpty,
                  let bf = book.contentFingerprint, !bf.isEmpty else {
                return false
            }
            return ef != bf
        }

        func authorsConflict(_ entry: BookMetadataBackup, _ book: LibraryBook) -> Bool {
            if let eaZh = entry.authorZh?.trimmingCharacters(in: .whitespacesAndNewlines), !eaZh.isEmpty,
               !book.authorZh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               eaZh.caseInsensitiveCompare(book.authorZh) != .orderedSame {
                return true
            }
            if let eaEn = entry.authorEn?.trimmingCharacters(in: .whitespacesAndNewlines), !eaEn.isEmpty,
               !book.authorEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               eaEn.caseInsensitiveCompare(book.authorEn) != .orderedSame {
                return true
            }
            return false
        }

        // Pass 1: High-confidence matches (exact ID, non-local slug, SHA-256 fingerprint)
        for entry in entries {
            if let exact = books.first(where: { $0.id == entry.bookId && !claimedTargetIds.contains($0.id) }),
               !fingerprintsConflict(entry, exact) {
                mapping[entry.bookId] = exact.id
                claimedTargetIds.insert(exact.id)
                continue
            }
            if !entry.slug.isEmpty,
               !entry.slug.hasPrefix("local-"),
               let bySlug = books.first(where: { $0.slug == entry.slug && !claimedTargetIds.contains($0.id) }),
               !fingerprintsConflict(entry, bySlug) {
                mapping[entry.bookId] = bySlug.id
                claimedTargetIds.insert(bySlug.id)
                continue
            }
            if let fp = entry.contentFingerprint, !fp.isEmpty,
               let byFingerprint = books.first(where: { $0.contentFingerprint == fp && !claimedTargetIds.contains($0.id) }) {
                mapping[entry.bookId] = byFingerprint.id
                claimedTargetIds.insert(byFingerprint.id)
                continue
            }
            unresolved.append(entry)
        }

        // Pass 2: Guarded unique-title fallback (only when backup/local have no conflicting fingerprints & title is unique)
        let titleZhCounts = Dictionary(
            unresolved.compactMap { $0.titleZh?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
                .map { ($0, 1) },
            uniquingKeysWith: +
        )
        let titleEnCounts = Dictionary(
            unresolved.compactMap { $0.titleEn?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
                .map { ($0, 1) },
            uniquingKeysWith: +
        )

        for entry in unresolved {
            let candidates = books.filter {
                !claimedTargetIds.contains($0.id)
                && !fingerprintsConflict(entry, $0)
                && !authorsConflict(entry, $0)
            }

            if let rawZh = entry.titleZh?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawZh.isEmpty,
               (titleZhCounts[rawZh.lowercased()] ?? 0) == 1 {
                let matches = candidates.filter {
                    !$0.titleZh.isEmpty && $0.titleZh.caseInsensitiveCompare(rawZh) == .orderedSame
                }
                if matches.count == 1, let unique = matches.first {
                    mapping[entry.bookId] = unique.id
                    claimedTargetIds.insert(unique.id)
                    continue
                }
            }

            if let rawEn = entry.titleEn?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawEn.isEmpty,
               (titleEnCounts[rawEn.lowercased()] ?? 0) == 1 {
                let matches = candidates.filter {
                    !$0.titleEn.isEmpty && $0.titleEn.caseInsensitiveCompare(rawEn) == .orderedSame
                }
                if matches.count == 1, let unique = matches.first {
                    mapping[entry.bookId] = unique.id
                    claimedTargetIds.insert(unique.id)
                    continue
                }
            }

            mapping[entry.bookId] = entry.bookId
        }
        return mapping
    }

    func applyMetadataBackup(_ entries: [BookMetadataBackup], idMapping: [String: String]) {
        var changed = false
        for entry in entries {
            let resolvedId = idMapping[entry.bookId] ?? entry.bookId
            if let idx = books.firstIndex(where: { $0.id == resolvedId }) {
                if entry.isFavorite && !books[idx].isFavorite {
                    books[idx].isFavorite = true
                    changed = true
                }
                if !entry.category.isEmpty && books[idx].category.isEmpty {
                    books[idx].category = entry.category
                    changed = true
                }
            }
        }
        if changed {
            persistCatalog()
        }
    }

    static func computeFileFingerprint(url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        let digest = SHA256.hash(data: data)
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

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

    private func downloadAndCacheAsset(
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

    private func resolveRemoteAudioTracks(for descriptor: RemoteBookDescriptor) async -> [BookAudioTrack] {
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

    private func mergeAudioTracks(existing: [BookAudioTrack], remote: [BookAudioTrack]) -> [BookAudioTrack] {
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

    // MARK: - Metadata Extraction

    private func applyMetadata(from fileURL: URL, format: BookFormat, to book: inout LibraryBook) {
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

    private func cacheCoverImage(from sourceURL: URL, bookId: String) -> String? {
        guard let data = try? Data(contentsOf: sourceURL) else { return nil }
        let ext = sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension.lowercased()
        return saveCoverData(data, ext: ext, bookId: bookId)
    }

    private func saveCoverData(_ data: Data, ext: String, bookId: String) -> String? {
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

    // MARK: - Bundled Sample Bootstrap

    private func ensureBundledSamplePresent() {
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
            applyMetadata(from: resURL.appendingPathComponent(jsonRel), format: .json, to: &sample)
        }
        books.append(sample)
        persistCatalog()
    }

    // MARK: - Persistence

    private var catalogURL: URL {
        documentsDir.appendingPathComponent(Self.catalogFileName)
    }

    private func loadCatalog() {
        guard let data = try? Data(contentsOf: catalogURL),
              let decoded = try? JSONDecoder().decode([LibraryBook].self, from: data) else {
            books = []
            return
        }
        books = decoded
        // Lazily backfill contentFingerprint for previously imported local books
        var updated = false
        for idx in books.indices where books[idx].contentFingerprint == nil {
            if let url = localFileURL(for: books[idx], format: books[idx].primaryFormat),
               let fp = Self.computeFileFingerprint(url: url) {
                books[idx].contentFingerprint = fp
                updated = true
            }
        }
        if updated {
            persistCatalog()
        }
    }

    private func persistCatalog() {
        guard let data = try? JSONEncoder().encode(books) else { return }
        try? data.write(to: catalogURL, options: [.atomic])
    }
}
