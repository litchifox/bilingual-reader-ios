import SwiftUI

struct PDFOutlineSheet: View {
    let entries: [PDFOutlineEntry]
    let onSelectPage: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(entries) { entry in
                Button {
                    onSelectPage(entry.pageIndex)
                    dismiss()
                } label: {
                    HStack {
                        Text(entry.title)
                            .font(entry.depth == 0 ? .subheadline.weight(.semibold) : .subheadline)
                            .padding(.leading, CGFloat(min(entry.depth, 3) * 14))
                        Spacer()
                        Text("P.\(entry.pageIndex + 1)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("PDF 目录")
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

struct PDFSearchSheet: View {
    @Binding var searchQuery: String
    let searchHits: [PDFSearchHit]
    let onSearch: () -> Void
    let onSelectHit: (PDFSearchHit) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索 PDF 文本...", text: $searchQuery)
                        .submitLabel(.search)
                        .onSubmit { onSearch() }
                    if !searchQuery.isEmpty {
                        Button("搜索") { onSearch() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
                .padding(12)

                Divider()

                if searchHits.isEmpty {
                    ContentUnavailableView(
                        searchQuery.isEmpty ? "输入关键词搜索" : "未找到匹配内容",
                        systemImage: "magnifyingglass",
                        description: Text("注意：纯扫描图片 PDF 需包含 OCR 文本层才可全文检索。")
                    )
                } else {
                    List(searchHits) { hit in
                        Button {
                            onSelectHit(hit)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("第 \(hit.pageIndex + 1) 页")
                                    .font(.caption.bold())
                                    .foregroundStyle(Color.accentColor)
                                Text(hit.snippet)
                                    .font(.subheadline)
                                    .lineLimit(2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("PDF 全文搜索")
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
