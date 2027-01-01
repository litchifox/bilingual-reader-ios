import AVFoundation
import Foundation

extension SpeechPlaybackManager {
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
}
