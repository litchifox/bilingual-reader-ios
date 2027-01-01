import SwiftUI

struct UnifiedReaderBottomBar: View {
    let title: String
    let subtitle: String
    let palette: ThemePalette
    var hasPrevious: Bool = false
    var hasNext: Bool = false
    var onPrevious: (() -> Void)? = nil
    var onNext: (() -> Void)? = nil
    var onTitleTap: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(palette.borderColor)
            HStack(spacing: 12) {
                if let onPrevious {
                    Button(action: onPrevious) {
                        Image(systemName: "chevron.left")
                            .frame(width: 28, height: 28)
                    }
                    .disabled(!hasPrevious)
                    .opacity(hasPrevious ? 1 : 0.35)
                }

                VStack(spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(palette.fgColor)
                    Text(subtitle)
                        .font(.caption2.monospacedDigit())
                        .lineLimit(1)
                        .foregroundStyle(palette.mutedColor)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    onTitleTap?()
                }

                if let onNext {
                    Button(action: onNext) {
                        Image(systemName: "chevron.right")
                            .frame(width: 28, height: 28)
                    }
                    .disabled(!hasNext)
                    .opacity(hasNext ? 1 : 0.35)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }
}
