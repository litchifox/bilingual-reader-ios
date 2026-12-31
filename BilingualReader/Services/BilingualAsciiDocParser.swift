import Foundation

enum AsciiDocNodeKind: Equatable, Sendable {
    case heading(level: Int, text: String)
    case quote(text: String)
    case verse(text: String, attribution: String?)
    case paragraph(text: String)
    case listItem(text: String, indent: Int)
    case orderedListItem(marker: String, text: String, indent: Int)
    case codeBlock(language: String?, title: String?, code: String)
    case table(headers: [String], rows: [[String]], title: String?)
    case admonition(kind: String, title: String?, text: String)
    case image(path: String, alt: String)
    case horizontalRule
}

struct AsciiDocNode: Identifiable, Equatable, Sendable {
    let id: String
    let kind: AsciiDocNodeKind
}

struct ParsedAsciiDocDocument: Sendable {
    let title: String
    let author: String
    let nodes: [AsciiDocNode]
    let headings: [(id: String, level: Int, title: String)]
    let footnotes: [String: String]
}

enum BilingualAsciiDocParser {
    private static let admonitionTypes: Set<String> = ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"]

    static func parse(_ source: String) -> ParsedAsciiDocDocument {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var nodes: [AsciiDocNode] = []
        var headings: [(id: String, level: Int, title: String)] = []
        var footnotes: [String: String] = [:]

        var docTitle = ""
        var docAuthor = ""
        var inHeader = true

        var pendingVerse = false
        var pendingVerseAttribution: String?
        var pendingSourceLang: String?
        var pendingAdmonitionKind: String?
        var pendingTableHasHeader = false
        var pendingTableCols: Int?
        var pendingBlockTitle: String?

        var index = 0
        var counter = 0

        func nextId(_ prefix: String) -> String {
            counter += 1
            return "\(prefix)-\(counter)"
        }

        func clearPendingMeta() {
            pendingVerse = false
            pendingVerseAttribution = nil
            pendingSourceLang = nil
            pendingAdmonitionKind = nil
            pendingTableHasHeader = false
            pendingTableCols = nil
            pendingBlockTitle = nil
        }

        while index < lines.count {
            let loopStart = index
            let raw = lines[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            // 1. Block comments: //// ... ////
            if trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "/" }) {
                let delim = trimmed
                index += 1
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces) == delim {
                        index += 1
                        break
                    }
                    index += 1
                }
                continue
            }

            // 2. Line comments: // ...
            if trimmed.hasPrefix("//") {
                index += 1
                continue
            }

            // 3. Document attributes like :doctype: book
            if trimmed.hasPrefix(":") && trimmed.dropFirst().contains(":") {
                index += 1
                continue
            }

            // 4. Blank lines
            if trimmed.isEmpty {
                if !docTitle.isEmpty { inHeader = false }
                index += 1
                continue
            }

            // 5. Block anchors: [[anchor-id]]
            if trimmed.hasPrefix("[[") && trimmed.hasSuffix("]]") {
                index += 1
                continue
            }

            // 6. Document title (= Title) when still at top
            if inHeader && trimmed.hasPrefix("= ") && docTitle.isEmpty {
                docTitle = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                let id = nextId("h1")
                nodes.append(AsciiDocNode(id: id, kind: .heading(level: 1, text: docTitle)))
                headings.append((id: id, level: 1, title: docTitle))
                index += 1
                if index < lines.count {
                    let nextTrim = lines[index].trimmingCharacters(in: .whitespaces)
                    if !nextTrim.isEmpty
                        && !nextTrim.hasPrefix(":")
                        && !nextTrim.hasPrefix("=")
                        && !nextTrim.hasPrefix("[")
                        && !nextTrim.hasPrefix("//") {
                        docAuthor = nextTrim
                        index += 1
                    }
                }
                continue
            }
            inHeader = false

            // 7. Block title: .Title (dot followed by non-dot, non-space)
            if trimmed.hasPrefix("."),
               trimmed.count > 1,
               let second = trimmed.dropFirst().first,
               second != "." && second != " " {
                pendingBlockTitle = normalizeInline(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces), footnotes: &footnotes)
                index += 1
                continue
            }

            // 8. Block attributes: [source,java], [TIP], [cols="1,2", options="header"], [verse, Author], or multiline [...]
            if trimmed.hasPrefix("[") {
                var attrText = trimmed
                index += 1
                // Consume multiline attribute brackets safely if unclosed on this line
                var guardLines = 0
                while !attrText.hasSuffix("]") && index < lines.count && guardLines < 10 {
                    attrText += " " + lines[index].trimmingCharacters(in: .whitespaces)
                    index += 1
                    guardLines += 1
                }
                if attrText.hasPrefix("[") && attrText.hasSuffix("]") {
                    let inner = String(attrText.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                    let upper = inner.uppercased()
                    if upper.hasPrefix("VERSE") {
                        pendingVerse = true
                        let parts = inner.split(separator: ",", maxSplits: 1)
                        pendingVerseAttribution = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : nil
                    } else if upper.hasPrefix("SOURCE") {
                        let parts = inner.split(separator: ",", maxSplits: 1)
                        if parts.count > 1 {
                            let lang = String(parts[1]).split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces)
                            pendingSourceLang = lang?.isEmpty == false ? lang : nil
                        }
                    } else if admonitionTypes.contains(upper) {
                        pendingAdmonitionKind = upper
                    } else if inner.lowercased().contains("cols") || inner.lowercased().contains("options") {
                        if inner.lowercased().contains("header") {
                            pendingTableHasHeader = true
                        }
                        if let colCount = extractTableColumnCount(from: inner) {
                            pendingTableCols = colCount
                        }
                    }
                }
                continue
            }

            // 9. Delimited code/listing block: ---- (4+ dashes) or .... (4+ dots)
            if isCodeDelimiter(trimmed) {
                let delim = trimmed
                let lang = pendingSourceLang
                let title = pendingBlockTitle
                clearPendingMeta()
                index += 1
                var codeLines: [String] = []
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces) == delim {
                        index += 1
                        break
                    }
                    codeLines.append(lines[index])
                    index += 1
                }
                let code = codeLines.joined(separator: "\n")
                nodes.append(AsciiDocNode(id: nextId("code"), kind: .codeBlock(language: lang, title: title, code: code)))
                continue
            }

            // 10. Table delimiter: |=== or |==== (pipe followed by 3+ equals)
            if isTableDelimiter(trimmed) {
                let delim = trimmed
                let hasHeaderAttr = pendingTableHasHeader
                let colHint = pendingTableCols
                let title = pendingBlockTitle
                clearPendingMeta()
                index += 1
                var tableLines: [String] = []
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces) == delim {
                        index += 1
                        break
                    }
                    tableLines.append(lines[index])
                    index += 1
                }
                let parsedTable = parseTable(lines: tableLines, hasHeaderHint: hasHeaderAttr, columnHint: colHint, footnotes: &footnotes)
                if !parsedTable.headers.isEmpty || !parsedTable.rows.isEmpty {
                    nodes.append(
                        AsciiDocNode(
                            id: nextId("tbl"),
                            kind: .table(headers: parsedTable.headers, rows: parsedTable.rows, title: title)
                        )
                    )
                }
                continue
            }

            // 11. Example / Admonition block delimiter: ==== (4+ equals, no space)
            if isExampleDelimiter(trimmed) {
                let delim = trimmed
                let kind = pendingAdmonitionKind ?? "NOTE"
                let title = pendingBlockTitle
                clearPendingMeta()
                index += 1
                var bodyLines: [String] = []
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces) == delim {
                        index += 1
                        break
                    }
                    bodyLines.append(stripTrailingHardBreak(lines[index]))
                    index += 1
                }
                let body = normalizeInline(bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), footnotes: &footnotes)
                if !body.isEmpty {
                    nodes.append(AsciiDocNode(id: nextId("adm"), kind: .admonition(kind: kind, title: title, text: body)))
                }
                continue
            }

            // 12. Delimited quote/verse block: ____ (4+ underscores)
            if trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "_" }) {
                let delim = trimmed
                let isVerse = pendingVerse
                let attrib = pendingVerseAttribution
                clearPendingMeta()
                index += 1
                var blockLines: [String] = []
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces) == delim {
                        index += 1
                        break
                    }
                    blockLines.append(stripTrailingHardBreak(lines[index]))
                    index += 1
                }
                let rawJoined = blockLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let normalized = normalizeInline(rawJoined, footnotes: &footnotes)
                if !normalized.isEmpty {
                    if isVerse {
                        nodes.append(AsciiDocNode(id: nextId("v"), kind: .verse(text: normalized, attribution: attrib)))
                    } else {
                        nodes.append(AsciiDocNode(id: nextId("q"), kind: .quote(text: normalized)))
                    }
                }
                continue
            }

            // 13. Thematic break: ''' or ---
            if trimmed == "'''" || trimmed == "---" {
                clearPendingMeta()
                nodes.append(AsciiDocNode(id: nextId("hr"), kind: .horizontalRule))
                index += 1
                continue
            }

            // 14. Block image: image::path[alt, ...]
            if trimmed.hasPrefix("image::") {
                clearPendingMeta()
                let rest = String(trimmed.dropFirst("image::".count))
                let path: String
                let alt: String
                if let open = rest.firstIndex(of: "["), let close = rest.lastIndex(of: "]"), open < close {
                    path = String(rest[..<open]).trimmingCharacters(in: .whitespaces)
                    let bracketContent = String(rest[rest.index(after: open)..<close])
                    alt = bracketContent.split(separator: ",", maxSplits: 1).first
                        .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? ""
                } else {
                    path = rest.trimmingCharacters(in: .whitespaces)
                    alt = ""
                }
                nodes.append(AsciiDocNode(id: nextId("img"), kind: .image(path: path, alt: alt)))
                index += 1
                continue
            }

            // 15. Section headings: =, ==, ===, ==== (MUST have space after equals)
            if let heading = parseHeading(trimmed) {
                clearPendingMeta()
                let id = nextId("h\(heading.level)")
                let cleanTitle = normalizeInline(heading.title, footnotes: &footnotes)
                nodes.append(AsciiDocNode(id: id, kind: .heading(level: heading.level, text: cleanTitle)))
                headings.append((id: id, level: heading.level, title: cleanTitle))
                index += 1
                continue
            }

            // 16. Single-line admonition: NOTE: text / TIP: text / WARNING: text
            if let inlineAdm = parseInlineAdmonition(trimmed) {
                let title = pendingBlockTitle
                clearPendingMeta()
                let body = normalizeInline(inlineAdm.body, footnotes: &footnotes)
                nodes.append(AsciiDocNode(id: nextId("adm"), kind: .admonition(kind: inlineAdm.kind, title: title, text: body)))
                index += 1
                continue
            }

            // 17. Unordered list items: * item, ** item, - item
            if let ul = parseUnorderedListItem(raw: raw) {
                clearPendingMeta()
                let content = normalizeInline(ul.text, footnotes: &footnotes)
                nodes.append(AsciiDocNode(id: nextId("li"), kind: .listItem(text: content, indent: ul.indent)))
                index += 1
                continue
            }

            // 18. Ordered list items: 1. item, 2. item, a. item, . item
            if let ol = parseOrderedListItem(raw: raw) {
                clearPendingMeta()
                let content = normalizeInline(ol.text, footnotes: &footnotes)
                nodes.append(AsciiDocNode(id: nextId("ol"), kind: .orderedListItem(marker: ol.marker, text: content, indent: ol.indent)))
                index += 1
                continue
            }

            // 19. Plain paragraph (with strict break conditions matching ONLY handled block starters)
            let pendingAdm = pendingAdmonitionKind
            let pendingTitle = pendingBlockTitle
            clearPendingMeta()

            var paraLines: [String] = []
            while index < lines.count {
                let cur = lines[index]
                let pTrim = cur.trimmingCharacters(in: .whitespaces)
                if !paraLines.isEmpty && isBlockBoundary(raw: cur, trimmed: pTrim) {
                    break
                }
                paraLines.append(stripTrailingHardBreak(pTrim))
                index += 1
            }

            let joined = paraLines.joined(separator: "\n")
            let normalized = normalizeInline(joined, footnotes: &footnotes)
            if !normalized.isEmpty {
                if let adm = pendingAdm {
                    nodes.append(AsciiDocNode(id: nextId("adm"), kind: .admonition(kind: adm, title: pendingTitle, text: normalized)))
                } else {
                    nodes.append(AsciiDocNode(id: nextId("p"), kind: .paragraph(text: normalized)))
                }
            }

            // Hard safety invariant: guarantee index strictly advances on every outer loop iteration
            if index == loopStart {
                index += 1
            }
        }

        return ParsedAsciiDocDocument(
            title: docTitle,
            author: docAuthor,
            nodes: nodes,
            headings: headings,
            footnotes: footnotes
        )
    }

    // MARK: - Block Detectors

    private static func isCodeDelimiter(_ trimmed: String) -> Bool {
        (trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "-" }))
            || (trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "." }))
    }

    private static func isTableDelimiter(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("|") && trimmed.count >= 4 && trimmed.dropFirst().allSatisfy({ $0 == "=" })
    }

    private static func isExampleDelimiter(_ trimmed: String) -> Bool {
        trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "=" })
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, title: String)? {
        guard trimmed.hasPrefix("=") else { return nil }
        let eqs = trimmed.prefix { $0 == "=" }
        let level = eqs.count
        guard level >= 1 && level <= 6 else { return nil }
        let after = trimmed.dropFirst(level)
        guard after.first == " " else { return nil }
        let title = after.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (level, title)
    }

    private static func parseInlineAdmonition(_ trimmed: String) -> (kind: String, body: String)? {
        for kind in admonitionTypes {
            let prefix = "\(kind): "
            if trimmed.hasPrefix(prefix) {
                return (kind, String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    private static func parseUnorderedListItem(raw: String) -> (text: String, indent: Int)? {
        let leadingSpaces = raw.prefix { $0 == " " || $0 == "\t" }.count
        let trimmed = raw.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("- ") {
            return (String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces), leadingSpaces / 2)
        }
        let stars = trimmed.prefix { $0 == "*" }
        if !stars.isEmpty && stars.count <= 4 {
            let after = trimmed.dropFirst(stars.count)
            if after.first == " " {
                let indent = max(stars.count - 1, leadingSpaces / 2)
                return (after.trimmingCharacters(in: .whitespaces), indent)
            }
        }
        return nil
    }

    private static func parseOrderedListItem(raw: String) -> (marker: String, text: String, indent: Int)? {
        let leadingSpaces = raw.prefix { $0 == " " || $0 == "\t" }.count
        let trimmed = raw.trimmingCharacters(in: .whitespaces)

        // Numbered: "1. text", "12. text"
        if let dotIdx = trimmed.firstIndex(of: ".") {
            let prefix = String(trimmed[..<dotIdx])
            let afterDot = trimmed[trimmed.index(after: dotIdx)...]
            if afterDot.first == " " {
                if !prefix.isEmpty && prefix.allSatisfy(\.isNumber) {
                    return ("\(prefix).", afterDot.trimmingCharacters(in: .whitespaces), leadingSpaces / 2)
                }
                // Lettered sub-item: "a. text", "b. text"
                if prefix.count == 1, let ch = prefix.first, ch.isLetter {
                    return ("\(prefix).", afterDot.trimmingCharacters(in: .whitespaces), max(1, leadingSpaces / 2))
                }
            }
        }

        // AsciiDoc dot-ordered list: ". item", ".. item"
        let dots = trimmed.prefix { $0 == "." }
        if !dots.isEmpty && dots.count <= 4 {
            let after = trimmed.dropFirst(dots.count)
            if after.first == " " {
                return ("•", after.trimmingCharacters(in: .whitespaces), max(dots.count - 1, leadingSpaces / 2))
            }
        }
        return nil
    }

    private static func isBlockBoundary(raw: String, trimmed: String) -> Bool {
        if trimmed.isEmpty { return true }
        if trimmed.hasPrefix("//") { return true }
        if trimmed.hasPrefix("[") { return true }
        if trimmed.hasPrefix(":") && trimmed.dropFirst().contains(":") { return true }
        if trimmed == "'''" || trimmed == "---" { return true }
        if isCodeDelimiter(trimmed) || isTableDelimiter(trimmed) || isExampleDelimiter(trimmed) { return true }
        if trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "_" }) { return true }
        if trimmed.hasPrefix("image::") { return true }
        if parseHeading(trimmed) != nil { return true }
        if parseInlineAdmonition(trimmed) != nil { return true }
        if parseUnorderedListItem(raw: raw) != nil { return true }
        if parseOrderedListItem(raw: raw) != nil { return true }
        return false
    }

    // MARK: - Table Parser

    private static func extractTableColumnCount(from attr: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"cols\s*=\s*"([^"]+)""#),
              let match = regex.firstMatch(in: attr, range: NSRange(attr.startIndex..<attr.endIndex, in: attr)),
              let range = Range(match.range(at: 1), in: attr) else {
            return nil
        }
        let spec = String(attr[range])
        let parts = spec.split(separator: ",")
        return parts.isEmpty ? nil : parts.count
    }

    private static func parseTable(
        lines: [String],
        hasHeaderHint: Bool,
        columnHint: Int?,
        footnotes: inout [String: String]
    ) -> (headers: [String], rows: [[String]]) {
        var parsedRows: [[String]] = []
        var pendingCells: [String] = []

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !pendingCells.isEmpty {
                    parsedRows.append(pendingCells)
                    pendingCells = []
                }
                continue
            }
            if trimmed.hasPrefix("|") {
                let rawCells = trimmed
                    .dropFirst()
                    .components(separatedBy: "|")
                    .map { normalizeInline($0.trimmingCharacters(in: .whitespaces), footnotes: &footnotes) }
                if rawCells.count > 1 {
                    if !pendingCells.isEmpty {
                        parsedRows.append(pendingCells)
                        pendingCells = []
                    }
                    parsedRows.append(rawCells)
                } else if let single = rawCells.first {
                    pendingCells.append(single)
                    if let colHint = columnHint, pendingCells.count >= colHint {
                        parsedRows.append(pendingCells)
                        pendingCells = []
                    }
                }
            } else if !pendingCells.isEmpty {
                pendingCells[pendingCells.count - 1] += " " + normalizeInline(trimmed, footnotes: &footnotes)
            }
        }
        if !pendingCells.isEmpty {
            parsedRows.append(pendingCells)
        }

        guard !parsedRows.isEmpty else { return ([], []) }

        if hasHeaderHint || parsedRows.count > 1 {
            let headers = parsedRows[0]
            let body = Array(parsedRows.dropFirst())
            return (headers, body)
        }
        return ([], parsedRows)
    }

    // MARK: - Inline Normalization

    private static func stripTrailingHardBreak(_ line: String) -> String {
        if line.hasSuffix(" +") {
            return String(line.dropLast(2))
        }
        return line
    }

    /// Converts AsciiDoc inline syntax (`__italic__`, `footnote:id[text]`, `xref:path[Label]`, `https://...[Label]`)
    /// into our unified `InlineMarkupParser` notation (`*italic*`, `**bold**`, `` `code` ``, `[^id]`).
    static func normalizeInline(_ input: String, footnotes: inout [String: String]) -> String {
        var text = input

        // 1. Parse footnote:id[body] and footnote:[body]
        if let regex = try? NSRegularExpression(pattern: #"footnote:([A-Za-z0-9_-]*)\[([^\]]*)\]"#) {
            var autoCounter = footnotes.count
            while let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
                  let fullRange = Range(match.range, in: text),
                  let idRange = Range(match.range(at: 1), in: text),
                  let bodyRange = Range(match.range(at: 2), in: text) {
                var fnId = String(text[idRange])
                let rawBody = String(text[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if fnId.isEmpty {
                    autoCounter += 1
                    fnId = "fn-\(autoCounter)"
                }
                if !rawBody.isEmpty {
                    footnotes[fnId] = convertDoubleUnderscoreItalics(rawBody)
                }
                text.replaceSubrange(fullRange, with: "[^\(fnId)]")
            }
        }

        // 2. Replace xref:target[Label] with Label (or target)
        if let xrefRegex = try? NSRegularExpression(pattern: #"xref:([^\[\s]+)\[([^\]]*)\]"#) {
            while let match = xrefRegex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
                  let fullRange = Range(match.range, in: text),
                  let targetRange = Range(match.range(at: 1), in: text),
                  let labelRange = Range(match.range(at: 2), in: text) {
                let label = String(text[labelRange]).trimmingCharacters(in: .whitespaces)
                let fallback = String(text[targetRange])
                text.replaceSubrange(fullRange, with: label.isEmpty ? fallback : label)
            }
        }

        // 3. Replace https://url[Label] or link:url[Label] with Label
        if let linkRegex = try? NSRegularExpression(pattern: #"(?:link:)?https?://[^\[\s]+\[([^\]]+)\]"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = linkRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1")
        }

        // 4. Convert AsciiDoc unconstrained italics __text__ -> *text*
        text = convertDoubleUnderscoreItalics(text)
        return text
    }

    private static func convertDoubleUnderscoreItalics(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"__([^_\n]+?)__"#) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "*$1*")
    }
}
