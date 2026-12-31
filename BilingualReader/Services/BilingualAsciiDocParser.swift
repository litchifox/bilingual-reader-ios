import Foundation

enum AsciiDocNodeKind: Equatable, Sendable {
    case heading(level: Int, text: String)
    case quote(text: String)
    case verse(text: String, attribution: String?)
    case paragraph(text: String)
    case listItem(text: String)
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

        var index = 0
        var counter = 0

        func nextId(_ prefix: String) -> String {
            counter += 1
            return "\(prefix)-\(counter)"
        }

        while index < lines.count {
            let raw = lines[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            // Skip comments
            if trimmed.hasPrefix("//") {
                index += 1
                continue
            }

            // Skip document attributes like :doctype: book
            if trimmed.hasPrefix(":") && trimmed.dropFirst().contains(":") {
                index += 1
                continue
            }

            // Blank line ends document header
            if trimmed.isEmpty {
                if !docTitle.isEmpty { inHeader = false }
                index += 1
                continue
            }

            // Document title (= Title) when still at top
            if inHeader && trimmed.hasPrefix("= ") && docTitle.isEmpty {
                docTitle = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                let id = nextId("h1")
                nodes.append(AsciiDocNode(id: id, kind: .heading(level: 1, text: docTitle)))
                headings.append((id: id, level: 1, title: docTitle))
                index += 1
                // Optional author line right below title
                if index < lines.count {
                    let nextTrim = lines[index].trimmingCharacters(in: .whitespaces)
                    if !nextTrim.isEmpty && !nextTrim.hasPrefix(":") && !nextTrim.hasPrefix("=") && !nextTrim.hasPrefix("[") {
                        docAuthor = nextTrim
                        index += 1
                    }
                }
                continue
            }
            inHeader = false

            // Block attributes: [preface], [verse], [verse, Walt Whitman]
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if inner.lowercased().hasPrefix("verse") {
                    pendingVerse = true
                    let parts = inner.split(separator: ",", maxSplits: 1)
                    if parts.count > 1 {
                        pendingVerseAttribution = String(parts[1]).trimmingCharacters(in: .whitespaces)
                    } else {
                        pendingVerseAttribution = nil
                    }
                }
                index += 1
                continue
            }

            // Thematic break
            if trimmed == "'''" || trimmed == "---" {
                nodes.append(AsciiDocNode(id: nextId("hr"), kind: .horizontalRule))
                index += 1
                continue
            }

            // Section headings: =, ==, ===, ====
            if trimmed.hasPrefix("=") {
                let eqs = trimmed.prefix { $0 == "=" }
                let level = eqs.count
                if level >= 1 && level <= 6 {
                    let after = trimmed.dropFirst(level)
                    if after.first == " " {
                        let titleText = after.trimmingCharacters(in: .whitespaces)
                        let id = nextId("h\(level)")
                        nodes.append(AsciiDocNode(id: id, kind: .heading(level: level, text: titleText)))
                        headings.append((id: id, level: level, title: titleText))
                        index += 1
                        continue
                    }
                }
            }

            // Delimited quote/verse block: ____ ... ____
            if trimmed == "____" {
                index += 1
                var blockLines: [String] = []
                while index < lines.count {
                    let cur = lines[index]
                    if cur.trimmingCharacters(in: .whitespaces) == "____" {
                        index += 1
                        break
                    }
                    blockLines.append(stripTrailingHardBreak(cur))
                    index += 1
                }
                let rawJoined = blockLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let normalized = normalizeInline(rawJoined, footnotes: &footnotes)
                if !normalized.isEmpty {
                    if pendingVerse {
                        nodes.append(AsciiDocNode(id: nextId("v"), kind: .verse(text: normalized, attribution: pendingVerseAttribution)))
                    } else {
                        nodes.append(AsciiDocNode(id: nextId("q"), kind: .quote(text: normalized)))
                    }
                }
                pendingVerse = false
                pendingVerseAttribution = nil
                continue
            }

            // Reset unused pending verse flag
            pendingVerse = false
            pendingVerseAttribution = nil

            // Unordered list item (* item or - item)
            if trimmed.hasPrefix("* ") || trimmed.hasPrefix("- ") {
                let content = normalizeInline(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces), footnotes: &footnotes)
                nodes.append(AsciiDocNode(id: nextId("li"), kind: .listItem(text: content)))
                index += 1
                continue
            }

            // Plain paragraph (Chinese body or standalone paragraph)
            var paraLines: [String] = []
            while index < lines.count {
                let cur = lines[index]
                let pTrim = cur.trimmingCharacters(in: .whitespaces)
                if pTrim.isEmpty || pTrim == "____" || pTrim == "'''"
                    || pTrim.hasPrefix("=") || pTrim.hasPrefix("[")
                    || pTrim.hasPrefix("//") || pTrim.hasPrefix("* ") || pTrim.hasPrefix("- ")
                    || (pTrim.hasPrefix(":") && pTrim.dropFirst().contains(":")) {
                    break
                }
                paraLines.append(stripTrailingHardBreak(pTrim))
                index += 1
            }
            let joined = paraLines.joined(separator: "\n")
            let normalized = normalizeInline(joined, footnotes: &footnotes)
            if !normalized.isEmpty {
                nodes.append(AsciiDocNode(id: nextId("p"), kind: .paragraph(text: normalized)))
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

    private static func stripTrailingHardBreak(_ line: String) -> String {
        if line.hasSuffix(" +") {
            return String(line.dropLast(2))
        }
        return line
    }

    /// Converts AsciiDoc inline syntax (`__italic__`, `footnote:id[text]`, `footnote:id[]`, `footnote:[text]`)
    /// into our unified `InlineMarkupParser` notation (`*italic*`, `[^id]`) while collecting footnote bodies.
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

        // 2. Convert AsciiDoc unconstrained italics __text__ -> *text*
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
