import CoreGraphics

enum KindleTapZone: Equatable {
    case previousPage
    case center
    case nextPage

    static let edgeFraction: CGFloat = 0.24

    static func classify(x: CGFloat, width: CGFloat) -> KindleTapZone {
        guard width > 0 else { return .center }
        let ratio = x / width
        if ratio <= edgeFraction { return .previousPage }
        if ratio >= 1.0 - edgeFraction { return .nextPage }
        return .center
    }
}
