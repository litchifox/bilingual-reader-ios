import Foundation
import Observation

struct DailyReadingStat: Identifiable, Equatable, Sendable {
    let dayKey: String // yyyy-MM-dd
    let label: String  // e.g. "12/31"
    let seconds: Int

    var id: String { dayKey }
    var minutes: Int { seconds / 60 }
}

private struct ReadingStatsArchive: Codable {
    var dailySeconds: [String: Int]
    var bookSeconds: [String: Int]
}

@MainActor
@Observable
final class ReadingStatsStore {
    private let fileURL: URL
    private(set) var dailySeconds: [String: Int] = [:]
    private(set) var bookSeconds: [String: Int] = [:]

    private var activeBookId: String?
    private var sessionStartedAt: Date?

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "M/d"
        return f
    }()

    init(directory: URL? = nil) {
        let baseDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = baseDir.appendingPathComponent("reading-stats.json")
        load()
    }

    // MARK: - Session Lifecycle

    func beginSession(bookId: String, now: Date = Date()) {
        if activeBookId != nil {
            endSession(now: now)
        }
        activeBookId = bookId
        sessionStartedAt = now
    }

    func endSession(now: Date = Date()) {
        guard let bookId = activeBookId, let start = sessionStartedAt else {
            activeBookId = nil
            sessionStartedAt = nil
            return
        }
        let elapsed = Int(now.timeIntervalSince(start))
        activeBookId = nil
        sessionStartedAt = nil
        // Ignore tiny accidental opens (< 2s) or anomalous sleep spans (> 6h)
        guard elapsed >= 2 else { return }
        record(seconds: min(elapsed, 6 * 3600), bookId: bookId, on: now)
    }

    func record(seconds: Int, bookId: String, on date: Date = Date()) {
        guard seconds > 0 else { return }
        let key = Self.dayKey(for: date)
        dailySeconds[key, default: 0] += seconds
        bookSeconds[bookId, default: 0] += seconds
        persist()
    }

    // MARK: - Derived Metrics

    var todaySeconds: Int {
        let key = Self.dayKey(for: Date())
        let activeExtra = activeElapsedSeconds
        return dailySeconds[key, default: 0] + activeExtra
    }

    var totalSeconds: Int {
        dailySeconds.values.reduce(0, +) + activeElapsedSeconds
    }

    var activeDaysCount: Int {
        dailySeconds.values.filter { $0 >= 60 }.count
    }

    func seconds(for bookId: String) -> Int {
        let base = bookSeconds[bookId, default: 0]
        let extra = (activeBookId == bookId) ? activeElapsedSeconds : 0
        return base + extra
    }

    func currentStreakDays(asOf referenceDate: Date = Date()) -> Int {
        let cal = Calendar.current
        var streak = 0
        var cursor = cal.startOfDay(for: referenceDate)

        // Allow today to be 0 if user read yesterday (streak still alive today)
        let todayKey = Self.dayKey(for: cursor)
        if dailySeconds[todayKey, default: 0] == 0 {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }

        while true {
            let key = Self.dayKey(for: cursor)
            if dailySeconds[key, default: 0] > 0 {
                streak += 1
                guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return streak
    }

    func last7Days(asOf referenceDate: Date = Date()) -> [DailyReadingStat] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: referenceDate)
        return (0..<7).reversed().compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Self.dayKey(for: date)
            let secs = dailySeconds[key, default: 0]
            return DailyReadingStat(dayKey: key, label: Self.shortDayFormatter.string(from: date), seconds: secs)
        }
    }

    static func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 {
            return "\(max(0, seconds)) 秒"
        }
        let mins = seconds / 60
        if mins < 60 {
            return "\(mins) 分钟"
        }
        let hours = mins / 60
        let rem = mins % 60
        return rem > 0 ? "\(hours) 小时 \(rem) 分" : "\(hours) 小时"
    }

    private var activeElapsedSeconds: Int {
        guard let start = sessionStartedAt else { return 0 }
        return max(0, min(6 * 3600, Int(Date().timeIntervalSince(start))))
    }

    static func dayKey(for date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(ReadingStatsArchive.self, from: data) else {
            dailySeconds = [:]
            bookSeconds = [:]
            return
        }
        dailySeconds = decoded.dailySeconds
        bookSeconds = decoded.bookSeconds
    }

    private func persist() {
        let archive = ReadingStatsArchive(dailySeconds: dailySeconds, bookSeconds: bookSeconds)
        guard let data = try? JSONEncoder().encode(archive) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
