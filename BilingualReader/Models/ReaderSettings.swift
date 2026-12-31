import Foundation
import Observation
import UIKit

enum ReadingMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case bilingual
    case en
    case zh

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .bilingual: return "双语"
        case .en: return "纯英"
        case .zh: return "纯中"
        }
    }

    var htmlModeArgument: String { rawValue }
}

enum ReaderFontFamily: String, CaseIterable, Codable, Identifiable, Sendable {
    case classicSerif
    case modernSans
    case literaryMixed
    case rounded

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .classicSerif: return "经典衬线"
        case .modernSans: return "现代黑体"
        case .literaryMixed: return "英衬中黑"
        case .rounded: return "护眼圆体"
        }
    }

    func englishFont(size: CGFloat, italic: Bool = false, bold: Bool = false) -> UIFont {
        let base: UIFont
        switch self {
        case .classicSerif, .literaryMixed:
            if bold && italic, let f = UIFont(name: "Georgia-BoldItalic", size: size) {
                return f
            } else if bold, let f = UIFont(name: "Georgia-Bold", size: size) {
                return f
            } else if italic, let f = UIFont(name: "Georgia-Italic", size: size) {
                return f
            } else if let f = UIFont(name: "Georgia", size: size) {
                return f
            }
            base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        case .modernSans:
            base = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        case .rounded:
            let sys = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            if let desc = sys.fontDescriptor.withDesign(.rounded) {
                base = UIFont(descriptor: desc, size: size)
            } else {
                base = sys
            }
        }
        return applyingTraits(to: base, italic: italic, bold: bold)
    }

    func chineseFont(size: CGFloat, italic: Bool = false, bold: Bool = false) -> UIFont {
        let base: UIFont
        switch self {
        case .classicSerif:
            let name = bold ? "Songti SC Bold" : "STSongti-SC-Regular"
            if let f = UIFont(name: name, size: size) ?? UIFont(name: "Songti SC", size: size) {
                base = f
            } else {
                base = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            }
        case .modernSans, .literaryMixed:
            let name = bold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
            base = UIFont(name: name, size: size) ?? UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        case .rounded:
            let sys = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            if let desc = sys.fontDescriptor.withDesign(.rounded) {
                base = UIFont(descriptor: desc, size: size)
            } else {
                base = sys
            }
        }
        return applyingTraits(to: base, italic: italic, bold: bold)
    }

    var cssFontStack: String {
        switch self {
        case .classicSerif:
            return #"Georgia, "Songti SC", "STSong", serif"#
        case .modernSans:
            return #"-apple-system, "PingFang SC", "Helvetica Neue", sans-serif"#
        case .literaryMixed:
            return #"Georgia, -apple-system, "PingFang SC", serif"#
        case .rounded:
            return #"ui-rounded, -apple-system, "PingFang SC", sans-serif"#
        }
    }

    private func applyingTraits(to font: UIFont, italic: Bool, bold: Bool) -> UIFont {
        var traits = font.fontDescriptor.symbolicTraits
        if italic { traits.insert(.traitItalic) }
        if bold { traits.insert(.traitBold) }
        if let desc = font.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: desc, size: font.pointSize)
        }
        if italic {
            let matrix = CGAffineTransform(a: 1, b: 0, c: 0.18, d: 1, tx: 0, ty: 0)
            let obliqueDesc = font.fontDescriptor.withMatrix(matrix)
            return UIFont(descriptor: obliqueDesc, size: font.pointSize)
        }
        return font
    }
}

enum PageTurnStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case scroll
    case paged

    var id: String { rawValue }

    var label: String {
        switch self {
        case .scroll: return "上下滚动"
        case .paged: return "左右翻页"
        }
    }
}

struct ReaderSettingsSnapshot: Codable, Equatable, Sendable {
    var readingMode: ReadingMode = .bilingual
    var theme: ReaderTheme = .sepia
    var fontFamily: ReaderFontFamily = .literaryMixed
    var baseFontSize: Double = 17.5
    var enToZhScale: Double = 0.96
    var lineSpacingMultiplier: Double = 1.68
    var tapWordLookupEnabled: Bool = true
    var paragraphSpacing: Double = 20.0
    var autoResumeOnLaunch: Bool = true
    var pageTurnStyle: PageTurnStyle = .scroll

    enum CodingKeys: String, CodingKey {
        case readingMode, theme, fontFamily, baseFontSize, enToZhScale
        case lineSpacingMultiplier, tapWordLookupEnabled, paragraphSpacing, autoResumeOnLaunch
        case pageTurnStyle
    }

    init() {}

