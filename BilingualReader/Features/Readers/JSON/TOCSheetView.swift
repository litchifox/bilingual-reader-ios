import SwiftUI

struct TOCSheetView: View {
    let book: StructuredBook
    let currentChapterIndex: Int
    let readingMode: ReadingMode
    let onSelectChapter: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    private struct PartSection: Identifiable {
        let id: String
        let titleEn: String?
        let titleZh: String?
        let entries: [(index: Int, chapter: BookChapter)]
    }

    private var sections: [PartSection] {
        let sorted = book.sortedChapters
        if book.parts.isEmpty {
            return [
                PartSection(
                    id: "all",
                    titleEn: nil,
                    titleZh: nil,
                    entries: sorted.enumerated().map { ($0.offset, $0.element) }
                )
            ]
        }

        var grouped: [PartSection] = []
        var usedIds = Set<String>()

        for part in book.parts {
            let matching = sorted.enumerated().filter { $0.element.partId == part.id }
            if !matching.isEmpty {
                for item in matching { usedIds.insert(item.element.id) }
                grouped.append(
                    PartSection(
                        id: part.id,
                        titleEn: part.en,
                        titleZh: part.zh,
                        entries: matching.map { ($0.offset, $0.element) }
                    )
                )
            }
        }

        let remaining = sorted.enumerated().filter { !usedIds.contains($0.element.id) }
        if !remaining.isEmpty {
            grouped.append(
                PartSection(
                    id: "other",
                    titleEn: "Other",
                    titleZh: "其他",
                    entries: remaining.map { ($0.offset, $0.element) }
                )
            )
        }
        return grouped
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.entries, id: \.chapter.id) { entry in
                            Button {
                                onSelectChapter(entry.index)
                                dismiss()
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        if readingMode != .zh {
                                            Text(entry.chapter.title.en)
                                                .font(.subheadline.weight(entry.index == currentChapterIndex ? .semibold : .regular))
                                                .foregroundStyle(entry.index == currentChapterIndex ? Color.accentColor : .primary)
                                        }
                                        if readingMode != .en {
                                            Text(entry.chapter.title.zh)
                                                .font(readingMode == .zh ? .subheadline.weight(entry.index == currentChapterIndex ? .semibold : .regular) : .footnote)
                                                .foregroundStyle(
                                                    entry.index == currentChapterIndex
                                                    ? Color.accentColor
                                                    : (readingMode == .zh ? .primary : .secondary)
                                                )
                                        }
                                    }
                                    Spacer()
                                    if entry.index == currentChapterIndex {
                                        Image(systemName: "bookmark.fill")
                                            .font(.caption)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        if let zh = section.titleZh, let en = section.titleEn {
                            VStack(alignment: .leading, spacing: 2) {
                                if readingMode != .zh {
                                    Text(en)
                                        .font(.caption.bold())
                                        .textCase(nil)
                                }
                                if readingMode != .en {
                                    Text(zh)
                                        .font(.caption)
                                        .textCase(nil)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("目录（\(book.chapters.count) 章）")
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
