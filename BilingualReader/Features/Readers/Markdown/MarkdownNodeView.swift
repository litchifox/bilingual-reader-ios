import SwiftUI

struct MarkdownNodeView: View {
    let node: MarkdownNode
    let settings: ReaderSettings
    let palette: ThemePalette
    let onWordTap: (String) -> Void
    let onFootnoteTap: (String) -> Void
    let onBackgroundTap: () -> Void

    var body: some View {
        switch node.kind {
        case .heading(let level, let text):
            let multiplier: CGFloat = level == 1 ? 1.45 : (level == 2 ? 1.28 : 1.12)
            Text(text)
                .font(.system(size: settings.chineseFontSize * multiplier, weight: .bold))
                .foregroundStyle(palette.fgColor)
                .padding(.top, level <= 2 ? 14 : 8)

        case .horizontalRule:
            Divider()
                .overlay(palette.borderColor)
                .padding(.vertical, 6)

        case .blockquote(let text):
            let style = InlineMarkupParser.StyleConfig.english(settings: settings, palette: palette)
            let attr = InlineMarkupParser.buildAttributedString(from: text, style: style)
            InteractiveTextView(
                attributedText: attr,
                highlightColor: palette.highlight,
                tapLookupEnabled: settings.tapWordLookupEnabled,
                onWordTap: onWordTap,
                onFootnoteTap: onFootnoteTap,
                onBackgroundTap: onBackgroundTap
            )
            .padding(.vertical, settings.readingMode == .bilingual ? 10 : 0)
            .padding(.horizontal, settings.readingMode == .bilingual ? 13 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(settings.readingMode == .bilingual ? palette.secondaryBgColor : .clear)
            .overlay(alignment: .leading) {
                if settings.readingMode == .bilingual {
                    Rectangle().fill(palette.quoteBarColor).frame(width: 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

        case .listItem(let text):
            HStack(alignment: .top, spacing: 8) {
                Text("•")
                    .font(.body.bold())
                    .foregroundStyle(palette.accentColor)
                Text(text)
                    .font(.system(size: settings.chineseFontSize * 0.94))
                    .foregroundStyle(palette.fgColor)
            }

        case .paragraph(let text):
            let style = InlineMarkupParser.StyleConfig.chinese(settings: settings, palette: palette)
            let attr = InlineMarkupParser.buildAttributedString(from: text, style: style)
            InteractiveTextView(
                attributedText: attr,
                highlightColor: palette.highlight,
                tapLookupEnabled: settings.tapWordLookupEnabled,
                onWordTap: onWordTap,
                onFootnoteTap: onFootnoteTap,
                onBackgroundTap: onBackgroundTap
            )
        }
    }
}
