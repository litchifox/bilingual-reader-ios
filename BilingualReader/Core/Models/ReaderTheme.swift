import Foundation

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
}
