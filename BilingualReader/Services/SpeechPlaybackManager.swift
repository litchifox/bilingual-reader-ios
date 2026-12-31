import AVFoundation
import Foundation
import MediaPlayer
import Observation

enum SpeechLanguageMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case bilingual
    case en
    case zh

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bilingual: return "英中交替"
        case .en: return "仅英文"
        case .zh: return "仅中文"
        }
    }

    init(from readingMode: ReadingMode) {
        switch readingMode {
        case .bilingual: self = .bilingual
        case .en: self = .en
        case .zh: self = .zh
        }
    }
}

enum SpeechLanguage: String, Sendable {
    case en
    case zh

    var badge: String {
        switch self {
        case .en: return "EN"
        case .zh: return "中"
        }
    }
}

enum SleepTimerOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case minutes15 = 15
    case minutes30 = 30
    case minutes60 = 60
    case endOfChapter = -1

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off: return "关闭"
        case .minutes15: return "15 分钟"
        case .minutes30: return "30 分钟"
        case .minutes60: return "60 分钟"
        case .endOfChapter: return "读完本章停止"
        }
    }
}

struct SpeakableBlock: Equatable, Sendable {
    let id: String
    let en: String
    let zh: String
}

struct SpeechQueueItem: Equatable, Sendable {
    let blockIndex: Int
    let blockId: String
    let language: SpeechLanguage
    let text: String
}

enum SpeechTextCleaner {
    /// Removes inline markdown emphasis (`*`, `**`) and footnote refs (`[^ch02-1]`) for natural TTS.
    static func cleanForSpeech(_ raw: String) -> String {
        var text = raw

        // Remove footnote references like [^ch02-1]
        if let regex = try? NSRegularExpression(pattern: #"\[\^[^\]]+\]"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
        }

        // Strip markdown emphasis markers
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "*", with: "")
        text = text.replacingOccurrences(of: "_", with: " ")

        // Collapse excessive whitespace/newlines into natural pauses
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return lines.joined(separator: " ")
    }

    static func buildQueue(
        blocks: [SpeakableBlock],
        mode: SpeechLanguageMode,
        startingAtBlockIndex startIndex: Int = 0
    ) -> [SpeechQueueItem] {
        guard !blocks.isEmpty else { return [] }
        let safeStart = max(0, min(startIndex, blocks.count - 1))
        var items: [SpeechQueueItem] = []

        for idx in safeStart..<blocks.count {
            let block = blocks[idx]
            let cleanEn = cleanForSpeech(block.en)
            let cleanZh = cleanForSpeech(block.zh)

            switch mode {
            case .bilingual:
                if !cleanEn.isEmpty {
                    items.append(SpeechQueueItem(blockIndex: idx, blockId: block.id, language: .en, text: cleanEn))
                }
                if !cleanZh.isEmpty {
                    items.append(SpeechQueueItem(blockIndex: idx, blockId: block.id, language: .zh, text: cleanZh))
                }
            case .en:
                if !cleanEn.isEmpty {
                    items.append(SpeechQueueItem(blockIndex: idx, blockId: block.id, language: .en, text: cleanEn))
                }
            case .zh:
                if !cleanZh.isEmpty {
                    items.append(SpeechQueueItem(blockIndex: idx, blockId: block.id, language: .zh, text: cleanZh))
                }
            }
        }
        return items
    }

    /// Maps user-facing speed multiplier (0.7x - 1.5x) onto AVSpeechUtterance rate.
    static func avSpeechRate(forSpeedMultiplier multiplier: Double) -> Float {
        let clamped = max(0.65, min(1.6, multiplier))
        let defaultRate = Double(AVSpeechUtteranceDefaultSpeechRate)
        let mapped: Double
        if clamped >= 1.0 {
            mapped = defaultRate + (clamped - 1.0) * 0.24
        } else {
            mapped = defaultRate - (1.0 - clamped) * 0.32
        }
        return Float(max(Double(AVSpeechUtteranceMinimumSpeechRate), min(Double(AVSpeechUtteranceMaximumSpeechRate), mapped)))
    }
}

@MainActor
@Observable
final class SpeechPlaybackManager: NSObject {
    private static let speedKey = "com.litchifox.bilingualreader.speech.speed.v1"
    private static let enVoiceKey = "com.litchifox.bilingualreader.speech.enVoice.v1"
    private static let zhVoiceKey = "com.litchifox.bilingualreader.speech.zhVoice.v1"
    private static let langModeKey = "com.litchifox.bilingualreader.speech.langMode.v1"

