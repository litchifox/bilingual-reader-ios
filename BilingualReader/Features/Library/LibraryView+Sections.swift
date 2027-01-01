import SwiftUI

extension LibraryView {
    func continueReadingSection(book: LibraryBook, format: BookFormat, progress: ReadingProgress?) -> some View {
        Section {
            Button {
                openBook(book, format: format)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "book.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 9))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("继续阅读")
                                .font(.caption2.bold())
                                .foregroundStyle(Color.accentColor)
                            Text("· \(format.label)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(book.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let progress {
                            Text("已读 \(progress.percentText) · 上次阅读 \(progress.lastReadAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)
        }
    }

    var statsAndSyncSection: some View {
        Section {
            // Compact Reading Stats Bar
            Button {
                showStatsSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(.orange)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("今日已读 \(ReadingStatsStore.formatDuration(statsStore.todaySeconds)) · 连续 \(statsStore.currentStreakDays()) 天")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("累计 \(ReadingStatsStore.formatDuration(statsStore.totalSeconds)) · 点击查看 7 天趋势")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)

            // GitHub Sync Row
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath.icloud")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(libraryStore.repoConfig.displaySlug)
                        .font(.subheadline.weight(.semibold))
                    if let status = libraryStore.syncStatusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let last = libraryStore.lastSyncedAt {
                        Text("上次同步：\(last.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("下拉或点刷新，同步最新翻译书目")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button {
                    Task { await libraryStore.syncFromGitHub(forceRefresh: true) }
                } label: {
                    Text(libraryStore.isSyncing ? "同步中" : "刷新")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(libraryStore.isSyncing)
            }
            .padding(.vertical, 2)
        }
    }

    var filterChipsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip(title: "全部", icon: nil, filter: .all)
                    filterChip(title: "收藏", icon: "star.fill", filter: .favorites)
                    ForEach(libraryStore.allCategories, id: \.self) { cat in
                        filterChip(title: cat, icon: "tag", filter: .category(cat))
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Color.clear)
    }

    private func filterChip(title: String, icon: String?, filter: ShelfFilter) -> some View {
        let isSelected = selectedFilter == filter
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedFilter = filter
            }
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption2)
                        .foregroundStyle(isSelected ? .white : (filter == .favorites ? .orange : .secondary))
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: Capsule())
            .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

}
