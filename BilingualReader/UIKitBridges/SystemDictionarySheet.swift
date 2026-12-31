import SwiftUI
import UIKit

struct DictionaryTerm: Identifiable, Equatable {
    let id = UUID()
    let term: String
}

struct SystemDictionaryViewControllerRepresentable: UIViewControllerRepresentable {
    let term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    func updateUIViewController(_ uiViewController: UIReferenceLibraryViewController, context: Context) {}
}

struct DictionaryLookupSheet: View {
    let term: String
    @Environment(\.dismiss) private var dismiss
    @State private var forceOpenSystemDictionary = false
    @State private var copied = false

    private var hasDefinition: Bool {
        UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: term)
    }

    var body: some View {
        Group {
            if hasDefinition || forceOpenSystemDictionary {
                SystemDictionaryViewControllerRepresentable(term: term)
                    .ignoresSafeArea()
            } else {
                NavigationStack {
                    VStack(spacing: 20) {
                        Spacer(minLength: 16)
                        Image(systemName: "character.book.closed")
                            .font(.system(size: 44))
                            .foregroundStyle(.secondary)

                        Text(term)
                            .font(.title.bold())
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)

                        Text("当前设备或模拟器尚未下载包含该词条的系统内置词典。可在 iPhone「设置 → 通用 → 词典」中勾选英汉/牛津词典，或点击下方直接唤起系统词典管理界面。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)

                        VStack(spacing: 12) {
                            Button {
                                forceOpenSystemDictionary = true
                            } label: {
                                Label("打开系统词典视图", systemImage: "book.closed")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                UIPasteboard.general.string = term
                                copied = true
                            } label: {
                                Label(copied ? "已复制到剪贴板" : "复制词条", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.horizontal, 24)
                        Spacer()
                    }
                    .navigationTitle("词典查询")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { dismiss() }
                        }
                    }
                }
            }
        }
    }
}
