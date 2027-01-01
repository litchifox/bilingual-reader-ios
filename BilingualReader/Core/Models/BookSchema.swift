import Foundation

struct BilingualText: Codable, Hashable, Sendable {
    let en: String
    let zh: String

    var preferredChinese: String {
        zh.isEmpty ? en : zh
    }

    func text(for mode: ReadingMode) -> String {
        mode == .en ? en : zh
    }
}

struct BookLanguage: Codable, Hashable, Sendable {
    let source: String
    let target: String
}

struct BookStats: Codable, Hashable, Sendable {
    let chapterCount: Int
    let blockCount: Int
    let enWords: Int
    let zhChars: Int
    let footnoteCount: Int
}

struct BookPart: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let en: String
    let zh: String
}

enum BlockType: String, Codable, Hashable, Sendable {
    case heading
    case paragraph
    case verse
    case quote
    case divider
    case unknown

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? "paragraph"
        self = BlockType(rawValue: raw) ?? .unknown
    }
}

struct BookBlock: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let type: BlockType
    let en: String
    let zh: String
    let footnotes: [String]
    let attribution: BilingualText?

    enum CodingKeys: String, CodingKey {
        case id, type, en, zh, footnotes, attribution
    }

    init(
        id: String,
        type: BlockType,
        en: String,
        zh: String,
        footnotes: [String] = [],
        attribution: BilingualText? = nil
    ) {
        self.id = id
        self.type = type
        self.en = en
        self.zh = zh
        self.footnotes = footnotes
        self.attribution = attribution
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        type = try container.decodeIfPresent(BlockType.self, forKey: .type) ?? .paragraph
        en = try container.decodeIfPresent(String.self, forKey: .en) ?? ""
        zh = try container.decodeIfPresent(String.self, forKey: .zh) ?? ""
        footnotes = try container.decodeIfPresent([String].self, forKey: .footnotes) ?? []
        attribution = try container.decodeIfPresent(BilingualText.self, forKey: .attribution)
    }
}

struct BookChapter: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let order: Int
    let partId: String?
    let title: BilingualText
    let blocks: [BookBlock]
}

struct BookFootnote: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let chapterId: String?
    let en: String
    let zh: String
}

struct StructuredBook: Codable, Identifiable, Hashable, Sendable {
    let schemaVersion: String
    let id: String
    let title: BilingualText
    let author: BilingualText
    let edition: String?
    let language: BookLanguage?
    let stats: BookStats?
    let parts: [BookPart]
    let chapters: [BookChapter]
    let footnotes: [String: BookFootnote]

    enum CodingKeys: String, CodingKey {
        case schemaVersion, id, title, author, edition, language, stats, parts, chapters, footnotes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(String.self, forKey: .schemaVersion) ?? "1.0"
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(BilingualText.self, forKey: .title)
        author = try container.decode(BilingualText.self, forKey: .author)
        edition = try container.decodeIfPresent(String.self, forKey: .edition)
        language = try container.decodeIfPresent(BookLanguage.self, forKey: .language)
        stats = try container.decodeIfPresent(BookStats.self, forKey: .stats)
        parts = try container.decodeIfPresent([BookPart].self, forKey: .parts) ?? []
        chapters = try container.decode([BookChapter].self, forKey: .chapters)
        footnotes = try container.decodeIfPresent([String: BookFootnote].self, forKey: .footnotes) ?? [:]
    }

    var sortedChapters: [BookChapter] {
        chapters.sorted { $0.order < $1.order }
    }

    func part(for partId: String?) -> BookPart? {
        guard let partId else { return nil }
        return parts.first { $0.id == partId }
    }

    func footnote(for id: String) -> BookFootnote? {
        footnotes[id]
    }
}
