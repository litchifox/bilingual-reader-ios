import SwiftUI

struct BookSearchSheet: View {
    let book: StructuredBook
    let onSelectHit: (BookSearchHit) -> Void

    @State private var query: String = ""
    @State private var hits: [BookSearchHit] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索中英文正文关键词...", text: $query)
                        .textFieldStyle(.plain)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button {
                            query = ""
                            hits = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if isSearching {
                    ProgressView("搜索中...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView(
                        "全文检索",
                        systemImage: "magnifyingglass",
                        description: Text("同时支持英文单词、短语与中文关键词搜索，点击结果直达对应段落。")
                    )
                } else if hits.isEmpty {
                    ContentUnavailableView(
                        "未找到匹配内容",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("尝试更换其他中英文关键词。")
                    )
                } else {
                    List {
                        Section("共找到 \(hits.count) 处匹配") {
                            ForEach(hits) { hit in
                                Button {
                                    onSelectHit(hit)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(hit.chapterTitle)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(Color.accentColor)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(hit.language == "en" ? "EN" : "中")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color(.secondarySystemFill), in: Capsule())
                                        }
                                        highlightedSnippet(hit)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(3)
                                    }
                                    .padding(.vertical, 2)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle("全书搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: query) { _, newValue in
                scheduleSearch(newValue)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func scheduleSearch(_ text: String) {
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hits = []
            isSearching = false
            return
        }
        isSearching = true
        let targetBook = book
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let results = await Task.detached(priority: .userInitiated) {
                BookSearchEngine.search(in: targetBook, query: trimmed)
            }.value
            guard !Task.isCancelled else { return }
            hits = results
            isSearching = false
        }
    }

    private func highlightedSnippet(_ hit: BookSearchHit) -> Text {
        var attributed = AttributedString(hit.snippet)
        if let range = hit.matchRangeInSnippet,
           let lower = AttributedString.Index(range.lowerBound, within: attributed),
           let upper = AttributedString.Index(range.upperBound, within: attributed) {
            attributed[lower..<upper].foregroundColor = .accentColor
            attributed[lower..<upper].backgroundColor = Color.accentColor.opacity(0.16)
            attributed[lower..<upper].font = .subheadline.bold()
        }
        return Text(attributed)
    }
}
