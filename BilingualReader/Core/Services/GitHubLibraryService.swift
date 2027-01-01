import Foundation

struct GitHubRepoConfig: Codable, Equatable, Sendable {
    var owner: String = "litchifox"
    var repo: String = "bilingual-books"
    var branch: String = "main"
    var token: String = ""

    var displaySlug: String {
        "\(owner)/\(repo)"
    }
}

struct RemoteBookDescriptor: Equatable, Sendable {
    let slug: String
    let files: [BookFormat: RemoteFileEntry]
    var audioTracks: [BookAudioTrack] = []
    var audioManifestPath: String? = nil
    var audioManifestSHA: String? = nil
}

struct RemoteFileEntry: Equatable, Sendable {
    let format: BookFormat
    let path: String
    let sha: String
}

enum GitHubSyncError: LocalizedError {
    case invalidURL
    case httpError(Int, String)
    case rateLimited
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "GitHub 仓库配置无效"
        case .httpError(let code, let message):
            return "GitHub 请求失败（HTTP \(code)）：\(message)"
        case .rateLimited:
            return "GitHub API 请求达到频率限制，可在仓库设置中填写 Personal Access Token 或稍后再试"
        case .invalidResponse:
            return "无法解析 GitHub 返回的数据"
        }
    }
}

struct GitHubTreeResponse: Decodable {
    struct Entry: Decodable {
        let path: String
        let type: String
        let sha: String
    }
    let sha: String
    let tree: [Entry]
    let truncated: Bool?
}

struct GitHubCatalogResult: Sendable {
    let books: [RemoteBookDescriptor]
    let etag: String?
    let notModified: Bool
}

final class GitHubLibraryService: Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchCatalog(config: GitHubRepoConfig, etag: String? = nil) async throws -> GitHubCatalogResult {
        let owner = config.owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = config.repo.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = config.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !owner.isEmpty, !repo.isEmpty, !branch.isEmpty else {
            throw GitHubSyncError.invalidURL
        }

        let urlString = "https://api.github.com/repos/\(owner)/\(repo)/git/trees/\(branch)?recursive=1"
        guard let url = URL(string: urlString) else {
            throw GitHubSyncError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("BilingualReader-iOS/1.0", forHTTPHeaderField: "User-Agent")
        if !config.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(config.token.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        }
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubSyncError.invalidResponse
        }

