import Foundation

extension BilingualAsciiDocParser {
    // MARK: - Block Detectors

    static func isCodeDelimiter(_ trimmed: String) -> Bool {
        (trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "-" }))
            || (trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "." }))
    }

    static func isTableDelimiter(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("|") && trimmed.count >= 4 && trimmed.dropFirst().allSatisfy({ $0 == "=" })
    }

    static func isExampleDelimiter(_ trimmed: String) -> Bool {
        trimmed.count >= 4 && trimmed.allSatisfy({ $0 == "=" })
    }

    static func parseHeading(_ trimmed: String) -> (level: Int, title: String)? {
        guard trimmed.hasPrefix("=") else { return nil }
        let eqs = trimmed.prefix { $0 == "=" }
        let level = eqs.count
        guard level >= 1 && level <= 6 else { return nil }
        let after = trimmed.dropFirst(level)
        guard after.first == " " else { return nil }
        let title = after.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (level, title)
    }

    static func parseInlineAdmonition(_ trimmed: String) -> (kind: String, body: String)? {
        for kind in admonitionTypes {
            let prefix = "\(kind): "
            if trimmed.hasPrefix(prefix) {
                return (kind, String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    static func parseUnorderedListItem(raw: String) -> (text: String, indent: Int)? {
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

    static func parseOrderedListItem(raw: String) -> (marker: String, text: String, indent: Int)? {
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

    static func isBlockBoundary(raw: String, trimmed: String) -> Bool {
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

    static func extractTableColumnCount(from attr: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"cols\s*=\s*"([^"]+)""#),
              let match = regex.firstMatch(in: attr, range: NSRange(attr.startIndex..<attr.endIndex, in: attr)),
              let range = Range(match.range(at: 1), in: attr) else {
            return nil
        }
        let spec = String(attr[range])
        let parts = spec.split(separator: ",")
        return parts.isEmpty ? nil : parts.count
    }

    static func parseTable(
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

    static func stripTrailingHardBreak(_ line: String) -> String {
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

    static func convertDoubleUnderscoreItalics(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"__([^_\n]+?)__"#) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "*$1*")
    }
}
