import SwiftUI

struct PDFThemeFilterModifier: ViewModifier {
    let theme: ReaderTheme

    func body(content: Content) -> some View {
        switch theme {
        case .light:
            content
        case .sepia:
            content
                .overlay(Color(red: 0.94, green: 0.87, blue: 0.72).opacity(0.24).allowsHitTesting(false))
        case .dark:
            content
                .colorInvert()
                .opacity(0.90)
        }
    }
}