        if http.statusCode == 304 {
            return GitHubCatalogResult(books: [], etag: etag, notModified: true)
        }
        if http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
            throw GitHubSyncError.rateLimited
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw GitHubSyncError.httpError(http.statusCode, String(msg.prefix(160)))
        }

        let decoded = try JSONDecoder().decode(GitHubTreeResponse.self, from: data)
        let books = Self.extractBooks(from: decoded.tree)
        let newETag = http.value(forHTTPHeaderField: "ETag")
        return GitHubCatalogResult(books: books, etag: newETag, notModified: false)
    }

    static func rawFileURL(repoPath: String, config: GitHubRepoConfig) -> URL? {
        let owner = config.owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = config.repo.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = config.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !owner.isEmpty, !repo.isEmpty, !branch.isEmpty else { return nil }
        let encodedPath = repoPath
            .split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/\(encodedPath)")
    }

    static func authHeaders(config: GitHubRepoConfig) -> [String: String] {
        var headers: [String: String] = ["User-Agent": "BilingualReader-iOS/1.0"]
        let token = config.token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }
        return headers
    }

    func downloadFile(repoPath: String, config: GitHubRepoConfig) async throws -> Data {
        guard let url = Self.rawFileURL(repoPath: repoPath, config: config) else {
            throw GitHubSyncError.invalidURL
        }
        return try await downloadURL(url, headers: Self.authHeaders(config: config), displayName: repoPath)
    }

    func downloadURL(_ url: URL, headers: [String: String] = [:], displayName: String? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubSyncError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw GitHubSyncError.httpError(http.statusCode, "下载 \(displayName ?? url.lastPathComponent) 失败")
        }
        return data
    }

    static let supportedAudioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "caf", "mp4"]

    /// Parses a recursive GitHub tree into per-book descriptors matching `<slug>/dist/book.json`,
    /// `<slug>/dist/*.html`, `<slug>/dist/*.epub`, `<slug>/*-Bilingual.md`, `<slug>/*-Bilingual.adoc`,
    /// `<slug>/source/*.pdf`, and hosted audio under `<slug>/audio/` or `<slug>/dist/audio/`.
    static func extractBooks(from entries: [GitHubTreeResponse.Entry]) -> [RemoteBookDescriptor] {
        var buckets: [String: [BookFormat: RemoteFileEntry]] = [:]
        var audioBuckets: [String: [BookAudioTrack]] = [:]
        var manifestBuckets: [String: (path: String, sha: String)] = [:]

        for entry in entries where entry.type == "blob" {
            let parts = entry.path.split(separator: "/").map(String.init)
            guard parts.count >= 2 else { continue }

            let slug = parts[0]
            if slug.hasPrefix(".") || slug == "scripts" || slug == "docs" { continue }

            let fileName = parts.last ?? ""
            let lowerName = fileName.lowercased()

            // Hosted audio files under <slug>/audio/... or <slug>/dist/audio/...
            let isAudioDir = (parts.count == 3 && parts[1] == "audio")
                || (parts.count == 4 && parts[1] == "dist" && parts[2] == "audio")
            if isAudioDir {
                if lowerName == "manifest.json" || lowerName == "audio.json" {
                    // Prefer dist/audio/manifest.json over audio/manifest.json if both exist
                    if manifestBuckets[slug] == nil || parts[1] == "dist" {
                        manifestBuckets[slug] = (entry.path, entry.sha)
                    }
                    continue
                }
                let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
                if supportedAudioExtensions.contains(ext) {
                    let track = parseAudioTrack(repoPath: entry.path, fileName: fileName, sha: entry.sha)
                    audioBuckets[slug, default: []].append(track)
                    continue
                }
            }

            // 1. <slug>/dist/book.json (or <slug>/book.json)
            if (parts.count == 3 && parts[1] == "dist" && lowerName == "book.json")
                || (parts.count == 2 && lowerName == "book.json") {
                if buckets[slug, default: [:]][.json] == nil || parts[1] == "dist" {
                    buckets[slug, default: [:]][.json] = RemoteFileEntry(format: .json, path: entry.path, sha: entry.sha)
                }
                continue
            }

            // 2. <slug>/dist/*.html
            if parts.count == 3 && parts[1] == "dist" && (lowerName.hasSuffix(".html") || lowerName.hasSuffix(".htm")) {
                buckets[slug, default: [:]][.html] = RemoteFileEntry(format: .html, path: entry.path, sha: entry.sha)
                continue
            }

            // 3. <slug>/dist/*.epub
            if parts.count == 3 && parts[1] == "dist" && lowerName.hasSuffix(".epub") {
                buckets[slug, default: [:]][.epub] = RemoteFileEntry(format: .epub, path: entry.path, sha: entry.sha)
                continue
            }

            // 4. <slug>/*-Bilingual.md (or root-level book markdown excluding README / TRANSLATION_BIBLE)
            if parts.count == 2 && lowerName.hasSuffix(".md") {
                let excluded: Set<String> = ["readme.md", "translation_bible.md", "changelog.md", "license.md"]
                guard !excluded.contains(lowerName) else { continue }
                let existing = buckets[slug]?[.markdown]
                if existing == nil || lowerName.contains("bilingual") {
                    buckets[slug, default: [:]][.markdown] = RemoteFileEntry(format: .markdown, path: entry.path, sha: entry.sha)
                }
                continue
            }

            // 5. <slug>/*-Bilingual.adoc (standalone bilingual AsciiDoc)
            if parts.count == 2 && (lowerName.hasSuffix(".adoc") || lowerName.hasSuffix(".asciidoc")) {
                guard lowerName != "book.adoc" else { continue }
                let existing = buckets[slug]?[.asciidoc]
                if existing == nil || lowerName.contains("bilingual") {
                    buckets[slug, default: [:]][.asciidoc] = RemoteFileEntry(format: .asciidoc, path: entry.path, sha: entry.sha)
                }
                continue
            }

            // 6. <slug>/source/*.pdf or <slug>/dist/*.pdf (discovered on-demand; never auto-downloaded during sync)
            if parts.count == 3 && (parts[1] == "source" || parts[1] == "dist") && lowerName.hasSuffix(".pdf") {
                if buckets[slug, default: [:]][.pdf] == nil || parts[1] == "dist" {
                    buckets[slug, default: [:]][.pdf] = RemoteFileEntry(format: .pdf, path: entry.path, sha: entry.sha)
                }
            }
        }

        return buckets
            .filter { !$0.value.isEmpty }
            .map { slug, files in
                let sortedTracks = (audioBuckets[slug] ?? []).sorted { lhs, rhs in
                    if let li = lhs.chapterIndex, let ri = rhs.chapterIndex, li != ri {
                        return li < ri
                    }
                    return lhs.id < rhs.id
                }
                let manifest = manifestBuckets[slug]
                return RemoteBookDescriptor(
                    slug: slug,
                    files: files,
                    audioTracks: sortedTracks,
                    audioManifestPath: manifest?.path,
                    audioManifestSHA: manifest?.sha
                )
            }
            .sorted { $0.slug < $1.slug }
    }

    /// Infers chapterId, chapterIndex, language ("en"/"zh"/"bilingual"), and display title from an audio filename.
    /// Examples:
    ///   "01-what-makes-people-unhappy.mp3"       -> chapterId="01-what-makes-people-unhappy", chapterIndex=1, lang="bilingual"
    ///   "01-what-makes-people-unhappy.en.m4a"    -> chapterId="01-what-makes-people-unhappy", chapterIndex=1, lang="en"
    ///   "ch02_zh.mp3"                            -> chapterId="ch02", chapterIndex=2, lang="zh"
    static func parseAudioTrack(repoPath: String, fileName: String, sha: String?) -> BookAudioTrack {
        var stem = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        var language = "bilingual"

        let lowerStem = stem.lowercased()
        let langSuffixes: [(String, String)] = [
            (".en", "en"), ("-en", "en"), ("_en", "en"),
            (".zh", "zh"), ("-zh", "zh"), ("_zh", "zh"),
            (".zh-cn", "zh"), ("-zh-cn", "zh"), ("_zh-cn", "zh"),
            (".bilingual", "bilingual"), ("-bilingual", "bilingual"), ("_bilingual", "bilingual")
        ]
        for (suffix, lang) in langSuffixes {
            if lowerStem.hasSuffix(suffix) {
                language = lang
                stem = String(stem.dropLast(suffix.count))
                break
            }
        }

        var chapterIndex: Int?
        if let regex = try? NSRegularExpression(pattern: #"^(?:ch(?:apter)?[-_]?)?(\d{1,3})(?:[-_.]|$)"#, options: .caseInsensitive) {
            let range = NSRange(stem.startIndex..<stem.endIndex, in: stem)
            if let match = regex.firstMatch(in: stem, options: [], range: range),
               let numRange = Range(match.range(at: 1), in: stem) {
                chapterIndex = Int(stem[numRange])
            }
        }

        let isWholeBook = ["book", "full", "complete", "audiobook"].contains(stem.lowercased())
        let chapterId: String? = isWholeBook ? nil : stem
        let displayTitle = stem
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return BookAudioTrack(
            id: repoPath,
            chapterId: chapterId,
            chapterIndex: chapterIndex,
            language: language,
            title: displayTitle.isEmpty ? fileName : displayTitle,
            remoteRepoPath: repoPath,
            remoteURL: nil,
            remoteSHA: sha,
            localRelativePath: nil,
            cachedSHA: nil,
            durationSeconds: nil
        )
    }
}
