import AVFoundation
import Foundation

/// Encapsulates AVPlayer lifecycle, observers, seeking, and per-track resume position persistence.
@MainActor
final class HostedAudioEngine {
    private static let audioPositionsKey = "com.litchifox.bilingualreader.speech.audioPositions.v1"

    private let defaults: UserDefaults
    private var player: AVPlayer?
    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var lastPersistedTick: Double = -10

    var hasActivePlayer: Bool { player != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func play(
        trackId: String,
        url: URL,
        headers: [String: String],
        isLocal: Bool,
        rate: Float,
        onReady: @escaping @MainActor (_ duration: Double?, _ resumedPosition: Double?) -> Void,
        onProgress: @escaping @MainActor (_ currentTime: Double, _ duration: Double?, _ isBuffering: Bool) -> Void,
        onFailed: @escaping @MainActor (_ message: String) -> Void,
        onEnded: @escaping @MainActor () -> Void
    ) {
        teardown(savePosition: false, trackId: nil, currentTime: 0)
        lastPersistedTick = -10

        let asset: AVURLAsset
        if !isLocal && !headers.isEmpty {
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        } else {
            asset = AVURLAsset(url: url)
        }
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        self.player = avPlayer

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self, self.player === avPlayer else { return }
                switch observedItem.status {
                case .readyToPlay:
                    let rawDur = observedItem.duration.seconds
                    let validDur = (rawDur.isFinite && rawDur > 0) ? rawDur : nil
                    let savedPos = self.savedPosition(for: trackId)
                    var resumedPos: Double?
                    if savedPos > 2 && (validDur == nil || savedPos < (validDur ?? 0) - 4) {
                        let target = CMTime(seconds: savedPos, preferredTimescale: 600)
                        avPlayer.seek(to: target)
                        resumedPos = savedPos
                    }
                    onReady(validDur, resumedPos)
                case .failed:
                    let msg = observedItem.error?.localizedDescription ?? "音频加载失败，请检查网络或仓库 Token 权限"
                    onFailed(msg)
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            Task { @MainActor [weak self] in
                guard let self, self.player === avPlayer else { return }
                let secs = cmTime.seconds
                let validSecs = (secs.isFinite && secs >= 0) ? secs : nil
                if let validSecs, abs(validSecs - self.lastPersistedTick) >= 5 {
                    self.lastPersistedTick = validSecs
                    self.savePosition(validSecs, for: trackId)
                }
                let rawDur = avPlayer.currentItem?.duration.seconds
                let validDur = (rawDur != nil && rawDur!.isFinite && rawDur! > 0) ? rawDur : nil
                let isBuffering = (avPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                if let validSecs {
                    onProgress(validSecs, validDur, isBuffering)
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.player === avPlayer else { return }
                self.clearSavedPosition(for: trackId)
                onEnded()
            }
        }

        avPlayer.playImmediately(atRate: rate)
    }

    func pause(saveCurrentTime seconds: Double, for trackId: String?) {
        player?.pause()
        if let trackId {
            savePosition(seconds, for: trackId)
        }
    }

    func resume(atRate rate: Float) {
        player?.playImmediately(atRate: rate)
    }

    func setRate(_ rate: Float) {
        player?.rate = rate
    }

    func seek(to seconds: Double, duration: Double, trackId: String?) -> Double? {
        guard let player else { return nil }
        let upper = duration > 0 ? duration : max(seconds, 0)
        let clamped = max(0, min(seconds, upper))
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        if let trackId {
            savePosition(clamped, for: trackId)
        }
        return clamped
    }

    func teardown(savePosition shouldSave: Bool, trackId: String?, currentTime: Double) {
        if shouldSave, let trackId, currentTime > 2 {
            savePosition(currentTime, for: trackId)
        }
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
    }

    func savedPosition(for trackId: String) -> Double {
        let dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        return dict[trackId] ?? 0
    }

    func savePosition(_ seconds: Double, for trackId: String) {
        var dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        dict[trackId] = seconds
        defaults.set(dict, forKey: Self.audioPositionsKey)
    }

    func clearSavedPosition(for trackId: String) {
        var dict = defaults.dictionary(forKey: Self.audioPositionsKey) as? [String: Double] ?? [:]
        dict.removeValue(forKey: trackId)
        defaults.set(dict, forKey: Self.audioPositionsKey)
    }
}
