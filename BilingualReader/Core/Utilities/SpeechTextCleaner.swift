import AVFoundation
import Foundation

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
