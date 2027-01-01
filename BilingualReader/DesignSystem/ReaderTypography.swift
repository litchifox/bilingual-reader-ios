import UIKit

enum ReaderTypography {
    static func englishLineSpacing(fontSize: CGFloat, multiplier: Double) -> CGFloat {
        max(2, fontSize * CGFloat(multiplier - 1.0) * 0.72)
    }

    static func chineseLineSpacing(fontSize: CGFloat, multiplier: Double) -> CGFloat {
        max(3, fontSize * CGFloat(multiplier - 1.0) * 0.78)
    }
}

@MainActor
extension InlineMarkupParser.StyleConfig {
    static func english(
        settings: ReaderSettings,
        palette: ThemePalette,
        sizeMultiplier: CGFloat = 1.0,
        minSize: CGFloat = 0,
        bold: Bool = false,
        textColor: UIColor? = nil,
        lineSpacingOverride: CGFloat? = nil
    ) -> InlineMarkupParser.StyleConfig {
        let fontSize = max(minSize, settings.englishFontSize * sizeMultiplier)
        let resolvedColor = textColor ?? (settings.readingMode == .en ? palette.textPrimary : palette.textEnglish)
        let lineSpacing = lineSpacingOverride ?? ReaderTypography.englishLineSpacing(
            fontSize: fontSize,
            multiplier: settings.lineSpacingMultiplier
        )
        return InlineMarkupParser.StyleConfig(
            baseFont: settings.fontFamily.englishFont(size: fontSize, italic: false, bold: bold),
            italicFont: settings.fontFamily.englishFont(size: fontSize, italic: true, bold: bold),
            boldFont: settings.fontFamily.englishFont(size: fontSize, italic: false, bold: true),
            boldItalicFont: settings.fontFamily.englishFont(size: fontSize, italic: true, bold: true),
            textColor: resolvedColor,
            accentColor: palette.accent,
            lineSpacing: lineSpacing,
            alignment: .natural
        )
    }

    static func chinese(
        settings: ReaderSettings,
        palette: ThemePalette,
        sizeMultiplier: CGFloat = 1.0,
        minSize: CGFloat = 0,
        bold: Bool = false,
        textColor: UIColor? = nil,
        lineSpacingOverride: CGFloat? = nil
    ) -> InlineMarkupParser.StyleConfig {
        let fontSize = max(minSize, settings.chineseFontSize * sizeMultiplier)
        let resolvedColor = textColor ?? palette.textPrimary
        let lineSpacing = lineSpacingOverride ?? ReaderTypography.chineseLineSpacing(
            fontSize: fontSize,
            multiplier: settings.lineSpacingMultiplier
        )
        return InlineMarkupParser.StyleConfig(
            baseFont: settings.fontFamily.chineseFont(size: fontSize, italic: false, bold: bold),
            italicFont: settings.fontFamily.chineseFont(size: fontSize, italic: true, bold: bold),
            boldFont: settings.fontFamily.chineseFont(size: fontSize, italic: false, bold: true),
            boldItalicFont: settings.fontFamily.chineseFont(size: fontSize, italic: true, bold: true),
            textColor: resolvedColor,
            accentColor: palette.accent,
            lineSpacing: lineSpacing,
            alignment: .natural
        )
    }
}
