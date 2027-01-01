import Foundation

enum BookFormat: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case json
    case html
    case epub
    case markdown
    case asciidoc
    case pdf

    var id: String { rawValue }

    var label: String {
        switch self {
        case .json: return "原生 JSON"
        case .html: return "HTML"
        case .epub: return "EPUB 3"
        case .markdown: return "Markdown"
        case .asciidoc: return "AsciiDoc"
        case .pdf: return "PDF"
        }
    }

    var shortBadge: String {
        switch self {
        case .json: return "JSON"
        case .html: return "HTML"
        case .epub: return "EPUB"
        case .markdown: return "MD"
        case .asciidoc: return "ADOC"
        case .pdf: return "PDF"
        }
    }

    var iconName: String {
        switch self {
        case .json: return "book.pages"
        case .html: return "safari"
        case .epub: return "books.vertical"
        case .markdown: return "doc.richtext"
        case .asciidoc: return "doc.append"
        case .pdf: return "doc.text.viewfinder"
        }
    }

    var priority: Int {
        switch self {
        case .json: return 0
        case .epub: return 1
        case .html: return 2
        case .markdown: return 3
        case .asciidoc: return 4
        case .pdf: return 5
        }
    }

    static func infer(from url: URL) -> BookFormat? {
        switch url.pathExtension.lowercased() {
        case "json": return .json
        case "html", "htm": return .html
        case "epub": return .epub
        case "md", "markdown": return .markdown
        case "adoc", "asciidoc": return .asciidoc
        case "pdf": return .pdf
        default: return nil
        }
    }
}

enum BookSource: String, Codable, Hashable, Sendable {
    case bundled
    case github
    case imported

    var label: String {
        switch self {
        case .bundled: return "内置样本"
        case .github: return "GitHub 书库"
        case .imported: return "本地导入"
        }
    }
}

struct BookAssetRef: Codable, Hashable, Sendable {
    var format: BookFormat
    /// Relative path inside Documents/Library (for imported/github) or Bundle subpath (for bundled)
    var localRelativePath: String?
    /// GitHub repo-relative path (e.g., "the-conquest-of-happiness/dist/book.json")
    var remoteRepoPath: String?
    /// Git blob SHA for incremental update detection
    var remoteSHA: String?
    /// SHA of the currently cached local file
    var cachedSHA: String?

    var isDownloaded: Bool {
        localRelativePath != nil
    }

    var hasUpdate: Bool {
        guard let remoteSHA, !remoteSHA.isEmpty else { return false }
        guard let cachedSHA else { return false }
        return remoteSHA != cachedSHA
    }
}

struct BookAudioTrack: Codable, Identifiable, Hashable, Sendable {
    /// Stable identifier (typically the repo-relative path or manifest id)
    let id: String
    /// Matched chapter id (e.g., "01-what-makes-people-unhappy") if inferred or specified by manifest
    var chapterId: String?
    /// Matched 0-based chapter index (inferred from filename prefix like "01-..." or manifest)
    var chapterIndex: Int?
    /// "bilingual", "en", or "zh"
    var language: String
    /// Human-friendly display title
    var title: String
    /// GitHub repo-relative path (e.g., "the-conquest-of-happiness/dist/audio/01-ch1.mp3")
    var remoteRepoPath: String?
    /// Optional direct remote URL (e.g., GitHub Releases asset URL from manifest.json)
    var remoteURL: String?
    /// Git blob SHA for cache invalidation
    var remoteSHA: String?
    /// Relative path inside Documents/Library when cached offline
    var localRelativePath: String?
    /// SHA of cached local audio file
    var cachedSHA: String?
    /// Optional duration hint in seconds from manifest.json
    var durationSeconds: Double?

    var isDownloaded: Bool {
        localRelativePath != nil
    }

    var languageBadge: String {
        switch language.lowercased() {
        case "en": return "EN"
        case "zh": return "中"
        default: return "双语"
        }
    }
}

struct AudioManifest: Codable, Sendable {
    struct Entry: Codable, Sendable {
        let id: String?
        let chapterId: String?
        let chapterIndex: Int?
        let language: String?
        let title: String?
        let file: String?
        let url: String?
        let durationSeconds: Double?
    }

    let version: String?
    let tracks: [Entry]
}

