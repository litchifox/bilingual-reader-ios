import CoreGraphics
import Foundation
import Observation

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
}

enum PageTurnStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case paged
    case scroll

    var id: String { rawValue }

    var label: String {
        switch self {
        case .paged: return "左右翻页"
        case .scroll: return "上下滚动"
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
    var pageTurnStyle: PageTurnStyle = .paged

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
