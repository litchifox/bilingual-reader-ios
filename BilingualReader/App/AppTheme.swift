import SwiftUI
import UIKit

enum ReaderTheme: String, CaseIterable, Codable, Identifiable, Sendable {
    case light
    case sepia
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .light: return "白"
        case .sepia: return "纸"
        case .dark: return "暗"
        }
    }

    var fullName: String {
        switch self {
        case .light: return "纯白"
        case .sepia: return "暖纸"
        case .dark: return "深暗"
        }
    }

    var colorScheme: ColorScheme {
        switch self {
        case .light, .sepia: return .light
        case .dark: return .dark
        }
    }

    var palette: ThemePalette {
        switch self {
        case .light:
            return ThemePalette(
                background: UIColor(hex: 0xFFFFFF),
                secondaryBackground: UIColor(hex: 0xF7F8FA),
                textPrimary: UIColor(hex: 0x1C1C1E),
                textEnglish: UIColor(hex: 0x3A3A3C),
                textMuted: UIColor(hex: 0x6E6E73),
                border: UIColor(hex: 0xE5E5EA),
                quoteBar: UIColor(hex: 0x007AFF),
                accent: UIColor(hex: 0x007AFF),
                highlight: UIColor(hex: 0x007AFF, alpha: 0.18),
                codeBackground: UIColor(hex: 0xF2F3F7)
            )
        case .sepia:
            return ThemePalette(
                background: UIColor(hex: 0xF8F1E3),
                secondaryBackground: UIColor(hex: 0xF1E7D3),
                textPrimary: UIColor(hex: 0x2B241A),
                textEnglish: UIColor(hex: 0x4A3F30),
                textMuted: UIColor(hex: 0x7A6B57),
                border: UIColor(hex: 0xE4D8C3),
                quoteBar: UIColor(hex: 0x9C6B30),
                accent: UIColor(hex: 0x8C5A20),
                highlight: UIColor(hex: 0x9C6B30, alpha: 0.22),
                codeBackground: UIColor(hex: 0xEFE4CF)
            )
        case .dark:
            return ThemePalette(
                background: UIColor(hex: 0x121214),
                secondaryBackground: UIColor(hex: 0x1C1C1F),
                textPrimary: UIColor(hex: 0xECECEF),
                textEnglish: UIColor(hex: 0xC2C2C8),
                textMuted: UIColor(hex: 0x8E8E93),
                border: UIColor(hex: 0x2C2C2E),
                quoteBar: UIColor(hex: 0x0A84FF),
                accent: UIColor(hex: 0x0A84FF),
                highlight: UIColor(hex: 0x0A84FF, alpha: 0.28),
                codeBackground: UIColor(hex: 0x1A1A1E)
            )
        }
    }
}

struct ThemePalette: Sendable {
    let background: UIColor
    let secondaryBackground: UIColor
    let textPrimary: UIColor
    let textEnglish: UIColor
    let textMuted: UIColor
    let border: UIColor
    let quoteBar: UIColor
    let accent: UIColor
    let highlight: UIColor
    let codeBackground: UIColor

    var bgColor: Color { Color(uiColor: background) }
    var secondaryBgColor: Color { Color(uiColor: secondaryBackground) }
    var fgColor: Color { Color(uiColor: textPrimary) }
    var enColor: Color { Color(uiColor: textEnglish) }
    var mutedColor: Color { Color(uiColor: textMuted) }
    var borderColor: Color { Color(uiColor: border) }
    var quoteBarColor: Color { Color(uiColor: quoteBar) }
    var accentColor: Color { Color(uiColor: accent) }
    var codeBgColor: Color { Color(uiColor: codeBackground) }

    var cssHexBackground: String { background.hexString }
    var cssHexForeground: String { textPrimary.hexString }
    var cssHexEnglish: String { textEnglish.hexString }
    var cssHexMuted: String { textMuted.hexString }
    var cssHexBorder: String { border.hexString }
    var cssHexAccent: String { accent.hexString }
    var cssHexSecondary: String { secondaryBackground.hexString }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}
