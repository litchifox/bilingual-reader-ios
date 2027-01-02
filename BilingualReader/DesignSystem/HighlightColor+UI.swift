import SwiftUI
import UIKit

extension HighlightColor {
    var swatchColor: Color {
        switch self {
        case .yellow: return Color(red: 0.96, green: 0.78, blue: 0.18)
        case .green: return Color(red: 0.25, green: 0.74, blue: 0.45)
        case .blue: return Color(red: 0.22, green: 0.56, blue: 0.94)
        case .pink: return Color(red: 0.91, green: 0.40, blue: 0.56)
        }
    }

    func uiBackgroundColor(for theme: ReaderTheme) -> UIColor {
        let alpha: CGFloat = theme == .dark ? 0.34 : 0.30
        switch self {
        case .yellow: return UIColor(red: 0.98, green: 0.80, blue: 0.18, alpha: alpha)
        case .green: return UIColor(red: 0.24, green: 0.76, blue: 0.46, alpha: alpha)
        case .blue: return UIColor(red: 0.22, green: 0.58, blue: 0.96, alpha: alpha)
        case .pink: return UIColor(red: 0.94, green: 0.40, blue: 0.58, alpha: alpha)
        }
    }

    func cssBackgroundColor(for theme: ReaderTheme) -> String {
        let alpha = theme == .dark ? "0.36" : "0.32"
        switch self {
        case .yellow: return "rgba(250, 204, 46, \(alpha))"
        case .green: return "rgba(61, 194, 117, \(alpha))"
        case .blue: return "rgba(56, 148, 245, \(alpha))"
        case .pink: return "rgba(240, 102, 148, \(alpha))"
        }
    }
}
