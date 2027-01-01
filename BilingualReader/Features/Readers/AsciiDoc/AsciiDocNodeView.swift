import SwiftUI
import UIKit

struct AsciiDocNodeView: View {
    let node: AsciiDocNode
    let bookId: String
    let settings: ReaderSettings
    let palette: ThemePalette
    let annotationStore: AnnotationStore
    let onWordTap: (String) -> Void
    let onFootnoteTap: (String) -> Void
    let onBackgroundTap: () -> Void
    let onCreateHighlight: (String, String, NSRange, String, HighlightColor) -> Void
    let onCreateNote: (String, String, NSRange, String) -> Void

    var body: some View {
        switch node.kind {
        case .heading(let level, let text):
            let multiplier: CGFloat = level == 1 ? 1.42 : (level == 2 ? 1.24 : 1.12)
            Text(text)
                .font(.system(size: settings.chineseFontSize * multiplier, weight: .bold))
                .foregroundStyle(palette.fgColor)
                .padding(.top, level <= 2 ? 14 : 8)

        case .horizontalRule:
            Divider().overlay(palette.borderColor).padding(.vertical, 6)

        case .quote(let text):
            englishBox(text: text, defaultItalic: false, attribution: nil)

        case .verse(let text, let attribution):
            englishBox(text: text, defaultItalic: true, attribution: attribution)

        case .listItem(let text, let indent):
            HStack(alignment: .top, spacing: 8) {
                Text(indent == 0 ? "•" : "◦")
                    .font(.body.bold())
                    .foregroundStyle(palette.accentColor)
                renderedInlineChinese(text: text, sizeScale: 0.95)
            }
            .padding(.leading, CGFloat(min(indent, 3) * 16))

        case .orderedListItem(let marker, let text, let indent):
            HStack(alignment: .top, spacing: 8) {
                Text(marker)
                    .font(.system(size: settings.chineseFontSize * 0.92, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.accentColor)
                    .frame(minWidth: 22, alignment: .trailing)
                renderedInlineChinese(text: text, sizeScale: 0.95)
            }
            .padding(.leading, CGFloat(min(indent, 3) * 16))

        case .codeBlock(let language, let title, let code):
            codeBlockView(language: language, title: title, code: code)

        case .table(let headers, let rows, let title):
            tableView(headers: headers, rows: rows, title: title)

        case .admonition(let kind, let title, let text):
            admonitionView(kind: kind, title: title, text: text)

        case .image(let path, let alt):
            HStack(spacing: 10) {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(palette.mutedColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(alt.isEmpty ? "插图" : alt)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.fgColor)
                    Text(path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(palette.mutedColor)
                        .lineLimit(1)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.secondaryBgColor, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.borderColor, lineWidth: 1))

        case .paragraph(let text):
            renderedInlineChinese(text: text, sizeScale: 1.0)
        }
    }

    private func renderedInlineChinese(text: String, sizeScale: CGFloat) -> some View {
        let style = InlineMarkupParser.StyleConfig.chinese(
            settings: settings,
            palette: palette,
            sizeMultiplier: sizeScale
        )
        let attr = InlineMarkupParser.buildAttributedString(from: text, style: style)
        return InteractiveTextView(
            attributedText: attr,
            highlightColor: palette.highlight,
            tapLookupEnabled: settings.tapWordLookupEnabled,
            theme: settings.theme,
            highlights: annotationStore.highlights(for: bookId, blockId: node.id, language: "zh", format: .asciidoc),
            onWordTap: onWordTap,
            onFootnoteTap: onFootnoteTap,
            onBackgroundTap: onBackgroundTap,
            onCreateHighlight: { range, quote, color in
                onCreateHighlight(node.id, "zh", range, quote, color)
            },
            onCreateNote: { range, quote in
                onCreateNote(node.id, "zh", range, quote)
            }
        )
    }

    private func englishBox(text: String, defaultItalic: Bool, attribution: String?) -> some View {
        let style = InlineMarkupParser.StyleConfig.english(settings: settings, palette: palette)
        let attr = InlineMarkupParser.buildAttributedString(from: text, style: style, defaultItalic: defaultItalic)

        return VStack(alignment: .leading, spacing: 6) {
            InteractiveTextView(
                attributedText: attr,
                highlightColor: palette.highlight,
                tapLookupEnabled: settings.tapWordLookupEnabled,
                theme: settings.theme,
                highlights: annotationStore.highlights(for: bookId, blockId: node.id, language: "en", format: .asciidoc),
                onWordTap: onWordTap,
                onFootnoteTap: onFootnoteTap,
                onBackgroundTap: onBackgroundTap,
                onCreateHighlight: { range, quote, color in
                    onCreateHighlight(node.id, "en", range, quote, color)
                },
                onCreateNote: { range, quote in
                    onCreateNote(node.id, "en", range, quote)
                }
            )
            if let attribution, !attribution.isEmpty {
                Text("— \(attribution)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.mutedColor)
            }
        }
        .padding(.vertical, settings.readingMode == .bilingual || defaultItalic ? 10 : 0)
        .padding(.horizontal, settings.readingMode == .bilingual || defaultItalic ? 13 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(settings.readingMode == .bilingual || defaultItalic ? palette.secondaryBgColor : .clear)
        .overlay(alignment: .leading) {
            if settings.readingMode == .bilingual || defaultItalic {
                Rectangle().fill(palette.quoteBarColor).frame(width: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func codeBlockView(language: String?, title: String?, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title ?? (language?.uppercased() ?? "CODE"))
                    .font(.caption.weight(.semibold).monospaced())
                    .foregroundStyle(palette.mutedColor)
                    .lineLimit(1)
                Spacer()
                if let language, title != nil {
                    Text(language.uppercased())
                        .font(.caption2.monospaced())
                        .foregroundStyle(palette.mutedColor)
                }
                Button {
                    UIPasteboard.general.string = code
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(palette.accentColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.borderColor.opacity(0.45))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: max(12, settings.baseFontSize - 3.5), design: .monospaced))
                    .foregroundStyle(palette.fgColor)
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(palette.codeBgColor)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.borderColor, lineWidth: 1))
    }

    private func tableView(headers: [String], rows: [[String]], title: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.caption.bold())
                    .foregroundStyle(palette.mutedColor)
            }
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    if !headers.isEmpty {
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(headers.enumerated()), id: \.offset) { _, cell in
                                Text(cell)
                                    .font(.system(size: max(13, settings.chineseFontSize * 0.85), weight: .semibold))
                                    .foregroundStyle(palette.fgColor)
                                    .frame(width: 170, alignment: .leading)
                                    .padding(8)
                            }
                        }
                        .background(palette.secondaryBgColor)
                        Divider().overlay(palette.borderColor)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell)
                                    .font(.system(size: max(13, settings.chineseFontSize * 0.84)))
                                    .foregroundStyle(palette.fgColor)
                                    .frame(width: 170, alignment: .leading)
                                    .padding(8)
                            }
                        }
                        .background(rowIdx.isMultiple(of: 2) ? Color.clear : palette.secondaryBgColor.opacity(0.45))
                        if rowIdx + 1 < rows.count {
                            Divider().overlay(palette.borderColor.opacity(0.6))
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.borderColor, lineWidth: 1))
        }
    }

    private func admonitionView(kind: String, title: String?, text: String) -> some View {
        let color = admonitionColor(for: kind)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: admonitionIcon(for: kind))
                    .font(.caption.bold())
                    .foregroundStyle(color)
                Text(title?.isEmpty == false ? "\(kind) · \(title!)" : kind)
                    .font(.caption.bold())
                    .foregroundStyle(color)
            }
            renderedInlineChinese(text: text, sizeScale: 0.94)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.09))
        .overlay(alignment: .leading) {
            Rectangle().fill(color).frame(width: 3.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func admonitionIcon(for kind: String) -> String {
        switch kind.uppercased() {
        case "TIP": return "lightbulb.fill"
        case "WARNING", "CAUTION": return "exclamationmark.triangle.fill"
        case "IMPORTANT": return "exclamationmark.circle.fill"
        default: return "info.circle.fill"
        }
    }

    private func admonitionColor(for kind: String) -> Color {
        switch kind.uppercased() {
        case "TIP": return .green
        case "WARNING", "CAUTION": return .orange
        case "IMPORTANT": return .red
        default: return palette.accentColor
        }
    }
}
