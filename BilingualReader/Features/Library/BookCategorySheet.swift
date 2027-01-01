import SwiftUI

struct BookCategorySheet: View {
    let bookTitle: String
    @State private var category: String
    let existingCategories: [String]
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private let presets = ["哲学", "文学", "历史", "心理学", "技术文档", "经济"]

    init(bookTitle: String, currentCategory: String, existingCategories: [String], onSave: @escaping (String) -> Void) {
        self.bookTitle = bookTitle
        self._category = State(initialValue: currentCategory)
        self.existingCategories = existingCategories
        self.onSave = onSave
    }

    private var quickOptions: [String] {
        Array(Set(presets + existingCategories)).sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("自定义分类") {
                    TextField("输入分类名称（留空则清除分类）", text: $category)
                }

                Section("快捷分类") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickOptions, id: \.self) { opt in
                                Button {
                                    category = opt
                                } label: {
                                    Text(opt)
                                        .font(.caption.weight(category == opt ? .semibold : .regular))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            category == opt ? Color.accentColor : Color(.secondarySystemFill),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(category == opt ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("分类 · \(bookTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(category)
                        dismiss()
                    }
                    .bold()
                }
            }
        }
        .presentationDetents([.fraction(0.42), .medium])
    }
}
