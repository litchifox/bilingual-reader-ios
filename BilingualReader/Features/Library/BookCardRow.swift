import SwiftUI
import UIKit

struct BookCardRow: View {
    let book: LibraryBook
    let coverURL: URL?
    let isOfflineReady: Bool
    let isFormatOffline: (BookFormat) -> Bool
    let progress: ReadingProgress?
    let annotationCount: Int
    let readingSeconds: Int
    let downloadingBookKey: String?
    let onOpenPrimary: () -> Void
    let onOpenFormat: (BookFormat) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onOpenPrimary) {
                HStack(alignment: .top, spacing: 14) {
                    bookCoverThumb

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(book.displayTitle)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(2)

                            if book.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }

                            if !book.category.isEmpty {
                                Text(book.category)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }

                            if book.hasHostedAudio {
                                HStack(spacing: 2) {
                                    Image(systemName: "headphones")
                                    Text("\(book.audioTracks.count)")
                                }
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.purple.opacity(0.14), in: Capsule())
                                .foregroundStyle(.purple)
                            }

                            if book.hasAnyUpdate {
                                Text("更新")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }

                        if !book.displaySubtitle.isEmpty {
                            Text(book.displaySubtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if !book.authorDisplay.isEmpty && book.displaySubtitle != book.authorDisplay {
                            Text(book.authorDisplay)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            HStack(spacing: 3) {
                                Image(systemName: isOfflineReady ? "checkmark.circle.fill" : sourceIcon)
                                    .foregroundStyle(isOfflineReady ? .green : .secondary)
                                Text(isOfflineReady ? "离线可用" : book.source.label)
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                            if let chCount = book.chapterCount {
                                Text("· \(chCount) \(book.primaryFormat == .pdf ? "页" : "章")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            if annotationCount > 0 {
                                Text("· \(annotationCount) 笔记")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            if readingSeconds >= 60 {
                                Text("· \(ReadingStatsStore.formatDuration(readingSeconds))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            if let progress {
                                Text("· \(progress.percentText)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.top, 2)

                        if let progress, progress.overallFraction > 0 {
                            ProgressView(value: progress.overallFraction)
                                .tint(Color.accentColor)
                                .padding(.top, 2)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)

            // Format quick-switch chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(book.availableFormats) { format in
                        let key = "\(book.id)::\(format.rawValue)"
                        let isDownloading = downloadingBookKey == key
                        let isCached = isFormatOffline(format)
                        let isPrimary = format == book.primaryFormat

                        Button {
                            onOpenFormat(format)
                        } label: {
                            HStack(spacing: 4) {
                                if isDownloading {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Image(systemName: isCached ? format.iconName : "icloud.and.arrow.down")
                                        .font(.caption2)
                                }
                                Text(format == .json ? "JSON" : format.label)
                                    .font(.caption.weight(isPrimary ? .semibold : .regular))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                isPrimary ? Color.accentColor.opacity(0.14) : Color(.secondarySystemFill),
                                in: Capsule()
                            )
                            .foregroundStyle(isPrimary ? Color.accentColor : .primary)
                        }
                        .buttonStyle(.plain)
                        .disabled(downloadingBookKey != nil)
                    }
                }
            }
        }
    }

    private var sourceIcon: String {
        switch book.source {
        case .bundled: return "sparkles"
        case .github: return "cloud"
        case .imported: return "folder"
        }
    }

    @ViewBuilder
    private var bookCoverThumb: some View {
        if let coverURL, let uiImage = UIImage(contentsOfFile: coverURL.path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: 54, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
        } else {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        LinearGradient(
                            colors: coverColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 54, height: 74)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.15))
                            .frame(width: 4)
                            .padding(.leading, 4)
                    }
                    .shadow(color: .black.opacity(0.14), radius: 3, y: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(book.primaryFormat.shortBadge)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Text(String(book.displayTitle.prefix(4)))
                        .font(.system(size: 10, weight: .bold, design: .serif))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                .padding(.leading, 10)
                .padding(.trailing, 5)
                .padding(.vertical, 6)
                .frame(width: 54, height: 74, alignment: .topLeading)
            }
        }
    }

    private var coverColors: [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.16, green: 0.34, blue: 0.56), Color(red: 0.10, green: 0.21, blue: 0.38)], // Navy
            [Color(red: 0.18, green: 0.43, blue: 0.40), Color(red: 0.10, green: 0.26, blue: 0.26)], // Forest Teal
            [Color(red: 0.52, green: 0.24, blue: 0.24), Color(red: 0.33, green: 0.14, blue: 0.16)], // Burgundy
            [Color(red: 0.48, green: 0.34, blue: 0.20), Color(red: 0.30, green: 0.20, blue: 0.12)], // Leather Amber
            [Color(red: 0.30, green: 0.26, blue: 0.50), Color(red: 0.18, green: 0.16, blue: 0.34)]  // Slate Indigo
        ]
        let hash = abs(book.slug.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        return palettes[hash % palettes.count]
    }
}
