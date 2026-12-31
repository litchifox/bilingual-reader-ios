import Foundation
import Observation

@MainActor
@Observable
final class EPUBReaderViewModel {
    let bookId: String
    let fileURL: URL
    private let progressStore: ProgressStore

    private(set) var package: EPUBPackage?
    private(set) var isLoading = true
    private(set) var errorMessage: String?

    var currentSpineIndex: Int = 0
    var currentFragment: String?
    var scrollFraction: Double = 0
    var initialScrollFraction: Double = 0

    init(bookId: String, fileURL: URL, progressStore: ProgressStore) {
        self.bookId = bookId
        self.fileURL = fileURL
        self.progressStore = progressStore
    }

    var currentSpineItem: EPUBSpineItem? {
        guard let pkg = package,
              currentSpineIndex >= 0 && currentSpineIndex < pkg.spine.count else { return nil }
        return pkg.spine[currentSpineIndex]
    }

    var hasPrevious: Bool { currentSpineIndex > 0 }

    var hasNext: Bool {
        guard let pkg = package else { return false }
        return currentSpineIndex + 1 < pkg.spine.count
    }

    var overallFraction: Double {
        guard let pkg = package, !pkg.spine.isEmpty else { return 0 }
        let unit = 1.0 / Double(pkg.spine.count)
        return min(1, max(0, (Double(currentSpineIndex) + scrollFraction) * unit))
    }

    var currentTOCTitle: String {
        guard let pkg = package else { return "" }
        if let match = pkg.toc.first(where: { $0.spineIndex == currentSpineIndex }) {
            return match.title
        }
        return "第 \(currentSpineIndex + 1) / \(pkg.spine.count) 节"
    }

    func loadEPUB() async {
        isLoading = true
        errorMessage = nil
        do {
            let url = fileURL
            let parsed = try await Task.detached(priority: .userInitiated) {
                try EPUBParser.parse(epubURL: url)
            }.value
            self.package = parsed
            restoreProgress(for: parsed)
            self.isLoading = false
        } catch {
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }
    }

    func goToSpine(index: Int, fragment: String? = nil, initialFraction: Double = 0) {
        guard let pkg = package, index >= 0 && index < pkg.spine.count else { return }
        currentSpineIndex = index
        currentFragment = fragment
        let clamped = max(0, min(1, initialFraction))
        scrollFraction = clamped
        initialScrollFraction = clamped
        saveProgress()
    }

    func goToPrevious(landOnLastPage: Bool = false) {
        guard hasPrevious else { return }
        goToSpine(index: currentSpineIndex - 1, initialFraction: landOnLastPage ? 1.0 : 0.0)
    }

    func goToNext() {
        guard hasNext else { return }
        goToSpine(index: currentSpineIndex + 1)
    }

    func handleInternalLink(fileURL: URL, fragment: String?) {
        guard let pkg = package,
              let idx = pkg.spineIndex(forFileURL: fileURL) else { return }
        goToSpine(index: idx, fragment: fragment)
    }

    func updateScrollFraction(_ fraction: Double) {
        scrollFraction = fraction
        saveProgress()
    }

    func flushProgress() {
        progressStore.flush()
    }

    private func restoreProgress(for pkg: EPUBPackage) {
        if let saved = progressStore.progress(for: bookId, format: .epub) {
            currentSpineIndex = min(max(0, saved.chapterIndex), max(0, pkg.spine.count - 1))
            scrollFraction = saved.scrollFraction
            initialScrollFraction = saved.scrollFraction
        } else {
            currentSpineIndex = 0
            scrollFraction = 0
            initialScrollFraction = 0
        }
    }

    private func saveProgress() {
        progressStore.scheduleSave(
            ReadingProgress(
                bookId: bookId,
                format: .epub,
                chapterIndex: currentSpineIndex,
                chapterId: currentSpineItem?.id,
                blockId: nil,
                scrollFraction: scrollFraction,
                overallFraction: overallFraction,
                lastReadAt: Date()
            )
        )
    }
}
