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

struct AnnotationsSheetView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case highlights = "划线与笔记"
        case bookmarks = "书签"
        var id: String { rawValue }
    }

    let bookId: String
    let bookTitle: String
    let format: BookFormat?
    @Bindable var annotationStore: AnnotationStore
    let onJumpToBookmark: (BookBookmark) -> Void
    var onJumpToHighlight: ((TextHighlight) -> Void)? = nil

    @State private var selectedTab: Tab = .highlights
    @State private var editingHighlight: TextHighlight?
    @State private var copiedMarkdown = false
    @Environment(\.dismiss) private var dismiss

    private var bookHighlights: [TextHighlight] {
        annotationStore.highlights(for: bookId, format: format)
    }

    private var bookBookmarks: [BookBookmark] {
        annotationStore.bookmarks(for: bookId, format: format)
    }

    private var exportedMarkdown: String {
        annotationStore.exportMarkdown(bookTitle: bookTitle, bookId: bookId)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("分类", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text("\(tab.rawValue) (\(tab == .highlights ? bookHighlights.count : bookBookmarks.count))")
                            .tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if selectedTab == .highlights {
                    highlightsList
                } else {
                    bookmarksList
                }
            }
            .navigationTitle("书签与笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if !bookHighlights.isEmpty || !bookBookmarks.isEmpty {
                        ShareLink(item: exportedMarkdown, subject: Text("\(bookTitle) 笔记")) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("导出 Markdown 笔记")

                        Button {
                            UIPasteboard.general.string = exportedMarkdown
                            copiedMarkdown = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedMarkdown = false
                            }
                        } label: {
                            Image(systemName: copiedMarkdown ? "checkmark" : "doc.on.doc")
                        }
                        .accessibilityLabel("复制 Markdown 笔记")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .sheet(item: $editingHighlight) { item in
            NoteEditorSheet(highlight: item) { newColor, newNote in
                annotationStore.updateHighlight(id: item.id, color: newColor, note: newNote)
            } onDelete: {
                annotationStore.deleteHighlight(id: item.id)
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var highlightsList: some View {
        if bookHighlights.isEmpty {
            ContentUnavailableView(
                "暂无划线与笔记",
                systemImage: "highlighter",
                description: Text("在 JSON、AsciiDoc、EPUB 或 PDF 阅读器中选中任意文字，即可四色高亮或写笔记，并支持一键导出 Markdown。")
            )
        } else {
            List {
                ForEach(bookHighlights) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(item.color.swatchColor)
                                .frame(width: 9, height: 9)
                            Text(item.chapterTitle)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text(highlightBadgeText(item.language))
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(.secondarySystemFill), in: Capsule())
                        }

                        Text("“\(item.quote)”")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(4)
                            .padding(.leading, 8)
                            .overlay(alignment: .leading) {
                                Rectangle()
                                    .fill(item.color.swatchColor)
                                    .frame(width: 3)
                            }

                        if !item.note.isEmpty {
                            Text(item.note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                        }

                        HStack {
                            Text(item.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Button("编辑笔记") {
                                editingHighlight = item
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onJumpToHighlight?(item)
                        dismiss()
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            annotationStore.deleteHighlight(id: item.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private func highlightBadgeText(_ lang: String) -> String {
        switch lang {
        case "en": return "EN"
        case "zh": return "中"
        case "epub": return "EPUB"
        case "pdf": return "PDF"
        default: return lang.uppercased()
        }
    }

    @ViewBuilder
    private var bookmarksList: some View {
        if bookBookmarks.isEmpty {
            ContentUnavailableView(
                "暂无书签",
                systemImage: "bookmark",
                description: Text("点击顶部书签按钮即可收藏当前阅读位置。")
            )
        } else {
            List {
                ForEach(bookBookmarks) { bm in
                    Button {
                        onJumpToBookmark(bm)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: "bookmark.fill")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                                Text(bm.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Text(bm.createdAt.formatted(date: .numeric, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if !bm.snippet.isEmpty {
                                Text(bm.snippet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            annotationStore.deleteBookmark(id: bm.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }
}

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
