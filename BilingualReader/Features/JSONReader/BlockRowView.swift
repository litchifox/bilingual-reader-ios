import SwiftUI

struct BlockRowView: View {
    let block: BookBlock
    let settings: ReaderSettings
    let onWordTap: (String) -> Void
    let onFootnoteTap: (String) -> Void
    let onBackgroundTap: () -> Void

    private var palette: ThemePalette { settings.palette }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch block.type {
            case .heading:
                headingView
            case .verse:
                verseView
            case .divider:
                Divider()
                    .overlay(palette.borderColor)
                    .padding(.vertical, 8)
            default:
                paragraphView
            }

            if !block.footnotes.isEmpty {
                footnoteBadges
            }
        }
        .padding(.bottom, block.type == .heading ? 6 : settings.paragraphSpacing)
    }

    @ViewBuilder
    private var headingView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if settings.readingMode != .zh && !block.en.isEmpty {
                InteractiveTextView(
                    attributedText: makeEnglishAttributed(
                        text: block.en,
                        sizeMultiplier: 1.18,
                        bold: true,
                        defaultItalic: false,
                        textColor: palette.textPrimary
                    ),
                    highlightColor: palette.highlight,
                    tapLookupEnabled: settings.tapWordLookupEnabled,
                    onWordTap: onWordTap,
                    onFootnoteTap: onFootnoteTap,
                    onBackgroundTap: onBackgroundTap
                )
            }
            if settings.readingMode != .en && !block.zh.isEmpty {
                InteractiveTextView(
                    attributedText: makeChineseAttributed(
                        text: block.zh,
                        sizeMultiplier: 1.12,
                        bold: true,
                        textColor: settings.readingMode == .bilingual ? palette.textMuted : palette.textPrimary
                    ),
                    highlightColor: palette.highlight,
                    tapLookupEnabled: settings.tapWordLookupEnabled,
                    onWordTap: onWordTap,
                    onFootnoteTap: onFootnoteTap,
                    onBackgroundTap: onBackgroundTap
                )
            }
        }
        .padding(.top, 10)
    }

    @ViewBuilder
    private var verseView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.readingMode != .zh && !block.en.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    InteractiveTextView(
                        attributedText: makeEnglishAttributed(
                            text: block.en,
                            sizeMultiplier: 0.96,
                            bold: false,
                            defaultItalic: true,
                            textColor: settings.readingMode == .en ? palette.textPrimary : palette.textEnglish
                        ),
                        highlightColor: palette.highlight,
                        tapLookupEnabled: settings.tapWordLookupEnabled,
                        onWordTap: onWordTap,
                        onFootnoteTap: onFootnoteTap,
                        onBackgroundTap: onBackgroundTap
                    )
                    if let attr = block.attribution, !attr.en.isEmpty {
                        Text("— \(attr.en)")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.mutedColor)
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.secondaryBgColor)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(palette.quoteBarColor)
                        .frame(width: 3)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if settings.readingMode != .en && !block.zh.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    InteractiveTextView(
                        attributedText: makeChineseAttributed(
                            text: block.zh,
                            sizeMultiplier: 0.98,
                            bold: false,
                            textColor: palette.textPrimary
                        ),
                        highlightColor: palette.highlight,
                        tapLookupEnabled: settings.tapWordLookupEnabled,
                        onWordTap: onWordTap,
                        onFootnoteTap: onFootnoteTap,
                        onBackgroundTap: onBackgroundTap
                    )
                    if let attr = block.attribution, !attr.zh.isEmpty {
                        Text("—— \(attr.zh)")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.mutedColor)
                    }
                }
                .padding(.leading, 12)
            }
        }
    }

    @ViewBuilder
    private var paragraphView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.readingMode != .zh && !block.en.isEmpty {
                let enText = InteractiveTextView(
                    attributedText: makeEnglishAttributed(
                        text: block.en,
                        sizeMultiplier: 1.0,
                        bold: false,
                        defaultItalic: false,
                        textColor: settings.readingMode == .en ? palette.textPrimary : palette.textEnglish
                    ),
                    highlightColor: palette.highlight,
                    tapLookupEnabled: settings.tapWordLookupEnabled,
                    onWordTap: onWordTap,
                    onFootnoteTap: onFootnoteTap,
                    onBackgroundTap: onBackgroundTap
                )

                if settings.readingMode == .bilingual {
                    enText
                        .padding(.vertical, 10)
                        .padding(.horizontal, 13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.secondaryBgColor)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(palette.quoteBarColor)
                                .frame(width: 3)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    enText
                }
            }

            if settings.readingMode != .en && !block.zh.isEmpty {
                InteractiveTextView(
                    attributedText: makeChineseAttributed(
                        text: block.zh,
                        sizeMultiplier: 1.0,
                        bold: false,
                        textColor: palette.textPrimary
                    ),
                    highlightColor: palette.highlight,
                    tapLookupEnabled: settings.tapWordLookupEnabled,
                    onWordTap: onWordTap,
                    onFootnoteTap: onFootnoteTap,
                    onBackgroundTap: onBackgroundTap
                )
            }
        }
    }

    private var footnoteBadges: some View {
        HStack(spacing: 8) {
            ForEach(block.footnotes, id: \.self) { fnId in
                Button {
                    onFootnoteTap(fnId)
                } label: {
                    Label("注 \(InlineMarkupParser.extractFootnoteLabel(from: fnId, fallback: 1))", systemImage: "text.quote")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(palette.accentColor.opacity(0.12), in: Capsule())
                        .foregroundStyle(palette.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 2)
    }

    private func makeEnglishAttributed(
        text: String,
        sizeMultiplier: CGFloat,
        bold: Bool,
        defaultItalic: Bool,
        textColor: UIColor
    ) -> NSAttributedString {
        let fontSize = settings.englishFontSize * sizeMultiplier
        let lineSpacing = max(2, fontSize * CGFloat(settings.lineSpacingMultiplier - 1.0) * 0.72)
        let style = InlineMarkupParser.StyleConfig(
            baseFont: settings.fontFamily.englishFont(size: fontSize, italic: false, bold: bold),
            italicFont: settings.fontFamily.englishFont(size: fontSize, italic: true, bold: bold),
            boldFont: settings.fontFamily.englishFont(size: fontSize, italic: false, bold: true),
            boldItalicFont: settings.fontFamily.englishFont(size: fontSize, italic: true, bold: true),
            textColor: textColor,
            accentColor: palette.accent,
            lineSpacing: lineSpacing,
            alignment: .natural
        )
        return InlineMarkupParser.buildAttributedString(from: text, style: style, defaultItalic: defaultItalic)
    }

    private func makeChineseAttributed(
        text: String,
        sizeMultiplier: CGFloat,
        bold: Bool,
        textColor: UIColor
    ) -> NSAttributedString {
        let fontSize = settings.chineseFontSize * sizeMultiplier
        let lineSpacing = max(3, fontSize * CGFloat(settings.lineSpacingMultiplier - 1.0) * 0.78)
        let style = InlineMarkupParser.StyleConfig(
            baseFont: settings.fontFamily.chineseFont(size: fontSize, italic: false, bold: bold),
            italicFont: settings.fontFamily.chineseFont(size: fontSize, italic: true, bold: bold),
            boldFont: settings.fontFamily.chineseFont(size: fontSize, italic: false, bold: true),
            boldItalicFont: settings.fontFamily.chineseFont(size: fontSize, italic: true, bold: true),
            textColor: textColor,
            accentColor: palette.accent,
            lineSpacing: lineSpacing,
            alignment: .natural
        )
        return InlineMarkupParser.buildAttributedString(from: text, style: style)
    }
}
