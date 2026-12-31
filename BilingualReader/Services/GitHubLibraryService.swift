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

    func downloadFile(repoPath: String, config: GitHubRepoConfig) async throws -> Data {
        let owner = config.owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = config.repo.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = config.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let encodedPath = repoPath
            .split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        let urlString = "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/\(encodedPath)"
        guard let url = URL(string: urlString) else {
            throw GitHubSyncError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("BilingualReader-iOS/1.0", forHTTPHeaderField: "User-Agent")
        let token = config.token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubSyncError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw GitHubSyncError.httpError(http.statusCode, "下载 \(repoPath) 失败")
        }
        return data
    }

    /// Parses a recursive GitHub tree into per-book descriptors matching `<slug>/dist/book.json`,
    /// `<slug>/dist/*.html`, `<slug>/dist/*.epub`, and `<slug>/*-Bilingual.md`.
    static func extractBooks(from entries: [GitHubTreeResponse.Entry]) -> [RemoteBookDescriptor] {
        var buckets: [String: [BookFormat: RemoteFileEntry]] = [:]

        for entry in entries where entry.type == "blob" {
            let parts = entry.path.split(separator: "/").map(String.init)
            guard parts.count >= 2 else { continue }

            let slug = parts[0]
            if slug.hasPrefix(".") || slug == "scripts" || slug == "docs" { continue }

            let fileName = parts.last ?? ""
            let lowerName = fileName.lowercased()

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
            .map { RemoteBookDescriptor(slug: $0.key, files: $0.value) }
            .sorted { $0.slug < $1.slug }
    }
}
