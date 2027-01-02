import AVFoundation
import Foundation

/// Encapsulates AVSpeechSynthesizer playback and voice previewing, isolating delegate callbacks from state management.
@MainActor
final class TTSSpeechEngine: NSObject {
    private let synthesizer = AVSpeechSynthesizer()
    private let previewSynthesizer = AVSpeechSynthesizer()
    private var isCancellingInternally = false

    var onUtteranceFinished: (() -> Void)?
    var onExternalCancel: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(text: String, voice: AVSpeechSynthesisVoice?, rate: Float) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = rate
        utterance.preUtteranceDelay = 0.08
        utterance.postUtteranceDelay = 0.24
        synthesizer.speak(utterance)
    }

    func pause() {
        synthesizer.pauseSpeaking(at: .word)
    }

    func continueSpeaking() -> Bool {
        guard synthesizer.isPaused else { return false }
        return synthesizer.continueSpeaking()
    }

    func stop() {
        isCancellingInternally = true
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isCancellingInternally = false
    }

    func preview(text: String, voice: AVSpeechSynthesisVoice?, rate: Float) {
        stopPreview()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = rate
        previewSynthesizer.speak(utterance)
    }

    func stopPreview() {
        if previewSynthesizer.isSpeaking {
            previewSynthesizer.stopSpeaking(at: .immediate)
        }
    }
}

extension TTSSpeechEngine: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, !self.isCancellingInternally else { return }
            self.onUtteranceFinished?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, !self.isCancellingInternally else { return }
            self.onExternalCancel?()
        }
    }
}