    init(
        readingMode: ReadingMode,
        theme: ReaderTheme,
        fontFamily: ReaderFontFamily,
        baseFontSize: Double,
        enToZhScale: Double,
        lineSpacingMultiplier: Double,
        tapWordLookupEnabled: Bool,
        paragraphSpacing: Double,
        autoResumeOnLaunch: Bool,
        pageTurnStyle: PageTurnStyle
    ) {
        self.readingMode = readingMode
        self.theme = theme
        self.fontFamily = fontFamily
        self.baseFontSize = baseFontSize
        self.enToZhScale = enToZhScale
        self.lineSpacingMultiplier = lineSpacingMultiplier
        self.tapWordLookupEnabled = tapWordLookupEnabled
        self.paragraphSpacing = paragraphSpacing
        self.autoResumeOnLaunch = autoResumeOnLaunch
        self.pageTurnStyle = pageTurnStyle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = ReaderSettingsSnapshot()
        readingMode = try c.decodeIfPresent(ReadingMode.self, forKey: .readingMode) ?? def.readingMode
        theme = try c.decodeIfPresent(ReaderTheme.self, forKey: .theme) ?? def.theme
        fontFamily = try c.decodeIfPresent(ReaderFontFamily.self, forKey: .fontFamily) ?? def.fontFamily
        baseFontSize = try c.decodeIfPresent(Double.self, forKey: .baseFontSize) ?? def.baseFontSize
        enToZhScale = try c.decodeIfPresent(Double.self, forKey: .enToZhScale) ?? def.enToZhScale
        lineSpacingMultiplier = try c.decodeIfPresent(Double.self, forKey: .lineSpacingMultiplier) ?? def.lineSpacingMultiplier
        tapWordLookupEnabled = try c.decodeIfPresent(Bool.self, forKey: .tapWordLookupEnabled) ?? def.tapWordLookupEnabled
        paragraphSpacing = try c.decodeIfPresent(Double.self, forKey: .paragraphSpacing) ?? def.paragraphSpacing
        autoResumeOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoResumeOnLaunch) ?? def.autoResumeOnLaunch
        pageTurnStyle = try c.decodeIfPresent(PageTurnStyle.self, forKey: .pageTurnStyle) ?? def.pageTurnStyle
    }
}

@MainActor
@Observable
final class ReaderSettings {
    private static let storageKey = "com.litchifox.bilingualreader.settings.v1"
    private let defaults: UserDefaults

    var readingMode: ReadingMode { didSet { persist() } }
    var theme: ReaderTheme { didSet { persist() } }
    var fontFamily: ReaderFontFamily { didSet { persist() } }
    var baseFontSize: Double { didSet { persist() } }
    var enToZhScale: Double { didSet { persist() } }
    var lineSpacingMultiplier: Double { didSet { persist() } }
    var tapWordLookupEnabled: Bool { didSet { persist() } }
    var paragraphSpacing: Double { didSet { persist() } }
    var autoResumeOnLaunch: Bool { didSet { persist() } }
    var pageTurnStyle: PageTurnStyle { didSet { persist() } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let snapshot: ReaderSettingsSnapshot
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(ReaderSettingsSnapshot.self, from: data) {
            snapshot = decoded
        } else {
            snapshot = ReaderSettingsSnapshot()
        }
        self.readingMode = snapshot.readingMode
        self.theme = snapshot.theme
        self.fontFamily = snapshot.fontFamily
        self.baseFontSize = snapshot.baseFontSize
        self.enToZhScale = snapshot.enToZhScale
        self.lineSpacingMultiplier = snapshot.lineSpacingMultiplier
        self.tapWordLookupEnabled = snapshot.tapWordLookupEnabled
        self.paragraphSpacing = snapshot.paragraphSpacing
        self.autoResumeOnLaunch = snapshot.autoResumeOnLaunch
        self.pageTurnStyle = snapshot.pageTurnStyle
    }

    var chineseFontSize: CGFloat {
        CGFloat(baseFontSize)
    }

    var englishFontSize: CGFloat {
        CGFloat(baseFontSize * enToZhScale)
    }

    var palette: ThemePalette {
        theme.palette
    }

    func exportSnapshot() -> ReaderSettingsSnapshot {
        ReaderSettingsSnapshot(
            readingMode: readingMode,
            theme: theme,
            fontFamily: fontFamily,
            baseFontSize: baseFontSize,
            enToZhScale: enToZhScale,
            lineSpacingMultiplier: lineSpacingMultiplier,
            tapWordLookupEnabled: tapWordLookupEnabled,
            paragraphSpacing: paragraphSpacing,
            autoResumeOnLaunch: autoResumeOnLaunch,
            pageTurnStyle: pageTurnStyle
        )
    }

    func applySnapshot(_ snapshot: ReaderSettingsSnapshot) {
        readingMode = snapshot.readingMode
        theme = snapshot.theme
        fontFamily = snapshot.fontFamily
        baseFontSize = snapshot.baseFontSize
        enToZhScale = snapshot.enToZhScale
        lineSpacingMultiplier = snapshot.lineSpacingMultiplier
        tapWordLookupEnabled = snapshot.tapWordLookupEnabled
        paragraphSpacing = snapshot.paragraphSpacing
        autoResumeOnLaunch = snapshot.autoResumeOnLaunch
        pageTurnStyle = snapshot.pageTurnStyle
    }

    func resetDefaults() {
        let def = ReaderSettingsSnapshot()
        readingMode = def.readingMode
        theme = def.theme
        fontFamily = def.fontFamily
        baseFontSize = def.baseFontSize
        enToZhScale = def.enToZhScale
        lineSpacingMultiplier = def.lineSpacingMultiplier
        tapWordLookupEnabled = def.tapWordLookupEnabled
        paragraphSpacing = def.paragraphSpacing
        autoResumeOnLaunch = def.autoResumeOnLaunch
        pageTurnStyle = def.pageTurnStyle
    }

    private func persist() {
        let snapshot = ReaderSettingsSnapshot(
            readingMode: readingMode,
            theme: theme,
            fontFamily: fontFamily,
            baseFontSize: baseFontSize,
            enToZhScale: enToZhScale,
            lineSpacingMultiplier: lineSpacingMultiplier,
            tapWordLookupEnabled: tapWordLookupEnabled,
            paragraphSpacing: paragraphSpacing,
            autoResumeOnLaunch: autoResumeOnLaunch,
            pageTurnStyle: pageTurnStyle
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