    private let synthesizer = AVSpeechSynthesizer()
    private let defaults: UserDefaults

    private(set) var isActive = false
    private(set) var isPlaying = false
    private(set) var isPaused = false

    private(set) var currentBookTitle: String = ""
    private(set) var currentChapterTitle: String = ""
    private(set) var currentAuthor: String = ""

    private(set) var currentBlockId: String?
    private(set) var currentBlockIndex: Int = 0
    private(set) var totalBlocks: Int = 0
    private(set) var currentLanguage: SpeechLanguage?

    var speedMultiplier: Double {
        didSet {
            defaults.set(speedMultiplier, forKey: Self.speedKey)
            if isActive && isPlaying {
                restartCurrentItem()
            }
        }
    }

    var languageMode: SpeechLanguageMode {
        didSet {
            defaults.set(languageMode.rawValue, forKey: Self.langModeKey)
            if isActive {
                rebuildQueueKeepingCurrentBlock()
            }
        }
    }

    var selectedEnglishVoiceId: String {
        didSet {
            defaults.set(selectedEnglishVoiceId, forKey: Self.enVoiceKey)
            if isActive && isPlaying && currentLanguage == .en {
                restartCurrentItem()
            }
        }
    }

    var selectedChineseVoiceId: String {
        didSet {
            defaults.set(selectedChineseVoiceId, forKey: Self.zhVoiceKey)
            if isActive && isPlaying && currentLanguage == .zh {
                restartCurrentItem()
            }
        }
    }

    var sleepTimerOption: SleepTimerOption = .off {
        didSet { configureSleepTimer() }
    }
    private(set) var sleepRemainingSeconds: Int?

    /// Invoked when the current chapter finishes so the reader can auto-advance to the next chapter.
    var onChapterFinished: (() -> Void)?

    private var allBlocks: [SpeakableBlock] = []
    private var queue: [SpeechQueueItem] = []
    private var queueIndex: Int = 0
    private var isCancellingInternally = false
    private var sleepTimerTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let savedSpeed = defaults.double(forKey: Self.speedKey)
        self.speedMultiplier = savedSpeed > 0 ? savedSpeed : 1.0

        if let rawMode = defaults.string(forKey: Self.langModeKey),
           let mode = SpeechLanguageMode(rawValue: rawMode) {
            self.languageMode = mode
        } else {
            self.languageMode = .bilingual
        }

        self.selectedEnglishVoiceId = defaults.string(forKey: Self.enVoiceKey) ?? ""
        self.selectedChineseVoiceId = defaults.string(forKey: Self.zhVoiceKey) ?? ""

