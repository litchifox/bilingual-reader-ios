import Foundation
import Observation

struct DailyReadingStat: Identifiable, Equatable, Sendable {
    let dayKey: String // yyyy-MM-dd
    let label: String  // e.g. "12/31"
    let seconds: Int

    var id: String { dayKey }
    var minutes: Int { seconds / 60 }
}

struct ReadingStatsArchive: Codable, Equatable, Sendable {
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

    func endSession(now: Date = Date(), calendar: Calendar = .current) {
        guard let bookId = activeBookId, let start = sessionStartedAt else {
            activeBookId = nil
            sessionStartedAt = nil
            return
        }
        activeBookId = nil
        sessionStartedAt = nil
        recordSession(from: start, to: now, bookId: bookId, calendar: calendar)
    }

    /// Splits reading time accurately across calendar midnight boundaries so late-night sessions
    /// credit both yesterday and today properly.
    func recordSession(from start: Date, to end: Date, bookId: String, calendar: Calendar = .current) {
        let rawElapsed = Int(end.timeIntervalSince(start))
        // Ignore accidental opens (< 2s) and cap anomalous sleep spans at 6h
        guard rawElapsed >= 2 else { return }
        let cappedEnd = rawElapsed > 6 * 3600 ? start.addingTimeInterval(6 * 3600) : end

        var cursor = start
        var totalRecorded = 0

        while cursor < cappedEnd {
            let dayStart = calendar.startOfDay(for: cursor)
            guard let nextDayStart = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                break
            }
            let sliceEnd = min(cappedEnd, nextDayStart)
            let sliceSeconds = Int(sliceEnd.timeIntervalSince(cursor))
            if sliceSeconds > 0 {
                let key = Self.dayKey(for: cursor, calendar: calendar)
                dailySeconds[key, default: 0] += sliceSeconds
                totalRecorded += sliceSeconds
            }
            cursor = sliceEnd
        }

        if totalRecorded > 0 {
            bookSeconds[bookId, default: 0] += totalRecorded
            persist()
        }
    }

    func record(seconds: Int, bookId: String, on date: Date = Date()) {
        guard seconds > 0 else { return }
        let key = Self.dayKey(for: date)
        dailySeconds[key, default: 0] += seconds
        bookSeconds[bookId, default: 0] += seconds
        persist()
    }

    // MARK: - Backup & Restore

    func exportArchive() -> ReadingStatsArchive {
        ReadingStatsArchive(dailySeconds: dailySeconds, bookSeconds: bookSeconds)
    }

    func applyBackup(_ archive: ReadingStatsArchive, replace: Bool) {
        if replace {
            dailySeconds = archive.dailySeconds
            bookSeconds = archive.bookSeconds
        } else {
            for (day, secs) in archive.dailySeconds {
                dailySeconds[day] = max(dailySeconds[day, default: 0], secs)
            }
            for (bookId, secs) in archive.bookSeconds {
                bookSeconds[bookId] = max(bookSeconds[bookId, default: 0], secs)
            }
        }
        persist()
    }

    // MARK: - Derived Metrics

    var todaySeconds: Int {
        todaySeconds(asOf: Date())
    }

    func todaySeconds(asOf now: Date, calendar: Calendar = .current) -> Int {
        let key = Self.dayKey(for: now, calendar: calendar)
        var extra = 0
        if let start = sessionStartedAt, now > start {
            let todayStart = calendar.startOfDay(for: now)
            let effectiveStart = max(start, todayStart)
            extra = max(0, min(6 * 3600, Int(now.timeIntervalSince(effectiveStart))))
        }
        return dailySeconds[key, default: 0] + extra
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

    func currentStreakDays(asOf referenceDate: Date = Date(), calendar: Calendar = .current) -> Int {
        var streak = 0
        var cursor = calendar.startOfDay(for: referenceDate)

        let todayKey = Self.dayKey(for: cursor, calendar: calendar)
        if dailySeconds[todayKey, default: 0] == 0 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }

        while true {
            let key = Self.dayKey(for: cursor, calendar: calendar)
            if dailySeconds[key, default: 0] > 0 {
                streak += 1
                guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return streak
    }

    func last7Days(asOf referenceDate: Date = Date(), calendar: Calendar = .current) -> [DailyReadingStat] {
        let today = calendar.startOfDay(for: referenceDate)
        return (0..<7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Self.dayKey(for: date, calendar: calendar)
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

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        if let y = comps.year, let m = comps.month, let d = comps.day {
            return String(format: "%04d-%02d-%02d", y, m, d)
        }
        return dayFormatter.string(from: date)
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
