import Foundation

enum BilingualAsciiDocParser {
    static let admonitionTypes: Set<String> = ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"]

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

}
