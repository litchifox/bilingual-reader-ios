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
}

struct ReaderLaunchTarget: Identifiable, Hashable {
    let id = UUID()
    let book: LibraryBook
    let format: BookFormat
    let fileURL: URL
}
