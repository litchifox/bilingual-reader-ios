import Foundation
import Observation

@MainActor
@Observable
final class LibraryStore {
    static let catalogFileName = "library-catalog.json"
    private static let repoConfigKey = "com.litchifox.bilingualreader.github.config.v1"
    static let etagKey = "com.litchifox.bilingualreader.github.etag.v1"
    private static let keychainTokenAccount = "github.personal_access_token"

    let documentsDir: URL
    let libraryDir: URL
    let defaults: UserDefaults
    let githubService: GitHubLibraryService
    let importer: LocalBookImporter
    let syncService: LibrarySyncService

    var books: [LibraryBook] = []
    var isSyncing = false
    var downloadingBookKey: String?
    var downloadingAudioTrackId: String?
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
        self.importer = LocalBookImporter(libraryDir: self.libraryDir)
        self.syncService = LibrarySyncService(githubService: githubService, libraryDir: self.libraryDir)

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
        LocalBookImporter.computeFileFingerprint(url: url)
    }

    // MARK: - Local File Import & Removal

    @discardableResult
    func importLocalFile(from sourceURL: URL) throws -> LibraryBook {
        let outcome = try importer.importFile(
            from: sourceURL,
            existingBooks: books,
            resolveLocalURL: { [weak self] book, format in
                self?.localFileURL(for: book, format: format)
            }
        )
        switch outcome {
        case .updatedExisting(let idx, let updated):
            books[idx] = updated
            persistCatalog()
            return updated
        case .insertedNew(let newBook):
            books.insert(newBook, at: 0)
            persistCatalog()
            return newBook
        }
    }

    func removeBook(_ book: LibraryBook) {
        guard book.source != .bundled else { return }
        importer.removeBookFiles(for: book)
        books.removeAll { $0.id == book.id }
        persistCatalog()
    }
}
