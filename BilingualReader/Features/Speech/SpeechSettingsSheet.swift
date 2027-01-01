import AVFoundation
import SwiftUI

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
