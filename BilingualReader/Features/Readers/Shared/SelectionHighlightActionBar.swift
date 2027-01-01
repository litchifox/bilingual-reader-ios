import SwiftUI

struct SelectionHighlightActionBar: View {
    let quote: String
    let palette: ThemePalette
    let onHighlight: (HighlightColor) -> Void
    let onWriteNote: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(palette.borderColor)
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(HighlightColor.allCases) { color in
                        Button {
                            onHighlight(color)
                        } label: {
                            Circle()
                                .fill(color.swatchColor)
                                .frame(width: 24, height: 24)
                                .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("高亮\(color.label)")
                    }
                }

                Divider().frame(height: 20)

                Button(action: onWriteNote) {
                    Label("写笔记", systemImage: "note.text.badge.plus")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(palette.accentColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(palette.accentColor)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(palette.mutedColor)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial)
        }
    }
}
