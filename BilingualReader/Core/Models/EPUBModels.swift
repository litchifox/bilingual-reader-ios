import Foundation

struct EPUBTOCItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let href: String
    let fragment: String?
    let spineIndex: Int?
    let depth: Int
}

struct EPUBSpineItem: Identifiable, Hashable, Sendable {
    let id: String
    let href: String
    let fileURL: URL
    let mediaType: String
}

struct EPUBPackage: Sendable {
    let title: String
    let author: String
    let language: String
    let rootURL: URL
    let opfDirectoryURL: URL
    let coverImageURL: URL?
    let spine: [EPUBSpineItem]
    let toc: [EPUBTOCItem]

    func spineIndex(forFileURL url: URL) -> Int? {
        let targetPath = url.standardizedFileURL.path
        return spine.firstIndex { $0.fileURL.standardizedFileURL.path == targetPath }
    }
}

enum EPUBParserError: LocalizedError {
    case missingContainerXML
    case missingOPFPath
    case invalidOPF
    case emptySpine

    var errorDescription: String? {
        switch self {
        case .missingContainerXML: return "EPUB 缺少 META-INF/container.xml"
        case .missingOPFPath: return "无法定位 EPUB 的 OPF 元数据文件"
        case .invalidOPF: return "无法解析 EPUB 的 content.opf"
        case .emptySpine: return "EPUB 不包含可阅读的章节内容"
        }
    }
}
