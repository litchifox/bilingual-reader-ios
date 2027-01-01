import SwiftUI

struct SpeechToolbarButton: View {
    let speechManager: SpeechPlaybackManager
    let accentColor: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: speechManager.isActive ? (speechManager.isPlaying ? "speaker.wave.2.fill" : "speaker.slash") : "headphones")
                .foregroundStyle(speechManager.isActive ? accentColor : .primary)
        }
        .accessibilityLabel("语音朗读")
    }
}

struct HighlightNoteChip: View {
    let highlight: TextHighlight
    let palette: ThemePalette
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Circle()
                    .fill(highlight.color.swatchColor)
                    .frame(width: 7, height: 7)
                Text(highlight.note.isEmpty ? "划线" : "笔记：\(highlight.note)")
                    .lineLimit(1)
            }
            .font(.caption)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(highlight.color.swatchColor.opacity(0.16), in: Capsule())
            .foregroundStyle(palette.fgColor)
        }
        .buttonStyle(.plain)
    }
}

struct HeadingTOCSheet: View {
    let title: String
    let headings: [(id: String, level: Int, title: String)]
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(headings, id: \.id) { heading in
                Button {
                    onSelect(heading.id)
                    dismiss()
                } label: {
                    Text(heading.title)
                        .font(heading.level <= 2 ? .subheadline.bold() : .subheadline)
                        .padding(.leading, CGFloat(max(0, heading.level - 1) * 12))
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct DocumentLanguageBottomBar: View {
    @Binding var readingMode: ReadingMode
    let badgeText: String
    let palette: ThemePalette
    let onTOCTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Picker("语言", selection: $readingMode) {
                ForEach(ReadingMode.allCases) { mode in
                    Text(mode.shortLabel).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 156)

            Spacer()

            Button(action: onTOCTap) {
                Text(badgeText)
                    .font(.caption2)
                    .foregroundStyle(palette.mutedColor)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
}

struct DocumentSpeechPlayerBar: View {
    let bookId: String
    let bookTitle: String
    let author: String
    @Bindable var speechManager: SpeechPlaybackManager
    let palette: ThemePalette
    let libraryStore: LibraryStore?
    let onSwitchToSystemTTS: () -> Void

    var body: some View {
        SpeechPlayerBar(
            speechManager: speechManager,
            palette: palette,
            bookAudioTracks: libraryStore?.audioTracks(for: bookId) ?? [],
            downloadingTrackId: libraryStore?.downloadingAudioTrackId,
            isTrackCached: { track in libraryStore?.localAudioURL(for: track) != nil },
            onPlayHostedTrack: { track in
                guard let resolved = libraryStore?.resolveAudioPlaybackSource(for: track) else { return }
                speechManager.onChapterFinished = nil
                speechManager.startHostedAudio(
                    bookTitle: bookTitle,
                    chapterTitle: track.title,
                    author: author,
                    track: track,
                    url: resolved.url,
                    headers: resolved.headers,
                    isLocal: resolved.isLocal
                )
            },
            onCacheHostedTrack: { track in
                Task { _ = try? await libraryStore?.cacheAudioTrack(bookId: bookId, trackId: track.id) }
            },
            onSwitchToSystemTTS: onSwitchToSystemTTS
        )
    }
}
