import AVFoundation
import SwiftUI

struct SpeechPlayerBar: View {
    @Bindable var speechManager: SpeechPlaybackManager
    let palette: ThemePalette
    @State private var showSpeechSettings = false

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(palette.borderColor)
            HStack(spacing: 12) {
                // Language badge + paragraph progress
                HStack(spacing: 6) {
                    Text(speechManager.currentLanguage?.badge ?? "音")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(palette.accentColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(palette.accentColor)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(speechManager.languageMode.label) · \(speechManager.currentBlockIndex + 1)/\(max(1, speechManager.totalBlocks))")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(palette.fgColor)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(String(format: "%.2gx", speechManager.speedMultiplier))
                            if let remaining = speechManager.sleepRemainingSeconds {
                                Text("· 定时 \(formatClock(remaining))")
                            } else if speechManager.sleepTimerOption == .endOfChapter {
                                Text("· 本章后停")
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
                        Image(systemName: "backward.end.fill")
                            .font(.subheadline)
                    }
                    .accessibilityLabel("上一段")

                    Button {
                        speechManager.togglePlayPause()
                    } label: {
                        Image(systemName: speechManager.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(palette.accentColor)
                    }
                    .accessibilityLabel(speechManager.isPlaying ? "暂停朗读" : "继续朗读")

                    Button {
                        speechManager.skipToNextBlock()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.subheadline)
                    }
                    .accessibilityLabel("下一段")

                    Button {
                        showSpeechSettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.subheadline)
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
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial)
        }
        .sheet(isPresented: $showSpeechSettings) {
            SpeechSettingsSheet(speechManager: speechManager)
        }
    }

    private func formatClock(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%02d:%02d", m, s)
    }
}

struct SpeechSettingsSheet: View {
    @Bindable var speechManager: SpeechPlaybackManager
    @Environment(\.dismiss) private var dismiss

    private let speedPresets: [Double] = [0.75, 0.9, 1.0, 1.15, 1.3, 1.5]

    var body: some View {
        NavigationStack {
            Form {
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
                        Text("自动优选（推荐）").tag("")
                        ForEach(speechManager.englishVoices, id: \.identifier) { voice in
                            Text("\(voice.name) (\(voice.language))\(qualityBadge(voice.quality))")
                                .tag(voice.identifier)
                        }
                    }

                    Picker("中文音色", selection: $speechManager.selectedChineseVoiceId) {
                        Text("自动优选（推荐）").tag("")
                        ForEach(speechManager.chineseVoices, id: \.identifier) { voice in
                            Text("\(voice.name) (\(voice.language))\(qualityBadge(voice.quality))")
                                .tag(voice.identifier)
                        }
                    }
                } header: {
                    Text("音色选择")
                } footer: {
                    Text("在 iPhone「设置 → 辅助功能 → 朗读内容 → 声音」中下载增强版或高音质语音后，可在此直接选用。")
                }

                Section("睡眠定时") {
                    Picker("定时停止", selection: $speechManager.sleepTimerOption) {
                        ForEach(SleepTimerOption.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                }
            }
            .navigationTitle("语音朗读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func qualityBadge(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium: return " · 极致"
        case .enhanced: return " · 增强"
        default: return ""
        }
    }
}
