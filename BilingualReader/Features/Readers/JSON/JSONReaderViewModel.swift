import Foundation
import Observation

@MainActor
@Observable
final class JSONReaderViewModel {
    let bookId: String
    let fileURL: URL
    private let progressStore: ProgressStore

    private(set) var book: StructuredBook?
    private(set) var isLoading = true
    private(set) var errorMessage: String?

    var currentChapterIndex: Int = 0
    var currentBlockId: String?
    var currentCharOffset: Int = 0
    var currentCharOffsetLanguage: String?
    var currentCharOffsetFraction: Double?
    var pendingScrollBlockId: String?
    var pendingCharOffset: Int?
    var pendingCharOffsetLanguage: String?
    var pendingCharOffsetFraction: Double?
    var pendingLandOnLastPage: Bool = false
    var scrollResetVersion: Int = 0

    private var saveTask: Task<Void, Never>?

    init(bookId: String, fileURL: URL, progressStore: ProgressStore) {
        self.bookId = bookId
        self.fileURL = fileURL
        self.progressStore = progressStore
    }

    var chapters: [BookChapter] {
        book?.sortedChapters ?? []
    }

    var currentChapter: BookChapter? {
        guard currentChapterIndex >= 0 && currentChapterIndex < chapters.count else { return nil }
        return chapters[currentChapterIndex]
    }

    var hasPreviousChapter: Bool {
        currentChapterIndex > 0
    }

    var hasNextChapter: Bool {
        currentChapterIndex + 1 < chapters.count
    }

    func clearPendingScroll() {
        pendingScrollBlockId = nil
        pendingCharOffset = nil
        pendingCharOffsetLanguage = nil
        pendingCharOffsetFraction = nil
    }

    var overallProgressFraction: Double {
        guard !chapters.isEmpty else { return 0 }
        let chapterWeight = 1.0 / Double(chapters.count)
        let inChapterFraction: Double
        if let chapter = currentChapter,
           !chapter.blocks.isEmpty,
           let blockId = currentBlockId,
           let idx = chapter.blocks.firstIndex(where: { $0.id == blockId }) {
            inChapterFraction = Double(idx + 1) / Double(chapter.blocks.count)
        } else {
            inChapterFraction = 0
        }
        return min(1.0, max(0.0, (Double(currentChapterIndex) + inChapterFraction) * chapterWeight))
    }

    func loadBook() async {
        isLoading = true
        errorMessage = nil
        do {
            let url = fileURL
            let decoded: StructuredBook = try await Task.detached(priority: .userInitiated) {
                let data = try Data(contentsOf: url)
                return try JSONDecoder().decode(StructuredBook.self, from: data)
            }.value

            self.book = decoded
            restoreProgress(for: decoded)
            self.isLoading = false
        } catch {
            self.errorMessage = "无法解析 book.json：\(error.localizedDescription)"
            self.isLoading = false
        }
    }

    func selectChapter(
        at index: Int,
        scrollTo blockId: String? = nil,
        charOffset: Int? = nil,
        charOffsetLanguage: String? = nil,
        landOnLastPage: Bool = false
    ) {
        guard index >= 0 && index < chapters.count else { return }
        let isSameChapter = (index == currentChapterIndex)
        currentChapterIndex = index
        pendingLandOnLastPage = landOnLastPage

        let firstBlockId = chapters[index].blocks.first?.id
        if landOnLastPage {
            currentBlockId = chapters[index].blocks.last?.id ?? firstBlockId
            currentCharOffset = 0
            currentCharOffsetLanguage = nil
            currentCharOffsetFraction = nil
            pendingScrollBlockId = nil
            pendingCharOffset = nil
            pendingCharOffsetLanguage = nil
            pendingCharOffsetFraction = nil
        } else if let blockId, (blockId != firstBlockId || (charOffset ?? 0) > 0) {
            currentBlockId = blockId
            currentCharOffset = max(0, charOffset ?? 0)
            currentCharOffsetLanguage = charOffsetLanguage
            currentCharOffsetFraction = computeCharFraction(
                blockId: blockId,
                charOffset: currentCharOffset,
                language: charOffsetLanguage,
                in: chapters[index]
            )
            pendingScrollBlockId = blockId
            pendingCharOffset = charOffset
            pendingCharOffsetLanguage = charOffsetLanguage
            pendingCharOffsetFraction = currentCharOffsetFraction
        } else {
            currentBlockId = firstBlockId
            currentCharOffset = 0
            currentCharOffsetLanguage = nil
            currentCharOffsetFraction = nil
            pendingScrollBlockId = nil
            pendingCharOffset = nil
            pendingCharOffsetLanguage = nil
            pendingCharOffsetFraction = nil
            if isSameChapter {
                scrollResetVersion += 1
            }
        }
        persistProgress(debounced: true)
    }

