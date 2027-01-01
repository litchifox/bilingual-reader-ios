import Foundation

final class ContainerXMLDelegate: NSObject, XMLParserDelegate {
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

final class OPFXMLDelegate: NSObject, XMLParserDelegate {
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

final class NavXHTMLDelegate: NSObject, XMLParserDelegate {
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

final class NCXXMLDelegate: NSObject, XMLParserDelegate {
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
