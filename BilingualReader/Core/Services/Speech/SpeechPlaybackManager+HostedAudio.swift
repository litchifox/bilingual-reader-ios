import AVFoundation
import Foundation

extension SpeechPlaybackManager {
    // MARK: - GitHub Hosted Audio Playback

    func startHostedAudio(
        bookTitle: String,
        chapterTitle: String,
        author: String,
        track: BookAudioTrack,
        url: URL,
        headers: [String: String] = [:],
        isLocal: Bool
    ) {
        ttsEngine.stop()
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

        activateAudioSession()

        isActive = true
        isPlaying = true
        isPaused = false

        hostedAudioEngine.play(
            trackId: track.id,
            url: url,
            headers: headers,
            isLocal: isLocal,
            rate: Float(speedMultiplier),
            onReady: { [weak self] duration, resumedPos in
                guard let self, self.activeSource == .hostedAudio else { return }
                self.isAudioBuffering = false
                if let duration { self.audioDuration = duration }
                if let resumedPos { self.audioCurrentTime = resumedPos }
                self.updateNowPlayingInfo()
            },
            onProgress: { [weak self] currentTime, duration, isBuffering in
                guard let self, self.activeSource == .hostedAudio else { return }
                self.audioCurrentTime = currentTime
                if let duration { self.audioDuration = duration }
                self.isAudioBuffering = isBuffering
                self.updateNowPlayingInfo()
            },
            onFailed: { [weak self] message in
                guard let self, self.activeSource == .hostedAudio else { return }
                self.isAudioBuffering = false
                self.isPlaying = false
                self.isPaused = true
                self.audioErrorMessage = message
            },
            onEnded: { [weak self] in
                guard let self, self.activeSource == .hostedAudio else { return }
                self.handleQueueCompleted()
            }
        )
        updateNowPlayingInfo()
    }

    func seekHostedAudio(to seconds: Double) {
        guard activeSource == .hostedAudio,
              let clamped = hostedAudioEngine.seek(
                  to: seconds,
                  duration: audioDuration,
                  trackId: activeAudioTrack?.id
              ) else { return }
        audioCurrentTime = clamped
        updateNowPlayingInfo()
    }

    func skipHostedAudio(by deltaSeconds: Double) {
        seekHostedAudio(to: audioCurrentTime + deltaSeconds)
    }

    func teardownAudioPlayer(savePosition: Bool) {
        hostedAudioEngine.teardown(
            savePosition: savePosition,
            trackId: activeAudioTrack?.id,
            currentTime: audioCurrentTime
        )
    }
}