        super.init()
        synthesizer.delegate = self
        configureRemoteCommands()
    }

    // MARK: - Available Voices

    var englishVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("en") }
            .sorted { lhs, rhs in
                if lhs.quality != rhs.quality { return lhs.quality.rawValue > rhs.quality.rawValue }
                if lhs.language != rhs.language { return lhs.language < rhs.language }
                return lhs.name < rhs.name
            }
    }

    var chineseVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("zh") }
            .sorted { lhs, rhs in
                if lhs.quality != rhs.quality { return lhs.quality.rawValue > rhs.quality.rawValue }
                if lhs.language != rhs.language { return lhs.language < rhs.language }
                return lhs.name < rhs.name
            }
    }

    // MARK: - Playback Controls

    func start(
        bookTitle: String,
        chapterTitle: String,
        author: String,
        blocks: [SpeakableBlock],
        startingAtBlockId blockId: String? = nil,
        preferredMode: SpeechLanguageMode? = nil
    ) {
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

    func togglePlayPause() {
        guard isActive else { return }
        if isPlaying {
            synthesizer.pauseSpeaking(at: .word)
            isPlaying = false
            isPaused = true
            updateNowPlayingInfo()
        } else if isPaused {
            if synthesizer.isPaused {
                synthesizer.continueSpeaking()
                isPlaying = true
                isPaused = false
                updateNowPlayingInfo()
            } else {
                speakCurrentQueueItem()
            }
        } else {
            speakCurrentQueueItem()
        }
    }

    func skipToNextBlock() {
        guard isActive, !allBlocks.isEmpty else { return }
        let nextBlockIdx = currentBlockIndex + 1
        if nextBlockIdx < allBlocks.count {
            jumpToBlock(index: nextBlockIdx)
        } else {
            onChapterFinished?()
        }
    }

    func skipToPreviousBlock() {
        guard isActive, !allBlocks.isEmpty else { return }
        let prevBlockIdx = max(0, currentBlockIndex - 1)
        jumpToBlock(index: prevBlockIdx)
    }

    func jumpToBlock(index: Int) {
        guard index >= 0 && index < allBlocks.count else { return }
        queue = SpeechTextCleaner.buildQueue(blocks: allBlocks, mode: languageMode, startingAtBlockIndex: index)
        guard !queue.isEmpty else { return }
        queueIndex = 0
        isPaused = false
        speakCurrentQueueItem()
    }

    func stop() {
        isCancellingInternally = true
        synthesizer.stopSpeaking(at: .immediate)
        isCancellingInternally = false

        isActive = false
        isPlaying = false
        isPaused = false
        currentBlockId = nil
        currentLanguage = nil
        queue = []
        queueIndex = 0
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepRemainingSeconds = nil
        sleepTimerOption = .off
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Internal Playback Engine

    private func rebuildQueueKeepingCurrentBlock() {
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
            isCancellingInternally = true
            synthesizer.stopSpeaking(at: .immediate)
            isCancellingInternally = false
            let item = queue[0]
            currentBlockId = item.blockId
            currentBlockIndex = item.blockIndex
            currentLanguage = item.language
        }
    }

    private func restartCurrentItem() {
        guard isActive, queueIndex >= 0 && queueIndex < queue.count else { return }
        speakCurrentQueueItem()
    }

    private func speakCurrentQueueItem() {
        guard queueIndex >= 0 && queueIndex < queue.count else {
            handleQueueCompleted()
            return
        }

        isCancellingInternally = true
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isCancellingInternally = false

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

    private func handleQueueCompleted() {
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

    private func resolveVoice(for language: SpeechLanguage) -> AVSpeechSynthesisVoice? {
        switch language {
        case .en:
            if !selectedEnglishVoiceId.isEmpty,
               let chosen = AVSpeechSynthesisVoice(identifier: selectedEnglishVoiceId) {
                return chosen
            }
            // Prefer enhanced/premium en-GB or en-US
            let preferredLocales = ["en-GB", "en-US"]
            for locale in preferredLocales {
                if let best = englishVoices.first(where: { $0.language == locale }) {
                    return best
                }
            }
            return englishVoices.first ?? AVSpeechSynthesisVoice(language: "en-US")

        case .zh:
            if !selectedChineseVoiceId.isEmpty,
               let chosen = AVSpeechSynthesisVoice(identifier: selectedChineseVoiceId) {
                return chosen
            }
            if let best = chineseVoices.first(where: { $0.language == "zh-CN" }) {
                return best
            }
            return chineseVoices.first ?? AVSpeechSynthesisVoice(language: "zh-CN")
        }
    }

    // MARK: - Audio Session & Lock Screen Controls

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetoothA2DP, .duckOthers])
            try session.setActive(true)
        } catch {
            // Non-fatal in simulator environments without audio hardware
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if let self, self.isActive && !self.isPlaying {
                    self.togglePlayPause()
                }
            }
            return .success
        }

        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if let self, self.isActive && self.isPlaying {
                    self.togglePlayPause()
                }
            }
            return .success
        }

        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.togglePlayPause()
            }
            return .success
        }

        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.skipToNextBlock()
            }
            return .success
        }

        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.skipToPreviousBlock()
            }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentChapterTitle.isEmpty ? currentBookTitle : currentChapterTitle,
            MPMediaItemPropertyAlbumTitle: currentBookTitle,
            MPMediaItemPropertyArtist: currentAuthor,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? speedMultiplier : 0.0
        ]
        if totalBlocks > 0 {
            info[MPNowPlayingInfoPropertyChapterNumber] = currentBlockIndex + 1
            info[MPNowPlayingInfoPropertyChapterCount] = totalBlocks
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func configureSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepRemainingSeconds = nil

        guard sleepTimerOption.rawValue > 0 else { return }
        var remaining = sleepTimerOption.rawValue * 60
        sleepRemainingSeconds = remaining

        sleepTimerTask = Task { [weak self] in
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                remaining -= 1
                self?.sleepRemainingSeconds = remaining
            }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }
}

extension SpeechPlaybackManager: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.isActive, !self.isCancellingInternally else { return }
            self.queueIndex += 1
            self.speakCurrentQueueItem()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if !self.isCancellingInternally {
                self.isPlaying = false
            }
        }
    }
}
