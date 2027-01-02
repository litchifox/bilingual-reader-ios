import UIKit

extension ReaderFontFamily {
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
