import SwiftUI

@main
struct BilingualReaderApp: App {
    @State private var settings = ReaderSettings()
    @State private var progressStore = ProgressStore()
    @State private var libraryStore = LibraryStore()
    @State private var speechManager = SpeechPlaybackManager()
    @State private var navigationPath: [ReaderLaunchTarget] = []

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $navigationPath) {
                LibraryView(
                    libraryStore: libraryStore,
                    settings: settings,
                    progressStore: progressStore
                ) { target in
                    navigationPath.append(target)
                }
                .navigationDestination(for: ReaderLaunchTarget.self) { target in
                    readerView(for: target)
                }
            }
            .onOpenURL { url in
                if let book = try? libraryStore.importLocalFile(from: url),
                   let localURL = libraryStore.localFileURL(for: book, format: book.primaryFormat) {
                    navigationPath.append(
                        ReaderLaunchTarget(book: book, format: book.primaryFormat, fileURL: localURL)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func readerView(for target: ReaderLaunchTarget) -> some View {
        switch target.format {
        case .json:
            JSONReaderView(
                bookId: target.book.id,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore,
                speechManager: speechManager
            )
        case .html:
            HTMLReaderView(
                bookId: target.book.id,
                title: target.book.displayTitle,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore
            )
        case .epub:
            EPUBReaderView(
                bookId: target.book.id,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore
            )
        case .markdown:
            MarkdownReaderView(
                bookId: target.book.id,
                title: target.book.displayTitle,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore,
                speechManager: speechManager
            )
        }
    }
}
