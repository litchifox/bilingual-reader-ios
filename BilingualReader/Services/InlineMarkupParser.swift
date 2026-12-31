import Foundation
import UIKit

enum InlineMarkupParser {
    static let footnoteURLScheme = "bilingual-fn"

    struct StyleConfig {
        let baseFont: UIFont
        let italicFont: UIFont
        let boldFont: UIFont
        let boldItalicFont: UIFont
        let textColor: UIColor
        let accentColor: UIColor
        let lineSpacing: CGFloat
        let alignment: NSTextAlignment
    }

    enum Token: Equatable {
        case text(String)
        case italic(String)
        case bold(String)
        case code(String)
        case footnoteRef(id: String, label: String)
    }

    /// Parses inline `*italic*`, `**bold**`, and `[^fn-id]` tokens in source text.
    static func tokenize(_ input: String) -> [Token] {
        var tokens: [Token] = []
        var buffer = ""
        var index = input.startIndex
        var footnoteCounter = 0

        func flushBuffer() {
            if !buffer.isEmpty {
                tokens.append(.text(buffer))
                buffer = ""
            }
        }

        while index < input.endIndex {
            // Footnote reference: [^id]
            if input[index] == "[",
               let next = input.index(index, offsetBy: 1, limitedBy: input.endIndex),
               next < input.endIndex,
               input[next] == "^" {
                let idStart = input.index(after: next)
                if let close = input[idStart...].firstIndex(of: "]") {
                    let fnId = String(input[idStart..<close]).trimmingCharacters(in: .whitespaces)
                    if !fnId.isEmpty && !fnId.contains("\n") && fnId.count <= 32 {
                        flushBuffer()
                        footnoteCounter += 1
                        let shortNum = extractFootnoteLabel(from: fnId, fallback: footnoteCounter)
                        tokens.append(.footnoteRef(id: fnId, label: shortNum))
                        index = input.index(after: close)
                        continue
                    }
                }
            }

            // Inline code: `code`
            if input[index] == "`" {
                let contentStart = input.index(after: index)
                if contentStart < input.endIndex,
                   let close = input[contentStart...].firstIndex(of: "`") {
                    let content = String(input[contentStart..<close])
                    if !content.isEmpty && !content.contains("\n") {
                        flushBuffer()
                        tokens.append(.code(content))
                        index = input.index(after: close)
                        continue
                    }
                }
            }

            // Bold: **text**
            if input[index] == "*",
               let next = input.index(index, offsetBy: 1, limitedBy: input.endIndex),
               next < input.endIndex,
               input[next] == "*" {
                let contentStart = input.index(after: next)
                if let closeRange = input[contentStart...].range(of: "**") {
                    let content = String(input[contentStart..<closeRange.lowerBound])
                    if !content.isEmpty && !content.contains("\n") {
                        flushBuffer()
                        tokens.append(.bold(content))
                        index = closeRange.upperBound
                        continue
                    }
                }
            }

            // Italic: *text*
            if input[index] == "*" {
                let contentStart = input.index(after: index)
                if contentStart < input.endIndex,
                   input[contentStart] != "*",
                   input[contentStart] != " ",
                   let close = input[contentStart...].firstIndex(of: "*") {
                    let content = String(input[contentStart..<close])
                    if !content.isEmpty && !content.contains("\n") {
                        flushBuffer()
                        tokens.append(.italic(content))
                        index = input.index(after: close)
                        continue
                    }
                }
            }

            buffer.append(input[index])
            index = input.index(after: index)
        }

        flushBuffer()
        return tokens
    }

    static func buildAttributedString(
        from input: String,
        style: StyleConfig,
        defaultItalic: Bool = false
    ) -> NSAttributedString {
        let tokens = tokenize(input)
        let result = NSMutableAttributedString()

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = style.lineSpacing
        paragraphStyle.alignment = style.alignment
        paragraphStyle.lineBreakMode = .byWordWrapping

        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: defaultItalic ? style.italicFont : style.baseFont,
            .foregroundColor: style.textColor,
            .paragraphStyle: paragraphStyle
        ]

        for token in tokens {
            switch token {
            case .text(let str):
                result.append(NSAttributedString(string: str, attributes: baseAttributes))
            case .italic(let str):
                var attrs = baseAttributes
                attrs[.font] = style.italicFont
                result.append(NSAttributedString(string: str, attributes: attrs))
            case .bold(let str):
                var attrs = baseAttributes
                attrs[.font] = defaultItalic ? style.boldItalicFont : style.boldFont
                result.append(NSAttributedString(string: str, attributes: attrs))
            case .code(let str):
                var attrs = baseAttributes
                let codeSize = max(11, style.baseFont.pointSize * 0.88)
                attrs[.font] = UIFont.monospacedSystemFont(ofSize: codeSize, weight: .regular)
                attrs[.backgroundColor] = style.accentColor.withAlphaComponent(0.10)
                result.append(NSAttributedString(string: " \(str) ", attributes: attrs))
            case .footnoteRef(let id, let label):
                let badgeSize = max(10, style.baseFont.pointSize * 0.68)
                let badgeFont = UIFont.systemFont(ofSize: badgeSize, weight: .semibold)
                let url = URL(string: "\(footnoteURLScheme)://\(id.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? id)")
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .foregroundColor: style.accentColor,
                    .baselineOffset: style.baseFont.pointSize * 0.34,
                    .paragraphStyle: paragraphStyle
                ]
                if let url {
                    attrs[.link] = url
                }
                result.append(NSAttributedString(string: " [\(label)]", attributes: attrs))
            }
        }

        return result
    }

    static func extractFootnoteLabel(from fnId: String, fallback: Int) -> String {
        if let lastDash = fnId.lastIndex(of: "-") {
            let suffix = String(fnId[fnId.index(after: lastDash)...])
            if !suffix.isEmpty && suffix.allSatisfy(\.isNumber) {
                return suffix
            }
        }
        return "\(fallback)"
    }
}
