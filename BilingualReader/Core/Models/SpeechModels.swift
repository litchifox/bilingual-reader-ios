import AVFoundation
import Foundation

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
