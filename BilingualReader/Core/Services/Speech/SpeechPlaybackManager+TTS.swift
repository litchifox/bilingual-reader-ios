import AVFoundation
import Foundation

extension SpeechPlaybackManager {
    // MARK: - System TTS Playback Controls

    func start(
        bookTitle: String,
        chapterTitle: String,
        author: String,
        blocks: [SpeakableBlock],
        startingAtBlockId blockId: String? = nil,
        preferredMode: SpeechLanguageMode? = nil
    ) {
        teardownAudioPlayer(savePosition: true)
        stopPreview()
        activeSource = .systemTTS
        activeAudioTrack = nil
        audioErrorMessage = nil

        if let preferredMode {
            languageMode = preferredMode
        }
        currentBookTitle = bookTitle
        currentChapterTitle = chapterTitle
        currentAuthor = author
        allBlocks = blocks
        totalBlocks = blocks.count

        let startBlockIdx: Int
        if let blockId, let found = blocks.firstIndex(where: { $0.id == blockId }) {
            startBlockIdx = found
        } else {
            startBlockIdx = 0
        }

        queue = SpeechTextCleaner.buildQueue(blocks: blocks, mode: languageMode, startingAtBlockIndex: startBlockIdx)
        guard !queue.isEmpty else {
            stop()
            return
        }

        queueIndex = 0
        isActive = true
        isPaused = false
        activateAudioSession()
        speakCurrentQueueItem()
    }

    // MARK: - Internal Engines

    func stopTTSInternally() {
        isCancellingInternally = true
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isCancellingInternally = false
    }

    func rebuildQueueKeepingCurrentBlock() {
        let anchorIdx = currentBlockIndex
        let wasPlaying = isPlaying
        queue = SpeechTextCleaner.buildQueue(blocks: allBlocks, mode: languageMode, startingAtBlockIndex: anchorIdx)
        queueIndex = 0
        guard !queue.isEmpty else {
            stop()
            return
        }
        if wasPlaying {
            speakCurrentQueueItem()
        } else {
            stopTTSInternally()
            let item = queue[0]
            currentBlockId = item.blockId
            currentBlockIndex = item.blockIndex
            currentLanguage = item.language
        }
    }

    func restartCurrentItem() {
        guard isActive, activeSource == .systemTTS, queueIndex >= 0 && queueIndex < queue.count else { return }
        speakCurrentQueueItem()
    }

    func speakCurrentQueueItem() {
        guard queueIndex >= 0 && queueIndex < queue.count else {
            handleQueueCompleted()
            return
        }

        stopTTSInternally()

        let item = queue[queueIndex]
        currentBlockId = item.blockId
        currentBlockIndex = item.blockIndex
        currentLanguage = item.language

        let utterance = AVSpeechUtterance(string: item.text)
        utterance.voice = resolveVoice(for: item.language)
        utterance.rate = SpeechTextCleaner.avSpeechRate(forSpeedMultiplier: speedMultiplier)
        utterance.preUtteranceDelay = 0.08
        utterance.postUtteranceDelay = 0.24

        isPlaying = true
        isPaused = false
        synthesizer.speak(utterance)
        updateNowPlayingInfo()
    }

    func handleQueueCompleted() {
        if sleepTimerOption == .endOfChapter {
            stop()
            return
        }
        if let onChapterFinished {
            onChapterFinished()
        } else {
            stop()
        }
    }

    func resolveVoice(for language: SpeechLanguage) -> AVSpeechSynthesisVoice? {
        switch language {
        case .en:
            if !selectedEnglishVoiceId.isEmpty,
               let chosen = AVSpeechSynthesisVoice(identifier: selectedEnglishVoiceId) {
                return chosen
            }
            let candidates = englishVoices.map {
                VoiceRankingCandidate(identifier: $0.identifier, language: $0.language, name: $0.name, qualityRawValue: $0.quality.rawValue)
            }
            if let bestId = Self.pickBestVoiceIdentifier(from: candidates, preferredLocales: ["en-US", "en-GB", "en-AU"]),
               let voice = AVSpeechSynthesisVoice(identifier: bestId) {
                return voice
            }
            return englishVoices.first ?? AVSpeechSynthesisVoice(language: "en-US")

        case .zh:
            if !selectedChineseVoiceId.isEmpty,
               let chosen = AVSpeechSynthesisVoice(identifier: selectedChineseVoiceId) {
                return chosen
            }
            let candidates = chineseVoices.map {
                VoiceRankingCandidate(identifier: $0.identifier, language: $0.language, name: $0.name, qualityRawValue: $0.quality.rawValue)
            }
            if let bestId = Self.pickBestVoiceIdentifier(from: candidates, preferredLocales: ["zh-CN", "zh-TW", "zh-HK"]),
               let voice = AVSpeechSynthesisVoice(identifier: bestId) {
                return voice
            }
            return chineseVoices.first ?? AVSpeechSynthesisVoice(language: "zh-CN")
        }
    }

}
