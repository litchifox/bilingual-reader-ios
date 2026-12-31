import CryptoKit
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

enum EPUBParser {
    static func parse(epubURL: URL, cacheBaseDirectory: URL? = nil) throws -> EPUBPackage {
        let fm = FileManager.default
        let baseCache = cacheBaseDirectory
            ?? fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("EPUBCache")

        let cacheKey = makeCacheKey(for: epubURL)
        let extractedRoot = baseCache.appendingPathComponent(cacheKey)
        let markerURL = extractedRoot.appendingPathComponent(".extracted-ok")

        if !fm.fileExists(atPath: markerURL.path) {
            if fm.fileExists(atPath: extractedRoot.path) {
                try? fm.removeItem(at: extractedRoot)
            }
            try ZIPExtractor.extract(archiveURL: epubURL, to: extractedRoot)
            try Data("ok".utf8).write(to: markerURL, options: [.atomic])
        }

        // 1. Parse META-INF/container.xml
        let containerURL = extractedRoot.appendingPathComponent("META-INF/container.xml")
        guard fm.fileExists(atPath: containerURL.path) else {
            throw EPUBParserError.missingContainerXML
        }
        let containerData = try Data(contentsOf: containerURL)
        let containerDelegate = ContainerXMLDelegate()
        let containerParser = XMLParser(data: containerData)
        containerParser.delegate = containerDelegate
        containerParser.parse()

        guard let opfRelativePath = containerDelegate.opfPath else {
            throw EPUBParserError.missingOPFPath
        }
        let opfURL = extractedRoot.appendingPathComponent(opfRelativePath).standardizedFileURL
        let opfDir = opfURL.deletingLastPathComponent()

        // 2. Parse content.opf
        let opfData = try Data(contentsOf: opfURL)
        let opfDelegate = OPFXMLDelegate()
        let opfParser = XMLParser(data: opfData)
        opfParser.delegate = opfDelegate
        guard opfParser.parse() else {
            throw EPUBParserError.invalidOPF
        }

        var spineItems: [EPUBSpineItem] = []
        for idref in opfDelegate.spineIdRefs {
            if let manifestItem = opfDelegate.manifest[idref] {
                let decodedHref = manifestItem.href.removingPercentEncoding ?? manifestItem.href
                let fileURL = opfDir.appendingPathComponent(decodedHref).standardizedFileURL
                spineItems.append(
                    EPUBSpineItem(
                        id: idref,
                        href: decodedHref,
                        fileURL: fileURL,
                        mediaType: manifestItem.mediaType
                    )
                )
            }
        }
        guard !spineItems.isEmpty else {
            throw EPUBParserError.emptySpine
        }

        // 3. Parse EPUB 3 nav.xhtml or fallback toc.ncx
        var tocItems: [EPUBTOCItem] = []
        if let navItem = opfDelegate.manifest.values.first(where: { $0.properties.contains("nav") }) {
            let navHref = navItem.href.removingPercentEncoding ?? navItem.href
            let navURL = opfDir.appendingPathComponent(navHref).standardizedFileURL
            if let navData = try? Data(contentsOf: navURL) {
                let navDir = navURL.deletingLastPathComponent()
                tocItems = parseNavXHTML(data: navData, baseDir: navDir, spine: spineItems)
            }
        }

        if tocItems.isEmpty,
           let ncxItem = opfDelegate.manifest.values.first(where: {
               $0.mediaType == "application/x-dtbncx+xml" || $0.href.lowercased().hasSuffix(".ncx")
           }) {
            let ncxHref = ncxItem.href.removingPercentEncoding ?? ncxItem.href
            let ncxURL = opfDir.appendingPathComponent(ncxHref).standardizedFileURL
            if let ncxData = try? Data(contentsOf: ncxURL) {
                let ncxDir = ncxURL.deletingLastPathComponent()
                tocItems = parseNCX(data: ncxData, baseDir: ncxDir, spine: spineItems)
            }
        }

        if tocItems.isEmpty {
            tocItems = spineItems.enumerated().map { idx, item in
                EPUBTOCItem(
                    id: "spine-\(idx)",
                    title: "第 \(idx + 1) 节",
                    href: item.href,
                    fragment: nil,
                    spineIndex: idx,
                    depth: 0
                )
            }
        }

        // 4. Resolve optional cover image from manifest (EPUB 3 cover-image property or EPUB 2 meta cover)
        var coverURL: URL?
        if let epub3Cover = opfDelegate.manifest.values.first(where: { $0.properties.contains("cover-image") }) {
            let href = epub3Cover.href.removingPercentEncoding ?? epub3Cover.href
            let candidate = opfDir.appendingPathComponent(href).standardizedFileURL
            if fm.fileExists(atPath: candidate.path) { coverURL = candidate }
        } else if let coverId = opfDelegate.coverMetaId,
                  let coverItem = opfDelegate.manifest[coverId] {
            let href = coverItem.href.removingPercentEncoding ?? coverItem.href
            let candidate = opfDir.appendingPathComponent(href).standardizedFileURL
            if fm.fileExists(atPath: candidate.path) { coverURL = candidate }
        }

        let title = opfDelegate.title.isEmpty ? epubURL.deletingPathExtension().lastPathComponent : opfDelegate.title
        return EPUBPackage(
            title: title,
            author: opfDelegate.creator,
            language: opfDelegate.language,
            rootURL: extractedRoot,
            opfDirectoryURL: opfDir,
            coverImageURL: coverURL,
            spine: spineItems,
            toc: tocItems
        )
    }