struct LibraryBook: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var slug: String
    var titleEn: String
    var titleZh: String
    var authorEn: String
    var authorZh: String
    var edition: String?
    var source: BookSource
    var assets: [BookFormat: BookAssetRef]
    var chapterCount: Int?
    var enWords: Int?
    var zhChars: Int?
    var updatedAt: Date
    var isFavorite: Bool
    var category: String
    var coverRelativePath: String?
    var contentFingerprint: String?
    var audioTracks: [BookAudioTrack]
    var audioManifestPath: String?
    var audioManifestSHA: String?

    enum CodingKeys: String, CodingKey {
        case id, slug, titleEn, titleZh, authorEn, authorZh, edition, source
        case assets, chapterCount, enWords, zhChars, updatedAt
        case isFavorite, category, coverRelativePath, contentFingerprint
        case audioTracks, audioManifestPath, audioManifestSHA
    }

    init(
        id: String,
        slug: String,
        titleEn: String,
        titleZh: String,
        authorEn: String,
        authorZh: String,
        edition: String?,
        source: BookSource,
        assets: [BookFormat: BookAssetRef],
        chapterCount: Int?,
        enWords: Int?,
        zhChars: Int?,
        updatedAt: Date,
        isFavorite: Bool = false,
        category: String = "",
        coverRelativePath: String? = nil,
        contentFingerprint: String? = nil,
        audioTracks: [BookAudioTrack] = [],
        audioManifestPath: String? = nil,
        audioManifestSHA: String? = nil
    ) {
        self.id = id
        self.slug = slug
        self.titleEn = titleEn
        self.titleZh = titleZh
        self.authorEn = authorEn
        self.authorZh = authorZh
        self.edition = edition
        self.source = source
        self.assets = assets
        self.chapterCount = chapterCount
        self.enWords = enWords
        self.zhChars = zhChars
        self.updatedAt = updatedAt
        self.isFavorite = isFavorite
        self.category = category
        self.coverRelativePath = coverRelativePath
        self.contentFingerprint = contentFingerprint
        self.audioTracks = audioTracks
        self.audioManifestPath = audioManifestPath
        self.audioManifestSHA = audioManifestSHA
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        slug = try c.decode(String.self, forKey: .slug)
        titleEn = try c.decode(String.self, forKey: .titleEn)
        titleZh = try c.decode(String.self, forKey: .titleZh)
        authorEn = try c.decode(String.self, forKey: .authorEn)
        authorZh = try c.decode(String.self, forKey: .authorZh)
        edition = try c.decodeIfPresent(String.self, forKey: .edition)
        source = try c.decode(BookSource.self, forKey: .source)
        assets = try c.decode([BookFormat: BookAssetRef].self, forKey: .assets)
        chapterCount = try c.decodeIfPresent(Int.self, forKey: .chapterCount)
        enWords = try c.decodeIfPresent(Int.self, forKey: .enWords)
        zhChars = try c.decodeIfPresent(Int.self, forKey: .zhChars)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        coverRelativePath = try c.decodeIfPresent(String.self, forKey: .coverRelativePath)
        contentFingerprint = try c.decodeIfPresent(String.self, forKey: .contentFingerprint)
        audioTracks = try c.decodeIfPresent([BookAudioTrack].self, forKey: .audioTracks) ?? []
        audioManifestPath = try c.decodeIfPresent(String.self, forKey: .audioManifestPath)
        audioManifestSHA = try c.decodeIfPresent(String.self, forKey: .audioManifestSHA)
    }

    var displayTitle: String {
        if !titleZh.isEmpty { return titleZh }
        return titleEn
    }

    var displaySubtitle: String {
        if !titleEn.isEmpty && titleEn != displayTitle {
            return titleEn
        }
        return authorDisplay
    }

    var authorDisplay: String {
        switch (authorEn.isEmpty, authorZh.isEmpty) {
        case (false, false): return "\(authorZh) · \(authorEn)"
        case (true, false): return authorZh
        case (false, true): return authorEn
        case (true, true): return ""
        }
    }

    var availableFormats: [BookFormat] {
        assets.keys.sorted { $0.priority < $1.priority }
    }

    var primaryFormat: BookFormat {
        if assets[.json] != nil { return .json }
        return availableFormats.first ?? .json
    }

    var hasAnyUpdate: Bool {
        assets.values.contains { $0.hasUpdate }
    }

    var isPrimaryCached: Bool {
        if source == .bundled { return true }
        return assets[primaryFormat]?.isDownloaded ?? false
    }

    var hasHostedAudio: Bool {
        !audioTracks.isEmpty
    }
}

struct ReaderLaunchTarget: Identifiable, Hashable {
    let id = UUID()
    let book: LibraryBook
    let format: BookFormat
    let fileURL: URL
}
