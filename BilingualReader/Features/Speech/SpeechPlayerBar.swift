import AVFoundation
import SwiftUI

struct SpeechPlayerBar: View {
    @Bindable var speechManager: SpeechPlaybackManager
    let palette: ThemePalette
    var bookAudioTracks: [BookAudioTrack] = []
    var downloadingTrackId: String? = nil
    var isTrackCached: ((BookAudioTrack) -> Bool)? = nil
    var onPlayHostedTrack: ((BookAudioTrack) -> Void)? = nil
    var onCacheHostedTrack: ((BookAudioTrack) -> Void)? = nil
    var onSwitchToSystemTTS: (() -> Void)? = nil

    @State private var showSpeechSettings = false
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(palette.borderColor)

            VStack(spacing: 6) {
                if speechManager.activeSource == .hostedAudio && speechManager.audioDuration > 0 {
                    hostedAudioScrubber
                }

                HStack(spacing: 12) {
                    // Badge + status info
                    HStack(spacing: 6) {
                        if speechManager.activeSource == .hostedAudio {
                            HStack(spacing: 3) {
                                Image(systemName: speechManager.activeAudioIsLocal ? "arrow.down.circle.fill" : "cloud.fill")
                                    .font(.system(size: 9))
                                Text(speechManager.activeAudioTrack?.languageBadge ?? "音频")
                            }
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(palette.accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(palette.accentColor)
                        } else {
                            Text(speechManager.currentLanguage?.badge ?? "音")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(palette.accentColor.opacity(0.16), in: Capsule())
                                .foregroundStyle(palette.accentColor)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            if speechManager.activeSource == .hostedAudio {
                                Text(speechManager.activeAudioTrack?.title ?? speechManager.currentChapterTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.fgColor)
                                    .lineLimit(1)
                            } else {
                                Text("\(speechManager.languageMode.label) · \(speechManager.currentBlockIndex + 1)/\(max(1, speechManager.totalBlocks))")
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(palette.fgColor)
                                    .lineLimit(1)
                            }

                            HStack(spacing: 6) {
                                if let err = speechManager.audioErrorMessage {
                                    Text(err)
                                        .foregroundStyle(.red)
                                        .lineLimit(1)
                                } else if speechManager.activeSource == .hostedAudio && speechManager.isAudioBuffering {
                                    Text("正在缓冲 GitHub 音频...")
                                } else {
                                    Text(String(format: "%.2gx", speechManager.speedMultiplier))
                                    if speechManager.activeSource == .hostedAudio {
                                        Text("· \(speechManager.activeAudioIsLocal ? "离线音频" : "云端直播")")
                                    } else if speechManager.needsHighQualityVoiceDownload {
                                        Text("· 可下高音质包")
                                            .foregroundStyle(.orange)
                                    }
                                    if let remaining = speechManager.sleepRemainingSeconds {
                                        Text("· 定时 \(formatClock(remaining))")
                                    } else if speechManager.sleepTimerOption == .endOfChapter {
                                        Text("· 本章后停")
                                    }
                                }
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.mutedColor)
                        }
                    }
                    .onTapGesture {
                        showSpeechSettings = true
                    }

                    Spacer(minLength: 4)

                    // Playback controls
                    HStack(spacing: 14) {
                        Button {
                            speechManager.skipToPreviousBlock()
                        } label: {
                            Image(systemName: speechManager.activeSource == .hostedAudio ? "gobackward.15" : "backward.end.fill")
                                .font(.subheadline)
                        }
                        .accessibilityLabel(speechManager.activeSource == .hostedAudio ? "后退 15 秒" : "上一段")

                        Button {
                            speechManager.togglePlayPause()
                        } label: {
                            if speechManager.activeSource == .hostedAudio && speechManager.isAudioBuffering {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 26, height: 26)
                            } else {
                                Image(systemName: speechManager.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(palette.accentColor)
                            }
                        }
                        .accessibilityLabel(speechManager.isPlaying ? "暂停朗读" : "继续朗读")

                        Button {
                            speechManager.skipToNextBlock()
                        } label: {
                            Image(systemName: speechManager.activeSource == .hostedAudio ? "goforward.15" : "forward.end.fill")
                                .font(.subheadline)
                        }
                        .accessibilityLabel(speechManager.activeSource == .hostedAudio ? "前进 15 秒" : "下一段")

                        Button {
                            showSpeechSettings = true
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.subheadline)
                                if speechManager.activeSource == .systemTTS && speechManager.needsHighQualityVoiceDownload {
                                    Circle()
                                        .fill(Color.orange)
                                        .frame(width: 6, height: 6)
                                        .offset(x: 3, y: -2)
                                }
                            }
                        }
                        .accessibilityLabel("语音设置")

                        Button {
                            speechManager.stop()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(palette.mutedColor)
                        }
                        .accessibilityLabel("停止朗读")
                    }
                    .foregroundStyle(palette.fgColor)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial)
        }
        .sheet(isPresented: $showSpeechSettings) {
            SpeechSettingsSheet(
                speechManager: speechManager,
                bookAudioTracks: bookAudioTracks,
                downloadingTrackId: downloadingTrackId,
                isTrackCached: isTrackCached,
                onPlayHostedTrack: onPlayHostedTrack,
                onCacheHostedTrack: onCacheHostedTrack,
                onSwitchToSystemTTS: onSwitchToSystemTTS
            )
        }
    }

    private var hostedAudioScrubber: some View {
        HStack(spacing: 8) {
            Text(formatClock(Int(isScrubbing ? scrubValue : speechManager.audioCurrentTime)))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(palette.mutedColor)
                .frame(width: 38, alignment: .trailing)

            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubValue : speechManager.audioCurrentTime },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(1, speechManager.audioDuration),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        speechManager.seekHostedAudio(to: scrubValue)
                    }
                }
            )
            .tint(palette.accentColor)

            Text(formatClock(Int(speechManager.audioDuration)))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(palette.mutedColor)
                .frame(width: 38, alignment: .leading)
        }
    }

    private func formatClock(_ seconds: Int) -> String {
        let safe = max(0, seconds)
        let m = safe / 60
        let s = safe % 60
        return String(format: "%02d:%02d", m, s)
    }
}
