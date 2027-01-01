import AVFoundation
import Foundation
import MediaPlayer
import Observation

@MainActor
@Observable
final class SpeechPlaybackManager: NSObject {
    private static let speedKey = "com.litchifox.bilingualreader.speech.speed.v1"
    private static let enVoiceKey = "com.litchifox.bilingualreader.speech.enVoice.v1"
    private static let zhVoiceKey = "com.litchifox.bilingualreader.speech.zhVoice.v1"
    private static let langModeKey = "com.litchifox.bilingualreader.speech.langMode.v1"
    private static let preferHostedAudioKey = "com.litchifox.bilingualreader.speech.preferHostedAudio.v1"
    static let audioPositionsKey = "com.litchifox.bilingualreader.speech.audioPositions.v1"

    let synthesizer = AVSpeechSynthesizer()
    let previewSynthesizer = AVSpeechSynthesizer()
    let defaults: UserDefaults

    var activeSource: AudioPlaybackSource = .systemTTS
    var isActive = false
    var isPlaying = false
    var isPaused = false

    var currentBookTitle: String = ""
    var currentChapterTitle: String = ""
    var currentAuthor: String = ""

    // System TTS state
    var currentBlockId: String?
    var currentBlockIndex: Int = 0
    var totalBlocks: Int = 0
    var currentLanguage: SpeechLanguage?
    var voiceCatalogVersion: Int = 0

    // Hosted audio (AVPlayer) state
    var activeAudioTrack: BookAudioTrack?
    var activeAudioIsLocal: Bool = false
    var audioCurrentTime: Double = 0
    var audioDuration: Double = 0
    var isAudioBuffering: Bool = false
    var audioErrorMessage: String?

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
    var sleepRemainingSeconds: Int?

    /// Invoked when the current chapter finishes so the reader can auto-advance to the next chapter.
    var onChapterFinished: (() -> Void)?

    var allBlocks: [SpeakableBlock] = []
    var queue: [SpeechQueueItem] = []
    var queueIndex: Int = 0
    var isCancellingInternally = false
    var sleepTimerTask: Task<Void, Never>?

    var audioPlayer: AVPlayer?
    var timeObserverToken: Any?
    var statusObservation: NSKeyValueObservation?
    var endObserver: NSObjectProtocol?
    var lastPersistedAudioTick: Double = -10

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
