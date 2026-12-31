import Foundation

enum MarkdownNodeKind: Equatable, Sendable {
    case heading(level: Int, text: String)
    case blockquote(text: String)
    case paragraph(text: String)
    case listItem(text: String)
    case horizontalRule
}

struct MarkdownNode: Identifiable, Equatable, Sendable {
    let id: String
    let kind: MarkdownNodeKind
}

struct ParsedMarkdownDocument: Sendable {
    let title: String
    let nodes: [MarkdownNode]
    let headings: [(id: String, level: Int, title: String)]
    let footnotes: [String: String]
}

enum BilingualMarkdownParser {
    static func parse(_ source: String) -> ParsedMarkdownDocument {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var nodes: [MarkdownNode] = []
        var headings: [(id: String, level: Int, title: String)] = []
        var footnotes: [String: String] = [:]
        var docTitle = ""

        var index = 0
        var nodeCounter = 0

        func nextId(_ prefix: String) -> String {
            nodeCounter += 1
            return "\(prefix)-\(nodeCounter)"
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip blank lines
            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Footnote definition: [^id]: text
            if trimmed.hasPrefix("[^"),
               let colonRange = trimmed.range(of: "]:") {
                let idStart = trimmed.index(trimmed.startIndex, offsetBy: 2)
                let fnId = String(trimmed[idStart..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                var body = String(trimmed[colonRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                index += 1
                while index < lines.count {
                    let cont = lines[index]
                    if cont.hasPrefix("  ") || cont.hasPrefix("\t") {
                        body += "\n" + cont.trimmingCharacters(in: .whitespaces)
                        index += 1
                    } else {
                        break
                    }
                }
                if !fnId.isEmpty {
                    footnotes[fnId] = body
                }
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                nodes.append(MarkdownNode(id: nextId("hr"), kind: .horizontalRule))
                index += 1
                continue
            }

            // Heading: #, ##, ###, ####
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }
                let level = hashes.count
                if level >= 1 && level <= 6 {
                    let after = trimmed.dropFirst(level)
                    if after.isEmpty || after.first == " " {
                        let titleText = after.trimmingCharacters(in: .whitespaces)
                        let id = nextId("h\(level)")
                        if docTitle.isEmpty && level == 1 {
                            docTitle = titleText
                        }
                        nodes.append(MarkdownNode(id: id, kind: .heading(level: level, text: titleText)))
                        headings.append((id: id, level: level, title: titleText))
                        index += 1
                        continue
                    }
                }
            }

            // Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let qTrim = lines[index].trimmingCharacters(in: .whitespaces)
                    if qTrim.hasPrefix(">") {
                        var content = String(qTrim.dropFirst())
                        if content.hasPrefix(" ") { content = String(content.dropFirst()) }
                        quoteLines.append(content.trimmingCharacters(in: CharacterSet(charactersIn: " ")))
                        index += 1
                    } else {
                        break
                    }
                }
                let joined = quoteLines.joined(separator: "\n")
                if !joined.isEmpty {
                    nodes.append(MarkdownNode(id: nextId("q"), kind: .blockquote(text: joined)))
                }
                continue
            }

            // Unordered list item (- or *)
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                let itemText = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                nodes.append(MarkdownNode(id: nextId("li"), kind: .listItem(text: itemText)))
                index += 1
                continue
            }

            // Paragraph
            var paraLines: [String] = []
            while index < lines.count {
                let rawLine = lines[index]
                let pTrim = rawLine.trimmingCharacters(in: .whitespaces)
                if pTrim.isEmpty || pTrim.hasPrefix("#") || pTrim.hasPrefix(">")
                    || pTrim.hasPrefix("- ") || pTrim.hasPrefix("* ")
                    || pTrim == "---" || pTrim == "***"
                    || (pTrim.hasPrefix("[^") && pTrim.contains("]:")) {
                    break
                }
                paraLines.append(pTrim)
                index += 1
            }
            let paragraphText = paraLines.joined(separator: "\n")
            if !paragraphText.isEmpty {
                nodes.append(MarkdownNode(id: nextId("p"), kind: .paragraph(text: paragraphText)))
            }
        }

        return ParsedMarkdownDocument(
            title: docTitle,
            nodes: nodes,
            headings: headings,
            footnotes: footnotes
        )
    }
}
