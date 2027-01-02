import AVFoundation
import Foundation
import MediaPlayer

extension SpeechPlaybackManager {
    func togglePlayPause() {
        guard isActive else { return }
        if activeSource == .hostedAudio {
            guard hostedAudioEngine.hasActivePlayer else { return }
            if isPlaying {
                hostedAudioEngine.pause(saveCurrentTime: audioCurrentTime, for: activeAudioTrack?.id)
                isPlaying = false
                isPaused = true
            } else {
                audioErrorMessage = nil
                hostedAudioEngine.resume(atRate: Float(speedMultiplier))
                isPlaying = true
                isPaused = false
            }
            updateNowPlayingInfo()
            return
        }

        if isPlaying {
            ttsEngine.pause()
            isPlaying = false
            isPaused = true
            updateNowPlayingInfo()
        } else if isPaused {
            if ttsEngine.continueSpeaking() {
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
        sleepTimer.cancel { [weak self] _ in
            self?.sleepRemainingSeconds = nil
        }
        sleepTimerOption = .off
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

}