    func goToPreviousChapter(landOnLastPage: Bool = false) {
        guard hasPreviousChapter else { return }
        selectChapter(at: currentChapterIndex - 1, landOnLastPage: landOnLastPage)
    }

    func goToNextChapter() {
        guard hasNextChapter else { return }
        selectChapter(at: currentChapterIndex + 1)
    }

    func recordVisibleBlock(_ blockId: String, charOffset: Int = 0, language: String? = nil) {
        let clampedOffset = max(0, charOffset)
        guard currentBlockId != blockId || currentCharOffset != clampedOffset || currentCharOffsetLanguage != language else { return }
        currentBlockId = blockId
        currentCharOffset = clampedOffset
        currentCharOffsetLanguage = language
        if let chapter = currentChapter {
            currentCharOffsetFraction = computeCharFraction(
                blockId: blockId,
                charOffset: clampedOffset,
                language: language,
                in: chapter
            )
        }
        persistProgress(debounced: true)
    }

    func footnote(for id: String) -> BookFootnote? {
        book?.footnote(for: id)
    }

    func flushProgress() {
        persistProgress(debounced: false)
        progressStore.flush()
    }

    private func restoreProgress(for decoded: StructuredBook) {
        let sorted = decoded.sortedChapters
        guard !sorted.isEmpty else { return }

        if let saved = progressStore.progress(for: bookId, format: .json) {
            if let chId = saved.chapterId,
               let idx = sorted.firstIndex(where: { $0.id == chId }) {
                currentChapterIndex = idx
            } else {
                currentChapterIndex = min(max(0, saved.chapterIndex), sorted.count - 1)
            }
            let firstBlockId = sorted[currentChapterIndex].blocks.first?.id
            if let bId = saved.blockId,
               sorted[currentChapterIndex].blocks.contains(where: { $0.id == bId }) {
                currentBlockId = bId
                currentCharOffset = max(0, saved.charOffset ?? 0)
                currentCharOffsetLanguage = saved.charOffsetLanguage
                currentCharOffsetFraction = saved.charOffsetFraction ?? computeCharFraction(
                    blockId: bId,
                    charOffset: currentCharOffset,
                    language: saved.charOffsetLanguage,
                    in: sorted[currentChapterIndex]
                )
                let shouldJump = (bId != firstBlockId) || currentCharOffset > 0 || (currentCharOffsetFraction ?? 0) > 0
                pendingScrollBlockId = shouldJump ? bId : nil
                pendingCharOffset = shouldJump ? currentCharOffset : nil
                pendingCharOffsetLanguage = shouldJump ? currentCharOffsetLanguage : nil
                pendingCharOffsetFraction = shouldJump ? currentCharOffsetFraction : nil
            } else {
                currentBlockId = firstBlockId
                currentCharOffset = 0
                currentCharOffsetLanguage = nil
                currentCharOffsetFraction = nil
                pendingScrollBlockId = nil
                pendingCharOffset = nil
                pendingCharOffsetLanguage = nil
                pendingCharOffsetFraction = nil
            }
        } else {
            currentChapterIndex = 0
            currentBlockId = sorted.first?.blocks.first?.id
            currentCharOffset = 0
            currentCharOffsetLanguage = nil
            currentCharOffsetFraction = nil
            pendingScrollBlockId = nil
            pendingCharOffset = nil
            pendingCharOffsetLanguage = nil
            pendingCharOffsetFraction = nil
        }
    }

    private func computeCharFraction(
        blockId: String,
        charOffset: Int,
        language: String?,
        in chapter: BookChapter
    ) -> Double? {
        guard charOffset > 0,
              let block = chapter.blocks.first(where: { $0.id == blockId }) else { return nil }
        let sourceText = (language == "zh") ? block.zh : block.en
        let totalLen = (sourceText as NSString).length
        guard totalLen > 0 else { return nil }
        return max(0, min(1, Double(charOffset) / Double(totalLen)))
    }

    private func persistProgress(debounced: Bool) {
        guard let chapter = currentChapter else { return }
        let inChapterFraction: Double
        if let blockId = currentBlockId,
           let idx = chapter.blocks.firstIndex(where: { $0.id == blockId }),
           !chapter.blocks.isEmpty {
            inChapterFraction = Double(idx + 1) / Double(chapter.blocks.count)
        } else {
            inChapterFraction = 0
        }

        let progress = ReadingProgress(
            bookId: bookId,
            format: .json,
            chapterIndex: currentChapterIndex,
            chapterId: chapter.id,
            blockId: currentBlockId,
            charOffset: currentCharOffset,
            charOffsetLanguage: currentCharOffsetLanguage,
            charOffsetFraction: currentCharOffsetFraction,
            scrollFraction: inChapterFraction,
            overallFraction: overallProgressFraction,
            lastReadAt: Date()
        )
        if debounced {
            progressStore.scheduleSave(progress)
        } else {
            progressStore.save(progress)
        }
    }
}
