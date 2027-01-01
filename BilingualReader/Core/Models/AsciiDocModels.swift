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
