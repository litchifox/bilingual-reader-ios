import SwiftUI

struct NoteEditorSheet: View {
    let quote: String
    @State private var selectedColor: HighlightColor
    @State private var noteText: String
    let isNew: Bool
    let onSave: (HighlightColor, String) -> Void
    var onDelete: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    init(
        highlight: TextHighlight,
        onSave: @escaping (HighlightColor, String) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        self.quote = highlight.quote
        self._selectedColor = State(initialValue: highlight.color)
        self._noteText = State(initialValue: highlight.note)
        self.isNew = false
        self.onSave = onSave
        self.onDelete = onDelete
    }

    init(
        quote: String,
        initialColor: HighlightColor = .yellow,
        onSave: @escaping (HighlightColor, String) -> Void
    ) {
        self.quote = quote
        self._selectedColor = State(initialValue: initialColor)
        self._noteText = State(initialValue: "")
        self.isNew = true
        self.onSave = onSave
        self.onDelete = nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("摘录原文") {
                    Text(quote)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(selectedColor.swatchColor)
                                .frame(width: 3)
                        }
                }

                Section("高亮颜色") {
                    HStack(spacing: 14) {
                        ForEach(HighlightColor.allCases) { color in
                            Button {
                                selectedColor = color
                            } label: {
                                VStack(spacing: 4) {
                                    Circle()
                                        .fill(color.swatchColor)
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Circle()
                                                .stroke(Color.primary, lineWidth: selectedColor == color ? 2.5 : 0)
                                                .padding(-3)
                                        )
                                    Text(color.label)
                                        .font(.caption2)
                                        .foregroundStyle(selectedColor == color ? .primary : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("个人笔记") {
                    TextEditor(text: $noteText)
                        .frame(minHeight: 110)
                }

                if !isNew, let onDelete {
                    Section {
                        Button("删除这条划线与笔记", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "添加笔记" : "编辑划线与笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(selectedColor, noteText)
                        dismiss()
                    }
                    .bold()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
