import SwiftUI

extension JSONReaderView {
    func toggleSpeechFromCurrentPosition() {
        if speechManager.isActive {
            speechManager.togglePlayPause()
        } else {
            startPreferredAudioOrSpeech(fromBlockId: viewModel.currentBlockId, syncReadingMode: true)
        }
    }

    func startPreferredAudioOrSpeech(fromBlockId blockId: String?, syncReadingMode: Bool = false) {
        let mode = syncReadingMode ? SpeechLanguageMode(from: settings.readingMode) : speechManager.languageMode
        if speechManager.preferHostedAudio,
           let chapter = viewModel.currentChapter,
           let track = libraryStore?.matchingAudioTrack(
               bookId: viewModel.bookId,
               chapterId: chapter.id,
               chapterIndex: viewModel.currentChapterIndex,
               preferredMode: mode
           ) {
            playHostedAudioTrack(track)
            return
        }
        startSpeech(fromBlockId: blockId, syncReadingMode: syncReadingMode)
    }

    func playHostedAudioTrack(_ track: BookAudioTrack) {
        guard let book = viewModel.book,
              let resolved = libraryStore?.resolveAudioPlaybackSource(for: track) else {
            startSpeech(fromBlockId: viewModel.currentBlockId)
            return
        }
        let chapterTitle = viewModel.currentChapter.map {
            $0.title.text(for: settings.readingMode)
        } ?? track.title

        bindChapterFinishedHandler()

        speechManager.startHostedAudio(
            bookTitle: book.title.preferredChinese,
            chapterTitle: chapterTitle,
            author: book.author.preferredChinese,
            track: track,
            url: resolved.url,
            headers: resolved.headers,
            isLocal: resolved.isLocal
        )
    }

    func startSpeech(fromBlockId blockId: String?, syncReadingMode: Bool = false) {
        guard let book = viewModel.book, let chapter = viewModel.currentChapter else { return }
        let speakables = chapter.blocks
            .filter { $0.type != .divider }
            .map { SpeakableBlock(id: $0.id, en: $0.en, zh: $0.zh) }

        bindChapterFinishedHandler()

        speechManager.start(
            bookTitle: book.title.preferredChinese,
            chapterTitle: chapter.title.text(for: settings.readingMode),
            author: book.author.preferredChinese,
            blocks: speakables,
            startingAtBlockId: blockId,
            preferredMode: syncReadingMode ? SpeechLanguageMode(from: settings.readingMode) : nil
        )
    }

    private func bindChapterFinishedHandler() {
        speechManager.onChapterFinished = { [weak viewModel] in
            guard let viewModel, viewModel.hasNextChapter else {
                speechManager.stop()
                return
            }
            viewModel.goToNextChapter()
        }
    }

}
