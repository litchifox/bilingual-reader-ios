import Foundation
import Observation

struct LastOpenedSession: Codable, Equatable, Sendable {
    let bookId: String
    let format: BookFormat
    let openedAt: Date
}

@MainActor
@Observable
final class ProgressStore {
    private let fileURL: URL
    private let lastSessionURL: URL
    private let debounceNanoseconds: UInt64

    private(set) var items: [String: ReadingProgress] = [:]
    private(set) var lastOpenedSession: LastOpenedSession?

    private var pendingPersistTask: Task<Void, Never>?
    private var hasDirtyState = false

    init(directory: URL? = nil, debounceNanoseconds: UInt64 = 350_000_000) {
        let baseDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = baseDir.appendingPathComponent("reading-progress.json")
        self.lastSessionURL = baseDir.appendingPathComponent("last-opened-session.json")
        self.debounceNanoseconds = debounceNanoseconds
        load()
    }

    func key(bookId: String, format: BookFormat) -> String {
        "\(bookId)::\(format.rawValue)"
    }

    func progress(for bookId: String, format: BookFormat) -> ReadingProgress? {
        items[key(bookId: bookId, format: format)]
    }

    func latestProgress(for bookId: String) -> ReadingProgress? {
        items.values
            .filter { $0.bookId == bookId }
            .max { $0.lastReadAt < $1.lastReadAt }
    }

    func recordOpened(bookId: String, format: BookFormat) {
        lastOpenedSession = LastOpenedSession(bookId: bookId, format: format, openedAt: Date())
        persistLastSession()
    }

    /// Updates in-memory progress immediately and schedules a coalesced disk write to minimize I/O during scrolling.
    func scheduleSave(_ progress: ReadingProgress) {
        items[key(bookId: progress.bookId, format: progress.format)] = progress
        lastOpenedSession = LastOpenedSession(
            bookId: progress.bookId,
            format: progress.format,
            openedAt: progress.lastReadAt
        )
        hasDirtyState = true
        pendingPersistTask?.cancel()
        let delay = debounceNanoseconds
        pendingPersistTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Convenience for single-stream or page-based readers (Markdown, AsciiDoc, HTML, PDF).
    func scheduleLinearProgress(
        bookId: String,
        format: BookFormat,
        chapterIndex: Int = 0,
        chapterId: String? = nil,
        blockId: String? = nil,
        fraction: Double
    ) {
        scheduleSave(
            ReadingProgress(
                bookId: bookId,
                format: format,
                chapterIndex: chapterIndex,
                chapterId: chapterId,
                blockId: blockId,
                scrollFraction: fraction,
                overallFraction: fraction,
                lastReadAt: Date()
            )
        )
    }

    /// Immediately updates and writes progress to disk.
    func save(_ progress: ReadingProgress) {
        items[key(bookId: progress.bookId, format: progress.format)] = progress
        lastOpenedSession = LastOpenedSession(
            bookId: progress.bookId,
            format: progress.format,
            openedAt: progress.lastReadAt
        )
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        hasDirtyState = false
        persist()
        persistLastSession()
    }

    /// Flushes any pending debounced progress writes to disk immediately (e.g., on view disappear or app background).
    func flush() {
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        guard hasDirtyState else { return }
        hasDirtyState = false
        persist()
        persistLastSession()
    }

    func exportSnapshot() -> (items: [String: ReadingProgress], lastSession: LastOpenedSession?) {
        flush()
        return (items, lastOpenedSession)
    }

    func applyBackup(items backupItems: [String: ReadingProgress], lastSession: LastOpenedSession?, replace: Bool) {
        if replace {
            items = backupItems
            lastOpenedSession = lastSession
        } else {
            for (k, incoming) in backupItems {
                if let existing = items[k] {
                    if incoming.lastReadAt > existing.lastReadAt {
                        items[k] = incoming
                    }
                } else {
                    items[k] = incoming
                }
            }
            if let incomingSession = lastSession {
                if let current = lastOpenedSession {
                    if incomingSession.openedAt > current.openedAt {
                        lastOpenedSession = incomingSession
                    }
                } else {
                    lastOpenedSession = incomingSession
                }
            }
        }
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        hasDirtyState = false
        persist()
        persistLastSession()
    }

    func removeAll(for bookId: String) {
        let keysToRemove = items.keys.filter { $0.hasPrefix("\(bookId)::") }
        for k in keysToRemove {
            items.removeValue(forKey: k)
        }
        if lastOpenedSession?.bookId == bookId {
            lastOpenedSession = nil
            try? FileManager.default.removeItem(at: lastSessionURL)
        }
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        hasDirtyState = false
        persist()
    }

    private func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: ReadingProgress].self, from: data) {
            items = decoded
        } else {
            items = [:]
        }

        if let sData = try? Data(contentsOf: lastSessionURL),
           let decodedSession = try? JSONDecoder().decode(LastOpenedSession.self, from: sData) {
            lastOpenedSession = decodedSession
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    private func persistLastSession() {
        guard let session = lastOpenedSession,
              let data = try? JSONEncoder().encode(session) else { return }
        try? data.write(to: lastSessionURL, options: [.atomic])
    }
}
