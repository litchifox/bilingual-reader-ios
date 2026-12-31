import AVFoundation
import SwiftUI
import UIKit

struct VoiceQualityGuideSheet: View {
    @Bindable var speechManager: SpeechPlaybackManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var refreshedNotice = false

    var body: some View {
        NavigationStack {
            List {
                // Live installed voice diagnostics
                Section("当前设备离线音质检测") {
                    voiceStatusRow(
                        languageTitle: "英文语音包",
                        hasHighQuality: speechManager.hasHighQualityEnglishVoice,
                        activeVoice: speechManager.activeEnglishVoice,
                        onPreview: { speechManager.previewVoice(language: .en) }
                    )

                    voiceStatusRow(
                        languageTitle: "中文语音包",
                        hasHighQuality: speechManager.hasHighQualityChineseVoice,
                        activeVoice: speechManager.activeChineseVoice,
                        onPreview: { speechManager.previewVoice(language: .zh) }
                    )

                    HStack(spacing: 10) {
                        Button {
                            openSystemSettings()
                        } label: {
                            Label("前往系统设置", systemImage: "gearshape.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            speechManager.refreshVoiceCatalog()
                            refreshedNotice = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                refreshedNotice = false
                            }
                        } label: {
                            Label(refreshedNotice ? "已刷新" : "刷新音色", systemImage: refreshedNotice ? "checkmark" : "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }

                // Step-by-step Apple offline neural voice pack instructions
                Section {
                    guideStep(
                        number: "1",
                        title: "打开语音包管理页面",
                        detail: "在 iPhone「设置」→「辅助功能」→「朗读内容」（iOS 18+ 为「朗读与语音」）→「声音」中进入。"
                    )
                    guideStep(
                        number: "2",
                        title: "下载高音质英文离线包（免费，约 150–300MB）",
                        detail: "进入「英语」→「英语（美国）」或「英语（英国）」，优先下载标注「极致 (Premium)」或「增强 (Enhanced)」的神经语音：\n• 美式推荐：Ava (Premium)、Zoe (Premium)、Evan (Enhanced)、Samantha (Enhanced)\n• 英式推荐：Serena (Premium)、Stephanie (Enhanced)、Daniel (Enhanced)"
                    )
                    guideStep(
                        number: "3",
                        title: "下载高音质中文离线包（免费，约 120–250MB）",
                        detail: "进入「中文」→「中文（中国大陆）」，优先下载标注「增强」的离线包：\n• 推荐：婷婷（增强版）、善怡（增强版）、李丽（增强版）\n• 如偏好台湾腔：美嘉（增强版）"
                    )
                    guideStep(
                        number: "4",
                        title: "返回 App 自动生效",
                        detail: "下载完成后回到本页点「刷新音色」，默认「自动优选」会优先选用「极致 / 增强」语音，全程离线、零流量。"
                    )
                } header: {
                    Text("下载 Apple 官方高音质离线语音包")
                } footer: {
                    Text("iOS 默认仅预装约 15MB 的压缩标准语音（机械感较重）。下载官方增强/极致离线包后，朗读自然度会有质的提升。")
                }

                // GitHub hosted audio convention guide
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("如果希望获得接近播客 / AI 大模型（如 Edge-TTS、CosyVoice、OpenAI TTS、ElevenLabs）的专业听书体验，可将预生成音频直接放入 GitHub 书库：")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Text("""
                        <book-slug>/
                          dist/
                            book.json
                            audio/
                              01-chapter-slug.mp3
                              01-chapter-slug.en.m4a
                              01-chapter-slug.zh.m4a
                              manifest.json  (可选，支持外链/Release)
                        """)
                        .font(.system(.caption, design: .monospaced))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))

                        Text("在书架下拉刷新同步后，App 会自动识别各章节音频并直接流式播放，也支持一键离线缓存。支持 .mp3 / .m4a / .aac / .wav 格式。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("进阶：直接播放 GitHub 托管高质量音频")
                }
            }
            .navigationTitle("提升语音质量指引")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        speechManager.stopPreview()
                        dismiss()
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    speechManager.refreshVoiceCatalog()
                }
            }
            .onDisappear {
                speechManager.stopPreview()
            }
        }
    }

    private func voiceStatusRow(
        languageTitle: String,
        hasHighQuality: Bool,
        activeVoice: AVSpeechSynthesisVoice?,
        onPreview: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: hasHighQuality ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(hasHighQuality ? .green : .orange)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(languageTitle)
                        .font(.subheadline.weight(.semibold))
                    Text(hasHighQuality ? "已装高音质" : "仅标准音质")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (hasHighQuality ? Color.green : Color.orange).opacity(0.15),
                            in: Capsule()
                        )
                        .foregroundStyle(hasHighQuality ? .green : .orange)
                }
                if let activeVoice {
                    Text("当前：\(activeVoice.name) (\(activeVoice.language)) · \(SpeechPlaybackManager.qualityLabel(for: activeVoice.quality))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("未检测到可用音色")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button("试听", action: onPreview)
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(.vertical, 2)
    }

    private func guideStep(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.bold())
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.15), in: Circle())
                .foregroundStyle(Color.accentColor)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
