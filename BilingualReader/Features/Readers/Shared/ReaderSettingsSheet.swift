import SwiftUI

struct ReaderSettingsSheet: View {
    @Bindable var settings: ReaderSettings
    var showBilingualScale: Bool = true
    var showTapLookupToggle: Bool = true
    var showPageTurnToggle: Bool = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("阅读模式") {
                    Picker("显示语言", selection: $settings.readingMode) {
                        ForEach(ReadingMode.allCases) { mode in
                            Text(mode.shortLabel).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if showPageTurnToggle {
                        Picker("翻页方式", selection: $settings.pageTurnStyle) {
                            ForEach(PageTurnStyle.allCases) { style in
                                Text(style.label).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Section("阅读主题") {
                    HStack(spacing: 14) {
                        ForEach(ReaderTheme.allCases) { theme in
                            Button {
                                settings.theme = theme
                            } label: {
                                VStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(theme.palette.bgColor)
                                        .frame(height: 46)
                                        .overlay(
                                            Text("Aa")
                                                .font(.system(size: 17, weight: .semibold, design: .serif))
                                                .foregroundStyle(theme.palette.fgColor)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .stroke(
                                                    settings.theme == theme ? Color.accentColor : theme.palette.borderColor,
                                                    lineWidth: settings.theme == theme ? 2.5 : 1
                                                )
                                        )
                                    Text(theme.fullName)
                                        .font(.caption)
                                        .foregroundStyle(settings.theme == theme ? Color.accentColor : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("字体与排版") {
                    Picker("字体组合", selection: $settings.fontFamily) {
                        ForEach(ReaderFontFamily.allCases) { family in
                            Text(family.displayName).tag(family)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("基础字号")
                            Spacer()
                            Text("\(Int(round(settings.baseFontSize))) pt")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 12) {
                            Button {
                                settings.baseFontSize = max(13, settings.baseFontSize - 1)
                            } label: {
                                Text("A-")
                                    .font(.subheadline.bold())
                                    .frame(width: 36, height: 28)
                            }
                            .buttonStyle(.bordered)

                            Slider(value: $settings.baseFontSize, in: 13...26, step: 0.5)

                            Button {
                                settings.baseFontSize = min(26, settings.baseFontSize + 1)
                            } label: {
                                Text("A+")
                                    .font(.subheadline.bold())
                                    .frame(width: 36, height: 28)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 2)

                    if showBilingualScale {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("中英字号比例")
                                Spacer()
                                Text(String(format: "英 %.0f%% (%.1f / %.1f pt)", settings.enToZhScale * 100, settings.englishFontSize, settings.chineseFontSize))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $settings.enToZhScale, in: 0.80...1.20, step: 0.02)
                        }
                        .padding(.vertical, 2)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("行距倍率")
                            Spacer()
                            Text(String(format: "%.2fx", settings.lineSpacingMultiplier))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.lineSpacingMultiplier, in: 1.30...2.10, step: 0.05)
                    }
                    .padding(.vertical, 2)
                }

                if showTapLookupToggle {
                    Section("交互与续读") {
                        Toggle("点词查词（系统词典）", isOn: $settings.tapWordLookupEnabled)
                        Toggle("冷启动自动续读上次书籍", isOn: $settings.autoResumeOnLaunch)
                    }
                } else {
                    Section("续读") {
                        Toggle("冷启动自动续读上次书籍", isOn: $settings.autoResumeOnLaunch)
                    }
                }

                Section {
                    Button("恢复默认排版", role: .destructive) {
                        settings.resetDefaults()
                    }
                }
            }
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
