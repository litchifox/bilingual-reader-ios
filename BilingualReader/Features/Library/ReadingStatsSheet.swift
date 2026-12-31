import SwiftUI

struct ReadingStatsSheet: View {
    @Bindable var statsStore: ReadingStatsStore
    @Bindable var libraryStore: LibraryStore
    @Bindable var progressStore: ProgressStore
    @Environment(\.dismiss) private var dismiss

    private var weekStats: [DailyReadingStat] {
        statsStore.last7Days()
    }

    private var maxDaySeconds: Int {
        max(60, weekStats.map(\.seconds).max() ?? 60)
    }

    private var rankedBooks: [(book: LibraryBook, seconds: Int)] {
        libraryStore.books
            .map { ($0, statsStore.seconds(for: $0.id)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("阅读概览") {
                    HStack(spacing: 12) {
                        statKPI(
                            title: "今日阅读",
                            value: ReadingStatsStore.formatDuration(statsStore.todaySeconds),
                            icon: "sun.max.fill",
                            tint: .orange
                        )
                        statKPI(
                            title: "连续阅读",
                            value: "\(statsStore.currentStreakDays()) 天",
                            icon: "flame.fill",
                            tint: .red
                        )
                        statKPI(
                            title: "累计时长",
                            value: ReadingStatsStore.formatDuration(statsStore.totalSeconds),
                            icon: "clock.fill",
                            tint: .blue
                        )
                    }
                    .padding(.vertical, 6)
                }

                Section("最近 7 天") {
                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(weekStats) { day in
                            let ratio = min(1.0, max(0.05, Double(day.seconds) / Double(maxDaySeconds)))
                            VStack(spacing: 6) {
                                if day.seconds >= 60 {
                                    Text("\(day.minutes)m")
                                        .font(.system(size: 9).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(" ")
                                        .font(.system(size: 9))
                                }

                                RoundedRectangle(cornerRadius: 5)
                                    .fill(day.seconds > 0 ? Color.accentColor : Color(.quaternarySystemFill))
                                    .frame(height: max(8, CGFloat(ratio) * 96))

                                Text(day.label)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 136, alignment: .bottom)
                    .padding(.vertical, 6)
                }

                Section("单书阅读时长") {
                    if rankedBooks.isEmpty {
                        Text("开始阅读任意书籍后，这里将自动统计每本书的阅读时长。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(rankedBooks, id: \.book.id) { entry in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.book.displayTitle)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    if let prog = progressStore.latestProgress(for: entry.book.id) {
                                        Text("进度 \(prog.percentText)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text(ReadingStatsStore.formatDuration(entry.seconds))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
            .navigationTitle("阅读统计")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func statKPI(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(tint)
            Text(value)
                .font(.subheadline.bold().monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
    }
}
