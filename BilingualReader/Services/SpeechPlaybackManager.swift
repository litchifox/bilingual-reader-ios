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

enum AudioPlaybackSource: String, Sendable {
    case systemTTS
    case hostedAudio
}

struct VoiceRankingCandidate: Equatable, Sendable {
    let identifier: String
    let language: String
    let name: String
    let qualityRawValue: Int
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
    private static let preferHostedAudioKey = "com.litchifox.bilingualreader.speech.preferHostedAudio.v1"
    private static let audioPositionsKey = "com.litchifox.bilingualreader.speech.audioPositions.v1"

    private let synthesizer = AVSpeechSynthesizer()
    private let previewSynthesizer = AVSpeechSynthesizer()
    private let defaults: UserDefaults

    private(set) var activeSource: AudioPlaybackSource = .systemTTS
    private(set) var isActive = false
    private(set) var isPlaying = false
    private(set) var isPaused = false

    private(set) var currentBookTitle: String = ""
    private(set) var currentChapterTitle: String = ""
    private(set) var currentAuthor: String = ""

    // System TTS state
    private(set) var currentBlockId: String?
    private(set) var currentBlockIndex: Int = 0
    private(set) var totalBlocks: Int = 0
    private(set) var currentLanguage: SpeechLanguage?
    private(set) var voiceCatalogVersion: Int = 0

    // Hosted audio (AVPlayer) state
    private(set) var activeAudioTrack: BookAudioTrack?
    private(set) var activeAudioIsLocal: Bool = false
    private(set) var audioCurrentTime: Double = 0
    private(set) var audioDuration: Double = 0
    private(set) var isAudioBuffering: Bool = false
    private(set) var audioErrorMessage: String?

    var preferHostedAudio: Bool {
        didSet {
            defaults.set(preferHostedAudio, forKey: Self.preferHostedAudioKey)
        }
    }

    var speedMultiplier: Double {
        didSet {
            defaults.set(speedMultiplier, forKey: Self.speedKey)
            if isActive && isPlaying {
                if activeSource == .hostedAudio {
                    audioPlayer?.rate = Float(speedMultiplier)
                    updateNowPlayingInfo()
                } else {
                    restartCurrentItem()
                }
            }
        }
    }

    var languageMode: SpeechLanguageMode {
        didSet {
            defaults.set(languageMode.rawValue, forKey: Self.langModeKey)
            if isActive && activeSource == .systemTTS {
                rebuildQueueKeepingCurrentBlock()
            }
        }
    }

    var selectedEnglishVoiceId: String {
        didSet {
            defaults.set(selectedEnglishVoiceId, forKey: Self.enVoiceKey)
            if isActive && activeSource == .systemTTS && isPlaying && currentLanguage == .en {
                restartCurrentItem()
            }
        }
    }

    var selectedChineseVoiceId: String {
        didSet {
            defaults.set(selectedChineseVoiceId, forKey: Self.zhVoiceKey)
            if isActive && activeSource == .systemTTS && isPlaying && currentLanguage == .zh {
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

    private var audioPlayer: AVPlayer?
    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var lastPersistedAudioTick: Double = -10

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

        if defaults.object(forKey: Self.preferHostedAudioKey) != nil {
            self.preferHostedAudio = defaults.bool(forKey: Self.preferHostedAudioKey)
        } else {
            self.preferHostedAudio = true
        }

        self.selectedEnglishVoiceId = defaults.string(forKey: Self.enVoiceKey) ?? ""
        self.selectedChineseVoiceId = defaults.string(forKey: Self.zhVoiceKey) ?? ""

        super.init()
        synthesizer.delegate = self
        configureRemoteCommands()
    }

    // MARK: - Available Voices & Quality Diagnostics

    func refreshVoiceCatalog() {
        voiceCatalogVersion += 1
    }

    var englishVoices: [AVSpeechSynthesisVoice] {
        _ = voiceCatalogVersion
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("en") }
            .sorted { lhs, rhs in
                if lhs.quality != rhs.quality { return lhs.quality.rawValue > rhs.quality.rawValue }
                if lhs.language != rhs.language { return lhs.language < rhs.language }
                return lhs.name < rhs.name
            }
    }

    var chineseVoices: [AVSpeechSynthesisVoice] {
        _ = voiceCatalogVersion
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("zh") }
            .sorted { lhs, rhs in
                if lhs.quality != rhs.quality { return lhs.quality.rawValue > rhs.quality.rawValue }
                if lhs.language != rhs.language { return lhs.language < rhs.language }
                return lhs.name < rhs.name
            }
    }

    var hasHighQualityEnglishVoice: Bool {
        englishVoices.contains { $0.quality == .enhanced || $0.quality == .premium }
    }

    var hasHighQualityChineseVoice: Bool {
        chineseVoices.contains { $0.quality == .enhanced || $0.quality == .premium }
    }

    var needsHighQualityVoiceDownload: Bool {
        !hasHighQualityEnglishVoice || !hasHighQualityChineseVoice
    }

