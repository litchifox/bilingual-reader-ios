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

struct SpeechSettingsSheet: View {
    @Bindable var speechManager: SpeechPlaybackManager
    var bookAudioTracks: [BookAudioTrack] = []
    var downloadingTrackId: String? = nil
    var isTrackCached: ((BookAudioTrack) -> Bool)? = nil
    var onPlayHostedTrack: ((BookAudioTrack) -> Void)? = nil
    var onCacheHostedTrack: ((BookAudioTrack) -> Void)? = nil
    var onSwitchToSystemTTS: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var showVoiceGuide = false

    private let speedPresets: [Double] = [0.75, 0.9, 1.0, 1.15, 1.3, 1.5]

    var body: some View {
        NavigationStack {
            Form {
                // High-quality offline voice download prompt & guide entry
                Section {
                    Button {
                        showVoiceGuide = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: speechManager.needsHighQualityVoiceDownload ? "waveform.badge.exclamationmark" : "checkmark.seal.fill")
                                .font(.title3)
                                .foregroundStyle(speechManager.needsHighQualityVoiceDownload ? .orange : .green)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(speechManager.needsHighQualityVoiceDownload ? "提升音质：下载官方高音质离线语音包" : "已启用高音质离线语音包（查看指引）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(voiceSummaryLine)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("音质优化指引")
                }

                // GitHub hosted audio tracks section
                Section {
                    Toggle("有托管音频时优先直接播放", isOn: $speechManager.preferHostedAudio)

                    if speechManager.activeSource == .hostedAudio, let onSwitchToSystemTTS {
                        Button {
                            onSwitchToSystemTTS()
                        } label: {
                            Label("切换回系统 TTS 逐段朗读", systemImage: "text.bubble")
                        }
                    }

                    if bookAudioTracks.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("本书暂未发现 GitHub 托管音频")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("将 MP3/M4A 放入仓库的 <书名目录>/audio/ 或 dist/audio/ 并刷新书架，即可直接流式播放或离线缓存。")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    } else {
                        ForEach(bookAudioTracks) { track in
                            hostedTrackRow(track)
                        }
                    }
                } header: {
                    Text("GitHub 托管音频（\(bookAudioTracks.count)）")
                }

                Section("朗读语言") {
                    Picker("朗读模式", selection: $speechManager.languageMode) {
                        ForEach(SpeechLanguageMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("语速")
                            Spacer()
                            Text(String(format: "%.2gx", speechManager.speedMultiplier))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $speechManager.speedMultiplier, in: 0.70...1.50, step: 0.05)

                        HStack(spacing: 6) {
                            ForEach(speedPresets, id: \.self) { preset in
                                Button {
                                    speechManager.speedMultiplier = preset
                                } label: {
                                    Text(String(format: "%.2gx", preset))
                                        .font(.caption2.monospacedDigit())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(
                                            abs(speechManager.speedMultiplier - preset) < 0.03
                                            ? Color.accentColor.opacity(0.18)
                                            : Color(.secondarySystemFill),
                                            in: RoundedRectangle(cornerRadius: 6)
                                        )
                                        .foregroundStyle(
                                            abs(speechManager.speedMultiplier - preset) < 0.03
                                            ? Color.accentColor
                                            : .primary
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("语速调节")
                }

                Section {
                    Picker("英文音色", selection: $speechManager.selectedEnglishVoiceId) {
                        Text("自动优选（高音质优先）").tag("")
                        ForEach(speechManager.englishVoices, id: \.identifier) { voice in
                            Text("\(voice.name) (\(voice.language))\(qualityBadge(voice.quality))")
                                .tag(voice.identifier)
                        }
                    }

                    Picker("中文音色", selection: $speechManager.selectedChineseVoiceId) {
                        Text("自动优选（高音质优先）").tag("")
                        ForEach(speechManager.chineseVoices, id: \.identifier) { voice in
                            Text("\(voice.name) (\(voice.language))\(qualityBadge(voice.quality))")
                                .tag(voice.identifier)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            speechManager.previewVoice(language: .en)
                        } label: {
                            Label("试听英文", systemImage: "play.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            speechManager.previewVoice(language: .zh)
                        } label: {
                            Label("试听中文", systemImage: "play.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            speechManager.refreshVoiceCatalog()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("刷新已安装音色")
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("系统离线音色")
                }

                Section("睡眠定时") {
                    Picker("定时停止", selection: $speechManager.sleepTimerOption) {
                        ForEach(SleepTimerOption.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                }
            }
            .navigationTitle("语音朗读与音频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        speechManager.stopPreview()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showVoiceGuide) {
                VoiceQualityGuideSheet(speechManager: speechManager)
            }
            .onDisappear {
                speechManager.stopPreview()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func hostedTrackRow(_ track: BookAudioTrack) -> some View {
        let isPlayingThis = speechManager.activeSource == .hostedAudio && speechManager.activeAudioTrack?.id == track.id
        let cached = isTrackCached?(track) ?? track.isDownloaded
        let isDownloading = downloadingTrackId == track.id

        return HStack(spacing: 10) {
            Button {
                onPlayHostedTrack?(track)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isPlayingThis ? "speaker.wave.2.fill" : "play.circle.fill")
                        .foregroundStyle(isPlayingThis ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(isPlayingThis ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(track.languageBadge)
                                .font(.caption2.bold())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                            Text(cached ? "已离线缓存" : "在线直播")
                                .font(.caption2)
                                .foregroundStyle(cached ? .green : .secondary)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            if isDownloading {
                ProgressView()
                    .controlSize(.small)
            } else if !cached, let onCacheHostedTrack {
                Button {
                    onCacheHostedTrack(track)
                } label: {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("缓存离线听")
            } else if cached {
                Image(systemName: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
            }
        }
        .padding(.vertical, 2)
    }

    private var voiceSummaryLine: String {
        let enText = speechManager.activeEnglishVoice.map {
            "英：\($0.name)(\(SpeechPlaybackManager.qualityLabel(for: $0.quality)))"
        } ?? "英：未检测"
        let zhText = speechManager.activeChineseVoice.map {
            "中：\($0.name)(\(SpeechPlaybackManager.qualityLabel(for: $0.quality)))"
        } ?? "中：未检测"
        return "\(enText) · \(zhText)"
    }

    private func qualityBadge(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium: return " · 极致"
        case .enhanced: return " · 增强"
        default: return ""
        }
    }
}
