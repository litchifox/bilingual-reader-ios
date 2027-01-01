import AVFoundation
import Foundation

extension SpeechPlaybackManager {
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

    func teardownAudioPlayer(savePosition: Bool) {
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

    // MARK: - Hosted Audio Position Persistence

    func savedAudioPosition(for trackId: String) -> Double {
        let dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        return dict[trackId] ?? 0
    }

    func saveAudioPosition(_ seconds: Double, for trackId: String) {
        var dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        dict[trackId] = seconds
        defaults.set(dict, forKey: Self.audioPositionsKey)
    }

    func clearSavedAudioPosition(for trackId: String) {
        var dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        dict.removeValue(forKey: trackId)
        defaults.set(dict, forKey: Self.audioPositionsKey)
    }

}
