import AVFoundation
import Foundation
import MediaPlayer

extension SpeechPlaybackManager {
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

}