    private static func makeCacheKey(for url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let modTime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let raw = "\(url.path)|\(size)|\(Int(modTime))"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func resolveTOCEntry(
        href: String,
        baseDir: URL,
        spine: [EPUBSpineItem]
    ) -> (spineIndex: Int?, fragment: String?) {
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let rawPath = String(parts[0])
        let fragment = parts.count > 1 ? String(parts[1]) : nil
        let decodedPath = rawPath.removingPercentEncoding ?? rawPath
        let resolvedURL = baseDir.appendingPathComponent(decodedPath).standardizedFileURL
        let idx = spine.firstIndex { $0.fileURL.standardizedFileURL.path == resolvedURL.path }
        return (idx, fragment)
    }

    private static func parseNavXHTML(data: Data, baseDir: URL, spine: [EPUBSpineItem]) -> [EPUBTOCItem] {
        let delegate = NavXHTMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        return delegate.rawLinks.enumerated().map { idx, item in
            let resolved = resolveTOCEntry(href: item.href, baseDir: baseDir, spine: spine)
            return EPUBTOCItem(
                id: "nav-\(idx)",
                title: item.title,
                href: item.href,
                fragment: resolved.fragment,
                spineIndex: resolved.spineIndex,
                depth: item.depth
            )
        }
    }

    private static func parseNCX(data: Data, baseDir: URL, spine: [EPUBSpineItem]) -> [EPUBTOCItem] {
        let delegate = NCXXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        return delegate.rawItems.enumerated().map { idx, item in
            let resolved = resolveTOCEntry(href: item.href, baseDir: baseDir, spine: spine)
            return EPUBTOCItem(
                id: "ncx-\(idx)",
                title: item.title,
                href: item.href,
                fragment: resolved.fragment,
                spineIndex: resolved.spineIndex,
                depth: item.depth
            )
        }
    }
}

// MARK: - XMLParser Delegates

private final class ContainerXMLDelegate: NSObject, XMLParserDelegate {
    var opfPath: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "rootfile", let path = attributeDict["full-path"], opfPath == nil {
            opfPath = path
        }
    }
}

private final class OPFXMLDelegate: NSObject, XMLParserDelegate {
    struct ManifestEntry {
        let id: String
        let href: String
        let mediaType: String
        let properties: Set<String>
    }

    var title = ""
    var creator = ""
    var language = ""
    var coverMetaId: String?
    var manifest: [String: ManifestEntry] = [:]
    var spineIdRefs: [String] = []

    private var currentElement = ""
    private var textBuffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        currentElement = local
        textBuffer = ""

        if local == "item",
           let id = attributeDict["id"],
           let href = attributeDict["href"] {
            let mediaType = attributeDict["media-type"] ?? ""
            let props = Set((attributeDict["properties"] ?? "").split(separator: " ").map(String.init))
            manifest[id] = ManifestEntry(id: id, href: href, mediaType: mediaType, properties: props)
        } else if local == "meta",
                  attributeDict["name"]?.lowercased() == "cover",
                  let content = attributeDict["content"],
                  !content.isEmpty {
            coverMetaId = content
        } else if local == "itemref",
                  let idref = attributeDict["idref"],
                  attributeDict["linear"] != "no" {
            spineIdRefs.append(idref)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if local == "title" && title.isEmpty && !trimmed.isEmpty {
            title = trimmed
        } else if local == "creator" && creator.isEmpty && !trimmed.isEmpty {
            creator = trimmed
        } else if local == "language" && language.isEmpty && !trimmed.isEmpty {
            language = trimmed
        }
        textBuffer = ""
        currentElement = ""
    }
}

private final class NavXHTMLDelegate: NSObject, XMLParserDelegate {
    struct RawLink {
        let title: String
        let href: String
        let depth: Int
    }

    var rawLinks: [RawLink] = []
    private var insideTocNav = false
    private var olDepth = 0
    private var currentHref: String?
    private var currentTitle = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "nav" {
            let epubType = attributeDict["epub:type"] ?? attributeDict["type"] ?? ""
            let role = attributeDict["role"] ?? ""
            if epubType.contains("toc") || role == "doc-toc" || attributeDict["id"] == "toc" {
                insideTocNav = true
            }
        }
        guard insideTocNav else { return }

        if local == "ol" || local == "ul" {
            olDepth += 1
        } else if local == "a", let href = attributeDict["href"] {
            currentHref = href
            currentTitle = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentHref != nil {
            currentTitle += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "nav" && insideTocNav {
            insideTocNav = false
            return
        }
        guard insideTocNav else { return }

        if local == "ol" || local == "ul" {
            olDepth = max(0, olDepth - 1)
        } else if local == "a", let href = currentHref {
            let cleaned = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                rawLinks.append(RawLink(title: cleaned, href: href, depth: max(0, olDepth - 1)))
            }
            currentHref = nil
            currentTitle = ""
        }
    }
}

private final class NCXXMLDelegate: NSObject, XMLParserDelegate {
    struct RawItem {
        let title: String
        let href: String
        let depth: Int
    }

    var rawItems: [RawItem] = []
    private var navDepth = 0
    private var inText = false
    private var pendingTitle = ""
    private var currentTitleBuffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "navPoint" {
            navDepth += 1
            pendingTitle = ""
        } else if local == "text" {
            inText = true
            currentTitleBuffer = ""
        } else if local == "content", let src = attributeDict["src"], !pendingTitle.isEmpty {
            rawItems.append(RawItem(title: pendingTitle, href: src, depth: max(0, navDepth - 1)))
            pendingTitle = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText {
            currentTitleBuffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "text" {
            inText = false
            pendingTitle = currentTitleBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if local == "navPoint" {
            navDepth = max(0, navDepth - 1)
        }
    }
}
