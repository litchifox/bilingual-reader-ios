import SwiftUI

struct FootnoteSheetView: View {
    let footnote: BookFootnote
    let settings: ReaderSettings
    let onWordTap: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var palette: ThemePalette { settings.palette }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("脚注 [\(footnote.id)]")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(palette.accentColor)
                        Spacer()
                    }

                    if settings.readingMode != .zh && !footnote.en.isEmpty {
                        InteractiveTextView(
                            attributedText: attributedEnglish,
                            highlightColor: palette.highlight,
                            tapLookupEnabled: settings.tapWordLookupEnabled,
                            onWordTap: onWordTap,
                            onFootnoteTap: { _ in }
                        )
                        .padding(12)
                        .background(palette.secondaryBgColor, in: RoundedRectangle(cornerRadius: 10))
                    }

                    if settings.readingMode != .en && !footnote.zh.isEmpty {
                        InteractiveTextView(
                            attributedText: attributedChinese,
                            highlightColor: palette.highlight,
                            tapLookupEnabled: settings.tapWordLookupEnabled,
                            onWordTap: onWordTap,
                            onFootnoteTap: { _ in }
                        )
                    }
                }
                .padding(20)
            }
            .background(palette.bgColor.ignoresSafeArea())
            .navigationTitle("原书脚注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .preferredColorScheme(settings.theme.colorScheme)
        .presentationDetents([.fraction(0.38), .medium])
    }

    private var attributedEnglish: NSAttributedString {
        let size = max(14, settings.englishFontSize * 0.94)
        let style = InlineMarkupParser.StyleConfig(
            baseFont: settings.fontFamily.englishFont(size: size),
            italicFont: settings.fontFamily.englishFont(size: size, italic: true),
            boldFont: settings.fontFamily.englishFont(size: size, bold: true),
            boldItalicFont: settings.fontFamily.englishFont(size: size, italic: true, bold: true),
            textColor: palette.textEnglish,
            accentColor: palette.accent,
            lineSpacing: size * 0.45,
            alignment: .natural
        )
        return InlineMarkupParser.buildAttributedString(from: footnote.en, style: style)
    }

    private var attributedChinese: NSAttributedString {
        let size = max(14, settings.chineseFontSize * 0.94)
        let style = InlineMarkupParser.StyleConfig(
            baseFont: settings.fontFamily.chineseFont(size: size),
            italicFont: settings.fontFamily.chineseFont(size: size, italic: true),
            boldFont: settings.fontFamily.chineseFont(size: size, bold: true),
            boldItalicFont: settings.fontFamily.chineseFont(size: size, italic: true, bold: true),
            textColor: palette.textPrimary,
            accentColor: palette.accent,
            lineSpacing: size * 0.50,
            alignment: .natural
        )
        return InlineMarkupParser.buildAttributedString(from: footnote.zh, style: style)
    }
}
