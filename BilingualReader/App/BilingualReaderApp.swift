import SwiftUI

@main
struct BilingualReaderApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = ReaderSettings()
    @State private var progressStore = ProgressStore()
    @State private var annotationStore = AnnotationStore()
    @State private var statsStore = ReadingStatsStore()
    @State private var libraryStore = LibraryStore()
    @State private var speechManager = SpeechPlaybackManager()
    @State private var navigationPath: [ReaderLaunchTarget] = []
    @State private var didPerformColdStartResume = false

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $navigationPath) {
                LibraryView(
                    libraryStore: libraryStore,
                    settings: settings,
                    progressStore: progressStore,
                    annotationStore: annotationStore,
                    statsStore: statsStore
                ) { target in
                    openTarget(target)
                }
                .navigationDestination(for: ReaderLaunchTarget.self) { target in
                    readerView(for: target)
                        .onAppear {
                            statsStore.beginSession(bookId: target.book.id)
                        }
                        .onDisappear {
                            statsStore.endSession()
                        }
                }
            }
            .onAppear {
                performColdStartAutoResumeIfNeeded()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase != .active {
                    progressStore.flush()
                    statsStore.endSession()
                } else if let current = navigationPath.last {
                    statsStore.beginSession(bookId: current.book.id)
                }
            }
            .onOpenURL { url in
                if let book = try? libraryStore.importLocalFile(from: url),
                   let localURL = libraryStore.localFileURL(for: book, format: book.primaryFormat) {
                    openTarget(ReaderLaunchTarget(book: book, format: book.primaryFormat, fileURL: localURL))
                }
            }
        }
    }

    private func openTarget(_ target: ReaderLaunchTarget) {
        progressStore.recordOpened(bookId: target.book.id, format: target.format)
        navigationPath.append(target)
    }

    private func performColdStartAutoResumeIfNeeded() {
        guard !didPerformColdStartResume else { return }
        didPerformColdStartResume = true
        guard settings.autoResumeOnLaunch,
              navigationPath.isEmpty,
              let last = progressStore.lastOpenedSession,
              let target = libraryStore.resolveOfflineTarget(bookId: last.bookId, format: last.format) else {
            return
        }
        navigationPath.append(target)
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
                annotationStore: annotationStore,
                speechManager: speechManager,
                libraryStore: libraryStore
            )
        case .html:
            HTMLReaderView(
                bookId: target.book.id,
                title: target.book.displayTitle,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore,
                annotationStore: annotationStore
            )
        case .epub:
            EPUBReaderView(
                bookId: target.book.id,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore,
                annotationStore: annotationStore
            )
        case .markdown:
            MarkdownReaderView(
                bookId: target.book.id,
                title: target.book.displayTitle,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore,
                annotationStore: annotationStore,
                speechManager: speechManager,
                libraryStore: libraryStore
            )
        case .asciidoc:
            AsciiDocReaderView(
                bookId: target.book.id,
                title: target.book.displayTitle,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore,
                annotationStore: annotationStore,
                speechManager: speechManager,
                libraryStore: libraryStore
            )
        case .pdf:
            PDFReaderView(
                bookId: target.book.id,
                title: target.book.displayTitle,
                fileURL: target.fileURL,
                settings: settings,
                progressStore: progressStore,
                annotationStore: annotationStore
            )
        }
    }
}
