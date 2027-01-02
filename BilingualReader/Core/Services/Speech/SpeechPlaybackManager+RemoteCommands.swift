import AVFoundation
import Foundation
import MediaPlayer

extension SpeechPlaybackManager {
    // MARK: - Audio Session & Lock Screen Controls

    func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetoothA2DP, .duckOthers])
            try session.setActive(true)
        } catch {
            // Non-fatal in simulator environments without audio hardware
        }
    }

    func configureRemoteCommands() {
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

    func updateNowPlayingInfo() {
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

    func configureSleepTimer() {
        sleepTimer.start(
            minutes: sleepTimerOption.rawValue,
            onTick: { [weak self] remaining in
                self?.sleepRemainingSeconds = remaining
            },
            onExpired: { [weak self] in
                self?.stop()
            }
        )
    }
}
