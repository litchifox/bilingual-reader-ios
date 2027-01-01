import SwiftUI
import UIKit

enum DocumentViewStyle: String, CaseIterable, Identifiable {
    case rendered = "阅读"
    case source = "源码"
    var id: String { rawValue }
}

struct SourceCodeView: View {
    let rawText: String
    let searchPlaceholder: String
    let baseFontSize: Double
    let palette: ThemePalette
    let lineColor: (String) -> Color

    @State private var searchQuery: String = ""
    @State private var copiedSource = false

    private var filteredLines: [(number: Int, text: String)] {
        let indexed = rawText.components(separatedBy: "\n").enumerated().map { ($0.offset + 1, $0.element) }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return indexed }
        return indexed.filter { $0.1.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let lines = filteredLines
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(searchPlaceholder, text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                if !searchQuery.isEmpty {
                    Text("\(lines.count) 行")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    UIPasteboard.general.string = rawText
                    copiedSource = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedSource = false }
                } label: {
                    Image(systemName: copiedSource ? "checkmark" : "doc.on.doc")
                        .font(.subheadline)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(palette.secondaryBgColor)

            Divider().overlay(palette.borderColor)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(lines, id: \.number) { line in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(line.number)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(palette.mutedColor)
                                .frame(width: 40, alignment: .trailing)
                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(size: max(12, baseFontSize - 3.5), design: .monospaced))
                                .foregroundStyle(lineColor(line.text))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .background(palette.codeBgColor)
        }
    }
}