    var activeEnglishVoice: AVSpeechSynthesisVoice? {
        resolveVoice(for: .en)
    }

    var activeChineseVoice: AVSpeechSynthesisVoice? {
        resolveVoice(for: .zh)
    }

    static func qualityLabel(for quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium: return "极致"
        case .enhanced: return "增强"
        default: return "标准"
        }
    }

    /// Selects the highest-quality voice first (premium > enhanced > default), then preferred locale order.
    nonisolated static func pickBestVoiceIdentifier(
        from candidates: [VoiceRankingCandidate],
        preferredLocales: [String]
    ) -> String? {
        guard !candidates.isEmpty else { return nil }
        let sorted = candidates.sorted { lhs, rhs in
            if lhs.qualityRawValue != rhs.qualityRawValue {
                return lhs.qualityRawValue > rhs.qualityRawValue
            }
            let lPref = preferredLocales.firstIndex(of: lhs.language) ?? preferredLocales.count
            let rPref = preferredLocales.firstIndex(of: rhs.language) ?? preferredLocales.count
            if lPref != rPref {
                return lPref < rPref
            }
            return lhs.name < rhs.name
        }
        return sorted.first?.identifier
    }

    func previewVoice(language: SpeechLanguage) {
        activateAudioSession()
        if previewSynthesizer.isSpeaking {
            previewSynthesizer.stopSpeaking(at: .immediate)
        }
        let sample: String
        switch language {
        case .en:
            sample = "Animals are happy so long as they have health and enough to eat."
        case .zh:
            sample = "在现代世界里，人理应感到幸福，生活应当充满兴致与从容。"
        }
        let utterance = AVSpeechUtterance(string: sample)
        utterance.voice = resolveVoice(for: language)
        utterance.rate = SpeechTextCleaner.avSpeechRate(forSpeedMultiplier: speedMultiplier)
        previewSynthesizer.speak(utterance)
    }

    func stopPreview() {
        if previewSynthesizer.isSpeaking {
            previewSynthesizer.stopSpeaking(at: .immediate)
        }
    }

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

    // MARK: - GitHub Hosted Audio Playback (AVPlayer)

    func startHostedAudio(
        bookTitle: String,
        chapterTitle: String,
        author: String,
        track: BookAudioTrack,
        url: URL,
        headers: [String: String] = [:],
        isLocal: Bool
    ) {
        stopTTSInternally()
        stopPreview()
        teardownAudioPlayer(savePosition: true)

        activeSource = .hostedAudio
        currentBookTitle = bookTitle
        currentChapterTitle = chapterTitle.isEmpty ? track.title : chapterTitle
        currentAuthor = author
        activeAudioTrack = track
        activeAudioIsLocal = isLocal
        audioErrorMessage = nil
        audioCurrentTime = 0
        audioDuration = track.durationSeconds ?? 0
        isAudioBuffering = !isLocal
        currentBlockId = nil
        currentLanguage = nil
        lastPersistedAudioTick = -10

        activateAudioSession()

        let asset: AVURLAsset
        if !isLocal && !headers.isEmpty {
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        } else {
            asset = AVURLAsset(url: url)
        }
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain

        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        audioPlayer = player

        // Observe readiness / errors
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeSource == .hostedAudio else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isAudioBuffering = false
                    let dur = observedItem.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self.audioDuration = dur
                    }
                    let savedPos = self.savedAudioPosition(for: track.id)
                    if savedPos > 2 && (self.audioDuration <= 0 || savedPos < self.audioDuration - 4) {
                        let target = CMTime(seconds: savedPos, preferredTimescale: 600)
                        player.seek(to: target)
                        self.audioCurrentTime = savedPos
                    }
                    self.updateNowPlayingInfo()
                case .failed:
                    self.isAudioBuffering = false
                    self.isPlaying = false
                    self.isPaused = true
                    self.audioErrorMessage = observedItem.error?.localizedDescription ?? "音频加载失败，请检查网络或仓库 Token 权限"
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        // Observe periodic progress
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            Task { @MainActor [weak self] in
                guard let self, self.activeSource == .hostedAudio else { return }
                let secs = cmTime.seconds
                if secs.isFinite && secs >= 0 {
                    self.audioCurrentTime = secs
                    if abs(secs - self.lastPersistedAudioTick) >= 5 {
                        self.lastPersistedAudioTick = secs
                        self.saveAudioPosition(secs, for: track.id)
                    }
                }
                if let dur = player.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    self.audioDuration = dur
                }
                self.isAudioBuffering = (player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                self.updateNowPlayingInfo()
            }
        }

        // Observe chapter / track completion
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeSource == .hostedAudio else { return }
                self.clearSavedAudioPosition(for: track.id)
                self.handleQueueCompleted()
            }
        }

        isActive = true
        isPlaying = true
        isPaused = false
        player.playImmediately(atRate: Float(speedMultiplier))
        updateNowPlayingInfo()
    }

    func seekHostedAudio(to seconds: Double) {
        guard activeSource == .hostedAudio, let player = audioPlayer else { return }
        let upper = audioDuration > 0 ? audioDuration : max(seconds, 0)
        let clamped = max(0, min(seconds, upper))
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        audioCurrentTime = clamped
        if let trackId = activeAudioTrack?.id {
            saveAudioPosition(clamped, for: trackId)
        }
        updateNowPlayingInfo()
    }

    func skipHostedAudio(by deltaSeconds: Double) {
        seekHostedAudio(to: audioCurrentTime + deltaSeconds)
    }

    // MARK: - Unified Playback Controls

    func togglePlayPause() {
        guard isActive else { return }
        if activeSource == .hostedAudio {
            guard let player = audioPlayer else { return }
            if isPlaying {
                player.pause()
                isPlaying = false
                isPaused = true
                if let trackId = activeAudioTrack?.id {
                    saveAudioPosition(audioCurrentTime, for: trackId)
                }
            } else {
                audioErrorMessage = nil
                player.playImmediately(atRate: Float(speedMultiplier))
                isPlaying = true
                isPaused = false
            }
            updateNowPlayingInfo()
            return
        }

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
        guard isActive else { return }
        if activeSource == .hostedAudio {
            skipHostedAudio(by: 15)
            return
        }
        guard !allBlocks.isEmpty else { return }
        let nextBlockIdx = currentBlockIndex + 1
        if nextBlockIdx < allBlocks.count {
            jumpToBlock(index: nextBlockIdx)
        } else {
            onChapterFinished?()
        }
    }

    func skipToPreviousBlock() {
        guard isActive else { return }
        if activeSource == .hostedAudio {
            skipHostedAudio(by: -15)
            return
        }
        guard !allBlocks.isEmpty else { return }
        let prevBlockIdx = max(0, currentBlockIndex - 1)
        jumpToBlock(index: prevBlockIdx)
    }

    func jumpToBlock(index: Int) {
        guard activeSource == .systemTTS, index >= 0 && index < allBlocks.count else { return }
        queue = SpeechTextCleaner.buildQueue(blocks: allBlocks, mode: languageMode, startingAtBlockIndex: index)
        guard !queue.isEmpty else { return }
        queueIndex = 0
        isPaused = false
        speakCurrentQueueItem()
    }

    func stop() {
        stopTTSInternally()
        stopPreview()
        teardownAudioPlayer(savePosition: true)

        isActive = false
        isPlaying = false
        isPaused = false
        currentBlockId = nil
        currentLanguage = nil
        activeAudioTrack = nil
        activeAudioIsLocal = false
        audioCurrentTime = 0
        audioDuration = 0
        isAudioBuffering = false
        audioErrorMessage = nil
        queue = []
        queueIndex = 0
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepRemainingSeconds = nil
        sleepTimerOption = .off
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Internal Engines

    private func stopTTSInternally() {
        isCancellingInternally = true
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isCancellingInternally = false
    }

    private func teardownAudioPlayer(savePosition: Bool) {
        if savePosition, let trackId = activeAudioTrack?.id, audioCurrentTime > 2 {
            saveAudioPosition(audioCurrentTime, for: trackId)
        }
        if let token = timeObserverToken, let player = audioPlayer {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        audioPlayer?.pause()
        audioPlayer = nil
    }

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
            stopTTSInternally()
            let item = queue[0]
            currentBlockId = item.blockId
            currentBlockIndex = item.blockIndex
            currentLanguage = item.language
        }
    }

    private func restartCurrentItem() {
        guard isActive, activeSource == .systemTTS, queueIndex >= 0 && queueIndex < queue.count else { return }
        speakCurrentQueueItem()
    }

    private func speakCurrentQueueItem() {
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

    // MARK: - Hosted Audio Position Persistence

    private func savedAudioPosition(for trackId: String) -> Double {
        let dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        return dict[trackId] ?? 0
    }

    private func saveAudioPosition(_ seconds: Double, for trackId: String) {
        var dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        dict[trackId] = seconds
        defaults.set(dict, forKey: Self.audioPositionsKey)
    }

    private func clearSavedAudioPosition(for trackId: String) {
        var dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        dict.removeValue(forKey: trackId)
        defaults.set(dict, forKey: Self.audioPositionsKey)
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
        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [15]
        center.changePlaybackPositionCommand.isEnabled = true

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

        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.skipToNextBlock()
            }
            return .success
        }

        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.skipToPreviousBlock()
            }
            return .success
        }

        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in
                self?.seekHostedAudio(to: posEvent.positionTime)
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
        if activeSource == .hostedAudio {
            if audioDuration > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = audioDuration
            }
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = audioCurrentTime
        } else if totalBlocks > 0 {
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
            guard let self, self.isActive, self.activeSource == .systemTTS, !self.isCancellingInternally else { return }
            self.queueIndex += 1
            self.speakCurrentQueueItem()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if !self.isCancellingInternally && self.activeSource == .systemTTS {
                self.isPlaying = false
            }
        }
    }
}
